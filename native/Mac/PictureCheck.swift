import AppKit
import KeyFitKit
import SwiftUI

/// "Save pictures for checking": while it is on, each camera's pictures are kept beside the session's data, one about every two seconds and one at
/// every change worth a look, with the joints and numbers KeyFit used for that very picture. Off until the person turns it on.
extension Station {
    private static let pictureQueue = DispatchQueue(label: "keyfit.pictures", qos: .utility)

    /// Beside whatever runs, for as long as it does.
    func keepPictures() async {
        while !Task.isCancelled {
            if savesPictures { for row in rows where row.connected && row.role != nil && row.role != .headset { keepPicture(row, why: "steady", every: 1900) } }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// The picture on show now. `every`: not when one was kept this lately.
    func keepPicture(_ row: DeviceRow, why: String, every: Double = 0, numbers: [String: Double] = [:], says: String? = nil) {
        guard savesPictures, let session = recorder?.folder, let jpeg = row.picture, let taken = row.pictureMacMs, Self.nowMs - taken < 2000,
              taken - row.keptMs >= every, taken != row.keptMs || why != "steady" else { return }
        let isNew = taken != row.keptMs, side = row.role?.watchesHands == false
        row.keptMs = taken
        var all = numbers
        if side, let body = row.body, let role = row.role {
            all["elbow"] = body.elbowDegrees
            all["forearm"] = body.forearmDegrees(camera: role)
            all["wrist"] = body.wristUpDegrees(hands: row.pictureHands.map(\.landmarks), camera: role)
        }
        let kept = KeptPicture(file: "\(row.key.name)-\(Int(taken)).jpg", device: row.key.name, takenMs: taken, why: why,
                               joints: side ? Dictionary(uniqueKeysWithValues: (row.body?.found ?? [:]).map { ($0.key.rawValue, $0.value) }) : nil,
                               hands: row.pictureHands.map(\.landmarks), handScores: row.pictureHands.compactMap(\.trackerScore), numbers: all, says: says)
        Self.pictureQueue.async {
            let folder = session.appendingPathComponent(KeptPictures.folder, isDirectory: true), log = session.appendingPathComponent(KeptPictures.log)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if isNew { try? jpeg.write(to: folder.appendingPathComponent(kept.file)) }
            guard let line = try? JSONEncoder().encode(kept) else { return }
            if !FileManager.default.fileExists(atPath: log.path) { FileManager.default.createFile(atPath: log.path, contents: nil) }
            guard let handle = try? FileHandle(forWritingTo: log) else { return }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line + Data("\n".utf8))
            try? handle.close()
        }
    }

    /// Called with each new picture: one when the tracker stops being sure, not one for every unsure picture.
    func lookForDoubt(_ row: DeviceRow) {
        guard savesPictures, activityTask != nil || seatTask != nil else { return }
        let unsure = row.role?.watchesHands == false
            ? ["ear", "shoulder", "elbow", "wrist"].contains { name in (row.body?.found.first { $0.key.rawValue == name }?.value[2] ?? 0) < (name == "ear" ? BodyPoints.earInSight : 0.5) }
            : row.pictureHands.isEmpty
        if unsure, !row.wasUnsure { keepPicture(row, why: "unsure", every: 500) }
        row.wasUnsure = unsure
    }

    /// Kept two weeks, and never more than 2 GB of them.
    func dropOldPictures() {
        let root = sessionsRoot
        Self.pictureQueue.async {
            let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
            let sessions = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            let files = sessions.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent(KeptPictures.log).path) }.flatMap { session in
                (try? FileManager.default.contentsOfDirectory(at: session.appendingPathComponent(KeptPictures.folder), includingPropertiesForKeys: keys)) ?? []
            }.filter { $0.pathExtension == "jpg" }.compactMap { url -> (url: URL, made: Date, bytes: Int)? in
                guard let values = try? url.resourceValues(forKeys: Set(keys)), let made = values.contentModificationDate, let bytes = values.fileSize else { return nil }
                return (url, made, bytes)
            }
            for url in KeptPictures.expired(files, now: Date()) { try? FileManager.default.removeItem(at: url) }
        }
    }

    /// keyfit://pictures/sheet?session=<folder name>, or the latest with pictures. Written beside them; `show` opens it.
    func makeSheets(_ name: String?, show: Bool) {
        let root = sessionsRoot
        Self.pictureQueue.async {
            let sessions = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
                .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent(KeptPictures.log).path) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            guard let session = name.map({ root.appendingPathComponent($0) }) ?? sessions.last else {
                Task { @MainActor [weak self] in self?.notice = "No pictures have been saved yet." }
                return
            }
            var made: [URL] = []
            for (i, sheet) in KeptPictures.sheets(session: session).enumerated() {
                let url = session.appendingPathComponent("contact-sheet-\(i + 1).png")
                guard let to = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { continue }
                CGImageDestinationAddImage(to, sheet, nil)
                if CGImageDestinationFinalize(to) { made.append(url) }
            }
            Task { @MainActor [weak self, made] in
                self?.notice = made.isEmpty ? "That session has no pictures." : "Contact sheets: \(made[0].path)"
                if show, !made.isEmpty { NSWorkspace.shared.open(made, withApplicationAt: URL(fileURLWithPath: "/System/Applications/Preview.app"), configuration: NSWorkspace.OpenConfiguration()) }
            }
        }
    }
}

struct PictureCheckView: View {
    @Bindable var station: Station

    var body: some View {
        HStack {
            Toggle("Save pictures for checking", isOn: $station.savesPictures).toggleStyle(.switch)
            // In words as well: a switch left off was missed.
            Text(station.savesPictures ? "On. Kept on this Mac for two weeks." : "Off. No pictures are saved.").foregroundStyle(station.savesPictures ? .orange : .secondary)
            Spacer()
            Button("Show the latest") { station.makeSheets(nil, show: true) }
        }
    }
}
