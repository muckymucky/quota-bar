import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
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
        button.imagePosition = .imageLeading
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
        let presentation = store.menuBarPresentation

        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        var attributes: [NSAttributedString.Key: Any] = [.font: font]

        let accentColor: NSColor?
        switch presentation.severity {
        case .normal:
            accentColor = nil
        case .warning:
            accentColor = .systemOrange
        case .critical:
            accentColor = .systemRed
        }

        if let accentColor {
            attributes[.foregroundColor] = accentColor
        }

        button.contentTintColor = nil
        button.image = makeGaugeImage(color: accentColor)
        button.attributedTitle = NSAttributedString(string: " " + presentation.title, attributes: attributes)
        button.setAccessibilityTitle("Quota Bar: \(presentation.title)")
    }

    private func makeGaugeImage(color: NSColor?) -> NSImage? {
        let baseImage = NSImage(systemSymbolName: "gauge.medium", accessibilityDescription: "Quota Bar")
            ?? NSImage(systemSymbolName: "gauge", accessibilityDescription: "Quota Bar")
        guard let baseImage else { return nil }

        let sizeConfig = NSImage.SymbolConfiguration(pointSize: NSFont.systemFontSize, weight: .regular)
        if let color {
            let colorConfig = NSImage.SymbolConfiguration(paletteColors: [color])
            let configured = baseImage.withSymbolConfiguration(sizeConfig.applying(colorConfig)) ?? baseImage
            configured.isTemplate = false
            return configured
        } else {
            let configured = baseImage.withSymbolConfiguration(sizeConfig) ?? baseImage
            configured.isTemplate = true
            return configured
        }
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
