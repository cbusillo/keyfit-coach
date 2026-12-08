@testable import KeyFitKit
import Testing

/// Breaks when a firmware line is misread, which would put a press on the wrong key or at the wrong time.
@Test func everyFirmwareLineReadsBack() {
    #expect(KeyboardLine("KEY 13 0 1 482113") == .key(row: 13, col: 0, pressed: true, boardMs: 482_113))
    #expect(KeyboardLine("KEY 13 0 0 482190") == .key(row: 13, col: 0, pressed: false, boardMs: 482_190))
    #expect(KeyboardLine("LAYER 3 8 1000") == .layer(highest: 3, mask: 8, boardMs: 1000))
    #expect(KeyboardLine("MOVE R -4 7 2050") == .move(side: .right, x: -4, y: 7, boardMs: 2050))
    #expect(KeyboardLine("SCROLL -1 0 2100") == .scroll(vertical: -1, horizontal: 0, boardMs: 2100))
    #expect(KeyboardLine("SPEED 125%") == .speed(percent: 125))
    #expect(KeyboardLine("TICK 4294967295") == .tick(boardMs: 4_294_967_295))
    #expect(KeyboardLine("KEY 13 0") == nil)
    #expect(KeyboardLine("hello from QMK") == nil)
}

/// Breaks when a late line drags the offset, when the board restarting keeps its old clock, or when an estimate is
/// published from too few lines.
@Test func boardClockTrustsTheSoonestLineAndForgetsARestart() {
    var clock = BoardClock()
    // Board time 0 is Mac time 10,000; lines arrive 1 to 9 ms late.
    for (board, late) in [(0.0, 3.0), (1000, 1), (2000, 9), (3000, 2), (4000, 3)] {
        clock.add(boardMs: board, macMs: 10_000 + board + late)
    }
    #expect(clock.estimate == BoardClock.Estimate(offsetMs: 10_001, errorMs: 2))
    #expect(clock.macMs(fromBoard: 5000) == 15_001)

    // Plugged back in: its clock starts near zero, and the old samples must not count.
    for board in [10.0, 1010, 2010, 3010] {
        clock.add(boardMs: board, macMs: 50_000 + board + 1)
    }
    #expect(clock.estimate == nil)
    clock.add(boardMs: 4010, macMs: 54_011)
    #expect(clock.estimate?.offsetMs == 50_001)
}

/// Breaks when the keyboard's practice-mode line stops being read, and with it the session's record of when keys
/// stopped and started reaching the computer.
@Test func thePracticeLineSaysTheModeAndTheBoardTime() {
    #expect(KeyboardLine("PRACTICE 1 4500") == .practice(on: true, boardMs: 4500))
    #expect(KeyboardLine("PRACTICE 0 6100")?.boardMs == 6100)
    #expect(KeyboardLine("PRACTICE 1") == nil)
}
