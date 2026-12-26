@testable import KeyFitKit
import Testing

/// Breaks when a headset that has not connected yet is asked for the camera app, or an unknown device for either.
struct DeviceAppTests {
    @Test func theAppIsKnownBeforeTheDeviceConnects() {
        #expect(DeviceApp(role: nil, name: "Vision Pro") == .vision)
        #expect(DeviceApp(role: .headset, name: "Mine") == .vision)
        #expect(DeviceApp(role: .above, name: "iPhone 2") == .camera)
        #expect(DeviceApp(role: nil, name: "iPad") == .camera)
        #expect(DeviceApp(role: .above, name: "Mine") == nil)
    }
}
