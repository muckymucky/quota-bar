import Foundation

public enum QuotaPeriod: Sendable, CaseIterable {
    case fiveHour, weekly

    public var length: TimeInterval {
        switch self {
        case .fiveHour: 5 * 3600
        case .weekly: 7 * 86400
        }
    }

    public var label: String {
        switch self {
        case .fiveHour: "5-hour"
        case .weekly: "Weekly"
        }
    }
}

/// Whether a limit will last until it resets, if it keeps being used at the same rate.
public struct QuotaPace: Sendable, Equatable {
    /// How many points the quota may trail the clock before it counts as too fast.
    private static let slack: Double = 5

    /// Share of the period still to go, from 0 to 1. Nil when the reset time isn't known.
    public let timeLeft: Double?
    /// Red when nearly gone, amber when it won't last. Without a reset time, only the amount left counts.
    public let severity: QuotaSeverity
    /// Nil when the limit lasts until its reset.
    public let runsOutIn: TimeInterval?

    public init(window: QuotaWindow, period: QuotaPeriod, now: Date) {
        let byAmount = QuotaRules.severity(forRemainingPercent: window.remainingPercent)
        guard let resetsAt = window.resetsAt else {
            timeLeft = nil
            severity = byAmount
            runsOutIn = nil
            return
        }
        let share = min(max(resetsAt.timeIntervalSince(now) / period.length, 0), 1)
        let remaining = Double(window.remainingPercent)
        let tooFast = remaining + Self.slack < share * 100
        timeLeft = share
        severity = byAmount == .critical ? .critical : tooFast ? .warning : .normal
        runsOutIn = tooFast ? remaining / (100 - remaining) * (1 - share) * period.length : nil
    }
}
