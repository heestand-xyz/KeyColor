import CoreGraphics
import Foundation
import PixelColor

enum BandKeyColorSelection {
    private typealias Lab = SIMD3<Double>

    /// A population-weighted color group in one band.
    private struct Group {
        var lab: Lab
        var share: Double
        var location: CGPoint
        var score: Double
    }

    private struct Bin {
        var sum: Lab
        var count: Double
        /// The first pixel in the bin.
        let pixel: Int
        var lab: Lab { sum / count }
    }

    private static let groupCount = 8
    private static let minimumShare = 0.03
    private static let minimumLightness = 0.25
    /// Colors closer than this look the same.
    private static let noticeableDistance = 0.02

    // MARK: - Vivid

    static func vividSamples(from rows: [[PixelColor]], count: Int) -> [KeyColorSample] {
        (0..<count).compactMap { band in
            var best: KeyColorSample?
            var bestScore: CGFloat = -1
            for y in (band * rows.count / count)..<((band + 1) * rows.count / count) {
                for (x, color) in rows[y].enumerated() {
                    // Plain saturation peaks in near black pixels, so weigh it by brightness.
                    // Every band keeps a color, even when it is gray.
                    let score = color.saturation * color.brightness
                    guard score > bestScore else { continue }
                    bestScore = score
                    best = KeyColorSample(color: color, location: CGPoint(
                        x: (CGFloat(x) + 0.5) / CGFloat(rows[y].count),
                        y: (CGFloat(y) + 0.5) / CGFloat(rows.count)
                    ))
                }
            }
            return best
        }
    }

    /// Normalized to five bands, so a threshold works for any count.
    static func variety(of samples: [KeyColorSample]) -> CGFloat {
        guard !samples.isEmpty else { return 0 }
        let labs = samples.map { lab(red: $0.color.red, green: $0.color.green, blue: $0.color.blue) }
        let sum = labs.indices.reduce(0.0) { sum, index in
            let closest = labs.indices.reduce(Double.infinity) {
                $1 == index ? $0 : min($0, distance(labs[index], labs[$1]))
            }
            return sum + min(closest, 0.12)
        }
        return CGFloat(sum * 5 / Double(samples.count))
    }

    // MARK: - Distinct

    static func distinctSamples(
        from channels: [CGFloat],
        width: Int,
        height: Int,
        count: Int,
        previousSamples: [KeyColorSample]
    ) throws -> [KeyColorSample] {
        var bands: [[Group]] = []
        for band in 0..<count {
            try Task.checkCancellation()
            var groups = groups(
                from: channels, width: width, height: height,
                rows: (band * height / count)..<((band + 1) * height / count)
            )
            guard !groups.isEmpty else { continue }
            if previousSamples.count == count {
                // Keep a group between live frames, unless another one is clearly better.
                let color = previousSamples[band].color
                let previous = lab(red: color.red, green: color.green, blue: color.blue)
                for index in groups.indices where distance(groups[index].lab, previous) < 0.06 {
                    groups[index].score += 0.03
                }
            }
            bands.append(groups)
        }
        return bestCombination(of: bands).map { group in
            KeyColorSample(color: color(group.lab), location: group.location)
        }
    }

    /// Clusters the colors of a band, leaving out tiny and near black groups.
    private static func groups(from channels: [CGFloat], width: Int, height: Int, rows: Range<Int>) -> [Group] {
        let bins = bins(from: channels, width: width, rows: rows)
        guard let mostColorful = bins.max(by: { chroma($0.lab) < chroma($1.lab) }) else { return [] }
        let labs = bins.map(\.lab)

        // Start from colors that are far apart.
        var centers = [mostColorful.lab]
        var closest = labs.map { distance($0, centers[0]) }
        while centers.count < groupCount, let farthest = closest.indices.max(by: { closest[$0] < closest[$1] }),
              closest[farthest] > 0 {
            centers.append(labs[farthest])
            for index in labs.indices {
                closest[index] = min(closest[index], distance(labs[index], labs[farthest]))
            }
        }

        var counts: [Double] = []
        for _ in 0..<12 {
            var sums = [Lab](repeating: .zero, count: centers.count)
            counts = [Double](repeating: 0, count: centers.count)
            for (index, bin) in bins.enumerated() {
                let center = nearest(to: labs[index], in: centers)
                sums[center] += bin.sum
                counts[center] += bin.count
            }
            for index in centers.indices where counts[index] > 0 {
                centers[index] = sums[index] / counts[index]
            }
        }

        let total = counts.reduce(0, +)
        let groups = centers.indices.compactMap { index -> Group? in
            let share = counts[index] / total
            guard share >= minimumShare else { return nil }
            let pixel = bins[nearest(to: centers[index], in: labs)].pixel
            return Group(
                lab: centers[index],
                share: share,
                location: CGPoint(
                    x: (CGFloat(pixel % width) + 0.5) / CGFloat(width),
                    y: (CGFloat(pixel / width) + 0.5) / CGFloat(height)
                ),
                // A fourth root keeps a visible minority color competitive with broad backgrounds.
                score: chroma(centers[index]) * pow(share, 0.25)
            )
        }
        let light = groups.filter { $0.lab.x > minimumLightness }
        return light.isEmpty ? groups : light
    }

    /// Merges nearly identical pixels, as clustering every pixel is slow.
    private static func bins(from channels: [CGFloat], width: Int, rows: Range<Int>) -> [Bin] {
        var bins: [Bin] = []
        var indices: [Int: Int] = [:]
        // Every third pixel is enough to represent a band, unless the image is tiny.
        let step = rows.count * width > 3000 ? 3 : 1
        for pixel in stride(from: rows.lowerBound * width, to: rows.upperBound * width, by: step) {
            let red = channels[pixel * 4], green = channels[pixel * 4 + 1], blue = channels[pixel * 4 + 2]
            guard red.isFinite, green.isFinite, blue.isFinite, channels[pixel * 4 + 3] > 0 else { continue }
            let lab = lab(red: red, green: green, blue: blue)
            let key = Int((lab.x * 32).rounded()) * 1_000_000
                + (Int((lab.y * 64).rounded()) + 500) * 1000 + Int((lab.z * 64).rounded()) + 500
            if let index = indices[key] {
                bins[index].sum += lab
                bins[index].count += 1
            } else {
                indices[key] = bins.count
                bins.append(Bin(sum: lab, count: 1, pixel: pixel))
            }
        }
        return bins
    }

    /// Finds the group in each band that together are the most vivid, and different from each other.
    private static func bestCombination(of bands: [[Group]]) -> [Group] {
        let groups = bands.flatMap { $0 }
        let total = groups.count
        let distances = groups.flatMap { group in groups.map { min(distance(group.lab, $0.lab), 0.15) } }
        var ranges: [Range<Int>] = []
        for band in bands {
            let start = ranges.last?.upperBound ?? 0
            ranges.append(start..<(start + band.count))
        }
        var best: [Int] = []
        var bestScore = -Double.infinity
        var current = [Int](repeating: 0, count: bands.count)

        func search(_ band: Int, score: Double) {
            guard band < bands.count else {
                var score = score
                for first in current {
                    var closest = 0.15
                    for second in current where second != first {
                        closest = min(closest, distances[first * total + second])
                    }
                    score += 1.5 * closest
                }
                if score > bestScore {
                    bestScore = score
                    best = current
                }
                return
            }
            for index in ranges[band] {
                current[band] = index
                search(band + 1, score: score + groups[index].score)
            }
        }
        search(0, score: 0)
        return best.map { groups[$0] }
    }

    // MARK: - Location

    struct Pixels {
        let channels: [CGFloat]
        let width: Int
        let height: Int
    }

    /// Moves each sample to the pixel in its band with the nearest color, in any of the images.
    static func locate(_ samples: [KeyColorSample], in images: [Pixels], count: Int) throws -> [KeyColorSample] {
        try samples.map { sample in
            let target = lab(red: sample.color.red, green: sample.color.green, blue: sample.color.blue)
            let band = min(max(Int(sample.location.y * CGFloat(count)), 0), count - 1)
            var location = sample.location
            var bestCost = Double.infinity
            for image in images {
                try Task.checkCancellation()
                for y in (band * image.height / count)..<((band + 1) * image.height / count) {
                    for x in 0..<image.width {
                        let pixel = (y * image.width + x) * 4
                        let red = image.channels[pixel]
                        let green = image.channels[pixel + 1]
                        let blue = image.channels[pixel + 2]
                        guard red.isFinite, green.isFinite, blue.isFinite, image.channels[pixel + 3] > 0 else { continue }
                        let candidate = CGPoint(
                            x: (CGFloat(x) + 0.5) / CGFloat(image.width),
                            y: (CGFloat(y) + 0.5) / CGFloat(image.height)
                        )
                        // Among colors that look the same, stay close to the previous location.
                        let difference = max(distance(target, lab(red: red, green: green, blue: blue)), noticeableDistance)
                        let offset = hypot(candidate.x - sample.location.x, candidate.y - sample.location.y)
                        let cost = difference + noticeableDistance * Double(offset)
                        guard cost < bestCost else { continue }
                        bestCost = cost
                        location = candidate
                    }
                }
            }
            return KeyColorSample(color: sample.color, location: location)
        }
    }

    // MARK: - Color

    private static func nearest(to lab: Lab, in labs: [Lab]) -> Int {
        var nearest = 0
        var nearestDistance = Double.infinity
        for index in labs.indices {
            let distance = distance(lab, labs[index])
            if distance < nearestDistance {
                nearestDistance = distance
                nearest = index
            }
        }
        return nearest
    }

    private static func chroma(_ lab: Lab) -> Double {
        (lab.y * lab.y + lab.z * lab.z).squareRoot()
    }

    /// Hue and chroma differences count more than lightness.
    private static func distance(_ lhs: Lab, _ rhs: Lab) -> Double {
        let delta = lhs - rhs
        return (0.35 * delta.x * delta.x + delta.y * delta.y + delta.z * delta.z).squareRoot()
    }

    /// Converts sRGB to the perceptual OKLab color space.
    private static func lab(red: CGFloat, green: CGFloat, blue: CGFloat) -> Lab {
        let r = linear(red), g = linear(green), b = linear(blue)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return Lab(
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    private static func color(_ lab: Lab) -> PixelColor {
        let l = pow(lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z, 3)
        let m = pow(lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z, 3)
        let s = pow(lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z, 3)
        return PixelColor(
            red: encoded(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
            green: encoded(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
            blue: encoded(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
        )
    }

    /// Values above one are kept for HDR.
    private static func linear(_ value: CGFloat) -> Double {
        let value = max(Double(value), 0)
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func encoded(_ value: Double) -> CGFloat {
        let value = max(value, 0)
        return CGFloat(value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055)
    }
}
