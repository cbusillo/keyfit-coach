import AVFoundation
import KeyFitKit
import Observation
import QuartzCore
import os
import simd

/// Runs the check against a leaned sheet (SlopeCheck in KeyFitKit) wholly in the headset: it shows and says each step, watches the hands and
/// keeps the holds here, so the Mac may come and go. Started with the launch argument `-slopecheck`;
/// the KeyFit window is empty meanwhile, so nothing is over the desk.
@MainActor @Observable
final class SlopeCheckRunner {
    /// nil until Start is pinched.
    private(set) var check: SlopeCheck?
    /// The panel stands here in the room; nil until the head has been found.
    private(set) var place: simd_float4x4?
    private(set) var said: [String] = []
    @ObservationIgnored private let voice = AVSpeechSynthesizer()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var recording: [String: [Moment]] = [:]
    @ObservationIgnored private let inbox: HandInbox
    @ObservationIgnored let finished: () -> Void

    struct Moment: Codable {
        var ms: Double
        var points: [[Double]]
        var forearm: [[Double]]
    }

    private struct Record: Codable {
        var holds: [SlopeCheck.Hold]
        var results: [SlopeCheck.Result]
        var finished: Bool
        var said: [String]
        var hands: [String: [Moment]]
    }

    init(inbox: HandInbox, finished: @escaping () -> Void) {
        (self.inbox, self.finished) = (inbox, finished)
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .duckOthers)
    }

    #if targetEnvironment(simulator)
    /// The pretend room's own clock, which stands still while nobody acts; and it is quiet, since it runs on somebody's desk.
    private static var nowMs: Double { PretendRoom.ms }
    @ObservationIgnored private var speaksUntil = 0.0
    private var speaking: Bool { PretendRoom.ms < speaksUntil }
    #else
    private static var nowMs: Double { Date().timeIntervalSince1970 * 1000 }
    private var speaking: Bool { voice.isSpeaking }
    #endif

    func start() {
        voice.stopSpeaking(at: .immediate)
        inbox.empty()
        check = SlopeCheck(last: UserDefaults.standard.object(forKey: Self.lastSlope) as? Double)
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.look()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private func look() {
        guard check != nil else { return }
        for (side, moments) in inbox.take() {
            for moment in moments {
                if let look = SlopeCheck.Look(ms: moment.ms, points: moment.points) { check?.add(side, look) }
            }
            recording[side.rawValue, default: []] += moments
        }
        obey(check?.tick(ms: Self.nowMs, speaking: speaking) ?? [])
    }

    private static let lastSlope = "lastSlope"

    func press(_ key: String) { check?.press(key) }

    func change() { obey(check?.change(ms: Self.nowMs) ?? []) }

    func enter() {
        obey(check?.enter(ms: Self.nowMs) ?? [])
        UserDefaults.standard.set(check?.angle, forKey: Self.lastSlope)
    }

    func next() { obey(check?.next(ms: Self.nowMs) ?? []) }

    /// Put on, or worn again: the room is new, so the panel is placed anew and where it stands is said.
    func worn() {
        place = nil
        if check == nil { say("Clear the desk in front of you. Keep the sheet, the book and the gauge beside you. Then pinch Start.") } else { obey(check?.again(ms: Self.nowMs) ?? []) }
    }

    /// In front of the head, close, and above where hands lie on a desk; it stays there.
    func stand(before head: simd_float4x4) {
        guard place == nil else { return }
        let position = simd_make_float3(head.columns.3), ahead = -simd_make_float3(head.columns.2)
        let level = simd_float3(ahead.x, 0, ahead.z)
        guard simd_length(level) > 0.2 else { return }
        let at = position + simd_normalize(level) * 0.7 + simd_float3(0, -0.12, 0)
        let back = simd_normalize(position - at), right = simd_normalize(simd_cross(simd_float3(0, 1, 0), back)), up = simd_cross(back, right)
        place = simd_float4x4(simd_float4(right, 0), simd_float4(up, 0), simd_float4(back, 0), simd_float4(at, 1))
    }

    private func obey(_ events: [SlopeCheck.Event]) {
        for event in events {
            switch event {
            case let .say(words): say(words)
            case .done: end(finished: true)
            }
        }
    }

    private func say(_ words: String) {
        said.append(words)
        #if targetEnvironment(simulator)
        speaksUntil = max(PretendRoom.ms, words == "Hold still." ? 0 : speaksUntil) + 500 + Double(words.split(separator: " ").count) * 370
        PretendRoom.heard(words)
        #else
        if words == "Hold still." || words.hasPrefix("Once more") || words.hasPrefix("Can't see") { voice.stopSpeaking(at: .immediate) }
        let line = AVSpeechUtterance(string: words)
        line.voice = AVSpeechSynthesisVoice(language: "en-US")
        voice.speak(line)
        #endif
    }

    /// Stop or Close: what was held is kept either way.
    func close() {
        if let check, check.phase != .done { end(finished: false) }
        voice.stopSpeaking(at: .immediate)
        finished()
    }

    private func end(finished: Bool) {
        task?.cancel()
        task = nil
        guard let check else { return }
        let record = Record(holds: check.holds, results: SlopeCheck.results(check.holds), finished: finished, said: said, hands: recording)
        let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)", locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? JSONEncoder().encode(record).write(to: folder.appendingPathComponent("slopecheck-\(stamp).json"), options: .atomic)
    }
}

/// Every hand seen since it was last looked at, from the hand stream's own thread.
final class HandInbox: Sendable {
    private let kept = OSAllocatedUnfairLock<[HandSides.Side: [SlopeCheckRunner.Moment]]>(initialState: [:])

    func add(_ side: HandSides.Side, _ moment: SlopeCheckRunner.Moment) {
        kept.withLock { kept in
            kept[side, default: []].append(moment)
            // Nobody is looking: only the last moments are of use.
            if kept[side]!.count > 600 { kept[side]!.removeFirst(300) }
        }
    }

    func take() -> [HandSides.Side: [SlopeCheckRunner.Moment]] {
        kept.withLock { kept in
            defer { kept = [:] }
            return kept
        }
    }

    func empty() { _ = take() }
}
