import Foundation

/// What lessons are made of beyond single letters. The typing test's sentences are never practised, or it would come to measure how well they are known.
extension Lessons {
    /// Words with a letter of the bottom row, for when those letters come in.
    static let bottomRowWords = [
        "give", "live", "leave", "love", "very", "over", "never", "seven", "every", "move", "have", "voice", "visit", "river", "even", "above", "save",
        "drive", "cover", "clever", "six", "box", "fix", "next", "text", "exit", "extra", "expect", "mix", "size", "prize", "lazy", "zero", "puzzle", "dozen",
        "class", "place", "quick", "could", "decide", "car", "call", "come", "coffee", "clock", "back", "black", "chair", "check", "city", "cost", "nice",
        "once", "pick", "pocket", "price", "rice", "school", "since", "both", "bad", "bag", "big", "book", "bird", "bus", "but", "buy", "by", "table", "able",
        "about", "number", "bring", "build", "club", "job", "lab", "cab", "man", "men", "make", "many", "may", "me", "mean", "meet", "milk", "mind", "minute",
        "moment", "money", "month", "moon", "more", "morning", "most", "much", "music", "must", "my", "name", "near", "need", "neck", "new", "news", "night",
        "nine", "no", "noon", "nose", "not", "note", "now", "one", "only", "open", "orange", "pen", "plan", "plant", "rain", "ran", "run", "sun", "ten",
        "than", "thank", "them", "then", "thing", "think", "time", "town", "train", "turn", "under", "until", "upon", "use", "want", "warm", "we", "went",
        "when", "will", "win", "window", "woman", "wonder", "wrong", "young",
    ]

    /// Words with a mark inside.
    static let markedWords = [
        "and/or", "he/she", "his/her", "yes/no", "on/off", "in/out", "day/night", "this/that", "one/two", "big/small", "black/white", "open/close", "men/women",
        "don't", "it's", "can't", "I'm", "that's", "let's", "we're", "you're", "isn't", "didn't", "won't", "there's", "I've", "couldn't", "what's",
    ]

    /// Sentences of the first two letter rows and Space alone.
    static let firstRowsSentences = [
        "we had a good look at the old house", "the dog follows us to the lake", "all of these are for your sister", "just tell her that it is the last day",
        "there are eight apples left for you", "he asked if they would like tea", "the lights are still red at the store",
        "please sit here while i get the food", "you should write to her this week", "she said it was the first tree they saw",
        "let us walk to the hill after a rest", "their father works at the ferry", "the wood floor is quite soft today", "we lost the keys last week",
        "the girl who helps us is tall", "it is already dark outside", "he kept all of the old photos", "this rope is too short for us",
        "the kids like to play at the lake", "i would rather stay here today", "her desk was full of papers", "the story follows two sisters",
        "the first page is a little wet", "they were late for the show", "a little salt goes far", "you were right all the way",
        "look at the yellow kite up there", "the old radio still works fairly well", "we paid for the tour yesterday", "she told us to wait outside",
        "the test starts at three", "this jar of salsa is too hot", "he drew a horse for his daughter", "the flight was delayed for two hours",
        "they had to repeat the last part", "that is how we get to the airport", "the play stops as it starts", "our street is really quiet at dusk",
        "he will show us the other wall", "the fire was out after three days",
    ]

    /// Ordinary sentences, each short enough for one line.
    static let everydaySentences = [
        "The bank opens at nine, but the line forms early.", "My sister lives near the old bridge.", "We need milk, eggs and a bag of rice.",
        "He parked the van behind the building.", "Can we move the meeting to Monday?", "Bring a warm coat, since it may snow.",
        "The children named the cat Pepper.", "I have never been to that part of town.", "Put the box on the shelf next to the door.",
        "She drinks her tea with a bit of honey.", "The new neighbors have twin boys.", "We drove all night and slept until noon.",
        "His voice sounded calm over the phone.", "There is a small crack in the window.", "The price went up again last month.",
        "I made a list, then left it at home.", "Come over any time after five.", "The bus stop is just across the road.",
        "My favorite mug has a broken handle.", "They sell fresh bread every morning.", "We saw a fox at the edge of the woods.",
        "The doctor will see you in a moment.", "Bob and Nina are moving to Ohio.", "You can borrow my bike for the week.",
        "The movie was long, but we liked it.", "Please save me a seat near the back.", "The wind blew the papers off the desk.",
        "I need to buy a gift for my cousin.", "The bridge is closed until next week.", "She knows every song on that album.",
        "Nobody told me about the change of plans.", "The cake was gone before I got there.", "Take the first exit after the tunnel.",
        "He cut the grass and trimmed the hedge.", "The moon was bright, and the lake was still.", "Our cabin has no heat, so pack blankets.",
        "The coach moved practice to Thursday.", "I think the battery is almost dead.", "The box came with no instructions.",
        "We can fix that with a bit of glue.", "Vera built a bench for the porch.", "The exam covers the last six chapters.",
        "My phone died in the middle of the call.", "Everyone clapped when the lights came back.", "The bakery on Main Street has the best rolls.",
        "He zipped up his jacket and went out.", "We counted seven boats on the bay.", "The lamp in the corner needs a new bulb.",
        "Send me a picture when you get a chance.", "The ice melted before we got to the car.", "I will be back in five minutes.",
        "The farmer gave us a box of plums.", "Nothing beats a hot bath in the winter.", "Max found his glove under the couch.",
        "The nurse was kind and very quick.", "We voted to have lunch by the river.", "A gray van has been parked there all day.",
        "The recipe calls for a cup of cream.", "My uncle collects maps and old coins.", "Keep an eye on the soup for me.",
        "The game ended in a tie, two to two.", "Could you give me a hand with this bench?", "The puppy chewed one of my best shoes.",
        "Most of the seats were already taken.", "She moved the piano to the other room.", "Check the oven, I think I smell smoke.",
        "The signs were in French and English.", "We took a cab because of the rain.", "Ben is saving money for a new camera.",
        "The beach was empty by six in the evening.", "That jacket comes in blue and in brown.", "The plumber can come on Wednesday.",
        "It took me an hour to find a parking space.", "The class visited a cave near the coast.", "Every room in the hotel has a balcony.",
        "Leave the van keys on the kitchen counter.", "The boxes in the basement are all empty.", "I ordered the same thing as last time.",
        "The baby laughed at the funny noise.", "We have been waiting since half past ten.", "Zoe swims before work, even in January.",
        "The next train is in eleven minutes.", "My back hurts, so I am taking it easy.", "The museum has a room full of clocks.",
        "You left your scarf on the bus again.", "He never misses a chance to sing.", "The vet said the cat is doing fine.",
        "Mix the flour and butter first.", "Our boss brought muffins for everyone.", "The bell rings five times at noon.",
        "I am not sure which one to choose.", "The climb was hard, but the view was worth it.", "Someone has been using my umbrella.",
        "We bought corn and peaches at the market.", "The number on the box is wrong.", "Can you hear the music from the park?",
        "The oven beeps when the bread is done.", "Nate forgot his lunch, so I gave him half of mine.", "The river bends just past the mill.",
        "Close the gate behind you, please.", "They have known each other since college.", "The van broke down in the middle of nowhere.",
        "My mother makes jam from her own berries.", "The lawn needs cutting before the weekend.", "It was so quiet that I could hear the clock.",
    ]
}
