import Accelerate
import CoreML
import CoreVideo
import Foundation

/// Tracks up to two hands with MediaPipe's models running as Core ML on the Neural Engine, the way MediaPipe's
/// hand landmarker does in a live stream: a palm detector finds hands only while fewer than two are tracked, and
/// each tracked hand's next region comes from its own landmarks. Both models' inputs are cut from the frame by one
/// vImage warp that reads only the pixels it needs. Frames go in in order, from one queue at a time.
public final class NeuralHandTracker: @unchecked Sendable {
    public struct Settings: Sendable {
        /// How sure the palm detector must be to pick up a hand that is not yet tracked.
        public var pickUp: Double
        /// How sure the landmark model must be that a hand is still in its region.
        public var presence = 0.7
        /// A new palm whose region overlaps a tracked hand's by more than this is that same hand.
        public var similarity = 0.6
        public var maxHands = 2

        public init(pickUp: Double) {
            self.pickUp = pickUp
        }
    }

    /// One frame's work: the hands, and how long the detector and the landmark model took, in milliseconds.
    public struct Frame: Sendable {
        public var hands: [TrackedHand]
        public var detectMs: Double?
        public var landmarkMs: Double
    }

    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    public let settings: Settings
    private let detector: MLModel
    private let landmarker: MLModel
    private var detectorInput: CVPixelBuffer
    private var cropInput: CVPixelBuffer
    private var tracked: [HandGeometry.Region] = []

    /// `detector` and `landmarks` are compiled models (`.mlmodelc`).
    public init(detector: URL, landmarks: URL, settings: Settings) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        self.detector = try MLModel(contentsOf: detector, configuration: configuration)
        landmarker = try MLModel(contentsOf: landmarks, configuration: configuration)
        self.settings = settings
        detectorInput = try Self.squareBuffer(HandGeometry.detectorSize)
        cropInput = try Self.squareBuffer(HandGeometry.landmarkSize)
    }

    /// Forgets every tracked hand, so the next frame starts with the detector.
    public func reset() {
        tracked = []
    }

    /// The hands in one 32-bit BGRA frame, in picture coordinates.
    public func track(_ pixels: CVPixelBuffer) throws -> Frame {
        let width = Double(CVPixelBufferGetWidth(pixels)), height = Double(CVPixelBufferGetHeight(pixels))
        var regions = tracked
        var detectMs: Double?
        if regions.count < settings.maxHands {
            let started = Self.now()
            let palms = try detectPalms(in: pixels, width: width, height: height)
            detectMs = Self.now() - started
            let found = palms.map { HandGeometry.region(palm: $0, imageWidth: width, imageHeight: height) }
                .filter { $0.width > 0 && $0.height > 0 && $0.width.isFinite && $0.height.isFinite }
            regions = HandGeometry.associate(tracked: regions, detected: found, similarity: settings.similarity, limit: settings.maxHands)
        }
        let started = Self.now()
        var hands: [TrackedHand] = []
        var next: [HandGeometry.Region] = []
        for region in regions {
            guard let hand = try landmarks(in: pixels, region: region, width: width, height: height),
                  !Self.overlapsAny(hand.hand, hands) else { continue }
            hands.append(hand.hand)
            next.append(hand.next)
        }
        tracked = next
        return Frame(hands: hands, detectMs: detectMs, landmarkMs: Self.now() - started)
    }

    // MARK: Palms

    /// The whole frame, letterboxed into the detector's square input by the same plain bilinear warp as the hand
    /// crop, as MediaPipe does: a smoothing resize (VideoToolbox's) lowered a small hand's score from 0.86 to 0.52.
    private func detectPalms(in pixels: CVPixelBuffer, width: Double, height: Double) throws -> [HandGeometry.Palm] {
        let long = max(width, height)
        let whole = HandGeometry.Region(x: 0.5, y: 0.5, width: long / width, height: long / height, rotation: 0)
        try cut(whole, from: pixels, into: detectorInput, size: HandGeometry.detectorSize, width: width, height: height)
        let output = try detector.prediction(from: try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: detectorInput)]))
        let palms = HandGeometry.palms(
            boxes: try Self.floats(output, "boxes"), scores: try Self.floats(output, "scores"), threshold: settings.pickUp
        )
        let border = HandGeometry.letterbox(width: width, height: height)
        return HandGeometry.suppress(palms).map { HandGeometry.removeLetterbox($0, border: border) }
    }

    // MARK: Landmarks

    private func landmarks(
        in pixels: CVPixelBuffer, region: HandGeometry.Region, width: Double, height: Double
    ) throws -> (hand: TrackedHand, next: HandGeometry.Region)? {
        try cut(region, from: pixels, into: cropInput, size: HandGeometry.landmarkSize, width: width, height: height)
        let output = try landmarker.prediction(from: try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: cropInput)]))
        guard Double(try Self.floats(output, "presence")[0]) >= settings.presence else { return nil }
        let raw = try Self.floats(output, "landmarks").map(Double.init)
        let worldRaw = try Self.floats(output, "world").map(Double.init)
        let side = Double(HandGeometry.landmarkSize)
        let picture = (0..<21).map { HandGeometry.project([raw[$0 * 3] / side, raw[$0 * 3 + 1] / side], from: region) }
        let world = (0..<21).map { HandGeometry.unrotate(world: [worldRaw[$0 * 3], worldRaw[$0 * 3 + 1], worldRaw[$0 * 3 + 2]], from: region) }
        // The model's score is MediaPipe's "Right" (checked against MediaPipe on its own test images).
        let right = Double(try Self.floats(output, "handedness")[0])
        let hand = TrackedHand(
            landmarks: picture.map { [($0[0] * 10_000).rounded() / 10_000, ($0[1] * 10_000).rounded() / 10_000] },
            thumb: thumbPosture(
                image: picture.map { Point3(x: $0[0], y: $0[1]) },
                world: world.map { Point3(x: $0[0], y: $0[1], z: $0[2]) },
                aspect: width / height
            ),
            // MediaPipe's own label, kept for comparison only: it assumes a mirrored front camera.
            trackerLabel: right >= 0.5 ? "Right" : "Left", trackerScore: max(right, 1 - right)
        )
        return (hand, HandGeometry.region(landmarks: picture, imageWidth: width, imageHeight: height))
    }

    /// Warps a region of the frame into a model's square input with plain bilinear sampling, reading only the
    /// pixels it needs.
    private func cut(
        _ region: HandGeometry.Region, from pixels: CVPixelBuffer, into input: CVPixelBuffer, size: Int, width: Double, height: Double
    ) throws {
        let warp = HandGeometry.cropWarp(region, size: size, imageWidth: width, imageHeight: height)
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        CVPixelBufferLockBaseAddress(input, [])
        defer {
            CVPixelBufferUnlockBaseAddress(input, [])
            CVPixelBufferUnlockBaseAddress(pixels, .readOnly)
        }
        var source = vImage_Buffer(
            data: CVPixelBufferGetBaseAddress(pixels), height: vImagePixelCount(height), width: vImagePixelCount(width),
            rowBytes: CVPixelBufferGetBytesPerRow(pixels)
        )
        var destination = vImage_Buffer(
            data: CVPixelBufferGetBaseAddress(input), height: vImagePixelCount(size), width: vImagePixelCount(size),
            rowBytes: CVPixelBufferGetBytesPerRow(input)
        )
        var transform = vImage_AffineTransform_Double(
            a: Double(warp.a), b: Double(warp.b), c: Double(warp.c), d: Double(warp.d), tx: Double(warp.tx), ty: Double(warp.ty)
        )
        // Opaque black outside the picture, which the model sees as zero.
        var background: [UInt8] = [0, 0, 0, 255]
        let error = vImageAffineWarpD_ARGB8888(&source, &destination, nil, &transform, &background, vImage_Flags(kvImageBackgroundColorFill))
        guard error == kvImageNoError else { throw Failure(description: "could not cut a region of the frame: \(error)") }
    }

    // MARK: Helpers

    /// MediaPipe drops a hand whose landmarks mostly cover another's, keeping the first.
    private static func overlapsAny(_ hand: TrackedHand, _ others: [TrackedHand]) -> Bool {
        func box(_ hand: TrackedHand) -> (Double, Double, Double, Double) {
            let xs = hand.landmarks.map { $0[0] }, ys = hand.landmarks.map { $0[1] }
            return (xs.min()!, ys.min()!, xs.max()!, ys.max()!)
        }
        return others.contains { HandGeometry.intersectionOverUnion(box(hand), box($0)) > 0.5 }
    }

    private static func squareBuffer(_ size: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
        guard CVPixelBufferCreate(nil, size, size, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { throw Failure(description: "could not make a \(size) px input buffer") }
        return buffer
    }

    private static func floats(_ output: MLFeatureProvider, _ name: String) throws -> [Float] {
        guard let array = output.featureValue(for: name)?.multiArrayValue else { throw Failure(description: "the model gave no \(name)") }
        return floats(array)
    }

    /// Every value of `array` in row order, following its strides: outputs from the Neural Engine are padded (the
    /// detector's 18 values per anchor sit 32 apart), so the raw buffer is not the values in order.
    static func floats(_ array: MLMultiArray) -> [Float] {
        let shape = array.shape.map(\.intValue), strides = array.strides.map(\.intValue)
        var offsets = [0]
        for (size, stride) in zip(shape, strides) {
            offsets = offsets.flatMap { base in (0..<size).map { base + $0 * stride } }
        }
        switch array.dataType {
        #if arch(arm64)
        // Float16 does not exist on Intel Macs, which CI also builds for; they take the generic read below.
        case .float16:
            return array.withUnsafeBufferPointer(ofType: Float16.self) { raw in offsets.map { Float(raw[$0]) } }
        #endif
        case .float32:
            return array.withUnsafeBufferPointer(ofType: Float.self) { raw in offsets.map { raw[$0] } }
        default:
            return (0..<array.count).map { array[$0].floatValue }
        }
    }

    private static func now() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000
    }
}

/// Where Core ML places a compiled model's operations when allowed the CPU and the Neural Engine.
public struct ModelPlacement: Sendable, CustomStringConvertible {
    public var onNeuralEngine: Int
    /// Operations that cost time and run elsewhere, by name and device.
    public var elsewhere: [String]

    public var description: String {
        elsewhere.isEmpty ? "all \(onNeuralEngine) on the Neural Engine" : "\(onNeuralEngine) on the Neural Engine, elsewhere: \(elsewhere.joined(separator: ", "))"
    }

    public static func of(_ compiled: URL) async throws -> ModelPlacement {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        let plan = try await MLComputePlan.load(contentsOf: compiled, configuration: configuration)
        guard case let .program(program) = plan.modelStructure, let main = program.functions["main"] else {
            throw NeuralHandTracker.Failure(description: "\(compiled.lastPathComponent) is not an ML Program")
        }
        var placement = ModelPlacement(onNeuralEngine: 0, elsewhere: [])
        func visit(_ block: MLModelStructure.Program.Block) {
            for operation in block.operations {
                operation.blocks.forEach(visit)
                guard let usage = plan.deviceUsage(for: operation) else { continue }
                if case .neuralEngine = usage.preferred {
                    placement.onNeuralEngine += 1
                } else if (plan.estimatedCost(of: operation)?.weight ?? 0) > 0 {
                    placement.elsewhere.append("\(operation.operatorName) on \(usage.preferred)")
                }
            }
        }
        visit(main.block)
        return placement
    }
}
