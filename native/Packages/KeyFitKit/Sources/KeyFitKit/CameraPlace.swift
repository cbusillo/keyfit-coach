import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Whether a camera looks from another place than it did: how far the room itself has shifted between two of its pictures. A person moving
/// about in front of it changed nothing in 31 pictures, and nudges made on purpose were read to the pixel.
public enum CameraPlace {
    /// A shift worth a word, in widths of the picture.
    public static let noticeable = 0.03

    /// The shift once three readings in a row agree; nil until then. A hand over the lens, as when someone has just touched the phone, read as a
    /// large shift, and another one in each picture.
    public static func settled(_ shifts: [Double]) -> Double? {
        let last = shifts.suffix(3).sorted()
        return last.count == 3 && last[2] - last[0] < 0.01 ? last[1] : nil
    }

    /// In widths of the picture; nil when the two cannot be compared, such as after a change of its shape. A slow link makes pictures smaller, so the
    /// larger one is brought down to the other.
    public static func shift(from before: Data, to now: Data) -> Double? {
        func image(_ jpeg: Data) -> CGImage? { CGImageSourceCreateWithData(jpeg as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }
        guard let first = image(before), let second = image(now), let size = [first, second].min(by: { $0.width < $1.width }) else { return nil }
        guard abs(Double(first.width * second.height) / Double(second.width * first.height) - 1) < 0.02 else { return nil }
        func fitted(_ image: CGImage) -> CGImage? {
            guard image.width != size.width || image.height != size.height else { return image }
            let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            context?.interpolationQuality = .high
            context?.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
            return context?.makeImage()
        }
        guard let a = fitted(first), let b = fitted(second) else { return nil }
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: b)
        try? VNImageRequestHandler(cgImage: a).perform([request])
        guard let found = request.results?.first as? VNImageTranslationAlignmentObservation else { return nil }
        return hypot(found.alignmentTransform.tx, found.alignmentTransform.ty) / Double(a.width)
    }
}
