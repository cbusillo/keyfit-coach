import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when kept pictures pile up past their limits, or a new one is deleted before an old one.
@Test func oldPicturesGoFirst() {
    let now = Date(timeIntervalSince1970: 10_000_000)
    func file(_ name: String, daysAgo: Double, _ bytes: Int) -> (url: URL, made: Date, bytes: Int) { (URL(fileURLWithPath: "/" + name), now.addingTimeInterval(-daysAgo * 86_400), bytes) }
    let half = KeptPictures.bytes / 2
    let gone = KeptPictures.expired([file("old", daysAgo: 20, 10), file("big", daysAgo: 3, half), file("new", daysAgo: 0, half), file("mid", daysAgo: 1, 10)], now: now)
    #expect(Set(gone.map(\.lastPathComponent)) == ["old", "big"])
}

/// Breaks when a picture with a missing joint is not put before one where all are clear.
@Test func aMissingJointIsTheLeastSure() {
    func kept(_ joints: [String: [Double]]?, hands: [Double] = []) -> KeptPicture { KeptPicture(file: "", device: "", takenMs: 0, why: "", joints: joints, hands: [], handScores: hands, numbers: [:], says: nil) }
    let all = ["ear": [0, 0, 0.8], "shoulder": [0, 0, 0.7], "elbow": [0, 0, 0.9], "wrist": [0, 0, 0.6], "hip": [0, 0, 0.1]]
    #expect(kept(all).sureness == 0.6)
    #expect(kept(all.filter { $0.key != "wrist" }).sureness == 0 && kept(nil).sureness == 0 && kept(nil, hands: [0.9, 0.7]).sureness == 0.7)
}
