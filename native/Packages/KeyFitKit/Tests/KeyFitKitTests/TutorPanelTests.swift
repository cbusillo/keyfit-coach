#if os(macOS)
import AppKit
import Foundation
@testable import KeyFitKit
import SwiftUI
import Testing

/// Breaks when something that changes during a test (the instruction, the layer's labels, practice mode, the notes
/// under the drawing) resizes or moves the keyboard drawing in the headset's window.
@MainActor struct TutorPanelTests {
    @Test func theDrawingKeepsItsFrameWhateverTheTestShows() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../..").standardizedFileURL
        let wiring = try JSONDecoder().decode(KeyboardWiring.self, from: Data(contentsOf: root.appendingPathComponent("firmware/matrix.json")))
        let halves = try ["left", "right"].map {
            try JSONDecoder().decode(KeyOutlines.self, from: Data(contentsOf: root.appendingPathComponent("layout/keys-\($0).json")))
        }
        let drawing = try KeyboardDrawing(halves: halves, wiring: wiring)
        let done = ThumbTest.summary(of: [], all: []) + String(repeating: " Fastest right 110° key (468 ms), slowest left 160° key (802 ms).", count: 3)
        let cases: [(TutorScreen, String)] = [
            (.blank, ""),
            (screen("Press it now.", layer: "Base", keysHeld: true), "Type a little with both hands to place the keyboard."),
            (screen("Rest your right thumb on the ball, and nudge it to start.  (3 of 48)", layer: "Nav", labels: "Shift / Symbols"), ""),
            (screen(done, layer: "Symbols and numbers", labels: "#1 468 ms"), String(repeating: "Left half placed from 12 presses, 7 mm. ", count: 4)),
        ]
        var passage = screen("R looked like your middle finger; it's meant for your index.", layer: "Base", keysHeld: true)
        passage.passage = PassageTest.Line(done: "We decided to rent bicycles ", next: "a", rest: "nd ride along ", following: "the coast road. The first hill was steep, ")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        var frames: [CGRect] = []
        for (shown, note) in cases + [(passage, "")] {
            var latest: CGRect?
            let panel = TutorPanel(drawing: drawing, screen: shown, controls: HStack { Button("Stop") {}; Text(note) }) { latest = $0 }
            window.contentView = NSHostingView(rootView: panel.padding(32))
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            frames.append(try #require(latest))
        }
        #expect(frames[0].height > 200)
        #expect(frames.allSatisfy { $0 == frames[0] }, "\(frames)")
    }

    private func screen(_ instruction: String, layer: String, labels: String = "", keysHeld: Bool = false) -> TutorScreen {
        TutorScreen(instruction: instruction, layer: layer, targets: ["13,1"], dimTargets: [], otherTargets: [], pressed: ["13,1"],
                    labels: labels.isEmpty ? [:] : ["13,1": labels, "6,0": labels], running: true, keysHeld: keysHeld)
    }
}
#endif
