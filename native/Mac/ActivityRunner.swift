import Foundation
import KeyFitKit
import SwiftUI

/// Runs whatever the person starts, always the same way: it begins when the person does, shows its result, then the next
/// step (DayPlan in KeyFitKit). On the split keyboard it begins with a tap on F, which also puts the hands on the home
/// row; a countdown ran out before the person was ready. Gets what it needs ready first (DeviceStarter.swift), and records a session
/// around it.
extension Station {
    private var activityRunning: Bool { lessonRun != nil || typingRun != nil || holdRun != nil || arrowRun != nil || finishing || wristTask != nil }

    /// keyfit://begin?activity=…; without one, whatever is next.
    func begin(_ wanted: Activity?) {
        guard !busy, activityTask == nil, let activity = wanted ?? nextStep.activity else { return }
        if stoppedEarly, canSetAside {
            // Not answered: it does not count, as the first button says.
            Task {
                await setLessonAside()
                begin(activity)
            }
            return
        }
        guard ledWatch == nil else {
            activityNote = "The light check is running. It takes about five minutes."
            return
        }
        closeLightTest()
        if thumbRun != nil { stopThumbTest() }
        lessonStep = ""
        seatStep = ""
        lessonResult = nil
        lessonBefore = nil
        typingResult = nil
        holdResult = ""
        (arrowResult, asksComfort) = ("", nil)
        wristStep = ""
        activityNote = ""
        // Someone in a headset cannot be asked to click the Mac's window, wherever they pressed Start.
        startedFromHeadset = askedFromHeadset || wearsHeadset
        currentActivity = activity
        followPictures()
        openedForActivity = []
        activityTask = Task { [weak self] in
            let posture = Task { await self?.watchPosture() }
            let pictures = Task { await self?.keepPictures() }
            let cameras = Task { await self?.bringUpCameras(for: activity) }
            await self?.carryOut(activity)
            posture.cancel()
            cameras.cancel()
            pictures.cancel()
            guard let self else { return }
            introPrompt = nil
            currentActivity = nil
            followPictures()
            // Joint positions only, and only while something uses them: what KeyFit turned on goes off again.
            for row in rows where camerasOn.contains(row.id) && !camerasShown { stop(row) }
            activityTask = nil
            refreshNextStep()
            writeStatus()
        }
        // At once, so nothing outside takes KeyFit for idle: an update once cut off a lesson that had just begun.
        writeStatus()
    }

    private func carryOut(_ activity: Activity) async {
        guard await getReady(for: activity) else { return }
        let ownsSession = recorder == nil
        startSession()
        for row in rows where row.role == .above && row.connected && row.camera?.running != true && usesPhone(activity) { turnOn(row) }
        if let side = sideCamera, side.connected, side.camera?.running != true, usesSide(activity) { turnOn(side) }
        await run(activity)
        if ownsSession, recorder != nil { stopSession() }
    }

    private func run(_ activity: Activity) async {
        if [.lesson, .shortSplit, .splitTest, .wristCheck, .arrows].contains(activity) {
            guard let home = lessonPosition("F") else {
                activityNote = "This starts with a tap on F, and KeyFit does not know where F is yet. Is the keyboard plugged in?"
                return
            }
            introPrompt = activity == .lesson ? nextLessonTitle : activity.title
            let cue = activity == .lesson ? lessonCue.map { $0 + " " } ?? "" : ""
            let ask = cue + (activity == .wristCheck ? "It keeps 4 pictures of your hands on this Mac for a day. Tap F if that is all right." : "Tap F to start.")
            activityNote = ask
            let quiet = waitsFree ? quietWaitingKeys() : nil
            defer { if let quiet { endQuiet(quiet) } }
            setTargets([home])
            // A new tap, made once the words are there and the keyboard holds its keys.
            drillTap = nil
            while drillTap?.key != home {
                // The keyboard is still the Mac's own here, so a tap of F counts only where it types nothing.
                var first: String? = waitsFree && !NSApp.isActive ? "Click KeyFit's window first." : nil
                if first == nil { first = rows.compactMap(\.asks).first }
                // Before a view that has moved: it says what to do about it.
                if first == nil, setupFix == .headOut, let row = sideCamera { first = "Tip the \(row.key.name) up: your head is out of the picture." }
                if first == nil, let row = rows.first(where: { $0.connected && $0.moved }) { first = "The \(row.key.name)'s view has moved." }
                if first == nil { first = setupFix?.words }
                let note = first.map { $0 + " " + ask } ?? ask
                if activityNote != note { activityNote = note }
                try? await Task.sleep(for: .milliseconds(20))
                if Task.isCancelled { break }
            }
            // The one at the side is accepted once its saved position has been weighed (PostureWatch.swift).
            rows.filter { $0.role == .above }.forEach(acceptView)
            // The tap itself is not the first answer.
            while !Task.isCancelled, !pressedKeys.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
            setTargets([])
            introPrompt = nil
            activityNote = ""
            if Task.isCancelled { return }
        }
        switch activity {
        case .lesson: startLesson()
        case .shortLogi: startTypingTest(on: .logi, short: true)
        case .shortSplit: startTypingTest(on: .split, short: true)
        case .logiTest: startTypingTest(on: .logi)
        case .splitTest: startTypingTest(on: .split)
        case .wristCheck: startWristCheck()
        case .compareShift: startHoldTest("shift")
        case .compareCommand: startHoldTest("command")
        case .arrowsLogi: startArrows(on: .logi)
        case .arrows: startArrows(on: .split)
        }
        // It says in the notice why it did not start.
        if !activityRunning { activityNote = notice }
        while activityRunning { try? await Task.sleep(for: .milliseconds(200)) }
    }

    /// keyfit://halt: stops whatever runs.
    func halt() {
        stopFlicks()
        if introPrompt != nil || preparing { activityTask?.cancel() }
        stopLesson()
        stopTypingTest()
        stopHoldTest()
        stopArrows()
        stopWristCheck()
        seatTask?.cancel()
        if thumbRun != nil { stopThumbTest() }
        if activityTask == nil { stopSession() }
    }

    private var nextLessonTitle: String {
        Lessons.level(lessonStages, progress: loadLessonProgress()).map { "\($0.name) lesson" } ?? Activity.lesson.title
    }

    func refreshNextStep() {
        guard !busy, activityTask == nil, !lessonStages.isEmpty else { return }
        let calendar = Calendar.current, now = Date()
        func daysAgo(_ date: Date) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        }
        let stages = lessonStages, progress = loadLessonProgress()
        let logi = typingTestDays(.logi).map(daysAgo), split = typingTestDays(.split).map(daysAgo)
        var day = DayPlan.Day(
            nowMs: now.timeIntervalSince1970 * 1000,
            lessonEndsMs: (loadLessonRecord().finishedMs ?? []).filter { daysAgo(Date(timeIntervalSince1970: $0 / 1000)) == 0 },
            logiDays: Set(logi).count, sinceLogi: logi.min(),
            level: [.allShown, .sentences].contains(Lessons.course(stages, progress: progress, speeds: lessonSpeeds)) ? "Sentences" : Lessons.level(stages, progress: progress)?.name,
            lettersTaught: [.allShown, .sentences].contains(Lessons.course(stages, progress: progress, speeds: lessonSpeeds)), sinceSplit: split.min()
        )
        // The stage after the home and top rows' words is open once those are learned.
        day.shortReady = Lessons.openStages(stages, progress: progress) > 4
        day.sinceShortLogi = shortTestDays(.logi).map(daysAgo).min()
        day.sinceShortSplit = shortTestDays(.split).map(daysAgo).min()
        let next = DayPlan.next(day)
        if next != nextStep { nextStep = next }
    }
}

/// The tutor in the Mac's window: the same panel the headset shows, so nothing moves between a lesson and its result there either.
struct ActivityView: View {
    let station: Station

    var body: some View {
        if let setup = station.seatSetup {
            SeatSetupView(setup: setup, stop: { station.halt() }, confirm: { station.seatGuide?.confirm() }, skip: { station.seatGuide?.skip() })
                .frame(height: TutorPanel<EmptyView>.instructionHeight + 410 + TutorPanel<EmptyView>.controlsHeight + 32)
        } else if let drawing = station.drawing {
            TutorPanel(drawing: drawing, screen: station.screen) {
                NextStepBar(screen: station.screen, begin: { station.begin($0) }, stop: { station.halt() },
                            setAside: station.canSetAside ? { Task { await station.setLessonAside() } } : nil,
                            count: station.canSetAside && station.stoppedEarly ? { station.stoppedEarly = false } : nil,
                            comfort: station.asksComfort == nil ? nil : { station.answerComfort($0) },
                            position: station.sideCamera == nil ? nil : { station.showSeat() })
            }
            .frame(height: TutorPanel<EmptyView>.instructionHeight + 410 + TutorPanel<EmptyView>.controlsHeight + 32)
        } else {
            Text("No keyboard drawing: set the firmware folder with keyfit://settings?firmware=<keyfit-coach checkout>.").foregroundStyle(.secondary)
        }
    }
}
