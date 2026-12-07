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
