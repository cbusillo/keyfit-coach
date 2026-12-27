import AppKit
import KeyFitKit

/// Watches how the person sits while they type, from a camera at their side (SeatCue in KeyFitKit). Only numbers are kept, in the session. It
/// shows nothing until it is switched on: `keyfit://posture/cue?on=1`.
extension Station {
    private static let cueKey = "postureCue"
    var showsPostureCue: Bool {
        get { UserDefaults.standard.bool(forKey: Self.cueKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.cueKey) }
    }

    /// How long something has to last before it is said: `keyfit://posture/wait?seconds=3`.
    var seatWaitMs: Double {
        get { UserDefaults.standard.object(forKey: "seatWaitMs") as? Double ?? SeatCue.usualLastsMs }
        set { UserDefaults.standard.set(newValue, forKey: "seatWaitMs") }
    }

    private var goodSeatURL: URL { sessionsRoot.appendingPathComponent("good-seat.json") }
    /// Numbers only: where the joints were when the person showed how they sit well.
    var goodSeat: GoodSeat? {
        get { (try? Data(contentsOf: goodSeatURL)).flatMap { try? JSONDecoder().decode(GoodSeat.self, from: $0) } }
        set { if let newValue, let data = try? JSONEncoder().encode(newValue) { try? data.write(to: goodSeatURL, options: [.atomic]) } }
    }

    /// Runs beside an activity until it is cancelled.
    func watchPosture() async {
        timesLeaned = nil
        guard let row = rows.first(where: { $0.role == .right || $0.role == .left }), let role = row.role else { return }
        var cue = SeatCue(camera: role, lastsMs: seatWaitMs), lastPictureMs = 0.0, hands: [[Double]] = [], cueReady = false
        timesLeaned = 0
        defer {
            seatNow = nil
            seatShown = nil
            leanCue = nil
            setupFix = nil
            cameraMoved = nil
        }
        var setup = SetupCheck(camera: role), placeChecked = false, seenMs = 0.0, hairMs: Double?
        while !Task.isCancelled {
            // While a lesson waits for its first tap: one thing to put right, gone as soon as it is.
            if introPrompt != nil {
                if let taken = row.pictureMacMs, taken > lastPictureMs, Self.nowMs - taken < 2000 {
                    lastPictureMs = taken
                    // Against where it stood at the last lesson. The picture is kept in memory only.
                    if !placeChecked, let now = row.picture {
                        placeChecked = true
                        if let before = cameraPlaces[row.id] {
                            let shift = await Task.detached { CameraPlace.shift(from: before, to: now) }.value
                            if Task.isCancelled { return }
                            cameraMoved = shift.map { $0 > CameraPlace.noticeable } == true ? row.key.name : nil
                            recorder?.note("cameraPlace", ["device": row.key.name, "shift": shift ?? NSNull()])
                        }
                        cameraPlaces[row.id] = now
                    }
                    if let hand = row.body.flatMap(Self.hand) { hands = (hands + [hand]).suffix(9) }
                    if let body = row.body { setup.add(body, wristUp: body.wristUpDegrees(hands: row.pictureHands.map(\.landmarks), camera: role)) }
                }
                if row.body != nil, lastPictureMs > 0, Self.nowMs - lastPictureMs < 4000 { seenMs = Self.nowMs }
                // Out of its sight for a while: what it saw before says nothing of now.
                if Self.nowMs - seenMs > SeatCue.gapMs {
                    let asked = setup.skipsHair
                    setup = SetupCheck(camera: role)
                    setup.skipsHair = asked
                }
                if setup.fix == .hair {
                    hairMs = hairMs ?? Self.nowMs
                    if Self.nowMs - hairMs! > 10_000 { setup.skipsHair = true }
                }
                if setupFix != setup.fix {
                    setupFix = setup.fix
                    recorder?.note("setup", ["fix": setupFix?.rawValue ?? NSNull()])
                }
                try? await Task.sleep(for: .milliseconds(500))
                continue
            }
            if !cueReady, introPrompt == nil, !preparing {
                cueReady = true
                // The hands are on the keys by now. Elsewhere in the picture than when the position was shown, the camera or the keyboard has moved.
                let at = hands.isEmpty ? nil : [0, 1].map { i in hands.map { $0[i] }.sorted()[hands.count / 2] }
                let good = goodSeat.flatMap { good in at.map(good.holds) == false || cameraMoved != nil ? nil : good }
                recorder?.note("seat", ["shown": goodSeat != nil, "used": good != nil, "hand": at ?? NSNull(), "waitMs": seatWaitMs])
                cue = SeatCue(camera: role, good: good, lastsMs: seatWaitMs)
            }
            setupFix = nil
            cameraMoved = nil
            if introPrompt == nil, !preparing, let taken = row.pictureMacMs, taken > lastPictureMs, Self.nowMs - taken < 2000 {
                lastPictureMs = taken
                if let view = row.body.flatMap(SideView.init) {
                    seenMs = taken
                    let was = cue.now
                    cue.add(view, ms: taken)
                    seatNow = cue.now
                    timesLeaned = cue.times[.leaning] ?? 0
                    var fields: [String: Any] = ["takenMs": taken, "ear": view.ear, "shoulder": view.shoulder, "upperArm": view.upperArm, "earDown": view.earDown,
                                                 "shoulderDown": view.shoulderDown, "now": cue.now?.rawValue ?? NSNull()]
                    if let sure = row.body?.earSureness { fields["earSure"] = sure }
                    if let off = cue.off { for seat in Seat.allCases { fields[seat.rawValue] = off[seat] } }
                    // What the check before a lesson looks at, to see whether it holds while the hands move.
                    if let body = row.body {
                        if let elbow = body.elbowDegrees { fields["elbow"] = elbow }
                        if let forearm = body.forearmDegrees(camera: role) { fields["forearm"] = forearm }
                        if let wrist = body.wristUpDegrees(hands: row.pictureHands.map(\.landmarks), camera: role) { fields["wristUp"] = wrist }
                    }
                    recorder?.note("posture", fields)
                    // Sitting back clears it at once; it comes on between tries.
                    if showsPostureCue, cue.now == nil || (was == nil && lessonRun == nil) { showLean() }
                }
            }
            if seatNow != nil, Self.nowMs - seenMs > SeatCue.gapMs {
                cue.lost()
                seatNow = nil
                if showsPostureCue { showLean() }
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    /// Between two tries, so nothing changes while a word is being typed.
    func showLean() {
        guard showsPostureCue, currentActivity != nil, rows.contains(where: { ($0.role == .right || $0.role == .left) && $0.picture != nil }) else { return leanCue = nil }
        if seatNow != nil, leanCue == false {
            let sound = NSSound(named: "Purr")
            sound?.volume = 0.35
            sound?.play()
        }
        if seatShown != seatNow { seatShown = seatNow }
        if leanCue != (seatNow != nil) { leanCue = seatNow != nil }
    }

    /// Where the near hand is, across and down in widths of the picture.
    static func hand(_ body: BodyPoints) -> [Double]? { body.points[.wrist].map { [$0[0], $0[1] * body.tall] } }
}
