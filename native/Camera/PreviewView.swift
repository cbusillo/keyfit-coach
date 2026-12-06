@preconcurrency import AVFoundation
import KeyFitKit
import SwiftUI

/// The live camera picture. A tap marks a key's position in the tracker's picture coordinates. The tracked hand is
/// drawn over it from the same result the readings file records: every point and bone in its finger's color, the
/// thumb tip larger, and a "No hand" badge whenever the last tracked frame found none.
struct PreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    let hand: [[Double]]?
    let showsNoHand: Bool
    let onTap: (CGPoint) -> Void

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        view.onTap = onTap
        return view
    }

    func updateUIView(_ view: PreviewUIView, context: Context) {
        view.onTap = onTap
        view.show(hand, noHandBadge: showsNoHand && hand == nil)
    }
}

final class PreviewUIView: UIView {
    override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onTap: ((CGPoint) -> Void)?

    /// One bone layer and one point layer per finger, plus the palm and the thumb tip.
    private let palm = CAShapeLayer()
    private let fingerBones = Finger.allCases.map { _ in CAShapeLayer() }
    private let fingerPoints = Finger.allCases.map { _ in CAShapeLayer() }
    private let thumbTip = CAShapeLayer()
    private let noHand = UILabel()
    private static let pointRadius: CGFloat = 4
    private static let tipRadius: CGFloat = 9

    override init(frame: CGRect) {
        super.init(frame: frame)
        palm.strokeColor = UIColor.white.withAlphaComponent(0.8).cgColor
        palm.fillColor = nil
        palm.lineWidth = 2
        layer.addSublayer(palm)
        for (finger, (bones, points)) in zip(Finger.allCases, zip(fingerBones, fingerPoints)) {
            let color = Self.color(finger)
            bones.strokeColor = color.cgColor
            bones.fillColor = nil
            bones.lineWidth = 3
            points.fillColor = color.cgColor
            layer.addSublayer(bones)
            layer.addSublayer(points)
        }
        thumbTip.fillColor = Self.color(.thumb).cgColor
        thumbTip.strokeColor = UIColor.black.cgColor
        thumbTip.lineWidth = 2
        layer.addSublayer(thumbTip)

        noHand.text = "  No hand  "
        noHand.font = .preferredFont(forTextStyle: .headline)
        noHand.textColor = .white
        noHand.backgroundColor = .systemRed
        noHand.layer.cornerRadius = 8
        noHand.clipsToBounds = true
        noHand.isHidden = true
        noHand.translatesAutoresizingMaskIntoConstraints = false
        addSubview(noHand)
        NSLayoutConstraint.activate([
            noHand.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            noHand.centerXAnchor.constraint(equalTo: centerXAnchor),
        ])
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    required init?(coder: NSCoder) { nil }

    private static func color(_ finger: Finger) -> UIColor {
        let rgb = finger.rgb
        return UIColor(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        onTap?(previewLayer.captureDevicePointConverted(fromLayerPoint: gesture.location(in: self)))
    }

    func show(_ hand: [[Double]]?, noHandBadge: Bool) {
        noHand.isHidden = !noHandBadge
        let points = hand?.compactMap { point -> CGPoint? in
            guard point.count == 2 else { return nil }
            return previewLayer.layerPointConverted(fromCaptureDevicePoint: CGPoint(x: point[0], y: point[1]))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let points, points.count == 21 else {
            ([palm, thumbTip] + fingerBones + fingerPoints).forEach { $0.path = nil }
            return
        }
        let palmPath = UIBezierPath(cgPath: Self.path(bones: Finger.palmBones, points))
        palmPath.append(Self.circle(points[HandJoint.wrist.rawValue], Self.pointRadius))
        palm.path = palmPath.cgPath
        for (finger, (bones, dots)) in zip(Finger.allCases, zip(fingerBones, fingerPoints)) {
            bones.path = Self.path(bones: finger.bones, points)
            let path = UIBezierPath()
            for joint in finger.joints where Finger.of(joint: joint) == finger {
                path.append(Self.circle(points[joint], Self.pointRadius))
            }
            dots.path = path.cgPath
        }
        thumbTip.path = Self.circle(points[HandJoint.thumbTip.rawValue], Self.tipRadius).cgPath
    }

    private static func path(bones: [(Int, Int)], _ points: [CGPoint]) -> CGPath {
        let path = UIBezierPath()
        for (from, to) in bones {
            path.move(to: points[from])
            path.addLine(to: points[to])
        }
        return path.cgPath
    }

    private static func circle(_ center: CGPoint, _ radius: CGFloat) -> UIBezierPath {
        UIBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
}
