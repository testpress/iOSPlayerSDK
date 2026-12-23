import Foundation

/// Base protocol for all watermark configurations.
public protocol BaseWatermarkConfig {
    var x: Int64 { get set }
    var y: Int64 { get set }
    var opacity: Double { get set }
}

/// Configuration for displaying a text watermark over video playback.
///
/// Note: The `x` and `y` coordinates are ignored when `.random` animation is used
/// because both X and Y coordinates are randomized across the full video area.
/// When `.pingPong` animation is used, the `x` coordinate is ignored because the animation
/// spans horizontally from edge to edge.
public struct TextWatermarkConfig: BaseWatermarkConfig, Equatable {
    public var text: String
    public var x: Int64
    public var y: Int64
    public var color: Int64
    public var textSize: Double
    public var opacity: Double
    public var animation: WatermarkAnimation?

    public init(
        text: String,
        x: Int64 = 0,
        y: Int64 = 0,
        color: Int64 = 0xFFFFFFFF,
        textSize: Double = 14,
        opacity: Double = 0.3,
        animation: WatermarkAnimation? = nil
    ) {
        self.text = text
        self.x = x
        self.y = y
        self.color = color
        self.textSize = textSize
        self.opacity = opacity
        self.animation = animation
    }
}

/// Typealias for 100% backward compatibility.
public typealias WatermarkConfig = TextWatermarkConfig

/// Configuration for watermark animations.
public struct WatermarkAnimation: Equatable {
    public var type: WatermarkAnimationType
    /// Duration in milliseconds for the animation cycle or random position dwell time.
    public var duration: Int64

    public init(type: WatermarkAnimationType, duration: Int64 = 10000) {
        self.type = type
        self.duration = duration
    }
}

/// Supported watermark animation types.
public enum WatermarkAnimationType: Equatable {
    /// Bounces horizontally from edge to edge (ignoring configured `x` coordinate).
    case pingPong
    /// Periodically places the watermark at an unpredictable random position within the visible video area
    /// (ignoring both `x` and `y` coordinates).
    case random
}

/// Source of an image watermark.
public enum ImageWatermarkSource: Equatable {
    case url(String)
    /// An asset catalog image name or a path relative to the bundle's resources.
    case asset(String, bundle: Bundle = .main)
    /// Encoded image data.
    case bytes(Data)
}

/// Configuration for displaying an image watermark over video playback.
public struct ImageWatermarkConfig: BaseWatermarkConfig, Equatable {
    public var source: ImageWatermarkSource
    public var imageUrl: String {
        get {
            if case let .url(url) = source { return url }
            return ""
        }
        set { source = .url(newValue) }
    }
    public var width: Double
    public var height: Double
    public var x: Int64
    public var y: Int64
    public var opacity: Double
    /// Keep the watermark visible when the player controls are shown.
    public var showWhenControlsVisible: Bool
    /// Radius in points. Clamped to half the displayed image's shorter side.
    /// Negative and non-finite values are treated as zero.
    public var cornerRadius: Double
    /// Optional watermark movement while video is playing.
    public var animation: WatermarkAnimation?

    public init(
        imageUrl: String,
        width: Double = 48,
        height: Double = 48,
        x: Int64 = 92,
        y: Int64 = 88,
        opacity: Double = 1.0,
        showWhenControlsVisible: Bool = false,
        cornerRadius: Double = 0,
        animation: WatermarkAnimation? = nil
    ) {
        self.init(source: .url(imageUrl), width: width, height: height, x: x, y: y, opacity: opacity,
                  showWhenControlsVisible: showWhenControlsVisible, cornerRadius: cornerRadius, animation: animation)
    }

    public init(
        source: ImageWatermarkSource,
        width: Double = 48,
        height: Double = 48,
        x: Int64 = 92,
        y: Int64 = 88,
        opacity: Double = 1.0,
        showWhenControlsVisible: Bool = false,
        cornerRadius: Double = 0,
        animation: WatermarkAnimation? = nil
    ) {
        self.source = source
        self.width = max(width, 0)
        self.height = max(height, 0)
        self.x = min(max(x, 0), 100)
        self.y = min(max(y, 0), 100)
        self.opacity = min(max(opacity, 0.0), 1.0)
        self.showWhenControlsVisible = showWhenControlsVisible
        self.cornerRadius = cornerRadius
        self.animation = animation
    }
}
