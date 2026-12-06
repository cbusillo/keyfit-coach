import Foundation
import KeyFitKit

/// One rear camera and what it can do, written once at start.
struct LensRecord: Codable, Sendable {
    var lens: String
    var name: String
    var zoom: [Double]
    var formats: [String]
}

struct InventoryRecord: Codable, Sendable {
    var kind = "inventory"
    var device: String
    var system: String
    var cameraAccess: String
    var lenses: [LensRecord]
}

/// What the camera is actually doing, written once a second.
struct StatsRecord: Codable, Sendable {
    var kind = "stats"
    var wallMs: Double
    var lens: String
    var format: String
    var requestedFps: Int
    var framesPerSecond: Double
    var gapJitterMs: Double
    var dropped: Int
    var exposureMs: Double
    var iso: Double
    var zoom: Double
    var brightness: Double?
    var trackedPerSecond: Double
    /// Tracked frames per second that contained a hand.
    var handsPerSecond: Double
    /// The detector's pick-up threshold for a hand not yet tracked.
    var pickUp: Double?
    var trackMs: Double?
}

/// One tracked frame. Times: `captureS` on the capture clock, `wallMs` the same moment on the wall clock.
struct FrameRecord: Codable, Sendable {
    var kind = "frame"
    var captureS: Double
    var wallMs: Double
    var trackMs: Double
    var exposureMs: Double
    var thumb: ThumbPosture?
    var handScore: Double?
    /// All 21 hand points in picture coordinates (0 to 1), for checks that need more than the thumb.
    var landmarks: [[Double]]?
}

/// What the device lets the app do right now, written at launch and on every change, so the Mac can say exactly
/// what a fixtured device needs without anyone touching it.
struct DeviceStateRecord: Codable, Sendable {
    var kind = "deviceState"
    var wallMs: Double
    var reason: String
    /// notDetermined (iOS will ask on the device), denied, restricted or authorized.
    var cameraAccess: String
    /// False while the device is locked with a passcode (protected data unavailable).
    var unlocked: Bool
    /// active, inactive or background.
    var appState: String
    var running: Bool
    /// True while the app keeps the screen from sleeping (only possible while it is in front).
    var screenAwake: Bool
    var screenBrightness: Double?
}

/// A point the user tapped in the preview, in the tracker's picture coordinates, to mark where a key is.
struct MarkRecord: Codable, Sendable {
    var kind = "mark"
    var wallMs: Double
    var label: String
    var point: [Double]
}
