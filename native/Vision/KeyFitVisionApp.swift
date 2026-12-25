import KeyFitKit
import RealityKit
import SwiftUI

@main
struct KeyFitVisionApp: App {
    @State private var model = HandModel()

    var body: some SwiftUI.Scene {
        WindowGroup {
            StatusView(model: model)
        }
        .defaultSize(width: 1000, height: 760)

        // Hand data arrives only while the app has an immersive space open. The room stays as it is; the only thing
        // drawn in it is the lit key, on the real keyboard once each half is placed.
        ImmersiveSpace(id: HandModel.spaceID) {
            RealityView { content in
                content.add(model.overlay.root)
            } update: { _ in
                model.overlay.update(drawing: model.drawing, screen: model.screen, poses: model.poses)
            }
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

    private var statusRow: some View {
        HStack {
            Text(model.status).font(.footnote.monospacedDigit())
            Text(model.linkNote).font(.footnote).foregroundStyle(.secondary)
            Spacer()
            Button(model.wantsTracking ? "Pause hand tracking" : "Track hands") { model.wantsTracking.toggle() }.font(.footnote)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let drawing = model.drawing {
                // Everything that changes during a test sits in the panel's fixed bands, so the drawing keeps its size.
                TutorPanel(drawing: drawing, screen: model.screen) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 16) {
                            if model.screen.running {
                                // The Mac stops whatever runs, then the recording.
                                Button("Stop") {
                                    model.ask("keyfit://typing/stop")
                                    model.ask("keyfit://hold/stop")
                                    model.ask("keyfit://lesson/stop")
                                    model.ask("keyfit://thumb/stop")
                                    model.ask("keyfit://session/stop")
                                }
                            } else {
                                // A recorded session first, so the headset's hands are in it beside the cameras.
                                Button("Start a lesson") {
                                    model.ask("keyfit://session/start")
                                    model.ask("keyfit://lesson/start")
                                }
                                .buttonStyle(.borderedProminent)
                                Button("Test: Logi") { model.ask("keyfit://typing/start?keyboard=logi") }
                                Button("Test: split") { model.ask("keyfit://typing/start?keyboard=split") }
                                Button("Compare Shift") { model.ask("keyfit://hold/start?question=shift") }
                                Button("Compare Command") { model.ask("keyfit://hold/start?question=command") }
                            }
                            Spacer()
                            Text(model.placementNote).font(.footnote).foregroundStyle(.secondary)
                        }
                        statusRow
                    }
                }
            } else {
                Text("KeyFit Vision").font(.title2.bold())
                Text("Waiting for the KeyFit app on the Mac.").font(.title3)
                statusRow
            }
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
