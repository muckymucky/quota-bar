import Foundation

public enum QuotaSeverity: Sendable, Equatable {
    case normal    // green
    case warning   // < 25% remaining (amber)
    case critical  // < 10% remaining (red)
}

public struct MenuBarItem: Sendable, Equatable {
    public let source: QuotaSource
    public let remainingPercent: Int
    public let isWeekly: Bool

    public var severity: QuotaSeverity { QuotaRules.severity(forRemainingPercent: remainingPercent) }
    public var percentText: String { "\(remainingPercent)%" + (isWeekly ? " wk" : "") }
    public var text: String { "\(source.displayName) \(percentText)" }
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

    /// Every source with a usable reading, in a fixed order. Shows the 5-hour window,
    /// or the weekly one when that is low and tighter, or is the only one.
    public static func menuBarItems(
        states: [QuotaSource: SourceState<SourceQuota>],
        now: Date
    ) -> [MenuBarItem] {
        QuotaSource.allCases.compactMap { source in
            guard let state = states[source],
                  state.lastError == nil,
                  let quota = state.value,
                  !state.isExpired(at: now, maxAge: staleThresholdSeconds),
                  quota.fiveHour?.isReset(at: now) != true else {
                return nil
            }

            if let weekly = quota.weekly,
               !weekly.isReset(at: now),
               weekly.remainingPercent < quota.fiveHour?.remainingPercent ?? .max,
               quota.fiveHour == nil || severity(forRemainingPercent: weekly.remainingPercent) != .normal {
                return MenuBarItem(source: source, remainingPercent: weekly.remainingPercent, isWeekly: true)
            }
            return quota.fiveHour.map {
                MenuBarItem(source: source, remainingPercent: $0.remainingPercent, isWeekly: false)
            }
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
