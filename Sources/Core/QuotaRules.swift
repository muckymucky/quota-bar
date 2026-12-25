import Foundation

public enum QuotaSeverity: Sendable, Equatable {
    case normal
    case warning   // < 25% remaining (orange)
    case critical  // < 10% remaining (red)
}

public struct MenuBarPresentation: Sendable, Equatable {
    public let title: String
    public let severity: QuotaSeverity
    public let source: QuotaSource?
    public let remainingPercent: Int?

    public init(title: String, severity: QuotaSeverity, source: QuotaSource?, remainingPercent: Int?) {
        self.title = title
        self.severity = severity
        self.source = source
        self.remainingPercent = remainingPercent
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

    public static func menuBarPresentation(
        states: [QuotaSource: SourceState<SourceQuota>],
        now: Date
    ) -> MenuBarPresentation {
        var best: (source: QuotaSource, percent: Int)?

        for source in QuotaSource.allCases {
            guard let state = states[source],
                  state.lastError == nil,
                  let quota = state.value,
                  !state.isExpired(at: now, maxAge: staleThresholdSeconds),
                  let fiveHour = quota.fiveHour,
                  !fiveHour.isReset(at: now) else {
                continue
            }

            if let currentBest = best {
                if fiveHour.remainingPercent < currentBest.percent {
                    best = (source, fiveHour.remainingPercent)
                }
            } else {
                best = (source, fiveHour.remainingPercent)
            }
        }

        guard let chosen = best else {
            return MenuBarPresentation(title: "–", severity: .normal, source: nil, remainingPercent: nil)
        }

        return MenuBarPresentation(
            title: "\(chosen.source.displayName) \(chosen.percent)%",
            severity: severity(forRemainingPercent: chosen.percent),
            source: chosen.source,
            remainingPercent: chosen.percent
        )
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
