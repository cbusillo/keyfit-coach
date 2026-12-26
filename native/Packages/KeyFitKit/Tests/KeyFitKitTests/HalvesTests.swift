import Foundation
@testable import KeyFitKit
import Testing

struct HalvesTests {
    /// The firmware's answer: this half, the other, and what they hold.
    private func reply(side: UInt8 = 0, answers: UInt8 = 1, builds: (UInt32, UInt32) = (7, 7), keymaps: (UInt32, UInt32) = (9, 9), toCopy: UInt16 = 0, sameSpeeds: UInt8 = 1) -> [UInt8] {
        func bytes(_ value: UInt32) -> [UInt8] { (0 ..< 4).map { UInt8(value >> (24 - 8 * UInt32($0)) & 0xFF) } }
        return [0x65, side, answers] + bytes(builds.0) + bytes(builds.1) + bytes(keymaps.0) + bytes(keymaps.1)
            + [0x01, 0x2C, 0x00, 0x28, 1, UInt8(toCopy >> 8), UInt8(toCopy & 0xFF), sameSpeeds] + [UInt8](repeating: 0, count: 5)
    }

    /// Breaks when a number is read from the wrong place in the answer.
    @Test func theAnswerIsRead() throws {
        let halves = try #require(Halves(reply(side: 1, builds: (0x0102_0304, 5), toCopy: 300)))
        #expect(halves.side == .left && halves.otherAnswers && halves.build == 0x0102_0304 && halves.otherBuild == 5)
        #expect(halves.pointerPercent == 300 && halves.scrollPercent == 40 && halves.leftBallScrolls && halves.toCopy == 300)
        #expect(Halves([0xFF]) == nil)
    }

    /// Breaks when a half that is behind goes unsaid, or one that is not is called so.
    @Test func aHalfThatIsBehindIsNamed() throws {
        func problem(_ bytes: [UInt8]) throws -> String? { try #require(Halves(bytes)).problem(wanted: 7) }
        #expect(try problem(reply()) == nil)
        #expect(try problem(reply(builds: (7, 6)))?.contains("left") == true)
        #expect(try problem(reply(builds: (6, 7)))?.contains("right") == true)
        // Firmware too old to answer is behind too.
        #expect(try problem(reply(answers: 0, builds: (7, 7)))?.contains("left") == true)
        // Without the files to go by, a difference is still said, and silence is not called a match.
        #expect(try #require(Halves(reply(keymaps: (9, 8)))).problem(wanted: nil)?.contains("layouts") == true)
        #expect(try #require(Halves(reply(answers: 0))).problem(wanted: nil) != nil)
        #expect(try problem(reply(keymaps: (9, 8)))?.contains("layouts") == true)
        #expect(try problem(reply(sameSpeeds: 0))?.contains("speeds") == true)
    }

    /// Breaks when a speed the firmware would refuse is sent, or a click does not show at once.
    @Test func speedsStayInRange() throws {
        var halves = try #require(Halves(reply()))
        halves.take(.init(pointer: 9999, scroll: 0, leftBallScrolls: false))
        #expect(halves.pointerPercent == 800 && halves.scrollPercent == 10 && !halves.leftBallScrolls)
    }

    #if os(macOS)
    /// Breaks when the app and `flash.sh` disagree about which build a source folder makes: every half would look behind.
    @Test func theAppAndTheScriptAgreeOnTheBuild() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../..").standardizedFileURL
        let script = Process(), out = Pipe()
        script.executableURL = URL(fileURLWithPath: "/bin/bash")
        script.arguments = [root.appendingPathComponent("firmware/flash.sh").path, "left", "--print-build"]
        script.standardOutput = out
        try script.run()
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        script.waitUntilExit()
        #expect(said == FirmwareBuild.name(try FirmwareBuild.of(root.appendingPathComponent("firmware/thumbfit"))))
    }
    #endif
}
