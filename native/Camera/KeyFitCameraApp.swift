import SwiftUI

@main
struct KeyFitCameraApp: App {
    @State private var model = CameraModel()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
        }
    }
}

struct ContentView: View {
    @Bindable var model: CameraModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.dimmed {
                // Nothing drawn while dimmed: the preview and its hand overlay redraw every tracked frame.
                Color.black
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                PreviewView(session: model.engine.session, hand: model.running ? model.hand : nil, showsNoHand: model.running) { point in
                    model.engine.mark(label: model.markLabel, point: point)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
            }
            Text(model.status).font(.footnote.monospacedDigit())
            controls
        }
        .padding()
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { model.brighten() })
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Lens", selection: $model.settings.lens) {
                    ForEach(model.availableLenses, id: \.self) { Text($0.name).tag($0) }
                }
                Picker("Frames a second", selection: $model.settings.framesPerSecond) {
                    ForEach([30, 60, 120, 240], id: \.self) { Text("\($0) fps").tag($0) }
                }
                Spacer()
                Button(model.running ? "Stop" : "Start") { model.running ? model.stop() : model.startHere() }
                    .buttonStyle(.borderedProminent)
            }
            HStack {
                Text("Zoom \(model.settings.zoom, specifier: "%.1f")")
                Slider(value: $model.settings.zoom, in: 1...6, step: 0.1)
            }
            HStack {
                Toggle("Lock shutter", isOn: Binding(
                    get: { model.settings.shutter != nil },
                    set: { model.settings.shutter = $0 ? 0.002 : nil }
                ))
                .fixedSize()
                if let shutter = model.settings.shutter {
                    Text("1/\(Int((1 / shutter).rounded())) s")
                    Slider(value: Binding(get: { log10(1 / shutter) }, set: { model.settings.shutter = 1 / pow(10, $0) }), in: 1.5...3.6)
                }
            }
            HStack {
                Text("Tap the picture to mark:")
                TextField("key", text: $model.markLabel).textFieldStyle(.roundedBorder).frame(maxWidth: 160)
            }
        }
        .onChange(of: model.settings) { model.apply() }
    }
}
