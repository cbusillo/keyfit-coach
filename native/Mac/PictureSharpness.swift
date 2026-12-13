import CoreGraphics
import Foundation
import ImageIO

/// The preview picture's sharpness, measured as the camera measures its frames: variance of the 4-neighbour
/// Laplacian of brightness.
enum PictureSharpness {
    static func of(jpeg: Data) -> Double? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = image.width, height = image.height
        guard width > 2, height > 2 else { return nil }
        var gray = [UInt8](repeating: 0, count: width * height)
        let drawn = gray.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var sum = 0.0, squares = 0.0, count = 0.0
        for y in 1 ..< height - 1 {
            for x in 1 ..< width - 1 {
                let at = y * width + x
                let l = Double(gray[at - 1]) + Double(gray[at + 1]) + Double(gray[at - width]) + Double(gray[at + width]) - 4 * Double(gray[at])
                sum += l; squares += l * l; count += 1
            }
        }
        return ((squares / count - pow(sum / count, 2)) * 10).rounded() / 10
    }
}
