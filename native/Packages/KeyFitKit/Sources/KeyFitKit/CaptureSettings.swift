import Foundation

/// What the camera should do. Launch arguments can set every field, so an agent can run a device without touching it:
/// `-lens wide|ultraWide|telephoto|dual|dualWide|triple -fps 120 -shutter 0.002 -iso 800 -zoom 1.5 -pickup 0.5 -focus 0.6
/// -autostart`.
public struct CaptureSettings: Codable, Equatable, Sendable {
    public var lens: Lens = .wide
    public var framesPerSecond = 30
    /// Locked exposure duration in seconds; nil leaves exposure automatic.
    public var shutter: Double?
    /// Locked ISO; used only with a locked shutter. Nil keeps the current ISO.
    public var iso: Double?
    public var zoom = 1.0
    /// A 4:3 picture instead of 16:9: as wide, a third taller. From above the keys it is what brings the forearms in.
    public var tall = false
    /// Mounted the other way round: the picture is turned by half a turn before anything looks at it.
    public var turned = false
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
    /// Measure focus sharpness every 30 frames, only when asked: it is a full-resolution pass on the CPU, about a
    /// tenth of the camera app's CPU (December 6).
    public var measureSharpness = false
    /// Give the tracker the frame shrunk to this width; nil gives it the full frame. MediaPipe converts every frame
    /// it is given on the CPU, which was a fifth of the app's CPU at 1080p (profile, December 6).
    public var trackWidth: Double?
    /// Record sound onsets (switch clicks) alongside the video. Off unless asked for.
    public var sound = false
    /// Which hand tracker runs: MediaPipe, the same models as Core ML on the Neural Engine, or both on the same
    /// frames for the parity check (each frame then arrives twice, once per engine).
    public var engine = Engine.mediaPipe

    public enum Engine: String, Codable, CaseIterable, Sendable {
        case mediaPipe, neural, both
    }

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

    /// What to come back with next time: how it was aimed, not what an experiment set. A camera on the person keeps its picture's size too, since
    /// its pictures are compared with earlier ones.
    public func remembered(watchesHands: Bool) -> CaptureSettings {
        var kept = CaptureSettings()
        (kept.lens, kept.zoom, kept.framesPerSecond) = (lens, zoom, framesPerSecond)
        if !watchesHands { (kept.track, kept.previewWidth, kept.previewQuality) = (track, previewWidth, previewQuality) }
        return kept
    }

    public struct Format: Equatable, Sendable {
        public var width: Int
        public var height: Int
        public var maxFps: Double

        public init(width: Int, height: Int, maxFps: Double) { (self.width, self.height, self.maxFps) = (width, height, maxFps) }

        public var isTall: Bool { width * 3 == height * 4 }
    }

    /// Which of a camera's formats to run: the widest no wider than `width` that is quick enough, in the shape asked for where there is one,
    /// else the quickest of all. nil only when there are none.
    public func pick(_ formats: [Format], width: Int) -> Int? {
        let fit = formats.indices.filter { formats[$0].maxFps >= Double(framesPerSecond) && formats[$0].width <= width }
        let shaped = fit.filter { formats[$0].isTall == tall }
        return (shaped.isEmpty ? fit : shaped).max { formats[$0].width < formats[$1].width } ?? formats.indices.max { formats[$0].maxFps < formats[$1].maxFps }
    }

    private enum CodingKeys: String, CodingKey {
        case lens, framesPerSecond, shutter, iso, zoom, tall, turned, focus, pickUp, autostart, previewWidth, previewQuality, trackCrop, dimScreen, track, trackRate, pressWindow, bufferWidth, sound, measureSharpness, trackWidth, engine
    }

    /// Every field is optional on the wire and falls back to its default, so a Mac and a device built from different
    /// versions still understand each other: on December 6 a new field with a default made an older headset
    /// drop every start, because synthesized decoding requires every key.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try container.decodeIfPresent(Lens.self, forKey: .lens) { lens = value }
        if let value = try container.decodeIfPresent(Int.self, forKey: .framesPerSecond) { framesPerSecond = value }
        if let value = try container.decodeIfPresent(Double.self, forKey: .shutter) { shutter = value }
        if let value = try container.decodeIfPresent(Double.self, forKey: .iso) { iso = value }
        if let value = try container.decodeIfPresent(Double.self, forKey: .zoom) { zoom = value }
        if let value = try container.decodeIfPresent(Bool.self, forKey: .tall) { tall = value }
        if let value = try container.decodeIfPresent(Bool.self, forKey: .turned) { turned = value }
        if let value = try container.decodeIfPresent(Double.self, forKey: .focus) { focus = value }
        if let value = try container.decodeIfPresent(Double.self, forKey: .pickUp) { pickUp = value }
        if let value = try container.decodeIfPresent(Bool.self, forKey: .autostart) { autostart = value }
        if let value = try container.decodeIfPresent(Double.self, forKey: .previewWidth) { previewWidth = value }
        if let value = try container.decodeIfPresent(Double.self, forKey: .previewQuality) { previewQuality = value }
        if let value = try container.decodeIfPresent([Double].self, forKey: .trackCrop) { trackCrop = value }
        if let value = try container.decodeIfPresent(Bool.self, forKey: .dimScreen) { dimScreen = value }
        if let value = try container.decodeIfPresent(Bool.self, forKey: .track) { track = value }
        if let value = try container.decodeIfPresent(Double.self, forKey: .trackRate) { trackRate = value }
        if let value = try container.decodeIfPresent([Double].self, forKey: .pressWindow) { pressWindow = value }
        if let value = try container.decodeIfPresent(Double.self, forKey: .bufferWidth) { bufferWidth = value }
        if let value = try container.decodeIfPresent(Bool.self, forKey: .measureSharpness) { measureSharpness = value }
        if let value = try container.decodeIfPresent(Double.self, forKey: .trackWidth) { trackWidth = value }
        if let value = try container.decodeIfPresent(Bool.self, forKey: .sound) { sound = value }
        if let value = try? container.decodeIfPresent(Engine.self, forKey: .engine) { engine = value }
    }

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
        if let tall = value("-tall") { self.tall = tall == "true" }
        if let turned = value("-turned") { self.turned = turned == "true" }
        focus = value("-focus").flatMap(Double.init)
        if let width = value("-previewWidth").flatMap(Double.init) { previewWidth = width }
        if let quality = value("-previewQuality").flatMap(Double.init) { previewQuality = quality }
        if let dim = value("-dimScreen") { dimScreen = dim == "true" }
        if let track = value("-track") { self.track = track != "false" }
        trackRate = value("-trackRate").flatMap(Double.init)
        pressWindow = value("-pressWindow").map { $0.split(separator: ",").compactMap { Double($0) } }.flatMap { $0.count == 2 ? $0 : nil }
        if let width = value("-bufferWidth").flatMap(Double.init) { bufferWidth = width }
        if let measure = value("-measureSharpness") { measureSharpness = measure == "true" }
        trackWidth = value("-trackWidth").flatMap(Double.init)
        trackCrop = value("-trackCrop").map { $0.split(separator: ",").compactMap { Double($0) } }.flatMap { $0.count == 4 ? $0 : nil }
        if let pickUp = value("-pickup").flatMap(Double.init) { self.pickUp = pickUp }
        if let sound = value("-sound") { self.sound = sound == "true" }
        if let engine = value("-engine").flatMap(Engine.init(rawValue:)) { self.engine = engine }
        autostart = arguments.contains("-autostart")
    }
}
