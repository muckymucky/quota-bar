import SwiftUI

struct QuotaPopoverView: View {
    @ObservedObject var store: QuotaStore
    var timeZone: TimeZone = .current
    var locale: Locale = .current
    var onQuit: () -> Void = { NSApp.terminate(nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(QuotaSource.allCases) { source in
                SourceSectionView(
                    source: source,
                    state: store.states[source] ?? SourceState(),
                    now: store.now,
                    timeZone: timeZone,
                    locale: locale
                )
                Divider()
            }

            DeepSeekSectionView(
                state: store.deepSeek,
                now: store.now
            )

            Divider()

            FooterSectionView(store: store, onQuit: onQuit)
        }
        .padding(14)
        .frame(width: 300)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct SourceSectionView: View {
    let source: QuotaSource
    let state: SourceState<SourceQuota>
    let now: Date
    let timeZone: TimeZone
    let locale: Locale

    var body: some View {
        let stale = state.isStale(at: now)

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(source.displayName)
                    .font(.headline)

                Spacer(minLength: 4)

                if stale, let lastUpdated = state.lastUpdated {
                    Text("Stale · \(QuotaFormatting.formatRelativeAge(since: lastUpdated, now: now))")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
            }

            if stale, let error = state.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let quota = state.value {
                VStack(alignment: .leading, spacing: 7) {
                    QuotaWindowRow(
                        sourceName: source.displayName,
                        label: "5-hour",
                        window: quota.fiveHour,
                        now: now,
                        isStale: stale,
                        timeZone: timeZone,
                        locale: locale
                    )
                    QuotaWindowRow(
                        sourceName: source.displayName,
                        label: "Weekly",
                        window: quota.weekly,
                        now: now,
                        isStale: stale,
                        timeZone: timeZone,
                        locale: locale
                    )
                }
                .opacity(stale ? 0.72 : 1.0)
            } else if let error = state.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("\(source.displayName) error: \(error)")
            } else {
                Text("Loading…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct QuotaWindowRow: View {
    let sourceName: String
    let label: String
    let window: QuotaWindow?
    let now: Date
    let isStale: Bool
    let timeZone: TimeZone
    let locale: Locale

    var body: some View {
        if let window {
            if window.isReset(at: now) {
                HStack {
                    Text(label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("reset, refreshing")
                        .font(.caption)
                        .italic()
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(sourceName) \(label): reset, refreshing")
            } else {
                let severity = QuotaRules.severity(forRemainingPercent: window.remainingPercent)
                let fillColor = barColor(for: severity)
                let countdown = window.resetsAt.map { QuotaFormatting.formatCountdown(until: $0, now: now) }
                let exactTime = window.resetsAt.map { QuotaFormatting.formatExactTime($0, timeZone: timeZone, locale: locale) }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(window.remainingPercent)% left")
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(textColor(for: severity))
                    }

                    QuotaBarTrack(fraction: Double(window.remainingPercent) / 100.0, fillColor: fillColor)
                        .accessibilityLabel(accessibilityText(percent: window.remainingPercent, countdown: countdown))

                    HStack {
                        if let tokens = window.tokens {
                            Text("\(QuotaFormatting.formatTokenCount(tokens.total)) tokens used")
                                .help("\(QuotaFormatting.formatTokenBreakdown(tokens))\nCounted from the logs on this Mac")
                        } else {
                            Text("Tokens unavailable")
                        }
                        Spacer()
                        if let countdown {
                            Text(countdown)
                                .help(exactTime ?? "")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
        } else {
            HStack {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("–")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(sourceName) \(label): unavailable")
        }
    }

    private func barColor(for severity: QuotaSeverity) -> Color {
        if isStale {
            return .secondary
        }
        return Color(nsColor: severity.color)
    }

    private func textColor(for severity: QuotaSeverity) -> Color {
        if isStale {
            return .secondary
        }
        switch severity {
        case .critical, .warning: return Color(nsColor: severity.color)
        case .normal: return .primary
        }
    }

    private func accessibilityText(percent: Int, countdown: String?) -> String {
        if let countdown {
            return "\(sourceName) \(label): \(percent)% left, \(countdown)"
        }
        return "\(sourceName) \(label): \(percent)% left"
    }
}

private struct QuotaBarTrack: View {
    let fraction: Double
    let fillColor: Color

    var body: some View {
        GeometryReader { proxy in
            let clamped = min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(nsColor: .separatorColor).opacity(0.45))
                Capsule()
                    .fill(fillColor)
                    .frame(width: max(clamped > 0 ? 4 : 0, proxy.size.width * clamped))
            }
        }
        .frame(height: 6)
    }
}

private struct DeepSeekSectionView: View {
    let state: SourceState<DeepSeekBalance>
    let now: Date

    var body: some View {
        let stale = state.isStale(at: now)

        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("DeepSeek")
                    .font(.headline)

                Spacer(minLength: 4)

                if stale, let lastUpdated = state.lastUpdated {
                    Text("Stale · \(QuotaFormatting.formatRelativeAge(since: lastUpdated, now: now))")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
            }

            if stale, let error = state.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let balance = state.value {
                VStack(alignment: .leading, spacing: 4) {
                    if !balance.balances.isEmpty {
                        ForEach(balance.balances, id: \.currency) { info in
                            HStack {
                                Text("Balance")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(QuotaFormatting.formatBalance(info))
                                    .font(.callout.monospacedDigit().weight(.medium))
                                    .foregroundStyle(balance.isAvailable ? Color.primary : Color.orange)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("DeepSeek balance: \(QuotaFormatting.formatBalance(info))")
                        }
                    }

                    if !balance.isAvailable {
                        Label("Top up needed", systemImage: "exclamationmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.red)
                            .accessibilityLabel("DeepSeek: Top up needed")
                    }
                }
                .opacity(stale ? 0.72 : 1.0)
            } else if let error = state.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("DeepSeek error: \(error)")
            } else {
                Text("Loading…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct FooterSectionView: View {
    @ObservedObject var store: QuotaStore
    let onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Menu bar width")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Picker("Menu bar width", selection: Binding(
                    get: { store.menuBarWidth },
                    set: { store.setMenuBarWidth($0) }
                )) {
                    ForEach(MenuBarWidth.allCases) { Text($0.label) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .fixedSize()
            }
            .padding(.bottom, 4)

            HStack(spacing: 6) {
                Text(QuotaFormatting.formatUpdatedFooter(
                    since: store.lastRefreshFinishedAt,
                    now: store.now,
                    isRefreshing: store.isRefreshing
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

                if store.isRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                        .accessibilityLabel("Refreshing quotas")
                } else {
                    Button {
                        Task { await store.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption2.weight(.semibold))
                            .offset(y: -1)
                            .foregroundStyle(.secondary)
                            .padding(4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(-4)
                    .help("Refresh now")
                    .accessibilityLabel("Refresh quotas")
                }

                Spacer(minLength: 4)

                Toggle(isOn: Binding(
                    get: { store.launchAtLogin },
                    set: { store.setLaunchAtLogin($0) }
                )) {
                    Text("Start at login").padding(.leading, 2)
                }
                .toggleStyle(.checkbox)
                .controlSize(.mini)
                .font(.caption)
                .fixedSize()
                .accessibilityLabel("Start at login")

                Button("Quit", action: onQuit)
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Quit Quota Bar")
            }

            if store.launchAtLoginRequiresApproval {
                Text("Approve in System Settings > Login Items")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            if let error = store.launchAtLoginError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
