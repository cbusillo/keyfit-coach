import SwiftUI

@main
struct KeyFitVisionApp: App {
    @State private var model = HandModel()

    var body: some Scene {
        WindowGroup {
            StatusView(model: model)
        }
        .defaultSize(width: 520, height: 260)

        // Hand data arrives only while the app has an immersive space open. It shows nothing: the room stays as it is.
        ImmersiveSpace(id: HandModel.spaceID) {
            Color.clear
                .onAppear { model.spaceOpened() }
                .onDisappear { model.spaceClosed() }
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
    }
}

struct StatusView: View {
    @Bindable var model: HandModel
    @Environment(\.openImmersiveSpace) private var openSpace
    @Environment(\.dismissImmersiveSpace) private var dismissSpace
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("KeyFit Vision").font(.title2.bold())
            Text(model.status).font(.body.monospacedDigit())
            Text(model.linkNote).font(.footnote).foregroundStyle(.secondary)
            Button(model.wantsTracking ? "Stop" : "Start") { model.wantsTracking.toggle() }
        }
        .padding(32)
        // The Mac asks for tracking over the link; the space is opened or closed here, where SwiftUI allows it. The
        // system closes the space when the headset comes off, so each return to the front asks again.
        .onChange(of: phase) { model.phaseChanged("\(phase)") }
        .task(id: model.spaceRequest) {
            if model.wantsTracking, !model.spaceOpen {
                switch await openSpace(id: HandModel.spaceID) {
                case .opened: break
                case .userCancelled: model.note("the space was declined on the headset")
                case .error: model.note("the space could not open")
                @unknown default: break
                }
            } else if !model.wantsTracking, model.spaceOpen {
                await dismissSpace()
            }
        }
    }
}
