/// The order of the LEDs on a Pumpkin Patch half. The chain and the switch wiring share one flex PCB: data runs along
/// one matrix column, then the next, so each LED's place is fixed by its key's row and column, however the patch was
/// laid in. Which corner the chain starts in, which way it runs, and whether each column reverses are not in our
/// files, so they are solved from a few presses: light an LED, see which key is pressed under it.
public enum LEDChain {
    /// LEDs per half and the grid they sit in: 7 columns of 7.
    public static let perHalf = 7

    /// A few LED indexes per half that pin the layout down: two along the first column, the end of it, and the starts
    /// of the next columns.
    public static let probes = [0, 1, 6, 7, 13, 20, 27]

    public struct Layout: Equatable, Sendable {
        public var startRow: Int
        public var startCol: Int
        public var rowStep: Int
        public var colStep: Int
        /// True when every other column runs the other way.
        public var serpentine: Bool

        /// The half-local matrix row and column an LED index (0 to 48) sits under.
        public func position(of index: Int) -> (row: Int, col: Int) {
            let column = index / perHalf, along = index % perHalf
            let step = serpentine && column % 2 == 1 ? perHalf - 1 - along : along
            return (startRow + step * rowStep, startCol + column * colStep)
        }
    }

    /// The one layout that agrees with every press, or nil when none or several do.
    /// `found` is LED index (0 to 48 within the half) to the half-local row and column pressed under it.
    public static func solve(_ found: [Int: (row: Int, col: Int)]) -> Layout? {
        var fits: [Layout] = []
        for startRow in 0 ..< perHalf {
            for startCol in 0 ..< perHalf {
                for rowStep in [1, -1] {
                    for colStep in [1, -1] {
                        for serpentine in [true, false] {
                            let layout = Layout(startRow: startRow, startCol: startCol, rowStep: rowStep, colStep: colStep, serpentine: serpentine)
                            // Every LED must land inside the grid, and every press must match.
                            let inside = (0 ..< perHalf * perHalf).allSatisfy {
                                let p = layout.position(of: $0)
                                return (0 ..< perHalf).contains(p.row) && (0 ..< perHalf).contains(p.col)
                            }
                            if inside, found.allSatisfy({ layout.position(of: $0.key) == $0.value }) { fits.append(layout) }
                        }
                    }
                }
            }
        }
        return fits.count == 1 ? fits[0] : nil
    }
}
