import ARKit
import KeyFitKit
import QuartzCore
import simd

/// Follows whether the headset is on a head (WornSignal in KeyFitKit) while the space is open. A session of its own, so it goes on while hand
/// tracking is off. The head's position stays here: only worn or not is used.
@MainActor
final class WornWatch {
    private var task: Task<Void, Never>?
    /// Where the head is, for placing what is drawn in the room; nil when it is not known.
    private(set) var head: simd_float4x4?

    func start(changed: @escaping @MainActor (Bool) -> Void, problem: @escaping @MainActor (String) -> Void) {
        stop()
        task = Task {
            guard WorldTrackingProvider.isSupported else { return problem("cannot tell whether the headset is worn") }
            let session = ARKitSession(), provider = WorldTrackingProvider()
            defer { session.stop() }
            do {
                _ = await session.requestAuthorization(for: WorldTrackingProvider.requiredAuthorizations)
                try await session.run([provider])
            } catch { return problem("cannot tell whether the headset is worn: \(error.localizedDescription)") }
            var signal = WornSignal(), was = false
            while !Task.isCancelled {
                let anchor = provider.state == .running ? provider.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()) : nil
                let pose = anchor.flatMap { $0.isTracked ? $0.originFromAnchorTransform : nil }
                head = pose
                signal.add(ms: CACurrentMediaTime() * 1000, position: pose.map { [$0.columns.3.x, $0.columns.3.y, $0.columns.3.z].map(Double.init) },
                           forward: pose.map { [-$0.columns.2.x, -$0.columns.2.y, -$0.columns.2.z].map(Double.init) })
                if signal.worn != was {
                    was = signal.worn
                    changed(was)
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        head = nil
    }
}
