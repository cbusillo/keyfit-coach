#if targetEnvironment(simulator)
import Foundation
import KeyFitKit
import RealityKit
import SwiftUI
import simd

/// The simulator has no hands. This plays a person's: hands from a recording, laid on the desk or on a block as `room.json` in Documents says,
/// and drawn, so a run that needs a person can be gone through without one. Nothing of it is in the headset's app.
@MainActor
final class PretendRoom {
    /// Written by native/scripts/pretend.py.
    struct Room: Codable, Equatable {
        /// Per hand: "desk", "block", "air", "lap" (out of sight) or "restless".
        var hands: [String: String]
        /// "left" or "right": the side the 30 is on. nil while the block is away.
        var thirty: String?
        /// Degrees each hand is turned in from straight ahead.
        var turnedIn: Double?
        /// A button's words, pinched once for each new number.
        var pinch: String?
        var pinches: Int?
        /// The headset is off.
        var off: Bool?
        /// How far down the person looks, in degrees.
        var down: Double?
        /// Time stands still.
        var paused: Bool?
    }

    /// Recorded looks at a flat hand, played over and over.
    private struct Recording: Codable { var left: [SlopeCheckRunner.Moment]; var right: [SlopeCheckRunner.Moment] }

    /// The room's clock.
    static private(set) var ms = 1000.0
    private static var words: [String] = []

    /// What is said aloud, for whoever plays the person to hear.
    static func heard(_ line: String) {
        words.append(String(format: "%.1f", ms / 1000) + "\t" + line)
        try? words.joined(separator: "\n").write(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("said.txt"), atomically: true, encoding: .utf8)
    }

    let root = Entity()
    private(set) var room = Room(hands: ["left": "air", "right": "air"])
    private var recording: Recording?
    private var joints: [HandSides.Side: [ModelEntity]] = [:]
    private var block: Entity?
    private var shown: [HandSides.Side: (slope: Double, at: simd_double3)] = [:]
    private var frame = 0
    private let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let head = simd_float4x4(translation: [0, 1.25, 0])
    private static let desk = 0.80, ahead = -0.36

    func run(into inbox: HandInbox, pinched: @escaping (String) -> Void, worn: @escaping (Bool) -> Void, eyes: @escaping () -> simd_float4x4?) async {
        recording = (try? Data(contentsOf: folder.appendingPathComponent("hands.json"))).flatMap { try? JSONDecoder().decode(Recording.self, from: $0) }
        var pinches = 0
        while !Task.isCancelled {
            if frame % 5 == 0, let data = try? Data(contentsOf: folder.appendingPathComponent("room.json")), let new = try? JSONDecoder().decode(Room.self, from: data), new != room {
                if (new.off ?? false) != (room.off ?? false) { worn(!(new.off ?? false)) }
                if let words = new.pinch, new.pinches ?? 0 > pinches { pinched(words) }
                pinches = new.pinches ?? 0
                room = new
                drawBlock()
            }
            if room.paused != true { Self.ms += 20 }
            if room.paused != true, room.off != true { for side in HandSides.Side.allCases { move(side, into: inbox) } }
            // The simulator's eyes look level, so looking down turns the pretend room up about them.
            if let eyes = eyes() {
                let down = simd_quatf(angle: Float(room.down ?? 18) * .pi / 180, axis: [1, 0, 0])
                root.transform = Transform(matrix: eyes * simd_float4x4(down) * Self.head.inverse)
            }
            frame += 1
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func move(_ side: HandSides.Side, into inbox: HandInbox) {
        let place = room.hands[side.rawValue] ?? "air", out = side == .left ? -1.0 : 1.0
        guard let moments = side == .left ? recording?.left : recording?.right, !moments.isEmpty else { return }
        var goal = (slope: 0.0, at: simd_double3(out * 0.10, Self.desk, Self.ahead))
        switch place {
        case "block":
            let thirty = room.thirty == side.rawValue
            goal = room.thirty == nil ? goal : (thirty ? 30 : 60, simd_double3(out * (thirty ? 0.03 : 0.075), Self.desk + 0.045, Self.ahead - 0.06))
        case "air": // A hand held up sways a little.
        goal = (20, simd_double3(out * 0.18 + 0.05 * sin(Double(frame) / 25), Self.desk + 0.06, Self.ahead))
        // Lying right and read wrongly.
        case "misread": goal = (20, simd_double3(out * 0.05, Self.desk + 0.045, Self.ahead - 0.06))
        case "restless": goal = (12 * sin(Double(frame) / 12), simd_double3(out * 0.10, Self.desk + 0.02, Self.ahead + 0.02 * sin(Double(frame) / 9)))
        default: break
        }
        // About a second to get there.
        var now = shown[side] ?? goal
        now.slope += (goal.slope - now.slope) * 0.08
        now.at += (goal.at - now.at) * 0.08
        shown[side] = now
        let unseen = place == "lap"
        let source = moments[frame % moments.count]
        let first = moments[0]
        // Turned to point straight ahead, tipped about that direction, and carried to its place by the palm's middle.
        func vector(_ p: [Double]) -> simd_double3 { simd_double3(p[0], p[1], p[2]) }
        let pointing = vector(first.points[9]) - vector(first.points[0])
        let heading = atan2(pointing.x, -pointing.z), wanted = -out * (room.turnedIn ?? 0) * .pi / 180
        let turn = simd_quatd(angle: heading - wanted, axis: [0, 1, 0])
        let tip = simd_quatd(angle: out * now.slope * .pi / 180, axis: simd_quatd(angle: -wanted, axis: [0, 1, 0]).act([0, 0, -1]))
        let middle = (vector(first.points[0]) + vector(first.points[9])) / 2
        func moved(_ p: [Double]) -> [Double] {
            let q = tip.act(turn.act(vector(p) - middle)) + now.at + simd_double3(0, 0.02, 0)
            return [q.x, q.y, q.z]
        }
        let points = source.points.map(moved)
        draw(side, points: points, hidden: unseen)
        guard !unseen else { return }
        inbox.add(side, .init(ms: Self.ms, points: points, forearm: source.forearm.map(moved)))
    }

    private static let bones = [(0, 1), (1, 2), (2, 3), (3, 4), (0, 5), (5, 6), (6, 7), (7, 8), (5, 9), (9, 10), (10, 11), (11, 12), (9, 13), (13, 14), (14, 15), (15, 16), (13, 17), (17, 18), (18, 19), (19, 20), (0, 17), (0, 9), (0, 13)]

    private func draw(_ side: HandSides.Side, points: [[Double]], hidden: Bool) {
        let drawn = joints[side] ?? Self.bones.map { _ in
            let bone = ModelEntity(mesh: .generateCylinder(height: 1, radius: 0.0085), materials: [SimpleMaterial(color: .init(red: 0.85, green: 0.63, blue: 0.47, alpha: 1), isMetallic: false)])
            root.addChild(bone)
            return bone
        }
        joints[side] = drawn
        for (bone, ends) in zip(drawn, Self.bones) {
            let a = simd_float3(simd_double3(points[ends.0][0], points[ends.0][1], points[ends.0][2])), b = simd_float3(simd_double3(points[ends.1][0], points[ends.1][1], points[ends.1][2]))
            bone.isEnabled = !hidden && simd_length(b - a) > 0.001
            guard bone.isEnabled else { continue }
            bone.position = (a + b) / 2
            bone.scale = [1, simd_length(b - a), 1]
            bone.orientation = simd_quatf(from: [0, 1, 0], to: simd_normalize(b - a))
        }
    }

    /// The printed block, its near end toward the person.
    private func drawBlock() {
        block?.removeFromParent()
        block = nil
        guard let thirty = room.thirty else { return }
        let ridge: Float = thirty == "left" ? 0.0475 : -0.0475
        let near: Float = 0.06, far: Float = -0.09
        let p: [simd_float3] = [[-0.095, 0, near], [0.095, 0, near], [ridge, 0.0823, near], [-0.095, 0, far], [0.095, 0, far], [ridge, 0.0823, far]]
        let faces: [[Int]] = [[0, 1, 2], [4, 3, 5], [1, 4, 5], [1, 5, 2], [3, 0, 2], [3, 2, 5]]
        var mesh = MeshDescriptor()
        mesh.positions = .init(faces.flatMap { $0.map { p[$0] } })
        mesh.normals = .init(faces.flatMap { face -> [simd_float3] in
            let n = simd_normalize(simd_cross(p[face[1]] - p[face[0]], p[face[2]] - p[face[0]]))
            return [n, n, n]
        })
        mesh.primitives = .triangles((0 ..< UInt32(faces.count * 3)).map { $0 })
        guard let made = try? MeshResource.generate(from: [mesh]) else { return }
        let body = ModelEntity(mesh: made, materials: [SimpleMaterial(color: .init(white: 0.8, alpha: 1), isMetallic: false)])
        body.position = [0, Float(Self.desk), Float(Self.ahead) - 0.06]
        for (words, x) in [("30", thirty == "left" ? Float(-0.035) : 0.012), ("60", thirty == "left" ? 0.045 : Float(-0.075))] {
            let number = ModelEntity(mesh: .generateText(words, extrusionDepth: 0.001, font: .boldSystemFont(ofSize: words == "30" ? 0.03 : 0.022)), materials: [UnlitMaterial(color: .black)])
            number.position = [x, 0.006, near + 0.001]
            body.addChild(number)
        }
        root.addChild(body)
        block = body
    }
}

private extension simd_float4x4 {
    init(translation t: simd_float3) { self = matrix_identity_float4x4; columns.3 = simd_float4(t, 1) }
}
#endif
