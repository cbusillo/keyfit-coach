import Foundation

extension TypingTest {
    /// Sentences from the letters of the home and top rows alone, with no capital or mark, so the two keyboards can be compared before the bottom
    /// row is learned. Numbered on from `shortFrom`, apart from the full test's; Space ends each, as it ends a lesson's words.
    static let short = [
        "the weather is great today", "they said it would take a year", "we had the last seats at the theatre", "she is a sister to all of us",
        "there are eight jars left up there", "he likes to write letters to his dad", "just tell the pilot to wait for us", "the dog slept at your feet all day",
        "it was so quiet after the kids slept", "you should get the red jeep for the trip", "this path leads to a quiet lake", "please put the wet towels outside",
        "all of the plates fell off the shelf", "her father was the first to sail there", "tell people that the store is already full", "the old radio still plays all day",
        "he was the last guest at the hotel", "it was their idea to paddle for help", "you are right to ask for the full story", "just put your guitar there",
        "they walked slowly past the quarry",
    ]
    static let shortFrom = 1000
    public static let shortScored = 8
    static let shortWarmUps = 2

    public static func isShort(_ number: Int) -> Bool { number >= shortFrom }
    static func sentence(_ number: Int) -> String { number >= shortFrom ? short[number - shortFrom] : sentences[number] }
}
