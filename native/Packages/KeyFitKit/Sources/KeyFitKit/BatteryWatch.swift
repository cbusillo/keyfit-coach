import Foundation

/// Whether a device's battery needs a word: low, and not coming up. A phone at 5% on a charger, with its camera running, stayed at 5% for a
/// whole lesson, so "charging" alone is no comfort.
public struct BatteryWatch: Sendable {
    /// A lesson takes a few percent at most; this leaves room for one and for noticing.
    public static let lowPercent = 15.0
    /// On a charger it gets this long to gain something.
    public static let gainMs = 180_000.0

    public private(set) var percent: Double?
    public private(set) var charging = false
    private var sinceMs = 0.0
    private var fromPercent = 0.0
    private var gains = true

    public init() {}

    public mutating func add(percent: Double?, state: String?, ms: Double) {
        let nowCharging = state == "charging" || state == "full"
        guard let percent else { return self.percent = nil }
        if self.percent == nil || nowCharging != charging || percent > fromPercent {
            // Time to gain starts again when it is plugged in, and with every gain.
            sinceMs = ms
            fromPercent = percent
            gains = true
        } else if ms - sinceMs >= Self.gainMs {
            gains = false
        }
        // A gain is counted from its lowest.
        fromPercent = min(fromPercent, percent)
        self.percent = percent
        charging = nowCharging
    }

    /// Plain words for the person, nil when all is well.
    public func warning(_ name: String) -> String? {
        guard let percent, percent <= Self.lowPercent, !charging || !gains else { return nil }
        return "\(name) battery \(Int(percent))%" + (charging ? ", not gaining" : "")
    }
}
