import Foundation

/// The geometry of MediaPipe's hand landmarker, rebuilt so the Core ML models track hands exactly as MediaPipe did:
/// palm anchors and their decoding, weighted suppression, the rotated hand region drawn from a palm or from the
/// last landmarks, and the projection of the landmark model's output back into the picture.
/// Source of every constant: https://github.com/google-ai-edge/mediapipe/tree/master/mediapipe/tasks/cc/vision/hand_landmarker
public enum HandGeometry {
    public static let detectorSize = 192
    public static let landmarkSize = 224
    public static let anchorCount = 2016
    public static let valuesPerAnchor = 18
    public static let palmPoints = 7

    /// The detector's 2016 anchor centres, in its input's 0 to 1 coordinates: two per cell of a 24 by 24 grid
    /// (stride 8), then six per cell of a 12 by 12 grid (three layers at stride 16). All anchors are 1 by 1.
    public static let anchors: [(x: Double, y: Double)] = {
        var anchors: [(x: Double, y: Double)] = []
        for (cells, perCell) in [(24, 2), (12, 6)] {
            for row in 0..<cells {
                for column in 0..<cells {
                    let centre = (x: (Double(column) + 0.5) / Double(cells), y: (Double(row) + 0.5) / Double(cells))
                    anchors += Array(repeating: centre, count: perCell)
                }
            }
        }
        return anchors
    }()

    /// A rotated rectangle in picture coordinates (0 to 1 on each axis). Rotation is in radians, clockwise on the
    /// picture (y points down), 0 when the hand points up.
    public struct Region: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double
        public var rotation: Double

        public init(x: Double, y: Double, width: Double, height: Double, rotation: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.rotation = rotation
        }
    }

    /// One palm found by the detector: its box (centre and size), its seven points, and its score (0 to 1).
    public struct Palm: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double
        public var points: [[Double]]
        public var score: Double
    }

    /// The palms scoring at least `threshold`, in the detector input's 0 to 1 coordinates. `boxes` holds 18 values
    /// per anchor (box centre, size, then seven points, in input pixels from the anchor) and `scores` one raw logit.
    public static func palms(boxes: [Float], scores: [Float], threshold: Double) -> [Palm] {
        let scale = Double(detectorSize)
        var found: [Palm] = []
        for index in 0..<anchorCount {
            let score = 1 / (1 + exp(-min(max(Double(scores[index]), -100), 100)))
            guard score >= threshold else { continue }
            let raw = boxes[(index * valuesPerAnchor)..<((index + 1) * valuesPerAnchor)].map(Double.init)
            let anchor = anchors[index]
            let points = (0..<palmPoints).map { point in
                [raw[raw.startIndex + 4 + point * 2] / scale + anchor.x, raw[raw.startIndex + 5 + point * 2] / scale + anchor.y]
            }
            found.append(Palm(
                x: raw[raw.startIndex] / scale + anchor.x, y: raw[raw.startIndex + 1] / scale + anchor.y,
                width: raw[raw.startIndex + 2] / scale, height: raw[raw.startIndex + 3] / scale, points: points, score: score
            ))
        }
        return found
    }

    /// MediaPipe's weighted suppression: the best palm absorbs every palm overlapping it by more than `overlap`
    /// (intersection over union), its box and points becoming their score-weighted mean.
    public static func suppress(_ palms: [Palm], overlap: Double = 0.3) -> [Palm] {
        var remaining = palms.sorted { $0.score > $1.score }
        var kept: [Palm] = []
        while !remaining.isEmpty {
            let best = remaining.removeFirst()
            let overlapping = remaining.indices.filter { intersectionOverUnion(box(of: best), box(of: remaining[$0])) > overlap }
            let group = [best] + overlapping.map { remaining[$0] }
            for index in overlapping.reversed() { remaining.remove(at: index) }
            let total = group.map(\.score).reduce(0, +)
            func mean(_ value: (Palm) -> Double) -> Double { group.map { value($0) * $0.score }.reduce(0, +) / total }
            kept.append(Palm(
                x: mean(\.x), y: mean(\.y), width: mean(\.width), height: mean(\.height),
                points: (0..<palmPoints).map { point in [mean { $0.points[point][0] }, mean { $0.points[point][1] }] },
                score: best.score
            ))
        }
        return kept
    }

    /// Where a picture of `width` by `height` sits inside the square detector input when fitted with borders:
    /// the share of the input each border takes, horizontally and vertically.
    public static func letterbox(width: Double, height: Double) -> (x: Double, y: Double) {
        width >= height ? (0, (1 - height / width) / 2) : ((1 - width / height) / 2, 0)
    }

    /// A palm moved from the letterboxed detector input into picture coordinates.
    public static func removeLetterbox(_ palm: Palm, border: (x: Double, y: Double)) -> Palm {
        let spanX = 1 - 2 * border.x, spanY = 1 - 2 * border.y
        return Palm(
            x: (palm.x - border.x) / spanX, y: (palm.y - border.y) / spanY,
            width: palm.width / spanX, height: palm.height / spanY,
            points: palm.points.map { [($0[0] - border.x) / spanX, ($0[1] - border.y) / spanY] }, score: palm.score
        )
    }

    /// The hand region around a palm: turned so the wrist-to-middle-knuckle line points up, moved half a palm
    /// toward the fingers, squared on its long side and grown 2.6 times.
    public static func region(palm: Palm, imageWidth: Double, imageHeight: Double) -> Region {
        let rotation = uprightRotation(from: palm.points[0], to: palm.points[2], imageWidth: imageWidth, imageHeight: imageHeight)
        let start = Region(x: palm.x, y: palm.y, width: palm.width, height: palm.height, rotation: rotation)
        return transformed(start, scale: 2.6, shiftY: -0.5, imageWidth: imageWidth, imageHeight: imageHeight)
    }

    /// The hand region for the next frame, from this frame's 21 picture points: the bounding box, in the hand's own
    /// rotation, of the wrist and the first two joints of each finger, squared, grown twice and moved slightly
    /// toward the fingers.
    public static func region(landmarks: [[Double]], imageWidth: Double, imageHeight: Double) -> Region {
        let partial = [0, 1, 2, 3, 5, 6, 9, 10, 13, 14, 17, 18].map { landmarks[$0] }
        let toward = [
            ((landmarks[5][0] + landmarks[13][0]) / 2 + landmarks[9][0]) / 2,
            ((landmarks[5][1] + landmarks[13][1]) / 2 + landmarks[9][1]) / 2,
        ]
        let rotation = uprightRotation(from: landmarks[0], to: toward, imageWidth: imageWidth, imageHeight: imageHeight)
        let pixels = partial.map { [$0[0] * imageWidth, $0[1] * imageHeight] }
        let centre = [
            (pixels.map { $0[0] }.min()! + pixels.map { $0[0] }.max()!) / 2,
            (pixels.map { $0[1] }.min()! + pixels.map { $0[1] }.max()!) / 2,
        ]
        let reverse = normalized(-rotation)
        let turned = pixels.map { rotate([$0[0] - centre[0], $0[1] - centre[1]], by: reverse) }
        let xs = turned.map { $0[0] }, ys = turned.map { $0[1] }
        let middle = rotate([(xs.min()! + xs.max()!) / 2, (ys.min()! + ys.max()!) / 2], by: rotation)
        let start = Region(
            x: (centre[0] + middle[0]) / imageWidth, y: (centre[1] + middle[1]) / imageHeight,
            width: (xs.max()! - xs.min()!) / imageWidth, height: (ys.max()! - ys.min()!) / imageHeight, rotation: rotation
        )
        return transformed(start, scale: 2.0, shiftY: -0.1, imageWidth: imageWidth, imageHeight: imageHeight)
    }

    /// A point in the landmark model's input (0 to 1 across the crop) placed back in the picture.
    public static func project(_ point: [Double], from region: Region) -> [Double] {
        let turned = rotate([point[0] - 0.5, point[1] - 0.5], by: region.rotation)
        return [turned[0] * region.width + region.x, turned[1] * region.height + region.y]
    }

    /// A world point (metres around the hand) turned back by the region's rotation, as MediaPipe does.
    public static func unrotate(world point: [Double], from region: Region) -> [Double] {
        let turned = rotate([point[0], point[1]], by: region.rotation)
        return [turned[0], turned[1], point[2]]
    }

    /// The affine warp that cuts `region` out of a `imageWidth` by `imageHeight` picture into a square crop of
    /// `size` pixels, in vImage's terms: it maps picture pixels to crop pixels, counts pixels from their centres,
    /// and measures y from the bottom row.
    public static func cropWarp(
        _ region: Region, size: Int, imageWidth: Double, imageHeight: Double
    ) -> (a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) {
        let side = Double(size)
        func source(_ column: Double, _ row: Double) -> [Double] {
            let p = project([(column + 0.5) / side, (row + 0.5) / side], from: region)
            return [p[0] * imageWidth - 0.5, p[1] * imageHeight - 0.5]
        }
        let origin = source(0, 0), right = source(1, 0), down = source(0, 1)
        let m = (right[0] - origin[0], down[0] - origin[0], right[1] - origin[1], down[1] - origin[1])
        let determinant = m.0 * m.3 - m.1 * m.2
        let inverse = (m.3 / determinant, -m.1 / determinant, -m.2 / determinant, m.0 / determinant)
        let fromBottom = imageHeight - 1 - origin[1]
        return (
            a: inverse.0, b: -inverse.2, c: -inverse.1, d: inverse.3,
            tx: -inverse.0 * origin[0] + inverse.1 * fromBottom,
            ty: side - 1 + inverse.2 * origin[0] - inverse.3 * fromBottom
        )
    }

    /// Overlap of two regions as boxes, rotation ignored, as MediaPipe compares hands between frames.
    public static func intersectionOverUnion(_ a: Region, _ b: Region) -> Double {
        intersectionOverUnion(
            (a.x - a.width / 2, a.y - a.height / 2, a.x + a.width / 2, a.y + a.height / 2),
            (b.x - b.width / 2, b.y - b.height / 2, b.x + b.width / 2, b.y + b.height / 2)
        )
    }

    /// The hands to look at this frame: every tracked region, then each new palm region that overlaps none of them
    /// by more than `similarity`, up to `limit`.
    public static func associate(tracked: [Region], detected: [Region], similarity: Double, limit: Int = 2) -> [Region] {
        var regions = tracked
        for candidate in detected where !regions.contains(where: { intersectionOverUnion($0, candidate) > similarity }) {
            regions.append(candidate)
        }
        return Array(regions.prefix(limit))
    }

    // MARK: Helpers

    private static func box(of palm: Palm) -> (Double, Double, Double, Double) {
        (palm.x - palm.width / 2, palm.y - palm.height / 2, palm.x + palm.width / 2, palm.y + palm.height / 2)
    }

    static func intersectionOverUnion(_ a: (Double, Double, Double, Double), _ b: (Double, Double, Double, Double)) -> Double {
        let width = max(0, min(a.2, b.2) - max(a.0, b.0)), height = max(0, min(a.3, b.3) - max(a.1, b.1))
        let shared = width * height
        let union = (a.2 - a.0) * (a.3 - a.1) + (b.2 - b.0) * (b.3 - b.1) - shared
        return union > 0 ? shared / union : 0
    }

    /// The turn that brings the line from `start` to `end` (measured in pixels) to point straight up.
    static func uprightRotation(from start: [Double], to end: [Double], imageWidth: Double, imageHeight: Double) -> Double {
        let dx = (end[0] - start[0]) * imageWidth, dy = (end[1] - start[1]) * imageHeight
        return normalized(Double.pi / 2 - atan2(-dy, dx))
    }

    static func normalized(_ angle: Double) -> Double {
        angle - 2 * Double.pi * ((angle + Double.pi) / (2 * Double.pi)).rounded(.down)
    }

    static func rotate(_ point: [Double], by angle: Double) -> [Double] {
        [cos(angle) * point[0] - sin(angle) * point[1], sin(angle) * point[0] + cos(angle) * point[1]]
    }

    /// MediaPipe's rect transformation: shift along the region's own axes, square on the long side in pixels, grow.
    static func transformed(_ region: Region, scale: Double, shiftY: Double, imageWidth: Double, imageHeight: Double) -> Region {
        var next = region
        let shift = rotate([0, region.height * imageHeight * shiftY], by: region.rotation)
        next.x += shift[0] / imageWidth
        next.y += shift[1] / imageHeight
        let long = max(region.width * imageWidth, region.height * imageHeight)
        next.width = long / imageWidth * scale
        next.height = long / imageHeight * scale
        return next
    }
}
