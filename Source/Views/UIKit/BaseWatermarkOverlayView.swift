import UIKit

// MARK: - BaseWatermarkOverlayView

class BaseWatermarkOverlayView: UIView {
    static let inset: CGFloat = 16
    static let reservedBandGap: CGFloat = 4

    private(set) var reservedBottomHeight: CGFloat = 0
    private(set) var watermarkContentRect: CGRect?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    func setReservedBottomHeight(_ height: CGFloat) {
        let clamped = max(height, 0)
        guard clamped != reservedBottomHeight else { return }
        reservedBottomHeight = clamped
        setNeedsLayout()
    }

    func setWatermarkContentRect(_ rect: CGRect) {
        let effective = rect.isNull || rect.isEmpty ? nil : rect
        guard effective != watermarkContentRect else { return }
        watermarkContentRect = effective
        setNeedsLayout()
    }

    var effectiveArea: CGRect? {
        let area = watermarkContentRect ?? (bounds.isEmpty ? nil : bounds)
        guard let area = area, !area.isEmpty else { return nil }
        return area
    }

    static func calculateFrame(
        in area: CGRect,
        size: CGSize,
        xFrac: CGFloat,
        yFrac: CGFloat,
        reservedBottom: CGFloat = 0,
        inset: CGFloat = inset
    ) -> CGRect {
        let minX = area.origin.x + inset
        let maxX = max(area.origin.x + area.width - size.width - inset, minX)
        let minY = area.origin.y + inset
        let bottomInset = reservedBottom > 0 ? reservedBottom + reservedBandGap : inset
        let maxY = max(area.origin.y + area.height - size.height - bottomInset, minY)

        return CGRect(
            x: minX + (maxX - minX) * xFrac,
            y: minY + (maxY - minY) * yFrac,
            width: size.width,
            height: size.height
        )
    }
}

/// Positions a watermark inside the video area and preserves its phase across relayouts.
final class WatermarkMotion {
    private weak var view: UIView?
    private let animation: WatermarkAnimation?
    private var x: CGFloat
    private var y: CGFloat
    private let randomTransitionDuration: TimeInterval
    private var frameAt: ((CGFloat, CGFloat) -> CGRect)?
    private var isPaused = false
    private var timer: Timer?
    private var nextMoveTime: CFTimeInterval = 0
    private var timeRemaining: TimeInterval
    private var pingPongSpan: CGFloat?
    private var pingPongStart: CFTimeInterval?
    private var duration: TimeInterval { Double(max(animation?.duration ?? 10_000, 100)) / 1_000 }

    init(view: UIView, x: Int64, y: Int64, animation: WatermarkAnimation?, randomTransitionDuration: TimeInterval = 0) {
        self.view = view
        self.animation = animation
        self.randomTransitionDuration = randomTransitionDuration
        self.timeRemaining = Double(max(animation?.duration ?? 10_000, 100)) / 1_000

        switch animation?.type {
        case .random:
            self.x = .random(in: 0...1)
            self.y = .random(in: 0...1)
        case .pingPong:
            self.x = 0
            self.y = CGFloat(min(max(y, 0), 100)) / 100
        case .none:
            self.x = CGFloat(min(max(x, 0), 100)) / 100
            self.y = CGFloat(min(max(y, 0), 100)) / 100
        }
    }

    deinit {
        timer?.invalidate()
    }

    func layout(in area: CGRect, size: CGSize, reservedBottom: CGFloat = 0, inset: CGFloat = 0) {
        let calculateFrame = { (x: CGFloat, y: CGFloat) in
            BaseWatermarkOverlayView.calculateFrame(
                in: area, size: size, xFrac: x, yFrac: y, reservedBottom: reservedBottom, inset: inset
            )
        }
        frameAt = calculateFrame
        guard let view = view else { return }
        view.frame = calculateFrame(x, y)

        switch animation?.type {
        case .pingPong:
            let span = calculateFrame(1, y).minX - calculateFrame(0, y).minX
            installPingPongIfNeeded(on: view.layer, span: span)
        case .random:
            scheduleRandomMove()
        case .none:
            break
        }
    }

    func setPaused(_ paused: Bool) {
        guard animation != nil, paused != isPaused, let layer = view?.layer else { return }
        isPaused = paused
        let now = CACurrentMediaTime()

        if paused {
            if let timer = timer {
                timeRemaining = max(0, nextMoveTime - now)
                timer.invalidate()
                self.timer = nil
            }
            let pausedTime = layer.convertTime(now, from: nil)
            layer.speed = 0
            layer.timeOffset = pausedTime
        } else {
            let pausedTime = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            layer.beginTime = layer.convertTime(now, from: nil) - pausedTime
            if animation?.type == .random {
                scheduleRandomMove()
            }
        }
    }

    private func installPingPongIfNeeded(on layer: CALayer, span: CGFloat) {
        let key = "watermarkAnimation"
        guard span != pingPongSpan || layer.animation(forKey: key) == nil else { return }
        let motion = CABasicAnimation(keyPath: "transform.translation.x")
        motion.fromValue = 0
        motion.toValue = span
        motion.duration = duration
        motion.autoreverses = true
        motion.repeatCount = .infinity
        let start = pingPongStart ?? layer.convertTime(CACurrentMediaTime(), from: nil)
        motion.beginTime = start
        pingPongStart = start
        pingPongSpan = span
        layer.add(motion, forKey: key)
    }

    private func scheduleRandomMove() {
        guard !isPaused, timer == nil, frameAt != nil else { return }
        let interval = max(timeRemaining, 0.05)
        nextMoveTime = CACurrentMediaTime() + interval
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            self?.moveToRandomPosition()
        }
    }

    private func moveToRandomPosition() {
        timer = nil
        guard !isPaused, let view = view, let frameAt = frameAt else { return }
        x = .random(in: 0...1)
        y = .random(in: 0...1)
        let frame = frameAt(x, y)
        if randomTransitionDuration > 0 {
            UIView.animate(withDuration: randomTransitionDuration, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                view.frame = frame
            }
        } else {
            view.frame = frame
        }
        timeRemaining = duration
        scheduleRandomMove()
    }
}
