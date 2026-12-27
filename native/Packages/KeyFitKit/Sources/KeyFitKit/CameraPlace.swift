import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Whether a camera looks from another place than it did: how far the room itself has shifted between two of its pictures. A person moving
/// about in front of it changed nothing in 31 pictures, and nudges made on purpose were read to the pixel.
public enum CameraPlace {
    /// A shift worth a word, in widths of the picture.
    public static let noticeable = 0.03

    /// In widths of the picture; nil when the two cannot be compared, such as after a change of lens.
    public static func shift(from before: Data, to now: Data) -> Double? {
        func image(_ jpeg: Data) -> CGImage? { CGImageSourceCreateWithData(jpeg as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }
        guard let a = image(before), let b = image(now), a.width == b.width, a.height == b.height else { return nil }
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: b)
        try? VNImageRequestHandler(cgImage: a).perform([request])
        guard let found = request.results?.first as? VNImageTranslationAlignmentObservation else { return nil }
        return hypot(found.alignmentTransform.tx, found.alignmentTransform.ty) / Double(a.width)
    }
}
