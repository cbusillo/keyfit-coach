import Foundation

/// Settings read from the keyboard's firmware files, so a report states what the keyboard actually does.
public enum Firmware {
    /// The debounce the firmware is built with, in words. QMK's own default applies when no file sets one; the default
    /// is QMK's (docs/feature_debounce_type.md), not ours.
    public static func debounce(repository: URL) -> String {
        let folder = repository.appendingPathComponent("firmware/thumbfit")
        let files = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { ["config.h", "rules.mk", "keyboard.json"].contains($0.lastPathComponent) }
            .sorted { $0.path < $1.path }
        var found: [String] = []
        for file in files {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") where line.range(of: "debounce", options: .caseInsensitive) != nil {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") || trimmed.hasPrefix("#") && !trimmed.hasPrefix("#define") { continue }
                let relative = file.path.components(separatedBy: "/firmware/thumbfit/").last.map { "firmware/thumbfit/" + $0 } ?? file.path
                found.append("\(trimmed) (\(relative))")
            }
        }
        if !FileManager.default.fileExists(atPath: folder.path) { return "unknown: no firmware folder at \(folder.path)" }
        return found.isEmpty ? "firmware sets none, so QMK's default applies: 5 ms, sym_defer_g" : found.joined(separator: "; ")
    }
}
