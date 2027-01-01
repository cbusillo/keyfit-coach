import CoreMotion

/// How the camera is tipped up or down, in degrees, from the device's own sense of gravity. Raising the desk under it does not change it.
final class Tilt: @unchecked Sendable {
    private let motion = CMMotionManager()

    init() {
        motion.deviceMotionUpdateInterval = 0.5
        if motion.isDeviceMotionAvailable { motion.startDeviceMotionUpdates() }
    }

    var degrees: Double? { (motion.deviceMotion?.gravity.z).map { asin(min(1, max(-1, $0))) * 180 / .pi } }
}
