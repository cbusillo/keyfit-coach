import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when the picture is all green while the figure asks for something, over any way of sitting, from either side, with the ear in sight or not.
@Test(arguments: [CameraRole.left, .right]) func thePictureNeverContradictsTheFigure(camera: CameraRole) {
    var random = SystemRandomNumberGenerator()
    let good = GoodSeat(view: SideView(ear: 0.52, shoulder: 0.5, upperArm: 0.18, earDown: 0.1, shoulderDown: 0.2), hand: [0.7, 0.4], limits: ["slouching": 0.054, "shouldersUp": 0.04])
    var spoke = 0, quiet = 0
    for _ in 0 ..< 4000 {
        func shift() -> Double { Double.random(in: -0.3 ... 0.3, using: &random) * 0.18 }
        let ear = [0.52 + shift(), 0.1 + shift()], shoulder = [0.5 + shift(), 0.2 + shift()], sure = Bool.random(using: &random) ? 0.85 : 0.6
        let body = BodyPoints(points: [.ear: ear, .shoulder: shoulder, .elbow: [0.5, 0.38], .wrist: [0.7, 0.4]], tall: 1, earSureness: sure)
        var cue = SeatCue(camera: camera, good: good)
        let view = SideView(ear: ear[0], shoulder: shoulder[0], upperArm: 0.18, earDown: ear[1], shoulderDown: shoulder[1])
        for t in 0 ..< 4 { cue.add(view, ear: sure, ms: Double(t) * 2000) }
        let zones = SeatZones(good: good, camera: camera, body: body, wristUp: 0)
        guard cue.now != nil else {
            quiet += zones.isOff(.ear) || zones.isOff(.shoulder) ? 0 : 1
            continue
        }
        spoke += 1
        #expect(zones.isOff(.ear) || zones.isOff(.shoulder), "\(cue.now!) \(ear) \(shoulder) \(sure)")
    }
    // Both kinds were met.
    #expect(spoke > 100 && quiet > 100)
}

/// Breaks when a saved position is used on a picture at another zoom, where every place in it is wrong.
@Test func aPositionIsForOneLensAndZoom() {
    var good = GoodSeat(view: SideView(ear: 0.5, shoulder: 0.5, upperArm: 0.2), hand: [0, 0], limits: [:])
    let aimed = CaptureSettings(arguments: ["-lens", "ultraWide", "-zoom", "1.3"])
    #expect(good.fits(aimed))
    (good.lens, good.zoom) = (aimed.lens, aimed.zoom)
    #expect(good.fits(aimed) && !good.fits(CaptureSettings(arguments: ["-lens", "ultraWide", "-zoom", "1"])) && !good.fits(CaptureSettings(arguments: ["-zoom", "1.3"])))
}
