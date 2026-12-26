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
    public var problem: String? { lock.withLock { failure } }

    public init(counts: URL, folder: URL, key: SymmetricKey) throws {
        self.counts = counts
        self.folder = folder
        self.key = key
        try FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // A backup would keep what is meant to be deleted.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var place = self.folder
        try place.setResourceValues(values)
    }

    public func add(_ events: [TypingLog.Event]) {
        guard !events.isEmpty else { return }
        work { [self] in
            for (day, events) in Dictionary(grouping: events, by: { TypingLog.day(Date(timeIntervalSince1970: $0.ms / 1000)) }) {
                let url = file(day), block = try TypingLog.seal(events, key: key)
                if !FileManager.default.fileExists(atPath: url.path) {
                    guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                        throw Failure("could not make the log file.")
                    }
                }
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: block)
            }
        }
    }

    /// Counts every day that still has a full log afresh, so a new kind of count reaches back as far as the logs do, then
    /// deletes the logs that are too old.
    public func count() {
        work { [self] in
            var all = try savedCounts()
            for day in days { all[day] = try TypingSlips.count(TypingLog.open(Data(contentsOf: file(day)), key: key)) }
            try save(all)
            for day in TypingLog.expired(days, today: Date()) { try FileManager.default.removeItem(at: file(day)) }
        }
    }

    public func forget(since ms: Double) {
        work { [self] in
            for day in days where day >= TypingLog.day(Date(timeIntervalSince1970: ms / 1000)) {
                let kept = try TypingLog.open(Data(contentsOf: file(day)), key: key).filter { $0.ms < ms }
                try TypingLog.seal(kept, key: key).write(to: file(day), options: [.atomic])
            }
        }
        count()
    }

    public func deleteLogs() {
        count()
        work { [self] in
            // Today goes on: what is counted so far moves aside, or the next count would replace it.
            var all = try savedCounts()
            let now = Date(), today = TypingLog.day(now)
            if let sofar = all.removeValue(forKey: today) { all["\(today) until \(now.formatted(.dateTime.hour().minute().second()))"] = sofar }
            try save(all)
            for day in days { try FileManager.default.removeItem(at: file(day)) }
        }
    }

    /// Waits for everything asked so far.
    public func settle() { queue.sync {} }

    private func work(_ act: @escaping @Sendable () throws -> Void) {
        queue.async { [self] in
            do {
                try act()
                lock.withLock { failure = nil }
            } catch {
                lock.withLock { failure = error.localizedDescription }
            }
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

    private var days: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".keys") }.map { String($0.dropLast(5)) }.sorted()
    }
}
#endif
