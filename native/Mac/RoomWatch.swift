import Foundation
import KeyFitKit

/// Whether a lesson was typed standing, told by the room behind the person (RoomView in KeyFitKit). Until it has proved itself on new lessons it
/// only writes down what it says: `keyfit://posture/room?trust=1` lets it decide.
extension Station {
    private static let roomLooks = 20
    private var roomViewsURL: URL { sessionsRoot.appendingPathComponent("room-views.json") }
    private var roomViews: [RoomView] { (try? Data(contentsOf: roomViewsURL)).flatMap { try? JSONDecoder().decode([RoomView].self, from: $0) } ?? [] }

    /// Off, no lesson saved counts as standing or sitting either, whoever wrote it down.
    var trustsRoom: Bool {
        get { UserDefaults.standard.bool(forKey: "trustsRoom") }
        set { UserDefaults.standard.set(newValue, forKey: "trustsRoom") }
    }

    /// nil when it cannot be told, or is not trusted yet.
    var standsNow: Bool? { trustsRoom ? roomTally?.isStanding : nil }

    func startRoom() {
        roomTally = RoomView.Tally(kept: roomViews)
        roomLookMs = 0
    }

    /// The first looks close together, so it is known early on; the others spread over the lesson. Worked out beside everything else.
    func lookAtRoom(_ row: DeviceRow) {
        guard currentActivity == .lesson, !roomBusy, let tally = roomTally, tally.count < Self.roomLooks, let jpeg = row.picture,
              Self.nowMs - roomLookMs > (tally.count < 5 ? 1000 : 20_000) else { return }
        roomBusy = true
        roomLookMs = Self.nowMs
        let tilt = row.pictureTilt
        Task { [weak self] in
            let after = await Task.detached(priority: .utility) { () -> RoomView.Tally in
                var after = tally
                if let view = RoomView(jpeg: jpeg, tilt: tilt) { after.add(view) }
                return after
            }.value
            guard let self else { return }
            roomBusy = false
            // A new lesson has begun meanwhile.
            if roomTally?.count == tally.count { roomTally = after }
        }
    }

    /// At a lesson's end: what the room says, and how it looks from this position, for next time.
    func endRoom() -> Bool? {
        guard let tally = roomTally else { return nil }
        let says = tally.isStanding
        recorder?.note("room", ["standing": says ?? NSNull(), "looks": tally.count, "tilt": tally.tilt ?? NSNull(), "fits": tally.numbers])
        if let says, let view = tally.view(standing: says), let data = try? JSONEncoder().encode(RoomView.keeping(roomViews, view)) { try? data.write(to: roomViewsURL, options: [.atomic]) }
        return says
    }
}
