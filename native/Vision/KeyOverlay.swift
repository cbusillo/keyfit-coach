import KeyFitKit
import RealityKit
import SwiftUI
import simd

/// The tutor's lit keys drawn on the real keyboard: a thin plate on each lit keycap, placed with its half's pose.
/// Keys that are not lit are not drawn, so the keyboard itself stays in plain view.
@MainActor
final class KeyOverlay {
    let root = Entity()
    private var plates: [String: ModelEntity] = [:]
    /// How far above the key's top the plate floats, so it is seen on the keycap and not inside it.
    private static let lift: Float = 0.004

    func update(drawing: KeyboardDrawing?, screen: TutorScreen, poses: [HandSides.Side: KeyboardPlacement.Pose]) {
        guard let drawing else { return }
        let targets = Set(screen.look == nil ? screen.targets : []), dim = Set(screen.dimTargets), others = Set(screen.otherTargets)
        for key in drawing.keys {
            let plate = plates[key.id] ?? makePlate(for: key)
            guard let pose = poses[key.side] else {
                plate.isEnabled = false
                continue
            }
            let color: UIColor? = targets.contains(key.id) ? .orange : dim.contains(key.id) ? .orange.withAlphaComponent(0.35)
                : others.contains(key.id) ? .systemBlue : nil
            plate.isEnabled = color != nil
            guard let color else { continue }
            plate.model?.materials = [UnlitMaterial(color: color)]
            place(plate, key: key, pose: pose)
        }
    }

    private func makePlate(for key: KeyboardDrawing.DrawnKey) -> ModelEntity {
        let edges = Self.edges(of: key)
        let plate = ModelEntity(mesh: .generateBox(width: edges.width * 0.9, height: edges.depth * 0.9, depth: 0.0015, cornerRadius: 0.0007))
        plate.isEnabled = false
        root.addChild(plate)
        plates[key.id] = plate
        return plate
    }

    /// The plate turned as the key is turned in its half (thumb keys sit at angles), then as the half sits in the
    /// world, and lifted off the keycap along the half's up direction.
    private func place(_ plate: ModelEntity, key: KeyboardDrawing.DrawnKey, pose: KeyboardPlacement.Pose) {
        let r = pose.rotation
        let half = simd_quatf(simd_float3x3(rows: r.map { simd_float3(Float($0[0]), Float($0[1]), Float($0[2])) }))
        let inPlane = simd_quatf(angle: Self.edges(of: key).angle, axis: [0, 0, 1])
        plate.orientation = half * inPlane
        let center = pose.apply(KeyboardPlacement.layoutPoint(key))
        let up = simd_float3(Float(r[0][2]), Float(r[1][2]), Float(r[2][2]))
        plate.position = simd_float3(Float(center[0]), Float(center[1]), Float(center[2])) + up * Self.lift
    }

    /// A key's size along its own two edges, in metres, and how its first edge is turned in the layout plane.
    private static func edges(of key: KeyboardDrawing.DrawnKey) -> (width: Float, depth: Float, angle: Float) {
        let p = key.points
        guard p.count >= 3 else { return (0.017, 0.017, 0) }
        let first = (p[1][0] - p[0][0], p[1][1] - p[0][1]), second = (p[2][0] - p[1][0], p[2][1] - p[1][1])
        return (
            Float(hypot(first.0, first.1) / 1000), Float(hypot(second.0, second.1) / 1000),
            Float(atan2(first.1, first.0))
        )
    }
}
