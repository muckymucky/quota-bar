import AppKit
import SwiftUI

@MainActor
enum SnapshotRenderer {
    static func renderAll(to directoryPath: String) throws {
        let dirURL = URL(fileURLWithPath: directoryPath, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let fixedNow = Date(timeIntervalSince1970: 1_798_202_695) // 2026-12-25T12:44:55Z
        let utc = TimeZone(secondsFromGMT: 0) ?? .current
        let enUS = Locale(identifier: "en_US")

        let normalStore = makeNormalStore(now: fixedNow)
        let problemsStore = makeProblemsStore(now: fixedNow)

        for (name, store) in [("normal", normalStore), ("problems", problemsStore)] {
            for dark in [false, true] {
                let suffix = dark ? "dark" : "light"
                for style in DropdownStyle.allCases {
                    store.dropdownStyle = style
                    try renderDropdown(
                        store: store, dark: dark, timeZone: utc, locale: enUS,
                        outputURL: dirURL.appendingPathComponent("\(name)-\(style.rawValue)-\(suffix).png")
                    )
                }
                for style in MenuBarStyle.allCases where style != .text {
                    let view = CompactMenuBarView()
                    view.show(store.menuBarItems, style: style)
                    try capture(
                        view, size: view.intrinsicContentSize, dark: dark,
                        outputURL: dirURL.appendingPathComponent("\(name)-menu-bar-\(style.rawValue)-\(suffix).png")
                    )
                }
            }
        }
        for style in MenuBarStyle.allCases {
            normalStore.menuBarStyle = style
            try renderDropdown(
                store: normalStore, dark: false, showsSettings: true, timeZone: utc, locale: enUS,
                outputURL: dirURL.appendingPathComponent("settings-\(style.rawValue).png")
            )
        }
    }

    private static func makeNormalStore(now: Date) -> QuotaStore {
        let store = QuotaStore(startLiveTimers: false)
        store.now = now
        let updated = now.addingTimeInterval(-120) // 2 min ago
        store.lastRefreshFinishedAt = updated
        store.launchAtLogin = true

        store.states[.claude] = SourceState(
            value: SourceQuota(
                fiveHour: QuotaWindow(remainingPercent: 70, resetsAt: now.addingTimeInterval(3 * 3600 + 25 * 60), tokens: TokenUsage(input: 500_000, cached: 20_000_000, output: 200_000)),
                weekly: QuotaWindow(remainingPercent: 88, resetsAt: now.addingTimeInterval(2 * 86400 + 17 * 3600), tokens: TokenUsage(input: 3_000_000, cached: 120_000_000, output: 1_000_000))
            ),
            lastUpdated: updated,
            lastError: nil
        )
        store.states[.codex] = SourceState(
            value: SourceQuota(
                fiveHour: QuotaWindow(remainingPercent: 8, resetsAt: now.addingTimeInterval(1 * 3600 + 24 * 60), tokens: TokenUsage(input: 200_000, cached: 10_000_000, output: 50_000)),
                weekly: QuotaWindow(remainingPercent: 64, resetsAt: now.addingTimeInterval(6 * 86400 + 14 * 3600), tokens: TokenUsage(input: 2_000_000, cached: 60_000_000, output: 200_000))
            ),
            lastUpdated: updated,
            lastError: nil
        )
        store.states[.gemini] = SourceState(
            value: SourceQuota(
                fiveHour: QuotaWindow(remainingPercent: 90, resetsAt: now.addingTimeInterval(3 * 3600 + 45 * 60), tokens: TokenUsage(input: 50_000, cached: 800_000, output: 10_000)),
                weekly: QuotaWindow(remainingPercent: 19, resetsAt: now.addingTimeInterval(14 * 3600 + 8 * 60), tokens: TokenUsage(input: 5_000_000, cached: 200_000_000, output: 2_000_000))
            ),
            lastUpdated: updated,
            lastError: nil
        )
        store.deepSeek = SourceState(
            value: DeepSeekBalance(
                isAvailable: true,
                balances: [DeepSeekBalanceInfo(currency: "USD", totalBalance: Decimal(string: "12.50")!)]
            ),
            lastUpdated: updated,
            lastError: nil
        )
        return store
    }

    private static func makeProblemsStore(now: Date) -> QuotaStore {
        let store = QuotaStore(startLiveTimers: false)
        store.now = now
        let updated = now.addingTimeInterval(-120) // 2 min ago
        store.lastRefreshFinishedAt = updated
        store.launchAtLogin = false

        // Stale source with earlier reading
        store.states[.claude] = SourceState(
            value: SourceQuota(
                fiveHour: QuotaWindow(remainingPercent: 61, resetsAt: now.addingTimeInterval(2 * 3600 + 10 * 60), tokens: TokenUsage(input: 940_000, cached: 41_000_000, output: 310_000)),
                weekly: QuotaWindow(remainingPercent: 88, resetsAt: now.addingTimeInterval(3 * 86400 + 5 * 3600), tokens: TokenUsage(input: 6_400_000, cached: 251_000_000, output: 1_800_000))
            ),
            lastUpdated: now.addingTimeInterval(-22 * 60),
            lastError: "Timed out after 30s"
        )
        // Under 10% (critical red)
        store.states[.codex] = SourceState(
            value: SourceQuota(
                fiveHour: QuotaWindow(remainingPercent: 7, resetsAt: now.addingTimeInterval(42 * 60)),
                weekly: QuotaWindow(remainingPercent: 41, resetsAt: now.addingTimeInterval(4 * 86400 + 2 * 3600))
            ),
            lastUpdated: updated,
            lastError: nil
        )
        // Failed with no earlier reading
        store.states[.gemini] = SourceState(
            value: nil,
            lastUpdated: nil,
            lastError: "agy exited with code 1"
        )
        // DeepSeek needing a top-up
        store.deepSeek = SourceState(
            value: DeepSeekBalance(
                isAvailable: false,
                balances: [DeepSeekBalanceInfo(currency: "USD", totalBalance: Decimal(string: "0.00")!)]
            ),
            lastUpdated: updated,
            lastError: nil
        )
        return store
    }

    private static func renderDropdown(
        store: QuotaStore,
        dark: Bool,
        showsSettings: Bool = false,
        timeZone: TimeZone,
        locale: Locale,
        outputURL: URL
    ) throws {
        let rootView = QuotaPopoverView(
            store: store,
            timeZone: timeZone,
            locale: locale,
            showsSettings: showsSettings,
            onQuit: {}
        )
        .environment(\.colorScheme, dark ? .dark : .light)

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)

        // Compute natural height at 300 pt width
        let targetWidth: CGFloat = 300
        hostingView.frame = NSRect(x: 0, y: 0, width: targetWidth, height: 10)
        hostingView.layoutSubtreeIfNeeded()
        let fittingSize = hostingView.fittingSize
        let size = NSSize(width: targetWidth, height: ceil(max(fittingSize.height, 100)))
        try capture(hostingView, size: size, dark: dark, outputURL: outputURL)
    }

    private static func capture(_ view: NSView, size: NSSize, dark: Bool, outputURL: URL) throws {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.frame = NSRect(origin: .zero, size: size)

        // Put into an offscreen window so AppKit controls and system colors resolve with exact appearance
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.isOpaque = true
        window.backgroundColor = .windowBackgroundColor
        window.contentView = view
        view.layoutSubtreeIfNeeded()

        let scale = 2
        let pixelWidth = Int(size.width) * scale
        let pixelHeight = Int(size.height) * scale

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw FetchError.message("Failed to allocate bitmap representation")
        }
        rep.size = size

        // Fill opaque background first, then draw view hierarchy into the 2x bitmap
        appearance?.performAsCurrentDrawingAppearance {
            if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = ctx
                NSColor.windowBackgroundColor.setFill()
                NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            view.cacheDisplay(in: view.bounds, to: rep)
        }

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw FetchError.message("Failed to encode PNG")
        }
        try pngData.write(to: outputURL)
    }
}
