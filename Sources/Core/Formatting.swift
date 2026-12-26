import Foundation

public enum QuotaFormatting {
    public static func formatCountdown(until resetDate: Date, now: Date) -> String {
        let seconds = resetDate.timeIntervalSince(now)
        if seconds <= 0 {
            return "reset, refreshing"
        }
        let totalMinutes = Int(seconds / 60)
        if totalMinutes < 1 {
            return "resets in <1m"
        }
        if totalMinutes < 60 {
            return "resets in \(totalMinutes)m"
        }
        let totalHours = totalMinutes / 60
        if totalHours < 24 {
            let minutes = totalMinutes % 60
            if minutes == 0 {
                return "resets in \(totalHours)h"
            }
            return "resets in \(totalHours)h \(minutes)m"
        }
        let days = totalHours / 24
        let hours = totalHours % 24
        if hours == 0 {
            return "resets in \(days)d"
        }
        return "resets in \(days)d \(hours)h"
    }

    /// 4m, 5hr 59m, 2d 2hr: for the menu bar, where space is short.
    public static func formatShortCountdown(until resetDate: Date, now: Date) -> String {
        let minutes = Int(resetDate.timeIntervalSince(now) / 60)
        if minutes < 1 { return "<1m" }
        let (days, hours) = (minutes / 1440, minutes % 1440 / 60)
        let parts = days > 0 ? [(days, "d"), (hours, "hr")] : [(hours, "hr"), (minutes % 60, "m")]
        return parts.filter { $0.0 > 0 }.map { "\($0.0)\($0.1)" }.joined(separator: " ")
    }

    public static func formatRelativeAge(since date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 {
            return "just now"
        }
        let totalMinutes = Int(seconds / 60)
        if totalMinutes < 60 {
            return "\(totalMinutes) min ago"
        }
        let totalHours = totalMinutes / 60
        if totalHours < 24 {
            let minutes = totalMinutes % 60
            if minutes == 0 {
                return "\(totalHours)h ago"
            }
            return "\(totalHours)h \(minutes)m ago"
        }
        let days = totalHours / 24
        return "\(days)d ago"
    }

    public static func formatUpdatedFooter(since date: Date?, now: Date, isRefreshing: Bool) -> String {
        guard let date else {
            return isRefreshing ? "Updating…" : "Not updated yet"
        }
        let age = formatRelativeAge(since: date, now: now)
        if age == "just now" {
            return "Updated just now"
        }
        return "Updated \(age)"
    }

    public static func formatExactTime(_ date: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    public static func formatISO8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// 950, 12K, 1.4M, 238M: one decimal below ten.
    public static func formatTokenCount(_ count: Int) -> String {
        var value = Double(count)
        var unit = ""
        for next in ["K", "M", "B"] where value.rounded() >= 1000 {
            value /= 1000
            unit = next
        }
        let decimals = !unit.isEmpty && value < 9.95 ? 1 : 0
        return String(format: "%.\(decimals)f", value) + unit
    }

    public static func formatTokenBreakdown(_ tokens: TokenUsage) -> String {
        "New input \(formatTokenCount(tokens.input)) · cached \(formatTokenCount(tokens.cached)) · output \(formatTokenCount(tokens.output))"
    }

    public static func formatBalance(_ info: DeepSeekBalanceInfo) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 4
        let number = NSDecimalNumber(decimal: info.totalBalance)
        let amount = formatter.string(from: number) ?? "\(info.totalBalance)"
        return "\(info.currency) \(amount)"
    }
}
