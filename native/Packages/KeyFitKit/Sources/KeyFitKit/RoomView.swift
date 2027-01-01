import CoreGraphics
import Foundation
import ImageIO

/// Whether the person stands or sits, from the room behind them. The side camera stands on the desk and rises with it, so the room moves down its
/// picture. A camera tipped anew would do the same, so views are compared only at the same tilt. The joints do not tell, since the lap is hidden
/// too often; nor do the hands, which wander too much to count from. Tried on every side picture of December 27 (cbusillo/keyfit-coach#33).
public struct RoomView: Codable, Equatable, Sendable {
    static let across = 75, down = 62, tall = 112, wide = 200
    /// Under this the room is not the one that was kept.
    static let sameRoom = 0.45
    /// A desk moved by less than this share of the picture's height is where it was. Between sitting and standing it was 0.09.
    static let moved = 0.045

    /// The edges in the upper left of the picture, row by row, small. The outlines of large things could be made out from them, so they stay on the Mac.
    var edges: Data
    /// How the camera was tipped, in degrees; nil from a camera that does not say.
    var tilt: Double?
    /// Tipped by more than this it is another view: some 8 of the picture's 450 lines, where sitting to standing is 43.
    static let sameTilt = 1.0
    public var standing: Bool?

    public init?(jpeg: Data, tilt: Double?, standing: Bool? = nil) {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let context = CGContext(data: nil, width: Self.wide, height: Self.tall, bitsPerComponent: 8, bytesPerRow: Self.wide, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: Self.wide, height: Self.tall))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        func at(_ x: Int, _ y: Int) -> Double { Double(pixels[min(Self.tall - 1, max(0, y)) * Self.wide + min(Self.wide - 1, max(0, x))]) }
        var edges = Data(capacity: Self.across * Self.down)
        for y in 0 ..< Self.down {
            for x in 0 ..< Self.across { edges.append(UInt8(min(255, hypot(at(x + 1, y) - at(x - 1, y), at(x, y + 1) - at(x, y - 1))))) }
        }
        (self.edges, self.tilt, self.standing) = (edges, tilt, standing)
    }

    /// For made-up rooms.
    init(edges: Data, tilt: Double?, standing: Bool?) { (self.edges, self.tilt, self.standing) = (edges, tilt, standing) }

    /// Where this room fits best on another: how well, 0 to 1, and how far down it lies, as a share of the picture's height.
    func fit(on other: RoomView) -> (well: Double, down: Double) {
        let a = edges.map(Double.init), b = other.edges.map(Double.init)
        var best = (well: -1.0, down: 0.0)
        for dy in -16 ... 16 {
            for dx in -8 ... 8 {
                var n = 0.0, sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0
                for y in max(0, dy) ..< Self.down + min(0, dy) {
                    for x in max(0, dx) ..< Self.across + min(0, dx) {
                        let p = a[y * Self.across + x], q = b[(y - dy) * Self.across + x - dx]
                        n += 1
                        sa += p
                        sb += q
                        saa += p * p
                        sbb += q * q
                        sab += p * q
                    }
                }
                let spread = ((saa - sa * sa / n) * (sbb - sb * sb / n)).squareRoot()
                let well = spread > 0 ? (sab - sa * sb / n) / spread : 0
                if well > best.well { best = (well, Double(dy) / Double(Self.tall)) }
            }
        }
        return best
    }

    /// The newest views of each position are kept, since light and shelves change.
    public static func keeping(_ kept: [RoomView], _ new: RoomView, each: Int = 4) -> [RoomView] {
        let all = kept + [new]
        return [true, false].flatMap { standing in all.filter { $0.standing == standing }.suffix(each) }
    }

    /// A whole lesson, told from the middle of its looks.
    public struct Tally: Sendable {
        private let kept: [RoomView]
        private var looks: [RoomView] = []
        public var count: Int { looks.count }
        public var tilt: Double? { looks.last?.tilt }
        /// Against each kept view: how well it fits and how far down, for checking it later.
        public var numbers: [[Double]] { looks.isEmpty ? [] : kept.indices.map { index in [Self.middle(fits.map { $0[index].well }), Self.middle(fits.map { $0[index].down })] } }
        private var fits: [[(well: Double, down: Double)]] = []
        static let enough = 5

        public init(kept: [RoomView]) { self.kept = kept.filter { $0.standing != nil } }

        public mutating func add(_ view: RoomView) {
            looks.append(view)
            fits.append(kept.map { other in
                if let a = view.tilt, let b = other.tilt, abs(a - b) > RoomView.sameTilt { return (0, 0) }
                return view.fit(on: other)
            })
        }

        private static func middle(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

        /// nil when it cannot be told from the views kept.
        public var isStanding: Bool? {
            guard looks.count >= Self.enough else { return nil }
            let each = kept.indices.map { index in (view: kept[index], well: Self.middle(fits.map { $0[index].well }), down: Self.middle(fits.map { $0[index].down })) }
            guard let best = each.max(by: { $0.well < $1.well }), best.well >= RoomView.sameRoom, let was = best.view.standing else { return nil }
            if abs(best.down) < RoomView.moved { return was }
            return best.down > 0 ? (was ? nil : true) : (was ? false : nil)
        }

        /// One look to know this position by next time.
        public func view(standing: Bool) -> RoomView? {
            guard looks.count >= Self.enough else { return nil }
            var view = looks[looks.count / 2]
            view.standing = standing
            return view
        }
    }
}
