import Foundation

/// Session-only rendering controls. They change the drawing representation,
/// never `InkStroke.samples`, so editing/selection/erasing keep the full input.
struct RenderQualitySettings: Equatable, Hashable {
    static let `default` = RenderQualitySettings()

    let pointDetailPercent: Int
    let pencilGrainPercent: Int
    let tileResolutionPercent: Int

    init(pointDetailPercent: Int = 100,
         pencilGrainPercent: Int = 100,
         tileResolutionPercent: Int = 100) {
        self.pointDetailPercent = Self.snapped(pointDetailPercent, minimum: 25)
        self.pencilGrainPercent = Self.snapped(pencilGrainPercent, minimum: 10)
        self.tileResolutionPercent = Self.snapped(tileResolutionPercent, minimum: 50)
    }

    var pointDetailScale: Double { Double(pointDetailPercent) / 100 }
    var pencilGrainScale: Double { Double(pencilGrainPercent) / 100 }
    var tileResolutionScale: Double { Double(tileResolutionPercent) / 100 }

    var shortDescription: String {
        "Punkte \(pointDetailPercent)% · Bleistiftkorn \(pencilGrainPercent)% · Tile-Pixel \(tileResolutionPercent)%"
    }

    /// A simple, explicit comparison key for the diagnostic's tested presets.
    /// It is not a claim that the three visual dimensions are perceptually equal.
    var totalQualityPercent: Int {
        pointDetailPercent + pencilGrainPercent + tileResolutionPercent
    }

    private static func snapped(_ value: Int, minimum: Int) -> Int {
        let clamped = min(100, max(minimum, value))
        return min(100, max(minimum, (clamped / 5) * 5))
    }
}
