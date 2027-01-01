import KeyFitKit
import Testing

struct BallFlicksTests {
    /// Breaks when a resting thumb counts, a crooked or backward flick is lost, or the last one never ends.
    @Test func everyFlickCountsAndRestsDoNot() {
        var run = BallFlicks(), ms = 0.0
        func roll(_ x: Int, _ y: Int) {
            for _ in 0 ..< 3 { ms += 50; run.moved(x: x, y: y, ms: ms) }
            ms += 600
            run.settle(ms: ms)
        }
        #expect(run.asked == .up)
        roll(3, 4)
        #expect(run.flicks.isEmpty)
        for _ in 0 ..< BallFlicks.each { roll(60, -80) }
        #expect(run.asked == .down && run.flicks.count == BallFlicks.each && run.flicks[0].x == 180 && run.flicks[0].y == -240)
        roll(80, 5)
        for _ in 1 ..< BallFlicks.each { roll(-20, 90) }
        #expect(run.asked == nil && run.share == 1 && run.flicks.map(\.asked.rawValue).filter { $0 == "down" }.count == BallFlicks.each)
        roll(60, 60)
        #expect(run.flicks.count == 2 * BallFlicks.each)
    }
}
