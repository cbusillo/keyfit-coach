import Foundation
import KeyFitKit

/// Writes one session to its own folder: a JSON-lines file per device, every reading stamped with Mac time, and
/// `session.jsonl` with what the Mac asked for and each device's clock offset over time.
final class SessionRecorder: @unchecked Sendable {
    let folder: URL
    private let queue = DispatchQueue(label: "keyfit.session")
    private var files: [String: FileHandle] = [:]

    init(root: URL) throws {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        folder = root.appendingPathComponent(stamp, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// `offsetMs` is the device clock minus the Mac clock; device times become Mac times by subtracting it.
    func record(_ message: DeviceMessage, from device: String, receivedMacMs: Double, offsetMs: Double?) {
        // Clock pings are logged as offsets; live pictures are shown and dropped, never stored.
        switch message {
        case .clock, .picture, .grid, .command: return
        default: break
        }
        queue.async { [self] in
            guard var line = Self.fields(of: message) else { return }
            line["kind"] = message.kind
            line["receivedMacMs"] = receivedMacMs
            if let deviceMs = line["wallMs"] as? Double, let offsetMs {
                line["macMs"] = deviceMs - offsetMs
            }
            write(line, to: "\(device).jsonl")
        }
    }

    /// A keyboard console line, written to `keyboard.jsonl` with its board time and, once the board clock is known,
    /// its Mac time. `offsetMs` is Mac time minus board time.
    func record(_ line: KeyboardLine, receivedMacMs: Double, offsetMs: Double?) {
        queue.async { [self] in
            var fields: [String: Any] = ["kind": line.kind, "receivedMacMs": receivedMacMs]
            switch line {
            case let .key(row, col, pressed, _):
                fields["row"] = row
                fields["col"] = col
                fields["pressed"] = pressed
            case let .layer(highest, mask, _):
                fields["highest"] = highest
                fields["mask"] = mask
            case let .move(side, x, y, _):
                fields["side"] = side.rawValue
                fields["x"] = x
                fields["y"] = y
            case let .scroll(vertical, horizontal, _):
                fields["vertical"] = vertical
                fields["horizontal"] = horizontal
            case let .speed(percent):
                fields["percent"] = percent
            case let .practice(on, _):
                fields["on"] = on
            case .tick:
                break
            }
            if let boardMs = line.boardMs {
                fields["boardMs"] = boardMs
                if let offsetMs { fields["macMs"] = boardMs + offsetMs }
            }
            write(fields, to: "keyboard.jsonl")
        }
    }

    func note(_ kind: String, _ fields: [String: Any]) {
        nonisolated(unsafe) let fields = fields
        queue.async { [self] in
            var line = fields
            line["kind"] = kind
            line["macMs"] = Date().timeIntervalSince1970 * 1000
            write(line, to: "session.jsonl")
        }
    }

    func close() {
        queue.sync {
            files.values.forEach { try? $0.close() }
            files = [:]
        }
    }

    private func write(_ line: [String: Any], to name: String) {
        guard var data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return
        }
        data.append(0x0A)
        if files[name] == nil {
            let url = folder.appendingPathComponent(name)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            files[name] = try? FileHandle(forWritingTo: url)
        }
        files[name]?.write(data)
    }

    /// The message's own record as a dictionary, so the file keeps the device's field names.
    private static func fields(of message: DeviceMessage) -> [String: Any]? {
        let encoder = JSONEncoder()
        let data: Data? = switch message {
        case let .hello(value): try? encoder.encode(value)
        case let .inventory(value): try? encoder.encode(value)
        case let .state(value): try? encoder.encode(value)
        case let .camera(value): try? encoder.encode(value)
        case let .stats(value): try? encoder.encode(value)
        case let .frame(value): try? encoder.encode(value)
        case let .mark(value): try? encoder.encode(value)
        case let .sound(value): try? encoder.encode(value)
        case .picture, .grid, .command: nil
        case let .regions(value): try? encoder.encode(value)
        case .finger: nil  // noted by the Station with the column's finger beside it
        case let .clock(value): try? encoder.encode(value)
        case let .head(value): try? encoder.encode(value)
        }
        return data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}
