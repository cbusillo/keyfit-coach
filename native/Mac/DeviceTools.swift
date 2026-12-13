import Foundation
import KeyFitKit

/// What the Mac learns about devices through Xcode's `devicectl`: which iPhones, iPads and Vision Pros it is paired with, whether
/// one is locked, and how to hand a camera app its link key. This rides on the device's existing pairing with the
/// Mac, which is why approving a device needs nothing on the device.
enum DeviceTools {
    static let cameraApp = "com.shinycomputers.keyfit.camera"
    static let visionApp = "com.shinycomputers.keyfit.vision"

    /// The KeyFit app on a device: the hand-tracking app on a Vision Pro, the camera app on anything else.
    static func app(forModel model: String?) -> String {
        model?.contains("Vision") == true ? visionApp : cameraApp
    }

    struct Candidate: Identifiable, Hashable, Sendable {
        var id: String { udid }
        var udid: String
        /// iPhone, iPad or Vision Pro.
        var kind: String
        var model: String
        var app: String { DeviceTools.app(forModel: model) }
    }

    struct Failure: Error, CustomStringConvertible {
        var description: String
    }

    /// Physical iPhones, iPads and Vision Pros paired with this Mac.
    static func candidates() async throws -> [Candidate] {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("keyfit-devices-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: output) }
        _ = try await devicectl(["list", "devices", "--json-output", output.path])
        struct Listing: Decodable {
            struct Result: Decodable { var devices: [Device] }
            struct Device: Decodable {
                struct Hardware: Decodable {
                    var udid: String?
                    var reality: String?
                    var deviceType: String?
                    var marketingName: String?
                }
                var hardwareProperties: Hardware
            }
            var result: Result
        }
        let listing = try JSONDecoder().decode(Listing.self, from: Data(contentsOf: output))
        return listing.result.devices.compactMap { device in
            let hardware = device.hardwareProperties
            let kinds = ["iPhone": "iPhone", "iPad": "iPad", "realityDevice": "Vision Pro"]
            guard hardware.reality == "physical", let udid = hardware.udid,
                  let kind = hardware.deviceType.flatMap({ kinds[$0] })
            else { return nil }
            return Candidate(udid: udid, kind: kind, model: hardware.marketingName ?? kind)
        }
    }

    /// Puts the key in the KeyFit app's Documents folder. The device must be unlocked and the app installed.
    static func deliver(_ key: LinkKey, app: String) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("keyfit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode(key).write(to: file, options: [.atomic])
        _ = try await devicectl([
            "device", "copy", "to", "--device", key.deviceID, "--domain-type", "appDataContainer",
            "--domain-identifier", app, "--source", file.path, "--destination", "Documents/\(LinkKey.fileName)",
        ])
    }

    /// True when the device is locked with its passcode; nil when the Mac cannot reach it at all.
    static func isLocked(_ udid: String) async -> Bool? {
        guard let output = try? await devicectl(["device", "info", "lockState", "--device", udid]) else { return nil }
        if output.contains("passcodeRequired: true") { return true }
        if output.contains("passcodeRequired: false") { return false }
        return nil
    }

    /// Brings the KeyFit app to the front without restarting it.
    static func bringToFront(_ udid: String, app: String) async throws {
        _ = try await devicectl(["device", "process", "launch", "--device", udid, app])
    }

    private static func devicectl(_ arguments: [String]) async throws -> String {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            process.arguments = ["devicectl"] + arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(decoding: data, as: UTF8.self)
            guard process.terminationStatus == 0 else {
                throw Failure(description: output.split(separator: "\n").last.map(String.init) ?? "devicectl failed")
            }
            return output
        }.value
    }
}
