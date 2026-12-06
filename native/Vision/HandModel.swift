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
    static let spaceID = "hands"

    /// The Mac's (or the button's) wish; the window opens or closes the space to match.
    var wantsTracking: Bool
    private(set) var spaceOpen = false
    private(set) var status = "Waiting to start."
    private(set) var linkNote = "Not approved on the Mac yet."
    private let outbox = Outbox()
    private var session: ARKitSession?
    private var authorization = "notDetermined"
    private var sender: Task<Void, Never>?

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        // Tracking starts at launch unless told otherwise, so nothing on the headset needs a tap.
        wantsTracking = !arguments.contains("-noautostart")
        Task { await readAuthorization() }
        report("launch")
        reportTracking()
        waitForKey()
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
        default: break
        }
    }

    // MARK: Space and tracking

    func spaceOpened() {
        spaceOpen = true
        start()
    }

    func spaceClosed() {
        spaceOpen = false
        session?.stop()
        session = nil
        sender?.cancel()
        sender = nil
        wantsTracking = false
        status = "Stopped."
        reportTracking()
        report("space closed")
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
            status = "Tracking."
            reportTracking()
            report("tracking")
            let outbox = outbox
            sender = Task.detached { await HandStream(outbox: outbox).run(provider) }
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
        outbox.send(.state(DeviceStateRecord(
            wallMs: Date().timeIntervalSince1970 * 1000, reason: reason, cameraAccess: authorization,
            unlocked: application.isProtectedDataAvailable, appState: appState, running: session != nil,
            screenAwake: false, screenBrightness: nil
        )))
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
private struct HandStream {
    let outbox: Outbox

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
        var cadence: [HandSides.Side: FrameStats] = [.left: FrameStats(), .right: FrameStats()]
        var tracked = 0, ages: [Double] = []
        var lastStats = CACurrentMediaTime()
        for await update in provider.anchorUpdates {
            if Task.isCancelled { break }
            let anchor = update.anchor
            let side: HandSides.Side = anchor.chirality == .left ? .left : .right
            let now = CACurrentMediaTime()
            // The update's time is on the same uptime clock as CACurrentMediaTime; its age turns it into wall time.
            let ageS = now - update.timestamp
            let wallMs = (Date().timeIntervalSince1970 - ageS) * 1000
            cadence[side]?.add(frameAt: update.timestamp)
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
                let points = world.map { Point3(x: $0[0], y: $0[1], z: $0[2]) }
                hands.append(TrackedHand(
                    landmarks: [], thumb: thumbPosture(world: points), trackerLabel: nil, trackerScore: nil,
                    side: side, world: world, inferred: inferred.isEmpty ? nil : inferred
                ))
                tracked += 1
                ages.append(ageS * 1000)
            }
            outbox.send(.frame(FrameRecord(
                captureS: update.timestamp, wallMs: wallMs, trackMs: ageS * 1000, exposureMs: 0,
                thumb: nil, handScore: nil, landmarks: nil, hands: hands
            )))
            if now - lastStats >= 1 {
                let seconds = now - lastStats
                let rates = cadence.values.map(\.framesPerSecond)
                var stats = StatsRecord(
                    wallMs: Date().timeIntervalSince1970 * 1000, lens: "headset", format: "ARKit hand tracking",
                    requestedFps: 0, framesPerSecond: rates.max() ?? 0,
                    gapJitterMs: (cadence.values.map(\.gapJitter).max() ?? 0) * 1000, dropped: 0, exposureMs: 0, iso: 0,
                    zoom: 1, brightness: nil, trackedPerSecond: Double(tracked) / seconds,
                    handsPerSecond: Double(tracked) / seconds, pickUp: nil,
                    trackMs: ages.isEmpty ? nil : ages.reduce(0, +) / Double(ages.count)
                )
                stats.microphone = nil
                outbox.send(.stats(stats))
                tracked = 0
                ages = []
                lastStats = now
            }
        }
    }
}
