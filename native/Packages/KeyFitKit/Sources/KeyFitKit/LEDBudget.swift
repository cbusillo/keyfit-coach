/// Keeps the keyboard's LEDs within what its USB half can power. On December 6 all 98 LEDs at 40 of 255 on each
/// color (a total of 11,760) made the USB half blink, most likely its 5 V sagging. The budget is the most light shown
/// at once, as the sum of every LED's red, green and blue: about an eighth of that, plenty for a target, held keys
/// and a faint layer tint.
public enum LEDBudget {
    public static let total = 1500

    /// Every color scaled down evenly when the total would pass the budget; unchanged otherwise.
    public static func capped(_ colors: [Int: (red: UInt8, green: UInt8, blue: UInt8)]) -> [Int: (red: UInt8, green: UInt8, blue: UInt8)] {
        let sum = colors.values.reduce(0) { $0 + Int($1.red) + Int($1.green) + Int($1.blue) }
        guard sum > total else { return colors }
        let scale = Double(total) / Double(sum)
        return colors.mapValues { (UInt8(Double($0.red) * scale), UInt8(Double($0.green) * scale), UInt8(Double($0.blue) * scale)) }
    }
}
