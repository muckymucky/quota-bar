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

/// One line of text that rotates slowly without end, in a space just narrower than the text.
/// Text of `minWidth` or less stays still.
/// Core Animation does the movement, so the app itself stays idle.
@MainActor
final class MarqueeView: NSView {
    /// Goes between items, and between the last and the first, so the loop has no visible seam.
    static func separator(font: NSFont) -> NSAttributedString {
        NSAttributedString(string: " • ", attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
    }

    private static let minWidth: CGFloat = 192
    private static let hiddenWidth: CGFloat = 24
    private static let fade: CGFloat = 8
    private static let pointsPerSecond: CGFloat = 26

    private let strip = CALayer()
    private var motionObserver: NSObjectProtocol?

    var text = NSAttributedString() {
        didSet { if text != oldValue { rebuild() } }
    }

    private var textWidth: CGFloat { ceil(text.size().width) }

    private var visibleWidth: CGFloat { max(Self.minWidth, textWidth - Self.hiddenWidth) }

    private var loopSeparator: NSAttributedString {
        let font = text.length > 0 ? text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil
        return Self.separator(font: font ?? .systemFont(ofSize: NSFont.systemFontSize))
    }

    /// How far the strip moves before it looks the same again.
    private var loopWidth: CGFloat { ceil(textWidth + loopSeparator.size().width) }

    private var slides: Bool {
        textWidth > visibleWidth && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// With Reduce Motion on, all the text is shown and nothing moves.
    override var intrinsicContentSize: NSSize {
        NSSize(width: slides ? visibleWidth : textWidth, height: ceil(text.size().height))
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
        let parts: [(CGFloat, NSAttributedString)] = slides
            ? [(0, text), (textWidth, loopSeparator), (loopWidth, text)]
            : [(0, text)]
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let image = NSImage(size: strip.bounds.size, flipped: false) { _ in
                for (x, part) in parts { part.draw(at: NSPoint(x: x, y: 0)) }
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
        let distance = loopWidth
        // Carry on from the same place, so a new percentage doesn't jump back to the start.
        let offset = -(strip.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat ?? 0)
        strip.removeAnimation(forKey: "slide")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        strip.frame = NSRect(x: 0, y: 0, width: slides ? distance + textWidth : textWidth, height: size.height)
        drawStrip()
        layer?.mask = nil
        guard slides, window != nil else { return }

        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = 0
        slide.toValue = -distance
        slide.duration = CFTimeInterval(distance / Self.pointsPerSecond)
        slide.timeOffset = CFTimeInterval(offset.truncatingRemainder(dividingBy: distance) / Self.pointsPerSecond)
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
