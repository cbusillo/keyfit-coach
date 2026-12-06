import Foundation
import os

/// Appends one JSON line per record and echoes chosen records to the console, so `devicectl ... launch --console`
/// shows them live. The file being written lives outside Documents and moves into Documents each minute, closed, so
/// `devicectl ... copy from` can collect everything but the current minute while the app keeps running.
final class ReadingsFile: @unchecked Sendable {
    private static let minute: TimeInterval = 60
    private let queue = DispatchQueue(label: "keyfit.readings")
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()
    private let log = Logger(subsystem: "com.shinycomputers.keyfit.camera", category: "readings")
    private let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private let writing = FileManager.default.temporaryDirectory.appendingPathComponent("readings", isDirectory: true)
    private var handle: FileHandle?
    private var current: URL?
    private var openedAt = Date.distantPast

    init() {
        queue.async { [self] in
            try? FileManager.default.createDirectory(at: writing, withIntermediateDirectories: true)
            // A file left open by a copy of the app that was stopped is complete as far as it goes.
            for left in (try? FileManager.default.contentsOfDirectory(at: writing, includingPropertiesForKeys: nil)) ?? [] {
                publish(left)
            }
        }
    }

    func write<Record: Encodable & Sendable>(_ record: Record, echo: Bool = false) {
        queue.async { [self] in
            guard let data = try? encoder.encode(record) else { return }
            if Date().timeIntervalSince(openedAt) >= Self.minute { rotate() }
            handle?.write(data)
            handle?.write(Data("\n".utf8))
            if echo, let line = String(data: data, encoding: .utf8) {
                print(line)
                log.info("\(line, privacy: .public)")
            }
        }
    }

    private func rotate() {
        try? handle?.close()
        if let current { publish(current) }
        openedAt = Date()
        let stamp = ISO8601DateFormatter().string(from: openedAt).replacingOccurrences(of: ":", with: "-")
        let next = writing.appendingPathComponent("readings-\(stamp).jsonl")
        FileManager.default.createFile(atPath: next.path, contents: nil)
        handle = try? FileHandle(forWritingTo: next)
        current = next
    }

    private func publish(_ url: URL) {
        do {
            try FileManager.default.moveItem(at: url, to: documents.appendingPathComponent(url.lastPathComponent))
        } catch {
            log.error("could not publish \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
