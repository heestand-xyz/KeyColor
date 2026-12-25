import CoreGraphics

/// One color from each of a number of equally tall, stacked slices of an image, from top to bottom.
public struct BandKeyColors: Equatable, Sendable {
    public enum Palette: Sendable {
        /// The most colorful pixel in each band.
        case vivid
        /// Color groups chosen together, to be vivid and different from each other.
        case distinct
    }

    public let palette: Palette
    public let samples: [KeyColorSample]

    /// How different each vivid color is from its closest match, from `0.0` *(all alike)* to `0.6`.
    public let variety: CGFloat

    public init(palette: Palette, samples: [KeyColorSample], variety: CGFloat) {
        self.palette = palette
        self.samples = samples
        self.variety = variety
    }
}
