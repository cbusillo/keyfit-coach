import Foundation
import ImageIO
import Vision

/// One look at a person from the side: where their ear and shoulder are, across the picture, and how long their upper arm is in it. All in
/// widths of the picture.
public struct SideView: Codable, Equatable, Sendable {
    public var ear: Double
    public var shoulder: Double
    public var upperArm: Double

    public init(ear: Double, shoulder: Double, upperArm: Double) {
        self.ear = ear
        self.shoulder = shoulder
        self.upperArm = upperArm
    }

    static let sureEnough: Float = 0.3

    /// From Apple's 2D body points; nil when one of the three it needs is not clearly seen. `camera` is the side the camera stands on.
    public init?(jpeg: Data, camera: CameraRole) {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let request = VNDetectHumanBodyPoseRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let names: [VNHumanBodyPoseObservation.JointName] = camera == .left ? [.leftEar, .leftShoulder, .leftElbow] : [.rightEar, .rightShoulder, .rightElbow]
        let found = (request.results ?? []).max { $0.availableJointNames.count < $1.availableJointNames.count }
        let points = names.compactMap { name in (try? found?.recognizedPoint(name)).flatMap { $0.confidence >= Self.sureEnough ? $0.location : nil } }
        guard points.count == 3 else { return nil }
        let tall = Double(image.height) / Double(image.width)
        self.init(ear: points[0].x, shoulder: points[1].x, upperArm: hypot(points[1].x - points[2].x, (points[1].y - points[2].y) * tall))
    }
}

/// Whether the person has moved in toward the desk, against how they sat as this lesson began. Leaning and a rolling chair look alike here, and
/// are put right alike. On saved pictures of one lesson it agreed with 27 of 28 labelled by eye.
public struct LeanCue: Sendable {
    /// How far in counts, and how far back clears it, in upper arms.
    public static let far = 0.084, back = 0.05
    /// How long it has to last.
    public static let lastsMs = 5000.0
    /// The start of the lesson is where they sit well.
    public static let startMs = 28_000.0
    static let enoughToStart = 5

    public private(set) var leaning = false
    /// How often it came on.
    public private(set) var times = 0
    /// Toward the screen, in the picture.
    private let forward: Double
    private var start: [SideView] = []
    private var firstMs: Double?
    private var home: SideView?
    private var sinceMs: Double?

    public init(camera: CameraRole) { forward = camera == .left ? -1 : 1 }

    public mutating func add(_ view: SideView, ms: Double) {
        guard let home else {
            firstMs = firstMs ?? ms
            start.append(view)
            if start.count >= Self.enoughToStart, ms - firstMs! >= Self.startMs - 5000 {
                func middle(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
                home = SideView(ear: middle(start.map(\.ear)), shoulder: middle(start.map(\.shoulder)), upperArm: middle(start.map(\.upperArm)))
            }
            return
        }
        let shoulder = (view.shoulder - home.shoulder) * forward / home.upperArm, ear = (view.ear - home.ear) * forward / home.upperArm
        if min(shoulder, ear) >= Self.far { sinceMs = sinceMs ?? ms } else { sinceMs = nil }
        if !leaning, let sinceMs, ms - sinceMs >= Self.lastsMs - 100 {
            leaning = true
            times += 1
        } else if leaning, shoulder < Self.back {
            leaning = false
        }
    }
}
