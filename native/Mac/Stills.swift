import Foundation
import KeyFitKit

/// Pictures of how the person sits, one every few seconds, from one device's live picture into a folder. Only when asked for, with one link:
/// a link for every picture made the window flash.
extension Station {
    /// Until the activity under way, or the next to begin, has ended; or for `seconds` when there is none to follow. Never past 20 minutes.
    func keepStills(of row: DeviceRow, in folder: URL, every: Double, seconds: Double?) {
        stillsTasks[row.id]?.cancel()
        stillsTasks[row.id] = Task { [weak self] in
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            self?.askPictures(of: row, true)
            defer { self?.askPictures(of: row, false) }
            let began = Self.nowMs
            var followed = false, count = 0
            while !Task.isCancelled, let self, Self.nowMs - began < min(seconds ?? 1200, 1200) * 1000 {
                if seconds == nil {
                    if currentActivity != nil { followed = true } else if followed { break }
                }
                // While a drill only waits, nobody is typing yet.
                let ready = seconds != nil || (currentActivity != nil && introPrompt == nil && !preparing)
                if ready, let jpeg = row.picture, let taken = row.pictureMacMs, Self.nowMs - taken < 2000 {
                    count += 1
                    try? jpeg.write(to: folder.appendingPathComponent("\(Int(taken)).jpg"))
                }
                try? await Task.sleep(for: .seconds(max(every, 1)))
            }
            self?.notice = "Kept \(count) pictures from the \(row.key.name)."
        }
    }
}
