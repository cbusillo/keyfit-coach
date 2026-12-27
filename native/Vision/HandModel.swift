import ARKit
import Foundation
import KeyFitKit
import Observation
import QuartzCore
import UIKit
import os

/// Runs ARKit hand tracking while the immersive space is open and sends every hand update to the Mac as a frame.
@MainActor @Observable
final class HandModel {
    static let spaceID = "hands", windowID = "main"

    /// The Mac's (or the button's) wish; the window opens or closes the space to match. It outlives the space, which
    /// the system closes when the headset comes off.
    var wantsTracking: Bool {
        didSet { spaceRequest += 1 }
    }
    /// Changes whenever the space should be opened or closed again.
    private(set) var spaceRequest = 0
    private(set) var spaceOpen = false
    @ObservationIgnored private(set) var windowInFront = false
    /// The system has said that the space is open; what is in it can appear before that, and even when it then fails.
    var spaceStands = false
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored var askingForSpace = false
    private(set) var status = "Waiting to start."
    private(set) var linkNote = "Not approved on the Mac yet."
    let outbox = Outbox()
    private var session: ARKitSession?
    private var authorization = "notDetermined"
    private var sender: Task<Void, Never>?
    /// The tutor, as the Mac shows it: the keyboard to draw, and what is lit and said right now.
    var drawing: KeyboardDrawing?
    var screen = TutorScreen.blank
    /// Shown in place of the keyboard while the person is led into their position.
    var seat: SeatSetup?
    /// Each half's place in the world, once enough presses agree (Placement.swift).
    var poses: [HandSides.Side: KeyboardPlacement.Pose] = [:]
    var placementNote = "Type a little with both hands to place the keyboard."
    var pairs: [HandSides.Side: [KeyboardPlacement.Pair]] = [:]
    var missesInARow: [HandSides.Side: Int] = [:]
    /// How far each wrist is bent, over the last second.
    private(set) var wristNote = ""
    /// The last second of each hand's joints, for finding the fingertip behind each press.
    let history = HandHistory()
    /// The lit keys drawn over the real keyboard.
    @ObservationIgnored let overlay = KeyOverlay()
    private var power = DevicePower()
    /// The check against the printed block, while it runs.
    var slopeCheck: SlopeCheckRunner?
    /// The check is over and nothing should take its place: KeyFit goes away, as when its window is closed.
    private(set) var leavesQuietly = false
    @ObservationIgnored let inbox = HandInbox()
    #if targetEnvironment(simulator)
    @ObservationIgnored let pretend = PretendRoom()
    @ObservationIgnored private var pretending: Task<Void, Never>?
    #endif
    @ObservationIgnored private let worn = WornWatch()

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        // Tracking starts at launch unless told otherwise, so nothing on the headset needs a tap.
        wantsTracking = !arguments.contains("-noautostart")
        if arguments.contains("-slopecheck") { slopeCheck = SlopeCheckRunner(inbox: inbox) { [weak self] atTheEnd in
            self?.leavesQuietly = atTheEnd
            self?.slopeCheck = nil
        } }
        Task { await readAuthorization() }
        report("launch")
        reportTracking()
        waitForKey()
        // Also while tracking is off, so heat and charging can be watched between runs.
        Task { [weak self] in
            while !Task.isCancelled {
                self?.report("power")
                try? await Task.sleep(for: .seconds(30))
            }
        }
        Task { [weak self] in
            while !Task.isCancelled {
                self?.readWrists()
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    private func readWrists() {
        let words = HandSides.Side.allCases.compactMap { side in
            WristBend.middle(history.recentBends(side: side)).map { "\(side.rawValue) \($0.words)" }
        }
        let note = words.isEmpty ? "" : "Wrists: " + words.joined(separator: "; ")
        if note != wristNote { wristNote = note }
    }

    func note(_ text: String) {
        status = text
        outbox.note(text)
        report(text)
    }

    // MARK: Link

    /// The Mac puts the key in Documents when it approves this headset; until then, look again every few seconds.
    private func waitForKey() {
        let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(LinkKey.fileName)
        guard let data = try? Data(contentsOf: file), let key = try? JSONDecoder().decode(LinkKey.self, from: data) else {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.waitForKey()
            }
            return
        }
        let link = DeviceLink(key: key) { [weak self] command in
            Task { @MainActor in self?.obey(command) }
        }
        link.onEvent = { [weak self] event in
            Task { @MainActor in self?.linkNote = "Link: \(event)" }
        }
        let device = UIDevice.current
        outbox.send(.hello(DeviceHello(deviceID: key.deviceID, name: key.name, model: "Apple Vision Pro", system: "\(device.systemName) \(device.systemVersion)")))
        outbox.attach(link)
        linkNote = "Approved as \(key.name)."
    }

    private func obey(_ command: MacMessage) {
        switch command {
        case .start: wantsTracking = true
        case .stop: wantsTracking = false
        case let .keyboard(drawing):
            self.drawing = drawing
            report("tutor keyboard: \(drawing.keys.count) keys")
        case let .screen(screen):
            self.screen = screen
        case let .seat(setup):
            seat = setup
        // Sent by the link itself when the Mac is gone: nothing would end it then.
        case .pictures(false):
            seat = nil
        case let .press(press): place(press)
        default: break
        }
    }

    /// Asks the Mac to run one of its keyfit:// links (only session and thumb test starts and stops are accepted).
    func ask(_ link: String) {
        outbox.send(.command(link))
    }

    // MARK: Space and tracking

    /// A new space starts a new world: positions from the last one no longer mean anything, so both halves are
    /// placed again.
    func spaceOpened() {
        spaceOpen = true
        HandSides.Side.allCases.forEach(forgetPlacement)
        status = "Waiting to be worn."
        #if targetEnvironment(simulator)
        if slopeCheck != nil { return pretendToBeWorn() }
        #endif
        // No hands from a headset nobody is wearing: one on the desk took something for a hand.
        worn.start(changed: { [weak self] in
            guard $0 else { self?.takenOff(); return }
            self?.start()
            self?.slopeCheck?.worn()
        }, problem: { [weak self] in
            self?.note($0)
            self?.start()
        })
    }

    #if targetEnvironment(simulator)
    private func pretendToBeWorn() {
        slopeCheck?.worn()
        slopeCheck?.stand(before: PretendRoom.head)
        worn.start(changed: { _ in }, problem: { [weak self] in self?.note($0) })
        pretending?.cancel()
        pretending = Task { [weak self] in
            guard let self else { return }
            await pretend.run(into: inbox, pinched: { words in
                guard let runner = self.slopeCheck else { return }
                switch words {
                case "Start" where runner.check == nil: runner.start()
                case "Next" where runner.check?.offersNext == true: runner.next()
                case "Stop", "Close": runner.close()
                default: break
                }
            }, worn: { worn in
                guard worn else { return }
                self.slopeCheck?.worn()
                self.slopeCheck?.stand(before: PretendRoom.head)
            }, eyes: { self.worn.head })
        }
    }
    #endif

    /// The panel goes in front of the head as soon as that is known.
    func standPanel() async {
        while !Task.isCancelled, let slopeCheck {
            #if !targetEnvironment(simulator)
            if slopeCheck.place == nil, let head = worn.head { slopeCheck.stand(before: head) }
            #endif
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    private func takenOff() {
        stopHands()
        status = "Not being worn."
        reportTracking()
        report("not worn")
    }

    private func stopHands() {
        session?.stop()
        session = nil
        sender?.cancel()
        sender = nil
    }

    func spaceClosed() {
        spaceOpen = false
        #if targetEnvironment(simulator)
        pretending?.cancel()
        #endif
        worn.stop()
        stopHands()
        status = wantsTracking ? "The system closed the space; it opens again when the app is in front." : "Stopped."
        reportTracking()
        report("space closed")
        // KeyFit may be in front again before the old space has quite closed; what asked for a new one then found this one still open.
        askAgain()
    }

    /// Right after the headset wakes the first try can fail.
    func spaceFailed() {
        note("the space could not open")
        spaceOpen = false
        askAgain()
    }

    private func askAgain() {
        spaceStands = false
        asking?.cancel()
        asking = Task { [weak self] in
            for _ in 0 ..< 10 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, wantsTracking, !spaceStands else { return }
                if windowInFront { spaceRequest += 1 }
            }
        }
    }

    /// Back in front with tracking wanted: open the space again.
    func phaseChanged(_ phase: String) {
        windowInFront = phase == "active"
        report("scene \(phase)")
        if phase == "active", wantsTracking, !spaceOpen { spaceRequest += 1 }
    }

    private func readAuthorization() async {
        let result = await ARKitSession().queryAuthorization(for: [.handTracking])
        authorization = Self.describe(result[.handTracking])
        report("authorization read")
    }

    private func start() {
        guard HandTrackingProvider.isSupported else { return note("hand tracking is not supported here") }
        let provider = HandTrackingProvider()
        let session = ARKitSession()
        self.session = session
        status = "Starting hand tracking…"
        Task {
            let result = await session.requestAuthorization(for: [.handTracking])
            authorization = Self.describe(result[.handTracking])
            report("authorization \(authorization)")
            guard authorization == "authorized" else { return note("hand tracking not allowed: allow it on the headset") }
            do {
                try await session.run([provider])
            } catch {
                return note("hand tracking failed to start: \(error.localizedDescription)")
            }
            // Taken off again meanwhile.
            guard self.session === session else { return session.stop() }
            status = "Tracking."
            reportTracking()
            report("tracking")
            let stream = HandStream(outbox: outbox, history: history, inbox: inbox)
            sender = Task.detached {
                // Stats go out every second whether or not any hand arrives, so "no hand" reads as no hand, not silence.
                async let stats: Void = stream.reportEverySecond()
                await stream.run(provider)
                _ = await stats
            }
        }
    }

    private func reportTracking() {
        outbox.send(.camera(CameraStatus(settings: CaptureSettings(), running: session != nil)))
    }

    func report(_ reason: String) {
        let application = UIApplication.shared
        let appState = switch application.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "unknown"
        }
        // The headset has no camera for apps: its access is hand tracking.
        var record = DeviceStateRecord(
            wallMs: Date().timeIntervalSince1970 * 1000, reason: reason, cameraAccess: authorization,
            unlocked: application.isProtectedDataAvailable, appState: appState, running: session != nil,
            screenAwake: false, screenBrightness: nil
        )
        power.fill(&record)
        outbox.send(.state(record))
        let device = UIDevice.current
        outbox.send(.inventory(InventoryRecord(
            device: "Apple Vision Pro", system: "\(device.systemName) \(device.systemVersion)", cameraAccess: authorization, lenses: []
        )))
    }

    private static func describe(_ status: ARKitSession.AuthorizationStatus?) -> String {
        switch status {
        case .allowed?: "authorized"
        case .denied?: "denied"
        case .notDetermined?: "notDetermined"
        default: "unknown"
        }
    }
}

/// Turns hand anchor updates into frames, off the main actor, and counts them for the once-a-second stats.
private final class HandStream: Sendable {
    let outbox: Outbox
    let history: HandHistory
    let inbox: HandInbox

    private struct Counts {
        var cadence: [HandSides.Side: FrameStats] = [.left: FrameStats(), .right: FrameStats()]
        var updates = 0
        var tracked = 0
        var ages: [Double] = []
    }

    private let counts = OSAllocatedUnfairLock(initialState: Counts())

    init(outbox: Outbox, history: HandHistory, inbox: HandInbox) {
        self.outbox = outbox
        self.inbox = inbox
        self.history = history
    }

    /// ARKit's joints in MediaPipe's 21-point order, so the posture math is the cameras'.
    static let joints: [HandSkeleton.JointName] = [
        .wrist,
        .thumbKnuckle, .thumbIntermediateBase, .thumbIntermediateTip, .thumbTip,
        .indexFingerKnuckle, .indexFingerIntermediateBase, .indexFingerIntermediateTip, .indexFingerTip,
        .middleFingerKnuckle, .middleFingerIntermediateBase, .middleFingerIntermediateTip, .middleFingerTip,
        .ringFingerKnuckle, .ringFingerIntermediateBase, .ringFingerIntermediateTip, .ringFingerTip,
        .littleFingerKnuckle, .littleFingerIntermediateBase, .littleFingerIntermediateTip, .littleFingerTip,
    ]

    func run(_ provider: HandTrackingProvider) async {
        for await update in provider.anchorUpdates {
            if Task.isCancelled { break }
            let anchor = update.anchor
            let side: HandSides.Side = anchor.chirality == .left ? .left : .right
            // The update's time is on the same uptime clock as CACurrentMediaTime; its age turns it into wall time.
            let ageS = CACurrentMediaTime() - update.timestamp
            let wallMs = (Date().timeIntervalSince1970 - ageS) * 1000
            var hands: [TrackedHand] = []
            if anchor.isTracked, let skeleton = anchor.handSkeleton {
                var world: [[Double]] = []
                var inferred: [Int] = []
                for (index, name) in Self.joints.enumerated() {
                    let joint = skeleton.joint(name)
                    let position = (anchor.originFromAnchorTransform * joint.anchorFromJointTransform).columns.3
                    world.append([Double(position.x), Double(position.y), Double(position.z)])
                    if !joint.isTracked { inferred.append(index) }
                }
                let forearm = [HandSkeleton.JointName.forearmWrist, .forearmArm].map { name -> [Double] in
                    let position = (anchor.originFromAnchorTransform * skeleton.joint(name).anchorFromJointTransform).columns.3
                    return [Double(position.x), Double(position.y), Double(position.z)]
                }
                let points = world.map { Point3(x: $0[0], y: $0[1], z: $0[2]) }
                hands.append(TrackedHand(
                    landmarks: [], thumb: thumbPosture(world: points), trackerLabel: nil, trackerScore: nil,
                    side: side, world: world, inferred: inferred.isEmpty ? nil : inferred,
                    forearm: forearm
                ))
            }
            if let hand = hands.first, let world = hand.world {
                history.add(side: side, ms: wallMs, points: world, bend: hand.forearm.flatMap { WristBend(side: side, points: world, forearm: $0) })
            }
            if let hand = hands.first, let world = hand.world, let forearm = hand.forearm { inbox.add(side, .init(ms: wallMs, points: world, forearm: forearm)) }
            let tracked = !hands.isEmpty
            counts.withLock {
                $0.updates += 1
                if tracked {
                    $0.cadence[side]?.add(frameAt: update.timestamp)
                    $0.tracked += 1
                    $0.ages.append(ageS * 1000)
                }
            }
            outbox.send(.frame(FrameRecord(
                captureS: update.timestamp, wallMs: wallMs, trackMs: ageS * 1000, exposureMs: 0,
                thumb: nil, handScore: nil, landmarks: nil, hands: hands
            )))
        }
    }

    /// Hand updates per second per hand (the provider's rate while a hand is seen), hands seen per second, and the
    /// mean age of an update when it reached the app (`trackMs`).
    func reportEverySecond() async {
        var last = CACurrentMediaTime()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            let now = CACurrentMediaTime()
            let seconds = now - last
            last = now
            let taken = counts.withLock { counts in
                defer { counts.updates = 0; counts.tracked = 0; counts.ages = [] }
                return counts
            }
            let rates = taken.cadence.values.map(\.framesPerSecond)
            outbox.send(.stats(StatsRecord(
                wallMs: Date().timeIntervalSince1970 * 1000, lens: "headset", format: "ARKit hand tracking",
                requestedFps: 0, framesPerSecond: taken.tracked == 0 ? 0 : rates.max() ?? 0,
                gapJitterMs: (taken.cadence.values.map(\.gapJitter).max() ?? 0) * 1000, dropped: 0, exposureMs: 0, iso: 0,
                zoom: 1, brightness: nil, trackedPerSecond: Double(taken.updates) / seconds,
                handsPerSecond: Double(taken.tracked) / seconds, pickUp: nil,
                trackMs: taken.ages.isEmpty ? nil : taken.ages.reduce(0, +) / Double(taken.ages.count)
            )))
        }
    }
}
