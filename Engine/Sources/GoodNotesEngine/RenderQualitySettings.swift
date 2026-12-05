import Foundation

/// Session-only rendering controls. They change the drawing representation,
/// never `InkStroke.samples`, so editing/selection/erasing keep the full input.
public struct RenderQualitySettings: Equatable, Hashable {
    public static let `default` = RenderQualitySettings()

    public let pointDetailPercent: Int
    public let pencilGrainPercent: Int
    public let tileResolutionPercent: Int

    public init(pointDetailPercent: Int = 100,
         pencilGrainPercent: Int = 100,
         tileResolutionPercent: Int = 100) {
        self.pointDetailPercent = Self.snapped(pointDetailPercent, minimum: 25)
        self.pencilGrainPercent = Self.snapped(pencilGrainPercent, minimum: 10)
        self.tileResolutionPercent = Self.snapped(tileResolutionPercent, minimum: 50)
    }

    public var pointDetailScale: Double { Double(pointDetailPercent) / 100 }
    public var pencilGrainScale: Double { Double(pencilGrainPercent) / 100 }
    public var tileResolutionScale: Double { Double(tileResolutionPercent) / 100 }

    public var shortDescription: String {
        "Punkte \(pointDetailPercent)% · Bleistiftkorn \(pencilGrainPercent)% · Tile-Pixel \(tileResolutionPercent)%"
    }

    /// A simple, explicit comparison key for the diagnostic's tested presets.
    /// It is not a claim that the three visual dimensions are perceptually equal.
    public var totalQualityPercent: Int {
        pointDetailPercent + pencilGrainPercent + tileResolutionPercent
    }

    private static func snapped(_ value: Int, minimum: Int) -> Int {
        let clamped = min(100, max(minimum, value))
        return min(100, max(minimum, (clamped / 5) * 5))
    }
}
