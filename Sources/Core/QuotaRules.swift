import Foundation

public enum QuotaSeverity: Sendable, Equatable {
    case normal    // green
    case warning   // < 25% remaining (amber)
    case critical  // < 10% remaining (red)
}

public struct MenuBarWindow: Sendable, Equatable {
    public let label: String
    public let remainingPercent: Int
    /// Time until the reset. Nil when that isn't known.
    public let countdown: String?
    public let period: QuotaPeriod
    public let pace: QuotaPace
    /// The same time as `countdown`, written shorter for the stacked style.
    public let timeLeft: String?

    public var severity: QuotaSeverity { QuotaRules.severity(forRemainingPercent: remainingPercent) }
    public var percentText: String { "\(remainingPercent)%" }
    public var countdownText: String { countdown.map { " \($0)" } ?? "" }
}

public struct MenuBarItem: Sendable, Equatable {
    public let source: QuotaSource
    public let windows: [MenuBarWindow]

    /// Nil when that limit has no reading, or has just reset.
    public func window(for period: QuotaPeriod) -> MenuBarWindow? {
        windows.first { $0.period == period }
    }

    public var text: String {
        ([source.displayName] + windows.map { "\($0.label) \($0.percentText)\($0.countdownText)" }).joined(separator: " ")
    }
}

public enum QuotaRules {
    public static let staleThresholdSeconds: TimeInterval = 15 * 60
    public static let warningThresholdPercent: Int = 25
    public static let criticalThresholdPercent: Int = 10

    public static func severity(forRemainingPercent percent: Int) -> QuotaSeverity {
        if percent < criticalThresholdPercent {
            return .critical
        }
        if percent < warningThresholdPercent {
            return .warning
        }
        return .normal
    }

    /// Every source with a usable reading, in a fixed order, without windows that have already reset.
    public static func menuBarItems(
        states: [QuotaSource: SourceState<SourceQuota>],
        now: Date
    ) -> [MenuBarItem] {
        QuotaSource.allCases.compactMap { source in
            guard let state = states[source],
                  state.lastError == nil,
                  let quota = state.value,
                  !state.isExpired(at: now, maxAge: staleThresholdSeconds) else {
                return nil
            }

            let windows = [("5h", QuotaPeriod.fiveHour, quota.fiveHour), ("wk", .weekly, quota.weekly)].compactMap { label, period, window -> MenuBarWindow? in
                guard let window, !window.isReset(at: now) else { return nil }
                return MenuBarWindow(
                    label: label,
                    remainingPercent: window.remainingPercent,
                    countdown: window.resetsAt.map { QuotaFormatting.formatShortCountdown(until: $0, now: now) },
                    period: period,
                    pace: QuotaPace(window: window, period: period, now: now),
                    timeLeft: window.resetsAt.map { QuotaFormatting.formatTimeLeft(until: $0, now: now) }
                )
            }
            return windows.isEmpty ? nil : MenuBarItem(source: source, windows: windows)
        }
    }

    public static func formatDumpLines(
        states: [QuotaSource: SourceState<SourceQuota>],
        deepSeek: SourceState<DeepSeekBalance>
    ) -> [String] {
        var lines: [String] = []

        func tokenField(_ window: QuotaWindow) -> String {
            window.tokens.map { "\($0.total) tokens" } ?? "tokens unknown"
        }

        for source in QuotaSource.allCases {
            let state = states[source] ?? SourceState()
            if let error = state.lastError, state.value == nil {
                lines.append("\(source.displayName)\terror\t\(error)")
                continue
            }
            if let quota = state.value {
                if let fiveHour = quota.fiveHour {
                    let resetStr = fiveHour.resetsAt.map(QuotaFormatting.formatISO8601) ?? "unknown"
                    lines.append("\(source.displayName)\t5-hour\t\(fiveHour.remainingPercent)% left\t\(resetStr)\t\(tokenField(fiveHour))")
                }
                if let weekly = quota.weekly {
                    let resetStr = weekly.resetsAt.map(QuotaFormatting.formatISO8601) ?? "unknown"
                    lines.append("\(source.displayName)\tweekly\t\(weekly.remainingPercent)% left\t\(resetStr)\t\(tokenField(weekly))")
                }
                if let error = state.lastError {
                    lines.append("\(source.displayName)\terror\t\(error)")
                }
            } else {
                lines.append("\(source.displayName)\terror\tNo data")
            }
        }

        if let balance = deepSeek.value {
            if balance.balances.isEmpty {
                let status = balance.isAvailable ? "available" : "Top up needed"
                lines.append("DeepSeek\tbalance\tnone\t\(status)")
            } else {
                let status = balance.isAvailable ? "available" : "Top up needed"
                for info in balance.balances {
                    lines.append("DeepSeek\tbalance\t\(QuotaFormatting.formatBalance(info))\t\(status)")
                }
            }
            if let error = deepSeek.lastError {
                lines.append("DeepSeek\terror\t\(error)")
            }
        } else if let error = deepSeek.lastError {
            lines.append("DeepSeek\terror\t\(error)")
        } else {
            lines.append("DeepSeek\terror\tNo data")
        }

        return lines
    }
}
