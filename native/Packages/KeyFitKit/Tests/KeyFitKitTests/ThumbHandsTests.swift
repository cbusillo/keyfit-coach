@testable import KeyFitKit
import Testing

struct ThumbHandsTests {
    /// A flat hand: wrist at the origin, index bone along +x, thumb bones along +y (spread 90°, no bends).
    static func hand(shift: [Double] = [0, 0, 0], tipShift: [Double] = [0, 0, 0]) -> [[Double]] {
        var points = Array(repeating: [0.08, 0, 0], count: 21)
        points[0] = [0, 0, 0]
        points[1] = [0.01, 0, 0]
        points[2] = [0.01, 0.03, 0]
        points[3] = [0.01, 0.06, 0]
        points[4] = [0.01, 0.08, 0]
        points[5] = [0.09, 0, 0]
        points[4] = zip(points[4], tipShift).map(+)
        return points.map { zip($0, shift).map(+) }
    }

    @Test func measuresTheThumbAtThePressAndTheTravelFromGo() {
        let go = ThumbHands.Frame(macMs: 0, points: Self.hand(), guessed: [])
        let press = ThumbHands.Frame(macMs: 500, points: Self.hand(shift: [0, 0, 0.01], tipShift: [0, 0, 0.02]), guessed: [3, 4, 12])
        let measure = ThumbHands.measure(run: "r", key: "13,0", pressMacMs: 390, atGo: go, atPress: press)
        #expect(abs(measure.spread - 90) < 0.01)
        #expect(abs(measure.base - 90) < 0.01)
        #expect(abs(measure.middle) < 0.01)
        #expect(abs(measure.wristMm - 10) < 0.01)
        #expect(abs(measure.tipMm - 30) < 0.01)
        #expect(measure.guessed == 2)
    }

    @Test func takesTheFrameTheHeadsetShowsAfterItsLag() {
        let frames = [0.0, 100, 200].map { ThumbHands.Frame(macMs: $0, points: [], guessed: []) }
        #expect(ThumbHands.frame(in: frames, at: 0)?.macMs == 100)
        #expect(ThumbHands.frame(in: frames, at: 200) == nil)
    }

    @Test func summarisesEachKeyAndCountsAPressOnce() {
        func measure(_ value: Double, key: String = "13,0", press: Double) -> ThumbHands.Measure {
            .init(run: "r", key: key, pressMacMs: press, spread: value, base: value, middle: value, last: value,
                  wristMm: value, tipMm: 0, fingersMm: 0, guessed: 0)
        }
        let measures = [measure(10, press: 1), measure(30, press: 2), measure(20, press: 3), measure(20, press: 3), measure(50, key: "13,1", press: 4)]
        let summaries = ThumbHands.summaries(ThumbHands.unique(measures))
        let key = try! #require(summaries["13,0"])
        #expect(key.trials == 3)
        #expect(key.spread == 20 && key.base == 20 && key.wristMm == 20)
        #expect(key.middle == 15 ... 25)
        #expect(summaries["13,1"]?.trials == 1)
    }

    @Test func readsBothHandsOfARecordedSession() {
        let session: [[String: Any]] = [
            ["kind": "thumbTrial", "run": "r", "goMacMs": 0.0, "pressMacMs": 400.0, "target": ["side": "left", "key": "6,0", "angle": 40]],
            ["kind": "thumbStart"],
        ]
        func line(_ macMs: Double) -> [String: Any] {
            ["kind": "frame", "macMs": macMs, "hands": [
                ["side": "right", "world": Self.hand(shift: [1, 0, 0])],
                ["side": "left", "world": Self.hand(), "inferred": [4]],
            ]]
        }
        let measures = ThumbHands.measures(sessionLines: session, headset: [line(110), line(510)])
        #expect(measures.count == 1)
        #expect(measures.first?.key == "6,0" && measures.first?.wristMm == 0 && measures.first?.guessed == 1)
    }
}
