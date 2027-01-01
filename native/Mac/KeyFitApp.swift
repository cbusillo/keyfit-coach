import KeyFitKit
import SwiftUI

@main
struct KeyFitApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("KeyFit", id: "main") {
            StationView(station: delegate.station)
                .frame(minWidth: 1000, minHeight: 760)
        }
        // There whatever app is in front, so it always shows whether typing is being recorded.
        MenuBarExtra("KeyFit", systemImage: delegate.station.typingRecorder.status.symbol) {
            TypingRecorderControls(recorder: delegate.station.typingRecorder)
        }
    }
}

/// Takes `keyfit://` commands whether or not the window is open.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let station = Station()

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(station.open)
    }

    /// The same commands from `scripts/link.sh`, which reach the app without macOS bringing its window up as it does for a link.
    func applicationDidFinishLaunching(_ notification: Notification) {
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.shinycomputers.keyfit.link"), object: nil, queue: .main) { [weak self] note in
            guard let url = (note.object as? String).flatMap(URL.init(string:)) else { return }
            MainActor.assumeIsolated { self?.station.open(url) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        station.typingRecorder.quit()
        if station.stoppedEarly, let before = station.lessonBefore { station.putBack(before) }
        if station.lightTest != nil { try? ViaKeyboard.setLEDs([], allOffFirst: true) }
    }
}

struct StationView: View {
    @Bindable var station: Station
    @AppStorage("showsTools") private var showsTools = false
    @AppStorage("showsCameras") private var showsCameras = false
    @AppStorage("showsKeyboardSettings") private var showsKeyboardSettings = false

    @State private var scrolled = ScrollPosition(edge: .top)

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 16) {
            ActivityView(station: station)
            // Under the keyboard, so opening it moves nothing a lesson shows.
            DisclosureGroup(isExpanded: Binding(get: { showsCameras }, set: {
                showsCameras = $0
                station.showCameras($0, byHand: true)
            })) { CamerasView(station: station).padding(.top, 8) } label: {
                HStack(spacing: 16) {
                    Text("Cameras")
                    // Seen with the section closed too.
                    if station.savesPictures { Label("Saving pictures", systemImage: "camera.fill").font(.body).foregroundStyle(.orange) }
                    // On the heading's own line, so it moves nothing.
                    ForEach(station.rows.filter(\.connected).compactMap { $0.battery.warning($0.key.name) }, id: \.self) { Text($0).font(.body).foregroundStyle(.red) }
                    ForEach(station.rows.compactMap(\.asks), id: \.self) { Text($0).font(.body) }
                }
            }
            .font(.headline)
            .onAppear { station.showCameras(showsCameras, byHand: false) }
            .onDisappear {
                station.showCameras(false, byHand: false)
                station.rows.filter(\.connected).forEach(station.cameraReported)
            }
            TypingRecorderView(recorder: station.typingRecorder)
            DisclosureGroup("Keyboard settings", isExpanded: Binding(
                get: { showsKeyboardSettings || station.keymapDifferences?.isEmpty == false }, set: { showsKeyboardSettings = $0 }
            )) { keyboardSettings.padding(.top, 8) }
            .font(.headline)
            DisclosureGroup(isExpanded: Binding(
                get: { showsTools || station.thumbRun != nil }, set: { showsTools = $0 }
            )) { tools.padding(.top, 8) } label: { Text("Progress and tests") }
            .font(.headline)
            if !station.notice.isEmpty { Text(station.notice).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        .padding()
        }
        // What to do is at the top: nothing starts out of sight, and the flicks do not scroll it away.
        .scrollPosition($scrolled)
        .scrollDisabled(station.flickRun != nil)
        .onChange(of: station.screen.running) { if station.screen.running { scrolled.scrollTo(edge: .top) } }
        .toolbar {
            Button("Look for devices", systemImage: "arrow.clockwise") {
                Task {
                    await station.refreshCandidates()
                    // What was found waits there.
                    if !station.candidates.isEmpty {
                        showsCameras = true
                        station.showCameras(true, byHand: false)
                    }
                }
            }
        }
    }

    /// Everything that changes the keyboard itself.
    private var keyboardSettings: some View {
        VStack(alignment: .leading, spacing: 16) {
            HalvesView(station: station)
            Toggle("Lights follow the screen", isOn: $station.ledsOn)
            KeymapView(station: station)
        }
        .font(.body)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What learning to type does not need: levels and past tests, the thumb measurements and the LED check.
    private var tools: some View {
        VStack(alignment: .leading, spacing: 16) {
            session
            HStack {
                Text("Keyboard").font(.headline)
                Text(station.keyboardStatus).foregroundStyle(station.keyboardConnected ? .primary : .secondary)
                Spacer()
                if let clock = station.keyboardClock {
                    Text(String(format: "clock ±%.1f ms", clock.errorMs)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            LessonView(station: station)
            TypingHistoryView(station: station)
            ThumbTestView(station: station)
            LightTestView(station: station)
            if let report = station.report { ReportView(report: report) }
        }
        .font(.body)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var session: some View {
        HStack {
            if let recorder = station.recorder {
                Label("Recording", systemImage: "record.circle").foregroundStyle(.red)
                Text(recorder.folder.lastPathComponent).font(.footnote.monospaced())
                Spacer()
                Button("Stop session") { station.stopSession() }
            } else {
                Text("No session").foregroundStyle(.secondary)
                Spacer()
                Button("Start session") { station.startSession() }.buttonStyle(.borderedProminent)
            }
        }
    }
}

struct DeviceView: View {
    @Bindable var row: DeviceRow
    let station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(row.key.name).font(.title3.bold())
                Picker("Looks from", selection: Binding(get: { row.role }, set: { station.setRole($0, for: row) })) {
                    Text("Role not set").tag(CameraRole?.none)
                    ForEach(CameraRole.allCases, id: \.self) { Text($0.title).tag(CameraRole?.some($0)) }
                }
                .labelsHidden()
                .fixedSize()
                Text(row.status).foregroundStyle(row.status == "tracking" ? .green : .secondary)
                if !row.connected {
                    Button(row.opening ? row.asks == nil ? "Opening" : "Waiting" : "Open KeyFit") { Task { await station.bringUp(row, byHand: true) } }.disabled(row.opening)
                }
                if row.connected, let percent = row.battery.percent {
                    HStack(spacing: 3) {
                        Image(systemName: "battery.\(Int((percent / 25).rounded()) * 25)percent")
                        if row.battery.charging { Image(systemName: "bolt.fill").font(.caption) }
                        Text("\(Int(percent))%").monospacedDigit()
                    }
                    .foregroundStyle(row.battery.warning("") == nil ? Color.secondary : .red)
                    .accessibilityElement().accessibilityLabel("Battery \(Int(percent)) percent\(row.battery.charging ? ", charging" : "")")
                }
                if let microphone = row.stats?.microphone {
                    Label(microphone ? "mic on" : "mic off", systemImage: microphone ? "mic.fill" : "mic.slash")
                        .foregroundStyle(microphone ? .primary : .secondary)
                }
                Spacer()
            }
            if row.connected {
                HStack {
                    Picker("Lens", selection: $row.wanted.lens) {
                        ForEach(CaptureSettings.Lens.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    .fixedSize()
                    Picker("Rate", selection: $row.wanted.framesPerSecond) {
                        ForEach([30, 60, 120, 240], id: \.self) { Text("\($0) fps").tag($0) }
                    }
                    .fixedSize()
                    Spacer()
                    Button(row.camera?.running == true ? "Apply" : "Start") {
                        // The person's own now: KeyFit will not turn it off.
                        station.camerasOn.remove(row.id)
                        station.start(row)
                    }
                    if row.camera?.running == true { Button("Stop") { station.stop(row) } }
                }
                HStack {
                    TextField("Shutter s", value: $row.wanted.shutter, format: .number).frame(width: 80)
                    TextField("ISO", value: $row.wanted.iso, format: .number).frame(width: 70)
                    Spacer()
                    if let clock = row.clock {
                        Text(String(format: "clock ±%.1f ms", clock.errorMs)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                if let stats = row.stats {
                    Text(String(
                        format: "%@ %@: %.0f fps, %d dropped, shutter %.2f ms, ISO %.0f, hand in %.0f of %.0f tracked frames a second",
                        stats.lens, stats.format, stats.framesPerSecond, stats.dropped, stats.exposureMs, stats.iso,
                        stats.handsPerSecond, stats.trackedPerSecond
                    ))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// The last session's report: per key, what each camera saw, then how clearly the keys separate.
struct ReportView: View {
    let report: SessionReport

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Report: \(report.session)").font(.headline)
            if let debounce = report.debounce { Text("Debounce: \(debounce)").font(.footnote) }
            if report.typingPosture != true {
                Text(report.typingPosture == false
                    ? "Not typing posture: the hands were not resting as if typing, so posture and positions here are not placement evidence."
                    : "Hand position not recorded: posture and positions here are not placement evidence until it is.")
                    .foregroundStyle(.orange)
            }
            ForEach(report.keys, id: \.key) { key in
                Text("Key row \(key.key.row), column \(key.key.col): \(key.presses) presses").bold()
                if let clicks = key.clicks {
                    Text(clickLine(clicks, presses: key.presses)).font(.footnote.monospacedDigit())
                }
                ForEach(key.views, id: \.camera) { view in
                    Text(line(view, presses: key.presses)).font(.footnote.monospacedDigit())
                }
            }
            ForEach(Array(report.comparisons.enumerated()), id: \.offset) { _, comparison in
                Text(String(
                    format: "%@: keys %d/%d and %d/%d sit %.3f apart, %@ their own scatter",
                    comparison.camera, comparison.first.row, comparison.first.col, comparison.second.row, comparison.second.col,
                    comparison.tipDistance, comparison.separation.map { String(format: "%.1f times", $0) } ?? "with no"
                ))
                .font(.footnote.monospacedDigit())
            }
        }
        .textSelection(.enabled)
    }

    private func line(_ view: SessionReport.View, presses: Int) -> String {
        var parts = ["\(view.camera) (\(view.role?.rawValue ?? "role not set")): hand at \(view.seen) of \(presses)"]
        if let timing = view.timingMs {
            parts.append(String(format: "%@ %+.0f ms (middle half %+.0f to %+.0f)",
                                view.role == .above ? "tip stops" : "lowest point", timing.median, timing.lowerQuarter, timing.upperQuarter))
            if let warning = view.timingWarning { parts.append("timing \(warning)") }
        }
        if let base = view.base, let middle = view.middle, let last = view.last, let spread = view.spread {
            parts.append(String(format: "bends %.0f° ±%.1f, %.0f° ±%.1f, %.0f° ±%.1f, spread %.0f° ±%.1f",
                                base.mean, base.spread, middle.mean, middle.spread, last.mean, last.spread, spread.mean, spread.spread))
        }
        if let cue = view.cueMinusClickMs {
            parts.append(String(format: "cue lands %+.0f ms from the click (middle half %+.0f to %+.0f)", cue.median, cue.lowerQuarter, cue.upperQuarter))
        }
        if let posture = view.atClick, let base = posture.base, let middle = posture.middle, let last = posture.last, let spread = posture.spread {
            parts.append(String(format: "at the click: bends %.0f° ±%.1f, %.0f° ±%.1f, %.0f° ±%.1f, spread %.0f° ±%.1f",
                                base.mean, base.spread, middle.mean, middle.spread, last.mean, last.spread, spread.mean, spread.spread))
        }
        return parts.joined(separator: "; ")
    }

    private func clickLine(_ clicks: SessionReport.Clicks, presses: Int) -> String {
        var parts = ["click heard at \(clicks.heard) of \(presses)"]
        if let offset = clicks.offsetMs {
            parts.append(String(format: "click %+.1f ms from the electrical press (spread %.1f, middle half %+.1f to %+.1f)",
                                offset.median, offset.spread, offset.lowerQuarter, offset.upperQuarter))
        }
        if let clack = clicks.clackAfterClickMs {
            parts.append(String(format: "clack %.1f ms after the click (spread %.1f)", clack.median, clack.spread))
        }
        return parts.joined(separator: "; ")
    }
}

/// The keyboard's stored keymap against the firmware files: every difference by position, and Apply, which is the
/// only way the Mac writes the keyboard.
struct KeymapView: View {
    let station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Keymap").font(.headline)
                Text(station.keymapNote).foregroundStyle(.secondary)
                Spacer()
                Button("Compare with the firmware files") { Task { await station.compareKeymap() } }
                    .disabled(station.keymapBusy)
                if let differences = station.keymapDifferences, !differences.isEmpty {
                    Button("Apply \(differences.count) change\(differences.count == 1 ? "" : "s")") { Task { await station.applyKeymap() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(station.keymapBusy)
                }
            }
            ForEach(Array((station.keymapDifferences ?? []).enumerated()), id: \.offset) { _, difference in
                Text("\(difference.layerName) layer, \(difference.position): \(difference.liveName) becomes \(difference.wantedName)")
                    .font(.footnote.monospaced())
            }
        }
    }
}
