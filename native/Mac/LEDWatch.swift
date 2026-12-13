import Foundation
import KeyFitKit

/// What one camera measures for the LED bring-up pass (LEDBringUp.swift), with no hands on the keyboard: coarse
/// colour grids while finding each LED, then the mean colour over each LED every frame. Only numbers; no picture is
/// stored.
@MainActor
final class LEDWatchRun {
    let device: String
    private var grids: [ColorGrid] = []

    init(device: String) {
        self.device = device
    }

    private var regions: [[[Double]]] = []
    private var collecting = false

    func take(_ sample: RegionSample) {
        if collecting { regions.append(sample.values) }
    }

    /// Every region sample that arrives in the next `seconds`.
    func nextRegions(seconds: Double) async -> [[[Double]]] {
        regions.removeAll()
        collecting = true
        try? await Task.sleep(for: .seconds(seconds))
        collecting = false
        return regions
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

    /// Where an LED is: the most colourful change between an unlit and a lit grid, refined by the cells around it.
    /// Colourful, not brightest: a person moving or a room light changing brightens the picture evenly, and on
    /// December 6 that outshone real LEDs. One colour rising over the other two is an LED.
    static func locate(unlit: [Double], lit: [Double]) -> (x: Double, y: Double, rise: Double, rgb: [Double]) {
        let columns = ColorGrid.columns, rows = ColorGrid.rows
        func rise(_ column: Int, _ row: Int) -> Double {
            guard (0 ..< columns).contains(column), (0 ..< rows).contains(row) else { return 0 }
            let at = (row * columns + column) * 3
            let channels = (0 ..< 3).map { lit[at + $0] - unlit[at + $0] }
            let top = channels.max()!
            return max(0, top - (channels.reduce(0, +) - top) / 2)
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
