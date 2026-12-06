import CoreVideo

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
}
