import Foundation
import os

/// Appends one JSON line per record to a file in the app's Documents folder, and echoes it to the console,
/// so `devicectl ... launch --console` shows it live and `devicectl ... copy from` collects the file.
final class ReadingsFile: @unchecked Sendable {
    private let handle: FileHandle?
    private let queue = DispatchQueue(label: "keyfit.readings")
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()
    private let log = Logger(subsystem: "com.shinycomputers.keyfit.camera", category: "readings")
    let url: URL

    init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        url = documents.appendingPathComponent("readings-\(stamp).jsonl")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
    }

    func write<Record: Encodable & Sendable>(_ record: Record, echo: Bool = false) {
        queue.async { [self] in
            guard let data = try? encoder.encode(record) else { return }
            handle?.write(data)
            handle?.write(Data("\n".utf8))
            if echo, let line = String(data: data, encoding: .utf8) {
                print(line)
                log.info("\(line, privacy: .public)")
            }
        }
    }
}
