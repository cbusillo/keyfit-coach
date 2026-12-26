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
            // A speed just clicked and not sent yet stays on show.
            halves = found
            if let speeds = speedsToSend { halves?.take(speeds) }
            halvesNote = found.map { $0.problem(wanted: halvesWanted) ?? "Both halves match." } ?? "This half's firmware is from before it could be updated from here."
        case let .failure(error):
            // Never judged by what it said before.
            halves = nil
            halvesNote = "\(error)"
        }
    }

    /// Each click changes what is on show at once; the last of several quick ones is what gets sent.
    func setSpeeds(pointer: Int = 0, scroll: Int = 0, leftBallScrolls: Bool? = nil) {
        guard let now = halves else { return }
        let speeds = Halves.Speeds(pointer: now.pointerPercent + pointer, scroll: now.scrollPercent + scroll, leftBallScrolls: leftBallScrolls ?? now.leftBallScrolls)
        halves?.take(speeds)
        speedsToSend = speeds
        speedsTask?.cancel()
        speedsTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, let speeds = speedsToSend else { return }
            speedsToSend = nil
            let result = await Task.detached { Result { try ViaKeyboard.setSpeeds(pointer: speeds.pointer, scroll: speeds.scroll, leftBallScrolls: speeds.leftBallScrolls) } }.value
            if case let .failure(error) = result { notice = "Could not set the speeds: \(error)" }
            recorder?.note("speeds", ["pointer": speeds.pointer, "scroll": speeds.scroll, "leftBallScrolls": speeds.leftBallScrolls])
            // The other half is asked once a second.
            try? await Task.sleep(for: .milliseconds(1300))
            if !Task.isCancelled { await readHalves() }
        }
    }

    /// Copies the layout and speeds of the `side` half to the other one, and says whether they then match.
    func copyToOtherHalf(from side: HandSides.Side) async -> Bool {
        do {
            try await Task.detached { try ViaKeyboard.copyToOtherHalf(from: side) }.value
            for _ in 0 ..< 10 {
                // Long enough for the other half to have been asked again.
                try await Task.sleep(for: .milliseconds(1100))
                await readHalves()
                guard let halves, halves.side == side else { return false }
                // The other half says what it now has up to a second after it took it, so one "not yet" is no answer.
                if halves.otherAnswers, halves.toCopy == 0, halves.sameKeymap, halves.sameSpeeds { return true }
            }
        } catch { notice = "Could not copy to the other half: \(error)" }
        return false
    }

    /// Flashes the half with the cable. Its keymap and speeds are kept: the build says so to VIA (`SKIP_VERSION` in flash.sh).
    func updateHalf() async {
        guard let side = halves?.side, let file = builtFirmware(for: side), let wanted = halvesWanted else { return }
        let drive = Self.drive, info = drive.appendingPathComponent("INFO_UF2.TXT").path
        guard !FileManager.default.fileExists(atPath: drive.path) else {
            halvesNote = "Another board is in flashing mode. Unplug it first."
            return
        }
        halvesBusy = true
        defer { halvesBusy = false }
        halvesNote = "Updating the \(side.rawValue) half. Leave the cable in."
        do {
            try await Task.detached { try ViaKeyboard.startUpdate(of: side) }.value
            try await wait(20, for: "The keyboard did not go into flashing mode.") { FileManager.default.fileExists(atPath: info) }
            // The keyboard restarts as the last block lands, so the copy itself can end in an error.
            try? await Task.detached { try Data(contentsOf: file).write(to: drive.appendingPathComponent("firmware.uf2")) }.value
            try await wait(20, for: "The keyboard did not come back. Unplug the cable and plug it in again.") { !FileManager.default.fileExists(atPath: drive.path) && self.keyboardConnected }
            try await Task.sleep(for: .seconds(2))
            await readHalves()
            if halves?.build != wanted || halves?.side != side { halvesNote = "The \(side.rawValue) half still has older firmware." }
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
                Text("Speeds and halves").font(.headline)
                Text(station.halvesNote).foregroundStyle(.secondary)
                Spacer()
                if station.canUpdate, let side = station.halves?.side {
                    Button("Update the \(side.rawValue) half") { Task { await station.updateHalf() } }.buttonStyle(.borderedProminent)
                }
                if let halves = station.halves, halves.otherAnswers, !(halves.sameKeymap && halves.sameSpeeds) {
                    Button("Copy the \(halves.side.rawValue) half to the other") { Task { if await !station.copyToOtherHalf(from: halves.side) { station.halvesNote = "The other half did not take it." } } }
                }
            }
            if let halves = station.halves {
                HStack(spacing: 24) {
                    Stepper("Pointer speed \(halves.pointerPercent)%", onIncrement: { station.setSpeeds(pointer: 5) }, onDecrement: { station.setSpeeds(pointer: -5) }).fixedSize()
                    Stepper("Scroll speed \(halves.scrollPercent)%", onIncrement: { station.setSpeeds(scroll: 2) }, onDecrement: { station.setSpeeds(scroll: -2) }).fixedSize()
                    Toggle("Left ball scrolls up and down (trial)", isOn: Binding(get: { halves.leftBallScrolls }, set: { station.setSpeeds(leftBallScrolls: $0) }))
                }
            }
        }
        .disabled(station.halvesBusy || station.busy)
        .task(id: station.keyboardConnected) {
            await station.readHalves()
            // A keyboard just plugged in has not asked its other half yet.
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { await station.readHalves() }
        }
    }
}
