import KeyFitKit
import RealityKit
import SwiftUI

@main
struct KeyFitVisionApp: App {
    @State private var model = HandModel()

    var body: some SwiftUI.Scene {
        WindowGroup(id: HandModel.windowID) {
            StatusView(model: model)
        }
        .defaultSize(width: 1000, height: 760)

        // Hand data arrives only while the app has an immersive space open. The room stays as it is; the only thing
        // drawn in it is the lit key, on the real keyboard once each half is placed.
        ImmersiveSpace(id: HandModel.spaceID) {
            RealityView { content, _ in
                content.add(model.overlay.root)
                #if targetEnvironment(simulator)
                content.add(model.pretend.root)
                #endif
            } update: { content, attachments in
                model.overlay.update(drawing: model.drawing, screen: model.screen, poses: model.poses)
                guard let panel = attachments.entity(for: "slopecheck") else { return }
                panel.isEnabled = model.slopeCheck?.place != nil
                if let place = model.slopeCheck?.place { panel.transform = Transform(matrix: place) }
                guard panel.parent == nil else { return }
                #if targetEnvironment(simulator)
                model.pretend.root.addChild(panel)
                #else
                content.add(panel)
                #endif
            } attachments: {
                if let runner = model.slopeCheck {
                    Attachment(id: "slopecheck") {
                        SlopePanel(check: runner.check, start: runner.start, next: runner.next, stop: runner.close).glassBackgroundEffect()
                    }
                }
            }
            .task(id: model.slopeCheck == nil) { await model.standPanel() }
            .modifier(WindowAway(away: model.slopeCheck != nil && model.spaceStands, quietly: model.leavesQuietly, inFront: { model.windowInFront }) { model.phaseChanged("closed") })
            .onAppear { model.spaceOpened() }
            .onDisappear { model.spaceClosed() }
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
    }
}

/// Closes KeyFit's window while something is done at the desk, and brings it back after.
private struct WindowAway: ViewModifier {
    let away: Bool
    let quietly: Bool
    let inFront: () -> Bool
    let closed: () -> Void
    @State private var gone = false
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissImmersiveSpace) private var dismissSpace

    func body(content: Content) -> some View {
        content.task(id: away) {
            if away {
                // Closed while the system is still settling, right after a start, it takes the space along and leaves nothing on the screen.
                repeat {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                } while !inFront()
                dismissWindow(id: HandModel.windowID)
                gone = true
                closed()
            } else if gone {
                gone = false
                if quietly { await dismissSpace() } else { openWindow(id: HandModel.windowID) }
            }
        }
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
            if let seat = model.seat {
                SeatSetupView(setup: seat, stop: { model.ask("keyfit://halt") }, confirm: { model.ask("keyfit://posture/confirm") }, skip: { model.ask("keyfit://posture/skip") })
            } else if let drawing = model.drawing {
                // Everything that changes during a test sits in the panel's fixed bands, so the drawing keeps its size.
                TutorPanel(drawing: drawing, screen: model.screen) {
                    VStack(alignment: .leading, spacing: 8) {
                        NextStepBar(
                            screen: model.screen, begin: { model.ask("keyfit://begin?activity=\($0.rawValue)") }, stop: { model.ask("keyfit://halt") },
                            setAside: model.screen.canSetAside == true ? { model.ask("keyfit://lesson/setaside") } : nil,
                            count: model.screen.asksToCount == true ? { model.ask("keyfit://lesson/count") } : nil,
                            comfort: model.screen.asksComfort == true ? { model.ask("keyfit://arrows/comfort?yes=\($0 ? 1 : 0)") } : nil,
                            position: { model.ask("keyfit://posture/show") }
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
        .onChange(of: phase, initial: true) {
            model.phaseChanged("\(phase)")
            // The window was closed: nothing of KeyFit's stays in the room, and no hands are read. The space would outlive it.
            // Opening KeyFit again, by hand or from the Mac's Start, brings the window back, and the space with it.
            // During the check in the room the window is away on purpose.
            if phase == .background, model.slopeCheck == nil { Task { await dismissSpace() } }
        }
        .task(id: model.spaceRequest) {
            if model.wantsTracking, !model.spaceOpen {
                // Asked for twice at once, as when the window opens and comes to the front, the second is refused while the first is under way.
                guard !model.askingForSpace else { return }
                model.askingForSpace = true
                // Not in this task: the next request would cancel it before the answer is in.
                Task {
                    let answer = await openSpace(id: HandModel.spaceID)
                    model.askingForSpace = false
                    switch answer {
                    case .opened: model.spaceStands = true
                    case .userCancelled: model.note("the space was declined on the headset")
                    case .error: model.spaceFailed()
                    @unknown default: break
                    }
                }
            } else if !model.wantsTracking, model.spaceOpen {
                await dismissSpace()
            }
        }
    }
}
