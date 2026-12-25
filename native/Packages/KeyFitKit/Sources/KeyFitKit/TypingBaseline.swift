import Foundation

/// A few minutes of ordinary typing on the old keyboard before training starts: speed, errors and corrections, to
/// compare against later. The passage is plain everyday sentences, long enough that nobody reaches its end in five
/// minutes.
public enum TypingBaseline {
    public static let minutes = 5.0

    public static let passage = """
    The morning was quiet, so we walked down to the harbor before the shops opened. A few boats were coming in with \
    the tide, and the gulls followed them all the way to the dock. My sister wanted coffee, but the only place open \
    was a small bakery on the corner. We bought two rolls and a pot of tea and sat by the window to watch the street \
    wake up. A man in a green coat swept the steps of the library while a delivery van waited for the light to change. \
    By nine o'clock the town was busy. Children ran past with their backpacks, and a bus stopped to let out a group \
    of students carrying maps. We decided to rent bicycles and ride along the coast road. The first hill was steep, \
    and we had to walk the last part of it, but the view from the top was worth every step. You could see the whole \
    bay, the lighthouse on the point, and the islands lined up in the haze like sleeping animals. We stopped for lunch \
    at a farm stand that sold apples, cheese, and fresh bread. The woman who ran it told us the road ahead was closed \
    for repairs, so we took a smaller lane through the fields instead. It was narrow and full of turns, and twice we \
    had to pull over to let a tractor pass. In the afternoon the wind picked up and clouds rolled in from the west. \
    We reached the old mill just as the first drops of rain began to fall. The door was open, so we waited inside and \
    listened to the water running under the floor. When the rain stopped, the light came back golden and low, and the \
    puddles on the road shone like glass. We rode back slowly, tired and happy, and returned the bicycles a few \
    minutes before the shop closed. That evening we cooked dinner together, wrote a few postcards, and made a list of \
    places to visit the next day: the museum by the river, the market in the square, and the long beach south of town.
    """

    public struct Score: Codable, Equatable, Sendable {
        /// Characters typed and kept, and words a minute at five characters a word.
        public var characters: Int
        public var wordsPerMinute: Double
        /// Characters that differ from the passage (insertions, deletions and substitutions), and the share right.
        public var errors: Int
        public var accuracy: Double
        /// Times Backspace was pressed.
        public var corrections: Int
        public var minutes: Double
    }

    /// Scores what was typed against the passage's matching beginning.
    public static func score(typed: String, minutes: Double, corrections: Int, passage: String = passage) -> Score {
        let typed = Array(typed), target = Array(passage.prefix(typed.count))
        let errors = editDistance(typed, target)
        return Score(
            characters: typed.count, wordsPerMinute: minutes > 0 ? Double(typed.count) / 5 / minutes : 0,
            errors: errors, accuracy: typed.isEmpty ? 0 : max(0, 1 - Double(errors) / Double(typed.count)),
            corrections: corrections, minutes: minutes
        )
    }

    private static let characters = Array(passage)
    private static let lines = PassageTest.lines(of: characters)

    /// The passage's line at the place typing has reached, for the headset.
    public static func line(typed: String) -> PassageTest.Line? {
        PassageTest.line(in: characters, lines: lines, at: place(typed: Array(typed), in: characters))
    }

    /// Where in the passage typing has reached: where its last few words fit best, so a dropped or doubled letter
    /// does not leave the marker ahead or behind.
    static func place(typed: [Character], in passage: [Character]) -> Int {
        let recent = Array(typed.suffix(40))
        guard !recent.isEmpty else { return 0 }
        let start = max(0, min(passage.count, typed.count - recent.count - 20))
        let near = Array(passage[start ..< max(start, min(passage.count, typed.count + 20))])
        // Edit distance of the recent letters to every stretch of the passage nearby; the stretch may start anywhere.
        var row = Array(repeating: 0, count: near.count + 1)
        for i in 1 ... recent.count {
            var diagonal = row[0]
            row[0] = i
            for j in stride(from: 1, through: near.count, by: 1) {
                let above = row[j]
                row[j] = min(above + 1, row[j - 1] + 1, diagonal + (recent[i - 1] == near[j - 1] ? 0 : 1))
                diagonal = above
            }
        }
        // Of equally good places, the one nearest the number of letters typed.
        let best = row.indices.min { (row[$0], abs(start + $0 - typed.count)) < (row[$1], abs(start + $1 - typed.count)) }!
        return start + best
    }

    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty else { return b.count }
        var row = Array(0 ... b.count)
        for i in 1 ... a.count {
            var previous = row[0]
            row[0] = i
            for j in stride(from: 1, through: b.count, by: 1) {
                let current = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
                previous = current
            }
        }
        return row[b.count]
    }
}
