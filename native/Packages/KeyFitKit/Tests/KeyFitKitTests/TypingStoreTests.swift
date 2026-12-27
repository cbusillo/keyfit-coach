#if os(macOS)
import CryptoKit
import Foundation
@testable import KeyFitKit
import Testing

struct TypingStoreTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("typing-store-\(UUID().uuidString)")
    private var counts: URL { root.appendingPathComponent("typing-counts.json") }
    private let key = SymmetricKey(size: .bits256)

    /// The one before lets go of its lock on its own queue, a moment after its last work.
    private func store(key other: SymmetricKey? = nil, waits: Bool = true) throws -> TypingStore {
        for _ in 0 ..< (waits ? 40 : 0) {
            if let store = try? TypingStore(counts: counts, folder: root.appendingPathComponent("log"), key: other ?? key) { return store }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return try TypingStore(counts: counts, folder: root.appendingPathComponent("log"), key: other ?? key)
    }
    private func logs() throws -> [URL] { try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("log"), includingPropertiesForKeys: nil) }
    private func saved() throws -> [String: [String: TypingSlips]] { try JSONDecoder().decode([String: [String: TypingSlips]].self, from: Data(contentsOf: counts)) }

    /// Three presses that ended this many minutes ago.
    private func typed(minutesAgo: Double) -> [TypingLog.Event] {
        let at = Date().timeIntervalSince1970 * 1000 - minutesAgo * 60000
        return (0 ..< 3).map { .init(ms: at + Double($0), keyboard: "Logi", usage: 4 + $0, down: true) }
    }

    /// Breaks when old logs are kept, their counts go with them, or a recent log goes too.
    @Test func oldLogsGoAndTheirCountsStay() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try store()
        store.add(typed(minutesAgo: Double(TypingLog.keptDays + 3) * 1440) + typed(minutesAgo: 0))
        store.count()
        store.expire()
        store.settle()
        #expect(store.problem == nil)
        #expect(try logs().count == 1)
        store.count()
        store.settle()
        #expect(try saved().values.map { $0["Logi"]?.presses } == [3, 3])
    }

    /// Breaks when "Forget the last 5 minutes" leaves any of them, or takes more.
    @Test func forgettingTakesOnlyTheLastMinutes() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try store()
        store.add(typed(minutesAgo: 8))
        store.add(typed(minutesAgo: 1))
        store.forget(since: Date().timeIntervalSince1970 * 1000 - 5 * 60000) { _ in }
        store.settle()
        #expect(try logs().flatMap { try TypingLog.open(Data(contentsOf: $0), key: key) }.count == 3)
        #expect(try saved().values.compactMap { $0["Logi"]?.presses }.reduce(0, +) == 3)
    }

    /// Breaks when deleting the logs leaves one, or loses today's counts once typing goes on.
    @Test func deletingKeepsTheCounts() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try store()
        store.add(typed(minutesAgo: 0))
        store.deleteLogs { _ in }
        store.settle()
        #expect(try logs().isEmpty)
        store.add(typed(minutesAgo: 0))
        store.count()
        store.settle()
        #expect(try saved().values.compactMap { $0["Logi"]?.presses }.reduce(0, +) == 6)
    }

    /// Breaks when a block cut short by a crash, or a log sealed with a lost key, spoils what is typed after it.
    @Test func typingGoesOnAfterADamagedLog() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            let first = try store()
            first.add(typed(minutesAgo: 0))
            first.add(typed(minutesAgo: 0))
            first.settle()
            // Two at once would undo each other.
            #expect(throws: TypingStore.Failure.self) { try store(waits: false) }
        }
        let file = try #require(logs().first), whole = try Data(contentsOf: file)
        try whole.dropLast(7).write(to: file)
        do {
            let second = try store()
            second.add(typed(minutesAgo: 0))
            second.settle()
        }
        #expect(try TypingLog.open(Data(contentsOf: file), key: key).count == 6)

        let other = SymmetricKey(size: .bits256)
        let third = try store(key: other)
        third.add(typed(minutesAgo: 0))
        third.settle()
        #expect(try TypingLog.open(Data(contentsOf: file), key: other).count == 3)
        #expect(try logs().count == 2)
        // What was put aside may hold the last minutes too.
        third.forget(since: Date().timeIntervalSince1970 * 1000 - 5 * 60000) { _ in }
        third.settle()
        #expect(try logs().count == 1)
        #expect(try TypingLog.open(Data(contentsOf: file), key: other).isEmpty)
    }

    /// Breaks when a deletion that failed is reported as done.
    @Test func aFailureIsSaid() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try store(), said = Said()
        store.add(typed(minutesAgo: 0))
        store.settle()
        try Data("not a log".utf8).write(to: #require(logs().first))
        try Data("{".utf8).write(to: counts)
        store.deleteLogs { said.why = $0 }
        store.settle()
        #expect(said.why != nil)
        #expect(try logs().isEmpty)
    }

    private final class Said: @unchecked Sendable { var why: String? }

    /// Breaks when a terminal hiding a password is not noticed, or one that reads key by key, as Claude Code does, or an
    /// ordinary one is taken for it.
    @Test func aHiddenLineIsAPasswordPrompt() throws {
        var main: Int32 = 0, side: Int32 = 0, name = [CChar](repeating: 0, count: 128)
        #expect(openpty(&main, &side, &name, nil, nil) == 0)
        defer { close(main); close(side) }
        let path = String(cString: name)
        func set(echo: Bool, lines: Bool) {
            var settings = termios()
            tcgetattr(side, &settings)
            settings.c_lflag = (echo ? tcflag_t(ECHO) : 0) | (lines ? tcflag_t(ICANON) : 0)
            tcsetattr(side, TCSANOW, &settings)
        }
        set(echo: true, lines: true)
        #expect(!TerminalPrompts.hidesALine(path))
        set(echo: false, lines: false)
        #expect(!TerminalPrompts.hidesALine(path))
        set(echo: false, lines: true)
        #expect(TerminalPrompts.hidesALine(path))
        var prompts = TerminalPrompts()
        let now = ProcessInfo.processInfo.systemUptime
        // New is as good as asking; then it is looked at.
        let atOnce = prompts.waiting(now: now), later = prompts.waiting(now: now + 1.5)
        #expect(atOnce && later)
    }
}
#endif
