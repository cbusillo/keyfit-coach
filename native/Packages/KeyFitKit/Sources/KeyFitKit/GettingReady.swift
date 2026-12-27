import Foundation

/// What an activity needs before it can begin, and the one thing to do about it next: KeyFit does what it can by itself, and asks
/// the person for one thing at a time for the rest.
public enum GettingReady {
    public enum Need: Equatable, Sendable { case no, helps, must }

    public enum Device: String, CaseIterable, Sendable { case keyboard, headset, phone }

    /// What is known of a device: whether its KeyFit app answers, and if not, whether the device is locked (nil: it cannot be reached).
    public struct State: Equatable, Sendable {
        public var connected: Bool
        public var locked: Bool?

        public init(connected: Bool, locked: Bool? = nil) {
            self.connected = connected
            self.locked = locked
        }
    }

    public struct Step: Equatable, Sendable {
        /// Devices whose app to open now, once each.
        public var open: Set<Device> = []
        /// What only the person can do; nil when nothing keeps the activity from beginning, or an app is on its way.
        public var ask: String?
        public var ready = false
    }

    /// `opened` are the devices already tried since Start: never twice, or the app would keep jumping to the front.
    public static func next(_ activity: Activity, states: [Device: State], opened: Set<Device>) -> Step {
        var step = Step()
        for device in Device.allCases where activity.need(device) != .no {
            let state = states[device] ?? State(connected: false)
            guard !state.connected else { continue }
            let canOpen = device != .keyboard && state.locked == false && !opened.contains(device)
            if canOpen { step.open.insert(device) }
            guard activity.need(device) == .must, step.ask == nil else { continue }
            step.ask = canOpen ? "Opening KeyFit on the \(device == .headset ? "headset" : "iPhone")." : ask(device, state)
        }
        step.ready = Device.allCases.allSatisfy { activity.need($0) != .must || states[$0]?.connected == true }
        if step.ready { step.ask = nil }
        return step
    }

    private static func ask(_ device: Device, _ state: State) -> String {
        switch device {
        case .keyboard: "Plug in the keyboard."
        case .headset: state.locked == false ? "Open KeyFit on the headset." : "Put on the headset."
        case .phone: state.locked == false ? "Open KeyFit Camera on the iPhone." : "Unlock the iPhone."
        }
    }
}

extension Activity {
    /// The headset sees the hands and shows the words, and the iPhone above sees them too: most things only gain from them.
    public func need(_ device: GettingReady.Device) -> GettingReady.Need {
        switch (self, device) {
        case (.logiTest, .keyboard), (.shortLogi, .keyboard), (.arrowsLogi, .keyboard): .no
        case (_, .keyboard): .must
        case (.wristCheck, _): .must
        case (_, .headset): .helps
        // From above it tells the fingers apart when no headset is worn.
        case (.lesson, .phone), (.splitTest, .phone), (.shortSplit, .phone), (.arrows, .phone): .helps
        case (_, .phone): .no
        }
    }
}
