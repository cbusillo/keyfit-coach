@preconcurrency import AVFoundation
import SwiftUI

/// The live camera picture. A tap marks a key's position in the tracker's picture coordinates, and a dot shows the
/// tracked thumb tip, so the geometry check can compare the two.
struct PreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    let tip: [Double]?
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
        view.showTip(tip)
    }
}

final class PreviewUIView: UIView {
    override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onTap: ((CGPoint) -> Void)?
    private let tipDot = CAShapeLayer()
    private static let tipRadius: CGFloat = 8

    override init(frame: CGRect) {
        super.init(frame: frame)
        tipDot.fillColor = UIColor.systemYellow.cgColor
        tipDot.isHidden = true
        layer.addSublayer(tipDot)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    required init?(coder: NSCoder) { nil }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        onTap?(previewLayer.captureDevicePointConverted(fromLayerPoint: gesture.location(in: self)))
    }

    func showTip(_ tip: [Double]?) {
        guard let tip, tip.count == 2 else {
            tipDot.isHidden = true
            return
        }
        let point = previewLayer.layerPointConverted(fromCaptureDevicePoint: CGPoint(x: tip[0], y: tip[1]))
        let radius = Self.tipRadius
        tipDot.path = UIBezierPath(ovalIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)).cgPath
        tipDot.isHidden = false
    }
}
