import Foundation

public struct TokenUsage: Sendable, Equatable {
    /// Fresh input, cache writes included.
    public var input: Int
    /// Input re-read from the prompt cache.
    public var cached: Int
    /// Output, thinking included.
    public var output: Int

    public init(input: Int = 0, cached: Int = 0, output: Int = 0) {
        self.input = input
        self.cached = cached
        self.output = output
    }

    public var total: Int { input + cached + output }

    public static func + (a: TokenUsage, b: TokenUsage) -> TokenUsage {
        TokenUsage(input: a.input + b.input, cached: a.cached + b.cached, output: a.output + b.output)
    }
}

public struct TokenEvent: Sendable, Equatable {
    public let date: Date
    public let usage: TokenUsage

    public init(date: Date, usage: TokenUsage) {
        self.date = date
        self.usage = usage
    }
}

extension SourceQuota {
    public static let fiveHourLength: TimeInterval = 5 * 3600
    public static let weeklyLength: TimeInterval = 7 * 86400

    /// Start of the earliest open window: no older event is needed.
    public var earliestWindowStart: Date? {
        [
            fiveHour?.resetsAt?.addingTimeInterval(-Self.fiveHourLength),
            weekly?.resetsAt?.addingTimeInterval(-Self.weeklyLength)
        ].compactMap { $0 }.min()
    }

    public func addingTokens(from events: [TokenEvent]) -> SourceQuota {
        func fill(_ window: QuotaWindow?, length: TimeInterval) -> QuotaWindow? {
            guard let window, let end = window.resetsAt else { return window }
            let start = end.addingTimeInterval(-length)
            let sum = events.reduce(TokenUsage()) { sum, event in
                event.date >= start && event.date < end ? sum + event.usage : sum
            }
            return QuotaWindow(remainingPercent: window.remainingPercent, resetsAt: end, tokens: sum)
        }
        return SourceQuota(
            fiveHour: fill(fiveHour, length: Self.fiveHourLength),
            weekly: fill(weekly, length: Self.weeklyLength)
        )
    }
}

private func parseLogDate(_ text: String) -> Date? {
    (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
        ?? (try? Date.ISO8601FormatStyle().parse(text))
}

public enum ClaudeTokenLog {
    public static let marker = "\"usage\""

    private struct Line: Decodable {
        struct Message: Decodable {
            let id: String
            let model: String
            let usage: Usage
        }
        struct Usage: Decodable {
            let input_tokens: Int?
            let cache_creation_input_tokens: Int?
            let cache_read_input_tokens: Int?
            let output_tokens: Int?
        }
        let type: String
        let timestamp: String
        let message: Message
    }

    /// Claude Code logs one reply on several lines with the same usage, so callers keep one event per id.
    /// `claude-ds` runs land in the same logs; they are DeepSeek's and return nil.
    public static func parse(_ line: Data) -> (id: String, event: TokenEvent)? {
        guard let entry = try? JSONDecoder().decode(Line.self, from: line),
              entry.type == "assistant",
              entry.message.model.hasPrefix("claude"),
              let date = parseLogDate(entry.timestamp) else { return nil }
        let usage = entry.message.usage
        return (entry.message.id, TokenEvent(date: date, usage: TokenUsage(
            input: (usage.input_tokens ?? 0) + (usage.cache_creation_input_tokens ?? 0),
            cached: usage.cache_read_input_tokens ?? 0,
            output: usage.output_tokens ?? 0
        )))
    }
}

public enum CodexTokenLog {
    public static let marker = "\"token_count\""

    private struct Line: Decodable {
        struct Payload: Decodable {
            let type: String
            let info: Info?
        }
        struct Info: Decodable {
            let total_token_usage: Usage
            let last_token_usage: Usage
        }
        struct Usage: Decodable {
            let input_tokens: Int
            let cached_input_tokens: Int
            let output_tokens: Int
            let total_tokens: Int
        }
        let timestamp: String
        let payload: Payload
    }

    /// Events of one session file. Codex repeats a reading when nothing was spent: the running total stays the same.
    public static func parse(_ lines: [Data]) -> [TokenEvent] {
        var events: [TokenEvent] = []
        var lastTotal: Int?
        for data in lines {
            guard let line = try? JSONDecoder().decode(Line.self, from: data),
                  line.payload.type == "token_count",
                  let info = line.payload.info,
                  info.total_token_usage.total_tokens != lastTotal,
                  let date = parseLogDate(line.timestamp) else { continue }
            lastTotal = info.total_token_usage.total_tokens
            let last = info.last_token_usage
            events.append(TokenEvent(date: date, usage: TokenUsage(
                input: last.input_tokens - last.cached_input_tokens,
                cached: last.cached_input_tokens,
                output: last.output_tokens
            )))
        }
        return events
    }
}

/// `agy` stores each reply as an undocumented protobuf blob. Field numbers were read off real
/// conversations on 2026-12-25; output (3) always equalled thinking (9) plus reply (10).
public enum AgyTokenLog {
    /// Usage of one `gen_metadata` row and the step that dates it. Nil for other vendors' models.
    public static func parseGeneration(_ blob: Data) -> (step: Int, usage: TokenUsage)? {
        guard let root = Protobuf(blob),
              let step = root.firstPackedVarint(2),
              let generation = root.message(1),
              let model = generation.string(19), model.hasPrefix("gemini"),
              let usage = generation.message(4) else { return nil }
        return (step, TokenUsage(
            input: usage.varint(2) ?? 0,
            cached: usage.varint(5) ?? 0,
            output: usage.varint(3) ?? 0
        ))
    }

    /// Creation time in a `steps.metadata` blob.
    public static func parseStepDate(_ blob: Data) -> Date? {
        guard let seconds = Protobuf(blob)?.message(1)?.varint(1) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }
}

private struct Protobuf {
    private var varints: [Int: Int] = [:]
    private var bytes: [Int: Data] = [:]

    /// Keeps the first value of each field. Nil if the data isn't a valid message.
    init?(_ data: Data) {
        var rest = data[...]
        while !rest.isEmpty {
            guard let key = Self.readVarint(&rest) else { return nil }
            let field = Int(key >> 3)
            switch key & 7 {
            case 0:
                guard let value = Self.readVarint(&rest) else { return nil }
                if varints[field] == nil { varints[field] = Int(truncatingIfNeeded: value) }
            case 1:
                guard rest.count >= 8 else { return nil }
                rest = rest.dropFirst(8)
            case 2:
                guard let length = Self.readVarint(&rest), length <= UInt64(rest.count) else { return nil }
                if bytes[field] == nil { bytes[field] = Data(rest.prefix(Int(length))) }
                rest = rest.dropFirst(Int(length))
            case 5:
                guard rest.count >= 4 else { return nil }
                rest = rest.dropFirst(4)
            default:
                return nil
            }
        }
    }

    func varint(_ field: Int) -> Int? { varints[field] }
    func message(_ field: Int) -> Protobuf? { bytes[field].flatMap { Protobuf($0) } }
    func string(_ field: Int) -> String? { bytes[field].flatMap { String(data: $0, encoding: .utf8) } }

    func firstPackedVarint(_ field: Int) -> Int? {
        if let value = varints[field] { return value }
        guard var data = bytes[field] else { return nil }
        return Self.readVarint(&data).map { Int(truncatingIfNeeded: $0) }
    }

    private static func readVarint(_ data: inout Data) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while shift < 64, let byte = data.popFirst() {
            result |= UInt64(byte & 0x7F) << shift
            if byte < 0x80 { return result }
            shift += 7
        }
        return nil
    }
}
