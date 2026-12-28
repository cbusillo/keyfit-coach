import SwiftUI

/// The desk as the person sees it from their chair, with the sheet and the hands where a step wants them.
public struct SlopePicture: View {
    let step: SlopeCheck.Step
    let sights: [HandSides.Side: SlopeCheck.Sight]
    /// While the sheet is set up the gauge lies on it, and no hand.
    let gauge: Bool

    /// A hand is faint until the headset sees it, and green once it lies right.
    public init(step: SlopeCheck.Step, sights: [HandSides.Side: SlopeCheck.Sight] = [:], gauge: Bool = false) { (self.step, self.sights, self.gauge) = (step, sights, gauge) }

    // Millimetres: right, up, and away from the person.
    private static let wide = 210.0, near = 290.0, long = 190.0, lean = 35.0 * .pi / 180
    /// Toward the sheet's low side: right for the right hand.
    private var low: Double { step.onSheet == .left ? -1 : 1 }
    /// A place on the sheet, from its low edge up its slope.
    private static func up(_ along: Double) -> (across: Double, high: Double) { (Self.wide / 2 * cos(Self.lean) - along * cos(Self.lean), along * sin(Self.lean)) }

    public var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 520, size.height / 262) * (step.onSheet == nil ? 700 : 640)
            func at(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
                // The eyes are above and behind the hands, looking down at them.
                let down = 0.72, dy = y - 430, dz = z + 130
                let depth = dz * cos(down) - dy * sin(down), rise = dy * cos(down) + dz * sin(down)
                return CGPoint(x: size.width / 2 + x / depth * scale, y: size.height * 0.5 - (rise + (step.onSheet == nil ? 12 : -52)) / depth * scale)
            }
            func fill(_ points: [CGPoint], _ color: Color, line: Color) {
                var path = Path()
                path.addLines(points)
                path.closeSubpath()
                context.fill(path, with: .color(color))
                context.stroke(path, with: .color(line), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
            if step.onSheet != nil {
                let far = Self.near + Self.long, line = Color.black.opacity(0.65)
                /// A place on the sheet or beside it, `across` toward its low side.
                func place(_ across: Double, _ high: Double, _ z: Double) -> CGPoint { at(across * low, high, z) }
                let top = Self.up(Self.wide), rest = Self.up(Self.wide * 0.86), back = rest.across - 60, book = Color(red: 0.55, green: 0.36, blue: 0.3)
                fill([place(back, rest.high, Self.near + 15), place(rest.across, rest.high, Self.near + 15), place(rest.across, rest.high, far - 15), place(back, rest.high, far - 15)], book.opacity(0.8), line: line)
                fill([place(back, 0, Self.near + 15), place(rest.across, 0, Self.near + 15), place(rest.across, rest.high, Self.near + 15), place(back, rest.high, Self.near + 15)], book, line: line)
                let foot = Self.up(0)
                fill([place(foot.across, 0, Self.near), place(top.across, top.high, Self.near), place(top.across, top.high, far), place(foot.across, 0, far)], Color(white: 0.82), line: line)
                if gauge {
                    let a = Self.up(Self.wide * 0.3), b = Self.up(Self.wide * 0.62)
                    for (from, to, color) in [(0.0, 26.0, Color(white: 0.2)), (6, 20, Color(red: 0.75, green: 0.9, blue: 0.75))] {
                        let inset = from
                        fill([place(a.across - inset, a.high + from, Self.near + 70), place(b.across + inset, b.high + from, Self.near + 70), place(b.across + inset, b.high + to, Self.near + 70), place(a.across - inset, a.high + to, Self.near + 70)], color, line: line)
                    }
                }
            }
            guard !gauge else { return }
            for side in step.hands { hand(side, at: at, fill: fill) }
        }
        .accessibilityHidden(true)
    }

    private func hand(_ side: HandSides.Side, at: (Double, Double, Double) -> CGPoint, fill: ([CGPoint], Color, Color) -> Void) {
        let out = side == .left ? -1.0 : 1.0, slope = step.onSheet == nil ? 0 : Self.lean, half = Self.up(Self.wide * 0.48)
        // The palm's middle: halfway up the sheet, or on the desk.
        let middle = step.onSheet == nil ? (out * 95, 0) : (half.across * low, half.high)
        /// `u` from the little finger's side to the index finger's, `v` away from the person.
        func point(_ u: Double, _ v: Double) -> CGPoint {
            let x: Double = middle.0 - out * u * cos(slope) + out * 9 * sin(slope)
            let y: Double = middle.1 + u * sin(slope) + 9 * cos(slope)
            return at(x, y, Self.near + 62 + v)
        }
        func bar(_ a: (Double, Double), _ b: (Double, Double), _ width: Double) -> [CGPoint] {
            let angle = atan2(b.1 - a.1, b.0 - a.0)
            func end(_ c: (Double, Double), _ from: Double) -> [CGPoint] {
                (0 ... 9).map { step -> CGPoint in
                    let turn = from + Double(step) * .pi / 9
                    return point(c.0 + cos(turn) * width / 2, c.1 + sin(turn) * width / 2)
                }
            }
            return end(a, angle + .pi / 2) + end(b, angle - .pi / 2)
        }
        let sight = sights[side] ?? .unseen
        let skin = switch sight {
        case .unseen: Color(red: 0.62, green: 0.60, blue: 0.58)
        case .seen: Color(red: 0.93, green: 0.72, blue: 0.55)
        case .right: Color(red: 0.36, green: 0.80, blue: 0.42)
        }
        let line = Color.black.opacity(0.6)
        fill(bar((0, -66), (0, -40), 54), skin, line)
        fill(bar((30, -22), (56, 18), 19), skin, line)
        for (u, tip) in [(-31.0, 86.0), (-10.5, 108), (10.5, 114), (31, 104)] { fill(bar((u, 30), (u, tip), 18), skin, line) }
        fill([(-40.0, -30.0), (-34, -46), (34, -46), (40, -30), (41, 34), (34, 42), (-34, 42), (-41, 34)].map { point($0.0, $0.1) }, skin, line)
    }
}

/// What the headset shows during the check: what to do, the picture of it, and how the hold is going.
public struct SlopePanel: View {
    /// What can be pinched.
    public struct Actions {
        var start, next, stop, enter, change: () -> Void
        var press: (String) -> Void

        public init(start: @escaping () -> Void, next: @escaping () -> Void, stop: @escaping () -> Void, enter: @escaping () -> Void, change: @escaping () -> Void, press: @escaping (String) -> Void) {
            (self.start, self.next, self.stop, self.enter, self.change, self.press) = (start, next, stop, enter, change, press)
        }
    }

    let check: SlopeCheck?
    let actions: Actions

    /// `check` is nil until Start.
    public init(check: SlopeCheck?, actions: Actions) { (self.check, self.actions) = (check, actions) }

    public var body: some View {
        VStack(spacing: 14) {
            if let check, check.phase != .done {
                Text(check.words).font(.system(size: 28, weight: .semibold)).multilineTextAlignment(.center).frame(height: 78)
                if check.phase == .setting { number(check).frame(height: 306) } else {
                    SlopePicture(step: check.step, sights: check.sights).frame(height: 252)
                    status(check).frame(height: 40)
                }
                HStack {
                    Text("\(check.step.rawValue + 1) of \(SlopeCheck.Step.allCases.count)").font(.title2.monospacedDigit()).foregroundStyle(.secondary)
                    if check.phase == .waiting, check.step.onSheet != nil { Button("Change \(check.entry.text)°", action: actions.change).font(.title2).padding(.leading, 12) }
                    Spacer()
                    if check.offersNext { button("Next", actions.next) }
                    Spacer()
                    Button("Stop", action: actions.stop).font(.title2)
                }
                .frame(height: 64)
            } else {
                Spacer()
                Text(check == nil ? "Clear the desk in front of you. Keep the sheet, the book and the gauge beside you." : "Done. You can take the headset off.")
                    .font(.system(size: 34, weight: .semibold)).multilineTextAlignment(.center)
                Spacer()
                button(check == nil ? "Start" : "Close", check == nil ? actions.start : actions.stop)
            }
        }
        .padding(28)
        .frame(width: 720, height: 560)
    }

    private func button(_ words: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(words).font(.title.bold()).padding(.horizontal, 44).padding(.vertical, 8) }.buttonStyle(.borderedProminent)
    }

    /// The gauge's number: what is entered, and Done, beside the keys.
    private func number(_ check: SlopeCheck) -> some View {
        HStack(spacing: 28) {
            VStack(spacing: 10) {
                SlopePicture(step: check.step, gauge: true).frame(height: 150)
                Text(verbatim: check.entry.text.isEmpty ? "25° to 50°" : check.entry.text + "°").font(.system(size: check.entry.text.isEmpty ? 36 : 58, weight: .bold).monospacedDigit())
                    .foregroundStyle(check.entry.isOut ? .orange : check.entry.text.isEmpty || check.entry.kept ? .secondary : .primary).frame(height: 66)
                if check.entry.isOut { Text("Between 25 and 50").font(.title2.bold()).foregroundStyle(.orange).frame(height: 60) } else {
                    button("Done", actions.enter).disabled(check.entry.degrees == nil).frame(height: 60)
                }
            }
            .frame(width: 330)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(88), spacing: 10), count: 3), spacing: 10) {
                ForEach(SlopeCheck.Entry.keys, id: \.self) { key in
                    Button { actions.press(key) } label: { Text(verbatim: key).font(.system(size: 34, weight: .semibold)).frame(width: 60, height: 50) }.buttonStyle(.bordered)
                }
            }
        }
    }

    @ViewBuilder private func status(_ check: SlopeCheck) -> some View {
        if case let .holding(share) = check.phase {
            HStack(spacing: 20) {
                Text("Hold still").font(.title.bold())
                ProgressView(value: share).tint(.green).scaleEffect(y: 3).frame(width: 300)
            }
        } else {
            Text(check.hint).font(.title.bold()).foregroundStyle(.orange)
        }
    }
}
