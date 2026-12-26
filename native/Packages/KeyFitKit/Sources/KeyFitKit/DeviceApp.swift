import Foundation

/// Which KeyFit app a device runs, from what the Mac keeps about it: its role, and the kind it was approved as. Never from what the
/// device says of itself, which is not known until its app has connected: just when the app has to be opened.
public enum DeviceApp: String, Sendable {
    case camera = "com.shinycomputers.keyfit.camera"
    case vision = "com.shinycomputers.keyfit.vision"

    /// `name` starts with the kind, such as "iPhone" or "Vision Pro 2". nil when neither tells: better to say so than to open the wrong one.
    public init?(role: CameraRole?, name: String) {
        if role == .headset || name.hasPrefix("Vision Pro") { self = .vision } else if name.hasPrefix("iPhone") || name.hasPrefix("iPad") { self = .camera } else { return nil }
    }

    /// As the person sees it on the device.
    public var title: String { self == .vision ? "KeyFit Vision" : "KeyFit Camera" }
}
