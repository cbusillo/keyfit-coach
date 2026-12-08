@testable import KeyFitKit
import CoreML
import CoreVideo
import Foundation
import Testing

/// The repository's converted models, compiled for this run.
func compiledHandModels() async throws -> (detector: URL, landmarks: URL) {
    let models = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../../Resources/Models").standardizedFileURL
    return (
        try await MLModel.compileModel(at: models.appendingPathComponent("HandDetector.mlpackage")),
        try await MLModel.compileModel(at: models.appendingPathComponent("HandLandmarks.mlpackage"))
    )
}

func blankFrame(width: Int, height: Int, gray: UInt8) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
    let frame = try #require(buffer)
    CVPixelBufferLockBaseAddress(frame, [])
    memset(CVPixelBufferGetBaseAddress(frame), Int32(gray), CVPixelBufferGetBytesPerRow(frame) * height)
    CVPixelBufferUnlockBaseAddress(frame, [])
    return frame
}

/// Breaks when the converted models stop loading or the pipeline stops running end to end, or when an empty
/// picture produces a hand.
@Test func anEmptyPictureHasNoHands() async throws {
    let models = try await compiledHandModels()
    let tracker = try NeuralHandTracker(detector: models.detector, landmarks: models.landmarks, settings: .init(pickUp: 0.5))
    let frame = try tracker.track(try blankFrame(width: 1920, height: 1080, gray: 128))
    #expect(frame.hands.isEmpty)
    #expect(frame.detectMs != nil)
}

/// Breaks when a conversion leaves any operation that costs time off the Neural Engine, which is the whole point of
/// the Core ML models: the input scaling, for one, ran on the CPU until it was folded into the first convolution.
/// Runs only where there is a Neural Engine to place them on, which virtual machines such as CI runners lack.
@Test(.enabled(if: MLComputeDevice.allComputeDevices.contains { if case .neuralEngine = $0 { true } else { false } }))
func everyHandModelOperationRunsOnTheNeuralEngine() async throws {
    let models = try await compiledHandModels()
    for model in [models.detector, models.landmarks] {
        let placement = try await ModelPlacement.of(model)
        #expect(placement.elsewhere.isEmpty, "\(model.lastPathComponent): \(placement)")
        #expect(placement.onNeuralEngine > 100)
    }
}

/// Breaks when model outputs are read as if packed: on the Neural Engine the detector's 18 values per anchor sit 32
/// apart, and reading the raw buffer in order put every anchor's box and score in the wrong place, so no hand was
/// ever detected on the devices (December 6).
@Test func paddedOutputsAreReadInRowOrder() throws {
    let storage = UnsafeMutablePointer<Float16>.allocate(capacity: 3 * 4)
    storage.initialize(repeating: -1, count: 3 * 4)
    for anchor in 0..<3 { for value in 0..<2 { storage[anchor * 4 + value] = Float16(anchor * 10 + value) } }
    let array = try MLMultiArray(
        dataPointer: storage, shape: [1, 3, 2], dataType: .float16, strides: [12, 4, 1], deallocator: { $0.deallocate() }
    )
    #expect(NeuralHandTracker.floats(array) == [0, 1, 10, 11, 20, 21])
}
