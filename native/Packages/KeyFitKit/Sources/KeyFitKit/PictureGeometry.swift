/// Where a picture lands in a view when fitted without cropping, and where a point in the picture (0 to 1 across and
/// down, the tracker's coordinates) lands in the view. The hand drawing uses this, so it sits on the picture.
public enum PictureGeometry {
    public struct Rect: Equatable, Sendable {
        public var x, y, width, height: Double
    }

    public static func fitted(imageWidth: Double, imageHeight: Double, inWidth width: Double, height: Double) -> Rect {
        guard imageWidth > 0, imageHeight > 0 else { return Rect(x: 0, y: 0, width: width, height: height) }
        let scale = min(width / imageWidth, height / imageHeight)
        let w = imageWidth * scale, h = imageHeight * scale
        return Rect(x: (width - w) / 2, y: (height - h) / 2, width: w, height: h)
    }

    public static func place(_ point: [Double], in rect: Rect) -> (x: Double, y: Double) {
        (rect.x + point[0] * rect.width, rect.y + point[1] * rect.height)
    }
}
