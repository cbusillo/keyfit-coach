import Foundation
import KeyFitKit
import Observation

/// One approved camera device as the Mac sees it.
@MainActor @Observable
final class DeviceRow: @MainActor Identifiable {
    let key: LinkKey
    let link: MacLink
    var id: String { key.deviceID }
    var connected = false
    var note = "looking for it on the network"
    var hello: DeviceHello?
    /// KeyFit is being opened on it.
    var opening = false
    /// What only the person can do for it to go on, while it is being opened.
    var asks: String?
    /// Its view is not the one it had when it was last used.
    var moved = false
    @ObservationIgnored var viewChecked = false
    /// The last picture kept for checking, and whether the tracker was unsure of the last one (PictureCheck.swift).
    @ObservationIgnored var keptMs = 0.0
    @ObservationIgnored var wasUnsure = false
    var state: DeviceStateRecord?
    var battery = BatteryWatch()
    var camera: CameraStatus?
    var stats: StatsRecord?
    /// The latest live picture (JPEG), shown and then replaced; never stored.
    var picture: Data?
    /// The person in it, from a camera that watches how they sit.
    var body: BodyPoints?
    var marks = SeatMarks()
    @ObservationIgnored var reading = false
    @ObservationIgnored var askingLock = false
    /// When it was taken, in Mac time.
    var pictureMacMs: Double?
    @ObservationIgnored var pictureTilt: Double?
    /// The hands it has just seen, kept off the main thread. Read when something is drawn or judged, never watched.
    @ObservationIgnored let recent = RecentHands()
    var hands: [TrackedHand] { recent.hands }
    var handsInView: Set<HandSides.Side> { Set(recent.inView.keys) }
    /// The hands found in the frame the current picture shows; drawn over that picture and nothing else.
    var pictureHands: [TrackedHand] = []
    /// How long after its capture the current picture reached the Mac, by the link's clock.
    var pictureDelayMs: Double?
    /// Which side of this camera's picture holds the right hand; set on the Mac once per fixture.
    var handSides: HandSides? { didSet { recent.set(role: role, sides: handSides) } }
    var clock: ClockEstimator.Estimate?
    /// From devicectl while the link is down: true locked, false unlocked, nil unknown.
    private(set) var locked: Bool?
    /// devicectl has seen the lock since the link dropped.
    private var lockSeen = false
    /// What the Mac will ask for next.
    var wanted: CaptureSettings
    /// Where the camera looks from, set on the Mac.
    var role: CameraRole? { didSet { recent.set(role: role, sides: handSides) } }

    init(key: LinkKey, wanted: CaptureSettings) {
        self.key = key
        self.wanted = wanted
        link = MacLink(key: key)
    }

    func lockState(_ value: Bool?) {
        if value == true { lockSeen = true }
        locked = value
    }

    /// Why a message from this device could not be read, from the current connection; nil while all decode.
    var unreadable: String?

    func linked(_ connected: Bool, note: String) {
        self.connected = connected
        self.note = note
        unreadable = nil
        if connected {
            locked = nil
            lockSeen = false
            asks = nil
        } else {
            // It says anew when it comes back: a camera is not on because it was.
            camera = nil
            moved = false
            viewChecked = false
        }
    }

    /// One plain line on what the device is doing or needs.
    var status: String {
        if let asks { return asks }
        if !connected {
            // The device says it is locking just before the link drops; devicectl takes several seconds to agree.
            if state?.reason == "locking", !lockSeen, locked != true { return "locked: unlock it once" }
            switch locked {
            case true?: return "locked: unlock it once"
            case false?: return "unlocked, but the KeyFit app is not in front"
            case nil: return "not reachable: \(note)"
            }
        }
        if let unreadable { return "built from a different version than this Mac: rebuild it (\(unreadable))" }
        // A headset reports hand tracking where a camera reports its camera.
        let sensor = role == .headset ? "hand tracking" : "the camera"
        if let access = state?.cameraAccess, access == "denied" || access == "restricted" {
            return "\(sensor) not allowed: allow it in Settings on the device"
        }
        if state?.cameraAccess == "notDetermined" { return "allow \(sensor) once on the device" }
        guard camera?.running == true else { return "connected, \(sensor) off" }
        if moved { return "on, but its view has moved" }
        guard let stats else { return "starting" }
        if stats.brightness == 0 { return "camera blocked: the picture is black" }
        return stats.handsPerSecond > 0 ? "tracking" : "no hand"
    }
}

/// Everything the Mac app does: approved devices and their links, devices waiting for approval, and the session.
@MainActor @Observable
final class Station {
    private(set) var rows: [DeviceRow] = []
    private(set) var candidates: [DeviceTools.Candidate] = []
    /// The log of everyday typing (TypingRecorder.swift), off until the person turns it on.
    let typingRecorder: TypingRecorder
    private(set) var recorder: SessionRecorder?
    /// The report of the last session stopped or asked for.
    private(set) var report: SessionReport?
    /// Where the keyboard differs from the firmware files, from the last comparison; nil until one has run.
    private(set) var keymapDifferences: [KeyDifference]?
    private(set) var keymapNote = ""
    private(set) var keymapBusy = false
    /// The keymap stored on the keyboard, every layer, from the last VIA read.
    private(set) var liveKeymap: [[[UInt16]]]?
    private(set) var keyNames: KeycodeTable?
    /// Both halves as the keyboard last told of them (HalvesRunner.swift), the build the files make, and a line about it.
    var halves: Halves?
    var halvesWanted: UInt32?
    var halvesNote = ""
    var halvesBusy = false
    @ObservationIgnored var speedsToSend: Halves.Speeds?
    @ObservationIgnored var speedsTask: Task<Void, Never>?
    /// The last press a drill was allowed to take, for the tap that starts one.
    @ObservationIgnored var drillTap: (key: String, ms: Double)?
    /// Both halves to draw, from the outline files; nil if they could not be read.
    private(set) var drawing: KeyboardDrawing?
    /// The highest active layer, from the keyboard's LAYER lines.
    private(set) var currentLayer = 0
    /// Keys held right now, as "row,col".
    private(set) var pressedKeys: Set<String> = []
    /// Those of them this window's own picture lights: also while another app is typed into, but none that may be part of a password. Shown and
    /// forgotten; never sent or written (`shownPressed` is what is).
    private(set) var windowPressed: Set<String> = []
    @ObservationIgnored var passwordPrompts = TerminalPrompts()
    /// The keys an instruction points at, as "row,col"; usually one, two for a hold-and-press. Lit orange.
    private(set) var targets: Set<String> = [] {
        didSet { updateLEDs() }
    }
    /// Keys lit dim orange: the thumb test's target before Go.
    var dimTargets: Set<String> = [] {
        didSet { updateLEDs() }
    }
    /// The thumb test while it runs, with its run details and the instruction on screen.
    var thumbRun: ThumbTest.Run?
    var thumbInfo: ThumbRunInfo?
    var thumbWait = 1.0
    var thumbStep = ""
    /// The fingers the headset saw press the last few keys (FingerCall), with each press's Mac time.
    @ObservationIgnored private(set) var recentFingers: [(call: FingerCall, macMs: Double)] = []
    /// The headset's hands over the last few seconds while the test runs, per side, in Mac time (ThumbHands).
    /// The hands at each press of the lesson or typing test under way (FingerLog.swift).
    @ObservationIgnored var fingerLogRun = 0
    @ObservationIgnored var fingerLog: [FingerReview.Press] = []
    /// The same presses in the camera above's flat picture.
    @ObservationIgnored var fingerLogAbove: [FingerReview.Press] = []
    @ObservationIgnored let wristsWanted = Wanted()
    /// Practice mode while a test runs (PracticeMode.swift): whether the keyboard says it is on, the task that keeps
    /// asking for it, and why it is not on when it should be.
    var keysHeld = false
    /// The typing lesson while it runs (LessonRunner.swift), its line on screen, the stages open in it, and the
    /// finger colour each lit key shows in.
    var lessonRun: Lessons.Run?
    var lessonStep = ""
    /// What the last lesson showed, until something else begins.
    var lessonResult: Lessons.Result?
    /// What to type now, shown large.
    var lessonPrompt: String? { lessonRun?.current?.shown }
    /// The key hit in place of a single one, as the picture names it.
    var lessonWrong: String? {
        guard let run = lessonRun, run.current?.word == nil, let slip = run.slipped else { return nil }
        let name = keyName(slip)
        return name.count == 1 ? name.lowercased() : name
    }
    /// The word as typed so far, slips red, shown under it as a text box would; nil for a single key.
    var lessonTyped: [TypingTest.Piece]? {
        guard let run = lessonRun, let word = run.current?.word else { return nil }
        let slips = run.extra.map { key -> String in
            let parts = key.split(separator: ",").compactMap { Int($0) }
            let name = parts.count == 2 ? label(row: parts[0], col: parts[1], layer: 0) : ""
            return name.count == 1 ? name.lowercased() : name.hasPrefix("Space") ? "␣" : "▯"
        }
        return [TypingTest.Piece(text: String(word.prefix(run.typed)), state: .right), TypingTest.Piece(text: slips.joined(), state: .wrong)]
            .filter { !$0.text.isEmpty }
    }
    /// Letters already learned go blank on the keyboard picture until their light comes: the picture then helps only where help
    /// is needed. Looks at it cannot be seen, since the eyes go there without the head, but a wait for the light can.
    var blanksKnown = Station.stored.bool(forKey: "blanksKnownLetters") {
        didSet { Self.stored.set(blanksKnown, forKey: "blanksKnownLetters") }
    }
    /// The keys to leave blank right now, as "row,col".
    var blankKeys: Set<String> {
        guard blanksKnown, let run = lessonRun else { return [] }
        return Lessons.knownLetters(run.items, progress: run.progress).subtracting(targets)
    }
    /// When a lesson's keys light up. The rule by each key's own time is a trial.
    var lessonLight = Station.stored.string(forKey: "lessonLight").flatMap(Lessons.LightRule.init) ?? .growing {
        didSet { Self.stored.set(lessonLight.rawValue, forKey: "lessonLight") }
    }
    var lessonStageNames: [String] = []
    /// The level line and streak for the lesson panel and the headset line.
    var lessonLevel = ""
    var lessonStartProgress: [String: Lessons.Progress] = [:]
    /// The typing test while it runs (TypingTestRunner.swift), its last result, each keyboard's tests so far, and what
    /// the old keyboard's test should warn about.
    var typingRun: TypingTest.Run?
    var typingSetup: TypingTestSetup?
    var typingResult: TypingTest.Result?
    var typingHistory = ""
    var typingElsewhere = false
    var typingCapsLock = false
    /// The split keyboard's Shift keys held down.
    @ObservationIgnored var typingShifts: Set<String> = []
    /// What the person started (ActivityRunner.swift): its task, its name while it counts down, a line about it, and
    /// what comes next.
    var activityTask: Task<Void, Never>?
    /// What it is, whether its devices are still being got ready (DeviceStarter.swift), and whose apps have been opened for it.
    var currentActivity: Activity?
    var preparing = false
    @ObservationIgnored var openedForActivity: Set<GettingReady.Device> = []
    @ObservationIgnored var cameraAskedMs: [String: Double] = [:]
    @ObservationIgnored var scrollKeyUpMs = 0.0
    var introPrompt: String?
    @ObservationIgnored var holdToStop = HoldToStop()
    /// Esc is being held to end the drill.
    var stopping = false
    /// Who asked for the activity under way.
    var startedFromHeadset = false
    @ObservationIgnored var askedFromHeadset = false
    /// What the last lesson began from, until something else begins.
    var lessonBefore: LessonBefore?
    /// The lesson under way or just finished: its tries, speed and finger review carry it, since one recording can hold several.
    @ObservationIgnored var lessonID = ""
    /// The last lesson's finger review, still being worked out.
    @ObservationIgnored var lessonReview: Task<Void, Never>?
    /// Nothing starts while a lesson is being put back.
    var settingAside = false
    /// The last lesson was stopped before it was long enough to measure, and nobody has said yet whether it counts.
    var stoppedEarly = false
    /// The saved positions, without a headset and with one (PostureWatch.swift).
    var seats: [Bool: GoodSeat] = [:]
    /// The joints on the live side picture, marked right or to be moved.
    var showsZones = UserDefaults.standard.object(forKey: "showsZones") as? Bool ?? true { didSet { UserDefaults.standard.set(showsZones, forKey: "showsZones") } }
    /// How far the back of the person's chair leans, in degrees, for the figure. Set once, by eye.
    var chairLean = UserDefaults.standard.double(forKey: "chairLean") { didSet { UserDefaults.standard.set(chairLean, forKey: "chairLean") } }
    /// Save pictures for checking (PictureCheck.swift), kept across restarts.
    var savesPictures = UserDefaults.standard.bool(forKey: "savesPictures") {
        didSet {
            UserDefaults.standard.set(savesPictures, forKey: "savesPictures")
            followPictures()
        }
    }
    /// The lights being tried by hand (LightTest.swift); nil when the test is closed.
    var lightTest: LightTest?
    /// The left ball's trial, by day: `scroll-counts.json` in the sessions folder.
    @ObservationIgnored var scrollCounts: [String: StrayScrolls]?
    /// The person has moved in toward the desk; and what is shown of it, nil when nothing is.
    @ObservationIgnored var seatNow: SeatFix?
    /// What the figure shows of it.
    var seatShown: SeatFix?
    /// How far off each part is while an activity watches; nil otherwise.
    var seatMarks: [SeatFix: Double]?
    /// With what it has learned of how tall they sit, in the activity now or the last one.
    @ObservationIgnored var seatJudge: SeatJudge?
    /// Someone is showing how they sit (SeatShow.swift): what to do now.
    var seatPrompt: String?
    var seatStep = ""
    var seatGuide: SeatGuide?
    @ObservationIgnored var seatSkipped: [SeatGuide.Target] = []
    /// The target was just held.
    var seatHeld = false
    @ObservationIgnored var seatTask: Task<Void, Never>?
    @ObservationIgnored var seatWithHeadset = false
    @ObservationIgnored var seatTapped = false
    /// Where the near hand was when a step that needs it on the keys was right.
    @ObservationIgnored var seatHand: [Double]?
    var leanCue: Bool?
    /// The side camera has not been able to judge for a while.
    var seatUnseen = false
    /// What to put right before a lesson, while it waits.
    var setupFix: SetupCheck.Fix?
    /// The device whose camera stands elsewhere than at the last lesson, and each one's last picture.
    @ObservationIgnored var cameraPlaces: [String: Data] = [:]
    /// When each camera app was last opened again by itself.
    @ObservationIgnored var reopenedMs: [String: Double] = [:]
    @ObservationIgnored var seatTally: SeatSteps.Tally?
    @ObservationIgnored let replaying = Replay()
    @ObservationIgnored var roomTally: RoomView.Tally?
    @ObservationIgnored var roomBusy = false
    @ObservationIgnored var roomLookMs = 0.0
    @ObservationIgnored var looksDown = LooksDown()
    /// One for each device.
    @ObservationIgnored var stillsTasks: [String: Task<Void, Never>] = [:]
    var activityNote = ""
    var nextStep = NextStep(activity: nil, title: "One moment", reason: "Waiting for the keyboard.")
    /// The wrist check while it runs (WristCheckRunner.swift): the pose, the line under it, and the hands drawn.
    var wristTask: Task<Void, Never>?
    var wristStep = ""
    var wristPicture: WristPicture?
    @ObservationIgnored var wristRun: WristPoseRun?
    /// The hold test while it runs (HoldTestRunner.swift), its last result, and how far the wrist moved in each try.
    var holdRun: HoldTest.Run?
    var flickRun: BallFlicks?
    @ObservationIgnored var flickTask: Task<Void, Never>?
    var holdResult = ""
    /// Learning the arrows while it runs (ArrowLearner.swift), its keys, whether Space is held, and the run whose comfort is asked about.
    var arrowRun: ArrowLearning.Run?
    var arrowHeld = false
    var asksComfort: String?
    @ObservationIgnored var arrowMap: [String: ArrowLearning.Way] = [:]
    @ObservationIgnored var arrowHold: String?
    @ObservationIgnored var arrowMonitor: Any?
    @ObservationIgnored var arrowRunID = 0
    @ObservationIgnored var darkUntilMs = 0.0
    @ObservationIgnored var arrowSeen: [Int: (wristMm: Double?, finger: String?)] = [:]
    /// A finished lesson or hold test whose last hands are still on their way: its result is not in yet, and nothing else starts.
    var finishing = false
    var arrowResult = ""
    @ObservationIgnored var holdRunID = 0
    @ObservationIgnored var holdWrists: [Int: Double] = [:]
    /// A drill has the split keyboard: its keys go only to the tutor.
    var drilling: Bool {
        (thumbRun.map { $0.phase != .done } ?? false) || lessonRun != nil || holdRun != nil || arrowRun?.keyboard == .split || finishing || introPrompt != nil || seatPrompt != nil || typingSetup?.keyboard == .split
    }
    /// Something is running that no other drill or test may interrupt.
    var busy: Bool { drilling || flickRun != nil || arrowRun != nil || typingRun != nil || wristTask != nil || introPrompt != nil || preparing || settingAside || seatPrompt != nil }
    var targetColors: [String: UInt32] = [:] {
        didSet { updateLEDs() }
    }
    /// Which matrix position each drawn key is, from firmware/matrix.json.
    var wiring: KeyboardWiring?
    var practiceTask: Task<Void, Never>?
    @ObservationIgnored let practiceLine = PracticeLine()
    @ObservationIgnored var practiceHeardMs = 0.0
    var practiceProblem: String?
    /// The tutor screen last sent to the headsets (HeadsetTutor.swift).
    var mirroredScreen: TutorScreen?
    /// A second set of keys an instruction mentions, lit blue, for "this one, or that one".
    private(set) var otherTargets: Set<String> = [] {
        didSet { updateLEDs() }
    }
    /// Words shown on lit keys in place of their keymap label, such as "slower".
    private(set) var targetLabels: [String: String] = [:]
    /// Which LED index sits under which key ("row,col"), from the camera bring-up pass.
    var ledMap: [String: Int] = [:]
    /// Light the keyboard's LEDs to match the screen.
    var ledsOn = true {
        didSet { updateLEDs() }
    }
    var ledNote = ""
    /// The camera LED check while it runs; the screen's LED mirroring waits for it.
    var ledWatch: LEDWatchRun?
    /// This build's faulty LEDs from the last bring-up pass; mirroring leaves them dark.
    var ledFaults: LEDFaults? {
        didSet { ledSender.blocked = ledFaults?.indices ?? [] }
    }
    /// The automatic LED check runs at most once per launch, so a failing check never repeats itself.
    var bringUpTried = false
    let ledSender = LEDSender()
    /// The Cameras section is open: cameras KeyFit turned on for it run until it closes. Their live pictures are never stored, but for the wrist
    /// check's four, which it asks about first, and stills asked for by link.
    var camerasShown = false
    /// Devices asked for pictures by a link, how many times over.
    @ObservationIgnored var picturesAsked: [String: Int] = [:]
    /// Where sessions and status.json go, and the keyfit-coach checkout the keyboard is drawn from. Both are the app's
    /// own stored settings (keyfit://settings), so every launch, by macOS, Finder or a script, opens the same working
    /// app: on December 7 macOS reopened KeyFit without its launch arguments, and it came up with no keyboard drawing.
    var sessionsRoot: URL {
        didSet { Self.stored.set(sessionsRoot.path, forKey: Self.sessionsKey) }
    }
    var firmwareRepository: URL? {
        didSet {
            Self.stored.set(firmwareRepository?.path, forKey: Self.firmwareKey)
            loadDrawing()
            loadLEDMap()
        }
    }
    private static let stored = UserDefaults.standard
    private static let sessionsKey = "sessionsFolder", firmwareKey = "firmwareFolder"
    var notice = ""
    private let recording = RecorderBox()
    private let keyboard = KeyboardReader()
    private var boardClock = BoardClock()
    private(set) var keyboardConnected = false
    /// The last key press while the keys stay here, for the window: row and column.
    private(set) var lastKey: (row: Int, col: Int)?
    var keyboardClock: BoardClock.Estimate? { boardClock.estimate }

    /// One plain line on the keyboard.
    var keyboardStatus: String {
        guard keyboardConnected else { return "not plugged in" }
        guard let lastKey else { return "connected" }
        return "connected, last key row \(lastKey.row) column \(lastKey.col)"
    }

    private static let storeURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("KeyFit", isDirectory: true).appendingPathComponent("devices.json")

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        let defaultRoot = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KeyFit Sessions", isDirectory: true)
        let root = Self.stored.string(forKey: Self.sessionsKey).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultRoot
        sessionsRoot = root
        typingRecorder = TypingRecorder(countsIn: root)
        Self.dropOldWristStills()
        firmwareRepository = Self.stored.string(forKey: Self.firmwareKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
        let defaults = CaptureSettings(arguments: arguments)
        for key in Self.loadKeys() { add(key, wanted: defaults) }
        let roles = Self.loadRoles()
        for row in rows {
            row.role = roles[row.id]
            // The menus show how it was last aimed.
            if let last = lastSettings(of: row) { row.wanted = last }
        }
        let sides = Self.loadSides()
        // Seen from above, the right hand is on the right.
        for row in rows { row.handSides = sides[row.id] ?? HandSides(rightHandOn: .right) }
        Task { await refreshCandidates() }
        Task { await watch() }
        watchKeyboard()
        loadDrawing()
        loadSeats()
        mirrorScreen()
        dropOldPictures()
        followPracticeMode()
        loadLEDMap()
        Task { await compareKeymap() }
    }

    private func loadDrawing() {
        guard let repository = firmwareRepository else { return }
        do {
            let wiring = try JSONDecoder().decode(
                KeyboardWiring.self, from: Data(contentsOf: repository.appendingPathComponent("firmware/matrix.json"))
            )
            let halves = try HandSides.Side.allCases.map {
                try JSONDecoder().decode(KeyOutlines.self, from: Data(contentsOf: repository.appendingPathComponent("layout/keys-\($0.rawValue).json")))
            }
            drawing = try KeyboardDrawing(halves: halves, wiring: wiring)
            self.wiring = wiring
        } catch {
            notice = "Could not draw the keyboard: \(error)"
        }
    }

    /// What a key does on the current layer, falling through to lower layers like the keyboard does.
    /// `layer` is the current one unless given.
    func label(row: Int, col: Int, layer top: Int? = nil) -> String {
        guard let live = liveKeymap, let names = keyNames else { return "" }
        for layer in stride(from: min(top ?? currentLayer, live.count - 1), through: 0, by: -1) {
            let code = live[layer][row][col]
            if code != 1 { return names.label(code) }
        }
        return ""
    }

    func setTargets(_ keys: [String], others: [String] = [], labels: [String: String] = [:]) {
        targets = Set(keys)
        otherTargets = Set(others)
        targetLabels = labels
    }

    /// Lights keys to be followed. One that was just pressed goes dark for a moment first, or nobody could see that it is wanted again.
    func light(_ keys: [String], pressed key: String?, again: @escaping @MainActor () -> Void) {
        if let key, keys.contains(key) {
            darkUntilMs = Self.nowMs + 400
            Task {
                try? await Task.sleep(for: .milliseconds(410))
                again()
            }
        }
        setTargets(Self.nowMs < darkUntilMs ? [] : keys)
    }

    /// Tells each camera tracking press windows about a key press, on that camera's own clock.
    func relayPress(_ label: String, macMs: Double) {
        relayToHeadsets(label, macMs: macMs)
        for row in rows where row.connected {
            guard let window = row.wanted.pressWindow, window.count == 2, let clock = row.clock else { continue }
            // The clock offset is the device's time minus the Mac's.
            row.link.send(.trackWindow(PressWindow(wallMs: macMs + clock.offsetMs, beforeMs: window[0], afterMs: window[1], label: label)))
        }
    }

    // MARK: Keyboard

    private func watchKeyboard() {
        keyboard.onConnection = { [weak self] connected in
            guard let self else { return }
            keyboardConnected = connected
            // A key held as the keyboard went away never says it came up.
            pressedKeys = []
            windowPressed = []
            holdToStop.forget()
            stopping = false
            typingShifts = []
            // Whatever was plugged in now has not said that it holds its keys.
            keysHeld = false
            practiceHeardMs = 0
            holdRun?.releaseAll()
            arrowHeld = false
            boardClock.reset()
            recorder?.note("keyboard", ["connected": connected])
            // It may be the other half now, with a keymap of its own: what the last one differed in must not be applied to it.
            keymapDifferences = nil
            if connected { Task { [weak self] in await self?.compareKeymap() } }
        }
        keyboard.onLine = { [weak self] text, macMs in
            guard let self, let line = KeyboardLine(text) else { return }
            if let boardMs = line.boardMs { boardClock.add(boardMs: boardMs, macMs: macMs) }
            switch line {
            case let .key(row, col, pressed, boardMs):
                splitKey(.init(key: "\(row),\(col)", pressed: pressed, at: macTime(boardMs: boardMs, receivedMacMs: macMs))) { event in
                    let key = event.key, pressed = event.pressed, at = event.at
                    // Releases always count, so no key is taken for held.
                    guard !pressed || takesPresses else { return }
                    let parts = key.split(separator: ",").compactMap { Int($0) }
                    thumbKey(key, pressed: pressed, at: at)
                    holdKey(key, pressed: pressed, at: at)
                    arrowKey(key, pressed: pressed, at: at)
                    typingKey(row: parts[0], col: parts[1], pressed: pressed, at: at)
                    if pressed {
                        lessonKey(key, shift: !pressedKeys.isDisjoint(with: lessonShiftKeys), at: at)
                        seatKey(key)
                        drillTap = (key, Self.nowMs)
                    }
                }
                if pressed, keysStayHere { relayPress("\(row),\(col)", macMs: macTime(boardMs: boardMs, receivedMacMs: macMs)) }
                if pressed {
                    countScrolls { $0.pressed(ms: macTime(boardMs: boardMs, receivedMacMs: macMs)) }
                    if keysStayHere { lastKey = (row, col) }
                    pressedKeys.insert("\(row),\(col)")
                    if keysStayHere || !mayBePassword() { windowPressed.insert("\(row),\(col)") }
                } else {
                    pressedKeys.remove("\(row),\(col)")
                    windowPressed.remove("\(row),\(col)")
                    // The keyboard sends scrolls gathered over 50 ms, so the last of them come after the key is up.
                    if "\(row),\(col)" == lessonPosition(";") { scrollKeyUpMs = macTime(boardMs: boardMs, receivedMacMs: macMs) }
                }
                updateLEDs()
            case let .layer(highest, _, _):
                currentLayer = highest
                updateLEDs()
            case let .scroll(_, _, boardMs):
                // Holding ; scrolls with the right ball: always meant, and not the ball on trial.
                if let hold = lessonPosition(";"), pressedKeys.contains(hold) || macTime(boardMs: boardMs, receivedMacMs: macMs) - scrollKeyUpMs < 100 { break }
                countScrolls { $0.scrolled(ms: macTime(boardMs: boardMs, receivedMacMs: macMs)) }
            case let .move(side, x, y, boardMs):
                if side == .left { flickRun?.moved(x: x, y: y, ms: macTime(boardMs: boardMs, receivedMacMs: macMs)) }
                thumbBall(side: side, at: macTime(boardMs: boardMs, receivedMacMs: macMs))
            default:
                break
            }
            if case .key = line, !keysStayHere { return }
            recorder?.record(line, receivedMacMs: macMs, offsetMs: boardClock.estimate?.offsetMs)
        }
        keyboard.start()
    }

    // MARK: Approval

    func refreshCandidates() async {
        do {
            let approved = Set(rows.map(\.id))
            candidates = try await DeviceTools.candidates().filter { !approved.contains($0.udid) }
        } catch {
            notice = "Could not list devices: \(error)"
        }
    }

    /// Approving makes a key, puts it on the device through its pairing with this Mac, and connects.
    func approve(_ candidate: DeviceTools.Candidate) async {
        let taken = Set(rows.map(\.key.name))
        var name = candidate.kind
        var number = 2
        while taken.contains(name) {
            name = "\(candidate.kind) \(number)"
            number += 1
        }
        let key = LinkKey.make(deviceID: candidate.udid, name: name)
        do {
            guard let app = candidate.app else { throw DeviceTools.Failure(description: "KeyFit has no app for it") }
            try await DeviceTools.deliver(key, app: app)
            try Self.save(rows.map(\.key) + [key])
            add(key, wanted: CaptureSettings())
            candidates.removeAll { $0.udid == candidate.udid }
            notice = "Approved \(name)."
        } catch {
            notice = "Could not approve \(candidate.model): \(error). Unlock it, and check the KeyFit app is installed."
        }
    }

    private func add(_ key: LinkKey, wanted: CaptureSettings) {
        let row = DeviceRow(key: key, wanted: wanted)
        let recording = recording, replaying = replaying, recent = row.recent, wrists = wristsWanted
        let name = key.name
        row.link.onMessage = { [weak row] message, received, clock in
            // A clock that is unsure would put a hand at the wrong key, so nothing is placed by it.
            let offsetMs = clock.flatMap { $0.isSure ? $0.offsetMs : nil }
            recording.current?.record(message, from: name, receivedMacMs: received, offsetMs: offsetMs)
            switch message {
            case let .frame(frame):
                recent.add(frame, offsetMs: offsetMs)
                if recent.takeWrongWayUp() { Task { @MainActor [weak row, weak self] in row.map { self?.turnView($0) } } }
                if frame.hands?.first?.forearm != nil, wrists.wanted { Task { @MainActor [weak self] in self?.followWrists(frame) } }
            case let .grid(grid):
                Task { @MainActor [weak self] in
                    if self?.ledWatch?.device == name { self?.ledWatch?.take(grid) }
                }
            case let .regions(sample):
                Task { @MainActor [weak self] in
                    if self?.ledWatch?.device == name { self?.ledWatch?.take(sample) }
                }
            case let .picture(taken):
                let picture = replaying.stand(in: taken, for: name)
                let delay = clock.map { received - (picture.wallMs - $0.offsetMs) }
                Task { @MainActor [weak row, weak self] in
                    // Set together, so the joints drawn are the ones in this very picture.
                    if let role = row?.role, !role.watchesHands {
                        // One at a time: while one is being looked at, the next are left out rather than queued.
                        guard row?.reading == false else { return }
                        row?.reading = true
                        defer { row?.reading = false }
                        let last = row?.body
                        let body = await Task.detached(priority: .userInitiated) { BodyPoints(jpeg: picture.jpeg, camera: role, near: last) }.value
                        guard row?.connected == true else { return }
                        row?.body = body
                        row?.marks.add(body, hands: (picture.hands ?? []).map(\.landmarks), camera: role, ms: Self.nowMs)
                        // A headset hides the ear.
                        if let self, lessonRun != nil, introPrompt == nil, !wearsHeadset, let down = body?.headDown { looksDown.add(down) }
                    }
                    row?.picture = picture.jpeg
                    row?.pictureMacMs = delay.map { received - $0 }
                    row?.pictureHands = picture.hands ?? []
                    row?.pictureTilt = picture.tilt
                    row?.pictureDelayMs = delay
                    if let row { self?.lookForDoubt(row) }
                }
            case let .finger(call):
                let macMs = clock.map { call.wallMs - $0.offsetMs } ?? received
                Task { @MainActor [weak self] in self?.fingerSeen(call, macMs: macMs) }
            case let .command(text):
                Task { @MainActor [weak row, weak self] in
                    if let row { self?.runHeadsetCommand(text, from: row) }
                }
            default:
                Task { @MainActor [weak row, weak self] in
                    row?.take(message)
                    if case .camera = message, let row { self?.cameraReported(row) }
                }
            }
        }
        row.link.onConnection = { [weak row] connected, note in
            recording.current?.note("link", ["device": name, "connected": connected, "note": note])
            Task { @MainActor [weak row, weak self] in
                // Locking says so first, and is meant.
                let wasOn = row?.camera?.running == true && row?.state?.reason != "locking"
                row?.linked(connected, note: note)
                if !connected, wasOn, let row { Task { [weak self] in await self?.reopen(row) } }
                if connected { self?.followPictures() }
                if connected, let row { self?.greet(row) }
                if !connected { row?.picture = nil }
                if !connected, row?.role == .headset { self?.followHeadset() }
            }
        }
        row.link.onClock = { [weak row] estimate in
            Task { @MainActor [weak row] in row?.clock = estimate }
        }
        row.link.onUnreadable = { [weak row] reason in
            recording.current?.note("unreadable", ["device": name, "reason": reason])
            Task { @MainActor [weak row] in row?.unreadable = reason }
        }
        rows.append(row)
        row.link.start()
    }

    // MARK: Cameras

    /// The front camera, nearest the keys, also listens for switch clicks while it runs.
    func start(_ row: DeviceRow) {
        var settings = row.wanted
        settings.sound = row.role == .front
        // Its own screen is wanted only while someone is setting it up.
        settings.dimScreen = !camerasShown
        // From above, a still hand scored just under the usual pick-up limit and went unseen for a minute and a half, though it
        // was then tracked without a break. A region taken for a hand by mistake still has to pass the landmark model.
        settings.turned = row.role == .above && turnedCameras.contains(row.id)
        if row.role == .above { settings.pickUp = min(settings.pickUp, 0.4) }
        row.link.send(.start(settings))
        recorder?.note("start", ["device": row.key.name, "settings": Self.describe(settings)])
    }

    /// The cameras mounted the other way round, remembered for each device.
    private var turnedCameras: Set<String> {
        get { Set(Self.stored.stringArray(forKey: "turnedCameras") ?? []) }
        set { Self.stored.set(newValue.sorted(), forKey: "turnedCameras") }
    }

    /// Its hands come in from the top: the picture is turned, for as long as the phone hangs that way. Never in the middle of an activity; it is noticed
    /// again right after.
    func turnView(_ row: DeviceRow) {
        guard row.role == .above, currentActivity == nil || introPrompt != nil else { return }
        turnedCameras.formSymmetricDifference([row.id])
        cameraPlaces[row.id] = nil
        row.moved = false
        row.recent.forget()
        recorder?.note("viewTurned", ["device": row.key.name, "turned": turnedCameras.contains(row.id)])
        start(row)
    }

    func stop(_ row: DeviceRow) {
        row.link.send(.stop)
        recorder?.note("stop", ["device": row.key.name])
    }

    // MARK: Session

    func startSession() {
        guard recorder == nil else { return }
        do {
            let next = try SessionRecorder(root: sessionsRoot)
            recorder = next
            recording.current = next
            startHeadsets()
            next.note("session", [
                "devices": rows.map(\.key.name),
                "handSides": Dictionary(rows.compactMap { row in
                    row.handSides.map { (row.key.name, ["rightHandOn": $0.rightHandOn.rawValue, "divide": $0.divide] as [String: Any]) }
                }, uniquingKeysWith: { $1 }),
                "roles": Dictionary(rows.compactMap { row in row.role.map { (row.key.name, $0.rawValue) } }, uniquingKeysWith: { $1 }),
            ])
            for row in rows {
                if let camera = row.camera { next.note("camera", ["device": row.key.name, "settings": Self.describe(camera.settings), "running": camera.running]) }
                if let clock = row.clock { next.note("clock", Self.clockFields(row.key.name, clock)) }
            }
            next.note("keyboard", ["connected": keyboardConnected])
            notice = "Recording to \(next.folder.path)"
            writeStatus()
        } catch {
            notice = "Could not start a session: \(error)"
        }
    }

    func stopSession() {
        recorder?.note("end", [:])
        recording.current = nil
        recorder?.close()
        if let recorder {
            notice = "Saved \(recorder.folder.path)"
            makeReport(for: recorder.folder)
        }
        recorder = nil
    }

    // MARK: Keymap

    private struct FirmwareLayout: Sendable {
        var keymap: Keymap
        var names: KeycodeTable
        var wiring: KeyboardWiring
    }

    private func firmwareLayout() throws -> FirmwareLayout {
        guard let repository = firmwareRepository else {
            throw ViaKeyboard.Failure(description: "no firmware folder is set, so there is no layout to compare with: keyfit://settings?firmware=<keyfit-coach checkout>")
        }
        let firmware = repository.appendingPathComponent("firmware")
        let keycodes = try JSONDecoder().decode([String: UInt16].self, from: Data(contentsOf: firmware.appendingPathComponent("keycodes.json")))
        let source = try String(contentsOf: firmware.appendingPathComponent("thumbfit/keymaps/thumbfit/keymap.c"), encoding: .utf8)
        return FirmwareLayout(
            keymap: try Keymap(keymapC: source, keycodes: keycodes),
            names: KeycodeTable(keycodes: keycodes, keymapC: source),
            wiring: try JSONDecoder().decode(KeyboardWiring.self, from: Data(contentsOf: firmware.appendingPathComponent("matrix.json")))
        )
    }

    /// Reads every layer from the keyboard and lists where it differs from the firmware files. Changes nothing.
    func compareKeymap() async {
        keymapBusy = true
        defer { keymapBusy = false }
        do {
            let layout = try firmwareLayout()
            // A key moved in the files is drawn and lit in its new place at once.
            if let wiring, wiring != layout.wiring {
                loadDrawing()
                loadLEDMap()
            }
            let shape = (rows: layout.keymap.layers[0].count, cols: layout.keymap.layers[0][0].count)
            let live = try await Task.detached { try ViaKeyboard.readKeymap(rows: shape.rows, cols: shape.cols) }.value
            let differences = KeyDifference.between(live: live, files: layout.keymap, names: layout.names, wiring: layout.wiring)
            keymapDifferences = differences
            liveKeymap = live
            keyNames = layout.names
            refreshNextStep()
            keymapNote = differences.isEmpty
                ? "The keyboard matches the firmware files on every layer."
                : "The keyboard differs from the firmware files in \(differences.count) place\(differences.count == 1 ? "" : "s")."
            logLayout("read", ["differences": differences.count])
        } catch {
            keymapNote = "Could not compare the keymap: \(error)"
        }
    }

    /// Writes exactly the differences on screen, then reads the whole keymap back. Only the Apply button calls this.
    func applyKeymap() async {
        guard let differences = keymapDifferences, !differences.isEmpty else { return }
        keymapBusy = true
        defer { keymapBusy = false }
        do {
            let keys = differences.map { (layer: $0.layer, row: $0.row, col: $0.col, code: $0.wanted) }
            try await Task.detached { try ViaKeyboard.write(keys) }.value
            logLayout("apply", ["keys": differences.map { ["layer": $0.layerName, "position": $0.position, "from": $0.liveName, "to": $0.wantedName] }])
            await compareKeymap()
            await readHalves()
            // Only a layout read back and found right goes to the other half.
            let right = keymapDifferences?.isEmpty ?? false
            let copied = if right, let side = halves?.side { await copyToOtherHalf(from: side) } else { false }
            keymapNote = right
                ? "Applied \(differences.count) change\(differences.count == 1 ? "" : "s"); the read-back matches the firmware files on every layer, on "
                    + (copied ? "both halves." : "this half only: the other half did not take it.")
                : "Applied, but the read-back still differs in \(keymapDifferences?.count ?? 0) place(s)."
            logLayout("verify", ["differences": keymapDifferences?.count ?? -1])
        } catch {
            keymapNote = "Could not apply the keymap: \(error)"
        }
    }

    /// `layout-history.jsonl` beside the sessions: every read, write and check, with its time.
    private func logLayout(_ kind: String, _ fields: [String: Any]) {
        var line = fields
        line["kind"] = kind
        line["macMs"] = Date().timeIntervalSince1970 * 1000
        guard var data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
        data.append(0x0A)
        let url = sessionsRoot.appendingPathComponent("layout-history.jsonl")
        try? FileManager.default.createDirectory(at: sessionsRoot, withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    // MARK: Roles and reports

    func setHandSides(_ sides: HandSides?, for row: DeviceRow) {
        row.handSides = sides
        let all = Dictionary(rows.compactMap { row in row.handSides.map { (row.id, $0) } }, uniquingKeysWith: { $1 })
        try? FileManager.default.createDirectory(at: Self.sidesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(all).write(to: Self.sidesURL, options: [.atomic])
    }

    private static let sidesURL = storeURL.deletingLastPathComponent().appendingPathComponent("hand-sides.json")

    private static func loadSides() -> [String: HandSides] {
        (try? Data(contentsOf: sidesURL)).flatMap { try? JSONDecoder().decode([String: HandSides].self, from: $0) } ?? [:]
    }

    func setRole(_ role: CameraRole?, for row: DeviceRow) {
        row.role = role
        do {
            try Self.saveRoles(Dictionary(rows.compactMap { row in row.role.map { (row.id, $0) } }, uniquingKeysWith: { $1 }))
        } catch {
            notice = "Could not save the camera role: \(error)"
        }
    }

    /// Builds the session's report and writes `report.json` beside it. `roles` names cameras by session file name,
    /// for sessions recorded before roles were saved.
    /// Off the main thread: a lesson's recording takes seconds to read, and its result was waiting behind that.
    func makeReport(for folder: URL, roles: [String: CameraRole] = [:]) {
        let wiring = try? firmwareLayout().wiring, debounce = firmwareRepository.map { Firmware.debounce(repository: $0) }
        Task { [weak self] in
            let made = await Task.detached(priority: .utility) { () -> Result<SessionReport, any Error> in
                Result {
                    var report = try SessionReport.read(folder: folder, roles: roles, wiring: wiring)
                    report.debounce = debounce
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    try encoder.encode(report).write(to: folder.appendingPathComponent("report.json"), options: [.atomic])
                    return report
                }
            }.value
            switch made {
            case let .success(report): self?.report = report
            case let .failure(error): self?.notice = "Could not report on \(folder.lastPathComponent): \(error)"
            }
        }
    }

    // MARK: Commands by URL, so an agent can run the Mac app: keyfit://session/start, keyfit://session/stop,
    // keyfit://start?device=iPhone&lens=wide&fps=120&shutter=0.001&iso=1600, keyfit://stop?device=all

    func open(_ url: URL) {
        guard url.scheme == "keyfit" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(items.compactMap { item in item.value.map { (item.name, $0) } }, uniquingKeysWith: { $1 })
        let targets = rows.filter { row in query["device"].map { $0 == "all" || $0 == row.key.name } ?? true }
        switch (url.host() ?? "") + url.path() {
        case "settings":
            // keyfit://settings?sessions=<folder>&firmware=<keyfit-coach checkout>: stored, and used from now on.
            if let folder = query["sessions"] { sessionsRoot = URL(fileURLWithPath: folder, isDirectory: true) }
            if let folder = query["firmware"] { firmwareRepository = URL(fileURLWithPath: folder, isDirectory: true) }
        case "session/start":
            startSession()
        case "session/stop":
            stopSession()
        case "start":
            let arguments = query.filter { $0.key != "device" }.flatMap { ["-\($0.key)", $0.value] }
            for row in targets {
                row.wanted = CaptureSettings(arguments: arguments)
                start(row)
            }
        case "stop":
            targets.forEach(stop)
        case "session/posture":
            // Whether both hands rest on the keyboard as if typing; recorded into the running session.
            recorder?.note("posture", ["typing": query["typing"] == "true", "note": query["note"] ?? ""])
        case "keyboard/target":
            // Lights one key on screen for an instruction; no row and column clears it.
            // keys=13,0;6,2 or row=13&col=0; nothing clears.
            // also=11,3 lights more keys blue; labels=11,2:slower;11,3:faster names them on screen.
            let others = query["also"].map { $0.split(separator: ";").map(String.init) } ?? []
            let labels = Dictionary((query["labels"] ?? "").split(separator: ";").compactMap { pair -> (String, String)? in
                let parts = pair.split(separator: ":", maxSplits: 1).map(String.init)
                return parts.count == 2 ? (parts[0], parts[1]) : nil
            }, uniquingKeysWith: { $1 })
            if let keys = query["keys"] {
                setTargets(keys.split(separator: ";").map(String.init), others: others, labels: labels)
            } else {
                setTargets(query["row"].flatMap { row in query["col"].map { ["\(row),\($0)"] } } ?? [])
            }
        case "cameras/on":
            turnOnCameras()
        case "leds/test":
            // Lights one LED index dimly, or all of them with index=all, to check the power and the chain.
            testLEDs(query["index"] ?? "all")
        case "leds/bringup":
            // Maps and checks every LED with one camera; nobody touches the keyboard. See LEDBringUp.swift.
            let indices = Station.parseIndices(query["indices"] ?? "0-\(LEDSender.count - 1)")
            if let replay = query["replay"] {
                replayBringUp(URL(fileURLWithPath: replay))
            } else {
                Task {
                    await runBringUp(device: query["device"] ?? "iPhone", build: query["build"] ?? "unnamed", indices: indices,
                                     save: query["save"] != "0")
                }
            }
        case "leds/measure":
            Task {
                await measureLights(device: query["device"] ?? "iPhone", spots: Station.parseIndices(query["spots"] ?? ""),
                                    cases: (query["cases"] ?? "").split(separator: ";").map(String.init))
            }
        case "pictures/sheet":
            makeSheets(query["session"], show: false)
        case "posture/show":
            showSeat()
        case "posture/room":
            trustsRoom = query["trust"] == "1"
        case "posture/confirm":
            seatGuide?.confirm()
        case "posture/skip":
            seatGuide?.skip()
        case "lesson/setaside":
            Task { await setLessonAside() }
        case "arrows/comfort":
            answerComfort(query["yes"] == "1")
        case "lesson/count":
            stoppedEarly = false
        case "posture/wait":
            if let seconds = query["seconds"].flatMap(Double.init), (1 ... 20).contains(seconds) { seatWaitMs = seconds * 1000 }
        case "lesson/start":
            startLesson()
        case "lesson/stop":
            stopLesson()
        case "lesson/blanks":
            // keyfit://lesson/blanks?on=1, or 0: leave known letters blank on the picture until their light comes.
            if let on = query["on"], lessonRun == nil { blanksKnown = on == "1" }
        case "lesson/light":
            // keyfit://lesson/light?rule=own, or growing: when keys light up, from the next lesson on.
            if let rule = query["rule"].flatMap(Lessons.LightRule.init), lessonRun == nil { lessonLight = rule }
        case "begin":
            begin(query["activity"].flatMap(Activity.init))
        case "halt":
            halt()
        case "flicks/start":
            startFlicks(rehearsal: query["rehearsal"] == "1")
        case "hold/start":
            begin(query["question"] == "command" ? .compareCommand : .compareShift)
        case "hold/stop":
            halt()
        case "typing/start":
            startTypingTest(on: query["keyboard"].flatMap(TypingTestSetup.Keyboard.init) ?? .split)
        case "typing/stop":
            stopTypingTest()
        case "thumb/start":
            startThumbTest(rounds: query["rounds"].flatMap(Int.init) ?? 4, purpose: query["purpose"] ?? "measure", note: query["note"] ?? "")
        case "thumb/stop":
            stopThumbTest()
        case "window/simulate":
            // keyfit://window/simulate?perSecond=1&seconds=1200: practice presses for measuring press-window power
            // with nobody at the keyboard; each asks for the window ending 50 ms ago.
            let perSecond = query["perSecond"].flatMap(Double.init) ?? 1, seconds = query["seconds"].flatMap(Double.init) ?? 60
            Task {
                let end = Date().addingTimeInterval(seconds)
                while Date() < end {
                    relayPress("simulated", macMs: Date().timeIntervalSince1970 * 1000 - 200)
                    try? await Task.sleep(for: .seconds(1 / perSecond))
                }
            }
        case "keymap/compare":
            // Reading and comparing only: writing the keyboard is the Apply button, a person's click.
            Task { await compareKeymap() }
        case "hands":
            // keyfit://hands?device=iPad&right=left: which side of that camera's picture holds the right hand.
            for row in targets {
                setHandSides(query["right"].flatMap(HandSides.Side.init(rawValue:)).map {
                    HandSides(rightHandOn: $0, divide: query["divide"].flatMap(Double.init) ?? 0.5)
                }, for: row)
            }
        case "stills":
            // keyfit://stills?device=iPad&folder=<folder>&every=5: through the activity under way or the next one; with &seconds=60, for that long.
            if let folder = query["folder"], let row = targets.first {
                keepStills(of: row, in: URL(fileURLWithPath: folder, isDirectory: true), every: query["every"].flatMap(Double.init) ?? 5, seconds: query["seconds"].flatMap(Double.init))
            }
        case "posture/cue":
            showsPostureCue = query["on"] == "1"
        case "stills/stop":
            stillsTasks.values.forEach { $0.cancel() }
        case "debug/replay":
            // keyfit://debug/replay?device=iPad&folder=<saved pictures>: they stand in for the live ones, to see what KeyFit makes of them.
            // Without a folder it ends.
            replaying.play(query["folder"].map { URL(fileURLWithPath: $0) }, as: query["device"] ?? "")
        case "debug/tap":
            // The tap on F that begins an activity, for a trial with nobody there.
            if introPrompt != nil, let home = lessonPosition("F") { drillTap = (home, Self.nowMs) }
        case "link/slow":
            // keyfit://link/slow?device=iPhone&bytes=300000, or without bytes to end it.
            for row in targets { row.link.slow(to: query["bytes"].flatMap(Double.init)) }
        case "debug/picture":
            // One picture and the hands found in it, written to the given folder for an alignment check; the caller
            // deletes them right after. Never part of a session.
            if let folder = query["folder"], let row = targets.first {
                Task {
                    askPictures(of: row, true)
                    defer { askPictures(of: row, false) }
                    let asked = Self.nowMs
                    while (row.pictureMacMs ?? 0) < asked, Self.nowMs - asked < 3000 { try? await Task.sleep(for: .milliseconds(100)) }
                    guard let jpeg = row.picture, (row.pictureMacMs ?? 0) >= asked else { return }
                    let base = URL(fileURLWithPath: folder).appendingPathComponent(row.key.name)
                    try? jpeg.write(to: base.appendingPathExtension("jpg"))
                    try? JSONEncoder().encode(row.pictureHands).write(to: base.appendingPathExtension("json"))
                }
            }
        case "approve":
            // keyfit://approve?kind=Vision%20Pro or ?udid=...: looks for devices, then approves the one that matches.
            // The device must be unlocked; the notice says what happened.
            Task {
                await refreshCandidates()
                let match = candidates.filter { candidate in
                    query["udid"].map { $0 == candidate.udid } ?? query["kind"].map { $0 == candidate.kind } ?? false
                }
                guard match.count == 1 else {
                    notice = "Approve: \(match.count) devices match \(query); candidates are \(candidates.map { "\($0.kind) \($0.udid)" })."
                    return
                }
                await approve(match[0])
            }
        case "role":
            for row in targets { setRole(query["role"].flatMap(CameraRole.init(rawValue:)), for: row) }
        case "report":
            guard let folder = query["folder"] else { return }
            let roles = (query["roles"] ?? "").split(separator: ",").reduce(into: [String: CameraRole]()) { roles, pair in
                let parts = pair.split(separator: ":").map(String.init)
                if parts.count == 2, let role = CameraRole(rawValue: parts[1]) { roles[parts[0]] = role }
            }
            makeReport(for: URL(fileURLWithPath: folder, isDirectory: true), roles: roles)
        default:
            notice = "Unknown command \(url)"
        }
    }

    // MARK: Watching

    /// Every few seconds: ask devicectl why a device is unreachable, and log each clock offset into the session.
    private func watch() async {
        while !Task.isCancelled {
            writeStatus()
            checkLEDBuild()
            if wristTask == nil { Self.dropOldWristStills() }
            refreshNextStep()
            if let clock = boardClock.estimate {
                recorder?.note("clock", ["device": "keyboard", "offsetMs": clock.offsetMs, "errorMs": clock.errorMs])
            }
            for row in rows {
                if row.connected {
                    if let clock = row.clock { recorder?.note("clock", Self.clockFields(row.key.name, clock)) }
                } else {
                    // On the side: the answer can take twenty seconds, and the status and the next step went stale behind it.
                    if !row.askingLock {
                        row.askingLock = true
                        Task {
                            let locked = await DeviceTools.isLocked(row.id)
                            if !row.connected { row.lockState(locked) }
                            row.askingLock = false
                        }
                    }
                }
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    /// `status.json` in the sessions folder: each device's status line, so an agent can read what the window shows.
    func writeStatus() {
        let devices: [[String: Any]] = rows.map { row in
            var fields: [String: Any] = ["name": row.key.name, "status": row.status, "connected": row.connected, "tilt": row.pictureTilt ?? NSNull()]
            if let clock = row.clock { fields["clockErrorMs"] = clock.errorMs }
            if let camera = row.camera { fields["running"] = camera.running }
            fields["hands"] = row.hands.map { hand -> String in
                let side = (hand.side ?? row.handSides?.hand(hand))?.rawValue ?? "unlabelled"
                return String(format: "%@ (wrist x %.2f, tracker says %@)", side, hand.wristX ?? -1, hand.trackerLabel ?? "?")
            }
            if row.role == .headset { fields["handsBehindMs"] = row.recent.behindMs.map { ($0 * 10).rounded() / 10 } ?? NSNull() }
            if row.role == .headset { fields["handsInView"] = row.handsInView.map(\.rawValue).sorted() }
            if let sides = row.handSides { fields["rightHandOn"] = sides.rightHandOn.rawValue }
            if let delay = row.pictureDelayMs { fields["pictureDelayMs"] = (delay * 10).rounded() / 10 }
            fields["pictureHands"] = row.pictureHands.count
            if let microphone = row.stats?.microphone { fields["microphone"] = microphone }
            if let stats = row.stats, let lens = stats.lensPosition {
                fields["focus"] = [
                    "mode": stats.focusMode ?? "?", "lensPosition": lens, "minimumFocusMm": stats.minimumFocusMm ?? -1,
                    "sharpness": stats.sharpness ?? -1, "sharpnessAtPreviewWidth": stats.sharpnessAtPreviewWidth ?? -1,
                    "handSharpness": stats.handSharpness ?? -1,
                    "previewBytes": row.picture?.count ?? 0,
                ] as [String: Any]
            }
            return fields
        }
        let status: [String: Any] = [
            "macMs": Date().timeIntervalSince1970 * 1000, "devices": devices,
            "session": recorder?.folder.path ?? NSNull(), "busy": busy || activityTask != nil || recorder != nil || ledWatch != nil || lightTest != nil, "notice": notice, "savingPictures": savesPictures,
            "says": [screen.prompt, screen.result.map { result in "\(result.speeds.last?.wpm.map { "\(Int($0.rounded())) WPM, " } ?? "")\(Int(((result.speeds.last?.accuracy ?? 0) * 100).rounded()))%" }, screen.instruction].compactMap { $0 }.joined(separator: " | "), "next": "\(nextStep.title): \(nextStep.reason)",
            "keyboard": ["status": keyboardStatus, "clockErrorMs": boardClock.estimate?.errorMs ?? NSNull()] as [String: Any],
            "keyboard view": [
                "drawn": drawing?.keys.count ?? 0, "layer": currentLayer, "targets": Array(targets),
                "leds": ledNote, "ledsMapped": ledMap.count,
                "pressed": shownPressed, "labelled": liveKeymap != nil,
            ] as [String: Any],
            "pictures": Dictionary(uniqueKeysWithValues: rows.map { ($0.key.name, $0.picture?.count ?? 0) }),
            "keymap": [
                "note": keymapNote,
                "differences": keymapDifferences.map { $0.map { ["layer": $0.layerName, "position": $0.position, "keyboard": $0.liveName, "files": $0.wantedName] } } ?? NSNull(),
            ] as [String: Any],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: status, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: sessionsRoot, withIntermediateDirectories: true)
        try? data.write(to: sessionsRoot.appendingPathComponent("status.json"), options: [.atomic])
    }

    private static func clockFields(_ device: String, _ clock: ClockEstimator.Estimate) -> [String: Any] {
        ["device": device, "offsetMs": clock.offsetMs, "errorMs": clock.errorMs]
    }

    static func describe(_ settings: CaptureSettings) -> [String: Any] {
        var fields: [String: Any] = ["lens": settings.lens.rawValue, "fps": settings.framesPerSecond, "zoom": settings.zoom, "tall": settings.tall, "turned": settings.turned]
        if let shutter = settings.shutter { fields["shutter"] = shutter }
        if let iso = settings.iso { fields["iso"] = iso }
        if settings.sound { fields["sound"] = true }
        return fields
    }

    // MARK: Keys

    private static func loadKeys() -> [LinkKey] {
        (try? Data(contentsOf: storeURL)).flatMap { try? JSONDecoder().decode([LinkKey].self, from: $0) } ?? []
    }

    private static let rolesURL = storeURL.deletingLastPathComponent().appendingPathComponent("roles.json")

    private static func loadRoles() -> [String: CameraRole] {
        (try? Data(contentsOf: rolesURL)).flatMap { try? JSONDecoder().decode([String: CameraRole].self, from: $0) } ?? [:]
    }

    private static func saveRoles(_ roles: [String: CameraRole]) throws {
        try FileManager.default.createDirectory(at: rolesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(roles).write(to: rolesURL, options: [.atomic])
    }

    private static func save(_ keys: [LinkKey]) throws {
        try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(keys).write(to: storeURL, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storeURL.path)
    }
}

extension DeviceRow {
    func take(_ message: DeviceMessage) {
        switch message {
        case let .hello(value): hello = value
        case let .state(value):
            state = value
            battery.add(percent: value.batteryPercent, state: value.batteryState, ms: Date().timeIntervalSince1970 * 1000)
        case let .camera(value):
            camera = value
            wanted = value.settings
        case let .stats(value): stats = value
        default: break
        }
    }
}

/// The current recorder, readable from the links' queues.
final class RecorderBox: @unchecked Sendable {
    private let lock = NSLock()
    private var recorder: SessionRecorder?
    var current: SessionRecorder? {
        get { lock.withLock { recorder } }
        set { lock.withLock { recorder = newValue } }
    }
}

extension Station {
    func fingerSeen(_ call: FingerCall, macMs: Double) {
        let expected = finger(of: call.key)
        recentFingers.append((call, macMs))
        if recentFingers.count > 20 { recentFingers.removeFirst(recentFingers.count - 20) }
        guard let data = try? JSONEncoder().encode(call), var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        fields["pressMacMs"] = macMs
        fields["expected"] = expected.map { $0.rawValue } ?? NSNull()
        fields["clear"] = call.clear
        fields["confidence"] = call.confidence
        recorder?.note("finger", fields)
    }
}

extension Station {
    func countScrolls(_ change: (inout StrayScrolls) -> Void) {
        let url = sessionsRoot.appendingPathComponent("scroll-counts.json")
        var counts = scrollCounts ?? (try? JSONDecoder().decode([String: StrayScrolls].self, from: Data(contentsOf: url))) ?? [:]
        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        let before = counts[day] ?? StrayScrolls()
        var now = before
        change(&now)
        counts[day] = now
        scrollCounts = counts
        // Most key presses change no count.
        guard now != before else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(counts).write(to: url, options: [.atomic])
    }
}
