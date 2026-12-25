import AsyncGraphics
import CoreGraphics
import PixelColor

extension Graphic {
    /// Slices the image into equally tall bands, and selects one color from each, from top to bottom.
    ///
    /// The most colorful pixel of each band is used, unless those colors are too alike.
    /// Then color groups are chosen together instead, which lets muted and finely mixed colors in.
    ///
    /// For live tracking, pass the previous result in `previous`. The palette then only changes
    /// once the variety passes the threshold by `varietyMargin`, and close color groups are kept.
    /// - Parameter varietyThreshold: Vivid colors with less variety than this are replaced. `0.0` always uses vivid colors.
    public func bandKeyColors(
        count: Int = 5,
        varietyThreshold: CGFloat = 0.28,
        varietyMargin: CGFloat = 0.04,
        previous: BandKeyColors? = nil
    ) async throws -> BandKeyColors {
        // Every combination of color groups is compared.
        precondition((1...6).contains(count))
        precondition(varietyThreshold.isFinite && varietyMargin.isFinite && varietyMargin >= 0)
        try Task.checkCancellation()

        let vivid = BandKeyColorSelection.vividSamples(
            from: try await fitted(in: 100).pixelColors, count: count
        )
        let variety = BandKeyColorSelection.variety(of: vivid)
        let threshold = switch previous?.palette {
        case .vivid: varietyThreshold - varietyMargin
        case .distinct: varietyThreshold + varietyMargin
        case nil: varietyThreshold
        }
        guard varietyThreshold > 0, variety < threshold else {
            return BandKeyColors(palette: .vivid, samples: vivid, variety: variety)
        }

        // Finely mixed colors blend together at a lower resolution.
        let detailed = try await fitted(in: 480)
        let channels = try await detailed.channels
        let samples = try BandKeyColorSelection.distinctSamples(
            from: channels,
            width: Int(detailed.width),
            height: Int(detailed.height),
            count: count,
            previousSamples: previous?.palette == .distinct ? previous?.samples ?? [] : []
        )
        return BandKeyColors(palette: .distinct, samples: samples, variety: variety)
    }

    private func fitted(in length: CGFloat) async throws -> Graphic {
        let scale = length / max(width, height)
        guard scale < 1 else { return self }
        return try await resized(
            to: CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded())),
            interpolation: .lanczos
        )
    }
}
