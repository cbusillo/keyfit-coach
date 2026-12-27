import Foundation
import KeyFitKit

/// Gets the devices an activity uses ready (GettingReady in KeyFitKit): opens KeyFit on the ones that are unlocked, asks for what only
/// a person can do, and turns cameras on and off again. Each app is opened once per Start and never a second time.
extension Station {
    private static let camerasKey = "camerasKeyFitTurnedOn"

    /// Cameras KeyFit turned on and has not yet heard are off. Kept across restarts: a stop sent while the iPhone was out of reach is lost.
    var camerasOn: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.camerasKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Self.camerasKey) }
    }

    private func row(for device: GettingReady.Device) -> DeviceRow? {
        switch device {
        case .keyboard: nil
        case .headset: rows.first { $0.role == .headset }
        case .phone: rows.first { $0.role == .above }
        }
    }

    private var deviceStates: [GettingReady.Device: GettingReady.State] {
        var states: [GettingReady.Device: GettingReady.State] = [.keyboard: .init(connected: keyboardConnected && lessonPosition("F") != nil)]
        for device in [GettingReady.Device.headset, .phone] {
            if let row = row(for: device) { states[device] = .init(connected: row.connected, locked: row.locked) }
        }
        return states
    }

    /// Returns when the activity can begin, or false when it was stopped first. What only helps is seen to on the side.
    func getReady(for activity: Activity) async -> Bool {
        preparing = true
        defer {
            preparing = false
            activityNote = ""
        }
        let helpers = Task { [weak self] in
            // A fresh look: what is known of a lock can be several seconds old.
            await self?.lookAtLocks(for: activity)
            self?.openApps(for: activity)
        }
        while !Task.isCancelled {
            openApps(for: activity)
            let step = GettingReady.next(activity, states: deviceStates, opened: openedForActivity)
            if step.ready { return true }
            activityNote = keyboardConnected && step.ask == "Plug in the keyboard." ? "One moment." : step.ask ?? "One moment."
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { await lookAtLocks(for: activity) }
        }
        helpers.cancel()
        return false
    }

    private func lookAtLocks(for activity: Activity) async {
        for device in [GettingReady.Device.headset, .phone] where activity.need(device) != .no {
            guard let row = row(for: device), !row.connected else { continue }
            let locked = await DeviceTools.isLocked(row.id)
            if !row.connected { row.lockState(locked) }
        }
    }

    private func openApps(for activity: Activity) {
        guard currentActivity == activity else { return }
        for device in GettingReady.next(activity, states: deviceStates, opened: openedForActivity).open {
            guard let row = row(for: device) else { continue }
            openedForActivity.insert(device)
            recorder?.note("open", ["device": row.key.name])
            Task { [weak self] in await self?.openApp(on: row) }
        }
    }

    /// By hand, from the device's row: a locked device says so there instead.
    func openByHand(_ row: DeviceRow) async {
        guard !row.opening else { return }
        row.opening = true
        defer { row.opening = false }
        let locked = await DeviceTools.isLocked(row.id)
        if !row.connected { row.lockState(locked) }
        if locked != true { await openApp(on: row) }
    }

    private func openApp(on row: DeviceRow) async {
        guard let app = DeviceApp(role: row.role, name: row.key.name) else {
            notice = "Which KeyFit app does \(row.key.name) run? Approve it again."
            return
        }
        do { try await DeviceTools.bringToFront(row.id, app: app) } catch {
            recorder?.note("openFailed", ["device": row.key.name, "app": app.rawValue, "why": "\(error)"])
            notice = "Could not open \(app.title) on the \(row.key.name): \(error)"
        }
    }

    /// Turns the camera above on with its usual settings, whatever was last tried with it.
    func turnOn(_ row: DeviceRow) {
        camerasOn.insert(row.id)
        cameraAskedMs = Self.nowMs
        // One that watches the person keeps the lens it was set to, or its pictures would not compare.
        if row.role?.watchesHands ?? true { row.wanted = CaptureSettings() }
        start(row)
    }

    /// A headset that is being worn tells the fingers apart by itself, so the phone can stay cool.
    func usesPhone(_ activity: Activity) -> Bool {
        activity.need(.phone) == .must || (activity.need(.phone) == .helps && !headsets.contains { $0.camera?.running == true })
    }

    /// A device has said whether its camera runs: when it connects, and at every change. It joins an activity under way, and a
    /// camera KeyFit turned on that nothing uses any more is turned off.
    func cameraReported(_ row: DeviceRow) {
        guard let running = row.camera?.running else { return }
        let used = row.role == .above && !preparing && currentActivity.map(usesPhone) ?? false
        if !running {
            // Again after it dropped out, but not at once: a camera that cannot start says so each time it is asked.
            if used, Self.nowMs - cameraAskedMs > 10_000 { turnOn(row) } else if !used { camerasOn.remove(row.id) }
        } else if !used, !camerasShown, camerasOn.contains(row.id) { stop(row) }
    }

    /// The Cameras section was opened or closed by hand: opening it is asking to see them. One that was left open starts nothing by itself.
    func showCameras(_ shown: Bool, byHand: Bool) {
        camerasShown = shown
        followPictures()
        guard byHand else { return }
        for row in rows where row.role != .headset && row.connected {
            if row.camera?.running == true { start(row) } else if shown { turnOn(row) }
            if !shown { cameraReported(row) }
        }
    }

    /// Pictures only while something looks at them: making and sending 14 a second all day helped run an iPhone flat on its charger.
    func followPictures() {
        for row in rows where row.connected && row.role != .headset {
            let watched = currentActivity == .wristCheck || (currentActivity != nil && row.role?.watchesHands == false)
            row.link.send(.pictures(camerasShown || watched || picturesAsked[row.id, default: 0] > 0))
        }
    }

    func askPictures(of row: DeviceRow, _ on: Bool) {
        picturesAsked[row.id, default: 0] += on ? 1 : -1
        followPictures()
    }
}
