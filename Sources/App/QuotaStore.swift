import Foundation
import ServiceManagement
import Combine

@MainActor
final class QuotaStore: ObservableObject {
    @Published var states: [QuotaSource: SourceState<SourceQuota>] = [
        .claude: SourceState(),
        .codex: SourceState(),
        .gemini: SourceState()
    ]
    @Published var deepSeek: SourceState<DeepSeekBalance> = SourceState()
    @Published var isRefreshing: Bool = false
    @Published var lastRefreshFinishedAt: Date?
    @Published var now: Date = Date()
    @Published var launchAtLogin: Bool = false
    @Published var launchAtLoginRequiresApproval: Bool = false
    @Published var launchAtLoginError: String?
    @Published var menuBarStyle = MenuBarStyle.text
    @Published var menuBarWidth = MenuBarWidth.full
    @Published var dropdownStyle = DropdownStyle.detailed

    var onPresentationChanged: (() -> Void)?

    private var refreshTimer: Timer?
    private var tickTimer: Timer?
    private var lastAutoResetRefreshAt: Date?

    private static let periodicInterval: TimeInterval = 5 * 60
    private static let panelStaleInterval: TimeInterval = 60
    private static let uiTickInterval: TimeInterval = 15
    private static let menuBarStyleKey = "menuBarStyle"
    private static let menuBarWidthKey = "menuBarWidth"
    private static let dropdownStyleKey = "dropdownStyle"

    init(startLiveTimers: Bool = true) {
        if startLiveTimers {
            let saved = UserDefaults.standard
            menuBarStyle = saved.string(forKey: Self.menuBarStyleKey).flatMap(MenuBarStyle.init) ?? .text
            menuBarWidth = MenuBarWidth(rawValue: saved.double(forKey: Self.menuBarWidthKey)) ?? .full
            dropdownStyle = saved.string(forKey: Self.dropdownStyleKey).flatMap(DropdownStyle.init) ?? .detailed
            syncLoginItemStatus()
            startTimers()
        }
    }

    var menuBarItems: [MenuBarItem] {
        QuotaRules.menuBarItems(states: states, now: now)
    }

    func startTimers() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: Self.periodicInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refresh()
            }
        }

        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: Self.uiTickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleTick()
            }
        }
    }

    func stopTimers() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        tickTimer?.invalidate()
        tickTimer = nil
    }

    func panelDidOpen() {
        now = Date()
        syncLoginItemStatus()
        onPresentationChanged?()

        let shouldRefresh: Bool
        if let last = lastRefreshFinishedAt {
            shouldRefresh = now.timeIntervalSince(last) > Self.panelStaleInterval
        } else {
            shouldRefresh = true
        }

        if shouldRefresh {
            Task { [weak self] in
                await self?.refresh()
            }
        }
    }

    func handleWake() {
        now = Date()
        onPresentationChanged?()
        Task { [weak self] in
            await self?.refresh()
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        now = Date()

        let result = await QuotaFetchers.fetchAll()
        let finishedAt = Date()
        now = finishedAt
        lastRefreshFinishedAt = finishedAt

        applyQuotaResult(result.claude, for: .claude, at: finishedAt)
        applyQuotaResult(result.codex, for: .codex, at: finishedAt)
        applyQuotaResult(result.gemini, for: .gemini, at: finishedAt)

        switch result.deepSeek {
        case .success(let balance):
            deepSeek.applySuccess(balance, at: finishedAt)
        case .failure(let error):
            deepSeek.applyFailure(error.localizedDescription)
        }

        isRefreshing = false
        onPresentationChanged?()
    }

    private func applyQuotaResult(
        _ result: Result<SourceQuota, FetchError>,
        for source: QuotaSource,
        at date: Date
    ) {
        var state = states[source] ?? SourceState()
        switch result {
        case .success(let quota):
            state.applySuccess(quota, at: date)
        case .failure(let error):
            state.applyFailure(error.localizedDescription)
        }
        states[source] = state
    }

    private func handleTick() {
        now = Date()
        onPresentationChanged?()

        // If any active reading just crossed its reset time, trigger a refresh (throttled).
        let hasNewlyResetWindow = states.values.contains { state in
            guard state.lastError == nil, let quota = state.value else { return false }
            let fiveReset = quota.fiveHour?.isReset(at: now) ?? false
            let weekReset = quota.weekly?.isReset(at: now) ?? false
            return fiveReset || weekReset
        }

        if hasNewlyResetWindow && !isRefreshing {
            let canTrigger: Bool
            if let last = lastAutoResetRefreshAt {
                canTrigger = now.timeIntervalSince(last) >= 120
            } else {
                canTrigger = true
            }
            if canTrigger {
                lastAutoResetRefreshAt = now
                Task { [weak self] in
                    await self?.refresh()
                }
            }
        }
    }

    func syncLoginItemStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled)
        launchAtLoginRequiresApproval = (status == .requiresApproval)
    }

    func saveDisplaySettings() {
        UserDefaults.standard.set(menuBarStyle.rawValue, forKey: Self.menuBarStyleKey)
        UserDefaults.standard.set(menuBarWidth.rawValue, forKey: Self.menuBarWidthKey)
        UserDefaults.standard.set(dropdownStyle.rawValue, forKey: Self.dropdownStyleKey)
        onPresentationChanged?()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            launchAtLoginError = ProcessEnvironment.truncateError(error.localizedDescription)
        }
        syncLoginItemStatus()
    }

    static func describeLoginStatus(_ status: SMAppService.Status) -> String {
        switch status {
        case .notRegistered: return "notRegistered"
        case .enabled: return "enabled"
        case .requiresApproval: return "requiresApproval"
        case .notFound: return "notFound"
        @unknown default: return "unknown"
        }
    }
}
