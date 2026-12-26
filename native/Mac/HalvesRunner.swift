import Foundation
import KeyFitKit
import SwiftUI

/// Keeps the two halves alike. Each has its own firmware, keymap and speeds, used while the cable is in it: this says when one is
/// behind, flashes the half with the cable, and copies the layout and speeds across. Everything here is a person's click.
extension Station {
    static let firmwareFolder = URL.applicationSupportDirectory.appendingPathComponent("KeyFit/firmware", isDirectory: true)
    /// Where the keyboard shows up in flashing mode.
    private nonisolated static let drive = URL(fileURLWithPath: "/Volumes/RPI-RP2", isDirectory: true)

    /// What the firmware files build, from the checkout the keyboard is drawn from.
    private func wantedBuild() -> UInt32? { firmwareRepository.flatMap { try? FirmwareBuild.of($0.appendingPathComponent("firmware/thumbfit")) } }

    /// The built firmware for a half, once `flash.sh` has made it from these very files.
    private func builtFirmware(for side: HandSides.Side) -> URL? {
        guard let wanted = halvesWanted else { return nil }
        let file = Self.firmwareFolder.appendingPathComponent("\(side.rawValue)-\(FirmwareBuild.name(wanted)).uf2")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// The Update button is there only when it can do its work.
    var canUpdate: Bool {
        guard let halves, let halvesWanted, halves.build != halvesWanted, !busy else { return false }
        return builtFirmware(for: halves.side) != nil
    }

    func readHalves() async {
        guard keyboardConnected else { halves = nil; return }
        halvesWanted = wantedBuild()
        switch await Task.detached(operation: { Result { try ViaKeyboard.halves() } }).value {
        case let .success(found):
            halves = found
            halvesNote = found == nil ? "This half's firmware is from before it could be updated from here." : halvesWanted.flatMap { found?.problem(wanted: $0) } ?? "Both halves match."
        case let .failure(error): halvesNote = "\(error)"
        }
    }

    func setSpeeds(pointer: Int, scroll: Int, leftBallScrolls: Bool) async {
        let result = await Task.detached { Result { try ViaKeyboard.setSpeeds(pointer: pointer, scroll: scroll, leftBallScrolls: leftBallScrolls) } }.value
        if case let .failure(error) = result { notice = "Could not set the speeds: \(error)" }
        recorder?.note("speeds", ["pointer": pointer, "scroll": scroll, "leftBallScrolls": leftBallScrolls])
        try? await Task.sleep(for: .milliseconds(1200))
        await readHalves()
    }

    /// Copies the layout and speeds of the half with the cable to the other one, and says whether they then match.
    func copyToOtherHalf() async -> Bool {
        do {
            try await Task.detached { try ViaKeyboard.copyToOtherHalf() }.value
            for _ in 0 ..< 20 {
                try await Task.sleep(for: .milliseconds(600))
                await readHalves()
                if let halves, halves.otherAnswers, halves.toCopy == 0, halves.sameKeymap, halves.sameSpeeds { return true }
            }
        } catch { notice = "Could not copy to the other half: \(error)" }
        return false
    }

    /// Flashes the half with the cable. Its keymap and speeds are kept: the build says so to VIA (`SKIP_VERSION` in flash.sh).
    func updateHalf() async {
        guard let side = halves?.side, let file = builtFirmware(for: side), let wanted = halvesWanted else { return }
        halvesBusy = true
        defer { halvesBusy = false }
        halvesNote = "Updating the \(side.rawValue) half. Leave the cable in."
        do {
            try await Task.detached { try ViaKeyboard.startUpdate() }.value
            try await wait(20, for: "The keyboard did not go into flashing mode.") { FileManager.default.fileExists(atPath: Self.drive.appendingPathComponent("INFO_UF2.TXT").path) }
            // The keyboard restarts as the last block lands, so the copy itself can end in an error.
            try? await Task.detached { try Data(contentsOf: file).write(to: Self.drive.appendingPathComponent("firmware.uf2")) }.value
            try await wait(20, for: "The keyboard did not come back. Unplug the cable and plug it in again.") { self.keyboardConnected }
            try await Task.sleep(for: .seconds(2))
            await readHalves()
            if halves?.build != wanted { halvesNote = "The \(side.rawValue) half still has older firmware." }
        } catch { halvesNote = "\(error)" }
    }

    private func wait(_ seconds: Int, for problem: String, until ready: () -> Bool) async throws {
        for _ in 0 ..< seconds * 5 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw ViaKeyboard.Failure(description: problem)
    }
}

/// Both halves' state, the speeds, and the left ball's trial.
struct HalvesView: View {
    let station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Keyboard halves").font(.headline)
                Text(station.halvesNote).foregroundStyle(.secondary)
                Spacer()
                if station.canUpdate, let side = station.halves?.side {
                    Button("Update the \(side.rawValue) half") { Task { await station.updateHalf() } }.buttonStyle(.borderedProminent)
                }
                if let halves = station.halves, halves.otherAnswers, !(halves.sameKeymap && halves.sameSpeeds) {
                    Button("Copy the \(halves.side.rawValue) half to the other") { Task { _ = await station.copyToOtherHalf() } }
                }
            }
            if let halves = station.halves {
                HStack(spacing: 24) {
                    Stepper("Pointer speed \(halves.pointerPercent)%", onIncrement: { set(halves, pointer: 5) }, onDecrement: { set(halves, pointer: -5) }).fixedSize()
                    Stepper("Scroll speed \(halves.scrollPercent)%", onIncrement: { set(halves, scroll: 2) }, onDecrement: { set(halves, scroll: -2) }).fixedSize()
                    Toggle("Left ball scrolls up and down (trial)", isOn: Binding(get: { halves.leftBallScrolls }, set: { set(halves, leftBall: $0) }))
                }
            }
        }
        .disabled(station.halvesBusy || station.busy)
        .task(id: station.keyboardConnected) { await station.readHalves() }
    }

    private func set(_ halves: Halves, pointer: Int = 0, scroll: Int = 0, leftBall: Bool? = nil) {
        Task { await station.setSpeeds(pointer: halves.pointerPercent + pointer, scroll: halves.scrollPercent + scroll, leftBallScrolls: leftBall ?? halves.leftBallScrolls) }
    }
}
