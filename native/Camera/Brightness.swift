import CoreVideo
import KeyFitKit

/// Mean brightness (0 to 255) of a BGRA frame, sampled on a coarse grid. Exactly 0 at a normal frame rate means the
/// camera is blocked, for example by macOS remote view or iPhone Mirroring (docs/ios-camera.md).
enum Brightness {
    private static let columns = 32
    private static let rows = 18

    static func mean(of pixels: CVPixelBuffer) -> Double? {
        guard CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return nil }
        let width = CVPixelBufferGetWidth(pixels)
        let height = CVPixelBufferGetHeight(pixels)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixels)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var total = 0.0
        for row in 0..<rows {
            for column in 0..<columns {
                let x = (column * width) / columns
                let y = (row * height) / rows
                let pixel = bytes + y * bytesPerRow + x * 4
                total += 0.0722 * Double(pixel[0]) + 0.7152 * Double(pixel[1]) + 0.2126 * Double(pixel[2])
            }
        }
        return total / Double(rows * columns)
    }

    /// Mean red, green and blue (0 to 255) inside each square region, given as [x, y, halfWidth] in picture
    /// coordinates; every pixel is read, since a region is only a few dozen pixels across.
    static func regions(_ regions: [[Double]], in pixels: CVPixelBuffer) -> [[Double]]? {
        read(pixels) { bytes, width, height, bytesPerRow in
            regions.map { region in
                guard region.count == 3 else { return [0, 0, 0] }
                let half = max(1, Int(region[2] * Double(width)))
                let cx = Int(region[0] * Double(width)), cy = Int(region[1] * Double(height))
                let x0 = max(0, cx - half), x1 = min(width - 1, cx + half)
                let y0 = max(0, cy - half), y1 = min(height - 1, cy + half)
                guard x0 <= x1, y0 <= y1 else { return [0, 0, 0] }
                var blue = 0, green = 0, red = 0
                for y in y0 ... y1 {
                    var pixel = bytes + y * bytesPerRow + x0 * 4
                    for _ in x0 ... x1 {
                        blue += Int(pixel[0]); green += Int(pixel[1]); red += Int(pixel[2])
                        pixel += 4
                    }
                }
                let count = Double((x1 - x0 + 1) * (y1 - y0 + 1))
                return [Double(red) / count, Double(green) / count, Double(blue) / count].map { ($0 * 10).rounded() / 10 }
            }
        }
    }

    /// The picture averaged into ColorGrid's cells, red, green, blue per cell, from a 4 by 4 sample in each.
    static func grid(of pixels: CVPixelBuffer) -> [UInt8]? {
        read(pixels) { bytes, width, height, bytesPerRow in
            var rgb: [UInt8] = []
            rgb.reserveCapacity(ColorGrid.columns * ColorGrid.rows * 3)
            for row in 0 ..< ColorGrid.rows {
                for column in 0 ..< ColorGrid.columns {
                    var blue = 0, green = 0, red = 0
                    for sy in 0 ..< 4 {
                        for sx in 0 ..< 4 {
                            let x = (column * 4 + sx) * width / (ColorGrid.columns * 4)
                            let y = (row * 4 + sy) * height / (ColorGrid.rows * 4)
                            let pixel = bytes + y * bytesPerRow + x * 4
                            blue += Int(pixel[0]); green += Int(pixel[1]); red += Int(pixel[2])
                        }
                    }
                    rgb += [UInt8(red / 16), UInt8(green / 16), UInt8(blue / 16)]
                }
            }
            return rgb
        }
    }

    private static func read<T>(_ pixels: CVPixelBuffer, _ body: (UnsafePointer<UInt8>, Int, Int, Int) -> T) -> T? {
        guard CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return nil }
        return body(base.assumingMemoryBound(to: UInt8.self), CVPixelBufferGetWidth(pixels), CVPixelBufferGetHeight(pixels),
                    CVPixelBufferGetBytesPerRow(pixels))
    }

    /// Variance of the 4-neighbour Laplacian of brightness: over the whole frame at full resolution, over the frame
    /// averaged down to the preview's width, and inside `hand` (picture coordinates) at full resolution.
    static func sharpness(of pixels: CVPixelBuffer, previewWidth: Int, hand: CGRect?) -> (full: Double, preview: Double, hand: Double?)? {
        read(pixels) { bytes, width, height, bytesPerRow in
            func luma(_ x: Int, _ y: Int) -> Double {
                let p = bytes + y * bytesPerRow + x * 4
                return 0.0722 * Double(p[0]) + 0.7152 * Double(p[1]) + 0.2126 * Double(p[2])
            }
            func variance(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int, _ value: (Int, Int) -> Double) -> Double? {
                guard x1 - x0 > 2, y1 - y0 > 2 else { return nil }
                var sum = 0.0, squares = 0.0, count = 0.0
                for y in (y0 + 1) ..< (y1 - 1) {
                    for x in (x0 + 1) ..< (x1 - 1) {
                        let l = value(x - 1, y) + value(x + 1, y) + value(x, y - 1) + value(x, y + 1) - 4 * value(x, y)
                        sum += l; squares += l * l; count += 1
                    }
                }
                return squares / count - pow(sum / count, 2)
            }
            let full = variance(0, width, 0, height, luma) ?? 0
            // The frame averaged in square blocks down to about the preview's width, as the preview sees it.
            let block = max(1, width / previewWidth)
            let small = (width / block, height / block)
            var averaged = [Double](repeating: 0, count: small.0 * small.1)
            for by in 0 ..< small.1 {
                for bx in 0 ..< small.0 {
                    var total = 0.0
                    for y in (by * block) ..< (by * block + block) { for x in (bx * block) ..< (bx * block + block) { total += luma(x, y) } }
                    averaged[by * small.0 + bx] = total / Double(block * block)
                }
            }
            let preview = variance(0, small.0, 0, small.1) { averaged[$1 * small.0 + $0] } ?? 0
            let handSharpness = hand.flatMap { box -> Double? in
                variance(max(0, Int(box.minX * Double(width))), min(width, Int(box.maxX * Double(width))),
                         max(0, Int(box.minY * Double(height))), min(height, Int(box.maxY * Double(height))), luma)
            }
            return (full, preview, handSharpness)
        }
    }
}
