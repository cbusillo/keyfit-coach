import SwiftUI

/// The desk as the person sees it from their chair, with the block and both hands where a step wants them.
public struct SlopePicture: View {
    let step: SlopeCheck.Step
    let sights: [HandSides.Side: SlopeCheck.Sight]

    /// A hand is faint until the headset sees it, and green once it lies right.
    public init(step: SlopeCheck.Step, sights: [HandSides.Side: SlopeCheck.Sight] = [:]) { (self.step, self.sights) = (step, sights) }

    // Millimetres: right, up, and away from the person. The block is the printed one.
    private static let wide = 190.0, high = 82.3, near = 300.0, long = 150.0
    private var ridge: Double { step == .thirtyRight ? -Self.wide / 2 + 47.5 : Self.wide / 2 - 47.5 }

    public var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 520, size.height / 262) * 700
            func at(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
                // The eyes are above and behind the hands, looking down at them.
                let down = 0.72, dy = y - 430, dz = z + 130
                let depth = dz * cos(down) - dy * sin(down), rise = dy * cos(down) + dz * sin(down)
                return CGPoint(x: size.width / 2 + x / depth * scale, y: size.height * 0.5 - (rise + (step.usesBlock ? -22 : 12)) / depth * scale)
            }
            func fill(_ points: [CGPoint], _ color: Color, line: Color) {
                var path = Path()
                path.addLines(points)
                path.closeSubpath()
                context.fill(path, with: .color(color))
                context.stroke(path, with: .color(line), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
            if step.usesBlock {
                let half = Self.wide / 2, far = Self.near + Self.long, line = Color.black.opacity(0.65)
                for (x, shade) in [(-half, 0.86), (half, 0.74)] {
                    fill([at(x, 0, Self.near), at(ridge, Self.high, Self.near), at(ridge, Self.high, far), at(x, 0, far)], Color(white: shade), line: line)
                }
                fill([at(-half, 0, Self.near), at(half, 0, Self.near), at(ridge, Self.high, Self.near)], Color(white: 0.95), line: line)
                for side in HandSides.Side.allCases {
                    let slope = step.slope(side), out = side == .left ? -1.0 : 1.0
                    context.draw(Text("\(Int(slope))").font(.system(size: scale / (slope == 30 ? 24 : 27), weight: .bold)).foregroundStyle(.black),
                                 at: at(out * half - out * (slope == 30 ? 104 : 28), slope == 30 ? 24 : 17, Self.near))
                }
            }
            for side in HandSides.Side.allCases { hand(side, at: at, fill: fill) }
        }
        .accessibilityHidden(true)
    }

    private func hand(_ side: HandSides.Side, at: (Double, Double, Double) -> CGPoint, fill: ([CGPoint], Color, Color) -> Void) {
        let out = side == .left ? -1.0 : 1.0, slope = step.slope(side) * .pi / 180
        // The palm's middle: halfway up its side of the block, or on the desk.
        let foot = out * Self.wide / 2, middle = step.usesBlock ? ((foot + ridge) / 2, Self.high / 2) : (out * 95, 0)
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
    let check: SlopeCheck?
    let start: () -> Void
    let next: () -> Void
    let stop: () -> Void

    /// `check` is nil until Start.
    public init(check: SlopeCheck?, start: @escaping () -> Void, next: @escaping () -> Void, stop: @escaping () -> Void) {
        (self.check, self.start, self.next, self.stop) = (check, start, next, stop)
    }

    public var body: some View {
        VStack(spacing: 14) {
            if let check, check.phase != .done {
                Text(check.step.words).font(.system(size: 30, weight: .semibold)).multilineTextAlignment(.center).frame(height: 78)
                SlopePicture(step: check.step, sights: check.sights).frame(height: 236)
                status(check).frame(height: 40)
                HStack {
                    Text("\(check.step.rawValue + 1) of \(SlopeCheck.Step.allCases.count)").font(.title2.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    if check.offersNext { Button(action: next) { Text("Next").font(.title.bold()).padding(.horizontal, 40).padding(.vertical, 8) }.buttonStyle(.borderedProminent) }
                    Spacer()
                    Button("Stop", action: stop).font(.title2)
                }
                .frame(height: 64)
            } else {
                Spacer()
                Text(check == nil ? "Clear the desk in front of you. Keep the block beside you." : "Done. You can take the headset off.")
                    .font(.system(size: 34, weight: .semibold)).multilineTextAlignment(.center)
                Spacer()
                Button(action: check == nil ? start : stop) {
                    Text(check == nil ? "Start" : "Close").font(.title.bold()).padding(.horizontal, 60).padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(28)
        .frame(width: 700, height: 540)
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
