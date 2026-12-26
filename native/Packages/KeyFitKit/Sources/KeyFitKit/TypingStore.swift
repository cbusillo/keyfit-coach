#if os(macOS)
import CryptoKit
import Foundation

/// The encrypted day files and the counts, all touched on one queue.
public final class TypingStore: @unchecked Sendable {
    public struct Failure: LocalizedError {
        public var errorDescription: String?

        public init(_ why: String) { errorDescription = why }
    }

    private let folder: URL
    private let counts: URL
    private let key: SymmetricKey
    private let queue = DispatchQueue(label: "keyfit.typing-log", qos: .utility)
    private let lock = NSLock()
    private var failure: String?
    /// Days whose file is known to be fit to add to; touched only on the queue.
    private var prepared: Set<String> = []
    /// Held for as long as this store lives.
    private let lockFile: Int32
    public var problem: String? { lock.withLock { failure } }

    public init(counts: URL, folder: URL, key: SymmetricKey) throws {
        self.counts = counts
        self.folder = folder
        self.key = key
        // Two copies of KeyFit would undo each other: one would go on recording after the other was turned off.
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        lockFile = Darwin.open(folder.path + ".lock", O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard lockFile >= 0, flock(lockFile, LOCK_EX | LOCK_NB) == 0 else {
            if lockFile >= 0 { close(lockFile) }
            throw Failure("another copy of KeyFit is open. Quit it first.")
        }
        try FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // A backup would keep what is meant to be deleted.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var place = self.folder
        try place.setResourceValues(values)
    }

    deinit { close(lockFile) }

    /// `done` hears on the store's queue whether it worked.
    public typealias Done = @Sendable (String?) -> Void

    public func add(_ events: [TypingLog.Event]) {
        guard !events.isEmpty else { return }
        work { [self] in
            for (day, events) in Dictionary(grouping: events, by: { TypingLog.day(Date(timeIntervalSince1970: $0.ms / 1000)) }) {
                let url = file(day), block = try TypingLog.seal(events, key: key)
                try prepare(day)
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                do { try handle.write(contentsOf: block) } catch {
                    prepared.remove(day)
                    throw error
                }
            }
        }
    }

    /// Makes a day's file fit to add to, once: no block cut short at its end, and none sealed with a lost key, whose file is
    /// put aside until it is old enough to go.
    private func prepare(_ day: String) throws {
        let url = file(day)
        guard !prepared.contains(day) || !FileManager.default.fileExists(atPath: url.path) else { return }
        if let old = try? Data(contentsOf: url) {
            if (try? TypingLog.open(old, key: key)) == nil {
                try FileManager.default.moveItem(at: url, to: url.deletingPathExtension().appendingPathExtension("\(Int(Date().timeIntervalSince1970)).lost"))
            } else if TypingLog.wholeLength(old) < old.count {
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.truncate(atOffset: UInt64(TypingLog.wholeLength(old)))
            }
        }
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw Failure("could not make the log file.")
            }
        }
        prepared.insert(day)
    }

    /// Counts every day that still has a full log afresh, so a new kind of count reaches back as far as the logs do. A day
    /// that will not open keeps the counts it had.
    public func count() { work { [self] in try recount() } }

    private func recount() throws {
        var all = try savedCounts()
        for day in try days() {
            guard let events = try? TypingLog.open(Data(contentsOf: file(day)), key: key) else { continue }
            all[day] = TypingSlips.count(events)
        }
        try save(all)
    }

    /// Deletes the logs that are too old. Needs no key, so it works with recording off too.
    public static func expire(in folder: URL, today: Date = Date()) throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let old = Set(TypingLog.expired(files.map { String($0.lastPathComponent.prefix(10)) }, today: today))
        for file in files where old.contains(String(file.lastPathComponent.prefix(10))) { try FileManager.default.removeItem(at: file) }
    }

    public func expire() { work { [self] in try Self.expire(in: folder) } }

    public func forget(since ms: Double, done: @escaping Done) {
        work(done) { [self] in
            // Days are by the clock where the Mac was: after a flight, minutes ago can be in a file two days back.
            let from = TypingLog.day(Date(timeIntervalSince1970: ms / 1000 - 2 * 86400))
            // A log put aside cannot be read, so not even part of it can be kept.
            for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            where file.pathExtension == "lost" && file.lastPathComponent >= from { try FileManager.default.removeItem(at: file) }
            for day in try days() where day >= from {
                let kept = try TypingLog.open(Data(contentsOf: file(day)), key: key).filter { $0.ms < ms }
                try TypingLog.seal(kept, key: key).write(to: file(day), options: [.atomic])
            }
            try recount()
        }
    }

    /// Deletes every full log, even when the counts cannot be brought up to date first; `done` then says so.
    public func deleteLogs(done: @escaping Done) {
        work(done) { [self] in
            let counted = Swift.Result {
                try recount()
                // Today goes on: what is counted so far moves aside, or the next count would replace it.
                var all = try savedCounts()
                let now = Date(), today = TypingLog.day(now)
                if let sofar = all.removeValue(forKey: today) { all["\(today) until \(now.formatted(.dateTime.hour().minute().second()))"] = sofar }
                try save(all)
            }
            for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) { try FileManager.default.removeItem(at: file) }
            prepared = []
            if case let .failure(error) = counted { throw Failure("the logs are gone, but the last counts could not be saved: \(error.localizedDescription)") }
        }
    }

    /// Waits for everything asked so far.
    public func settle() { queue.sync {} }

    private func work(_ done: Done? = nil, _ act: @escaping @Sendable () throws -> Void) {
        queue.async { [self] in
            var why: String?
            do { try act() } catch { why = error.localizedDescription }
            lock.withLock { failure = why }
            done?(why)
        }
    }

    /// Counts that cannot be read are an error, not a fresh start: they outlive the logs they were made from.
    private func savedCounts() throws -> [String: [String: TypingSlips]] {
        guard FileManager.default.fileExists(atPath: counts.path) else { return [:] }
        return try JSONDecoder().decode([String: [String: TypingSlips]].self, from: Data(contentsOf: counts))
    }

    private func save(_ all: [String: [String: TypingSlips]]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(all).write(to: counts, options: [.atomic])
    }

    private func file(_ day: String) -> URL { folder.appendingPathComponent(day + ".keys") }

    private func days() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".keys") }.map { String($0.dropLast(5)) }.sorted()
    }
}
#endif
