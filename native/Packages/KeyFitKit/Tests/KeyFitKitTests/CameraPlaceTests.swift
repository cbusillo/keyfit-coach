import CoreGraphics
import Foundation
import ImageIO
@testable import KeyFitKit
import Testing
import UniformTypeIdentifiers

/// Breaks when a camera that was moved goes unnoticed, or someone moving in front of a still one is taken for it.
struct CameraPlaceTests {
    /// A room of many boxes seen from `x`, with a person-sized block in front at `person`.
    private func picture(x: Int, person: Int) throws -> Data {
        let context = try #require(CGContext(data: nil, width: 400, height: 225, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        var seed: UInt64 = 7
        func next(_ below: Int) -> Int { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int(seed >> 33) % below }
        for _ in 0 ..< 300 {
            context.setFillColor(CGColor(red: Double(next(100)) / 100, green: Double(next(100)) / 100, blue: Double(next(100)) / 100, alpha: 1))
            context.fill(CGRect(x: next(500) - 50 - x, y: next(225), width: 10 + next(40), height: 10 + next(40)))
        }
        context.setFillColor(CGColor(gray: 0.3, alpha: 1))
        context.fill(CGRect(x: person, y: 0, width: 80, height: 170))
        let data = NSMutableData(), out = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(out, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(out))
        return data as Data
    }

    @Test func onlyTheCameraMovingCounts() throws {
        let before = try picture(x: 0, person: 150)
        #expect(try #require(CameraPlace.shift(from: before, to: picture(x: 0, person: 175))) < CameraPlace.noticeable)
        #expect(try #require(CameraPlace.shift(from: before, to: picture(x: 24, person: 150))) > CameraPlace.noticeable)
    }
}
