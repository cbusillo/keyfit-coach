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
            guard let row = row(for: device), !row.opening else { continue }
            openedForActivity.insert(device)
            recorder?.note("open", ["device": row.key.name])
            Task { [weak self] in await self?.openApp(on: row) }
        }
    }

    /// Opens KeyFit on a device, waits for it, and starts its camera as it was last aimed. A locked device is waited for: it carries on by itself
    /// once it is unlocked. The app is opened once. `byHand` is the person asking for the camera, so it is theirs to turn off; an activity's
    /// own camera is started by `cameraReported` as it connects.
    func bringUp(_ row: DeviceRow, byHand: Bool) async {
        guard !row.opening else { return }
        row.opening = true
        defer {
            row.opening = false
            row.asks = nil
        }
        let began = Self.nowMs
        var openedMs: Double?
        while !Task.isCancelled, Self.nowMs - began < 600_000 {
            if row.connected {
                guard byHand, row.role != .headset else { return }
                // Whether it runs already comes just after it connects.
                if row.camera == nil, Self.nowMs - began < 590_000 {
                    try? await Task.sleep(for: .milliseconds(200))
                    continue
                }
                if row.camera?.running != true { turnOn(row) }
                camerasOn.remove(row.id)
                return await checkView(row)
            }
            if let openedMs {
                // It is open and does not answer: the row says what is known.
                if Self.nowMs - openedMs > 45_000 { return }
            } else {
                let locked = await DeviceTools.isLocked(row.id)
                if row.connected { continue }
                row.lockState(locked)
                row.asks = locked == true ? "Unlock the \(row.key.name)." : nil
                if locked == false, !Task.isCancelled {
                    openedMs = Self.nowMs
                    recorder?.note("open", ["device": row.key.name])
                    await openApp(on: row)
                }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// A camera that was on is gone: its app was closed or something else came to the front. It is opened again by itself, once; closed again soon after,
    /// someone wants their phone, and it is left alone.
    func reopen(_ row: DeviceRow) async {
        guard row.role != .headset, !row.opening, Self.nowMs - (reopenedMs[row.id] ?? 0) > 600_000 else { return }
        // It may only have been the network, which comes back by itself.
        try? await Task.sleep(for: .seconds(2))
        guard !row.connected, !row.opening, await DeviceTools.isLocked(row.id) == false, !row.connected else { return }
        reopenedMs[row.id] = Self.nowMs
        recorder?.note("reopen", ["device": row.key.name])
        await bringUp(row, byHand: !camerasOn.contains(row.id))
    }

    /// Cameras that are not on, of those that are ours to turn on.
    var camerasOff: [DeviceRow] { rows.filter { $0.role != nil && $0.role != .headset && !($0.connected && $0.camera?.running == true) } }

    /// keyfit://cameras/on
    func turnOnCameras() {
        for row in camerasOff { Task { await bringUp(row, byHand: true) } }
    }

    /// The cameras an activity gains from, opened beside it: it does not wait for them.
    func bringUpCameras(for activity: Activity) async {
        let wanted = rows.filter { !$0.connected && ($0.role?.watchesHands == false && usesSide(activity) || $0.role == .above && activity.need(.phone) == .helps && usesPhone(activity)) }
        await withTaskGroup(of: Void.self) { group in
            for row in wanted { group.addTask { await self.bringUp(row, byHand: false) } }
        }
    }

    /// Compares what a camera sees with what it saw when it was last used. Pictures are held in memory only.
    func checkView(_ row: DeviceRow) async {
        askPictures(of: row, true)
        defer { askPictures(of: row, false) }
        // The lens has settled by then.
        let from = Self.nowMs + 2000
        var lastMs = from, shifts: [Double] = []
        while Self.nowMs < from + 20_000, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
            guard let taken = row.pictureMacMs, taken > lastMs, let now = row.picture else { continue }
            lastMs = taken + 500
            guard let before = cameraPlaces[row.id] else {
                cameraPlaces[row.id] = now
                return
            }
            // Not to be compared, as after a change of lens: this is its view from now on.
            guard let shift = await Task.detached(operation: { CameraPlace.shift(from: before, to: now) }).value else {
                cameraPlaces[row.id] = now
                row.moved = false
                return
            }
            shifts.append(shift)
            guard let settled = CameraPlace.settled(shifts) else { continue }
            row.moved = settled > CameraPlace.noticeable
            recorder?.note("cameraPlace", ["device": row.key.name, "shift": settled])
            // Moved, the old view stays the one to go back to until it is used from here.
            if !row.moved { cameraPlaces[row.id] = now }
            return
        }
    }

    /// Used from where it stands now, so this is its place.
    func acceptView(_ row: DeviceRow) {
        guard row.moved, let now = row.picture else { return }
        cameraPlaces[row.id] = now
        row.moved = false
    }

    private func openApp(on row: DeviceRow) async {
        guard let app = DeviceApp(role: row.role, name: row.key.name) else {
            notice = "Which KeyFit app does \(row.key.name) run? Approve it again."
            return
        }
        do {
            try await DeviceTools.bringToFront(row.id, app: app)
            row.link.hurry()
        } catch {
            recorder?.note("openFailed", ["device": row.key.name, "app": app.rawValue, "why": "\(error)"])
            notice = "Could not open \(app.title) on the \(row.key.name): \(error)"
        }
    }

    /// Turns the camera above on with its usual settings, whatever was last tried with it.
    func turnOn(_ row: DeviceRow) {
        camerasOn.insert(row.id)
        cameraAskedMs[row.id] = Self.nowMs
        row.wanted = lastSettings(of: row) ?? CaptureSettings()
        start(row)
    }

    /// How each camera was last aimed, by device, kept across restarts of either app.
    func lastSettings(of row: DeviceRow) -> CaptureSettings? {
        let kept = UserDefaults.standard.dictionary(forKey: Self.settingsKey)?[row.id] as? Data
        // Under its first name, from when only the side camera had one.
        let data = kept ?? (row.role?.watchesHands == false ? UserDefaults.standard.data(forKey: "sideCameraSettings") : nil)
        return data.flatMap { try? JSONDecoder().decode(CaptureSettings.self, from: $0) }
    }

    private func remember(_ settings: CaptureSettings, of row: DeviceRow) {
        // An experiment's: exposure held for the lights, or frames only around a press.
        guard settings.shutter == nil, settings.pressWindow == nil, let role = row.role,
              let data = try? JSONEncoder().encode(settings.remembered(watchesHands: role.watchesHands)) else { return }
        var all = UserDefaults.standard.dictionary(forKey: Self.settingsKey) ?? [:]
        all[row.id] = data
        UserDefaults.standard.set(all, forKey: Self.settingsKey)
    }

    private static let settingsKey = "cameraSettings"

    /// The camera at the person's side watches how they sit in everything they do at the keyboard.
    func usesSide(_ activity: Activity) -> Bool { activity != .wristCheck }

    /// A headset that is being worn tells the fingers apart by itself, so the phone can stay cool.
    func usesPhone(_ activity: Activity) -> Bool {
        activity.need(.phone) == .must || (activity.need(.phone) == .helps && !headsets.contains { $0.connected && $0.camera?.running == true })
    }

    /// A device has said whether its camera runs: when it connects, and at every change. It joins an activity under way, and a
    /// camera KeyFit turned on that nothing uses any more is turned off.
    func cameraReported(_ row: DeviceRow) {
        if row.role == .headset { return followHeadset() }
        guard let status = row.camera, ledWatch?.device != row.key.name else { return }
        if status.startedHere == true { camerasOn.remove(row.id) }
        if status.running { remember(status.settings, of: row) }
        if status.running, row.role == .above, currentActivity != nil, !row.viewChecked {
            row.viewChecked = true
            Task { [weak self] in await self?.checkView(row) }
        }
        let used = row.role?.watchesHands == false && (seatPrompt != nil || currentActivity.map(usesSide) ?? false) || row.role == .above && !preparing && currentActivity.map(usesPhone) ?? false
        if !status.running {
            guard used else {
                camerasOn.remove(row.id)
                return
            }
            // Again after it dropped out, but not at once: a camera that cannot start says so each time it is asked.
            let since = Self.nowMs - cameraAskedMs[row.id, default: 0]
            if since > 10_000 { return turnOn(row) }
            Task { [weak self, weak row] in
                try? await Task.sleep(for: .milliseconds(10_100 - since))
                guard let self, let row, row.connected, row.camera?.running == false, Self.nowMs - cameraAskedMs[row.id, default: 0] > 10_000 else { return }
                cameraReported(row)
            }
        } else if !used, !camerasShown, camerasOn.contains(row.id) { stop(row) }
    }

    /// The headset came off, was put on or dropped out: the camera above takes over for it, or rests again.
    func followHeadset() {
        for row in rows where row.role == .above && row.connected { cameraReported(row) }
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
            let watched = currentActivity == .wristCheck || (currentActivity != nil && (savesPictures || row.role?.watchesHands == false))
            row.link.send(.pictures(camerasShown || watched || picturesAsked[row.id, default: 0] > 0))
        }
    }

    func askPictures(of row: DeviceRow, _ on: Bool) {
        picturesAsked[row.id, default: 0] += on ? 1 : -1
        followPictures()
    }
}
