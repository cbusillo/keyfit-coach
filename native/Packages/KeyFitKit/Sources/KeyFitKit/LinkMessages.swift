import Foundation

/// Who a device is, sent first on every connection.
public struct DeviceHello: Codable, Equatable, Sendable {
    /// The identifier the Mac gave the device when it approved it.
    public var deviceID: String
    public var name: String
    public var model: String
    public var system: String

    public init(deviceID: String, name: String, model: String, system: String) {
        self.deviceID = deviceID
        self.name = name
        self.model = model
        self.system = system
    }
}

/// The device's answer to a clock ping: when it received the ping and when it replied, on its own wall clock.
public struct ClockReply: Codable, Equatable, Sendable {
    public var macSentMs: Double
    public var deviceReceivedMs: Double
    public var deviceSentMs: Double

    public init(macSentMs: Double, deviceReceivedMs: Double, deviceSentMs: Double) {
        self.macSentMs = macSentMs
        self.deviceReceivedMs = deviceReceivedMs
        self.deviceSentMs = deviceSentMs
    }
}

/// What the camera is set to and whether it is capturing, sent on connection and after every change.
public struct CameraStatus: Codable, Equatable, Sendable {
    public var settings: CaptureSettings
    public var running: Bool

    public init(settings: CaptureSettings, running: Bool) {
        self.settings = settings
        self.running = running
    }
}

/// A small live picture from a camera, for the Mac window only: shown, then dropped. Never stored.
public struct CameraPicture: Codable, Equatable, Sendable {
    public var jpeg: Data
    public var captureS: Double
    public var wallMs: Double
    /// The hands found in this very frame, in the picture's own coordinates, so the drawing matches the picture.
    public var hands: [TrackedHand]?

    public init(jpeg: Data, captureS: Double, wallMs: Double, hands: [TrackedHand]? = nil) {
        self.jpeg = jpeg
        self.captureS = captureS
        self.wallMs = wallMs
        self.hands = hands
    }
}

/// Everything a device sends the Mac.
public enum DeviceMessage: Codable, Equatable, Sendable {
    case hello(DeviceHello)
    case inventory(InventoryRecord)
    case state(DeviceStateRecord)
    case camera(CameraStatus)
    case stats(StatsRecord)
    case frame(FrameRecord)
    case mark(MarkRecord)
    case sound(SoundOnset)
    case picture(CameraPicture)
    case clock(ClockReply)

    /// The name written in session files.
    public var kind: String {
        switch self {
        case .hello: "hello"
        case .inventory: "inventory"
        case .state: "deviceState"
        case .camera: "camera"
        case .stats: "stats"
        case .frame: "frame"
        case .mark: "mark"
        case .sound: "sound"
        case .picture: "picture"
        case .clock: "clock"
        }
    }

    /// Kinds a newly connected Mac needs at once, so the device keeps the latest of each and resends it.
    public var isStanding: Bool {
        switch self {
        case .hello, .inventory, .state, .camera: true
        default: false
        }
    }
}

/// Everything the Mac sends a device. Starting with new settings while capturing applies them without a restart.
public enum MacMessage: Codable, Equatable, Sendable {
    case start(CaptureSettings)
    case stop
    case clock(macSentMs: Double)
    /// Send live pictures (true) or stop (false). The device also stops when the Mac disconnects.
    case pictures(Bool)
}
