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

    /// A headset's band hides the ear and its weight changes how someone sits, so each way has a position of its own.
    var wearsHeadset: Bool { headsets.contains { $0.camera?.running == true } }
    private func goodSeatURL(headset: Bool) -> URL { sessionsRoot.appendingPathComponent(headset ? "good-seat-headset.json" : "good-seat.json") }
    /// Numbers only: where the joints were when the person was led into sitting well. Without one for the headset, the other serves.
    var goodSeat: GoodSeat? { wearsHeadset ? seats[true] ?? seats[false] : seats[false] }

    func loadSeats() {
        for headset in [true, false] { seats[headset] = (try? Data(contentsOf: goodSeatURL(headset: headset))).flatMap { try? JSONDecoder().decode(GoodSeat.self, from: $0) } }
    }

    func save(_ seat: GoodSeat, headset: Bool) {
        if let data = try? JSONEncoder().encode(seat) { try? data.write(to: goodSeatURL(headset: headset), options: [.atomic]) }
        seats[headset] = seat
    }

    /// How far off each part is, for the live side picture; nil when it is not to be marked.
    func seatOff(for row: DeviceRow) -> [SeatFix: Double]? {
        guard showsZones, seatPrompt == nil, canJudgeSeat, let role = row.role, !role.watchesHands, let look = row.body.flatMap({ SeatLook($0, camera: role) }) else { return nil }
        // While the figure is on, exactly what it goes by.
        if let seatMarks { return seatMarks }
        var judge = SeatJudge(camera: role, good: row.moved || goodSeat?.fits(row.camera?.settings) == false ? nil : goodSeat)
        return judge.add(look)
    }

    /// Nothing is said to someone in a headset until their position with it on is known: the other one corrected them wrongly.
    var canJudgeSeat: Bool { !wearsHeadset || seats[true] != nil }

    /// Runs beside an activity until it is cancelled.
    func watchPosture() async {
        seatTimes = [:]
        guard let row = rows.first(where: { $0.role == .right || $0.role == .left }), let role = row.role else { return }
        var cue = SeatCue(camera: role, lastsMs: seatWaitMs), lastPictureMs = 0.0, hands: [[Double]] = [], cueReady = false, readyMs: Double?
        defer {
            seatNow = nil
            seatMarks = nil
            seatShown = nil
            leanCue = nil
            setupFix = nil
        }
        var setup = SetupCheck(camera: role), placeChecked = false, seenMs = 0.0, hairMs: Double?
        while !Task.isCancelled {
            // While a lesson waits for its first tap: one thing to put right, gone as soon as it is.
            if introPrompt != nil {
                if let taken = row.pictureMacMs, taken > lastPictureMs, Self.nowMs - taken < 2000 {
                    lastPictureMs = taken
                    // Against where it stood at the last lesson.
                    if !placeChecked {
                        placeChecked = true
                        Task { [weak self] in await self?.checkView(row) }
                    }
                    if let hand = row.body.flatMap(Self.hand) { hands = (hands + [hand]).suffix(9) }
                    // Hair is not what hides the ear then.
                    if wearsHeadset { setup.skipsHair = true }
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
                    // The same figure as while typing, without its sound.
                    if showsPostureCue, canJudgeSeat {
                        seatShown = setupFix == .sitBack ? .upperArmForward : setupFix == .headBack ? .headBack : nil
                        leanCue = seatShown != nil
                    }
                    recorder?.note("setup", ["fix": setupFix?.rawValue ?? NSNull()])
                }
                try? await Task.sleep(for: .milliseconds(500))
                continue
            }
            if !cueReady, introPrompt == nil, !preparing {
                // Not everything waits for a first tap: then the hands are looked for now, and nothing is said until they are found.
                readyMs = readyMs ?? Self.nowMs
                if hands.count < 3, Self.nowMs - readyMs! < 15_000 {
                    if let taken = row.pictureMacMs, taken > lastPictureMs, let hand = row.body.flatMap(Self.hand) {
                        lastPictureMs = taken
                        hands.append(hand)
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                    continue
                }
                cueReady = true
                // The hands are on the keys by now. Elsewhere in the picture than when the position was shown, the camera or the keyboard has moved.
                let at = hands.isEmpty ? nil : [0, 1].map { i in hands.map { $0[i] }.sorted()[hands.count / 2] }
                let good = goodSeat.flatMap { good in at.map(good.holds) != true || row.moved || !good.fits(row.camera?.settings) ? nil : good }
                acceptView(row)
                recorder?.note("seat", ["shown": goodSeat != nil, "used": good != nil, "hand": at ?? NSNull(), "headset": wearsHeadset, "waitMs": seatWaitMs])
                cue = SeatCue(camera: role, good: good, lastsMs: seatWaitMs)
            }
            setupFix = nil
            if introPrompt == nil, !preparing, let taken = row.pictureMacMs, taken > lastPictureMs, Self.nowMs - taken < 2000 {
                lastPictureMs = taken
                if let look = row.body.flatMap({ SeatLook($0, camera: role) }) {
                    seenMs = taken
                    let was = cue.now, view = look.view
                    cue.add(look, ms: taken)
                    seatNow = cue.now
                    seatTimes = cue.times
                    seatMarks = cue.off
                    let numbers = Dictionary(uniqueKeysWithValues: cue.off.map { ($0.key.rawValue, $0.value) })
                    var fields: [String: Any] = ["takenMs": taken, "ear": view.ear, "shoulder": view.shoulder, "upperArm": view.upperArm, "earDown": view.earDown,
                                                 "shoulderDown": view.shoulderDown, "now": cue.now?.rawValue ?? NSNull(), "own": cue.judge.usesOwn, "off": numbers]
                    if let sure = row.body?.earSureness { fields["earSure"] = sure }
                    // What the check before a lesson looks at, to see whether it holds while the hands move.
                    if let body = row.body {
                        if let elbow = body.elbowDegrees { fields["elbow"] = elbow }
                        if let forearm = body.forearmDegrees(camera: role) { fields["forearm"] = forearm }
                        if let wrist = body.wristUpDegrees(hands: row.pictureHands.map(\.landmarks), camera: role) { fields["wristUp"] = wrist }
                    }
                    if let hand = row.body.flatMap(Self.hand) { fields["hand"] = hand }
                    recorder?.note("posture", fields)
                    keepPicture(row, why: was == cue.now ? "look" : cue.now == nil ? "cue off" : "cue on", numbers: numbers, says: cue.now?.rawValue)
                    // Sitting back clears it at once; it comes on between tries.
                    if showsPostureCue, cue.now == nil || (was == nil && lessonRun == nil) { showLean() }
                }
            }
            if seatNow != nil, Self.nowMs - seenMs > SeatCue.gapMs {
                cue.lost()
                seatNow = nil
                seatMarks = nil
                if showsPostureCue { showLean() }
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    /// Between two tries, so nothing changes while a word is being typed.
    func showLean() {
        guard showsPostureCue, canJudgeSeat, currentActivity != nil, rows.contains(where: { ($0.role == .right || $0.role == .left) && $0.picture != nil }) else { return leanCue = nil }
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
