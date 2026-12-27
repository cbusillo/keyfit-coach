import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// One picture kept for checking the joints, with what was found in it and the numbers judged from it: a line of `pictures.jsonl` beside the
/// session's data. The picture itself is plain; the joints are drawn on when it is looked at, so a wrong one shows.
public struct KeptPicture: Codable, Equatable, Sendable {
    public var file: String
    public var device: String
    public var takenMs: Double
    /// steady, look, cue on, cue off, matched, unsure, shown; or clip, five a second while a position is set, to be played back.
    public var why: String
    /// Across, down and how sure, by joint; nil from a camera on the hands.
    public var joints: [String: [Double]]?
    /// 21 points each, across and down.
    public var hands: [[[Double]]]
    public var handScores: [Double]
    public var numbers: [String: Double]
    /// What was asked for or said just then.
    public var says: String?

    public init(file: String, device: String, takenMs: Double, why: String, joints: [String: [Double]]?, hands: [[[Double]]], handScores: [Double], numbers: [String: Double], says: String?) {
        self.file = file
        self.device = device
        self.takenMs = takenMs
        self.why = why
        self.joints = joints
        self.hands = hands
        self.handScores = handScores
        self.numbers = numbers
        self.says = says
    }

    /// The least sure of what is judged by: of the four joints from the side, or of the hands from above. 0 when one is missing.
    public var sureness: Double {
        if let joints { return ["ear", "shoulder", "elbow", "wrist"].map { joints[$0]?.last ?? 0 }.min()! }
        return handScores.min() ?? 0
    }
}

public enum KeptPictures {
    public static let folder = "pictures", log = "pictures.jsonl"
    public static let days = 14.0, bytes = 2_000_000_000

    /// Which to delete: those too old, then the oldest until the rest fit.
    public static func expired(_ files: [(url: URL, made: Date, bytes: Int)], now: Date) -> [URL] {
        var left = bytes, out: [URL] = []
        for file in files.sorted(by: { $0.made > $1.made }) {
            left -= file.bytes
            if left < 0 || now.timeIntervalSince(file.made) > days * 86_400 { out.append(file.url) }
        }
        return out
    }

    static let columns = 4, rows = 5
    static let cell = CGSize(width: 480, height: 306)

    /// Contact sheets of a session's pictures, the least sure first.
    public static func sheets(session: URL, most: Int = 120) -> [CGImage] {
        guard let text = try? String(contentsOf: session.appendingPathComponent(log), encoding: .utf8) else { return [] }
        let all = text.split(separator: "\n").compactMap { try? JSONDecoder().decode(KeptPicture.self, from: Data($0.utf8)) }.filter { $0.why != "clip" }.sorted { $0.sureness < $1.sureness }.prefix(most)
        return stride(from: 0, to: all.count, by: columns * rows).compactMap { start in
            sheet(Array(all.dropFirst(start).prefix(columns * rows)), folder: session.appendingPathComponent(folder))
        }
    }

    private static func sheet(_ pictures: [KeptPicture], folder: URL) -> CGImage? {
        let lines = (pictures.count + columns - 1) / columns, width = Int(cell.width) * columns, height = Int(cell.height) * lines
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(gray: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let clock = DateFormatter()
        clock.dateFormat = "h:mm:ss a"
        for (i, picture) in pictures.enumerated() {
            let left = Double(i % columns) * cell.width, bottom = Double(height) - Double(i / columns + 1) * cell.height
            guard let source = CGImageSourceCreateWithURL(folder.appendingPathComponent(picture.file) as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            let scale = min((cell.width - 6) / Double(image.width), (cell.height - 40) / Double(image.height))
            let size = CGSize(width: Double(image.width) * scale, height: Double(image.height) * scale), at = CGRect(origin: CGPoint(x: left + 3, y: bottom + 37), size: size)
            context.draw(image, in: at)
            func place(_ p: [Double]) -> CGPoint { CGPoint(x: at.minX + p[0] * size.width, y: at.maxY - p[1] * size.height) }
            draw(picture, place: place, in: context)
            let numbers = picture.numbers.sorted { $0.key < $1.key }.map { "\($0.key) \(abs($0.value) < 2 ? String(format: "%.2f", $0.value) : String(format: "%.0f", $0.value))" }.joined(separator: "  ")
            write(String(format: "%.2f  ", picture.sureness) + "\(picture.device)  \(clock.string(from: Date(timeIntervalSince1970: picture.takenMs / 1000)))  \(picture.why)" + (picture.says.map { "  \($0)" } ?? ""), at: CGPoint(x: left + 5, y: bottom + 21), size: 13, in: context)
            write(numbers, at: CGPoint(x: left + 5, y: bottom + 6), size: 11, in: context)
        }
        return context.makeImage()
    }

    /// White where the tracker was sure enough to be judged by, red where it was not.
    private static func draw(_ picture: KeptPicture, place: ([Double]) -> CGPoint, in context: CGContext) {
        context.setLineWidth(2)
        let joints = picture.joints ?? [:], sure = Double(BodyPoints.sureEnough)
        for (a, b) in BodyPoints.bones {
            guard let from = joints[a.rawValue], let to = joints[b.rawValue] else { continue }
            context.setStrokeColor(from[2] >= sure && to[2] >= sure ? CGColor(red: 0.2, green: 0.9, blue: 1, alpha: 1) : CGColor(red: 1, green: 0.2, blue: 0.2, alpha: 0.8))
            context.strokeLineSegments(between: [place(from), place(to)])
        }
        for point in joints.values {
            let p = place(point)
            context.setFillColor(point[2] >= sure ? CGColor(gray: 1, alpha: 1) : CGColor(red: 1, green: 0.2, blue: 0.2, alpha: 1))
            context.fillEllipse(in: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7))
        }
        let chains = [[0, 1, 2, 3, 4], [0, 5, 6, 7, 8], [5, 9, 10, 11, 12], [9, 13, 14, 15, 16], [13, 17, 18, 19, 20], [0, 17]]
        context.setStrokeColor(CGColor(red: 1, green: 0.8, blue: 0.2, alpha: 1))
        context.setLineWidth(1.5)
        for hand in picture.hands where hand.count == 21 { for chain in chains { context.addLines(between: chain.map { place(hand[$0]) }) } }
        context.strokePath()
    }

    private static func write(_ text: String, at point: CGPoint, size: Double, in context: CGContext) {
        let font = CTFontCreateUIFontForLanguage(.system, size, nil)!
        let words = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)])
        context.textPosition = point
        context.saveGState()
        context.clip(to: CGRect(x: point.x, y: point.y - 4, width: cell.width - 10, height: size + 6))
        CTLineDraw(CTLineCreateWithAttributedString(words), context)
        context.restoreGState()
    }
}
