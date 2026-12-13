@testable import KeyFitKit
import Testing

/// Breaks when the hand is drawn against the whole view instead of the fitted picture, which put it off the hand
/// whenever the view's shape differed from the picture's (December 6).
@Test func handPointsLandOnTheFittedPicture() {
    // A 16:9 landscape picture in a taller view: bands above and below.
    let wide = PictureGeometry.fitted(imageWidth: 320, imageHeight: 180, inWidth: 320, height: 240)
    #expect(wide == PictureGeometry.Rect(x: 0, y: 30, width: 320, height: 180))
    let wrist = PictureGeometry.place([0.25, 0.5], in: wide)
    #expect(wrist.x == 80 && wrist.y == 120)
    // A portrait picture in a wide view: bands left and right.
    let tall = PictureGeometry.fitted(imageWidth: 180, imageHeight: 320, inWidth: 400, height: 320)
    #expect(tall == PictureGeometry.Rect(x: 110, y: 0, width: 180, height: 320))
    let tip = PictureGeometry.place([1, 1], in: tall)
    #expect(tip.x == 290 && tip.y == 320)
}
