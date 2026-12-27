import Foundation

/// One rear camera and what it can do, sent once at start.
public struct LensRecord: Codable, Equatable, Sendable {
    public var lens: String
    public var name: String
    public var zoom: [Double]
    public var formats: [String]

    public init(lens: String, name: String, zoom: [Double], formats: [String]) {
        self.lens = lens
        self.name = name
        self.zoom = zoom
        self.formats = formats
    }
}

public struct InventoryRecord: Codable, Equatable, Sendable {
    public var device: String
    public var system: String
    public var cameraAccess: String
    public var lenses: [LensRecord]

    public init(device: String, system: String, cameraAccess: String, lenses: [LensRecord]) {
        self.device = device
        self.system = system
        self.cameraAccess = cameraAccess
        self.lenses = lenses
    }
}

/// What the camera is actually doing, sent once a second.
public struct StatsRecord: Codable, Equatable, Sendable {
    public var wallMs: Double
    public var lens: String
    public var format: String
    public var requestedFps: Int
    public var framesPerSecond: Double
    public var gapJitterMs: Double
    public var dropped: Int
    public var exposureMs: Double
    public var iso: Double
    public var zoom: Double
    public var brightness: Double?
    public var trackedPerSecond: Double
    /// Tracked frames per second that contained a hand.
    public var handsPerSecond: Double
    /// The detector's pick-up threshold for a hand not yet tracked.
    public var pickUp: Double?
    public var trackMs: Double?
    /// True while sound is arriving from the microphone; nil when sound was not asked for.
    public var microphone: Bool?
    /// Sound onsets found in the last second.
    public var onsetsPerSecond: Double?
    /// "locked", "continuous" or "auto", and where the lens sits (0 near to 1 far).
    public var focusMode: String?
    /// Preview pictures sent to the Mac in the last second.
    public var picturesPerSecond: Double?
    public var lensPosition: Double?
    /// The nearest the lens can focus, in millimetres.
    public var minimumFocusMm: Double?
    /// Sharpness: variance of the Laplacian of brightness over the whole frame at full resolution, the same at the
    /// preview's width, and inside the last tracked hand at full resolution. Higher is sharper; compare like with like.
    public var sharpness: Double?
    public var sharpnessAtPreviewWidth: Double?
    public var handSharpness: Double?

    public init(
        wallMs: Double, lens: String, format: String, requestedFps: Int, framesPerSecond: Double, gapJitterMs: Double,
        dropped: Int, exposureMs: Double, iso: Double, zoom: Double, brightness: Double?, trackedPerSecond: Double,
        handsPerSecond: Double, pickUp: Double?, trackMs: Double?
    ) {
        self.wallMs = wallMs
        self.lens = lens
        self.format = format
        self.requestedFps = requestedFps
        self.framesPerSecond = framesPerSecond
        self.gapJitterMs = gapJitterMs
        self.dropped = dropped
        self.exposureMs = exposureMs
        self.iso = iso
        self.zoom = zoom
        self.brightness = brightness
        self.trackedPerSecond = trackedPerSecond
        self.handsPerSecond = handsPerSecond
        self.pickUp = pickUp
        self.trackMs = trackMs
    }
}

/// One tracked frame. Times: `captureS` on the capture clock, `wallMs` the same moment on the device's wall clock.
public struct FrameRecord: Codable, Equatable, Sendable {
    public var captureS: Double
    public var wallMs: Double
    public var trackMs: Double
    public var exposureMs: Double
    public var thumb: ThumbPosture?
    public var handScore: Double?
    /// All 21 hand points in picture coordinates (0 to 1), nil when the frame had no hand. Sessions before two-hand
    /// tracking have only this and `thumb`.
    public var landmarks: [[Double]]?
    /// Every hand found, in the tracker's order; which is which is decided on the Mac by `HandSides`.
    public var hands: [TrackedHand]?
    /// Set on frames tracked from the press-window buffer: the press they were tracked for. Nil for steady tracking.
    public var window: String?
    /// The tracker that found these hands, "mediaPipe" or "neural"; nil from sessions before there were two.
    public var engine: String?
    /// The picture's width over its height; nil from devices and sessions from before it was sent, all of them 16:9.
    public var aspect: Double?

    public init(
        captureS: Double, wallMs: Double, trackMs: Double, exposureMs: Double, thumb: ThumbPosture?, handScore: Double?,
        landmarks: [[Double]]?, hands: [TrackedHand]? = nil
    ) {
        self.hands = hands
        self.captureS = captureS
        self.wallMs = wallMs
        self.trackMs = trackMs
        self.exposureMs = exposureMs
        self.thumb = thumb
        self.handScore = handScore
        self.landmarks = landmarks
    }
}

/// What the device lets the app do right now, sent at launch and on every change, so the Mac can say exactly
/// what a fixtured device needs without anyone touching it.
public struct DeviceStateRecord: Codable, Equatable, Sendable {
    public var wallMs: Double
    public var reason: String
    /// notDetermined (iOS will ask on the device), denied, restricted or authorized.
    public var cameraAccess: String
    /// The same for the microphone, which only the front camera uses for switch clicks.
    public var microphoneAccess: String?
    /// False while the device is locked with a passcode (protected data unavailable).
    public var unlocked: Bool
    /// active, inactive or background.
    public var appState: String
    public var running: Bool
    /// True while the app keeps the screen from sleeping (only possible while it is in front).
    public var screenAwake: Bool
    public var screenBrightness: Double?
    /// Power, every 30 seconds while running: battery 0 to 100 (whole percent on iOS), unplugged, charging or
    /// full, thermal state (nominal, fair, serious, critical), Low Power Mode, and this app's CPU use over the last
    /// interval as a share of one core.
    public var batteryPercent: Double?
    public var batteryState: String?
    public var thermal: String?
    public var lowPower: Bool?
    public var cpuPercent: Double?
    /// Whether the device's own preview is hidden and its screen dimmed.
    public var screenDimmed: Bool?

    public init(
        wallMs: Double, reason: String, cameraAccess: String, microphoneAccess: String? = nil, unlocked: Bool, appState: String,
        running: Bool, screenAwake: Bool, screenBrightness: Double?
    ) {
        self.wallMs = wallMs
        self.reason = reason
        self.cameraAccess = cameraAccess
        self.microphoneAccess = microphoneAccess
        self.unlocked = unlocked
        self.appState = appState
        self.running = running
        self.screenAwake = screenAwake
        self.screenBrightness = screenBrightness
    }
}

/// A point tapped in the preview, in the tracker's picture coordinates, to mark where a key is.
public struct MarkRecord: Codable, Equatable, Sendable {
    public var wallMs: Double
    public var label: String
    public var point: [Double]

    public init(wallMs: Double, label: String, point: [Double]) {
        self.wallMs = wallMs
        self.label = label
        self.point = point
    }
}
