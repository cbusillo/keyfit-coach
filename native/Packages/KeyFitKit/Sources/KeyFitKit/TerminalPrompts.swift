#if os(macOS)
import Foundation

/// Finds a terminal waiting for a password: it takes whole lines but does not show them. Shells, editors, Claude Code and
/// Codex read key by key instead, and look different. A password asked for by another computer over ssh cannot be seen.
public struct TerminalPrompts: Sendable {
    private var known: [String: Double] = [:]
    private var listedAt = -Double.infinity

    public init() {}

    public mutating func waiting(now: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        if now - listedAt > 1 {
            listedAt = now
            let names = (try? FileManager.default.contentsOfDirectory(atPath: "/dev"))?.filter { $0.hasPrefix("ttys") } ?? []
            known = Dictionary(uniqueKeysWithValues: names.map { ("/dev/" + $0, known["/dev/" + $0] ?? now) })
        }
        // One that has just appeared may still be on its way to its first program, and is left alone.
        return known.contains { now - $0.value >= 1 && Self.hidesALine($0.key) }
    }

    static func hidesALine(_ path: String) -> Bool {
        var info = stat()
        guard stat(path, &info) == 0, info.st_uid == getuid() else { return false }
        let file = open(path, O_RDONLY | O_NONBLOCK | O_NOCTTY)
        guard file >= 0 else { return false }
        defer { close(file) }
        var settings = termios()
        guard tcgetattr(file, &settings) == 0 else { return false }
        return settings.c_lflag & tcflag_t(ICANON) != 0 && settings.c_lflag & tcflag_t(ECHO) == 0
    }
}
#endif
