import UIKit
import SwiftUI

// MARK: - WatermarkOverlayView

class TextWatermarkOverlayView: BaseWatermarkOverlayView {
    private var watermarks: [WatermarkConfig] = []
    private var watermarkLabels: [WatermarkLabel] = []
    private var isPaused = false

    func setWatermarks(_ configs: [WatermarkConfig]) {
        guard configs != watermarks else { return }
        watermarks = configs
        watermarkLabels.forEach { $0.removeFromSuperview() }
        watermarkLabels = configs.map { WatermarkLabel(config: $0) }
        watermarkLabels.reversed().forEach(addSubview)
        setNeedsLayout()
    }

    func pauseWatermarks() {
        guard !isPaused else { return }
        isPaused = true
        watermarkLabels.forEach { $0.pause() }
    }

    func resumeWatermarks() {
        guard isPaused else { return }
        isPaused = false
        watermarkLabels.forEach { $0.resume() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let area = effectiveArea else {
            watermarkLabels.forEach { $0.isHidden = true }
            return
        }
        for label in watermarkLabels {
            label.isHidden = false
            label.layoutIn(area: area, reservedBottom: reservedBottomHeight, isPaused: isPaused)
        }
    }
}

// MARK: - WatermarkLabel

private class WatermarkLabel: UILabel {
    let config: WatermarkConfig
    private lazy var motion = WatermarkMotion(
        view: self, x: config.x, y: config.y, animation: config.animation, randomTransitionDuration: 0.5
    )

    init(config: WatermarkConfig) {
        self.config = config
        super.init(frame: .zero)
        text = config.text
        font = UIFont.systemFont(ofSize: CGFloat(config.textSize))
        textColor = UIColor(argb: config.color, opacity: min(max(config.opacity, 0), 1))
        numberOfLines = 0
        clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func layoutIn(area: CGRect, reservedBottom: CGFloat, isPaused: Bool) {
        let inset = BaseWatermarkOverlayView.inset
        let maxWidth = max(area.width - 2 * inset, 0)
        let size = sizeThatFits(CGSize(width: maxWidth, height: .greatestFiniteMagnitude))
        motion.setPaused(isPaused)
        motion.layout(in: area, size: size, reservedBottom: reservedBottom, inset: inset)
    }

    func pause() {
        motion.setPaused(true)
    }

    func resume() {
        motion.setPaused(false)
    }
}

// MARK: - SwiftUI Bridge

@available(iOS 14.0, *)
struct TextWatermarkOverlayViewRepresentable: UIViewRepresentable {
    let watermarks: [WatermarkConfig]
    let reservedBottomHeight: CGFloat
    let labelsAreFrozen: Bool
    let watermarkContentRect: CGRect

    func makeUIView(context: Context) -> TextWatermarkOverlayView {
        let view = TextWatermarkOverlayView(frame: .zero)
        view.setWatermarks(watermarks)
        view.setReservedBottomHeight(reservedBottomHeight)
        view.setWatermarkContentRect(watermarkContentRect)
        if labelsAreFrozen {
            view.pauseWatermarks()
        }
        return view
    }

    func updateUIView(_ uiView: TextWatermarkOverlayView, context: Context) {
        uiView.setWatermarks(watermarks)
        uiView.setReservedBottomHeight(reservedBottomHeight)
        uiView.setWatermarkContentRect(watermarkContentRect)
        if labelsAreFrozen {
            uiView.pauseWatermarks()
        } else {
            uiView.resumeWatermarks()
        }
    }
}
