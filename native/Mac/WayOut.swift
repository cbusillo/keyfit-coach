import AppKit
import Carbon.HIToolbox
import KeyFitKit

/// How a person leaves a drill from the split keyboard itself (HoldToStop in KeyFitKit), and what it leaves alone while a drill only waits.
extension Station {
    /// A drill started on the Mac waits with the keyboard and its balls still the Mac's own: they are kept only once it begins. One started
    /// from the headset keeps them from the start, since the tap on F would be typed into whatever app is in front.
    var waitsFree: Bool { introPrompt != nil && !startedFromHeadset }

    /// Whether a key on the split keyboard goes no further than KeyFit. One typed into another app is never recorded or passed on: it may be a password.
    /// A password asked for by macOS can lie over KeyFit while it still counts as the app in front.
    var keysStayHere: Bool { practiceHolds || (NSApp.isActive && !IsSecureEventInputEnabled()) }

    /// Whether what is typed may be a password, by the same signs that make the typing log pause.
    func mayBePassword() -> Bool {
        IsSecureEventInputEnabled() || NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(TypingTap.privateApps.contains) ?? false || passwordPrompts.waiting()
    }

    /// The keys held down, for what leaves this window: the headset's picture and the status file. Never those of another app's typing.
    var shownPressed: [String] { keysStayHere ? pressedKeys.sorted() : [] }

    /// Whether a press may count in a drill now.
    var takesPresses: Bool { !drilling || practiceHolds || (waitsFree && NSApp.isActive) }

    /// A key on the split keyboard, passed on when it is known not to be the way out.
    func splitKey(_ event: HoldToStop.Event, take: (HoldToStop.Event) -> Void) {
        guard drilling else {
            holdToStop.forget()
            stopping = false
            return take(event)
        }
        let isWayOut = drawing?.keys.contains { $0.id == event.key && label(row: $0.row, col: $0.col, layer: 0) == "Esc" } ?? false
        for passed in holdToStop.key(event, isWayOut: isWayOut) { take(passed) }
        guard let press = holdToStop.waiting else {
            stopping = false
            return
        }
        Task { [weak self] in
            // Said only once it is longer than a tap.
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, holdToStop.waiting == press else { return }
            stopping = true
            try? await Task.sleep(for: .milliseconds(HoldToStop.holdMs - 400))
            guard holdToStop.ends(press) else { return }
            stopping = false
            recorder?.note("heldToStop", [:])
            halt()
        }
    }

    /// Keeps the tap on F and a held Esc, which reach the Mac while a drill waits, from being typed or beeping in KeyFit's window.
    func quietWaitingKeys() -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            ["f", "\u{1B}"].contains(event.charactersIgnoringModifiers?.lowercased()) && event.modifierFlags.isDisjoint(with: [.command, .control, .option]) ? nil : event
        }
    }

    /// Only once every key is up: Esc is still down, and repeating, as it ends the wait.
    func endQuiet(_ monitor: Any) {
        Task { [weak self] in
            while let self, !pressedKeys.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
            try? await Task.sleep(for: .milliseconds(100))
            NSEvent.removeMonitor(monitor)
        }
    }
}
