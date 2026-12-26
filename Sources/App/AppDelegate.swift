import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let gauge = NSImageView()
    private let marquee = MarqueeView()
    private let compact = CompactMenuBarView()
    private var gaugeWidth: CGFloat = 0
    private var popover: NSPopover!
    private let store = QuotaStore(startLiveTimers: true)
    private var wakeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupPopover()

        store.onPresentationChanged = { [weak self] in
            self?.updateStatusItem()
        }
        updateStatusItem()

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.store.handleWake()
            }
        }

        Task { [weak self] in
            await self?.store.refresh()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.stopTimers()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        marquee.translatesAutoresizingMaskIntoConstraints = false
        let symbol = NSImage(systemSymbolName: "gauge.medium", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: NSFont.systemFontSize, weight: .regular)) ?? NSImage()
        gaugeWidth = ceil(symbol.size.width)
        gauge.image = symbol
        gauge.contentTintColor = .labelColor
        gauge.translatesAutoresizingMaskIntoConstraints = false
        gauge.unregisterDraggedTypes()
        button.addSubview(gauge)
        button.addSubview(marquee)
        compact.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(compact)
        NSLayoutConstraint.activate([
            gauge.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 4),
            gauge.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            marquee.leadingAnchor.constraint(equalTo: gauge.trailingAnchor, constant: 5),
            marquee.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            compact.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 4),
            compact.centerYAnchor.constraint(equalTo: button.centerYAnchor)
        ])
        button.target = self
        button.action = #selector(togglePopover(_:))
        button.setAccessibilityLabel("Quota Bar")
    }

    private func setupPopover() {
        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        let view = QuotaPopoverView(store: store, onQuit: {
            NSApp.terminate(nil)
        })
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = .preferredContentSize
        popover.contentViewController = controller
    }

    private func updateStatusItem() {
        guard let button = statusItem.button else { return }
        let items = store.menuBarItems
        button.setAccessibilityTitle("Quota Bar: " + (items.isEmpty ? "no readings" : items.map(\.text).joined(separator: ", ")))

        // With nothing to show, the gauge and a dash stand in for every style.
        let isCompact = store.menuBarStyle != .text && !items.isEmpty
        gauge.isHidden = isCompact
        marquee.isHidden = isCompact
        compact.isHidden = !isCompact
        if isCompact {
            compact.show(items, style: store.menuBarStyle)
            statusItem.length = 4 + compact.intrinsicContentSize.width + 4
            return
        }

        let font = NSFont(name: "MonoLisaNF-Regular", size: 12)
            ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
        let text = NSMutableAttributedString()

        func append(_ string: String, _ color: NSColor) {
            text.append(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color]))
        }

        for item in items {
            if text.length > 0 { text.append(MarqueeView.separator(font: font)) }
            append(item.source.displayName, .labelColor)
            for window in item.windows {
                append(" ", .labelColor)
                append(window.percentText, window.severity.color)
                append(window.countdownText, .secondaryLabelColor)
            }
        }
        if items.isEmpty { append("–", .labelColor) }

        if text.string != marquee.text.string { marquee.text = text }
        marquee.width = store.menuBarWidth
        statusItem.length = 4 + gaugeWidth + 5 + marquee.intrinsicContentSize.width + 4
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            store.panelDidOpen()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}
