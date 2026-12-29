import Foundation
import KeyFitKit
import os

/// Saved pictures played in place of a camera's own, for trying what a person would otherwise have to act out.
final class Replay: Sendable {
    private let state = OSAllocatedUnfairLock<(device: String, files: [URL], at: Int)>(initialState: ("", [], 0))

    func play(_ folder: URL?, as device: String) {
        let files = folder.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        let own = files.filter { $0.lastPathComponent.hasPrefix(device) && $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        state.withLock { $0 = (device, own, 0) }
    }

    /// The next saved picture with everything else as it was taken, or the picture itself.
    func stand(in taken: CameraPicture, for device: String) -> CameraPicture {
        let file = state.withLock { state -> URL? in
            guard state.device == device, !state.files.isEmpty else { return nil }
            defer { state.at += 1 }
            return state.files[state.at % state.files.count]
        }
        guard let saved = file.flatMap({ try? Data(contentsOf: $0) }) else { return taken }
        var picture = taken
        picture.jpeg = saved
        return picture
    }
}
