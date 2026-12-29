import SwiftUI

/// Both halves to scale, as the tutor shows them on the Mac and in the headset: each key labelled for the current
/// layer, held keys green, the instruction's target orange (dim before it is due), and a second set blue.
public struct KeyboardPictureView: View {
    let drawing: KeyboardDrawing
    let screen: TutorScreen
    let onKey: ((String) -> Void)?

    /// `onKey` gets the key clicked, where the picture is there to choose from.
    public init(drawing: KeyboardDrawing, screen: TutorScreen, onKey: ((String) -> Void)? = nil) {
        self.drawing = drawing
        self.screen = screen
        self.onKey = onKey
    }

    /// Fits the drawing in a view. y grows toward the number row, which is up on screen.
    struct Placing {
        var scale, offsetX, offsetY, minX, maxY: Double

        init(_ drawing: KeyboardDrawing, in size: CGSize) {
            let points = drawing.keys.flatMap(\.points) + drawing.balls.flatMap { ball in
                [[ball.center[0] - ball.radius, ball.center[1] - ball.radius], [ball.center[0] + ball.radius, ball.center[1] + ball.radius]]
            }
            minX = points.map { $0[0] }.min() ?? 0
            maxY = points.map { $0[1] }.max() ?? 1
            let maxX = points.map { $0[0] }.max() ?? 1, minY = points.map { $0[1] }.min() ?? 0
            scale = min(size.width / (maxX - minX), size.height / (maxY - minY)) * 0.96
            offsetX = (size.width - (maxX - minX) * scale) / 2
            offsetY = (size.height - (maxY - minY) * scale) / 2
        }

        func at(_ p: [Double]) -> CGPoint { CGPoint(x: offsetX + (p[0] - minX) * scale, y: offsetY + (maxY - p[1]) * scale) }

        func outline(_ key: KeyboardDrawing.DrawnKey) -> Path {
            var outline = Path()
            outline.addLines(key.points.map(at))
            outline.closeSubpath()
            return outline
        }
    }

    /// The one color on a finished lesson's screen.
    static let missedColor = Color(red: 0.95, green: 0.77, blue: 0.24)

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
    /// second line, smaller. Monospaced as every prompt is: in the plain and rounded faces I, l and 1 look alike.
    private func draw(_ label: String, at center: CGPoint, width: Double, onLit: Bool, context: inout GraphicsContext) {
        let lines = label.components(separatedBy: " / ")
        for (i, line) in lines.enumerated() {
            // Words share one size, set by "Shift" and "Enter"; small marks such as a comma are drawn larger.
            let mark = line.count == 1 && ",.;'`-".contains(line)
            let size = width * (line.count > 1 ? min(0.33, 1.4 / Double(line.count)) : mark ? 0.85 : 0.6) * (i == 0 ? 1 : 0.85)
            let y = center.y + (Double(i) - Double(lines.count - 1) / 2) * width * 0.4
            context.draw(Text(line).font(.system(size: size, weight: .bold, design: .monospaced)).foregroundStyle(onLit ? .black : i == 0 ? .primary : .secondary),
                         at: CGPoint(x: center.x, y: y))
        }
    }

    public var body: some View {
        Canvas { context, size in
            let placing = Placing(drawing, in: size), scale = placing.scale, at = placing.at

            for ball in drawing.balls {
                let center = at(ball.center), radius = ball.radius * scale
                context.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                               with: .color(.secondary), lineWidth: 1.5)
            }
            let missed = Set(screen.running ? [] : screen.result?.missedMost ?? [])
            let targets = Set(screen.targets).union(missed), dim = Set(screen.dimTargets), others = Set(screen.otherTargets), pressed = Set(screen.pressed)
            for key in drawing.keys {
                let outline = placing.outline(key)
                let lit = screen.targetColors?[key.id].map { rgb in
                    Color(red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
                } ?? (missed.contains(key.id) ? Self.missedColor : .orange)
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
        .overlay {
            if let onKey {
                GeometryReader { area in
                    Color.clear.contentShape(Rectangle()).onTapGesture { point in
                        let placing = Placing(drawing, in: area.size)
                        if let key = drawing.keys.first(where: { placing.outline($0).contains(point) }) { onKey(key.id) }
                    }
                }
            }
        }
        .overlay(alignment: .topLeading) {
            // Only while a layer key is held: the letters need no name.
            if !screen.layer.isEmpty { Text(screen.layer).font(.headline).padding(6) }
        }
        .overlay(alignment: .bottomLeading) {
            if !screen.running, let result = screen.result {
                VStack(alignment: .leading, spacing: 4) {
                    if !result.missedMost.isEmpty {
                        HStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 3).fill(Self.missedColor).frame(width: 15, height: 15)
                            Text("Missed most")
                        }
                    }
                    if let wrong = result.wrongFinger { Text(verbatim: wrong) }
                }
                .font(.system(size: 16)).padding(6)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !screen.running, let result = screen.result {
                VStack(alignment: .trailing, spacing: 4) {
                    if let new = result.newLine { Text(verbatim: new) }
                    if let over = result.headOver {
                        Text("Head over shoulder \(Int((over * 100).rounded()))%" + (result.headOverBefore.map { ", was \(Int(($0 * 100).rounded()))%" } ?? ""))
                    }
                    if result.postureUnseen == true { Text("Posture wasn't seen") }
                    if result.hidEar == true { Text("Hair was over your ear") }
                    if let position = result.position { Text(verbatim: position) }
                    if let times = result.lookedDown { Text("Looked down \(times) time\(times == 1 ? "" : "s")") }
                }
                .font(.system(size: 16)).padding(6)
            }
        }
    }
}

/// The tutor's panel, on the Mac and in the headset: the instruction in a band of its own, the drawing below it, and the controls in
/// a band at the bottom. Only the window's size sets the drawing's size: a longer instruction shrinks its own text,
/// and nothing that changes during a test moves the drawing.
public struct TutorPanel<Controls: View>: View {
    let drawing: KeyboardDrawing
    let screen: TutorScreen
    let controls: Controls
    /// Where the drawing is laid out, for the test that it never moves.
    var drawingFrame: ((CGRect) -> Void)?

    public static var instructionHeight: CGFloat { 150 }
    public static var controlsHeight: CGFloat {
        #if os(macOS)
        52
        #else
        100
        #endif
    }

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
            InstructionView(screen: screen)
            .frame(maxWidth: .infinity, minHeight: Self.instructionHeight, maxHeight: Self.instructionHeight, alignment: .topLeading)
            Group {
                if let board = screen.board { ArrowBoardView(board: board) } else if let wrists = screen.wrists { WristPictureView(picture: wrists) } else { KeyboardPictureView(drawing: drawing, screen: screen) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { drawingFrame?($0) }
            controls
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: Self.controlsHeight, maxHeight: Self.controlsHeight, alignment: .leading)
        }
    }
}

/// A dot, and the ring to bring it to. Nothing else, so there is one place to look.
struct ArrowBoardView: View {
    let board: ArrowLearning.Board

    var body: some View {
        Canvas { context, size in
            let across = ArrowLearning.Board.across, down = ArrowLearning.Board.down, side = min(size.width / Double(across), size.height / Double(down))
            let left = (size.width - side * Double(across)) / 2, top = (size.height - side * Double(down)) / 2
            func box(_ at: ArrowLearning.Board.Square, _ share: Double) -> CGRect {
                CGRect(x: left + (Double(at.x) + (1 - share) / 2) * side, y: top + (Double(at.y) + (1 - share) / 2) * side, width: side * share, height: side * share)
            }
            for x in 0 ..< across { for y in 0 ..< down { context.stroke(Path(roundedRect: box(.init(x: x, y: y), 0.92), cornerRadius: side * 0.12), with: .color(.secondary.opacity(0.35)), lineWidth: 1) } }
            context.stroke(Path(ellipseIn: box(board.ring, 0.66)), with: .color(.orange), lineWidth: side * 0.09)
            context.fill(Path(ellipseIn: box(board.dot, 0.42)), with: .color(.primary))
        }
        .accessibilityElement().accessibilityLabel("Move the dot to the ring")
    }
}

/// What to do now, in words: the letter or sentence to type, large, and one line about it.
public struct InstructionView: View {
    let screen: TutorScreen

    public init(screen: TutorScreen) { self.screen = screen }

    private var font: Font {
        if screen.prompt != nil { return .title2 }
        if let typing = screen.typing { return typing.warning == nil ? .title3 : .title2.bold() }
        return .title
    }

    private var color: Color? { screen.wrongKey != nil ? .red : screen.typing?.warning != nil ? .orange : nil }

    public var body: some View {
        if let result = screen.result, !screen.running { ResultView(result: result) } else { words }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let prompt = screen.prompt {
                PromptView(prompt: prompt, typed: screen.promptTyped, wrong: screen.promptWrong).frame(maxWidth: .infinity)
            }
            Text(screen.typing?.warning ?? screen.instruction)
                .font(font).foregroundStyle(color.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary))
                .lineLimit(screen.typing == nil && screen.prompt == nil ? 4 : 1).minimumScaleFactor(0.4)
                .frame(maxWidth: .infinity, alignment: screen.prompt == nil ? .leading : .center)
            if let line = screen.typing { TypingLineView(line: line) }
            Text("Hold Esc to stop").foregroundStyle(.secondary).lineLimit(1).opacity(screen.keysHeld ? 1 : 0)
        }
        // In the gap under the words, so it takes no room from them and nothing moves when it comes or goes.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .topTrailing) {
            if screen.seatUnseen == true { SeatFigure.unseen(chair: screen.chair ?? 0) } else if let leaning = screen.leaning { SeatFigure(fix: leaning ? screen.seat : nil, chair: screen.chair ?? 0) }
        }
        .overlay(alignment: .bottom) {
            if let progress = screen.progress { ProgressLine(share: progress).offset(y: 6) }
        }
    }
}

/// Someone sitting well at a desk, seen from the side: all grey, or with the one part to move in orange and an arrow for the way. It shows what to do,
/// never what is wrong: a figure tipped forward was taken for "sit forward". And only that part: with the whole figure orange, an arrow at the head was
/// taken for the forearms (December 27). Always in the same place, to be caught without reading.
public struct SeatFigure: View {
    let fix: SeatFix?
    /// How far the chair's back leans, in degrees. The person sits tall in front of it: matching an upright chair would mean leaning into theirs.
    var chair = 0.0

    /// Faded, with an eye crossed out: grey alone is someone sitting well.
    static func unseen(chair: Double) -> some View {
        SeatFigure(fix: nil, chair: chair).opacity(0.3).overlay { Image(systemName: "eye.slash.fill").font(.system(size: 30, weight: .bold)).foregroundStyle(.secondary) }
    }

    public init(fix: SeatFix?, chair: Double = 0) {
        self.fix = fix
        self.chair = chair
    }

    public var body: some View {
        Canvas { context, size in
            let u = size.height / 10, grey = Color.secondary.opacity(0.45)
            func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: u * x, y: u * y) }
            func arrow(_ from: CGPoint, _ to: CGPoint) {
                let along = CGPoint(x: to.x - from.x, y: to.y - from.y), length = hypot(along.x, along.y), way = CGPoint(x: along.x / length, y: along.y / length), wide = u * 1.15
                let neck = CGPoint(x: to.x - way.x * u * 1.5, y: to.y - way.y * u * 1.5)
                context.stroke(Path { $0.addLines([from, neck]) }, with: .color(.orange), style: StrokeStyle(lineWidth: u * 0.95, lineCap: .butt))
                context.fill(Path { $0.addLines([to, CGPoint(x: neck.x - way.y * wide, y: neck.y + way.x * wide), CGPoint(x: neck.x + way.y * wide, y: neck.y - way.x * wide)]) }, with: .color(.orange))
            }
            if fix == .shouldersDown {
                // From the front, or an arrow down reads as the chair's.
                context.fill(Path(ellipseIn: CGRect(x: u * 3.55, y: u * 1.2, width: u * 2.9, height: u * 2.9)).union(Path(CGRect(x: u * 4.4, y: u * 3.6, width: u * 1.2, height: u * 1.8))), with: .color(grey))
                context.fill(Path { path in
                    path.move(to: p(1.2, 9.6))
                    path.addLine(to: p(1.2, 7.4))
                    path.addQuadCurve(to: p(3.2, 5.4), control: p(1.2, 5.6))
                    path.addLine(to: p(6.8, 5.4))
                    path.addQuadCurve(to: p(8.8, 7.4), control: p(8.8, 5.6))
                    path.addLine(to: p(8.8, 9.6))
                    path.closeSubpath()
                }, with: .color(.orange))
                for x in [1.75, 8.25] { arrow(p(x, 1.2), p(x, 5.1)) }
                return
            }
            // The chair, behind.
            let lean = min(35, max(0, chair)) * .pi / 180, foot = p(2.2, 9.3)
            context.stroke(Path { $0.addLines([CGPoint(x: foot.x - sin(lean) * u * 5.4, y: foot.y - cos(lean) * u * 5.4), foot, p(6.2, 9.3)]) }, with: .color(.secondary.opacity(0.35)), style: StrokeStyle(lineWidth: u * 0.45, lineCap: .round, lineJoin: .round))
            let hip = p(3.7, 7.8), shoulder = p(3.7, 4.6), head = p(3.7, 2.5), elbow = p(5.0, 6.4), hand = p(7.4, 6.3)
            func limb(_ points: [CGPoint], _ width: Double) -> Path { Path { $0.addLines(points) }.strokedPath(StrokeStyle(lineWidth: u * width, lineCap: .round, lineJoin: .round)) }
            let headShape = Path(ellipseIn: CGRect(x: head.x - u * 1.05, y: head.y - u * 1.05, width: u * 2.1, height: u * 2.1))
            let torso = limb([shoulder, hip], 1.15), thigh = limb([hip, p(6.7, 7.8)], 1.15), upper = limb([shoulder, elbow], 0.7), fore = limb([elbow, hand], 0.7)
            // Each piece once, the grey ones as one shape: see-through, they would darken where they cross.
            let parts: [(Path, [SeatFix])] = [(headShape, [.headBack]), (torso, [.sitTaller, .moveBack]), (thigh, []), (upper, [.upperArmBack]), (fore, [.forearmUp, .forearmDown])]
            let lit = parts.filter { part in fix.map(part.1.contains) == true }.map(\.0)
            context.fill(parts.filter { part in fix.map(part.1.contains) != true }.map(\.0).reduce(Path()) { $0.union($1) }, with: .color(grey))
            for shape in lit { context.fill(shape, with: .color(.orange)) }
            switch fix {
            case .headBack: arrow(p(9.4, 2.5), p(5.3, 2.5))
            case .sitTaller: arrow(p(6.6, 5.0), p(6.6, 0.9))
            case .moveBack: arrow(p(9.6, 4.6), p(5.5, 4.6))
            case .upperArmBack: arrow(p(9.6, 4.6), p(5.5, 4.6))
            case .forearmDown: arrow(p(7.4, 1.6), p(7.4, 5.6))
            case .forearmUp: arrow(p(8.6, 9.8), p(8.6, 6.0))
            case .shouldersDown, nil: break
            }
        }
        .frame(width: 84, height: 84)
        .accessibilityElement().accessibilityLabel(fix.map(Self.words) ?? "Sitting well")
    }

    static func words(_ fix: SeatFix) -> String {
        switch fix {
        case .headBack: "Head back"
        case .sitTaller: "Sit taller"
        case .shouldersDown: "Drop your shoulders"
        case .moveBack: "Move back"
        case .upperArmBack: "Elbows back"
        case .forearmDown: "Forearms down"
        case .forearmUp: "Forearms up"
        }
    }
}

/// After a lesson: speed, accuracy, and the lessons so far on the way to the old keyboard's speed.
struct ResultView: View {
    let result: Lessons.Result

    var body: some View {
        HStack(alignment: .bottom, spacing: 34) {
            if let last = result.speeds.last {
                if let wpm = last.wpm { figure("\(Int(wpm.rounded()))", "WPM", size: 92) }
                figure("\(Int((last.accuracy * 100).rounded()))%", "Accuracy", size: last.wpm == nil ? 92 : 44)
            }
            if result.speeds.contains(where: { $0.wpm != nil }) { SpeedGraph(result: result).frame(maxWidth: .infinity) } else { Spacer() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    private func figure(_ value: String, _ label: String, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: size, weight: .bold, design: .monospaced)).tracking(-size * 0.04)
            Text(label).font(.system(size: 16)).foregroundStyle(.secondary)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Speed by lesson, with the old keyboard's as the line to reach.
struct SpeedGraph: View {
    let result: Lessons.Result

    /// The first lesson of each day, by weekday, or by date once the days are more than a week apart.
    static func days(_ speeds: [Lessons.Speed], calendar: Calendar = .current) -> [(at: Int, name: String)] {
        let dates = speeds.map { Date(timeIntervalSince1970: $0.endedMs / 1000) }
        guard let first = dates.first, let last = dates.last else { return [] }
        let long = last.timeIntervalSince(first) > 6 * 86400
        return dates.indices.filter { $0 == 0 || !calendar.isDate(dates[$0], inSameDayAs: dates[$0 - 1]) }
            .map { ($0, dates[$0].formatted(long ? .dateTime.month(.abbreviated).day() : .dateTime.weekday(.abbreviated))) }
    }

    var body: some View {
        let speeds = result.speeds.filter { $0.wpm != nil }
        Canvas { context, size in
            let left = 4.0, right = size.width - (result.goal == nil ? 8 : 74), top = 14.0, bottom = size.height - 22
            let high = max(result.goal ?? 0, speeds.compactMap(\.wpm).max() ?? 0, 1) * 1.08
            // Room for the lessons still to come.
            let step = (right - left - 24) / Double(max(speeds.count + 3, 9))
            func y(_ wpm: Double) -> Double { bottom - wpm / high * (bottom - top) }
            func x(_ at: Int) -> Double { left + 14 + Double(at) * step }
            func across(_ y: Double) -> Path { Path { $0.addLines([CGPoint(x: left, y: y), CGPoint(x: right, y: y)]) } }
            context.stroke(across(bottom), with: .color(.secondary.opacity(0.5)), lineWidth: 1)
            if let goal = result.goal {
                context.stroke(across(y(goal)), with: .color(.secondary), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))
                context.draw(Text("Logi \(Int(goal.rounded()))").font(.system(size: 15)).foregroundStyle(.secondary), at: CGPoint(x: right + 8, y: y(goal)), anchor: .leading)
            }
            let points = speeds.enumerated().map { CGPoint(x: x($0.offset), y: y($0.element.wpm ?? 0)) }
            context.stroke(Path { $0.addLines(points) }, with: .color(.primary.opacity(0.55)), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            for (at, point) in points.enumerated() {
                let last = at == points.count - 1, radius = last ? 6.5 : 3.5
                context.fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)), with: .color(last ? .primary : .secondary))
            }
            var free = 0.0
            for day in Self.days(speeds) where x(day.at) >= free {
                context.draw(Text(day.name).font(.system(size: 13)).foregroundStyle(.secondary), at: CGPoint(x: x(day.at) - 4, y: bottom + 12), anchor: .leading)
                free = x(day.at) + 48
            }
        }
        .accessibilityElement().accessibilityLabel("Speed by lesson")
    }
}

/// How far a lesson has come: a thin grey line that fills, with no numbers to read.
struct ProgressLine: View {
    let share: Double

    var body: some View {
        GeometryReader { room in
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.25))
                Capsule().fill(.secondary).frame(width: room.size.width * share)
            }
        }
        .frame(height: 4)
        .accessibilityElement().accessibilityLabel("Lesson progress").accessibilityValue("\(Int(share * 100)) percent")
    }
}

/// The controls, the same everywhere: one button for the next step, or Stop while something runs, and
/// everything else in a menu.
public struct NextStepBar: View {
    let screen: TutorScreen
    let begin: (Activity) -> Void
    let stop: () -> Void
    /// Takes back the lesson just finished; nil where that is not offered.
    let setAside: (() -> Void)?
    /// Keeps a lesson that was stopped early; nil when there is none to decide about. Asked in place of what comes next.
    let count: (() -> Void)?
    /// Whether the run just done was comfortable; nil when it is not asked.
    let comfort: ((Bool) -> Void)?
    /// Leads the person into their position; nil without a camera at their side.
    let position: (() -> Void)?
    @State private var showsDetails = false

    public init(screen: TutorScreen, begin: @escaping (Activity) -> Void, stop: @escaping () -> Void, setAside: (() -> Void)? = nil, count: (() -> Void)? = nil, comfort: ((Bool) -> Void)? = nil, position: (() -> Void)? = nil) {
        self.comfort = comfort
        self.position = position
        self.count = count
        self.setAside = setAside
        self.screen = screen
        self.begin = begin
        self.stop = stop
    }

    public var body: some View {
        HStack(spacing: 16) {
            if screen.running {
                Button("Stop", action: stop).controlSize(.large)
            } else {
                if let comfort {
                    Button("Comfortable") { comfort(true) }.controlSize(.large)
                    Button("Not comfortable") { comfort(false) }.controlSize(.large)
                } else if let count, let setAside {
                    // Stopping early mostly means something was off.
                    Button("Don't count it", action: setAside).buttonStyle(.borderedProminent).controlSize(.large)
                    Button("Count it", action: count).controlSize(.large)
                } else if let next = screen.next, let activity = next.activity {
                    Button(activity != .lesson ? next.title : screen.result == nil ? "Start" : "Next lesson") { begin(activity) }.buttonStyle(.borderedProminent).controlSize(.large)
                    if let quiet = next.quiet { Text(quiet).foregroundStyle(.secondary).lineLimit(1) }
                }
                if let details = screen.result?.details, !details.isEmpty {
                    Button("Details") { showsDetails = true }.controlSize(.large)
                        .popover(isPresented: $showsDetails) {
                            VStack(alignment: .leading, spacing: 10) { ForEach(details, id: \.self) { Text($0) } }
                                .font(.title3).frame(width: 460, alignment: .leading).padding(24)
                        }
                }
                Spacer()
                Menu("More") {
                    ForEach(Activity.allCases, id: \.self) { activity in Button(activity.title) { begin(activity) } }
                    if let position {
                        Divider()
                        Button("Set your position", action: position)
                    }
                    if let setAside, count == nil {
                        Divider()
                        Button("Don't count this lesson", action: setAside)
                    }
                }
                .fixedSize()
            }
        }
    }
}

/// The typing test's sentence, and under it what has been typed so far with a cursor, wrong letters red.
public struct TypingLineView: View {
    let line: TypingTest.Line

    public init(line: TypingTest.Line) { self.line = line }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: line.target)
            Text("\(PromptView.text(line.typed))\(Text(verbatim: "▏").foregroundStyle(.orange))")
        }
        .font(.title.monospaced()).lineLimit(1).minimumScaleFactor(0.5)
    }
}

/// The key or word a lesson asks for, large, and under a word what has been typed of it.
public struct PromptView: View {
    let prompt: String
    let typed: [TypingTest.Piece]?
    let wrong: String?

    public init(prompt: String, typed: [TypingTest.Piece]?, wrong: String? = nil) {
        self.wrong = wrong
        self.prompt = prompt
        self.typed = typed
    }

    public var body: some View {
        if let typed {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: prompt)
                Text("\(Self.text(typed))\(Text(verbatim: "▏").foregroundStyle(.orange))")
            }
            .font(.system(size: 36, weight: .bold, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.4)
        } else {
            Text(verbatim: prompt).font(.system(size: 72, weight: .bold, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.4)
                // Beside it, so the letter itself never moves.
                .overlay(alignment: .trailing) {
                    ZStack {
                        if let wrong { Text(verbatim: wrong).font(.system(size: 72, weight: .bold, design: .monospaced)).foregroundStyle(.red).fixedSize() }
                    }
                    .alignmentGuide(.trailing) { $0[.leading] - 36 }
                }
        }
    }

    static func text(_ pieces: [TypingTest.Piece]) -> Text {
        pieces.reduce(Text(verbatim: "")) { all, piece in
            Text("\(all)\(piece.state == .wrong ? Text(verbatim: piece.text).foregroundStyle(.red).underline() : Text(verbatim: piece.text))")
        }
    }
}
