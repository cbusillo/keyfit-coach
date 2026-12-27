import CryptoKit
import Foundation
import KeyFitKit

/// The camera bring-up pass for a new build's LEDs, with nobody at the keyboard: every LED is lit alone in red, green
/// and blue to find its key and check its colours, then each half is lit together, a few LEDs bright at a time over
/// the rest dimly, to catch LEDs that flicker or change colour under load. It writes the build's LED
/// faults; the Mac's mirroring then leaves faulty LEDs dark.
extension Station {
    struct BringUpResult {
        var map: [String: Int] = [:]
        var faults: [Int: String] = [:]
        var dark: [Int] = []
        var stray: [Int] = []
        var unlitKeys: [String] = []
        var outOfView: [String] = []
    }

    /// The layout's identity: both halves' design hashes, shortened. It changes with every new build's layout.
    var layoutDesign: String? {
        guard let repository = firmwareRepository else { return nil }
        let text = HandSides.Side.allCases.compactMap {
            try? String(contentsOf: repository.appendingPathComponent("layout/design-hash-\($0.rawValue).txt"), encoding: .utf8)
        }.joined()
        guard !text.isEmpty else { return nil }
        return SHA256.hash(data: Data(text.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// Runs the bring-up by itself, once per launch, when the LED record is for another layout (a new build) and
    /// everything it needs is ready: a session recording, the keyboard plugged in, the overhead camera running.
    func checkLEDBuild() {
        guard !bringUpTried, ledWatch == nil, !busy, activityTask == nil, recorder != nil, keyboardConnected, drawing != nil,
              let design = layoutDesign, ledFaults?.design != design,
              let camera = rows.first(where: { $0.role == .above && $0.connected && $0.camera?.running == true })
        else { return }
        bringUpTried = true
        ledNote = "New build: checking every LED with the camera. Keep hands off the keyboard for about five minutes."
        Task { await runBringUp(device: camera.key.name, build: ledFaults?.build ?? "unnamed", indices: Array(0 ..< LEDSender.count)) }
    }

    /// keyfit://leds/bringup?device=iPhone&build=v1
    /// With `save` false it only looks: a few LEDs are lit and their spots logged, as a check that the camera has
    /// not moved, and nothing is placed, load-tested or written.
    func runBringUp(device: String, build: String, indices: [Int], save: Bool = true) async {
        await withLightCamera(device) { [self] run, row, recorder, drawing in
            await bringUp(run, row: row, recorder: recorder, drawing: drawing, build: build, indices: indices, save: save)
        }
    }

    /// Lets a light test have the camera, its own recording, and one exposure for every LED. Left to itself the exposure went from ISO 360 to
    /// 5,000 within the check on December 26, and a room light or a flashing LED would change what every colour reads. Dark enough that no LED
    /// burns out to white. Everything is put back after.
    private func withLightCamera(_ device: String, _ test: (LEDWatchRun, DeviceRow, SessionRecorder, KeyboardDrawing) async -> Void) async {
        guard ledWatch == nil else { ledNote = "A light check is already running."; return }
        guard !busy, activityTask == nil else { ledNote = "Finish what is running first."; return }
        let ownsSession = recorder == nil
        startSession()
        guard let recorder, let row = rows.first(where: { $0.key.name == device && $0.connected }), let drawing else {
            if ownsSession { stopSession() }
            ledNote = "The light check needs the \(device) connected."
            return
        }
        closeLightTest()
        let run = LEDWatchRun(device: device)
        ledWatch = run
        let before = row.camera?.running == true ? row.wanted : nil
        row.wanted = CaptureSettings()
        row.wanted.shutter = 1.0 / 60
        row.wanted.iso = 400
        start(row)
        try? await Task.sleep(for: .seconds(4))
        await test(run, row, recorder, drawing)
        ledWatch = nil
        row.link.send(.watch(nil))
        row.wanted = before ?? CaptureSettings()
        if before != nil { start(row) } else { stop(row) }
        if ownsSession { stopSession() }
        ledSender.reset()
        // Dark first: a check lights LEDs the mirroring never touches.
        ledSender.want([:])
        updateLEDs()
    }

    /// keyfit://leds/measure?spots=41,42&cases=41:200.0.0;35:200.200.200+34:0.0.9: what the camera sees at some LEDs while others are lit, for
    /// tracing a fault. Finds each spot by its LED in blue, then holds every case two seconds, twice over.
    func measureLights(device: String, spots: [Int], cases: [String]) async {
        await withLightCamera(device) { [self] run, row, recorder, _ in
            row.link.send(.watch(WatchRequest(regions: [], gridEvery: 0.05)))
            var places: [(index: Int, x: Double, y: Double)] = []
            for index in spots {
                await Self.sendLEDs([:], recorder: recorder, label: "measure off")
                try? await Task.sleep(for: .milliseconds(250))
                guard let unlit = await run.nextGrids(3) else { continue }
                await Self.sendLEDs([index: (0, 0, 200)], recorder: recorder, label: "measure find \(index)")
                try? await Task.sleep(for: .milliseconds(250))
                guard let lit = await run.nextGrids(3) else { continue }
                let spot = LEDWatchRun.locate(unlit: unlit, lit: lit)
                recorder.note("ledSpot", ["index": index, "x": spot.x, "y": spot.y, "rise": spot.rgb])
                if spot.rise >= LEDCamera.minimumRise { places.append((index, spot.x, spot.y)) }
            }
            row.link.send(.watch(WatchRequest(regions: places.map { [$0.x, $0.y, Self.watchHalfWidth] }, gridEvery: nil)))
            await Self.sendLEDs([:], recorder: recorder, label: "measure off")
            try? await Task.sleep(for: .milliseconds(500))
            let dark = await run.nextRegions(seconds: 1)
            for pass in 1 ... 2 {
                for text in cases {
                    var colors: [Int: LEDSender.Color] = [:]
                    for part in text.split(separator: "+") {
                        let sides = part.split(separator: ":"), rgb = sides.last?.split(separator: ".").compactMap { UInt8($0) } ?? []
                        if sides.count == 2, let index = Int(sides[0]), rgb.count == 3 { colors[index] = (rgb[0], rgb[1], rgb[2]) }
                    }
                    ledNote = "Measuring the lights."
                    await Self.sendLEDs(LEDBudget.capped(colors), recorder: recorder, label: "measure \(text)")
                    try? await Task.sleep(for: .milliseconds(200))
                    let samples = await run.nextRegions(seconds: 2)
                    for (slot, place) in places.enumerated() where !samples.isEmpty && !dark.isEmpty {
                        let base = (0 ..< 3).map { c in dark.map { $0[slot][c] }.reduce(0, +) / Double(dark.count) }
                        let mean = (0 ..< 3).map { c in samples.map { $0[slot][c] }.reduce(0, +) / Double(samples.count) - base[c] }
                        let most = (0 ..< 3).map { c in samples.map { $0[slot][c] }.max()! - base[c] }
                        recorder.note("ledMeasure", ["case": text, "pass": pass, "index": place.index, "mean": mean, "most": most,
                                                     "flicker": LEDCamera.flicker(samples.map { $0[slot].reduce(0, +) }, seconds: 2).perSecond])
                    }
                }
            }
            await Self.sendLEDs([:], recorder: recorder, label: "measure done")
            ledNote = ""
        }
    }

    private func bringUp(_ run: LEDWatchRun, row: DeviceRow, recorder: SessionRecorder, drawing: KeyboardDrawing, build: String, indices: [Int], save: Bool) async {
        // 1. Each LED alone in each colour; anything that looks wrong is looked at once more, since a person moving
        // in the picture can spoil one reading (December 6).
        row.link.send(.watch(WatchRequest(regions: [], gridEvery: 0.05)))
        let colors: [LEDSender.Color] = [(200, 0, 0), (0, 200, 0), (0, 0, 200)]
        func sight(_ indices: [Int], pass: Int) async -> [Int: [LEDCamera.Sighting]]? {
            var sightings: [Int: [LEDCamera.Sighting]] = [:]
            // The iPhone's camera once stopped delivering frames for ten seconds and recovered by itself (December
            // 6), so a gap in the grids repeats that LED, up to three times, instead of ending the pass.
            func one(_ index: Int) async -> [LEDCamera.Sighting]? {
                await Self.sendLEDs([:], recorder: recorder, label: "bring-up \(index) off")
                try? await Task.sleep(for: .milliseconds(250))
                guard let unlit = await run.nextGrids(3) else { return nil }
                var seen: [LEDCamera.Sighting] = []
                for (channel, color) in colors.enumerated() {
                    await Self.sendLEDs([index: color], recorder: recorder, label: "bring-up \(index) \(channel)")
                    try? await Task.sleep(for: .milliseconds(250))
                    guard let lit = await run.nextGrids(3) else { return nil }
                    let spot = LEDWatchRun.locate(unlit: unlit, lit: lit)
                    seen.append(LEDCamera.Sighting(index: index, sent: channel, x: spot.x, y: spot.y, rise: spot.rgb))
                }
                return seen
            }
            for index in indices {
                ledNote = "LED bring-up: finding LED \(index) of \(indices.last ?? 0)" + (pass > 1 ? ", second look." : ".")
                var attempt = 0
                while attempt < 3 {
                    attempt += 1
                    if let seen = await one(index) {
                        sightings[index] = seen
                        for sighting in seen {
                            recorder.note("ledSighting", ["index": index, "sent": sighting.sent, "pass": pass, "x": sighting.x, "y": sighting.y, "rise": sighting.rise])
                        }
                        break
                    }
                    recorder.note("ledBringUp", ["index": index, "gap": "no colour grids from the camera; waiting and repeating"])
                    try? await Task.sleep(for: .seconds(5))
                }
                if sightings[index] == nil { return nil }
            }
            return sightings
        }
        guard var sightings = await sight(indices, pass: 1) else { ledNote = "No colour grids from \(row.key.name)."; return }
        // Doubtful: anything that looked wrong, and any LED the last map had that now looked dark.
        let known = Set(ledMap.values)
        let doubtful = sightings.filter { index, seen in
            let verdict = LEDCamera.verdict(seen)
            return verdict.problem != nil || (verdict.x == nil && known.contains(index))
        }.keys.sorted()
        if !doubtful.isEmpty, let second = await sight(doubtful, pass: 2) {
            for (index, again) in second where LEDCamera.verdict(again).problem == nil && LEDCamera.verdict(again).x != nil {
                sightings[index] = again
            }
        }
        await Self.sendLEDs([:], recorder: recorder, label: "bring-up sweep done")
        guard save else {
            ledNote = "LED check: looked at \(sightings.count) LEDs, nothing saved."
            return
        }
        var (result, places) = placeLEDs(sightings, drawing: drawing, recorder: recorder)

        // 2. Each half under load: six LEDs bright blue at a time over the rest of that half dimly lit. An LED that
        // fails is checked once more in the same load before it counts as faulty.
        // By the wiring, wherever the camera saw each: a flashing neighbour can put a light at the wrong key.
        let placedOrder = ledMap.values.filter { places[$0] != nil }.sorted()
        row.link.send(.watch(WatchRequest(regions: placedOrder.map { [places[$0]!.x, places[$0]!.y, Self.watchHalfWidth] }, gridEvery: nil)))
        try? await Task.sleep(for: .milliseconds(500))
        await Self.sendLEDs([:], recorder: recorder, label: "bring-up load baseline")
        try? await Task.sleep(for: .milliseconds(300))
        let baseline = await run.nextRegions(seconds: 1)
        func underLoad(_ group: [Int], pass: Int) async -> [Int: [String]] {
            let half = placedOrder.filter { ($0 < LEDSender.count / 2) == (group[0] < LEDSender.count / 2) }
            ledNote = "LED bring-up: load check, LEDs \(group.first ?? 0) to \(group.last ?? 0)" + (pass > 1 ? ", second look." : ".")
            var colors = Dictionary(uniqueKeysWithValues: half.map { ($0, LEDSender.Color(red: 6, green: 6, blue: 6)) })
            for index in group { colors[index] = (0, 0, 100) }
            await Self.sendLEDs(colors, recorder: recorder, label: "bring-up load \(group.first ?? 0)")
            try? await Task.sleep(for: .milliseconds(300))
            let samples = await run.nextRegions(seconds: 3)
            // Any LED that flashes, whichever are the bright ones.
            for (slot, index) in placedOrder.enumerated() where !samples.isEmpty {
                let flicker = LEDCamera.flicker(samples.map { $0[slot].reduce(0, +) }, seconds: 3)
                if flicker.perSecond > LEDCamera.flickerLimit {
                    recorder.note("ledFlashing", ["index": index, "perSecond": flicker.perSecond, "bright": group, "dim": half.filter { !group.contains($0) }, "pass": pass])
                }
            }
            var found: [Int: [String]] = [:]
            for index in group {
                guard let slot = placedOrder.firstIndex(of: index), !samples.isEmpty else { continue }
                let flicker = LEDCamera.flicker(samples.map { $0[slot].reduce(0, +) }, seconds: 3)
                let median = (0 ..< 3).map { c in samples.map { $0[slot][c] }.sorted()[samples.count / 2] }
                let base = baseline.isEmpty ? [0.0, 0, 0] : (0 ..< 3).map { c in baseline.map { $0[slot][c] }.sorted()[baseline.count / 2] }
                let rise = (0 ..< 3).map { median[$0] - base[$0] }
                recorder.note("ledLoad", ["index": index, "pass": pass, "flickerPerSecond": flicker.perSecond, "flickerShare": flicker.share, "rise": rise])
                var problems: [String] = []
                if flicker.perSecond > LEDCamera.flickerLimit {
                    problems.append(String(format: "flickers %.0f times a second under load", flicker.perSecond))
                }
                // Blue must still lead. Under load a good LED at the picture's edge rose only 5 on December 6; the
                // faulty v1 thumb LEDs rose 2 or less.
                if !(rise[2] >= 4 && rise[2] >= 1.8 * max(rise[0], rise[1], 1)) { problems.append("not blue under load") }
                if !problems.isEmpty { found[index] = problems }
            }
            return found
        }
        var loadFaults: [Int: [String]] = [:]
        for half in [0, 1] {
            let mine = placedOrder.filter { ($0 < LEDSender.count / 2) == (half == 0) }
            for start in stride(from: 0, to: mine.count, by: 6) {
                let group = Array(mine[start ..< min(start + 6, mine.count)])
                let first = await underLoad(group, pass: 1)
                guard !first.isEmpty else { continue }
                let second = await underLoad(group, pass: 2)
                for (index, problems) in first where second[index] != nil { loadFaults[index] = problems }
            }
        }
        for (index, problems) in loadFaults {
            result.faults[index] = ([result.faults[index]].compactMap { $0 } + problems).joined(separator: "; ")
        }
        await Self.sendLEDs([:], recorder: recorder, label: "bring-up done")
        saveBringUp(result, build: build, recorder: recorder)
    }

    /// Places each LED on a key through the camera's projection of the layout, fitted from finger LEDs paired by
    /// their arrangement, and logs where
    /// every LED landed so a run can be read, or replayed from its session, afterwards.
    func placeLEDs(_ sightings: [Int: [LEDCamera.Sighting]], drawing: KeyboardDrawing, recorder: SessionRecorder?)
        -> (BringUpResult, [Int: (x: Double, y: Double)]) {
        var result = BringUpResult()
        let verdicts = sightings.mapValues(LEDCamera.verdict)
        var places: [Int: (x: Double, y: Double)] = [:]
        for (index, verdict) in verdicts {
            if let x = verdict.x, let y = verdict.y { places[index] = (x, y) } else { result.dark.append(index) }
            if let problem = verdict.problem, verdict.x != nil { result.faults[index] = problem }
        }
        var claims: [String: [(index: Int, distance: Double)]] = [:]
        for side in HandSides.Side.allCases {
            let keys = drawing.keys.filter { $0.side == side }
            let layout = Dictionary(uniqueKeysWithValues: keys.map { ($0.id, [$0.center[0], $0.center[1], $0.height]) })
            // Finger LEDs whose keys the last map knows fit the camera's view of the whole half. A new build starts
            // from the previous build's map, which holds while the LED chain is wired in the same order. Pairing
            // from the spots' shape alone was tried and failed on v1: a half's columns look alike end for end.
            let fingerKeys = Set(keys.filter { $0.angle == nil }.map(\.id))
            let pairs = ledMap.filter { fingerKeys.contains($0.key) }.compactMap { key, index -> ([Double], [Double])? in
                guard verdicts[index]?.colorsRight == true, let place = places[index], let point = layout[key] else { return nil }
                return (point, [place.x, place.y])
            }
            guard let camera = LEDCamera.fit(layout: pairs.map(\.0), picture: pairs.map(\.1)) else {
                recorder?.note("ledBringUp", ["side": side.rawValue, "error": "too few known finger LEDs to fit (\(pairs.count)); this half needs a map to start from"])
                continue
            }
            // Where each key of this half shows in the picture.
            let seen = layout.mapValues(camera.apply)
            let residuals = pairs.map { pair in hypot(camera.apply(pair.0)[0] - pair.1[0], camera.apply(pair.0)[1] - pair.1[1]) }
            recorder?.note("ledFit", ["side": side.rawValue, "pairs": pairs.count, "residuals": residuals.map { ($0 * 1000).rounded() / 1000 },
                                      "keys": seen.mapValues { $0.map { ($0 * 1000).rounded() / 1000 } }])
            // Finger keys where the camera fit puts them; the thumb keys by their arrangement, since the fit can
            // miss the whole thumb cluster by about a key.
            let spots = places.filter { ($0.key < LEDSender.count / 2) == (side == .left) }.map {
                LEDCamera.Spot(index: $0.key, point: [$0.value.x, $0.value.y], good: verdicts[$0.key]?.colorsRight == true)
            }
            let thumbKeys = Set(keys.filter { $0.angle != nil }.map(\.id))
            var placed = LEDCamera.pair(spots, keys: seen.filter { !thumbKeys.contains($0.key) }, within: LEDCamera.sameKey)
            // A finger key a little further off, if nothing closer took it.
            let taken = Set(placed.values.map(\.key))
            let loose = LEDCamera.pair(spots.filter { placed[$0.index] == nil },
                                       keys: seen.filter { !thumbKeys.contains($0.key) && !taken.contains($0.key) }, within: 2 * LEDCamera.sameKey)
            placed.merge(loose) { first, _ in first }
            let thumbs = LEDCamera.matchCluster(spots.filter { placed[$0.index] == nil }, keys: seen.filter { thumbKeys.contains($0.key) })
            placed.merge(thumbs) { first, _ in first }
            for spot in spots {
                let match = placed[spot.index]
                recorder?.note("ledPlace", ["index": spot.index, "spot": spot.point, "key": match?.key ?? "", "distance": match?.distance ?? -1])
                if let match {
                    claims[match.key, default: []].append((spot.index, match.distance))
                } else if let owner = spots.first(where: { other in
                    other.index != spot.index && placed[other.index] != nil && hypot(other.point[0] - spot.point[0], other.point[1] - spot.point[1]) <= LEDCamera.sameKey
                }) {
                    result.faults[spot.index] = [result.faults[spot.index], "lights key \(placed[owner.index]!.key), which LED \(owner.index) owns"]
                        .compactMap { $0 }.joined(separator: "; ")
                } else {
                    // Light away from every key is a folded LED showing through, or noise at the picture's edge;
                    // the mirroring never lights it, so it is noted, not a fault.
                    result.stray.append(spot.index)
                    result.faults[spot.index] = nil
                }
            }
            for (key, point) in seen where claims[key] == nil {
                if (0 ... 1).contains(point[0]), (0 ... 1).contains(point[1]) { result.unlitKeys.append(key) } else { result.outOfView.append(key) }
            }
        }
        for (key, claimants) in claims {
            // Several LEDs lighting one key: the one that shows its colours right, then the closest, owns it.
            let ranked = claimants.sorted {
                (verdicts[$0.index]?.colorsRight == true ? 0 : 1, $0.distance) < (verdicts[$1.index]?.colorsRight == true ? 0 : 1, $1.distance)
            }
            result.map[key] = ranked[0].index
            for other in ranked.dropFirst() {
                result.faults[other.index] = [result.faults[other.index], "lights key \(key), which LED \(ranked[0].index) owns"]
                    .compactMap { $0 }.joined(separator: "; ")
            }
        }
        return (result, places)
    }

    /// Re-runs placement from a recorded session's sightings, without lighting anything.
    func replayBringUp(_ folder: URL) {
        guard let drawing, let text = try? String(contentsOf: folder.appendingPathComponent("session.jsonl"), encoding: .utf8) else {
            ledNote = "No session to replay at \(folder.path)."
            return
        }
        var sightings: [Int: [LEDCamera.Sighting]] = [:]
        for line in text.split(separator: "\n") {
            guard let data = line.data(using: .utf8), let item = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  item["kind"] as? String == "ledSighting", let index = item["index"] as? Int, let sent = item["sent"] as? Int,
                  let x = item["x"] as? Double, let y = item["y"] as? Double, let rise = item["rise"] as? [Double] else { continue }
            sightings[index, default: []].append(LEDCamera.Sighting(index: index, sent: sent, x: x, y: y, rise: rise))
        }
        let (result, _) = placeLEDs(sightings, drawing: drawing, recorder: recorder)
        recorder?.note("ledReplay", ["from": folder.path, "mapped": result.map, "faulty": Dictionary(uniqueKeysWithValues: result.faults.map { (String($0.key), $0.value) }),
                                     "keysWithoutLED": result.unlitKeys.sorted()])
        ledNote = "Replayed placement: \(result.map.count) keys mapped."
    }

    private func saveBringUp(_ result: BringUpResult, build: String, recorder: SessionRecorder) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let differing = LEDCamera.disagreements(wired: ledMap, found: result.map)
        // Only a key's light can be faulty. One inside the case with no key is never lit by the mirroring.
        let ofKeys = Set(ledMap.values)
        var faulty = Dictionary(uniqueKeysWithValues: result.faults.filter { ofKeys.contains($0.key) }.map { (String($0.key), $0.value) })
        // On the same build, earlier faults stay: an intermittent LED can pass one check (v1's thumb piece did).
        if let earlier = ledFaults, earlier.design == layoutDesign {
            // The first account of a fault stands, with what was decided about it.
            faulty.merge(earlier.faulty) { _, earlier in earlier }
        }
        let faults = LEDFaults(build: build, design: layoutDesign, checked: ISO8601DateFormatter().string(from: Date()),
                               faulty: faulty, note: ledFaults?.design == layoutDesign ? ledFaults?.note : nil)
        try? encoder.encode(faults).write(to: sessionsRoot.appendingPathComponent("led-faults.json"), options: [.atomic])
        recorder.note("ledBringUp", [
            "build": build, "mapped": result.map.count, "map": result.map, "faulty": faults.faulty, "dark": result.dark.sorted(),
            "disagreements": differing, "oddWithoutKey": Dictionary(uniqueKeysWithValues: result.faults.filter { !ofKeys.contains($0.key) }.map { (String($0.key), $0.value) }),
            "stray": result.stray.sorted(),
            "keysWithoutLED": result.unlitKeys.sorted(), "keysOutOfView": result.outOfView.sorted(),
        ])
        ledFaults = faults
        let names = differing.compactMap { id in drawing?.keys.first { $0.id == id }.map { label(row: $0.row, col: $0.col, layer: 0) } }
        ledNote = "\(ledMap.count) keys have a light, \(faults.faulty.count) of them faulty"
            + (names.isEmpty ? "" : "; \(names.joined(separator: " and ")) showed another light than the one wired there")
            + (result.outOfView.isEmpty ? "." : "; \(result.outOfView.count) keys out of the camera's view: re-aim it or use the front camera.")
    }
}
