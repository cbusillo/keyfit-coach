import Foundation

/// What the camera should do. Launch arguments can set every field, so an agent can run a device without touching it:
/// `-lens wide|ultraWide|telephoto|dual|dualWide|triple -fps 120 -shutter 0.002 -iso 800 -zoom 1.5 -pickup 0.5 -autostart`.
struct CaptureSettings: Codable, Equatable, Sendable {
    var lens: Lens = .wide
    var framesPerSecond = 60
    /// Locked exposure duration in seconds; nil leaves exposure automatic.
    var shutter: Double?
    /// Locked ISO; used only with a locked shutter. Nil keeps the current ISO.
    var iso: Double?
    var zoom = 1.0
    /// How sure the hand detector must be to pick up a hand that is not yet tracked. Keeping a tracked hand uses its
    /// own thresholds, which this does not change.
    var pickUp = 0.7
    var autostart = false

    enum Lens: String, Codable, CaseIterable, Sendable {
        case wide, ultraWide, telephoto, dual, dualWide, triple

        var name: String {
            switch self {
            case .wide: "Wide 1×"
            case .ultraWide: "Ultra Wide 0.5×"
            case .telephoto: "Telephoto"
            case .dual: "Dual"
            case .dualWide: "Dual Wide"
            case .triple: "Triple"
            }
        }
    }

    init() {}

    init(arguments: [String]) {
        func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
            return arguments[index + 1]
        }
        if let lens = value("-lens").flatMap(Lens.init(rawValue:)) { self.lens = lens }
        if let fps = value("-fps").flatMap(Int.init) { framesPerSecond = fps }
        shutter = value("-shutter").flatMap(Double.init)
        iso = value("-iso").flatMap(Double.init)
        if let zoom = value("-zoom").flatMap(Double.init) { self.zoom = zoom }
        if let pickUp = value("-pickup").flatMap(Double.init) { self.pickUp = pickUp }
        autostart = arguments.contains("-autostart")
    }
}
