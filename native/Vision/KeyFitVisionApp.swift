import KeyFitKit
import RealityKit
import SwiftUI
import simd

@main
struct KeyFitVisionApp: App {
    @State private var model = HandModel()

    var body: some SwiftUI.Scene {
        WindowGroup {
            StatusView(model: model)
        }
        .defaultSize(width: 1000, height: 760)

        // Hand data arrives only while the app has an immersive space open. The room stays as it is; drawn in it are the lit
        // key, on the real keyboard once each half is placed, and the keyboard picture, low beyond the hands.
        ImmersiveSpace(id: HandModel.spaceID) {
            RealityView { content, attachments in
                content.add(model.overlay.root)
                if let picture = attachments.entity(for: "keyboard") { content.add(picture) }
            } update: { _, attachments in
                model.overlay.update(drawing: model.drawing, screen: model.screen, poses: model.poses)
                guard let picture = attachments.entity(for: "keyboard") else { return }
                picture.isEnabled = model.picturePlace != nil && model.screen.wrists == nil
                guard let place = model.picturePlace else { return }
                picture.position = SIMD3(place.center.map(Float.init))
                picture.orientation = simd_quatf(angle: Float(place.yaw), axis: [0, 1, 0]) * simd_quatf(angle: -Float(PicturePlace.lean), axis: [1, 0, 0])
                picture.scale = SIMD3(repeating: 0.85)
            } attachments: {
                Attachment(id: "keyboard") {
                    if let drawing = model.drawing {
                        KeyboardPictureView(drawing: drawing, screen: model.screen).frame(width: 1000, height: 460).padding(20).glassBackgroundEffect()
                    }
                }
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
                TutorPanel(drawing: drawing, screen: model.screen, drawnElsewhere: model.picturePlace != nil) {
                    VStack(alignment: .leading, spacing: 8) {
                        NextStepBar(
                            screen: model.screen, begin: { model.ask("keyfit://begin?activity=\($0.rawValue)") }, stop: { model.ask("keyfit://halt") }
                        )
                        HStack {
                            Text(model.wristNote).font(.title3.monospacedDigit())
                            Spacer()
                            Text(model.placementNote).font(.footnote).foregroundStyle(.secondary)
                        }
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
