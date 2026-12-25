import Foundation

public enum QuotaSource: String, CaseIterable, Sendable, Identifiable {
    case claude
    case codex
    case gemini

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        }
    }
}

public struct QuotaWindow: Sendable, Equatable {
    public let remainingPercent: Int
    public let resetsAt: Date?
    /// Tokens logged on this Mac since the window opened. Nil when they couldn't be counted.
    public let tokens: TokenUsage?

    public init(remainingPercent: Int, resetsAt: Date?, tokens: TokenUsage? = nil) {
        self.remainingPercent = remainingPercent
        self.resetsAt = resetsAt
        self.tokens = tokens
    }

    public func isReset(at now: Date) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= now
    }
}

public struct SourceQuota: Sendable, Equatable {
    public let fiveHour: QuotaWindow?
    public let weekly: QuotaWindow?

    public init(fiveHour: QuotaWindow?, weekly: QuotaWindow?) {
        self.fiveHour = fiveHour
        self.weekly = weekly
    }
}

public struct DeepSeekBalanceInfo: Sendable, Equatable {
    public let currency: String
    public let totalBalance: Decimal

    public init(currency: String, totalBalance: Decimal) {
        self.currency = currency
        self.totalBalance = totalBalance
    }
}

public struct DeepSeekBalance: Sendable, Equatable {
    public let isAvailable: Bool
    public let balances: [DeepSeekBalanceInfo]

    public init(isAvailable: Bool, balances: [DeepSeekBalanceInfo]) {
        self.isAvailable = isAvailable
        self.balances = balances
    }
}

public struct SourceState<Value: Sendable & Equatable>: Sendable, Equatable {
    public var value: Value?
    public var lastUpdated: Date?
    public var lastError: String?

    public init(value: Value? = nil, lastUpdated: Date? = nil, lastError: String? = nil) {
        self.value = value
        self.lastUpdated = lastUpdated
        self.lastError = lastError
    }

    public func isExpired(at now: Date, maxAge: TimeInterval = QuotaRules.staleThresholdSeconds) -> Bool {
        guard let lastUpdated else { return true }
        return now.timeIntervalSince(lastUpdated) > maxAge
    }

    public func isStale(at now: Date, maxAge: TimeInterval = QuotaRules.staleThresholdSeconds) -> Bool {
        guard value != nil else { return false }
        return lastError != nil || isExpired(at: now, maxAge: maxAge)
    }

    public mutating func applySuccess(_ newValue: Value, at now: Date) {
        self.value = newValue
        self.lastUpdated = now
        self.lastError = nil
    }

    public mutating func applyFailure(_ message: String) {
        self.lastError = message
    }
}

public enum ParseError: Error, LocalizedError, Equatable, Sendable {
    case emptyInput
    case missingData(String)
    case percentageOutOfRange(Double)
    case malformedData(String)
    case remoteError(String)

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "Empty response"
        case .missingData(let detail):
            return detail
        case .percentageOutOfRange(let value):
            return "Percentage out of range: \(value)"
        case .malformedData(let detail):
            return detail
        case .remoteError(let message):
            return message
        }
    }
}
