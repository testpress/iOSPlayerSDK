import AVFoundation
import CryptoKit
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

class ImageWatermarkOverlayView: BaseWatermarkOverlayView {
    private var configs: [ImageWatermarkConfig] = []
    private var imageViews: [ImageWatermarkItemView] = []
    private var areControlsVisible = false
    private var isPlaying = false

    private let imageCache: NSCache<NSString, LoadedWatermarkImage> = {
        let cache = NSCache<NSString, LoadedWatermarkImage>()
        cache.totalCostLimit = 4 * 1024 * 1024
        cache.countLimit = 32
        return cache
    }()

    func setImageWatermarks(_ newConfigs: [ImageWatermarkConfig]) {
        guard newConfigs != configs else { return }
        configs = newConfigs
        imageViews.forEach { $0.removeFromSuperview() }
        imageViews = newConfigs.map { ImageWatermarkItemView(config: $0, cache: imageCache) }
        updateVisibility(animated: false)
        imageViews.reversed().forEach(addSubview)
        setNeedsLayout()
    }

    func clearImageWatermarks() {
        setImageWatermarks([])
    }

    func setControlsVisible(_ isVisible: Bool, animated: Bool = true) {
        guard isVisible != areControlsVisible else { return }
        areControlsVisible = isVisible
        updateVisibility(animated: animated)
    }

    func setPlaying(_ playing: Bool) {
        guard playing != isPlaying else { return }
        isPlaying = playing
        updateVisibility(animated: false)
    }

    private func updateVisibility(animated: Bool) {
        for itemView in imageViews {
            let visible = !areControlsVisible || itemView.config.showWhenControlsVisible
            itemView.setPresentation(visible: visible, playing: isPlaying, animated: animated)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for itemView in imageViews {
            itemView.frame = bounds
            itemView.layoutIn(area: effectiveArea)
        }
    }
}

private final class LoadedWatermarkImage {
    let preview: UIImage
    let gifData: Data?

    init(preview: UIImage, gifData: Data? = nil) {
        self.preview = preview
        self.gifData = gifData
    }

    var cost: Int {
        let bitmapCost = preview.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        return bitmapCost + (gifData?.count ?? 0)
    }

    static func decode(_ data: Data) -> LoadedWatermarkImage? {
        guard let image = UIImage(data: data) else { return nil }
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        let isAnimatedGIF = source.map {
            (CGImageSourceGetType($0) as String?) == UTType.gif.identifier && CGImageSourceGetCount($0) > 1
        } ?? false
        return LoadedWatermarkImage(preview: image.preparingForDisplay() ?? image, gifData: isAnimatedGIF ? data : nil)
    }
}

private final class ImageWatermarkItemView: UIView {
    let config: ImageWatermarkConfig
    private let imageView = UIImageView(frame: .zero)
    private lazy var cornerMask = CAShapeLayer()
    private lazy var motion = WatermarkMotion(view: imageView, x: config.x, y: config.y, animation: config.animation)

    private var dataTask: URLSessionDataTask?
    private var loadedImage: LoadedWatermarkImage?
    private var isVisible = false
    private var isPlaying = false
    private var gifPlaybackID: UUID?

    init(config: ImageWatermarkConfig, cache: NSCache<NSString, LoadedWatermarkImage>) {
        self.config = config
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isHidden = true
        alpha = 0
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        addSubview(imageView)
        loadImage(cache: cache)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        dataTask?.cancel()
    }

    func setPresentation(visible: Bool, playing: Bool, animated: Bool) {
        if visible != isVisible {
            isVisible = visible
            let updateAlpha = { self.alpha = visible ? CGFloat(self.config.opacity) : 0 }
            if animated {
                UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut], animations: updateAlpha)
            } else {
                updateAlpha()
            }
        }
        isPlaying = playing
        updateAnimations()
    }

    func layoutIn(area: CGRect?) {
        isHidden = area == nil
        updateAnimations()
        guard let area = area else { return }
        let size = CGSize(width: max(0, config.width), height: max(0, config.height))
        motion.layout(in: area, size: size)
        updateCornerMask()
    }

    private func updateCornerMask() {
        guard config.cornerRadius.isFinite, config.cornerRadius > 0,
              let imageSize = imageView.image?.size, imageSize.width > 0, imageSize.height > 0,
              !imageView.bounds.isEmpty else { return }
        let displayedImage = AVMakeRect(aspectRatio: imageSize, insideRect: imageView.bounds)
        let radius = min(CGFloat(config.cornerRadius), min(displayedImage.width, displayedImage.height) / 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cornerMask.frame = imageView.bounds
        cornerMask.path = UIBezierPath(roundedRect: displayedImage, cornerRadius: radius).cgPath
        imageView.layer.mask = cornerMask
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateAnimations()
    }

    private func updateAnimations() {
        let shouldAnimate = loadedImage != nil && !isHidden && isVisible && window != nil
        motion.setPaused(!shouldAnimate || !isPlaying)
        guard shouldAnimate, let data = loadedImage?.gifData else {
            gifPlaybackID = nil
            return
        }
        guard gifPlaybackID == nil else { return }

        let playbackID = UUID()
        gifPlaybackID = playbackID
        let status = CGAnimateImageDataWithBlock(data as CFData, nil) { [weak self] _, frame, stop in
            guard let self = self, self.gifPlaybackID == playbackID else {
                stop.pointee = true
                return
            }
            self.imageView.image = UIImage(cgImage: frame)
        }
        if status != 0 {
            gifPlaybackID = nil
        }
    }

    private func loadImage(cache: NSCache<NSString, LoadedWatermarkImage>) {
        let display: (LoadedWatermarkImage) -> Void = { [weak self] loaded in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.loadedImage = loaded
                self.imageView.image = loaded.preview
                self.updateCornerMask()
                self.updateAnimations()
            }
        }

        switch config.source {
        case .url(let value):
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            guard let url = URL(string: trimmed) else {
                print("[ImageWatermark] Invalid image URL: \(trimmed)")
                return
            }
            let key = "url:\(url.absoluteString)" as NSString
            if let cached = cache.object(forKey: key) {
                display(cached)
                return
            }
            dataTask = URLSession.shared.dataTask(with: url) { data, response, error in
                if let error = error {
                    if (error as NSError).code != NSURLErrorCancelled {
                        print("[ImageWatermark] Failed to load image from \(url): \(error.localizedDescription)")
                    }
                    return
                }
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    print("[ImageWatermark] Failed to load image from \(url): HTTP \(http.statusCode)")
                    return
                }
                guard let data = data else {
                    print("[ImageWatermark] Empty image data from \(url)")
                    return
                }
                Self.decode(data, key: key, cache: cache, display: display)
            }
            dataTask?.resume()

        case .asset(let name, let bundle):
            let path = name as NSString
            let folder = path.deletingLastPathComponent
            let key = "asset:\(bundle.bundleURL.absoluteString):\(name)" as NSString
            if let cached = cache.object(forKey: key) {
                display(cached)
            } else if let url = bundle.url(forResource: path.lastPathComponent, withExtension: nil,
                                           subdirectory: folder.isEmpty ? nil : folder) {
                DispatchQueue.global(qos: .userInitiated).async {
                    guard let data = try? Data(contentsOf: url) else { return }
                    Self.decode(data, key: key, cache: cache, display: display)
                }
            } else if let image = UIImage(named: name, in: bundle, compatibleWith: traitCollection) {
                // UIKit manages the cache and trait variants for asset catalog images.
                display(LoadedWatermarkImage(preview: image))
            }

        case .bytes(let data):
            DispatchQueue.global(qos: .userInitiated).async {
                let key = "bytes:\(SHA256.hash(data: data))" as NSString
                Self.decode(data, key: key, cache: cache, display: display)
            }
        }
    }

    private static func decode(
        _ data: Data,
        key: NSString,
        cache: NSCache<NSString, LoadedWatermarkImage>,
        display: (LoadedWatermarkImage) -> Void
    ) {
        if let cached = cache.object(forKey: key) {
            display(cached)
        } else if let loaded = LoadedWatermarkImage.decode(data) {
            cache.setObject(loaded, forKey: key, cost: loaded.cost)
            display(loaded)
        } else {
            print("[ImageWatermark] Could not decode image data for \(key)")
        }
    }
}

@available(iOS 14.0, *)
struct ImageWatermarkOverlayViewRepresentable: UIViewRepresentable {
    let imageWatermarks: [ImageWatermarkConfig]
    let isControlsVisible: Bool
    let isPlaying: Bool
    let watermarkContentRect: CGRect

    func makeUIView(context: Context) -> ImageWatermarkOverlayView {
        let view = ImageWatermarkOverlayView(frame: .zero)
        view.setControlsVisible(isControlsVisible, animated: false)
        view.setPlaying(isPlaying)
        view.setImageWatermarks(imageWatermarks)
        view.setWatermarkContentRect(watermarkContentRect)
        return view
    }

    func updateUIView(_ uiView: ImageWatermarkOverlayView, context: Context) {
        uiView.setImageWatermarks(imageWatermarks)
        uiView.setWatermarkContentRect(watermarkContentRect)
        uiView.setControlsVisible(isControlsVisible)
        uiView.setPlaying(isPlaying)
    }
}
