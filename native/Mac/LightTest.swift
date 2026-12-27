import AppKit
import KeyFitKit
import SwiftUI

/// Trying the keyboard's lights by hand: a click on a key of the picture lights it, the ones left dark as faulty too. A fault can need the
/// other lights on to show, so those can be lit as well. Everything goes dark again, and the faulty ones stay so, when it is closed.
struct LightTest: Equatable {
    enum Color: String, CaseIterable {
        case red, green, blue, white

        var sent: LEDSender.Color { (self == .red || self == .white ? 200 : 0, self == .green || self == .white ? 200 : 0, self == .blue || self == .white ? 200 : 0) }
        var shown: UInt32 { self == .red ? 0xFF453A : self == .green ? 0x32D74B : self == .blue ? 0x409CFF : 0xFFFFFF }
    }

    var keys: Set<String> = []
    var color = Color.blue
    var others = true
}

extension Station {
    func openLightTest() {
        guard !busy, activityTask == nil, ledWatch == nil else { return }
        ledSender.reset()
        lightTest = LightTest()
        showLightTest()
    }

    func closeLightTest() {
        guard lightTest != nil else { return }
        lightTest = nil
        // Straight past the choice to follow the screen: dark first, whatever comes after.
        ledSender.want([:])
        updateLEDs()
    }

    /// Kept within the power limit by the sender, as every light is.
    func showLightTest() {
        guard let test = lightTest else { return }
        var colors: [Int: LEDSender.Color] = [:]
        let faulty = ledFaults?.indices ?? []
        // As dim as the camera check has them.
        if test.others { for index in ledMap.values where !faulty.contains(index) { colors[index] = (6, 6, 6) } }
        for key in test.keys { if let index = ledMap[key] { colors[index] = test.color.sent } }
        ledSender.want(colors, all: true)
    }

    /// What the person saw, beside the camera's own readings: `led-looks.jsonl` in the sessions folder.
    func sawLight(_ what: String) {
        guard let test = lightTest, !test.keys.isEmpty else { return }
        let keys = test.keys.sorted()
        append(["at": ISO8601DateFormatter().string(from: Date()), "keys": keys, "names": keys.map(lightName), "leds": keys.compactMap { ledMap[$0] },
                "color": test.color.rawValue, "othersOn": test.others, "saw": what], to: "led-looks.jsonl")
    }

    func lightName(_ key: String) -> String {
        drawing?.keys.first { $0.id == key }.map { label(row: $0.row, col: $0.col, layer: 0).components(separatedBy: " / ")[0] } ?? key
    }
}

struct LightTestView: View {
    let station: Station
    @State private var saved = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Key lights").font(.headline)
                Text(station.ledNote).foregroundStyle(.secondary)
                Spacer()
                Button(station.lightTest == nil ? "Try lights" : "Done") { station.lightTest == nil ? station.openLightTest() : station.closeLightTest() }
                    .disabled(station.busy || station.ledWatch != nil)
                Button("Check every light with the iPhone (5 minutes)") {
                    Task { await station.runBringUp(device: "iPhone", build: station.ledFaults?.build ?? "unnamed", indices: Array(0 ..< LEDSender.count)) }
                }
                .disabled(station.busy || station.ledWatch != nil)
            }
            if let test = station.lightTest, let drawing = station.drawing {
                choices
                KeyboardPictureView(drawing: drawing, screen: picture(test)) { (key: String) in light(key) }.frame(height: 340)
                answers(test)
            }
        }
        .onDisappear { station.closeLightTest() }
    }

    private var choices: some View {
        HStack(spacing: 16) {
            Picker("Color", selection: change(\LightTest.color)) {
                ForEach(LightTest.Color.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            .pickerStyle(.segmented).fixedSize()
            Toggle("Other lights on", isOn: change(\LightTest.others))
        }
    }

    /// Shift adds a key to those lit, as it does in any list.
    private func light(_ key: String) {
        guard let test = station.lightTest else { return }
        station.lightTest?.keys = NSEvent.modifierFlags.contains(.shift) ? test.keys.symmetricDifference([key]) : [key]
        saved = ""
        station.showLightTest()
    }

    private func answers(_ test: LightTest) -> some View {
        HStack {
            if test.keys.isEmpty {
                Text("Click a key to light it. Shift-click adds another. Faulty lights stay off until clicked.").foregroundStyle(.secondary)
            } else {
                Text(test.keys.sorted().map { station.lightName($0) }.joined(separator: " and "))
                ForEach(["Right", "Wrong color", "Flashing", "Dark"], id: \.self) { what in
                    Button(what) {
                        station.sawLight(what)
                        saved = what
                    }
                }
                if !saved.isEmpty { Text("Saved: \(saved)").foregroundStyle(.secondary) }
            }
        }
    }

    private func change<Value>(_ path: WritableKeyPath<LightTest, Value>) -> Binding<Value> {
        Binding(get: { (station.lightTest ?? LightTest())[keyPath: path] }, set: {
            station.lightTest?[keyPath: path] = $0
            saved = ""
            station.showLightTest()
        })
    }

    private func picture(_ test: LightTest) -> TutorScreen {
        var screen = station.screen
        screen.targets = test.keys.sorted()
        screen.targetColors = Dictionary(uniqueKeysWithValues: test.keys.map { ($0, test.color.shown) })
        screen.dimTargets = []
        screen.otherTargets = []
        screen.result = nil
        screen.layer = ""
        return screen
    }
}
