import AppKit
import CryptoKit
import IOKit.hid
import KeyFitKit
import Observation
import SwiftUI

/// The log of everyday typing: off until the person turns it on, in this window or the menu bar and nowhere else, so no keyfit://
/// link can start it. The full log is encrypted with a key only KeyFit can take from the Keychain; the counts made from it
/// (TypingSlips) go to `typing-counts.json` in the sessions folder.
@MainActor @Observable
final class TypingRecorder {
    enum Status: Equatable {
        case off, needsPermission, recording, paused(TypingPause), failed(String)

        var words: String {
            switch self {
            case .off: "Off. Nothing you type is saved."
            case .needsPermission: "Waiting: turn KeyFit on under Input Monitoring in System Settings."
            case .recording: "Recording everything you type, on this Mac only."
            case let .paused(why): "Paused: \(why.rawValue)."
            case let .failed(why): "Not recording: \(why)"
            }
        }

        var symbol: String {
            switch self {
            case .recording: "record.circle.fill"
            case .paused: "pause.circle"
            case .needsPermission, .failed: "exclamationmark.circle"
            case .off: "keyboard"
            }
        }
    }

    private(set) var status = Status.off
    private(set) var note = ""
    private static let defaultsKey = "recordsTyping"
    private var clock: Task<Void, Never>?
    private var tap: TypingTap?
    private var store: TypingStore?
    private var frontApp: (any NSObjectProtocol)?
    private let counts: URL

    init(countsIn folder: URL) {
        counts = folder.appendingPathComponent("typing-counts.json")
        if UserDefaults.standard.bool(forKey: Self.defaultsKey) { turnOn() }
    }

    var isOn: Bool { status != .off }

    func set(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.defaultsKey)
        note = ""
        if on { turnOn() } else { turnOff() }
    }

    private func turnOn() {
        guard clock == nil else { return }
        do { store = try openStore() } catch {
            status = .failed("\(error.localizedDescription)")
            return
        }
        if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }
        status = .needsPermission
        clock = Task { [weak self] in
            var seconds = 0
            while !Task.isCancelled {
                self?.second(seconds)
                seconds += 1
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func turnOff() {
        clock?.cancel()
        clock = nil
        if let frontApp { NSWorkspace.shared.notificationCenter.removeObserver(frontApp) }
        frontApp = nil
        tap?.stop()
        if let tap { store?.add(tap.drain()) }
        store?.count()
        tap = nil
        store = nil
        status = .off
    }

    private func second(_ number: Int) {
        guard let tap else {
            if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted { listen() }
            return
        }
        let now = store?.problem.map(Status.failed) ?? tap.pause.map(Status.paused) ?? .recording
        if now != status { status = now }
        if number % 10 == 9 { store?.add(tap.drain()) }
        if number % 300 == 299 { store?.count() }
    }

    private func listen() {
        let tap = TypingTap()
        tap.app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        frontApp = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { [weak tap] change in
            tap?.app = (change.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
        }
        tap.start()
        self.tap = tap
        store?.count()
        status = .recording
    }

    /// Drops the last five minutes, from memory and from disk.
    func forget() {
        let since = Date().timeIntervalSince1970 * 1000 - 5 * 60000
        if let tap { store?.add(tap.drain()) }
        withStore { $0.forget(since: since) }
        note = "The last 5 minutes are gone."
    }

    func deleteEverything() {
        _ = tap?.drain()
        withStore { $0.deleteLogs() }
        note = "Every full log is deleted. The counts are kept."
    }

    private func openStore() throws -> TypingStore {
        try TypingStore(counts: counts, folder: URL.applicationSupportDirectory.appendingPathComponent("KeyFit/typing-log", isDirectory: true), key: TypingLogKey.read())
    }

    private func withStore(_ act: (TypingStore) -> Void) {
        do { try act(store ?? openStore()) } catch { note = "\(error.localizedDescription)" }
    }
}

enum TypingLogKey {
    /// Made once. The login keychain gives it to KeyFit alone; another program asking makes macOS ask the person first.
    static func read() throws -> SymmetricKey {
        let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.shinycomputers.keyfit.typing-log", kSecAttrAccount: "key"]
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data { return SymmetricKey(data: data) }
        // Any other failure must not replace a key that logs depend on.
        guard status == errSecItemNotFound else { throw TypingStore.Failure("the Keychain would not give the log's key (\(status)).") }
        let key = SymmetricKey(size: .bits256)
        let added = SecItemAdd(item.merging([kSecValueData: key.withUnsafeBytes { Data($0) }, kSecAttrLabel: "KeyFit typing log"]) { $1 } as CFDictionary, nil)
        guard added == errSecSuccess else { throw TypingStore.Failure("the Keychain would not keep the log's key (\(added)).") }
        return key
    }
}

/// The switch and what it is doing, in the window and in the menu bar.
struct TypingRecorderControls: View {
    let recorder: TypingRecorder

    var body: some View {
        Toggle("Record my typing", isOn: Binding(get: { recorder.isOn }, set: { recorder.set($0) }))
        Text(recorder.note.isEmpty ? recorder.status.words : recorder.note).foregroundStyle(.secondary)
        if recorder.status == .needsPermission {
            Button("Open Input Monitoring") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!) }
        }
        Button("Forget the last 5 minutes") { recorder.forget() }.disabled(!recorder.isOn)
    }
}

struct TypingRecorderView: View {
    let recorder: TypingRecorder
    @State private var asksToDelete = false

    var body: some View {
        HStack {
            TypingRecorderControls(recorder: recorder)
            Spacer()
            Button("Delete all logs…") { asksToDelete = true }
                .confirmationDialog("Delete every full typing log?", isPresented: $asksToDelete) {
                    Button("Delete", role: .destructive) { recorder.deleteEverything() }
                } message: { Text("This cannot be undone. The counts are kept.") }
        }
    }
}
