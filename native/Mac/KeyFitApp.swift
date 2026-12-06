import KeyFitKit
import SwiftUI

@main
struct KeyFitApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("KeyFit", id: "main") {
            StationView(station: delegate.station)
                .frame(minWidth: 640, minHeight: 360)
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
}

struct StationView: View {
    @Bindable var station: Station

    var body: some View {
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
            Divider()
            Text("Cameras").font(.headline)
            if station.rows.isEmpty {
                Text("No camera approved yet. Approve an iPhone or iPad below.").foregroundStyle(.secondary)
            }
            ForEach(station.rows) { row in DeviceView(row: row, station: station) }
            if !station.candidates.isEmpty {
                Divider()
                Text("Waiting for approval").font(.headline)
                ForEach(station.candidates) { candidate in
                    HStack {
                        Text(candidate.model)
                        Spacer()
                        Button("Approve") { Task { await station.approve(candidate) } }
                    }
                }
            }
            Spacer()
            if !station.notice.isEmpty { Text(station.notice).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        .padding()
        .toolbar {
            Button("Look for devices", systemImage: "arrow.clockwise") { Task { await station.refreshCandidates() } }
        }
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
                Text(row.status).foregroundStyle(row.status == "tracking" ? .green : .secondary)
                Spacer()
                if let clock = row.clock {
                    Text(String(format: "clock ±%.1f ms", clock.errorMs)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
                if !row.connected, row.locked == false {
                    Button("Bring to front") { Task { await station.bringToFront(row) } }
                }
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
                    TextField("Shutter s", value: $row.wanted.shutter, format: .number).frame(width: 80)
                    TextField("ISO", value: $row.wanted.iso, format: .number).frame(width: 70)
                    Spacer()
                    Button(row.camera?.running == true ? "Apply" : "Start") { station.start(row) }
                    if row.camera?.running == true { Button("Stop") { station.stop(row) } }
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
