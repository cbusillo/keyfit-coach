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
    /// Someone started it on the device itself, so it is theirs to stop.
    public var startedHere: Bool?

    public init(settings: CaptureSettings, running: Bool, startedHere: Bool? = nil) {
        self.settings = settings
        self.running = running
        self.startedHere = startedHere
    }
}

/// A small live picture from a camera, for the Mac window only: shown, then dropped. Never stored.
public struct CameraPicture: Codable, Equatable, Sendable {
    public var jpeg: Data
    public var captureS: Double
    public var wallMs: Double
    /// The hands found in this very frame, in the picture's own coordinates, so the drawing matches the picture.
    public var hands: [TrackedHand]?
    /// How the camera is tipped up or down, in degrees; nil from a device that cannot tell.
    public var tilt: Double?

    public init(jpeg: Data, captureS: Double, wallMs: Double, hands: [TrackedHand]? = nil, tilt: Double? = nil) {
        self.tilt = tilt
        self.jpeg = jpeg
        self.captureS = captureS
        self.wallMs = wallMs
        self.hands = hands
    }
}

/// What the Mac asks a camera to measure for the LED flicker test: the mean colour inside small regions every frame,
/// and, while finding those regions, a coarse colour grid a few times a second. Only numbers are sent.
public struct WatchRequest: Codable, Equatable, Sendable {
    /// Region centres and half-widths in picture coordinates (0 to 1): [x, y, halfWidth].
    public var regions: [[Double]]
    /// Seconds between coarse grids, or nil for none.
    public var gridEvery: Double?

    public init(regions: [[Double]], gridEvery: Double?) {
        self.regions = regions
        self.gridEvery = gridEvery
    }
}

/// One frame's mean colour in each watched region, red, green and blue from 0 to 255.
public struct RegionSample: Codable, Equatable, Sendable {
    public var captureS: Double
    public var wallMs: Double
    public var values: [[Double]]

    public init(captureS: Double, wallMs: Double, values: [[Double]]) {
        self.captureS = captureS
        self.wallMs = wallMs
        self.values = values
    }
}

/// A coarse colour grid of the whole picture, for finding where an LED is. Used in memory on the Mac and never stored.
public struct ColorGrid: Codable, Equatable, Sendable {
    public static let columns = 64, rows = 36
    public var captureS: Double
    /// Red, green, blue per cell, row by row.
    public var rgb: [UInt8]

    public init(captureS: Double, rgb: [UInt8]) {
        self.captureS = captureS
        self.rgb = rgb
    }
}

/// A key press the Mac saw, on the device's own clock, and how much of the device's buffered frames around it to
/// track at full rate.
public struct PressWindow: Codable, Equatable, Sendable {
    /// The press on the device's wall clock, in milliseconds.
    public var wallMs: Double
    public var beforeMs: Double
    public var afterMs: Double
    /// What it was for, such as the key's "row,col"; copied onto every frame tracked for it.
    public var label: String

    public init(wallMs: Double, beforeMs: Double, afterMs: Double, label: String) {
        self.wallMs = wallMs
        self.beforeMs = beforeMs
        self.afterMs = afterMs
        self.label = label
    }
}

/// What the tutor shows right now, the same on the Mac and in the headset: the instruction, and each key's state by
/// "row,col". The Mac builds it from whatever is running (the thumb test now, lessons later) and sends it on change.
public struct TutorScreen: Codable, Equatable, Sendable {
    public var instruction: String
    public var layer: String
    /// Lit orange: the key or keys to press.
    public var targets: [String]
    /// Lit dim orange: a target named but not yet due.
    public var dimTargets: [String]
    /// Lit blue: a second set an instruction mentions.
    public var otherTargets: [String]
    /// Held down right now.
    public var pressed: [String]
    /// What each key says on screen for the current layer, including words an instruction puts on lit keys.
    public var labels: [String: String]
    /// Whether a run is going, so the headset knows which controls to offer.
    public var running: Bool
    /// The keyboard is in practice mode: presses go only to the tutor.
    public var keysHeld: Bool
    /// The colour a lit target shows in, 0xRRGGBB, such as the finger that should press it; nil or absent is orange.
    public var targetColors: [String: UInt32]?
    /// The wrong key just pressed in a lesson, drawn red.
    public var wrongKey: String?
    /// The letter or word to type now, shown large above everything else.
    public var prompt: String?
    /// The wrong key just pressed in place of a single one, shown in red right beside it, where the eyes already are.
    public var promptWrong: String?
    /// What has been typed of it, shown under it; nil when it is a single key.
    public var promptTyped: [TypingTest.Piece]?
    /// The keys with a bump to find by feel, F and J, drawn with one too.
    public var bumps: [String]?
    /// The hands to draw in place of the keyboard, during the wrist check.
    public var wrists: WristPicture?
    /// The dot and the ring to bring it to, in place of the keyboard, while arrows are learned.
    public var board: ArrowLearning.Board?
    /// Whether the run just done was comfortable is asked.
    public var asksComfort: Bool?
    /// What to do once nothing runs.
    public var next: NextStep?
    /// How far a lesson has come, 0 to 1; nil when nothing shows it.
    public var progress: Double?
    /// Whether something about how the person sits is to be put right; nil shows nothing.
    public var leaning: Bool?
    /// What it is.
    public var seat: SeatFix?
    /// The camera at the side cannot see how the person sits, so nothing shown would mean nothing.
    public var seatUnseen: Bool?
    /// How far the back of the person's own chair leans, in degrees, so the figure sits in theirs.
    public var chair: Double?
    /// The lesson just finished can still be taken back; and it was stopped early, so whether it counts is asked.
    public var canSetAside: Bool?
    public var asksToCount: Bool?
    /// What the lesson just finished showed.
    public var result: Lessons.Result?
    /// The typing test's sentence while it runs.
    public var typing: TypingTest.Line?

    public init(
        instruction: String, layer: String, targets: [String], dimTargets: [String], otherTargets: [String], pressed: [String],
        labels: [String: String], running: Bool, keysHeld: Bool = false, targetColors: [String: UInt32]? = nil,
        typing: TypingTest.Line? = nil,
        wrongKey: String? = nil, prompt: String? = nil, promptTyped: [TypingTest.Piece]? = nil, bumps: [String]? = nil,
        next: NextStep? = nil, wrists: WristPicture? = nil, progress: Double? = nil, result: Lessons.Result? = nil, leaning: Bool? = nil, seat: SeatFix? = nil, chair: Double? = nil, canSetAside: Bool? = nil, asksToCount: Bool? = nil, promptWrong: String? = nil, board: ArrowLearning.Board? = nil, asksComfort: Bool? = nil
    ) {
        self.board = board
        self.asksComfort = asksComfort
        self.promptWrong = promptWrong
        self.canSetAside = canSetAside
        self.asksToCount = asksToCount
        self.chair = chair
        self.seat = seat
        self.leaning = leaning
        self.result = result
        self.wrists = wrists
        self.progress = progress
        self.next = next
        self.wrongKey = wrongKey
        self.prompt = prompt
        self.promptTyped = promptTyped
        self.bumps = bumps
        self.typing = typing
        self.targetColors = targetColors
        self.instruction = instruction
        self.layer = layer
        self.targets = targets
        self.dimTargets = dimTargets
        self.otherTargets = otherTargets
        self.pressed = pressed
        self.labels = labels
        self.running = running
        self.keysHeld = keysHeld
    }

    public static let blank = TutorScreen(
        instruction: "", layer: "", targets: [], dimTargets: [], otherTargets: [], pressed: [], labels: [:], running: false
    )
}

/// A key press the Mac saw, for the headset to match against the fingertip that made it: the key as "row,col" and the
/// moment on the headset's own wall clock.
public struct KeyPress: Codable, Equatable, Sendable {
    public var key: String
    public var deviceMs: Double

    public init(key: String, deviceMs: Double) {
        self.key = key
        self.deviceMs = deviceMs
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
    case regions(RegionSample)
    case grid(ColorGrid)
    case clock(ClockReply)
    /// A keyfit:// link for the Mac to run, from a device's own controls (the headset's Start and Stop).
    case command(String)
    /// The finger the headset saw press a key.
    case finger(FingerCall)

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
        case .regions: "regions"
        case .grid: "grid"
        case .clock: "clock"
        case .command: "command"
        case .finger: "finger"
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
    /// This picture has arrived, so the next may be made.
    case pictureArrived(captureS: Double)
    /// Measure regions and grids for the LED flicker test, or stop with nil.
    case watch(WatchRequest?)
    /// Track the buffered frames around a key press at full rate.
    case trackWindow(PressWindow)
    /// The keyboard to draw, sent once per connection: both halves' key outlines in millimetres.
    case keyboard(KeyboardDrawing)
    /// What the tutor shows, sent on every change.
    case screen(TutorScreen)
    /// What to show while someone is led into their position, several times a second; nil when that is over.
    case seat(SeatSetup?)
    /// A key press, for placing the keyboard under the headset's view of the hands.
    case press(KeyPress)
}
