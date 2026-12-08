@testable import KeyFitKit
import Accelerate
import Foundation
import Testing

/// Breaks when the anchor grid stops matching the detector's 2016 outputs in order: every box would be decoded
/// around the wrong centre.
@Test func anchorsFollowTheDetectorsGrids() {
    let anchors = HandGeometry.anchors
    #expect(anchors.count == HandGeometry.anchorCount)
    #expect(anchors[0] == (x: 0.5 / 24, y: 0.5 / 24) && anchors[1] == anchors[0])
    #expect(anchors[2] == (x: 1.5 / 24, y: 0.5 / 24))
    #expect(anchors[1152] == (x: 0.5 / 12, y: 0.5 / 12) && anchors[1157] == anchors[1152])
    #expect(anchors[2015] == (x: 11.5 / 12, y: 11.5 / 12))
}

private func rawPalm(at anchor: Int, offset: Double, size: Double, logit: Float) -> (boxes: [Float], scores: [Float]) {
    var boxes = [Float](repeating: 0, count: HandGeometry.anchorCount * HandGeometry.valuesPerAnchor)
    var scores = [Float](repeating: -50, count: HandGeometry.anchorCount)
    let base = anchor * HandGeometry.valuesPerAnchor
    boxes[base] = Float(offset * 192)
    boxes[base + 2] = Float(size * 192)
    boxes[base + 3] = Float(size * 192)
    scores[anchor] = logit
    return (boxes, scores)
}

/// Breaks when a palm's box or score is decoded off its anchor, or when a palm below the pick-up threshold gets in.
@Test func palmsAreDecodedAroundTheirAnchorsAndThresholded() throws {
    let raw = rawPalm(at: 2, offset: 0.01, size: 0.2, logit: 2)
    let palm = try #require(HandGeometry.palms(boxes: raw.boxes, scores: raw.scores, threshold: 0.5).first)
    #expect(abs(palm.x - (1.5 / 24 + 0.01)) < 1e-6)
    #expect(abs(palm.width - 0.2) < 1e-6)
    #expect(abs(palm.score - 1 / (1 + exp(-2))) < 1e-6)
    #expect(HandGeometry.palms(boxes: raw.boxes, scores: raw.scores, threshold: 0.9).isEmpty)
}

/// Breaks when suppression keeps duplicates of one palm, or averages two separate hands into one.
@Test func suppressionMergesOnePalmAndKeepsTwoHands() {
    func palm(_ x: Double, _ score: Double) -> HandGeometry.Palm {
        .init(x: x, y: 0.5, width: 0.2, height: 0.2, points: Array(repeating: [x, 0.5], count: 7), score: score)
    }
    let merged = HandGeometry.suppress([palm(0.30, 0.9), palm(0.32, 0.3), palm(0.80, 0.8)])
    #expect(merged.count == 2)
    #expect(abs(merged[0].x - (0.30 * 0.9 + 0.32 * 0.3) / 1.2) < 1e-9)
    #expect(merged[0].score == 0.9)
    // A palm with no area overlaps nothing, itself included, and still has to leave the queue.
    #expect(HandGeometry.suppress([palm(0.5, 0.7), .init(x: 0.5, y: 0.5, width: 0, height: 0, points: Array(repeating: [0.5, 0.5], count: 7), score: 0.6)]).count == 2)
}

/// Breaks when the region's rotation or placement drifts from MediaPipe's: an upright hand gets no turn and its
/// region moves toward the fingers; a hand pointing right turns a quarter turn.
@Test func regionsTurnTheHandUpright() {
    let upright = HandGeometry.Palm(
        x: 0.5, y: 0.5, width: 0.1, height: 0.1,
        points: [[0.5, 0.55], [0, 0], [0.5, 0.45], [0, 0], [0, 0], [0, 0], [0, 0]], score: 1
    )
    let region = HandGeometry.region(palm: upright, imageWidth: 100, imageHeight: 100)
    #expect(abs(region.rotation) < 1e-9)
    #expect(abs(region.y - 0.45) < 1e-9)
    #expect(abs(region.width - 0.26) < 1e-9)
    var pointingRight = upright
    pointingRight.points[0] = [0.45, 0.5]
    pointingRight.points[2] = [0.55, 0.5]
    #expect(abs(HandGeometry.region(palm: pointingRight, imageWidth: 100, imageHeight: 100).rotation - Double.pi / 2) < 1e-9)
}

/// Breaks when the crop the landmark model sees is not exactly the region its points are projected back from, even
/// by half a pixel: on December 6 that half pixel moved every landmark 1 to 2 picture pixels off MediaPipe's. On a
/// ramp picture (each pixel holds its own column and row), every crop pixel must sample the point the projection
/// says, to a tenth of a pixel (vImage steps in sixteenths).
@Test func cropAndProjectionAgree() {
    let (width, height, size) = (320, 180, 64)
    var picture = [Float](repeating: 0, count: width * height * 4)
    for y in 0..<height { for x in 0..<width { picture[(y * width + x) * 4 + 1] = Float(x); picture[(y * width + x) * 4 + 2] = Float(y) } }
    let region = HandGeometry.Region(x: 0.45, y: 0.55, width: 0.3, height: 0.3 * 320 / 180, rotation: 0.6)
    let warp = HandGeometry.cropWarp(region, size: size, imageWidth: Double(width), imageHeight: Double(height))
    var crop = [Float](repeating: 0, count: size * size * 4)
    picture.withUnsafeMutableBytes { source in
        crop.withUnsafeMutableBytes { destination in
            var from = vImage_Buffer(data: source.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 16)
            var to = vImage_Buffer(data: destination.baseAddress, height: vImagePixelCount(size), width: vImagePixelCount(size), rowBytes: size * 16)
            var transform = vImage_AffineTransform_Double(
                a: Double(warp.a), b: Double(warp.b), c: Double(warp.c), d: Double(warp.d), tx: Double(warp.tx), ty: Double(warp.ty)
            )
            var background: [Float] = [0, 0, 0, 0]
            _ = vImageAffineWarpD_ARGBFFFF(&from, &to, nil, &transform, &background, vImage_Flags(kvImageBackgroundColorFill))
        }
    }
    var worst = 0.0
    for v in stride(from: 4, to: size - 4, by: 7) {
        for u in stride(from: 4, to: size - 4, by: 7) {
            let p = HandGeometry.project([(Double(u) + 0.5) / Double(size), (Double(v) + 0.5) / Double(size)], from: region)
            let expected = (p[0] * Double(width) - 0.5, p[1] * Double(height) - 0.5)
            let sampled = (Double(crop[(v * size + u) * 4 + 1]), Double(crop[(v * size + u) * 4 + 2]))
            worst = max(worst, abs(sampled.0 - expected.0), abs(sampled.1 - expected.1))
        }
    }
    #expect(worst < 0.1, "crop pixels sample up to \(worst) picture pixels away from their projection")
    #expect(HandGeometry.project([0.5, 0.5], from: region) == [0.45, 0.55])
}

/// Breaks when the next frame's region loses the hand: from landmarks of an upright hand, the region is upright,
/// contains every point, and is square in pixels.
@Test func landmarkRegionHoldsTheHand() {
    var landmarks = Array(repeating: [0.5, 0.5], count: 21)
    landmarks[0] = [0.5, 0.7]
    for (finger, x) in [(5, 0.45), (9, 0.5), (13, 0.55), (17, 0.6)] {
        landmarks[finger] = [x, 0.55]
        landmarks[finger + 1] = [x, 0.45]
        landmarks[finger + 3] = [x, 0.35]
    }
    let region = HandGeometry.region(landmarks: landmarks, imageWidth: 1920, imageHeight: 1080)
    #expect(abs(region.rotation) < 1e-9)
    #expect(abs(region.width * 1920 - region.height * 1080) < 1e-6)
    for point in landmarks {
        #expect(abs(point[0] - region.x) <= region.width / 2 && abs(point[1] - region.y) <= region.height / 2)
    }
}

/// Breaks when a palm already tracked is added again as a second hand, or a real second hand is refused.
@Test func associationKeepsTrackedHandsAndAddsNewOnes() {
    let tracked = HandGeometry.Region(x: 0.3, y: 0.5, width: 0.2, height: 0.2, rotation: 0)
    let same = HandGeometry.Region(x: 0.31, y: 0.5, width: 0.2, height: 0.2, rotation: 0.3)
    let other = HandGeometry.Region(x: 0.7, y: 0.5, width: 0.2, height: 0.2, rotation: 0)
    #expect(HandGeometry.associate(tracked: [tracked], detected: [same, other], similarity: 0.6) == [tracked, other])
}

/// Breaks when the letterbox is removed from the wrong axis, putting every palm in the wrong place.
@Test func letterboxIsRemovedFromTheShortSide() {
    let border = HandGeometry.letterbox(width: 1920, height: 1080)
    #expect(border.x == 0 && abs(border.y - 0.21875) < 1e-9)
    let palm = HandGeometry.Palm(x: 0.5, y: 0.21875, width: 0.1, height: 0.1, points: [[0.5, 0.78125]], score: 1)
    let moved = HandGeometry.removeLetterbox(palm, border: border)
    #expect(abs(moved.y) < 1e-9 && abs(moved.points[0][1] - 1) < 1e-9)
}
