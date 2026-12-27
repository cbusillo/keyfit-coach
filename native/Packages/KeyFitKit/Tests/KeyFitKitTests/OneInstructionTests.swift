@testable import KeyFitKit
import Testing

/// Breaks when a test of the hand tells which key to press as well as showing it, or a test of the head loses its words (docs/design.md).
@Test(arguments: Activity.allCases) func thereIsOnePlaceToLook(activity: Activity) {
    var screen = TutorScreen.blank
    (screen.running, screen.prompt, screen.instruction, screen.targets) = (true, "Cmd + c", "Hold Cmd, press c.", ["3,0"])
    let shown = screen.following(activity.tests)
    switch activity.tests {
    case .reach:
        #expect(shown.prompt == nil && shown.instruction.isEmpty && shown.targets == ["3,0"])
        #expect(screen.following(.reach, urgent: "Keys reach the Mac.").instruction == "Keys reach the Mac.")
        // Before anything is lit, and once it is over, there is something to read.
        (screen.targets, screen.instruction) = ([], "Plug in the keyboard.")
        #expect(screen.following(.reach).instruction == "Plug in the keyboard.")
        (screen.targets, screen.running) = (["3,0"], false)
        #expect(screen.following(.reach) == screen)
    case .memory: #expect(shown == screen)
    }
}
