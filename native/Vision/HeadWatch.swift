import ARKit
import AVFoundation
import KeyFitKit
import QuartzCore

/// Sends where the head points while the Mac's looking check asks for it, and says each place to look out loud. It has an
/// ARKit session of its own, so hand tracking is not touched, and nothing is read once the check ends.
@MainActor
final class HeadWatch {
    private let outbox: Outbox
    private let voice = AVSpeechSynthesizer()
    private var task: Task<Void, Never>?
    private var place: LookCheck.Place?
    var onProblem: ((String) -> Void)?

    init(outbox: Outbox) { self.outbox = outbox }

    func follow(_ screen: TutorScreen) {
        if screen.headWanted == true { start() } else { stop() }
        guard screen.look != place else { return }
        place = screen.look
        voice.stopSpeaking(at: .immediate)
        if let place { voice.speak(AVSpeechUtterance(string: place.spoken)) }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private func start() {
        guard task == nil else { return }
        let outbox = outbox
        task = Task { [weak self] in
            guard WorldTrackingProvider.isSupported else { self?.onProblem?("head direction is not supported here"); return }
            let session = ARKitSession(), provider = WorldTrackingProvider()
            defer { session.stop() }
            do {
                _ = await session.requestAuthorization(for: WorldTrackingProvider.requiredAuthorizations)
                try await session.run([provider])
            } catch {
                self?.onProblem?("head direction failed to start: \(error.localizedDescription)")
                return
            }
            while !Task.isCancelled {
                if provider.state == .running, let anchor = provider.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()), anchor.isTracked {
                    let pose = anchor.originFromAnchorTransform
                    outbox.send(.head(HeadPose(
                        wallMs: Date().timeIntervalSince1970 * 1000,
                        forward: [-pose.columns.2.x, -pose.columns.2.y, -pose.columns.2.z].map(Double.init),
                        position: [pose.columns.3.x, pose.columns.3.y, pose.columns.3.z].map(Double.init)
                    )))
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }
}
