import SwiftUI

/// One limit, ready to show in the Lines, Numbers and Rings styles.
struct LimitReading: Identifiable {
    let period: QuotaPeriod
    /// Nil when there is no reading, or the limit has just reset.
    let percent: Int?
    let pace: QuotaPace?
    let time: String
    let details: String
    let isStale: Bool

    var id: QuotaPeriod { period }

    init(period: QuotaPeriod, window: QuotaWindow?, now: Date, isStale: Bool, timeZone: TimeZone, locale: Locale) {
        self.period = period
        self.isStale = isStale
        guard let window, !window.isReset(at: now) else {
            percent = nil
            pace = nil
            time = window == nil ? "–" : "refreshing"
            details = window == nil ? "Unavailable" : "Reset, refreshing"
            return
        }
        let pace = QuotaPace(window: window, period: period, now: now)
        percent = window.remainingPercent
        self.pace = pace
        time = window.resetsAt.map { QuotaFormatting.formatTimeLeft(until: $0, now: now) } ?? "–"
        details = [
            window.resetsAt.map { "Resets \(QuotaFormatting.formatExactTime($0, timeZone: timeZone, locale: locale))" },
            pace.runsOutIn.map(QuotaFormatting.formatRunsOut),
            window.tokens.map { "\(QuotaFormatting.formatTokenCount($0.total)) tokens used on this Mac\n\(QuotaFormatting.formatTokenBreakdown($0))" }
        ].compactMap { $0 }.joined(separator: "\n")
    }

    var percentText: String { percent.map { "\($0)%" } ?? "–" }
    var fraction: Double { Double(percent ?? 0) / 100 }
    var warning: String? { isStale ? nil : pace?.runsOutIn.map(QuotaFormatting.formatRunsOut) }

    var fillColor: Color {
        guard let pace, !isStale else { return .secondary }
        return Color(nsColor: pace.severity.color)
    }

    var textColor: Color {
        guard let pace else { return .secondary }
        return isStale ? .secondary : pace.severity == .normal ? .primary : fillColor
    }
}

private extension View {
    func describes(_ reading: LimitReading, of sourceName: String) -> some View {
        contentShape(Rectangle())
            .help(reading.details)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(sourceName) \(reading.period.label): " + (reading.percent.map { "\($0)% left. " } ?? "") + reading.details)
    }
}

/// Name, bar, percentage and time left on one line, so the numbers form columns.
struct QuotaLinesView: View {
    let sourceName: String
    let readings: [LimitReading]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(readings) { reading in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(reading.period.label)
                            .foregroundStyle(.secondary)
                            .frame(width: 42, alignment: .leading)
                        QuotaBarTrack(fraction: reading.fraction, fillColor: reading.fillColor, mark: reading.pace?.timeLeft)
                        Text(reading.percentText)
                            .fontWeight(.semibold)
                            .foregroundStyle(reading.textColor)
                            .frame(width: 34, alignment: .trailing)
                        Text(reading.time)
                            .foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .trailing)
                    }
                    .font(.caption.monospacedDigit())
                    .lineLimit(1)

                    if let warning = reading.warning {
                        Text(warning)
                            .font(.caption2)
                            .foregroundStyle(reading.fillColor)
                            .padding(.leading, 50)
                    }
                }
                .describes(reading, of: sourceName)
            }
        }
    }
}

/// The two percentages large and side by side.
struct QuotaNumbersView: View {
    let sourceName: String
    let readings: [LimitReading]

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(readings) { reading in
                VStack(alignment: .leading, spacing: 2) {
                    Text(reading.period.label)
                        .foregroundStyle(.secondary)
                    Text(reading.percentText)
                        .font(.title2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(reading.textColor)
                    QuotaBarTrack(fraction: reading.fraction, fillColor: reading.fillColor, mark: reading.pace?.timeLeft)
                        .padding(.vertical, 3)
                    Text(reading.pace?.timeLeft == nil ? reading.time : "\(reading.time) to go")
                        .foregroundStyle(.secondary)
                }
                .font(.caption.monospacedDigit())
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .describes(reading, of: sourceName)
            }
        }
    }
}

/// The 5-hour limit as the outer ring and the weekly one inside it, with the numbers beside them.
struct QuotaRingsView: View {
    let sourceName: String
    let readings: [LimitReading]

    private static let line: CGFloat = 6

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                ForEach(Array(readings.enumerated()), id: \.element.id) { index, reading in
                    ZStack {
                        Circle()
                            .stroke(QuotaBarTrack.trackColor, lineWidth: Self.line)
                        Circle()
                            .trim(from: 0, to: reading.fraction)
                            .stroke(reading.fillColor, style: StrokeStyle(lineWidth: Self.line, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .opacity(reading.fraction > 0 ? 1 : 0)
                    }
                    .padding(Self.line / 2 + CGFloat(index) * (Self.line + 2))
                }
            }
            .frame(width: 52, height: 52)
            .accessibilityHidden(true)

            VStack(spacing: 5) {
                ForEach(readings) { reading in
                    HStack(spacing: 8) {
                        Text(reading.period.label)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Text(reading.percentText)
                            .fontWeight(.semibold)
                            .foregroundStyle(reading.textColor)
                        Text(reading.time)
                            .foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .trailing)
                    }
                    .font(.caption.monospacedDigit())
                    .lineLimit(1)
                    .describes(reading, of: sourceName)
                }
            }
        }
    }
}
