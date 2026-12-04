import Metal
import simd
import UIKit

// MARK: - Shared GPU Vertex & Uniform Layouts (Exact Swift <-> MSL Byte Parity)

struct MetalUniforms {
    var viewProjection: simd_float4x4
    var modelTransform: simd_float4x4
    /// Display pixels per 1.0 canonical reference unit (`pageScreenWidth * displayScale / 720.0`).
    var pixelsPerRefUnit: Float
    var extraAlpha: Float
    var pad0: Float = 0
    var pad1: Float = 0
}

/// 16-byte compact solid triangle vertex (used for FountainNib, BrushNib, MarkerNib, TapeNib,
/// arrowheads, sticky notes, and stencil cover quads).
struct MetalSolidVertex {
    var position: SIMD2<Float>
    var rgba8: UInt32
    var flags: UInt32 = 0
}

/// 48-byte instanced analytical SDF capsule (used for Ballpoint, lines, geometric shapes,
/// table grid lines, dashed & dotted patterns — mathematically crisp at 100%–2000% zoom).
struct MetalCapsuleInstance {
    var p0: SIMD2<Float>
    var p1: SIMD2<Float>
    var r0: Float
    var r1: Float
    var arcStart: Float
    var arcEnd: Float
    /// 0 = solid stroke; > 0 = dash/dot cycle period in canonical reference units.
    var dashPeriod: Float
    /// Length of the visible "on" portion of each dash cycle (near-zero gives round dots).
    var dashOn: Float
    var rgba8: UInt32
    var flags: UInt32 = 0
}

/// 32-byte Option-A Metal Vector Crayon vertex with world-space cold-pressed paper grain.
struct MetalCrayonVertex {
    var position: SIMD2<Float>
    /// Normalized signed distance across the crayon lead (`-1.0 ... +1.0`).
    var across: Float
    /// Pressure strength (`0.0 ... 1.0`) matching `PencilGrain.pressureStrength`.
    var strength: Float
    /// Tilt amount (`0.0 ... 1.0`) matching `PencilGrain.tiltAmount`.
    var tilt: Float
    /// Deterministic per-stroke grain phase offset so overlapping strokes look organic.
    var seed: Float
    var rgba8: UInt32
    /// V159 (P7): the stroke's lead width in canonical reference units, packed
    /// as the old `pad` field (never written before — same 32-byte layout).
    /// The fragment shader uses it to open up the wax-particle spacing on thin
    /// leads (thin Buntstift reads like Vertigo when the grains sit too close).
    var leadWidthPacked: UInt32 = 0
}

extension MetalCrayonVertex {
    /// Packs a canonical-unit lead width into the vertex pad field with one
    /// decimal of fixed-point precision (0.49 for a 0.1 mm Buntstift must not
    /// round to 0 and fall back to the 1.0 default).
    static func packLeadWidth(_ width: CGFloat) -> UInt32 {
        let w = width.isFinite ? width : 1.0
        let clamped = max(0, min(6553, Int((w * 10).rounded())))
        return UInt32(clamped)
    }

    /// Unpacks the lead width; falls back to 1.0 for zero/unset values.
    var leadWidth: Float {
        let w = Float(leadWidthPacked & 0xFFFF) * 0.1
        return w > 0.05 ? w : 1.0
    }
}

/// 16-byte textured quad vertex (images, cached text boxes, collapsed sticky notes, GPU backdrop).
struct MetalTexturedVertex {
    var position: SIMD2<Float>
    var uv: SIMD2<Float>
}

enum MetalColorPack {
    @inline(__always)
    static func packRGBA8(_ color: UIColor, alphaMultiplier: CGFloat = 1.0) -> UInt32 {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        if !color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            var white: CGFloat = 0
            if color.getWhite(&white, alpha: &a) {
                r = white; g = white; b = white
            }
        }
        let finalA = max(0, min(1, a * alphaMultiplier))
        let rb = UInt32(max(0, min(255, Int((r * 255.0).rounded()))))
        let gb = UInt32(max(0, min(255, Int((g * 255.0).rounded()))))
        let bb = UInt32(max(0, min(255, Int((b * 255.0).rounded()))))
        let ab = UInt32(max(0, min(255, Int((finalA * 255.0).rounded()))))
        return rb | (gb << 8) | (bb << 16) | (ab << 24)
    }

    @inline(__always)
    static func packRGBA8(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) -> UInt32 {
        let rb = UInt32(max(0, min(255, Int((r * 255.0).rounded()))))
        let gb = UInt32(max(0, min(255, Int((g * 255.0).rounded()))))
        let bb = UInt32(max(0, min(255, Int((b * 255.0).rounded()))))
        let ab = UInt32(max(0, min(255, Int((a * 255.0).rounded()))))
        return rb | (gb << 8) | (bb << 16) | (ab << 24)
    }
}

// MARK: - Shared Metal Device, Pipelines & Procedural Paper Grain Texture

/// Singleton GPU context compiled at runtime from embedded MSL source via
/// `device.makeLibrary(source:options:)`, guaranteeing 100% compatibility in both
/// Swift Playgrounds (`.swiftpm`) and Xcode / Sideloadly `.ipa` builds.
final class MetalInkContext {
    static let shared: MetalInkContext? = MetalInkContext()

    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let sampleCount: Int
    let supportsTileBlend: Bool
    let colorPixelFormat: MTLPixelFormat = .bgra8Unorm
    let stencilPixelFormat: MTLPixelFormat = .stencil8

    // Render pipeline states (4x On-Chip Memoryless MSAA)
    let solidTrianglePipeline: MTLRenderPipelineState
    let highlighterMultiplyPipeline: MTLRenderPipelineState?
    let sdfCapsulePipeline: MTLRenderPipelineState
    let crayonRibbonPipeline: MTLRenderPipelineState
    let stencilOnlyPipeline: MTLRenderPipelineState
    let texturedQuadPipeline: MTLRenderPipelineState
    let backdropBlitPipeline: MTLRenderPipelineState

    // Stencil depth-stencil states (Bit 7 = Sticky-Note clip mask; Bits 0..6 = highlighter / fill winding)
    let dsNone: MTLDepthStencilState
    let dsNoteClipTest: MTLDepthStencilState
    let dsNoteClipWrite: MTLDepthStencilState
    let dsNoteClipClear: MTLDepthStencilState

    let dsHighlighterUnclipped: MTLDepthStencilState
    let dsHighlighterClipped: MTLDepthStencilState
    let dsClearLowStencilBits: MTLDepthStencilState

    let dsFillWindingFrontBack: MTLDepthStencilState
    let dsFillCoverUnclipped: MTLDepthStencilState
    let dsFillCoverClipped: MTLDepthStencilState

    /// Seamless 256x256 procedural cold-pressed paper tooth texture for the Option-A Crayon shader.
    let paperGrainTexture: MTLTexture
    /// 1x1 white fallback texture when no page template texture is bound.
    let templateDefaultTexture: MTLTexture
    let linearRepeatSampler: MTLSamplerState
    let linearClampSampler: MTLSamplerState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            return nil
        }
        let resolvedSampleCount = device.supportsTextureSampleCount(4) ? 4 : 1
        let tileBlendSupported = device.supportsFamily(.apple2)
        let colorFormat: MTLPixelFormat = .bgra8Unorm
        let stencilFormat: MTLPixelFormat = .stencil8
        self.device = device
        self.commandQueue = queue
        self.sampleCount = resolvedSampleCount
        self.supportsTileBlend = tileBlendSupported

        let library: MTLLibrary
        do {
            let options = MTLCompileOptions()
            options.preprocessorMacros = ["HAS_TILE_BLEND": tileBlendSupported ? NSNumber(value: 1) : NSNumber(value: 0)]
            library = try device.makeLibrary(source: Self.mslSource, options: options)
        } catch {
            NSLog("MetalInkContext shader compile error: %@", "\(error)")
            return nil
        }

        func makePipeline(
            vertex: String,
            fragment: String?,
            blending: Bool,
            premultipliedSrc: Bool = true,
            colorWrite: Bool = true,
            sampleCount: Int? = nil
        ) -> MTLRenderPipelineState? {
            guard let vFn = library.makeFunction(name: vertex) else { return nil }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vFn
            if let fragment {
                guard let fFn = library.makeFunction(name: fragment) else { return nil }
                desc.fragmentFunction = fFn
            }
            desc.rasterSampleCount = sampleCount ?? resolvedSampleCount
            desc.stencilAttachmentPixelFormat = stencilFormat
            let att = desc.colorAttachments[0]!
            att.pixelFormat = colorFormat
            att.writeMask = colorWrite ? .all : []
            if blending && colorWrite {
                att.isBlendingEnabled = true
                att.rgbBlendOperation = .add
                att.alphaBlendOperation = .add
                att.sourceRGBBlendFactor = premultipliedSrc ? .one : .sourceAlpha
                att.destinationRGBBlendFactor = .oneMinusSourceAlpha
                att.sourceAlphaBlendFactor = .one
                att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            } else {
                att.isBlendingEnabled = false
            }
            return try? device.makeRenderPipelineState(descriptor: desc)
        }

        guard let solid = makePipeline(vertex: "solid_vertex", fragment: "solid_fragment", blending: true),
              let capsule = makePipeline(vertex: "capsule_vertex", fragment: "capsule_fragment", blending: true),
              let crayon = makePipeline(vertex: "crayon_vertex", fragment: "crayon_fragment", blending: true),
              let stencilOnly = makePipeline(vertex: "stencil_pos_vertex", fragment: nil, blending: false, colorWrite: false),
              let texQuad = makePipeline(vertex: "tex_quad_vertex", fragment: "tex_quad_fragment", blending: true),
              let blit = makePipeline(vertex: "blit_vertex", fragment: "blit_fragment", blending: false) else {
            return nil
        }

        self.solidTrianglePipeline = solid
        self.highlighterMultiplyPipeline = tileBlendSupported
            ? makePipeline(vertex: "solid_vertex", fragment: "highlighter_multiply_fragment", blending: false)
            : nil
        self.sdfCapsulePipeline = capsule
        self.crayonRibbonPipeline = crayon
        self.stencilOnlyPipeline = stencilOnly
        self.texturedQuadPipeline = texQuad
        self.backdropBlitPipeline = blit

        // --- Depth/Stencil States ---
        func makeDS(_ configure: (MTLDepthStencilDescriptor) -> Void) -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor()
            d.isDepthWriteEnabled = false
            d.depthCompareFunction = .always
            configure(d)
            return device.makeDepthStencilState(descriptor: d)!
        }

        // 1. Standard unclipped drawing (ignores stencil completely).
        self.dsNone = makeDS { _ in }

        // 2. Sticky-Note clip test: draw only where Bit 7 (0x80) == 0x80.
        self.dsNoteClipTest = makeDS { d in
            let s = MTLStencilDescriptor()
            s.stencilCompareFunction = .equal
            s.readMask = 0x80
            s.writeMask = 0x00
            d.frontFaceStencil = s
            d.backFaceStencil = s
        }

        // 3. Sticky-Note clip write: write Bit 7 = 0x80 (leaves Bits 0..6 untouched).
        self.dsNoteClipWrite = makeDS { d in
            let s = MTLStencilDescriptor()
            s.stencilCompareFunction = .always
            s.stencilFailureOperation = .keep
            s.depthFailureOperation = .keep
            s.depthStencilPassOperation = .replace
            s.readMask = 0xFF
            s.writeMask = 0x80
            d.frontFaceStencil = s
            d.backFaceStencil = s
        }

        // 4. Sticky-Note clip clear: zero Bit 7 (leaves Bits 0..6 untouched).
        self.dsNoteClipClear = makeDS { d in
            let s = MTLStencilDescriptor()
            s.stencilCompareFunction = .always
            s.stencilFailureOperation = .keep
            s.depthFailureOperation = .keep
            s.depthStencilPassOperation = .zero
            s.readMask = 0xFF
            s.writeMask = 0x80
            d.frontFaceStencil = s
            d.backFaceStencil = s
        }

        // 5. Unclipped Highlighter (and revealed Tape): compare Bits 0..6 != ref -> replace with ref.
        // Because Apple Silicon TBDR executes stencil per 4x MSAA subsample, overlapping convex hulls
        // inside ONE stroke NEVER double-alpha and stay razor smooth!
        self.dsHighlighterUnclipped = makeDS { d in
            let s = MTLStencilDescriptor()
            s.stencilCompareFunction = .notEqual
            s.stencilFailureOperation = .keep
            s.depthFailureOperation = .keep
            s.depthStencilPassOperation = .replace
            s.readMask = 0x7F
            s.writeMask = 0x7F
            d.frontFaceStencil = s
            d.backFaceStencil = s
        }

        // 6. Clipped Highlighter inside Sticky Note: pass only where Bit 7 == 1 AND Bits 0..6 == 0
        // (i.e. value == 0x80), then incrementClamp -> 0x81 so no subsample draws twice!
        self.dsHighlighterClipped = makeDS { d in
            let s = MTLStencilDescriptor()
            s.stencilCompareFunction = .equal
            s.stencilFailureOperation = .keep
            s.depthFailureOperation = .keep
            s.depthStencilPassOperation = .incrementClamp
            s.readMask = 0xFF
            s.writeMask = 0x7F
            d.frontFaceStencil = s
            d.backFaceStencil = s
        }

        // 7. Reset Bits 0..6 to 0 (preserving Bit 7 sticky-note mask).
        self.dsClearLowStencilBits = makeDS { d in
            let s = MTLStencilDescriptor()
            s.stencilCompareFunction = .always
            s.stencilFailureOperation = .keep
            s.depthFailureOperation = .keep
            s.depthStencilPassOperation = .zero
            s.readMask = 0xFF
            s.writeMask = 0x7F
            d.frontFaceStencil = s
            d.backFaceStencil = s
        }

        // 8. Evan-Wallace / Figma GPU Stencil-and-Cover winding pass (Non-Zero winding in Bits 0..6).
        // Front faces incrementWrap, back faces decrementWrap.
        self.dsFillWindingFrontBack = makeDS { d in
            let front = MTLStencilDescriptor()
            front.stencilCompareFunction = .always
            front.stencilFailureOperation = .keep
            front.depthFailureOperation = .keep
            front.depthStencilPassOperation = .incrementWrap
            front.readMask = 0x7F
            front.writeMask = 0x7F
            let back = MTLStencilDescriptor()
            back.stencilCompareFunction = .always
            back.stencilFailureOperation = .keep
            back.depthFailureOperation = .keep
            back.depthStencilPassOperation = .decrementWrap
            back.readMask = 0x7F
            back.writeMask = 0x7F
            d.frontFaceStencil = front
            d.backFaceStencil = back
        }

        // 9. Stencil-and-Cover unclipped cover quad: draw wherever (stencil & 0x7F) != 0,
        // and immediately zero Bits 0..6 in the same GPU pass!
        self.dsFillCoverUnclipped = makeDS { d in
            let s = MTLStencilDescriptor()
            s.stencilCompareFunction = .notEqual // ref = 0 -> passes when low 7 bits != 0
            s.stencilFailureOperation = .zero
            s.depthFailureOperation = .zero
            s.depthStencilPassOperation = .zero
            s.readMask = 0x7F
            s.writeMask = 0x7F
            d.frontFaceStencil = s
            d.backFaceStencil = s
        }

        // 10. Stencil-and-Cover clipped inside Sticky Note: passes iff Bit 7 == 1 AND low 7 bits != 0,
        // i.e. (ref = 0x80) < stencil (Metal computes: ref < (stencil & readMask)).
        // Immediately clears Bits 0..6 back to 0 while keeping Bit 7 intact!
        self.dsFillCoverClipped = makeDS { d in
            let s = MTLStencilDescriptor()
            s.stencilCompareFunction = .less // 0x80 < stencil  <=>  bit7==1 && (low7 != 0)
            s.stencilFailureOperation = .zero
            s.depthFailureOperation = .zero
            s.depthStencilPassOperation = .zero
            s.readMask = 0xFF
            s.writeMask = 0x7F
            d.frontFaceStencil = s
            d.backFaceStencil = s
        }

        // --- Samplers ---
        let repeatDesc = MTLSamplerDescriptor()
        repeatDesc.minFilter = .linear
        repeatDesc.magFilter = .linear
        repeatDesc.mipFilter = .linear
        repeatDesc.sAddressMode = .repeat
        repeatDesc.tAddressMode = .repeat
        self.linearRepeatSampler = device.makeSamplerState(descriptor: repeatDesc)!

        let clampDesc = MTLSamplerDescriptor()
        clampDesc.minFilter = .linear
        clampDesc.magFilter = .linear
        clampDesc.mipFilter = .linear
        clampDesc.sAddressMode = .clampToEdge
        clampDesc.tAddressMode = .clampToEdge
        self.linearClampSampler = device.makeSamplerState(descriptor: clampDesc)!

        // --- Procedural Seamless 256x256 Cold-Pressed Paper Tooth Texture ---
        guard let grainTex = Self.buildPaperGrainTexture(device: device, commandQueue: queue) else {
            return nil
        }
        self.paperGrainTexture = grainTex

        let defDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false
        )
        defDesc.usage = [.shaderRead]
        defDesc.storageMode = .shared
        guard let defTex = device.makeTexture(descriptor: defDesc) else {
            return nil
        }
        var whiteBGRA: [UInt8] = [255, 255, 255, 255]
        defTex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &whiteBGRA, bytesPerRow: 4)
        self.templateDefaultTexture = defTex
    }

    /// Generates a seamless tileable 256x256 multi-frequency cold-pressed paper tooth texture
    /// (with mipmaps) so the Option-A Crayon shader renders authentic, non-repeating wax grain
    /// locked to physical paper coordinates at any zoom level (100%–800%+).
    private static func buildPaperGrainTexture(device: MTLDevice, commandQueue: MTLCommandQueue) -> MTLTexture? {
        let size = 256
        var pixels = [UInt8](repeating: 0, count: size * size)

        @inline(__always)
        func hash2D(_ ix: Int, _ iy: Int, _ period: Int, _ seed: UInt32) -> Float {
            let x = ((ix % period) + period) % period
            let y = ((iy % period) + period) % period
            var h = UInt32(x) &* 374761393 &+ UInt32(y) &* 668265263 &+ seed &* 1442695041
            h = (h ^ (h >> 13)) &* 1274126177
            h = h ^ (h >> 16)
            return Float(h & 0xFFFF) / 65535.0
        }

        @inline(__always)
        func tileValueNoise(_ u: Float, _ v: Float, period: Int, seed: UInt32) -> Float {
            let fx = u * Float(period)
            let fy = v * Float(period)
            let x0 = Int(floor(fx))
            let y0 = Int(floor(fy))
            let tx = fx - Float(x0)
            let ty = fy - Float(y0)
            let sx = tx * tx * (3.0 - 2.0 * tx)
            let sy = ty * ty * (3.0 - 2.0 * ty)
            let n00 = hash2D(x0, y0, period, seed)
            let n10 = hash2D(x0 + 1, y0, period, seed)
            let n01 = hash2D(x0, y0 + 1, period, seed)
            let n11 = hash2D(x0 + 1, y0 + 1, period, seed)
            let nx0 = n00 + (n10 - n00) * sx
            let nx1 = n01 + (n11 - n01) * sx
            return nx0 + (nx1 - nx0) * sy
        }

        for y in 0..<size {
            let v = Float(y) / Float(size)
            for x in 0..<size {
                let u = Float(x) / Float(size)
                // Multi-octave organic cold-pressed paper tooth (broad valleys + crisp micro fibers).
                let o1 = tileValueNoise(u, v, period: 16, seed: 11)
                let o2 = tileValueNoise(u, v, period: 32, seed: 37)
                let o3 = tileValueNoise(u, v, period: 64, seed: 73)
                let o4 = tileValueNoise(u, v, period: 128, seed: 131)
                let micro = hash2D(x, y, size, 251)
                let combined = o1 * 0.14 + o2 * 0.24 + o3 * 0.30 + o4 * 0.22 + micro * 0.10
                // Slight S-curve contrast so paper peaks catch wax crisply.
                let contrast = max(0.0, min(1.0, (combined - 0.18) / 0.64))
                let shaped = contrast * contrast * (3.0 - 2.0 * contrast)
                pixels[y * size + x] = UInt8(max(0, min(255, Int((shaped * 255.0).rounded()))))
            }
        }

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm,
            width: size,
            height: size,
            mipmapped: true
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        pixels.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress else { return }
            tex.replace(
                region: MTLRegionMake2D(0, 0, size, size),
                mipmapLevel: 0,
                withBytes: ptr,
                bytesPerRow: size
            )
        }
        // Generate mipmaps on GPU so zoomed-out crayon never shimmers or moires.
        if let cmd = commandQueue.makeCommandBuffer(),
           let blit = cmd.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()
        }
        return tex
    }

    // MARK: - Embedded Metal Shading Language (MSL) Source

    private static let mslSource: String = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float4x4 viewProjection;
        float4x4 modelTransform;
        float pixelsPerRefUnit;
        float extraAlpha;
        float pad0;
        float pad1;
    };

    inline float4 unpackRGBA8(uint packed) {
        float r = float(packed & 0xFFu) * (1.0f / 255.0f);
        float g = float((packed >> 8u) & 0xFFu) * (1.0f / 255.0f);
        float b = float((packed >> 16u) & 0xFFu) * (1.0f / 255.0f);
        float a = float((packed >> 24u) & 0xFFu) * (1.0f / 255.0f);
        return float4(r, g, b, a);
    }

    // =========================================================================
    // 1. Solid & Stencil-Highlighter Triangle Pipeline (Fountain, Brush, Marker, Tape, Arrows)
    // =========================================================================

    struct SolidVertexIn {
        float2 position;
        uint rgba8;
        uint flags;
    };

    struct SolidVertexOut {
        float4 position [[position]];
        float4 color;
        float2 paperPos;
    };

    vertex SolidVertexOut solid_vertex(
        uint vid [[vertex_id]],
        const device SolidVertexIn* vertices [[buffer(0)]],
        constant Uniforms& u [[buffer(1)]]
    ) {
        SolidVertexIn v = vertices[vid];
        float4 world = u.modelTransform * float4(v.position, 0.0f, 1.0f);
        SolidVertexOut out;
        out.position = u.viewProjection * world;
        float4 c = unpackRGBA8(v.rgba8);
        c.a *= u.extraAlpha;
        out.color = float4(c.rgb * c.a, c.a);
        out.paperPos = world.xy;
        return out;
    }

    fragment float4 solid_fragment(SolidVertexOut in [[stage_in]]) {
        return in.color;
    }

    #if HAS_TILE_BLEND
    fragment half4 highlighter_multiply_fragment(
        SolidVertexOut in [[stage_in]],
        half4 dst [[color(0)]],
        texture2d<half> templateTex [[texture(0)]],
        sampler samp [[sampler(0)]],
        constant Uniforms& u [[buffer(1)]]
    ) {
        half a = clamp(half(in.color.a), half(0.0h), half(1.0h));
        if (a <= half(0.002h)) {
            discard_fragment();
        }
        half3 srcRGB = clamp(half3(in.color.rgb) / a, half3(0.0h), half3(1.0h));

        float2 uv = float2(in.paperPos.x * u.pad0, in.paperPos.y * u.pad1);
        bool inPage = (uv.x >= 0.0f && uv.x <= 1.0f && uv.y >= 0.0f && uv.y <= 1.0f);
        half3 tplRGB = inPage ? templateTex.sample(samp, clamp(uv, 0.0f, 1.0f)).rgb : half3(1.0h);

        half dstA = clamp(dst.a, half(0.0h), half(1.0h));
        half3 baseRGB = dst.rgb + tplRGB * (half(1.0h) - dstA);

        // True Multiply on light paper/PDFs/images/text so dark ink & text stay crisp & dark;
        // smooth non-darkening lift on very dark paper templates so highlights remain visible.
        half luma = dot(baseRGB, half3(0.299h, 0.587h, 0.114h));
        half3 mulFactor = mix(half3(1.0h), srcRGB, a);
        half3 multiplied = baseRGB * mulFactor;
        half3 darkLift = baseRGB + srcRGB * a * (half(1.0h) - baseRGB);
        half darkMix = smoothstep(half(0.18h), half(0.36h), luma);
        half3 outRGB = mix(darkLift, multiplied, darkMix);
        return half4(outRGB, half(1.0h));
    }
    #endif

    // =========================================================================
    // 2. Stencil-Only Position Pass (Sticky-Note Clip Mask & Stencil-and-Cover Winding)
    // =========================================================================

    struct StencilPosOut {
        float4 position [[position]];
    };

    vertex StencilPosOut stencil_pos_vertex(
        uint vid [[vertex_id]],
        const device float2* positions [[buffer(0)]],
        constant Uniforms& u [[buffer(1)]]
    ) {
        float4 world = u.modelTransform * float4(positions[vid], 0.0f, 1.0f);
        StencilPosOut out;
        out.position = u.viewProjection * world;
        return out;
    }

    // =========================================================================
    // 3. Instanced Analytical-SDF Capsule Pipeline (Ballpoint, Lines, Shapes, Dashed/Dotted, Tables)
    // =========================================================================

    struct CapsuleInstance {
        float2 p0;
        float2 p1;
        float r0;
        float r1;
        float arcStart;
        float arcEnd;
        float dashPeriod;
        float dashOn;
        uint rgba8;
        uint flags;
    };

    struct CapsuleVertexOut {
        float4 position [[position]];
        float2 localPos;   // x along segment [0..segLen], y perpendicular
        float segLen;
        float r0;
        float r1;
        float arcStart;
        float dashPeriod;
        float dashOn;
        float aaWidth;
        float4 color;
    };

    vertex CapsuleVertexOut capsule_vertex(
        uint vid [[vertex_id]],
        uint iid [[instance_id]],
        const device CapsuleInstance* instances [[buffer(0)]],
        constant Uniforms& u [[buffer(1)]]
    ) {
        CapsuleInstance inst = instances[iid];
        float2 delta = inst.p1 - inst.p0;
        float segLen = length(delta);
        float2 dir = segLen > 1e-5f ? (delta / segLen) : float2(1.0f, 0.0f);
        float2 perp = float2(-dir.y, dir.x);

        // Compute scale factor of modelTransform so AA margin stays exact under scaling.
        float modelScale = max(
            length(float2(u.modelTransform[0].x, u.modelTransform[0].y)),
            length(float2(u.modelTransform[1].x, u.modelTransform[1].y))
        );
        float effPxPerUnit = max(0.05f, u.pixelsPerRefUnit * max(0.01f, modelScale));
        float aaRef = 1.15f / effPxPerUnit;
        float maxR = max(inst.r0, inst.r1);
        float pad = maxR + aaRef * 1.5f;

        // 6 vertices (2 triangles) per capsule quad.
        // Corner index in (xSign in {-1, +1}, ySign in {-1, +1}).
        const float2 corners[6] = {
            float2(-1.0f, -1.0f),
            float2( 1.0f, -1.0f),
            float2(-1.0f,  1.0f),
            float2(-1.0f,  1.0f),
            float2( 1.0f, -1.0f),
            float2( 1.0f,  1.0f)
        };
        float2 c = corners[vid];
        float lx = (c.x < 0.0f) ? (-pad) : (segLen + pad);
        float ly = c.y * pad;
        float2 refPos = inst.p0 + dir * lx + perp * ly;
        float4 world = u.modelTransform * float4(refPos, 0.0f, 1.0f);

        CapsuleVertexOut out;
        out.position = u.viewProjection * world;
        out.localPos = float2(lx, ly);
        out.segLen = segLen;
        out.r0 = inst.r0;
        out.r1 = inst.r1;
        out.arcStart = inst.arcStart;
        out.dashPeriod = inst.dashPeriod;
        out.dashOn = inst.dashOn;
        out.aaWidth = aaRef;
        float4 col = unpackRGBA8(inst.rgba8);
        col.a *= u.extraAlpha;
        out.color = col;
        return out;
    }

    fragment float4 capsule_fragment(CapsuleVertexOut in [[stage_in]]) {
        float t = in.segLen > 1e-5f ? clamp(in.localPos.x / in.segLen, 0.0f, 1.0f) : 0.0f;
        float closestX = t * in.segLen;
        float dx = in.localPos.x - closestX;
        float dy = in.localPos.y;
        float radius = mix(in.r0, in.r1, t);

        float dist;
        if (in.dashPeriod > 0.0f) {
            // Exact analytical round-capped dashes & circular dots along arc length.
            float s = in.arcStart + closestX;
            float period = in.dashPeriod;
            float onLen = max(0.0f, in.dashOn);
            float cycleIdx = floor(s / period);
            float phase = s - cycleIdx * period;
            // Distance to nearest "on" interval [0, onLen] in current or adjacent cycle.
            float sClamped;
            if (phase <= onLen) {
                sClamped = s;
            } else {
                float distPrev = phase - onLen;
                float distNext = period - phase;
                sClamped = (distPrev <= distNext)
                    ? (cycleIdx * period + onLen)
                    : ((cycleIdx + 1.0f) * period);
            }
            float dashDx = (s - sClamped) + dx;
            dist = length(float2(dashDx, dy)) - radius;
        } else {
            dist = length(float2(dx, dy)) - radius;
        }

        // Exact subpixel analytical anti-aliasing regardless of zoom (100%..2000%).
        float aa = max(in.aaWidth * 0.65f, 1e-5f);
        float coverage = 1.0f - smoothstep(-aa, aa, dist);
        if (coverage <= 0.002f) {
            discard_fragment();
        }
        float a = in.color.a * coverage;
        return float4(in.color.rgb * a, a);
    }

    // =========================================================================
    // 4. Option-A Metal GPU Vector Crayon Pipeline (World-Space Cold-Pressed Paper Tooth)
    // =========================================================================

    struct CrayonVertexIn {
        float2 position;
        float across;
        float strength;
        float tilt;
        float seed;
        uint rgba8;
        uint leadWidthPacked;
    };

    struct CrayonVertexOut {
        float4 position [[position]];
        float2 paperPos;
        float across;
        float strength;
        float tilt;
        float seed;
        float4 color;
        float leadWidth;
    };

    vertex CrayonVertexOut crayon_vertex(
        uint vid [[vertex_id]],
        const device CrayonVertexIn* vertices [[buffer(0)]],
        constant Uniforms& u [[buffer(1)]]
    ) {
        CrayonVertexIn v = vertices[vid];
        float4 world = u.modelTransform * float4(v.position, 0.0f, 1.0f);
        CrayonVertexOut out;
        out.position = u.viewProjection * world;
        // Lock paper tooth strictly to canonical reference paper coordinates so grain NEVER
        // swims, flickers, or blurs during zooming, panning, or lifting!
        out.paperPos = v.position;
        out.across = v.across;
        out.strength = v.strength;
        out.tilt = v.tilt;
        out.seed = v.seed;
        // V159 (P7): per-stroke lead width for the wax-particle spacing
        // (one decimal of fixed-point precision, see `packLeadWidth`).
        float lw = float(v.leadWidthPacked & 0xFFFFu) * 0.1f;
        out.leadWidth = lw > 0.05f ? lw : 1.0f;
        float4 col = unpackRGBA8(v.rgba8);
        col.a *= u.extraAlpha;
        out.color = col;
        return out;
    }

    inline float2 crayonHash22(float2 p) {
        float3 p3 = fract(float3(p.xyx) * float3(0.1031f, 0.1030f, 0.0973f));
        p3 += dot(p3, p3.yzx + 33.33f);
        return fract((p3.xx + p3.yz) * p3.zy);
    }

    inline float crayonWaxBlotchLayer(
        float2 pos, float cellScale, float seedOffset, float press, float edgeKeep
    ) {
        float2 p = pos / cellScale + float2(seedOffset * 1.37f, -seedOffset * 0.91f);
        float2 ip = floor(p);
        float2 fp = fract(p);
        float accum = 0.0f;
        float keepProb = mix(0.68f, 0.94f, press) * edgeKeep;
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                float2 cell = ip + float2(float(dx), float(dy));
                float2 h = crayonHash22(cell + float2(seedOffset * 7.13f, seedOffset * 3.71f));
                float2 h2 = crayonHash22(cell.yx + float2(19.3f, 41.7f));
                if (h2.x > keepProb) {
                    continue;
                }
                float2 center = float2(float(dx), float(dy)) + mix(0.14f, 0.86f, h);
                float d = length(fp - center);
                float radius = mix(0.40f, 0.58f, h2.y) * mix(0.88f, 1.05f, press);
                // Crisp-but-soft wax dab disc so overlapping circle boundaries remain clearly visible
                float blob = 1.0f - smoothstep(radius * 0.68f, radius, d);
                // Translucent per-circle wax density (~0.18-0.32 light, ~0.30-0.50 heavy)
                // so 2-4 overlapping dabs darken naturally without saturating into a flat block!
                float density = mix(0.17f, 0.31f, fract(h.x * 7.31f + h.y * 11.17f))
                              * mix(0.85f, 1.52f, press);
                float layerAlpha = clamp(blob * density, 0.0f, 0.54f);
                accum = 1.0f - (1.0f - accum) * (1.0f - layerAlpha);
            }
        }
        return accum;
    }

    fragment float4 crayon_fragment(
        CrayonVertexOut in [[stage_in]],
        texture2d<float> grainTex [[texture(0)]],
        sampler grainSampler [[sampler(0)]]
    ) {
        float absAcross = abs(in.across);
        if (absAcross >= 1.0f) {
            discard_fragment();
        }

        // Three-octave rotated paper tooth sampling in canonical paper space (720pt = A5 width).
        float2 uv1 = in.paperPos * (1.0f / 20.0f) + float2(in.seed * 0.13f, in.seed * 0.29f);
        float2 rotPos = float2(
            in.paperPos.x * 0.7986f - in.paperPos.y * 0.6018f,
            in.paperPos.x * 0.6018f + in.paperPos.y * 0.7986f
        );
        float2 uv2 = rotPos * (1.0f / 8.5f) + float2(in.seed * 0.41f, -in.seed * 0.19f);
        float2 rotPos3 = float2(
            in.paperPos.x * 0.4226f + in.paperPos.y * 0.9063f,
            -in.paperPos.x * 0.9063f + in.paperPos.y * 0.4226f
        );
        float2 uv3 = rotPos3 * (1.0f / 4.2f) + float2(-in.seed * 0.27f, in.seed * 0.37f);

        float gCoarse = grainTex.sample(grainSampler, uv1).r;
        float gFine = grainTex.sample(grainSampler, uv2).r;
        float gMicro = grainTex.sample(grainSampler, uv3).r;

        float strength = clamp(in.strength, 0.0f, 1.0f);
        float tilt = clamp(in.tilt, 0.0f, 1.0f);
        float press = pow(strength, 0.75f);

        float leadWidth = clamp(in.leadWidth, 0.4f, 12.0f);
        float wideMask = smoothstep(3.6f, 5.2f, leadWidth);

        // 1. KLEIN (<= ~3.6 pt): Crisp stippled paper-grain dots even at maximum pressure
        // (NEVER turns into a solid Fineliner line when pressing hard!).
        float tooth = gCoarse * 0.16f + gFine * 0.44f + gMicro * 0.40f;
        float thinFloor = mix(0.28f, 0.36f, smoothstep(1.0f, 4.0f, leadWidth));
        float tiltAtten = mix(0.10f, 0.03f, press) * tilt;
        // Cap waxFill at 0.72 so crisp white paper pores ALWAYS remain visible at 100% press.
        float waxFill = clamp(mix(thinFloor, 0.72f, pow(press, 0.82f)) * (1.0f - tiltAtten), 0.0f, 0.74f);
        float threshold = 1.0f - waxFill;
        float soft = mix(0.085f, 0.042f, press);
        float finePigment = smoothstep(threshold - soft, threshold + soft * 0.65f, tooth);
        float fineEdgeCrumble = (0.54f - tooth) * mix(0.28f, 0.16f, press);
        float fineEdgeMask = 1.0f - smoothstep(0.66f, 1.0f, absAcross + fineEdgeCrumble);
        fineEdgeMask *= (1.0f - smoothstep(0.965f, 1.0f, absAcross));
        float fineCoverage = clamp(finePigment * mix(0.54f, 0.96f, press), 0.0f, 0.96f) * fineEdgeMask;

        // 2. GROSS (>= ~5.2 pt): Field of overlapping translucent circular wax blotches with
        // visibly darker lens intersections and organic circular scalloped edges.
        float blotchScaleA = mix(3.5f, 4.3f, smoothstep(4.5f, 9.5f, leadWidth));
        float blotchScaleB = blotchScaleA * 0.83f;
        float blotchScaleC = blotchScaleA * 1.17f;
        // Taper circle survival probability near the stroke edge so individual round dabs
        // bulge organically without a hard flat ribbon clip.
        float edgeKeep = 1.0f - smoothstep(0.38f, 0.92f, absAcross);
        float blotchA = crayonWaxBlotchLayer(in.paperPos, blotchScaleA, in.seed * 0.11f, press, edgeKeep);
        float blotchB = crayonWaxBlotchLayer(rotPos, blotchScaleB, -in.seed * 0.17f + 5.3f, press, edgeKeep);
        float blotchC = crayonWaxBlotchLayer(rotPos3, blotchScaleC, in.seed * 0.23f + 11.7f, press, edgeKeep);
        float blotchStack = 1.0f - (1.0f - blotchA) * (1.0f - blotchB) * (1.0f - blotchC * 0.78f);
        float innerTooth = mix(0.84f, 1.05f, mix(gFine, gMicro, 0.45f));
        float blotchSoftClip = 1.0f - smoothstep(0.95f, 1.0f, absAcross);
        float blotchCoverage = clamp(blotchStack * innerTooth * (1.0f - tiltAtten * 0.6f), 0.0f, 0.94f) * blotchSoftClip;

        float coverage = mix(fineCoverage, blotchCoverage, wideMask);
        float a = clamp(in.color.a * coverage, 0.0f, 1.0f);
        if (a <= 0.004f) {
            discard_fragment();
        }
        return float4(in.color.rgb * a, a);
    }

    // =========================================================================
    // 5. Textured Quad Pipeline (Images, Text Boxes, Collapsed Sticky Notes)
    // =========================================================================

    struct TexQuadVertexIn {
        float2 position;
        float2 uv;
    };

    struct TexQuadVertexOut {
        float4 position [[position]];
        float2 uv;
        float alpha;
    };

    vertex TexQuadVertexOut tex_quad_vertex(
        uint vid [[vertex_id]],
        const device TexQuadVertexIn* vertices [[buffer(0)]],
        constant Uniforms& u [[buffer(1)]]
    ) {
        TexQuadVertexIn v = vertices[vid];
        float4 world = u.modelTransform * float4(v.position, 0.0f, 1.0f);
        TexQuadVertexOut out;
        out.position = u.viewProjection * world;
        out.uv = v.uv;
        out.alpha = u.extraAlpha;
        return out;
    }

    fragment float4 tex_quad_fragment(
        TexQuadVertexOut in [[stage_in]],
        texture2d<float> tex [[texture(0)]],
        sampler samp [[sampler(0)]]
    ) {
        float4 c = tex.sample(samp, in.uv);
        return c * in.alpha;
    }

    // =========================================================================
    // 6. Fullscreen GPU Backdrop Blit Pipeline (Smart On-GPU Cache for >2500-stroke pages)
    // =========================================================================

    struct BlitOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex BlitOut blit_vertex(uint vid [[vertex_id]]) {
        const float2 pos[3] = {
            float2(-1.0f, -1.0f),
            float2( 3.0f, -1.0f),
            float2(-1.0f,  3.0f)
        };
        const float2 uv[3] = {
            float2(0.0f, 1.0f),
            float2(2.0f, 1.0f),
            float2(0.0f, -1.0f)
        };
        BlitOut out;
        out.position = float4(pos[vid], 0.0f, 1.0f);
        out.uv = uv[vid];
        return out;
    }

    fragment float4 blit_fragment(
        BlitOut in [[stage_in]],
        texture2d<float> tex [[texture(0)]],
        sampler samp [[sampler(0)]]
    ) {
        return tex.sample(samp, in.uv);
    }
    """
}
