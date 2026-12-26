import Foundation

enum PercentageValidation {
    static func validateRemaining(fromUsed used: Double) throws -> Int {
        guard used.isFinite, used >= 0, used <= 100 else {
            throw ParseError.percentageOutOfRange(used)
        }
        return Int((100.0 - used).rounded())
    }

    static func validateRemaining(_ remaining: Double) throws -> Int {
        guard remaining.isFinite, remaining >= 0, remaining <= 100 else {
            throw ParseError.percentageOutOfRange(remaining)
        }
        return Int(remaining.rounded())
    }
}

public enum ClaudeParser {
    private static let monthMap: [String: Int] = [
        "jan": 1, "january": 1,
        "feb": 2, "february": 2,
        "mar": 3, "march": 3,
        "apr": 4, "april": 4,
        "may": 5,
        "jun": 6, "june": 6,
        "jul": 7, "july": 7,
        "aug": 8, "august": 8,
        "sep": 9, "sept": 9, "september": 9,
        "oct": 10, "october": 10,
        "nov": 11, "november": 11,
        "dec": 12, "december": 12
    ]

    public static func parse(
        _ output: String,
        now: Date,
        defaultTimeZone: TimeZone = .current
    ) throws -> SourceQuota {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ParseError.emptyInput
        }

        var fiveHour: QuotaWindow?
        var weekly: QuotaWindow?

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            let lower = line.lowercased()
            if lower.hasPrefix("current session:") {
                let rest = String(line.dropFirst("current session:".count))
                fiveHour = try parseWindowLine(rest, now: now, defaultTimeZone: defaultTimeZone)
            } else if lower.hasPrefix("current week (all models):") {
                let rest = String(line.dropFirst("current week (all models):".count))
                weekly = try parseWindowLine(rest, now: now, defaultTimeZone: defaultTimeZone)
            }
        }

        guard fiveHour != nil || weekly != nil else {
            throw ParseError.missingData("No Claude usage windows found")
        }

        return SourceQuota(fiveHour: fiveHour, weekly: weekly)
    }

    private static func parseWindowLine(
        _ text: String,
        now: Date,
        defaultTimeZone: TimeZone
    ) throws -> QuotaWindow {
        let percentPattern = #"(-?\d+(?:\.\d+)?)\s*%\s*used"#
        guard let percentRegex = try? NSRegularExpression(pattern: percentPattern, options: [.caseInsensitive]),
              let match = percentRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let valueRange = Range(match.range(at: 1), in: text),
              let used = Double(text[valueRange]) else {
            throw ParseError.malformedData("Missing usage percentage in Claude output")
        }

        let remaining = try PercentageValidation.validateRemaining(fromUsed: used)
        let resetsAt = parseResetClause(in: text, now: now, defaultTimeZone: defaultTimeZone)
        return QuotaWindow(remainingPercent: remaining, resetsAt: resetsAt)
    }

    static func parseResetClause(
        in text: String,
        now: Date,
        defaultTimeZone: TimeZone
    ) -> Date? {
        let resetPattern = #"resets\s+(.+?)\s*$"#
        guard let resetRegex = try? NSRegularExpression(pattern: resetPattern, options: [.caseInsensitive]),
              let match = resetRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let clauseRange = Range(match.range(at: 1), in: text) else {
            return nil
        }

        var whenText = String(text[clauseRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedZone = defaultTimeZone

        let zonePattern = #"^(.*?)\s*\(([^)]+)\)\s*$"#
        if let zoneRegex = try? NSRegularExpression(pattern: zonePattern),
           let zoneMatch = zoneRegex.firstMatch(in: whenText, range: NSRange(whenText.startIndex..., in: whenText)),
           let bodyRange = Range(zoneMatch.range(at: 1), in: whenText),
           let zoneRange = Range(zoneMatch.range(at: 2), in: whenText) {
            let zoneName = String(whenText[zoneRange]).trimmingCharacters(in: .whitespaces)
            guard let tz = TimeZone(identifier: zoneName) ?? TimeZone(abbreviation: zoneName) else {
                return nil
            }
            resolvedZone = tz
            whenText = String(whenText[bodyRange]).trimmingCharacters(in: .whitespaces)
        }

        return parseWhen(whenText, now: now, timeZone: resolvedZone)
    }

    static func parseWhen(_ text: String, now: Date, timeZone: TimeZone) -> Date? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let threshold = now.addingTimeInterval(-3600)

        // Form 1: "Dec 25 at 4:10pm", "Dec 28 at 6am", "Dec 25, 4:10pm"
        let dateTimePattern = #"^([A-Za-z]+)\s+(\d{1,2})(?:\s+at|\s*,)\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)$"#
        if let regex = try? NSRegularExpression(pattern: dateTimePattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)) {
            guard let monthRange = Range(match.range(at: 1), in: cleaned),
                  let dayRange = Range(match.range(at: 2), in: cleaned),
                  let hourRange = Range(match.range(at: 3), in: cleaned),
                  let meridiemRange = Range(match.range(at: 5), in: cleaned),
                  let month = monthMap[cleaned[monthRange].lowercased()],
                  let day = Int(cleaned[dayRange]),
                  let rawHour = Int(cleaned[hourRange]) else {
                return nil
            }

            let minute: Int
            if match.range(at: 4).location != NSNotFound,
               let minuteRange = Range(match.range(at: 4), in: cleaned),
               let parsedMinute = Int(cleaned[minuteRange]) {
                minute = parsedMinute
            } else {
                minute = 0
            }

            guard let hour24 = to24Hour(hour12: rawHour, meridiem: String(cleaned[meridiemRange])),
                  (0...59).contains(minute),
                  (1...31).contains(day) else {
                return nil
            }

            let nowYear = calendar.component(.year, from: now)
            let candidateYears = (nowYear - 1)...(nowYear + 4)
            var candidates: [Date] = []

            for year in candidateYears {
                var components = DateComponents()
                components.calendar = calendar
                components.timeZone = timeZone
                components.year = year
                components.month = month
                components.day = day
                components.hour = hour24
                components.minute = minute
                components.second = 0

                if let date = calendar.date(from: components) {
                    let verified = calendar.dateComponents([.year, .month, .day], from: date)
                    if verified.year == year && verified.month == month && verified.day == day {
                        candidates.append(date)
                    }
                }
            }

            return candidates.filter { $0 >= threshold }.min()
        }

        // Form 2: time only, e.g. "4:10pm", "6am"
        let timeOnlyPattern = #"^(\d{1,2})(?::(\d{2}))?\s*(am|pm)$"#
        if let regex = try? NSRegularExpression(pattern: timeOnlyPattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)) {
            guard let hourRange = Range(match.range(at: 1), in: cleaned),
                  let meridiemRange = Range(match.range(at: 3), in: cleaned),
                  let rawHour = Int(cleaned[hourRange]) else {
                return nil
            }

            let minute: Int
            if match.range(at: 2).location != NSNotFound,
               let minuteRange = Range(match.range(at: 2), in: cleaned),
               let parsedMinute = Int(cleaned[minuteRange]) {
                minute = parsedMinute
            } else {
                minute = 0
            }

            guard let hour24 = to24Hour(hour12: rawHour, meridiem: String(cleaned[meridiemRange])),
                  (0...59).contains(minute) else {
                return nil
            }

            let startOfToday = calendar.startOfDay(for: now)
            var candidates: [Date] = []
            for dayOffset in -1...1 {
                guard let targetDay = calendar.date(byAdding: .day, value: dayOffset, to: startOfToday) else {
                    continue
                }
                var dayParts = calendar.dateComponents([.year, .month, .day], from: targetDay)
                dayParts.timeZone = timeZone
                dayParts.hour = hour24
                dayParts.minute = minute
                dayParts.second = 0
                if let date = calendar.date(from: dayParts) {
                    candidates.append(date)
                }
            }

            return candidates.filter { $0 >= threshold }.min()
        }

        return nil
    }

    private static func to24Hour(hour12: Int, meridiem: String) -> Int? {
        guard (1...12).contains(hour12) else { return nil }
        switch meridiem.lowercased() {
        case "am":
            return hour12 == 12 ? 0 : hour12
        case "pm":
            return hour12 == 12 ? 12 : hour12 + 12
        default:
            return nil
        }
    }
}

public enum CodexParser {
    private struct Envelope: Decodable {
        let id: Int?
        let result: ResultBody?
        let error: ErrorBody?
    }

    private struct ErrorBody: Decodable {
        let code: Int?
        let message: String?
    }

    private struct ResultBody: Decodable {
        let rateLimits: RateLimits?
    }

    private struct RateLimits: Decodable {
        let primary: Bucket?
        let secondary: Bucket?
    }

    private struct Bucket: Decodable {
        let usedPercent: Double
        let windowDurationMins: Int
        let resetsAt: Double?
    }

    public static func isResponseId2(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8) else {
            return false
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let idValue = json["id"] else {
            return false
        }
        if let intId = idValue as? Int {
            return intId == 2
        }
        if let number = idValue as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return number.intValue == 2 && number.doubleValue == 2.0
        }
        return false
    }

    public static func parse(_ output: String) throws -> SourceQuota {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ParseError.emptyInput
        }

        let decoder = JSONDecoder()
        var matchedEnvelope: Envelope?

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, isResponseId2(line), let data = line.data(using: .utf8) else {
                continue
            }
            do {
                matchedEnvelope = try decoder.decode(Envelope.self, from: data)
                break
            } catch {
                throw ParseError.malformedData("Invalid Codex rateLimits response")
            }
        }

        guard let envelope = matchedEnvelope else {
            throw ParseError.missingData("No Codex rateLimits response found")
        }

        if let error = envelope.error {
            let message = error.message?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let message, !message.isEmpty {
                throw ParseError.remoteError(message)
            }
            if let code = error.code {
                throw ParseError.remoteError("Codex error \(code)")
            }
            throw ParseError.remoteError("Codex returned an error")
        }

        guard let rateLimits = envelope.result?.rateLimits else {
            throw ParseError.missingData("Missing rateLimits in Codex response")
        }

        var fiveHour: QuotaWindow?
        var weekly: QuotaWindow?

        for bucket in [rateLimits.primary, rateLimits.secondary].compactMap({ $0 }) {
            let remaining = try PercentageValidation.validateRemaining(fromUsed: bucket.usedPercent)
            let resetsAt = bucket.resetsAt.map { Date(timeIntervalSince1970: $0) }
            let window = QuotaWindow(remainingPercent: remaining, resetsAt: resetsAt)

            switch bucket.windowDurationMins {
            case 300:
                fiveHour = window
            case 10080:
                weekly = window
            default:
                break
            }
        }

        guard fiveHour != nil || weekly != nil else {
            throw ParseError.missingData("No 5-hour or weekly windows in Codex response")
        }

        return SourceQuota(fiveHour: fiveHour, weekly: weekly)
    }
}

public enum AgyParser {
    public static func parse(_ output: String) throws -> SourceQuota {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ParseError.emptyInput
        }

        let isoWithFractional = ISO8601DateFormatter()
        isoWithFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoStandard = ISO8601DateFormatter()
        isoStandard.formatOptions = [.withInternetDateTime]

        var fiveHour: QuotaWindow?
        var weekly: QuotaWindow?

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let columns = line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            guard columns.count >= 3 else { continue }
            guard columns[0].caseInsensitiveCompare("Gemini Models") == .orderedSame else { continue }

            let label = columns[1].lowercased()
            let percentField = columns[2]
            // agy sometimes prints this for the 5-hour limit once the weekly one is used up.
            if percentField == "disabled" { continue }
            guard percentField.hasSuffix("%") else {
                throw ParseError.malformedData("Invalid percentage in agy output")
            }
            let numberText = String(percentField.dropLast()).trimmingCharacters(in: .whitespaces)
            guard let rawPercent = Double(numberText) else {
                throw ParseError.malformedData("Invalid percentage in agy output")
            }
            let remaining = try PercentageValidation.validateRemaining(rawPercent)

            let resetsAt: Date?
            if columns.count >= 4, !columns[3].isEmpty {
                resetsAt = isoWithFractional.date(from: columns[3]) ?? isoStandard.date(from: columns[3])
            } else {
                resetsAt = nil
            }

            let window = QuotaWindow(remainingPercent: remaining, resetsAt: resetsAt)
            if label.contains("five hour") {
                fiveHour = window
            } else if label.contains("weekly") {
                weekly = window
            }
        }

        guard fiveHour != nil || weekly != nil else {
            throw ParseError.missingData("No Gemini usage rows found")
        }

        return SourceQuota(fiveHour: fiveHour, weekly: weekly)
    }
}

public enum DeepSeekParser {
    private struct Response: Decodable {
        let is_available: Bool
        let balance_infos: [RawInfo]
    }

    private struct RawInfo: Decodable {
        let currency: String
        let total_balance: String
    }

    private static let decimalPattern = #"^-?\d+(?:\.\d+)?$"#

    public static func parse(_ data: Data) throws -> DeepSeekBalance {
        guard !data.isEmpty else {
            throw ParseError.emptyInput
        }

        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw ParseError.malformedData("Invalid DeepSeek balance JSON")
        }

        let posix = Locale(identifier: "en_US_POSIX")
        var infos: [DeepSeekBalanceInfo] = []

        for raw in response.balance_infos {
            let currency = raw.currency.trimmingCharacters(in: .whitespacesAndNewlines)
            let balanceText = raw.total_balance.trimmingCharacters(in: .whitespacesAndNewlines)

            guard !currency.isEmpty else {
                throw ParseError.malformedData("Missing currency in DeepSeek balance")
            }
            guard balanceText.range(of: decimalPattern, options: .regularExpression) != nil,
                  let decimal = Decimal(string: balanceText, locale: posix),
                  !decimal.isNaN else {
                throw ParseError.malformedData("Invalid balance amount in DeepSeek response")
            }
            infos.append(DeepSeekBalanceInfo(currency: currency, totalBalance: decimal))
        }

        if infos.isEmpty && response.is_available {
            throw ParseError.missingData("No balance entries in DeepSeek response")
        }

        return DeepSeekBalance(isAvailable: response.is_available, balances: infos)
    }
}

public enum DeepSeekSettingsParser {
    private struct SettingsFile: Decodable {
        let env: EnvSection?
    }

    private struct EnvSection: Decodable {
        let API_KEY: String?
    }

    public static func parseAPIKey(from data: Data) throws -> String {
        guard !data.isEmpty else {
            throw ParseError.missingData("DeepSeek settings file is empty")
        }
        let decoded: SettingsFile
        do {
            decoded = try JSONDecoder().decode(SettingsFile.self, from: data)
        } catch {
            throw ParseError.malformedData("Cannot read DeepSeek settings")
        }
        guard let key = decoded.env?.API_KEY?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            throw ParseError.missingData("DeepSeek API key not found")
        }
        return key
    }
}
