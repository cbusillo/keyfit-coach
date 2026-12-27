import Foundation
@testable import KeyFitKit
import Network
import Testing

/// Breaks when a message is split or merged wrongly across stream reads, which would corrupt every reading after it.
@Test func framingSurvivesAnySplitOfTheStream() throws {
    let bodies = [Data("first".utf8), Data(), Data(repeating: 7, count: 70_000)]
    let stream = bodies.map(LinkFraming.frame).reduce(Data(), +)
    for chunk in [1, 3, 4, 5, 1000, stream.count] {
        var reader = LinkFraming.Reader()
        var got: [Data] = []
        var at = 0
        while at < stream.count {
            got += try reader.add(stream.subdata(in: at ..< min(at + chunk, stream.count)))
            at += chunk
        }
        #expect(got == bodies)
    }
}

/// Breaks when a corrupt length is trusted, which would make a device buffer without limit.
@Test func framingRefusesAnImpossibleLength() {
    var reader = LinkFraming.Reader()
    #expect(throws: LinkFraming.Reader.Failure.self) { try reader.add(Data([0xFF, 0xFF, 0xFF, 0xFF])) }
}

/// Breaks when the offset or its error bound is computed wrongly, or a slow round trip outranks a fast one.
@Test func clockKeepsTheFastestRoundTrip() {
    var clock = ClockEstimator()
    // Device clock 1000 ms ahead. A slow sample whose outbound leg took longer than its return would skew the offset.
    clock.add(ClockReply(macSentMs: 0, deviceReceivedMs: 1040, deviceSentMs: 1041), macReceivedMs: 51)
    clock.add(ClockReply(macSentMs: 100, deviceReceivedMs: 1102, deviceSentMs: 1102), macReceivedMs: 104)
    #expect(clock.estimate == ClockEstimator.Estimate(offsetMs: 1000, errorMs: 2))
    #expect(clock.macMs(fromDevice: 5000) == 4000)
}

/// Breaks when the iPhone, iPad and Mac stop agreeing on the message format.
@Test func everyMessageRoundTrips() throws {
    let frame = FrameRecord(
        captureS: 1.5, wallMs: 2, trackMs: 3, exposureMs: 1, thumb: nil, handScore: 0.9,
        landmarks: Array(repeating: [0.25, 0.5], count: 21)
    )
    let device: [DeviceMessage] = [
        .hello(DeviceHello(deviceID: "a", name: "iPhone", model: "iPhone", system: "iOS 27")),
        .inventory(InventoryRecord(device: "iPhone", system: "iOS 27", cameraAccess: "granted", lenses: [])),
        .state(DeviceStateRecord(
            wallMs: 1, reason: "launch", cameraAccess: "authorized", unlocked: true, appState: "active", running: false,
            screenAwake: true, screenBrightness: 0.5
        )),
        .camera(CameraStatus(settings: CaptureSettings(arguments: ["-fps", "120", "-shutter", "0.001"]), running: true)),
        .frame(frame),
        .mark(MarkRecord(wallMs: 1, label: "key", point: [0.1, 0.2])),
        .sound(SoundOnset(captureS: 1.5, wallMs: 2, loudnessDb: 18)),
        .picture(CameraPicture(jpeg: Data([0xFF, 0xD8, 0xFF]), captureS: 1, wallMs: 2)),
        .clock(ClockReply(macSentMs: 1, deviceReceivedMs: 2, deviceSentMs: 3)),
    ]
    for message in device {
        #expect(try JSONDecoder().decode(DeviceMessage.self, from: JSONEncoder().encode(message)) == message)
    }
    for message: MacMessage in [.start(CaptureSettings()), .stop, .clock(macSentMs: 5), .pictures(true)] {
        #expect(try JSONDecoder().decode(MacMessage.self, from: JSONEncoder().encode(message)) == message)
    }
}

private final class Inbox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Value] = []
    func add(_ value: Value) { lock.withLock { values.append(value) } }
    var all: [Value] { lock.withLock { values } }
}

private func waitFor(seconds: Double = 10, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

/// Breaks when the encrypted link stops carrying commands, readings or clock pings, or lets in a peer with the
/// wrong key.
@Test func aMacWithTheKeyRunsTheDeviceAndAnotherKeyCannot() async throws {
    let key = LinkKey.make(deviceID: "test-device", name: "Test")
    let commands = Inbox<MacMessage>()
    let device = DeviceLink(key: key, advertise: false) { commands.add($0) }
    let port = Inbox<UInt16>()
    device.onPort = { port.add($0) }
    device.send(.hello(DeviceHello(deviceID: key.deviceID, name: "Test", model: "test", system: "test")))
    device.start()
    #expect(await waitFor { !port.all.isEmpty })
    let address = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port.all[0])!)

    let mac = MacLink(key: key, endpoint: address)
    let received = Inbox<DeviceMessage>()
    mac.onMessage = { message, _, estimate in
        received.add(message)
        _ = mac.estimate ?? estimate // reading the estimate here crashed the Mac app once
    }
    mac.start()
    #expect(await waitFor { received.all.contains { $0.kind == "hello" } })
    mac.send(.start(CaptureSettings()))
    #expect(await waitFor { commands.all == [.start(CaptureSettings())] })
    device.send(.mark(MarkRecord(wallMs: 1, label: "key", point: [0, 0])))
    #expect(await waitFor { received.all.contains { $0.kind == "mark" } })
    #expect(await waitFor { mac.estimate.map { abs($0.offsetMs) < 50 && $0.errorMs < 50 } ?? false })

    let stranger = MacLink(key: LinkKey.make(deviceID: key.deviceID, name: "Stranger"), endpoint: address)
    let strangerGot = Inbox<DeviceMessage>()
    stranger.onMessage = { message, _, _ in strangerGot.add(message) }
    stranger.start()
    try await Task.sleep(for: .seconds(1))
    #expect(strangerGot.all.isEmpty)
    // It also leaves the Mac that is connected alone.
    #expect(mac.connected && !commands.all.contains(.pictures(false)))
    stranger.stop()
    mac.stop()
    device.stop()
}

struct CaptureSettingsDecodingTests {
    /// Breaks when the camera above the keys does not get its taller picture, another camera loses its own, or a camera without the shape gets none.
    @Test func thePictureHasTheShapeAskedFor() {
        let formats = [(1280, 720, 240.0), (1440, 1080, 60), (1920, 1080, 240), (1920, 1440, 60), (3840, 2160, 60), (4032, 3024, 30)].map { CaptureSettings.Format(width: $0, height: $1, maxFps: $2) }
        func size(_ settings: CaptureSettings, _ formats: [CaptureSettings.Format]) -> [Int]? { settings.pick(formats, width: 1920).map { [formats[$0].width, formats[$0].height] } }
        var settings = CaptureSettings()
        #expect(size(settings, formats) == [1920, 1080])
        settings.tall = true
        #expect(size(settings, formats) == [1920, 1440])
        // Quick enough comes before the shape.
        settings.framesPerSecond = 120
        #expect(size(settings, formats) == [1920, 1080])
        settings.framesPerSecond = 30
        #expect(size(settings, [formats[0]]) == [1280, 720] && settings.pick([], width: 1920) == nil)
    }

    /// Breaks when a camera comes back aimed another way than it was left, or with an experiment's exposure.
    @Test func aCameraComesBackAsItWasAimed() {
        let used = CaptureSettings(arguments: ["-lens", "ultraWide", "-zoom", "1.3", "-fps", "60", "-previewWidth", "800", "-shutter", "0.01", "-iso", "400"])
        for hands in [true, false] {
            let kept = used.remembered(watchesHands: hands)
            #expect(kept.lens == .ultraWide && kept.zoom == 1.3 && kept.framesPerSecond == 60 && kept.shutter == nil && kept.iso == nil)
            #expect((kept.previewWidth == 800) == !hands)
        }
    }

    @Test func settingsFromAnOlderMacStillDecode() throws {
        // A start from a build that knew none of the newer fields.
        let older = #"{"lens":"wide","framesPerSecond":120,"zoom":1,"pickUp":0.7,"autostart":false,"sound":true,"shutter":0.002}"#
        let settings = try JSONDecoder().decode(CaptureSettings.self, from: Data(older.utf8))
        #expect(settings.framesPerSecond == 120)
        #expect(settings.shutter == 0.002)
        #expect(settings.sound)
        #expect(settings.bufferWidth == CaptureSettings().bufferWidth)
        #expect(settings.track == CaptureSettings().track)
    }

    @Test func settingsRoundTrip() throws {
        var settings = CaptureSettings()
        settings.trackRate = 30
        settings.pressWindow = [250, 150]
        settings.focus = 0.4
        let again = try JSONDecoder().decode(CaptureSettings.self, from: JSONEncoder().encode(settings))
        #expect(again == settings)
    }
}

/// Breaks when a device can end up on the slow device-to-device link at once, or can never use it where there is no network.
@Test func theNetworkIsTriedBeforeTheDirectLink() {
    #expect(!MacLink.mayGoDirect(failures: 0) && !MacLink.mayGoDirect(failures: 1))
    #expect((0 ..< 6).contains { MacLink.mayGoDirect(failures: $0) })
}
