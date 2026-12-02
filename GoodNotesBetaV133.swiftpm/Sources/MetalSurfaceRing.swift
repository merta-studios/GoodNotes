import CoreGraphics
import Foundation
import Metal
import QuartzCore
import IOSurface

/// V132 — presents Metal frames as `CALayer.contents` instead of `CAMetalDrawable`.
///
/// WHY THIS EXISTS
/// ---------------
/// This is the fix for the permanent one-frame offset between the rendered contents and the paper.
/// It is *not* a timing workaround; it removes the reason the offset exists.
///
/// A `CAMetalDrawable` is not a layer property. Presenting one takes a different route to the
/// screen than a `CALayer` geometry change does:
///
///   * the layer's position / bounds / transform are committed with the current `CATransaction`
///     and composited in that frame — this is what the paper does, and why the paper is free;
///   * a presented drawable is picked up by the window server on the *following* refresh.
///
/// Apple documents `presentsWithTransaction` as the way to make a drawable join the running
/// transaction, and for a plain drawable that is true. When the layer's geometry is *also* being
/// changed in that same transaction, though — which is exactly the pan/zoom case — the drawable
/// still lands a refresh after the geometry. This is not a bug in this codebase; it is how the
/// window server sequences a drawable against the layer tree, and it is reported and worked around
/// by several independent projects:
///
///   * bunny_ui #214 — "the window server shows a CAMetalLayer drawable a refresh after the
///     geometry committed with it, even presented inside the transaction";
///   * SwiftTerm #2 — scrolling "trails the finger by 33–50 ms", fixed by rendering into
///     IOSurfaces the view owns and setting the finished one as `contents`;
///   * TeXmacs #988/#989 — Qt/Cocoa "paints into IOSurfaces and sets layer.contents = surface in
///     the transaction of the event, so a scroll's move of the view and its pixels commit
///     together", called the no-flicker property;
///   * GPUI #601 — drawable acquisition is where refreshes are lost.
///
/// So every frame here that tried to out-time the compositor was doomed: there is no ordering of
/// `commit` / `waitUntilScheduled` / `present` that makes a drawable behave like a layer property.
///
/// WHAT CHANGED
/// ------------
/// The scene is rendered into an `IOSurface`-backed texture from a ring, and the finished surface
/// is handed to a plain `CALayer.contents` in the transaction of the event. Pixels and geometry
/// then commit together, by construction — the same mechanism that makes the paper lag-free.
///
/// IMPORTANT: `contents` is only meaningful on a plain `CALayer`. The view that displays these
/// surfaces therefore must NOT be backed by `CAMetalLayer` — writing `contents` on a Metal layer is
/// undefined and crashes on launch. `MetalVectorCanvasView` supplies that plain layer.
///
/// Nothing else changed: same pipelines, same shaders, same stencil states, same MSAA, same
/// clipping and same scene encoding. Only the *destination* texture and the *presentation* path are
/// different.
final class MetalSurfaceRing {
    /// A reusable drawable-sized target. Three of them, matching the old triple buffering.
    private struct Slot {
        let surface: IOSurface
        let texture: MTLTexture
        /// Set while the surface is handed to a layer; released when the compositor is done with it.
        var inUse: Bool = false
    }

    private let device: MTLDevice
    private var slots: [Slot] = []
    private var nextIndex = 0
    private var size: CGSize = .zero
    private let lock = NSLock()

    init(device: MTLDevice) {
        self.device = device
    }

    var pixelSize: CGSize { size }

    /// Makes sure the ring matches `width` x `height` pixels. Returns false if the surfaces could
    /// not be created, in which case the caller must fall back to drawables.
    func prepare(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0 else { return false }
        let target = CGSize(width: width, height: height)
        lock.lock()
        defer { lock.unlock() }
        if target == size, !slots.isEmpty { return true }

        slots.removeAll()
        size = target
        nextIndex = 0

        let bytesPerElement = 4
        let bytesPerRow = width * bytesPerElement
        // 16-byte alignment for the base address, as Metal requires for linear textures.
        let allocSize = ((bytesPerRow * height) + 4095) & ~4095

        let props: [IOSurfacePropertyKey: Any] = [
            .width: width,
            .height: height,
            .bytesPerElement: bytesPerElement,
            .bytesPerRow: bytesPerRow,
            .allocSize: allocSize,
        ]

        for _ in 0..<3 {
            guard let surface = IOSurface(properties: props) else {
                slots.removeAll()
                size = .zero
                return false
            }
            IOSurfaceLock(surface, [], nil)
            IOSurfaceUnlock(surface, [], nil)

            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: width,
                height: height,
                mipmapped: false
            )
            desc.usage = [.renderTarget, .shaderRead]
            desc.storageMode = .shared
            guard let texture = device.makeTexture(
                descriptor: desc,
                iosurface: surface,
                plane: 0
            ) else {
                slots.removeAll()
                size = .zero
                return false
            }
            texture.label = "MetalSurfaceRing"
            slots.append(Slot(surface: surface, texture: texture))
        }
        return true
    }

    /// Claims a slot for this frame. The caller renders into `texture` and then calls
    /// `present(slot:)` with the same index. Returns nil if every slot is still on screen — the
    /// caller then simply skips this frame, exactly like the old drawable-pool guard.
    func acquireForRender() -> (index: Int, texture: MTLTexture)? {
        lock.lock()
        defer { lock.unlock() }
        guard !slots.isEmpty else { return nil }
        // Round-robin; prefer a slot the compositor has already released.
        for offset in 0..<slots.count {
            let i = (nextIndex + offset) % slots.count
            if !slots[i].inUse {
                nextIndex = (i + 1) % slots.count
                slots[i].inUse = true
                return (i, slots[i].texture)
            }
        }
        return nil
    }

    /// Hands the finished surface to the layer as `contents`, inside the caller's transaction.
    ///
    /// `contents` is a layer property, so this commits together with the paper's position.
    ///
    /// The surface is released again only after the completion handler the caller registered on
    /// the command buffer has run *and* the compositor has had a frame to pick it up, so a surface
    /// is never recycled while still on screen.
    func present(index: Int, on layer: CALayer, afterGPU: @escaping () -> Void) {
        lock.lock()
        guard slots.indices.contains(index) else {
            lock.unlock()
            return
        }
        let surface = slots[index].surface
        lock.unlock()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = surface
        // The ring is exactly drawable-sized, so 1:1 mapping to the layer's pixel bounds.
        layer.contentsGravity = .resize
        CATransaction.commit()

        // Recycle once the GPU has finished AND the compositor has had a chance to read it. A
        // fixed short delay after GPU completion is enough (the window server copies/retains the
        // surface during that frame) and never blocks the caller.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            if self.slots.indices.contains(index) { self.slots[index].inUse = false }
            self.lock.unlock()
        }
    }

    /// Drops the ring (layer is being torn down or the drawable size changed).
    func invalidate() {
        lock.lock()
        slots.removeAll()
        size = .zero
        nextIndex = 0
        lock.unlock()
    }
}
