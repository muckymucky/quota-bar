import Foundation

// MARK: - Minimal Test Runner

var totalTests = 0
var failures: [String] = []

@MainActor
func test(_ name: String, _ body: () throws -> Void) {
    totalTests += 1
    do {
        try body()
    } catch {
        failures.append("FAIL [\(name)]: unexpected error: \(error)")
    }
}

@MainActor
func expectEqual<T: Equatable>(
    _ actual: T,
    _ expected: T,
    _ message: String = "",
    file: String = #fileID,
    line: Int = #line
) {
    if actual != expected {
        let suffix = message.isEmpty ? "" : " (\(message))"
        failures.append("FAIL \(file):\(line)\(suffix): expected \(expected), got \(actual)")
    }
}

@MainActor
func expectTrue(
    _ condition: Bool,
    _ message: String = "",
    file: String = #fileID,
    line: Int = #line
) {
    if !condition {
        let suffix = message.isEmpty ? "" : ": \(message)"
        failures.append("FAIL \(file):\(line)\(suffix)")
    }
}

@MainActor
func expectThrows(
    _ message: String = "",
    file: String = #fileID,
    line: Int = #line,
    _ body: () throws -> Void
) {
    do {
        try body()
        let suffix = message.isEmpty ? "" : " (\(message))"
        failures.append("FAIL \(file):\(line)\(suffix): expected error, but succeeded")
    } catch {
        // Expected
    }
}

@MainActor
func expectThrowsError(
    _ expected: ParseError,
    _ message: String = "",
    file: String = #fileID,
    line: Int = #line,
    _ body: () throws -> Void
) {
    do {
        try body()
        let suffix = message.isEmpty ? "" : " (\(message))"
        failures.append("FAIL \(file):\(line)\(suffix): expected \(expected), but succeeded")
    } catch let error as ParseError {
        if error != expected {
            let suffix = message.isEmpty ? "" : " (\(message))"
            failures.append("FAIL \(file):\(line)\(suffix): expected \(expected), got \(error)")
        }
    } catch {
        let suffix = message.isEmpty ? "" : " (\(message))"
        failures.append("FAIL \(file):\(line)\(suffix): expected \(expected), got \(error)")
    }
}

func makeDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int,
    _ minute: Int,
    _ second: Int = 0,
    timeZone: TimeZone
) -> Date {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = timeZone
    let comps = DateComponents(
        timeZone: timeZone,
        year: year,
        month: month,
        day: day,
        hour: hour,
        minute: minute,
        second: second
    )
    return cal.date(from: comps)!
}

func loadFixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Tests/fixtures/\(name)")
    return try Data(contentsOf: url)
}

func loadFixtureString(_ name: String) throws -> String {
    let data = try loadFixture(name)
    return String(decoding: data, as: UTF8.self)
}

let utc = TimeZone(secondsFromGMT: 0)!
let london = TimeZone(identifier: "Europe/London")!
let newYork = TimeZone(identifier: "America/New_York")!
let fixedNow = makeDate(2026, 12, 25, 12, 44, 55, timeZone: utc)

// MARK: - 1. Fixture Tests

test("Claude fixture parses used-to-remaining and dates") {
    let text = try loadFixtureString("claude.txt")
    let quota = try ClaudeParser.parse(text, now: fixedNow, defaultTimeZone: utc)

    // 30% used -> 70% remaining, 12% used -> 88% remaining
    expectEqual(quota.fiveHour?.remainingPercent, 70)
    expectEqual(quota.fiveHour?.resetsAt, makeDate(2026, 12, 25, 16, 10, 0, timeZone: london))

    expectEqual(quota.weekly?.remainingPercent, 88)
    expectEqual(quota.weekly?.resetsAt, makeDate(2026, 12, 28, 6, 0, 0, timeZone: london))
}

test("Codex fixture parses used-to-remaining and ignores notifications") {
    let text = try loadFixtureString("codex.jsonl")
    let quota = try CodexParser.parse(text)

    // 80% used -> 20% remaining (windowDurationMins 300)
    expectEqual(quota.fiveHour?.remainingPercent, 20)
    expectEqual(quota.fiveHour?.resetsAt, Date(timeIntervalSince1970: 1_798_203_570))

    // 35% used -> 65% remaining (windowDurationMins 10080)
    expectEqual(quota.weekly?.remainingPercent, 65)
    expectEqual(quota.weekly?.resetsAt, Date(timeIntervalSince1970: 1_798_772_239))
}

test("agy fixture parses only Gemini Models rows (already remaining)") {
    let text = try loadFixtureString("agy.txt")
    let quota = try AgyParser.parse(text)

    expectEqual(quota.fiveHour?.remainingPercent, 90)
    expectEqual(quota.fiveHour?.resetsAt, makeDate(2026, 12, 25, 16, 30, 19, timeZone: utc))

    expectEqual(quota.weekly?.remainingPercent, 75)
    expectEqual(quota.weekly?.resetsAt, makeDate(2026, 12, 26, 2, 53, 9, timeZone: utc))
}

test("DeepSeek fixture parses balance and availability") {
    let data = try loadFixture("deepseek.json")
    let balance = try DeepSeekParser.parse(data)

    expectEqual(balance.isAvailable, true)
    expectEqual(balance.balances, [
        DeepSeekBalanceInfo(currency: "USD", totalBalance: Decimal(string: "12.50")!)
    ])
}

// MARK: - 2. Claude Parser Edge Cases

test("Claude time-only reset (no date) picks today when ahead") {
    let line = "Current session: 40% used · resets 4:10pm (Europe/London)"
    let quota = try ClaudeParser.parse(line, now: fixedNow, defaultTimeZone: utc)
    expectEqual(quota.fiveHour?.remainingPercent, 60)
    expectEqual(quota.fiveHour?.resetsAt, makeDate(2026, 12, 25, 16, 10, 0, timeZone: london))
    expectEqual(quota.weekly, nil)
}

test("Claude time-only reset just passed within 1 hour stays today") {
    let now = makeDate(2026, 12, 25, 16, 45, 0, timeZone: london) // 35 min after 4:10pm
    let line = "Current session: 90% used · resets 4:10pm (Europe/London)"
    let quota = try ClaudeParser.parse(line, now: now, defaultTimeZone: utc)
    expectEqual(quota.fiveHour?.remainingPercent, 10)
    expectEqual(quota.fiveHour?.resetsAt, makeDate(2026, 12, 25, 16, 10, 0, timeZone: london))
    expectTrue(quota.fiveHour!.isReset(at: now), "Just-passed reset should be marked as reset")
}

test("Claude time-only reset over 1 hour past rolls to next day") {
    let now = makeDate(2026, 12, 25, 17, 15, 0, timeZone: london) // 65 min after 4:10pm
    let line = "Current session: 20% used · resets 4:10pm (Europe/London)"
    let quota = try ClaudeParser.parse(line, now: now, defaultTimeZone: utc)
    expectEqual(quota.fiveHour?.resetsAt, makeDate(2026, 12, 26, 16, 10, 0, timeZone: london))
}

test("Claude date reset just passed within 1 hour does not jump a year") {
    let now = makeDate(2026, 12, 25, 16, 50, 0, timeZone: london) // 40 min after 4:10pm
    let line = "Current session: 100% used · resets Dec 25 at 4:10pm (Europe/London)"
    let quota = try ClaudeParser.parse(line, now: now, defaultTimeZone: utc)
    expectEqual(quota.fiveHour?.remainingPercent, 0)
    expectEqual(quota.fiveHour?.resetsAt, makeDate(2026, 12, 25, 16, 10, 0, timeZone: london))
}

test("Claude date reset across New Year forward") {
    let now = makeDate(2026, 12, 30, 12, 0, 0, timeZone: utc)
    let line = "Current week (all models): 12% used · resets Jan 2 at 6am (UTC)"
    let quota = try ClaudeParser.parse(line, now: now, defaultTimeZone: london)
    expectEqual(quota.weekly?.remainingPercent, 88)
    expectEqual(quota.weekly?.resetsAt, makeDate(2027, 1, 2, 6, 0, 0, timeZone: utc))
}

test("Claude date reset across New Year backward (just-passed Dec 31)") {
    let now = makeDate(2027, 1, 1, 0, 30, 0, timeZone: utc)
    let line = "Current session: 50% used · resets Dec 31 at 11:50pm (UTC)"
    let quota = try ClaudeParser.parse(line, now: now, defaultTimeZone: london)
    expectEqual(quota.fiveHour?.resetsAt, makeDate(2026, 12, 31, 23, 50, 0, timeZone: utc))
}

test("Claude date reset uses defaultTimeZone when zone omitted and honors named zone") {
    let line1 = "Current session: 0% used · resets 12am"
    let q1 = try ClaudeParser.parse(line1, now: makeDate(2026, 12, 25, 22, 0, 0, timeZone: newYork), defaultTimeZone: newYork)
    expectEqual(q1.fiveHour?.remainingPercent, 100)
    expectEqual(q1.fiveHour?.resetsAt, makeDate(2026, 12, 26, 0, 0, 0, timeZone: newYork))

    let line2 = "Current session: 25% used · resets Dec 25 at 12:30pm (America/New_York)"
    let q2 = try ClaudeParser.parse(line2, now: makeDate(2026, 12, 25, 10, 0, 0, timeZone: newYork), defaultTimeZone: utc)
    expectEqual(q2.fiveHour?.resetsAt, makeDate(2026, 12, 25, 12, 30, 0, timeZone: newYork))
}

test("Claude missing or unreadable reset keeps percentage and leaves reset nil") {
    let text = """
    Current session: 33% used · 1h of 5h
    Current week (all models): 10% used · resets someday soon (Mars/Olympus)
    """
    let quota = try ClaudeParser.parse(text, now: fixedNow, defaultTimeZone: utc)
    expectEqual(quota.fiveHour?.remainingPercent, 67)
    expectEqual(quota.fiveHour?.resetsAt, nil)
    expectEqual(quota.weekly?.remainingPercent, 90)
    expectEqual(quota.weekly?.resetsAt, nil)
}

test("Claude rejects out-of-range percentages, empty and garbage input") {
    expectThrowsError(.percentageOutOfRange(101)) {
        _ = try ClaudeParser.parse("Current session: 101% used", now: fixedNow, defaultTimeZone: utc)
    }
    expectThrowsError(.percentageOutOfRange(-5)) {
        _ = try ClaudeParser.parse("Current session: -5% used", now: fixedNow, defaultTimeZone: utc)
    }
    expectThrowsError(.emptyInput) {
        _ = try ClaudeParser.parse("   \n  ", now: fixedNow, defaultTimeZone: utc)
    }
    expectThrows {
        _ = try ClaudeParser.parse("some random garbage without usage info", now: fixedNow, defaultTimeZone: utc)
    }
}

// MARK: - 3. Codex Parser Edge Cases

test("Codex identifies windows by windowDurationMins even when swapped") {
    let input = """
    warning: noisy non-json startup line
    {"method":"notification/hello","params":{}}
    {"id":2,"result":{"rateLimits":{"primary":{"usedPercent":15,"windowDurationMins":10080,"resetsAt":1800000000},"secondary":{"usedPercent":60,"windowDurationMins":300,"resetsAt":1799000000}}}}
    trailing garbage
    """
    let quota = try CodexParser.parse(input)
    expectEqual(quota.fiveHour?.remainingPercent, 40)
    expectEqual(quota.fiveHour?.resetsAt, Date(timeIntervalSince1970: 1_799_000_000))
    expectEqual(quota.weekly?.remainingPercent, 85)
    expectEqual(quota.weekly?.resetsAt, Date(timeIntervalSince1970: 1_800_000_000))
}

test("Codex allows either primary or secondary to be null") {
    let onlyFiveHour = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":30,"windowDurationMins":300,"resetsAt":1799000000},"secondary":null}}}"#
    let q1 = try CodexParser.parse(onlyFiveHour)
    expectEqual(q1.fiveHour?.remainingPercent, 70)
    expectEqual(q1.weekly, nil)

    let onlyWeekly = #"{"id":2,"result":{"rateLimits":{"primary":null,"secondary":{"usedPercent":45,"windowDurationMins":10080,"resetsAt":1800000000}}}}"#
    let q2 = try CodexParser.parse(onlyWeekly)
    expectEqual(q2.fiveHour, nil)
    expectEqual(q2.weekly?.remainingPercent, 55)
}

test("Codex fails when both windows are null or on JSON-RPC error response") {
    let bothNull = #"{"id":2,"result":{"rateLimits":{"primary":null,"secondary":null}}}"#
    expectThrows {
        _ = try CodexParser.parse(bothNull)
    }

    let errResp = #"{"id":2,"error":{"code":-32000,"message":"Not authenticated"}}"#
    expectThrowsError(.remoteError("Not authenticated")) {
        _ = try CodexParser.parse(errResp)
    }
}

test("Codex rejects out-of-range percentage, empty and garbage input") {
    let badPct = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":105,"windowDurationMins":300,"resetsAt":1799000000},"secondary":null}}}"#
    expectThrowsError(.percentageOutOfRange(105)) {
        _ = try CodexParser.parse(badPct)
    }
    let negPct = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":-1,"windowDurationMins":300,"resetsAt":1799000000},"secondary":null}}}"#
    expectThrowsError(.percentageOutOfRange(-1)) {
        _ = try CodexParser.parse(negPct)
    }
    expectThrowsError(.emptyInput) {
        _ = try CodexParser.parse("")
    }
    expectThrows {
        _ = try CodexParser.parse("not json at all\n{\"id\":1,\"result\":{}}")
    }
}

test("Codex isResponseId2 helper distinguishes id 2 from notifications and id 1") {
    expectTrue(CodexParser.isResponseId2(#"{"id":2,"result":{}}"#))
    expectTrue(CodexParser.isResponseId2(#"{"id":2,"error":{"message":"boom"}}"#))
    expectTrue(!CodexParser.isResponseId2(#"{"id":1,"result":{}}"#))
    expectTrue(!CodexParser.isResponseId2(#"{"method":"skills/changed"}"#))
    expectTrue(!CodexParser.isResponseId2("not json"))
}

// MARK: - 4. agy Parser Edge Cases

test("agy fails when Gemini Models rows are missing even if other models exist") {
    let onlyOther = """
    Claude and GPT models\tWeekly Limit Remaining\t8%\t2027-01-01T03:22:20Z
    Claude and GPT models\tFive Hour Limit Remaining\t16%\t2026-12-25T13:24:33Z
    """
    expectThrows {
        _ = try AgyParser.parse(onlyOther)
    }
}

test("agy keeps the weekly reading when the 5-hour limit is disabled, and the menu bar shows it") {
    let quota = try AgyParser.parse("Gemini Models\tWeekly Limit Remaining\t0%\t2026-12-26T02:53:09Z\nGemini Models\tFive Hour Limit Remaining\tdisabled\t")
    expectEqual(quota.fiveHour, nil)
    expectEqual(quota.weekly?.remainingPercent, 0)

    let items = QuotaRules.menuBarItems(states: [.gemini: SourceState(value: quota, lastUpdated: fixedNow)], now: fixedNow)
    expectEqual(items.map(\.text), ["Gemini wk 0% 14hr 8m"])
}

test("agy rejects out-of-range percentage, empty and garbage input") {
    expectThrowsError(.percentageOutOfRange(101)) {
        _ = try AgyParser.parse("Gemini Models\tFive Hour Limit Remaining\t101%\t2026-12-25T16:30:19Z")
    }
    expectThrowsError(.percentageOutOfRange(-1)) {
        _ = try AgyParser.parse("Gemini Models\tWeekly Limit Remaining\t-1%\t2026-12-26T02:53:09Z")
    }
    expectThrowsError(.emptyInput) {
        _ = try AgyParser.parse(" \n ")
    }
    expectThrows {
        _ = try AgyParser.parse("random garbage text")
    }
}

// MARK: - 5. DeepSeek Parser Edge Cases

test("DeepSeek parses two currencies and is_available false") {
    let json = """
    {"is_available":false,"balance_infos":[{"currency":"USD","total_balance":"0.00"},{"currency":"CNY","total_balance":"12.50"}]}
    """
    let balance = try DeepSeekParser.parse(Data(json.utf8))
    expectEqual(balance.isAvailable, false)
    expectEqual(balance.balances, [
        DeepSeekBalanceInfo(currency: "USD", totalBalance: Decimal(string: "0.00")!),
        DeepSeekBalanceInfo(currency: "CNY", totalBalance: Decimal(string: "12.50")!)
    ])
    expectEqual(QuotaFormatting.formatBalance(balance.balances[0]), "USD 0.00")
    expectEqual(QuotaFormatting.formatBalance(balance.balances[1]), "CNY 12.50")
}

test("DeepSeek rejects malformed amounts, empty and garbage input") {
    expectThrowsError(.emptyInput) {
        _ = try DeepSeekParser.parse(Data())
    }
    expectThrows {
        _ = try DeepSeekParser.parse(Data("not json".utf8))
    }
    expectThrows {
        _ = try DeepSeekParser.parse(Data(#"{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"12.50abc"}]}"#.utf8))
    }
    expectThrows {
        _ = try DeepSeekParser.parse(Data(#"{"is_available":true,"balance_infos":[]}"#.utf8))
    }
}

test("DeepSeek settings parser extracts API_KEY and fails cleanly when missing") {
    let valid = Data(#"{"env":{"API_KEY":"sk-test-123"}}"#.utf8)
    expectEqual(try DeepSeekSettingsParser.parseAPIKey(from: valid), "sk-test-123")

    expectThrows {
        _ = try DeepSeekSettingsParser.parseAPIKey(from: Data(#"{"env":{}}"#.utf8))
    }
    expectThrows {
        _ = try DeepSeekSettingsParser.parseAPIKey(from: Data())
    }
}

// MARK: - 6. Menu Bar Title, Thresholds, Staleness & Reset Rules

test("Menu bar shows both windows of every source in a fixed order, each with its own severity") {
    let future = fixedNow.addingTimeInterval(3600)
    func state(_ fiveHour: Int, _ weekly: Int) -> SourceState<SourceQuota> {
        SourceState(
            value: SourceQuota(
                fiveHour: QuotaWindow(remainingPercent: fiveHour, resetsAt: future),
                weekly: QuotaWindow(remainingPercent: weekly, resetsAt: future)
            ),
            lastUpdated: fixedNow.addingTimeInterval(-60)
        )
    }

    let items = QuotaRules.menuBarItems(states: [.claude: state(84, 60), .codex: state(9, 24), .gemini: state(81, 0)], now: fixedNow)
    expectEqual(items.map(\.text), ["Claude 5h 84% 1hr wk 60% 1hr", "Codex 5h 9% 1hr wk 24% 1hr", "Gemini 5h 81% 1hr wk 0% 1hr"])
    expectEqual(items.map { $0.windows.map(\.severity) }, [[.normal, .normal], [.critical, .warning], [.normal, .critical]])
}

test("Menu bar countdowns are short, and left out when the reset time is unknown") {
    let expected: [(TimeInterval, String)] = [
        (59, "<1m"), (60, "1m"), (59 * 60, "59m"), (3600, "1hr"), (5 * 3600 + 59 * 60 + 59, "5hr 59m"),
        (86400 - 1, "23hr 59m"), (86400, "1d"), (2 * 86400 + 2 * 3600, "2d 2hr")
    ]
    for (seconds, text) in expected {
        expectEqual(QuotaFormatting.formatShortCountdown(until: fixedNow.addingTimeInterval(seconds), now: fixedNow), text)
    }
    let undated = SourceQuota(fiveHour: QuotaWindow(remainingPercent: 100, resetsAt: nil), weekly: nil)
    let items = QuotaRules.menuBarItems(states: [.claude: SourceState(value: undated, lastUpdated: fixedNow)], now: fixedNow)
    expectEqual(items.map(\.text), ["Claude 5h 100%"])
}

test("Menu bar leaves out only the window that has already reset") {
    func items(fiveHourReset: Date, weeklyReset: Date) -> [String] {
        QuotaRules.menuBarItems(states: [
            .gemini: SourceState(
                value: SourceQuota(
                    fiveHour: QuotaWindow(remainingPercent: 81, resetsAt: fiveHourReset),
                    weekly: QuotaWindow(remainingPercent: 0, resetsAt: weeklyReset)
                ),
                lastUpdated: fixedNow
            )
        ], now: fixedNow).map(\.text)
    }
    let future = fixedNow.addingTimeInterval(3600)
    expectEqual(items(fiveHourReset: future, weeklyReset: fixedNow), ["Gemini 5h 81% 1hr"])
    expectEqual(items(fiveHourReset: fixedNow, weeklyReset: future), ["Gemini wk 0% 1hr"])
    expectEqual(items(fiveHourReset: fixedNow, weeklyReset: fixedNow), [])
}

test("Menu bar severity edges: 25 green, 24 amber, 10 amber, 9 red") {
    expectEqual(QuotaRules.severity(forRemainingPercent: 25), .normal)
    expectEqual(QuotaRules.severity(forRemainingPercent: 24), .warning)
    expectEqual(QuotaRules.severity(forRemainingPercent: 10), .warning)
    expectEqual(QuotaRules.severity(forRemainingPercent: 9), .critical)
    expectEqual(QuotaRules.severity(forRemainingPercent: 0), .critical)
}

test("Menu bar skips failed, stale (>15 min), and already-reset readings") {
    let future = fixedNow.addingTimeInterval(3600)
    let past = fixedNow.addingTimeInterval(-10)

    let states: [QuotaSource: SourceState<SourceQuota>] = [
        // Failed on last refresh (even though value exists and is lowest)
        .claude: SourceState(
            value: SourceQuota(fiveHour: QuotaWindow(remainingPercent: 5, resetsAt: future), weekly: nil),
            lastUpdated: fixedNow.addingTimeInterval(-60),
            lastError: "Timed out"
        ),
        // Stale: 15 min + 1 sec old
        .codex: SourceState(
            value: SourceQuota(fiveHour: QuotaWindow(remainingPercent: 8, resetsAt: future), weekly: nil),
            lastUpdated: fixedNow.addingTimeInterval(-(15 * 60 + 1)),
            lastError: nil
        ),
        // Already reset
        .gemini: SourceState(
            value: SourceQuota(fiveHour: QuotaWindow(remainingPercent: 12, resetsAt: past), weekly: nil),
            lastUpdated: fixedNow.addingTimeInterval(-60),
            lastError: nil
        )
    ]

    expectEqual(QuotaRules.menuBarItems(states: states, now: fixedNow), [])

    // Exactly 15 min old (900 s) is NOT older than 15 min -> still usable
    var edgeStates = states
    edgeStates[.codex] = SourceState(
        value: SourceQuota(fiveHour: QuotaWindow(remainingPercent: 9, resetsAt: future), weekly: nil),
        lastUpdated: fixedNow.addingTimeInterval(-(15 * 60)),
        lastError: nil
    )
    let atBoundary = QuotaRules.menuBarItems(states: edgeStates, now: fixedNow)
    expectEqual(atBoundary.map(\.text), ["Codex 5h 9% 1hr"])
    expectEqual(atBoundary.map { $0.windows.map(\.severity) }, [[.critical]])
}

// MARK: - 7. Countdown & Relative Age Formatting

test("Countdown formatting covers past, <1m, minutes, hours+minutes, and days+hours beyond 24h") {
    expectEqual(QuotaFormatting.formatCountdown(until: fixedNow.addingTimeInterval(-5), now: fixedNow), "reset, refreshing")
    expectEqual(QuotaFormatting.formatCountdown(until: fixedNow, now: fixedNow), "reset, refreshing")
    expectEqual(QuotaFormatting.formatCountdown(until: fixedNow.addingTimeInterval(30), now: fixedNow), "resets in <1m")
    expectEqual(QuotaFormatting.formatCountdown(until: fixedNow.addingTimeInterval(45 * 60), now: fixedNow), "resets in 45m")
    expectEqual(QuotaFormatting.formatCountdown(until: fixedNow.addingTimeInterval(60 * 60), now: fixedNow), "resets in 1h")
    expectEqual(QuotaFormatting.formatCountdown(until: fixedNow.addingTimeInterval(84 * 60), now: fixedNow), "resets in 1h 24m")
    expectEqual(QuotaFormatting.formatCountdown(until: fixedNow.addingTimeInterval(23 * 3600 + 59 * 60), now: fixedNow), "resets in 23h 59m")
    expectEqual(QuotaFormatting.formatCountdown(until: fixedNow.addingTimeInterval(24 * 3600), now: fixedNow), "resets in 1d")
    expectEqual(QuotaFormatting.formatCountdown(until: fixedNow.addingTimeInterval(2 * 86400 + 14 * 3600 + 35 * 60), now: fixedNow), "resets in 2d 14h")
}

test("Relative age and footer formatting") {
    expectEqual(QuotaFormatting.formatUpdatedFooter(since: nil, now: fixedNow, isRefreshing: true), "Updating…")
    expectEqual(QuotaFormatting.formatUpdatedFooter(since: nil, now: fixedNow, isRefreshing: false), "Not updated yet")
    expectEqual(QuotaFormatting.formatUpdatedFooter(since: fixedNow.addingTimeInterval(-20), now: fixedNow, isRefreshing: false), "Updated just now")
    expectEqual(QuotaFormatting.formatUpdatedFooter(since: fixedNow.addingTimeInterval(-120), now: fixedNow, isRefreshing: false), "Updated 2 min ago")
    expectEqual(QuotaFormatting.formatRelativeAge(since: fixedNow.addingTimeInterval(-90 * 60), now: fixedNow), "1h 30m ago")
}

// MARK: - 8. Token Counting

private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

test("Claude log lines give input, cached and output, and skip DeepSeek and unrelated lines") {
    func line(model: String, type: String = "assistant") -> Data {
        Data(#"{"type":"\#(type)","timestamp":"2026-12-25T21:45:15.074Z","message":{"id":"msg_1","model":"\#(model)","usage":{"input_tokens":2,"cache_creation_input_tokens":1709,"cache_read_input_tokens":51179,"output_tokens":814}}}"#.utf8)
    }
    let parsed = ClaudeTokenLog.parse(line(model: "claude-opus-5-6"))
    expectEqual(parsed?.id, "msg_1")
    expectEqual(parsed?.event.usage, TokenUsage(input: 1711, cached: 51179, output: 814))
    expectEqual(parsed?.event.usage.total, 53704)
    expectEqual(parsed.map { Int($0.event.date.timeIntervalSince1970) }, Int(at("2026-12-25T21:45:15Z").timeIntervalSince1970))
    expectTrue(ClaudeTokenLog.parse(line(model: "deepseek-v4-pro")) == nil, "DeepSeek runs aren't Claude's")
    expectTrue(ClaudeTokenLog.parse(line(model: "claude-opus-5-6", type: "user")) == nil)
    expectTrue(ClaudeTokenLog.parse(Data(#"{"type":"assistant","mess"#.utf8)) == nil, "half-written last line")
}

test("Codex log counts each reading once and splits cached from new input") {
    func line(total: Int, input: Int, cached: Int, output: Int) -> Data {
        Data(#"{"timestamp":"2026-12-25T19:41:38.937Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":0,"cached_input_tokens":0,"output_tokens":0,"total_tokens":\#(total)},"last_token_usage":{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"output_tokens":\#(output),"total_tokens":\#(input + output)}}}}"#.utf8)
    }
    let empty = Data(#"{"timestamp":"2026-12-25T19:41:00.000Z","type":"event_msg","payload":{"type":"token_count","info":null}}"#.utf8)
    let first = line(total: 28952, input: 28729, cached: 0, output: 223)
    let second = line(total: 61251, input: 32206, cached: 28726, output: 93)
    let events = CodexTokenLog.parse([empty, first, second, second])
    expectEqual(events.map(\.usage), [
        TokenUsage(input: 28729, cached: 0, output: 223),
        TokenUsage(input: 3480, cached: 28726, output: 93)
    ])
}

test("agy records give usage and date, and skip Claude models and damaged data") {
    func varint(_ value: Int) -> [UInt8] {
        var value = value, out: [UInt8] = []
        repeat { out.append(UInt8(value & 0x7F) | (value > 0x7F ? 0x80 : 0)); value >>= 7 } while value > 0
        return out
    }
    func number(_ field: Int, _ value: Int) -> [UInt8] { varint(field << 3) + varint(value) }
    func bytes(_ field: Int, _ value: [UInt8]) -> [UInt8] { varint(field << 3 | 2) + varint(value.count) + value }
    func generation(model: String) -> [UInt8] {
        let usage = number(1, 1532) + number(2, 23005) + number(3, 180) + number(5, 158_124) + number(9, 148) + number(10, 32)
        return bytes(1, bytes(4, usage) + bytes(19, Array(model.utf8))) + bytes(2, varint(300) + varint(301))
    }
    let parsed = AgyTokenLog.parseGeneration(Data(generation(model: "gemini-4-neon")))
    expectEqual(parsed?.step, 300)
    expectEqual(parsed?.usage, TokenUsage(input: 23005, cached: 158_124, output: 180))
    expectTrue(AgyTokenLog.parseGeneration(Data(generation(model: "claude-opus-5-5-high"))) == nil)
    expectTrue(AgyTokenLog.parseGeneration(Data(generation(model: "gemini-4-neon").dropLast(3))) == nil)
    expectTrue(AgyTokenLog.parseGeneration(Data()) == nil)
    expectEqual(AgyTokenLog.parseStepDate(Data(bytes(1, number(1, 1_797_714_653) + number(2, 854_134_000)))), Date(timeIntervalSince1970: 1_797_714_653))
}

test("Tokens are summed from each window's own start") {
    let quota = SourceQuota(
        fiveHour: QuotaWindow(remainingPercent: 80, resetsAt: at("2026-12-26T02:00:00Z")),
        weekly: QuotaWindow(remainingPercent: 70, resetsAt: at("2026-12-28T06:00:00Z"))
    )
    expectEqual(quota.earliestWindowStart, at("2026-12-21T06:00:00Z"))
    func event(_ date: String, _ output: Int) -> TokenEvent { TokenEvent(date: at(date), usage: TokenUsage(output: output)) }
    let filled = quota.addingTokens(from: [
        event("2026-12-21T05:59:59Z", 1),
        event("2026-12-21T06:00:00Z", 10),
        event("2026-12-25T20:59:59Z", 100),
        event("2026-12-25T21:00:00Z", 1000)
    ])
    expectEqual(filled.fiveHour?.tokens?.total, 1000)
    expectEqual(filled.weekly?.tokens?.total, 1110)
    expectEqual(filled.fiveHour?.remainingPercent, 80)

    let undated = SourceQuota(fiveHour: QuotaWindow(remainingPercent: 100, resetsAt: nil), weekly: nil)
    expectEqual(undated.earliestWindowStart, nil)
    expectEqual(undated.addingTokens(from: []), undated)
}

test("Token counts are short, and the dump adds them as the last column") {
    let expected = [0: "0", 950: "950", 999: "999", 1000: "1.0K", 9949: "9.9K", 9950: "10K", 12_345: "12K", 999_499: "999K", 999_500: "1.0M", 238_000_000: "238M", 1_250_000_000: "1.2B"]
    for (count, text) in expected { expectEqual(QuotaFormatting.formatTokenCount(count), text) }

    let quota = SourceQuota(
        fiveHour: QuotaWindow(remainingPercent: 80, resetsAt: at("2026-12-26T02:00:00Z"), tokens: TokenUsage(input: 1, cached: 2, output: 3)),
        weekly: QuotaWindow(remainingPercent: 70, resetsAt: nil)
    )
    let lines = QuotaRules.formatDumpLines(states: [.claude: SourceState(value: quota)], deepSeek: SourceState())
    expectEqual(Array(lines.prefix(2)), [
        "Claude\t5-hour\t80% left\t2026-12-26T02:00:00Z\t6 tokens",
        "Claude\tweekly\t70% left\tunknown\ttokens unknown"
    ])
}

test("Tools are found in the usual places first, then on the inherited PATH") {
    let directories = ExecutableLocator.searchDirectories(home: "/h", path: "/usr/bin:/opt/homebrew/bin:/custom")
    expectEqual(directories.filter { $0 == "/opt/homebrew/bin" }.count, 1)

    func find(_ installed: String...) -> String? {
        ExecutableLocator.find("codex", in: directories, isExecutable: installed.contains)
    }
    expectEqual(find("/usr/local/bin/codex", "/h/.local/bin/codex"), "/h/.local/bin/codex")
    expectEqual(find("/custom/codex"), "/custom/codex")
    expectEqual(find("/usr/bin/claude"), nil)
}

test("Menu bar width is a share of the text, full still leaves some to scroll, and no scroll shows it all") {
    expectEqual(MenuBarWidth.allCases.map { $0.visibleWidth(ofText: 730) }, [183, 365, 548, 706, 730])
    expectEqual(MenuBarWidth.quarter.visibleWidth(ofText: 200), 96)
    expectEqual(MenuBarWidth.allCases.map { $0.visibleWidth(ofText: 192) }, [192, 192, 192, 192, 192])
}

test("Pace compares what is left with the time left, and says when a limit runs out") {
    let now = Date(timeIntervalSince1970: 1_798_202_695)
    func pace(_ percent: Int, _ period: QuotaPeriod, hoursLeft: Double?) -> QuotaPace {
        QuotaPace(
            window: QuotaWindow(remainingPercent: percent, resetsAt: hoursLeft.map { now.addingTimeInterval($0 * 3600) }),
            period: period, now: now
        )
    }
    // Plenty left but far too fast, and little left but about to reset.
    expectEqual(pace(64, .weekly, hoursLeft: 158).severity, .warning)
    expectEqual(pace(64, .weekly, hoursLeft: 158).runsOutIn.map { Int($0 / 60) }, 1066)
    expectEqual(pace(19, .weekly, hoursLeft: 14).severity, .normal)
    expectEqual(pace(19, .weekly, hoursLeft: 14).runsOutIn, nil)
    expectEqual(pace(9, .weekly, hoursLeft: 1).severity, .critical)
    // Half the period left: up to 5 points behind is still fine.
    expectEqual([45, 44].map { pace($0, .fiveHour, hoursLeft: 2.5).severity }, [.normal, .warning])
    expectEqual(pace(50, .fiveHour, hoursLeft: 2.5).timeLeft, 0.5)
    // Used up, a clock slightly off, and no reset time.
    expectEqual(pace(0, .fiveHour, hoursLeft: 1).runsOutIn, 0)
    expectEqual(pace(100, .fiveHour, hoursLeft: 5.1).timeLeft, 1)
    expectEqual(pace(100, .fiveHour, hoursLeft: 5.1).runsOutIn, nil)
    expectEqual(pace(20, .weekly, hoursLeft: nil).severity, .warning)
    expectEqual(pace(20, .weekly, hoursLeft: nil).timeLeft, nil)
}

test("Run-out estimates are rounded to one unit") {
    expectEqual([0, 19 * 60, 3599, 64_000, 50 * 3600].map { QuotaFormatting.formatRunsOut(in: $0) }, [
        "Running out now", "Runs out in about 19m at this rate", "Runs out in about 1h at this rate",
        "Runs out in about 18h at this rate", "Runs out in about 2d at this rate"
    ])
}

test("A menu bar item finds each limit by its period, so a missing one keeps its place") {
    let now = Date(timeIntervalSince1970: 1_798_202_695)
    let quota = SourceQuota(
        fiveHour: QuotaWindow(remainingPercent: 70, resetsAt: now.addingTimeInterval(-1)),
        weekly: QuotaWindow(remainingPercent: 88, resetsAt: now.addingTimeInterval(65 * 3600))
    )
    let item = QuotaRules.menuBarItems(states: [.claude: SourceState(value: quota, lastUpdated: now)], now: now).first
    expectEqual(item?.window(for: .fiveHour), nil)
    expectEqual(item?.window(for: .weekly)?.remainingPercent, 88)
    expectEqual(item?.window(for: .weekly)?.timeLeft, "2d 17h")
}

// MARK: - Summary

if failures.isEmpty {
    print("PASS: \(totalTests) tests passed.")
    exit(0)
} else {
    for failure in failures {
        fputs("\(failure)\n", stderr)
    }
    fputs("FAILED: \(failures.count) assertion(s) failed across \(totalTests) tests.\n", stderr)
    exit(1)
}
