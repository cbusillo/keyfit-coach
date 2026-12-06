import Foundation

/// What the camera should do. Launch arguments can set every field, so an agent can run a device without touching it:
/// `-lens wide|ultraWide|telephoto|dual|dualWide|triple -fps 120 -shutter 0.002 -iso 800 -zoom 1.5 -pickup 0.5 -focus 0.6
/// -autostart`.
public struct CaptureSettings: Codable, Equatable, Sendable {
    public var lens: Lens = .wide
    public var framesPerSecond = 60
    /// Locked exposure duration in seconds; nil leaves exposure automatic.
    public var shutter: Double?
    /// Locked ISO; used only with a locked shutter. Nil keeps the current ISO.
    public var iso: Double?
    public var zoom = 1.0
    /// Focus locked at this lens position (0 near to 1 far); nil leaves autofocus running. Autofocus follows what is
    /// nearest or largest, such as hands coming and going over the keys, so a fixtured camera locks it.
    public var focus: Double?
    /// How sure the hand detector must be to pick up a hand that is not yet tracked. Keeping a tracked hand uses its
    /// own thresholds, which this does not change.
    public var pickUp = 0.7
    public var autostart = false
    /// The live preview's width in pixels and JPEG quality (0 to 1), made off the tracking path. Measured on December
    /// 6 at 15 a second: 640 px at 0.7 (67 KB) arrived as fast as 320 px, with tracking unchanged; 1280 px (197 KB)
    /// was more than the link carries and put every message from the device seconds behind.
    public var previewWidth = 640.0
    public var previewQuality = 0.7
    /// The part of the frame the hand tracker looks at, [x, y, width, height] in picture coordinates; nil for the
    /// whole frame. The tracker shrinks what it is given, so a crop around the keyboard makes the hands larger in
    /// its input. Hands are always reported in whole-frame coordinates.
    public var trackCrop: [Double]?
    /// Hide the device's own preview and dim its screen while running, to save power. The screen comes back when
    /// the camera stops.
    public var dimScreen = false
    /// Run the hand tracker; off only to measure what tracking costs.
    public var track = true
    /// Steady tracking at most this many frames a second; nil tracks every frame the tracker can take. Tracking is
    /// the large power draw (December 6: tracking off stopped the iPhone draining on its charger).
    public var trackRate: Double?
    /// Keep the last frames in a buffer and, for each key press the Mac relays, track the frames from `[0]` ms
    /// before to `[1]` ms after it at full rate. Nil for none.
    public var pressWindow: [Double]?
    /// The width the buffered frames are kept at; landmarks still come back in whole-frame coordinates.
    public var bufferWidth = 960.0
    /// Record sound onsets (switch clicks) alongside the video. Off unless asked for.
    public var sound = false

    public enum Lens: String, Codable, CaseIterable, Sendable {
        case wide, ultraWide, telephoto, dual, dualWide, triple

        public var name: String {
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

    public init() {}

    public init(arguments: [String]) {
        func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
            return arguments[index + 1]
        }
        if let lens = value("-lens").flatMap(Lens.init(rawValue:)) { self.lens = lens }
        if let fps = value("-fps").flatMap(Int.init) { framesPerSecond = fps }
        shutter = value("-shutter").flatMap(Double.init)
        iso = value("-iso").flatMap(Double.init)
        if let zoom = value("-zoom").flatMap(Double.init) { self.zoom = zoom }
        focus = value("-focus").flatMap(Double.init)
        if let width = value("-previewWidth").flatMap(Double.init) { previewWidth = width }
        if let quality = value("-previewQuality").flatMap(Double.init) { previewQuality = quality }
        if let dim = value("-dimScreen") { dimScreen = dim == "true" }
        if let track = value("-track") { self.track = track != "false" }
        trackRate = value("-trackRate").flatMap(Double.init)
        pressWindow = value("-pressWindow").map { $0.split(separator: ",").compactMap { Double($0) } }.flatMap { $0.count == 2 ? $0 : nil }
        if let width = value("-bufferWidth").flatMap(Double.init) { bufferWidth = width }
        trackCrop = value("-trackCrop").map { $0.split(separator: ",").compactMap { Double($0) } }.flatMap { $0.count == 4 ? $0 : nil }
        if let pickUp = value("-pickup").flatMap(Double.init) { self.pickUp = pickUp }
        if let sound = value("-sound") { self.sound = sound == "true" }
        autostart = arguments.contains("-autostart")
    }
}
