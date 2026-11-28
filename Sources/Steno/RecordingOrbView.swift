import AppKit
import QuartzCore
import StenoCore

/// The recording indicator: a gradient circle with a ring of bars that rise with the voice.
///
/// Everything that moves is a Core Animation animation, so the window server draws the frames at
/// the display's refresh rate and the app only does work when a new meter reading arrives.
final class RecordingOrbView: NSView {
    static let side: CGFloat = 56
    private static let barCount = 32
    private static let barWidth: CGFloat = 2
    private static let orbRadius: CGFloat = 12
    private static let ringRadius: CGFloat = 16
    private static let barReach: CGFloat = 9
    private static let meterInterval = 0.14

    private let ring = CAShapeLayer()
    private let glow = CALayer()
    private let orb = CALayer()
    private let gradient = CAGradientLayer()
    private let highlight = CAGradientLayer()
    private var palette: RecordingPalette?
    private var levels = [Double](repeating: 0, count: RecordingOrbView.barCount)
    private var loudness = 0.0

    override init(frame: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        wantsLayer = true
        buildLayers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: NSSize { NSSize(width: Self.side, height: Self.side) }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func buildLayers() {
        guard let layer else { return }
        let center = CGPoint(x: Self.side / 2, y: Self.side / 2)
        let diameter = Self.orbRadius * 2
        let orbBounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)

        ring.bounds = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        ring.position = center
        ring.fillColor = nil
        ring.lineWidth = Self.barWidth
        ring.lineCap = .round
        ring.path = Self.ringPath(levels)
        // Nothing sits behind the indicator, so a soft dark edge keeps the ring visible on light windows.
        ring.shadowColor = NSColor.black.cgColor
        ring.shadowOffset = .zero
        ring.shadowRadius = 1.6
        ring.shadowOpacity = 0.45

        glow.bounds = orbBounds
        glow.position = center
        glow.shadowPath = CGPath(ellipseIn: orbBounds, transform: nil)
        glow.shadowOffset = .zero
        glow.shadowRadius = 6
        glow.shadowOpacity = 0.7

        orb.bounds = orbBounds
        orb.position = center
        orb.cornerRadius = Self.orbRadius
        orb.masksToBounds = true
        orb.borderWidth = 0.5
        orb.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor

        gradient.frame = orbBounds
        gradient.startPoint = CGPoint(x: 0.15, y: 1)
        gradient.endPoint = CGPoint(x: 0.85, y: 0)

        // A soft light from the upper left gives the circle some depth.
        highlight.type = .radial
        highlight.frame = orbBounds
        highlight.startPoint = CGPoint(x: 0.32, y: 0.74)
        highlight.endPoint = CGPoint(x: 0.92, y: 0.14)
        highlight.colors = [NSColor.white.withAlphaComponent(0.34).cgColor, NSColor.white.withAlphaComponent(0).cgColor]

        orb.addSublayer(gradient)
        orb.addSublayer(highlight)
        layer.addSublayer(ring)
        layer.addSublayer(glow)
        layer.addSublayer(orb)
        for sublayer in [ring, glow, orb, gradient, highlight] { sublayer.actions = Self.noImplicitActions }
    }

    private static let noImplicitActions: [String: any CAAction] = [
        "path": NSNull(), "strokeColor": NSNull(), "colors": NSNull(), "shadowColor": NSNull(),
        "transform": NSNull(), "bounds": NSNull(), "position": NSNull()
    ]

    func update(meter: SpeechMeter, palette: RecordingPalette) {
        if palette != self.palette {
            self.palette = palette
            applyColors()
        }
        startAmbientMotion()
        let target = WaveformRing.levels(bands: meter.bands, bars: Self.barCount)
        let loudness = meter.bands.max() ?? 0
        guard target != levels || loudness != self.loudness else { return }
        let path = Self.ringPath(target)
        let scale = reduceMotion ? 1 : 1 + 0.07 * loudness
        if window != nil {
            // Start from what is on screen now, so a reading that arrives early doesn't jump.
            let morph = CABasicAnimation(keyPath: "path")
            morph.fromValue = ring.presentation()?.path ?? ring.path
            morph.toValue = path
            let pulse = CABasicAnimation(keyPath: "transform.scale")
            pulse.fromValue = orb.presentation()?.value(forKeyPath: "transform.scale") ?? 1
            pulse.toValue = scale
            for (animation, animated) in [(morph, ring as CALayer), (pulse, orb), (pulse, glow)] {
                animation.duration = Self.meterInterval
                animation.timingFunction = CAMediaTimingFunction(name: reduceMotion ? .linear : .easeOut)
                animated.add(animation, forKey: animation.keyPath)
            }
        }
        ring.path = path
        orb.setValue(scale, forKeyPath: "transform.scale")
        glow.setValue(scale, forKeyPath: "transform.scale")
        levels = target
        self.loudness = loudness
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        startAmbientMotion()
    }

    /// The ring drifts slowly around the circle and the gradient turns inside it.
    private func startAmbientMotion() {
        guard window != nil else { return }
        guard !reduceMotion else {
            ring.removeAnimation(forKey: "drift")
            gradient.removeAnimation(forKey: "drift")
            return
        }
        guard ring.animation(forKey: "drift") == nil else { return }
        for (target, seconds) in [(ring as CALayer, 28.0), (gradient, 9.0)] {
            let drift = CABasicAnimation(keyPath: "transform.rotation.z")
            drift.fromValue = 0
            drift.toValue = -2 * Double.pi
            drift.duration = seconds
            drift.repeatCount = .infinity
            target.add(drift, forKey: "drift")
        }
    }

    private func applyColors() {
        guard let palette else { return }
        let start = NSColor(palette.start), end = NSColor(palette.end)
        gradient.colors = [start.cgColor, end.cgColor]
        glow.shadowColor = end.cgColor
        ring.strokeColor = NSColor(palette.ring).cgColor
    }

    /// One short line for each bar, from the ring's inner edge outward. A resting bar is a dot.
    private static func ringPath(_ levels: [Double]) -> CGPath {
        let path = CGMutablePath()
        let center = CGPoint(x: side / 2, y: side / 2)
        for (index, level) in levels.enumerated() {
            let angle = CGFloat.pi / 2 - 2 * .pi * CGFloat(index) / CGFloat(levels.count)
            let reach = ringRadius + 0.5 + barReach * CGFloat(level)
            path.move(to: CGPoint(x: center.x + cos(angle) * ringRadius, y: center.y + sin(angle) * ringRadius))
            path.addLine(to: CGPoint(x: center.x + cos(angle) * reach, y: center.y + sin(angle) * reach))
        }
        return path
    }
}

private extension NSColor {
    convenience init(_ shade: RecordingPalette.Shade) {
        self.init(colorSpace: .sRGB, hue: shade.hue / 360, saturation: shade.saturation, brightness: shade.brightness, alpha: 1)
    }
}
