import SwiftUI

/// Both halves to scale, as the tutor shows them on the Mac and in the headset: each key labelled for the current
/// layer, held keys green, the instruction's target orange (dim before it is due), and a second set blue.
public struct KeyboardPictureView: View {
    let drawing: KeyboardDrawing
    let screen: TutorScreen

    public init(drawing: KeyboardDrawing, screen: TutorScreen) {
        self.drawing = drawing
        self.screen = screen
    }

    private static var keyColor: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color.white.opacity(0.12)
        #endif
    }

    /// The key's narrower side.
    private static func width(_ key: KeyboardDrawing.DrawnKey) -> Double {
        zip(key.points, key.points.dropFirst() + key.points.prefix(1)).map { hypot($0[0] - $1[0], $0[1] - $1[1]) }.min() ?? 0
    }

    /// A key's label, as large as fits: a letter fills the key, and a word most of its width. What holding the key does goes on a
    /// second line, smaller.
    private func draw(_ label: String, at center: CGPoint, width: Double, onLit: Bool, context: inout GraphicsContext) {
        let lines = label.components(separatedBy: " / ")
        for (i, line) in lines.enumerated() {
            // Words share one size, set by "Shift" and "Enter"; small marks such as a comma are drawn larger.
            let mark = line.count == 1 && ",.;'`-".contains(line)
            let size = width * (line.count > 1 ? min(0.33, 1.5 / Double(line.count)) : mark ? 0.85 : 0.6) * (i == 0 ? 1 : 0.85)
            let y = center.y + (Double(i) - Double(lines.count - 1) / 2) * width * 0.4
            context.draw(Text(line).font(.system(size: size, weight: .bold, design: .rounded)).foregroundStyle(onLit ? .black : i == 0 ? .primary : .secondary),
                         at: CGPoint(x: center.x, y: y))
        }
    }

    public var body: some View {
        Canvas { context, size in
            let points = drawing.keys.flatMap(\.points) + drawing.balls.flatMap { ball in
                [[ball.center[0] - ball.radius, ball.center[1] - ball.radius], [ball.center[0] + ball.radius, ball.center[1] + ball.radius]]
            }
            let minX = points.map { $0[0] }.min() ?? 0, maxX = points.map { $0[0] }.max() ?? 1
            let minY = points.map { $0[1] }.min() ?? 0, maxY = points.map { $0[1] }.max() ?? 1
            let scale = min(size.width / (maxX - minX), size.height / (maxY - minY)) * 0.96
            let offsetX = (size.width - (maxX - minX) * scale) / 2, offsetY = (size.height - (maxY - minY) * scale) / 2
            // y grows toward the number row, which is up on screen.
            func at(_ p: [Double]) -> CGPoint { CGPoint(x: offsetX + (p[0] - minX) * scale, y: offsetY + (maxY - p[1]) * scale) }

            for ball in drawing.balls {
                let center = at(ball.center), radius = ball.radius * scale
                context.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                               with: .color(.secondary), lineWidth: 1.5)
            }
            let targets = Set(screen.targets), dim = Set(screen.dimTargets), others = Set(screen.otherTargets), pressed = Set(screen.pressed)
            for key in drawing.keys {
                var outline = Path()
                outline.addLines(key.points.map(at))
                outline.closeSubpath()
                let lit = screen.targetColors?[key.id].map { rgb in
                    Color(red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
                } ?? .orange
                let fill: Color = key.id == screen.wrongKey ? .red : targets.contains(key.id) ? lit : dim.contains(key.id) ? .orange.opacity(0.3)
                    : others.contains(key.id) ? .blue : pressed.contains(key.id) ? .green : Self.keyColor
                context.fill(outline, with: .color(fill))
                context.stroke(outline, with: .color(targets.contains(key.id) ? lit : .secondary), lineWidth: targets.contains(key.id) ? 3 : 1)
                if screen.bumps?.contains(key.id) == true {
                    // Where the key's own bump is: a short bar near its lower edge.
                    let width = Self.width(key) * scale, center = at(key.center)
                    let bar = CGRect(x: center.x - width * 0.17, y: center.y + width * 0.33, width: width * 0.34, height: max(2, width * 0.07))
                    context.fill(Path(roundedRect: bar, cornerRadius: bar.height / 2), with: .color(targets.contains(key.id) ? .black : .primary))
                }
                if let label = screen.labels[key.id] {
                    draw(label, at: at(key.center), width: Self.width(key) * scale, onLit: targets.contains(key.id), context: &context)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            Text(screen.layer).font(.headline).padding(6)
        }
    }
}

/// The tutor's panel in the headset: the instruction in a band of its own, the drawing below it, and the controls in
/// a band at the bottom. Only the window's size sets the drawing's size: a longer instruction shrinks its own text,
/// and nothing that changes during a test moves the drawing.
public struct TutorPanel<Controls: View>: View {
    let drawing: KeyboardDrawing
    let screen: TutorScreen
    let controls: Controls
    /// Where the drawing is laid out, for the test that it never moves.
    var drawingFrame: ((CGRect) -> Void)?

    public static var instructionHeight: CGFloat { 150 }
    public static var controlsHeight: CGFloat { 100 }

    public init(drawing: KeyboardDrawing, screen: TutorScreen, @ViewBuilder controls: () -> Controls) {
        self.drawing = drawing
        self.screen = screen
        self.controls = controls()
    }

    init(drawing: KeyboardDrawing, screen: TutorScreen, controls: Controls, drawingFrame: @escaping (CGRect) -> Void) {
        self.drawing = drawing
        self.screen = screen
        self.controls = controls
        self.drawingFrame = drawingFrame
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                if let prompt = screen.prompt {
                    PromptView(pieces: prompt, size: 72).frame(maxWidth: .infinity)
                }
                Text(screen.typing?.warning ?? (screen.instruction.isEmpty ? "Start a lesson or a test when you are ready." : screen.instruction))
                    .font(screen.prompt != nil ? .title2 : screen.typing == nil ? .largeTitle : screen.typing?.warning == nil ? .title3 : .title2.bold()).lineLimit(screen.typing == nil && screen.prompt == nil ? 3 : 1).minimumScaleFactor(0.4)
                    .foregroundStyle(screen.wrongKey != nil ? AnyShapeStyle(.red) : screen.typing?.warning == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.orange))
                if let line = screen.typing { TypingLineView(line: line) }
                Label("Practice mode: keys go only to the tutor", systemImage: "lock.fill")
                    .foregroundStyle(.orange).lineLimit(1).opacity(screen.keysHeld ? 1 : 0)
            }
            .frame(maxWidth: .infinity, minHeight: Self.instructionHeight, maxHeight: Self.instructionHeight, alignment: .topLeading)
            KeyboardPictureView(drawing: drawing, screen: screen)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { drawingFrame?($0) }
            controls
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: Self.controlsHeight, maxHeight: Self.controlsHeight, alignment: .leading)
        }
    }
}

/// The typing test's sentence, marked in place, with what was typed under each wrong letter.
public struct TypingLineView: View {
    let line: TypingTest.Line

    public init(line: TypingTest.Line) { self.line = line }

    static func text(_ pieces: [TypingTest.Piece]) -> Text {
        pieces.reduce(Text(verbatim: "")) { Text("\($0)\(text($1))") }
    }

    private static func text(_ piece: TypingTest.Piece) -> Text {
        switch piece.state {
        case .done: Text(piece.text).foregroundStyle(.secondary)
        case .wrong: Text(piece.text).foregroundStyle(.red).underline()
        case .skipped: Text(piece.text).foregroundStyle(.red)
        case .next: Text(piece.text).foregroundStyle(.orange).bold().underline()
        case .rest: Text(piece.text)
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Self.text(line.pieces)
            Text(verbatim: line.below).foregroundStyle(.red)
        }
        .font(.title.monospaced()).lineLimit(1).minimumScaleFactor(0.5)
    }
}

/// The key or word a lesson asks for, large, with the letters done, due and wrong marked.
public struct PromptView: View {
    let pieces: [TypingTest.Piece]
    let size: CGFloat

    public init(pieces: [TypingTest.Piece], size: CGFloat) {
        self.pieces = pieces
        self.size = size
    }

    public var body: some View {
        TypingLineView.text(pieces).font(.system(size: size, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.4)
    }
}
