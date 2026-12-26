import AppKit
import SwiftUI

extension QuotaSeverity {
    /// Darker shades on a light menu bar, where the system colours are hard to read.
    var color: NSColor {
        let (light, dark): (NSColor, NSColor)
        switch self {
        case .normal:
            (light, dark) = (NSColor(srgbRed: 0.05, green: 0.48, blue: 0.18, alpha: 1), .systemGreen)
        case .warning:
            (light, dark) = (NSColor(srgbRed: 0.68, green: 0.40, blue: 0.0, alpha: 1), NSColor(srgbRed: 1.0, green: 0.74, blue: 0.10, alpha: 1))
        case .critical:
            (light, dark) = (NSColor(srgbRed: 0.80, green: 0.10, blue: 0.10, alpha: 1), .systemRed)
        }
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }
}

/// One line of text that slides slowly, like a music player's title, when it is wider than `maxWidth`.
/// Core Animation does the movement, so the app itself stays idle.
@MainActor
final class MarqueeView: NSView {
    private static let maxWidth: CGFloat = 120
    private static let gap: CGFloat = 28
    private static let fade: CGFloat = 8
    private static let pointsPerSecond: CGFloat = 18
    private static let holdSeconds: CFTimeInterval = 3

    private let strip = CALayer()
    private var motionObserver: NSObjectProtocol?

    var text = NSAttributedString() {
        didSet { if text != oldValue { rebuild() } }
    }

    private var textWidth: CGFloat { ceil(text.size().width) }

    private var slides: Bool {
        textWidth > Self.maxWidth && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// With Reduce Motion on, all the text is shown and nothing moves.
    override var intrinsicContentSize: NSSize {
        NSSize(width: slides ? Self.maxWidth : textWidth, height: ceil(text.size().height))
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(strip)
        motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.rebuild() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Clicks belong to the status bar button underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// AppKit drops layer animations when a view leaves its window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        rebuild()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        drawStrip()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        drawStrip()
    }

    /// The whole strip is one image, because AppKit would only draw the part that starts out visible.
    private func drawStrip() {
        guard strip.bounds.width > 0 else { return }
        let scale = window?.backingScaleFactor ?? 2
        let copies = slides ? [0, textWidth + Self.gap] : [0]
        let text = text
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let image = NSImage(size: strip.bounds.size, flipped: false) { _ in
                for x in copies { text.draw(at: NSPoint(x: x, y: 0)) }
                return true
            }
            strip.contentsScale = scale
            strip.contents = image.cgImage(
                forProposedRect: nil, context: nil,
                hints: [.ctm: AffineTransform(scale: scale) as NSAffineTransform]
            )
        }
    }

    private func rebuild() {
        invalidateIntrinsicContentSize()
        let size = intrinsicContentSize
        let distance = textWidth + Self.gap
        strip.removeAnimation(forKey: "slide")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        strip.frame = NSRect(x: 0, y: 0, width: slides ? distance + textWidth : textWidth, height: size.height)
        drawStrip()
        layer?.mask = nil
        guard slides, window != nil else { return }

        let slideSeconds = CFTimeInterval(distance / Self.pointsPerSecond)
        let total = Self.holdSeconds + slideSeconds
        let slide = CAKeyframeAnimation(keyPath: "transform.translation.x")
        slide.values = [0, 0, -distance]
        slide.keyTimes = [0, NSNumber(value: Self.holdSeconds / total), 1]
        slide.duration = total
        slide.repeatCount = .infinity
        slide.isRemovedOnCompletion = false
        strip.add(slide, forKey: "slide")

        let mask = CAGradientLayer()
        mask.frame = NSRect(origin: .zero, size: size)
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        mask.locations = [0, NSNumber(value: Double(1 - Self.fade / size.width)), 1]
        layer?.mask = mask
    }
}
