import Foundation
import KeyFitKit

/// The LED flicker test, run with no hands on the keyboard: one camera measures the mean colour over each LED every
/// frame while the Mac drives fixed patterns. First each LED is lit alone and found in the camera's coarse colour grid;
/// then the patterns run about ten seconds each. Every send and every pattern goes into the session, and the camera's
/// numbers go into its own file, so the run is read afterwards. No picture is stored.
@MainActor
final class LEDWatchRun {
    let device: String
    private var grids: [ColorGrid] = []

    init(device: String) {
        self.device = device
    }

    func take(_ grid: ColorGrid) {
        grids.append(grid)
        if grids.count > 20 { grids.removeFirst(grids.count - 20) }
    }

    /// The mean of the next `count` grids to arrive, or nil if they do not come within two seconds.
    func nextGrids(_ count: Int) async -> [Double]? {
        grids.removeAll()
        let deadline = Date().addingTimeInterval(2)
        while grids.count < count, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard grids.count >= count else { return nil }
        let size = ColorGrid.columns * ColorGrid.rows * 3
        var sum = [Double](repeating: 0, count: size)
        for grid in grids.prefix(count) where grid.rgb.count == size {
            for index in 0 ..< size { sum[index] += Double(grid.rgb[index]) }
        }
        return sum.map { $0 / Double(count) }
    }

    /// Where an LED is: the brightest change between an unlit and a lit grid, refined by the cells around it.
    static func locate(unlit: [Double], lit: [Double]) -> (x: Double, y: Double, rise: Double, rgb: [Double]) {
        let columns = ColorGrid.columns, rows = ColorGrid.rows
        func rise(_ column: Int, _ row: Int) -> Double {
            guard (0 ..< columns).contains(column), (0 ..< rows).contains(row) else { return 0 }
            let at = (row * columns + column) * 3
            return max(0, (0 ..< 3).reduce(0) { $0 + lit[at + $1] - unlit[at + $1] })
        }
        var best = (column: 0, row: 0, rise: -1.0)
        for row in 0 ..< rows {
            for column in 0 ..< columns where rise(column, row) > best.rise { best = (column, row, rise(column, row)) }
        }
        var weight = 0.0, x = 0.0, y = 0.0
        for dy in -1 ... 1 {
            for dx in -1 ... 1 {
                let w = rise(best.column + dx, best.row + dy)
                weight += w
                x += w * (Double(best.column + dx) + 0.5)
                y += w * (Double(best.row + dy) + 0.5)
            }
        }
        guard weight > 0 else { return (0, 0, 0, [0, 0, 0]) }
        let at = (best.row * columns + best.column) * 3
        let rgb = (0 ..< 3).map { ((lit[at + $0] - unlit[at + $0]) * 10).rounded() / 10 }
        return (x / weight / Double(columns), y / weight / Double(rows), best.rise, rgb)
    }
}

extension Station {
    /// Half the width of each measured square, as a share of the picture's width.
    static let watchHalfWidth = 0.008
    /// A located LED must raise its cell by this much (red, green and blue summed) to count as found.
    static let watchMinimumRise = 20.0

    struct WatchPattern {
        var name: String
        var colors: [Int: LEDSender.Color]
        var resendEveryMs: Int?
        /// With resendEveryMs, every other send uses these colours instead.
        var alternate: [Int: LEDSender.Color]?
    }

    /// Second set: thumbs held steady while other data changes (data crosstalk), the thumbs' own colours alternating
    /// (content dependence), and the thumbs under a light load from every finger LED (power).
    static func crosstalkPatterns() -> [WatchPattern] {
        func set(_ indices: ClosedRange<Int>, _ color: LEDSender.Color) -> [Int: LEDSender.Color] {
            Dictionary(uniqueKeysWithValues: indices.map { ($0, color) })
        }
        let thumbs = set(41 ... 46, (0, 0, 100))
        let dimThumbs = set(41 ... 46, (0, 0, 60))
        return [
            WatchPattern(name: "g thumbs blue steady", colors: thumbs),
            WatchPattern(name: "h thumbs blue, fingers 32-35 toggling red", colors: thumbs, resendEveryMs: 100,
                         alternate: thumbs.merging(set(32 ... 35, (100, 0, 0))) { $1 }),
            WatchPattern(name: "i thumbs alternating blue and green", colors: thumbs, resendEveryMs: 100,
                         alternate: set(41 ... 46, (0, 100, 0))),
            WatchPattern(name: "j thumbs dim blue alone", colors: dimThumbs),
            WatchPattern(name: "k thumbs dim blue, every finger LED dim white", colors: dimThumbs.merging(set(2 ... 35, (10, 10, 10))) { $1 }),
        ]
    }

    static func flickerPatterns() -> [WatchPattern] {
        let blue = Dictionary(uniqueKeysWithValues: (40 ... 45).map { ($0, (red: UInt8(0), green: UInt8(0), blue: UInt8(200)) as LEDSender.Color) })
        return [
            WatchPattern(name: "a all off", colors: [:]),
            WatchPattern(name: "b 44 red", colors: [44: (200, 0, 0)]),
            WatchPattern(name: "c 45 green", colors: [45: (0, 200, 0)]),
            WatchPattern(name: "d 40-45 blue", colors: blue),
            WatchPattern(name: "e 40-45 blue resent", colors: blue, resendEveryMs: 50),
        ]
    }

    /// keyfit://leds/flicker?device=iPhone&locate=36-47 finds the LEDs, then runs patterns a to e.
    /// keyfit://leds/flicker?device=iPhone&hold=90 holds pattern d while a person presses the thumb keys.
    func runFlickerTest(device: String, locate: [Int], patternSeconds: Double, holdSeconds: Double?, channels: Bool = false, repeats: Int = 1, patterns runPatterns: Bool = true, patternSet: Int = 1, spots: [Int: [Double]]? = nil) async {
        guard ledWatch == nil else { ledNote = "A flicker test is already running."; return }
        guard let recorder, let row = rows.first(where: { $0.key.name == device && $0.connected }) else {
            ledNote = "The flicker test needs a running session and \(device) connected."
            return
        }
        let run = LEDWatchRun(device: device)
        ledWatch = run
        defer {
            ledWatch = nil
            row.link.send(.watch(nil))
            ledSender.reset()
            updateLEDs()
        }
        if let spots { watchRegions = spots }
        if spots == nil, watchRegions.isEmpty || holdSeconds == nil {
            ledNote = "Finding LEDs \(locate.first ?? 0) to \(locate.last ?? 0) in the \(device) picture."
            row.link.send(.watch(WatchRequest(regions: [], gridEvery: 0.05)))
            var found: [Int: [Double]] = [:]
            // With channels, each LED is lit red, then green, then blue: a data stream shifted by a byte shows the
            // wrong colour, and one shifted by a whole LED shows on the wrong key.
            let colors: [(String, LEDSender.Color)] = channels
                ? [("red", (200, 0, 0)), ("green", (0, 200, 0)), ("blue", (0, 0, 200))] : [("white", LEDMapping.glow)]
            for pass in 1 ... max(1, repeats) {
                for index in locate {
                    for (name, color) in colors {
                        await Self.sendLEDs([:], recorder: recorder, label: "locate \(index) off")
                        try? await Task.sleep(for: .milliseconds(250))
                        guard let unlit = await run.nextGrids(3) else { ledNote = "No colour grids from \(device)."; return }
                        await Self.sendLEDs([index: color], recorder: recorder, label: "locate \(index) \(name)")
                        try? await Task.sleep(for: .milliseconds(250))
                        guard let lit = await run.nextGrids(3) else { ledNote = "No colour grids from \(device)."; return }
                        let spot = LEDWatchRun.locate(unlit: unlit, lit: lit)
                        recorder.note("ledLocate", ["device": device, "index": index, "sent": name, "pass": pass, "x": spot.x, "y": spot.y,
                                                    "rise": spot.rise, "rgb": spot.rgb])
                        if pass == 1, name == colors[0].0, spot.rise >= Self.watchMinimumRise {
                            found[index] = [spot.x, spot.y, Self.watchHalfWidth]
                        }
                    }
                }
            }
            await Self.sendLEDs([:], recorder: recorder, label: "locate done")
            watchRegions = found
        }
        let order = watchRegions.keys.sorted()
        guard runPatterns else {
            await Self.sendLEDs([:], recorder: recorder, label: "done")
            ledNote = "LED locate finished: \(order.count) of \(locate.count) found."
            return
        }
        recorder.note("ledWatch", ["device": device, "indices": order, "regions": order.map { watchRegions[$0]! }])
        row.link.send(.watch(WatchRequest(regions: order.map { watchRegions[$0]! }, gridEvery: nil)))
        try? await Task.sleep(for: .milliseconds(500))
        let patterns = holdSeconds != nil ? [Self.flickerPatterns()[3]] : patternSet == 2 ? Self.crosstalkPatterns() : Self.flickerPatterns()
        for pattern in patterns {
            let seconds = holdSeconds ?? patternSeconds
            ledNote = "Flicker test: \(pattern.name) for \(Int(seconds)) s."
            recorder.note("ledPattern", ["name": pattern.name, "event": "start", "macMs": Self.nowMs])
            await Self.sendLEDs(pattern.colors, recorder: recorder, label: pattern.name)
            let end = Date().addingTimeInterval(seconds)
            if let every = pattern.resendEveryMs {
                var flip = false
                while Date() < end {
                    try? await Task.sleep(for: .milliseconds(every))
                    flip.toggle()
                    // A full frame each time: a changed set needs the others turned off again.
                    let colors = flip ? (pattern.alternate ?? pattern.colors) : pattern.colors
                    await Self.sendLEDs(colors, recorder: recorder, label: pattern.name + (flip ? " alt" : ""),
                                        allOffFirst: pattern.alternate != nil)
                }
            } else {
                try? await Task.sleep(for: .seconds(seconds))
            }
            recorder.note("ledPattern", ["name": pattern.name, "event": "end", "macMs": Self.nowMs])
        }
        await Self.sendLEDs([:], recorder: recorder, label: "done")
        ledNote = "Flicker test finished: \(order.count) LEDs watched."
    }

    static var nowMs: Double { Date().timeIntervalSince1970 * 1000 }

    /// Sets exactly these colours (all others off unless `allOffFirst` is false), off the main thread, and records
    /// when the send started and ended on the Mac clock.
    static func sendLEDs(_ colors: [Int: LEDSender.Color], recorder: SessionRecorder, label: String, allOffFirst: Bool = true) async {
        let list = colors.keys.sorted().map { (index: $0, red: colors[$0]!.red, green: colors[$0]!.green, blue: colors[$0]!.blue) }
        let startMs = nowMs
        let error: String? = await Task.detached {
            do {
                try ViaKeyboard.setLEDs(list, allOffFirst: allOffFirst)
                return nil
            } catch {
                return "\(error)"
            }
        }.value
        var fields: [String: Any] = ["label": label, "startMs": startMs, "endMs": nowMs, "count": list.count]
        if let error { fields["error"] = error }
        recorder.note("ledSend", fields)
    }
}
