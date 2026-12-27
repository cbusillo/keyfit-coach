import CryptoKit
import Foundation

/// Which firmware a source folder builds: the first 4 bytes of a SHA-256 over every file's path and contents, in byte order of
/// the paths. `firmware/flash.sh` works it out the same way and builds it in, so a half can say whether it is behind.
public enum FirmwareBuild {
    public static func of(_ folder: URL) throws -> UInt32 {
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { throw CocoaError(.fileNoSuchFile) }
        let files = try all.compactMap { $0 as? URL }
            .filter { try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true && !$0.lastPathComponent.hasPrefix(".") }
            .map { (path: String($0.resolvingSymlinksInPath().path.dropFirst(root.count)), url: $0) }
            .sorted { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
        var sum = SHA256()
        for file in files {
            sum.update(data: Data((file.path + "\n").utf8))
            sum.update(data: try Data(contentsOf: file.url))
        }
        return sum.finalize().prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    public static func name(_ build: UInt32) -> String { String(format: "%08x", build) }
}

/// What the half with the cable says about both halves (the firmware's KEYFIT_STATUS answer).
public struct Halves: Equatable, Sendable {
    public var side: HandSides.Side
    /// The other half answers, which it does only with firmware that knows the question.
    public var otherAnswers: Bool
    public var build: UInt32, otherBuild: UInt32
    public var sameKeymap: Bool
    public var pointerPercent: Int, scrollPercent: Int
    public var leftBallScrolls: Bool
    /// How much is still to be copied to the other half; 0 when done, or given up.
    public var toCopy: Int
    public var sameSpeeds: Bool

    /// The speeds as the person sets them, within what the firmware takes.
    public struct Speeds: Equatable, Sendable {
        public var pointer: Int, scroll: Int
        public var leftBallScrolls: Bool

        public init(pointer: Int, scroll: Int, leftBallScrolls: Bool) {
            self.pointer = min(max(pointer, 25), 800)
            self.scroll = min(max(scroll, 10), 400)
            self.leftBallScrolls = leftBallScrolls
        }
    }

    public mutating func take(_ speeds: Speeds) {
        pointerPercent = speeds.pointer
        scrollPercent = speeds.scroll
        leftBallScrolls = speeds.leftBallScrolls
    }

    /// nil when it is not that answer, as from firmware that does not know the question.
    public init?(_ reply: [UInt8]) {
        guard reply.count >= 27 else { return nil }
        func number(_ at: Int, _ size: Int) -> UInt32 { reply[at ..< at + size].reduce(0) { $0 << 8 | UInt32($1) } }
        side = reply[1] == 1 ? .left : .right
        otherAnswers = reply[2] == 1
        build = number(3, 4)
        otherBuild = number(7, 4)
        sameKeymap = number(11, 4) == number(15, 4)
        pointerPercent = Int(number(19, 2))
        scrollPercent = Int(number(21, 2))
        leftBallScrolls = reply[23] == 1
        toCopy = Int(number(24, 2))
        sameSpeeds = reply[26] == 1
    }

    /// The halves whose firmware is not `wanted`.
    func behind(_ wanted: UInt32) -> [HandSides.Side] {
        let other: HandSides.Side = side == .left ? .right : .left
        return (build == wanted ? [] : [side]) + (otherAnswers && otherBuild == wanted ? [] : [other])
    }

    /// What to say about the firmware and the keymaps; nil when all is well. `wanted` is nil when the firmware files could not be read.
    public func problem(wanted: UInt32?) -> String? {
        let behind = wanted.map { self.behind($0) } ?? []
        if behind.count == 2 { return "Both halves have older firmware." }
        if let one = behind.first {
            return "The \(one.rawValue) half has older firmware." + (one == side ? "" : " Move the cable to it to update it.")
        }
        if !otherAnswers { return "The other half does not answer." }
        if toCopy > 0 { return "Copying the layout to the other half." }
        return sameKeymap && sameSpeeds ? nil : "The two halves have different \(sameKeymap ? "speeds" : "layouts")."
    }
}
