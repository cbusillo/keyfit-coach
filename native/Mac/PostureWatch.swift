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

    /// Whether the live side picture shows the angles. Decided by what is switched on and never by one picture, or the drawing would change with it.
    func marksPosture(_ row: DeviceRow) -> Bool { showsZones && seatPrompt == nil && row.role?.watchesHands == false && row.role != .headset }

    /// How high they sit and whether the shoulders are up, for the dot at the shoulder; empty when it is not known.
    func seatOff(for row: DeviceRow) -> [SeatFix: Double] {
        guard canJudgeSeat, let role = row.role else { return [:] }
        // While the figure is on, exactly what it goes by.
        if let seatMarks { return seatMarks }
        return row.moved ? [:] : row.body.flatMap { SeatLook($0, camera: role) }.flatMap { seatJudge?.off($0) } ?? [:]
    }

    private static let unseenAfterMs = 8000.0
    private static let seatLessonsFile = "posture-lessons.jsonl"
    /// How the lessons so far went, oldest first.
    var seatLessons: [SeatLesson] {
        ((try? String(contentsOf: sessionsRoot.appendingPathComponent(Self.seatLessonsFile), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONDecoder().decode(SeatLesson.self, from: Data($0.utf8)) }
            .map { var lesson = $0; if !trustsRoom { lesson.standing = nil }; return lesson }
    }

    /// A lesson counted: this one's posture, and the one before it to compare with.
    func endSeatLesson(counts: Bool) -> (now: Double, before: Double?)? {
        guard showsPostureCue, let lesson = seatTally?.lesson else { return nil }
        let standing = standsNow, before = seatLessons.last { ($0.standing == true) == (standing == true) }?.headOver
        // Which position it was has to be known once that is told apart at all.
        if counts, !trustsRoom || standing != nil, let data = try? JSONEncoder().encode(lesson), var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            fields["lesson"] = lessonID
            if let standing { fields["standing"] = standing }
            fields["at"] = ISO8601DateFormatter().string(from: Date())
            append(fields, to: Self.seatLessonsFile)
        }
        return (lesson.headOver, before)
    }

    /// A headset's band hides the ear, and once made someone sitting straight be corrected.
    var canJudgeSeat: Bool { !wearsHeadset }

    /// Runs beside an activity until it is cancelled.
    func watchPosture() async {
        seatTally = nil
        guard let row = rows.first(where: { $0.role == .right || $0.role == .left }), let role = row.role else { return }
        var cue = SeatCue(lastsMs: seatWaitMs), steps: SeatSteps?, lastPictureMs = 0.0, cueReady = false
        defer {
            seatNow = nil
            seatMarks = nil
            seatShown = nil
            leanCue = nil
            seatUnseen = false
            setupFix = nil
        }
        var setup = SetupCheck(camera: role), placeChecked = false, seenMs = 0.0, judgedMs = 0.0, hairMs: Double?
        startRoom()
        while !Task.isCancelled {
            lookAtRoom(row)
            // While a lesson waits for its first tap: one thing to put right, gone as soon as it is.
            if introPrompt != nil {
                if let taken = row.pictureMacMs, taken > lastPictureMs, Self.nowMs - taken < 2000 {
                    lastPictureMs = taken
                    // Against where it stood at the last lesson.
                    if !placeChecked {
                        placeChecked = true
                        Task { [weak self] in await self?.checkView(row) }
                    }
                    // Hair is not what hides the ear then.
                    if wearsHeadset { setup.skipsHair = true }
                    if let body = row.body { setup.add(body) }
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
                        seatShown = setupFix == .sitBack ? .moveBack : setupFix == .headBack ? .headBack : nil
                        leanCue = seatShown != nil
                    }
                    recorder?.note("setup", ["fix": setupFix?.rawValue ?? NSNull()])
                }
                // The first looks quickly: someone ready taps within two or three seconds.
                try? await Task.sleep(for: .milliseconds(setup.sawEnough ? 500 : 150))
                continue
            }
            if !cueReady, introPrompt == nil, !preparing {
                cueReady = true
                judgedMs = setup.headOut ? 0 : Self.nowMs
                // Learned anew each time: carried from one session to the next, it called level shoulders raised.
                acceptView(row)
                // A headset hides the ear: such a lesson teaches nothing here and is not counted.
                if currentActivity == .lesson, !wearsHeadset {
                    // Told from the looks before the first word; else as in the last lesson.
                    let standing = standsNow ?? (trustsRoom ? lessonSpeeds.last?.standing : nil)
                    steps = SeatSteps(seatLessons.filter { ($0.standing == true) == (standing == true) })
                    seatTally = SeatSteps.Tally()
                }
                seatJudge = SeatJudge(camera: role, headLimit: steps == nil ? SeatJudge.clearlyAhead : SeatSteps.headLimit)
                cue = SeatCue(lastsMs: steps?.waitMs ?? seatWaitMs, only: steps?.part)
                recorder?.note("seat", ["headset": wearsHeadset, "waitMs": cue.lastsMs, "part": steps?.part.rawValue ?? NSNull(), "step": steps?.step ?? NSNull(), "headLimit": seatJudge?.headLimit ?? NSNull()])
            }
            setupFix = nil
            if introPrompt == nil, !preparing, let taken = row.pictureMacMs, taken > lastPictureMs, Self.nowMs - taken < 2000 {
                lastPictureMs = taken
                if let look = row.body.flatMap({ SeatLook($0, camera: role) }) {
                    seenMs = taken
                    judgedMs = Self.nowMs
                    let was = cue.now, view = look.view
                    // Under a headset nothing is learned: its band moves the ear.
                    cue.add(wearsHeadset ? SeatJudge(camera: role).off(look) : seatJudge?.add(look, ms: taken) ?? [:], ms: taken)
                    seatNow = cue.now
                    seatMarks = cue.off
                    // A wait that hides a slip which lasts is no help: back a step, there and then.
                    if let now = steps, seatTally?.add(head: seatJudge?.head(look), off: cue.off, steps: now) == true {
                        steps?.back()
                        cue.lastsMs = steps?.waitMs ?? seatWaitMs
                        recorder?.note("seatStep", ["step": steps?.step ?? 0])
                    }
                    let numbers = Dictionary(uniqueKeysWithValues: cue.off.map { ($0.key.rawValue, $0.value) })
                    var fields: [String: Any] = ["takenMs": taken, "ear": view.ear, "shoulder": view.shoulder, "upperArm": view.upperArm, "earDown": view.earDown,
                                                 "shoulderDown": view.shoulderDown, "now": cue.now?.rawValue ?? NSNull(), "off": numbers]
                    if let own = seatJudge?.own { (fields["tallest"], fields["neck"]) = (own.tallest, own.neck) }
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
            // Also when its picture has stopped coming.
            let unseen = cueReady && showsPostureCue && canJudgeSeat && currentActivity == .lesson && Self.nowMs - judgedMs > Self.unseenAfterMs
            if seatUnseen != unseen {
                seatUnseen = unseen
                recorder?.note("seatUnseen", ["unseen": unseen])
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
