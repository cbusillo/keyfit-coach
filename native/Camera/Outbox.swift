import Foundation
import KeyFitKit
import os

/// Where everything the app reports goes: to the Mac over the link once the device has a key, and the state
/// changes also to the system log. Until a link exists, the latest standing messages wait here for it.
final class Outbox: @unchecked Sendable {
    private let lock = NSLock()
    private var link: DeviceLink?
    private var waiting: [String: DeviceMessage] = [:]
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "keyfit", category: "link")

    func send(_ message: DeviceMessage) {
        if case let .state(state) = message {
            log.info("device state: \(state.reason, privacy: .public), camera \(state.cameraAccess, privacy: .public), \(state.appState, privacy: .public)")
        }
        let link = lock.withLock { () -> DeviceLink? in
            if self.link == nil, message.isStanding { waiting[message.kind] = message }
            return self.link
        }
        link?.send(message)
    }

    func attach(_ link: DeviceLink) {
        let held = lock.withLock { () -> [DeviceMessage] in
            self.link = link
            defer { waiting = [:] }
            return Array(waiting.values)
        }
        held.forEach(link.send)
        link.start()
    }

    func note(_ text: String) {
        log.info("\(text, privacy: .public)")
    }
}
