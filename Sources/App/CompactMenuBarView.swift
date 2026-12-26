import AppKit

/// Each source's name with its 5-hour limit above its weekly one, as small numbers or small bars.
@MainActor
final class CompactMenuBarView: NSView {
    private static let nameFont = NSFont.menuBarFont(ofSize: 0)
    private static let percentFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
    private static let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
    private static let rowHeight: CGFloat = 11
    private static let bar = NSSize(width: 30, height: 5)
    private static let itemGap: CGFloat = 12
    private static let nameGap: CGFloat = 5
    private static let columnGap: CGFloat = 4

    private var items: [MenuBarItem] = []
    private var style = MenuBarStyle.stacked

    override var isFlipped: Bool { true }

    /// Clicks belong to the status bar button underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ items: [MenuBarItem], style: MenuBarStyle) {
        guard items != self.items || style != self.style else { return }
        self.items = items
        self.style = style
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override var intrinsicContentSize: NSSize {
        let widths = items.map { nameWidth($0) + Self.nameGap + readingWidth($0) }
        return NSSize(
            width: ceil(widths.reduce(0, +) + Self.itemGap * CGFloat(max(items.count - 1, 0))),
            height: Self.rowHeight * 2
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        var x: CGFloat = 0
        for item in items {
            let name = Self.string(item.source.displayName, Self.nameFont, .labelColor)
            name.draw(at: NSPoint(x: x, y: (bounds.height - name.size().height) / 2))
            x += nameWidth(item) + Self.nameGap
            for (row, period) in QuotaPeriod.allCases.enumerated() {
                let middle = Self.rowHeight * (CGFloat(row) + 0.5)
                if style == .bars {
                    drawBar(item.window(for: period), x: x, middle: middle + (row == 0 ? 1 : -1))
                } else {
                    let percent = percentText(item, period), time = timeText(item, period)
                    let right = x + percentWidth(item)
                    percent.draw(at: NSPoint(x: right - percent.size().width, y: middle - percent.size().height / 2))
                    time.draw(at: NSPoint(x: right + Self.columnGap, y: middle - time.size().height / 2))
                }
            }
            x += readingWidth(item) + Self.itemGap
        }
    }

    private func drawBar(_ window: MenuBarWindow?, x: CGFloat, middle: CGFloat) {
        let track = NSRect(x: x, y: middle - Self.bar.height / 2, width: Self.bar.width, height: Self.bar.height)
        let shape = NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2)
        NSColor.labelColor.withAlphaComponent(0.25).setFill()
        shape.fill()
        guard let window, window.remainingPercent > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        shape.addClip()
        window.pace.severity.color.setFill()
        NSRect(x: x, y: track.minY, width: max(2, track.width * CGFloat(window.remainingPercent) / 100), height: track.height).fill()
    }

    private func nameWidth(_ item: MenuBarItem) -> CGFloat {
        ceil(Self.string(item.source.displayName, Self.nameFont, .labelColor).size().width)
    }

    private func percentWidth(_ item: MenuBarItem) -> CGFloat {
        ceil(QuotaPeriod.allCases.map { percentText(item, $0).size().width }.max() ?? 0)
    }

    private func readingWidth(_ item: MenuBarItem) -> CGFloat {
        if style == .bars { return Self.bar.width }
        let time = QuotaPeriod.allCases.map { timeText(item, $0).size().width }.max() ?? 0
        return percentWidth(item) + (time > 0 ? Self.columnGap + ceil(time) : 0)
    }

    /// Coloured only when the limit needs attention.
    private func percentText(_ item: MenuBarItem, _ period: QuotaPeriod) -> NSAttributedString {
        guard let window = item.window(for: period) else {
            return Self.string("–", Self.percentFont, .secondaryLabelColor)
        }
        let severity = window.pace.severity
        return Self.string(window.percentText, Self.percentFont, severity == .normal ? .labelColor : severity.color)
    }

    private func timeText(_ item: MenuBarItem, _ period: QuotaPeriod) -> NSAttributedString {
        Self.string(item.window(for: period)?.timeLeft ?? "", Self.timeFont, .secondaryLabelColor)
    }

    private static func string(_ text: String, _ font: NSFont, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }
}
