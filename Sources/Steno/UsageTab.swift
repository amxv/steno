import Charts
import StenoCore
import SwiftUI

extension CostBucket {
    var color: Color {
        switch self {
        case .deepInfraSpeech: .blue
        case .deepInfraCleanup: .purple
        case .anthropicCleanup: .orange
        case .other: .gray
        }
    }

    var symbol: String {
        switch self {
        case .deepInfraSpeech: "waveform"
        case .deepInfraCleanup: "wand.and.sparkles"
        case .anthropicCleanup: "sparkle"
        case .other: "server.rack"
        }
    }
}

/// Predicted monthly spending per provider and task, from local usage records.
struct UsageTab: View {
    @ObservedObject var app: AppModel
    @ObservedObject var usage: UsageRecorder
    @ObservedObject var credits: ConsoleCreditsMonitor
    @State private var comparing = ComparedTask.cleanup

    enum ComparedTask: String, CaseIterable, Identifiable {
        case speech = "Speech-to-text", cleanup = "Cleanup"
        var id: Self { self }
    }

    var body: some View {
        Form {
            if credits.state.connected == true {
                ConsoleCreditsSection(app: app, monitor: credits)
            }
            if let forecast = usage.forecast, forecast.window > 0 {
                Section {
                    total(forecast)
                    ForEach(forecast.lines) { line in row(line) }
                } footer: {
                    Text("Projected over 30 days from \(forecast.basis ?? "recent use"). Speech is priced by the audio uploaded, including the short connection check at the start of each recording. Cleanup uses the cost each provider reports, or its published token prices.")
                        .settingsFooter()
                }
                Section {
                    chart(forecast)
                        .frame(height: 180)
                        .padding(.vertical, 6)
                } header: {
                    Text("Daily spending")
                }
                if let comparison = ModelComparison(records: usage.records, prices: usage.prices,
                                                    transcription: app.settings.transcription.primary,
                                                    cleanup: app.settings.cleanup) {
                    compare(comparison, basis: forecast.basis)
                }
            } else {
                Section {
                    ContentUnavailableView {
                        Label("No Usage Yet", systemImage: "chart.bar.xaxis")
                    } description: {
                        Text("Dictate for a while. steno estimates the monthly cost from the requests it sends, starting with the first one.")
                    }
                }
            }
            if credits.state.connected == false {
                ConsoleCreditsConnectRow(monitor: credits)
            }
        }
        .formStyle(.grouped)
        .task { credits.refresh(.usageTab) }
        .task { await usage.refresh(providers: app.settings.providers) }
    }

    private func total(_ forecast: CostForecast) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Predicted monthly cost").foregroundStyle(.secondary)
                Text(dollars(forecast.monthlyTotal))
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            Spacer()
            share(forecast)
                .frame(width: 64, height: 64)
        }
        .padding(.vertical, 4)
    }

    /// A ring showing each bucket's part of the projected total.
    private func share(_ forecast: CostForecast) -> some View {
        Chart(forecast.lines.filter { $0.monthly > 0 }) { line in
            SectorMark(angle: .value("Monthly", line.monthly), innerRadius: .ratio(0.62), angularInset: 1.5)
                .foregroundStyle(line.bucket.color.gradient)
                .cornerRadius(2)
        }
        .chartLegend(.hidden)
        .accessibilityLabel("Share of the predicted monthly cost by provider")
    }

    private func row(_ line: CostForecast.Line) -> some View {
        HStack(spacing: 10) {
            Image(systemName: line.bucket.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(line.bucket.color.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(line.bucket.title)
                Text(detail(line)).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(dollars(line.monthly)).monospacedDigit().fontWeight(.medium)
                Text("per month").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func chart(_ forecast: CostForecast) -> some View {
        let buckets = forecast.lines.map(\.bucket)
        let peak = forecast.days.map { $0.costs.values.reduce(0, +) }.max() ?? 0
        return Chart {
            ForEach(forecast.days) { day in
                ForEach(CostBucket.allCases) { bucket in
                    if let cost = day.costs[bucket], cost > 0 {
                        BarMark(x: .value("Day", day.date, unit: .day), y: .value("Cost", cost))
                            .foregroundStyle(by: .value("Provider", bucket.title))
                            .cornerRadius(3)
                    }
                }
            }
        }
        .chartForegroundStyleScale(domain: buckets.map(\.title), range: buckets.map(\.color))
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 2)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(amount.formatted(.currency(code: "USD").precision(.fractionLength(peak < 0.05 ? 3 : 2))))
                    }
                }
            }
        }
        .chartLegend(position: .bottom, spacing: 12)
    }

    /// Every catalog model priced on the usage measured in the window.
    @ViewBuilder private func compare(_ comparison: ModelComparison, basis: String?) -> some View {
        let estimates = comparing == .speech ? comparison.speech : comparison.cleanup
        let priced = estimates.filter { $0.monthly != nil }
        Section {
            Picker("Compare", selection: $comparing) {
                ForEach(ComparedTask.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text(profile(comparison.profile, basis: basis))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            let top = priced.compactMap(\.monthly).max() ?? 0
            VStack(spacing: 7) {
                ForEach(priced) { estimate in comparisonRow(estimate, top: top) }
            }
            .padding(.vertical, 4)
            let unpriced = estimates.filter { $0.monthly == nil }.map(\.name)
            if !unpriced.isEmpty {
                Text("No published price yet for \(unpriced.formatted(.list(type: .and))).")
                    .font(.callout).foregroundStyle(.secondary)
            }
        } header: {
            Text("What other models would cost")
        } footer: {
            Text(comparing == .speech
                 ? "Your audio minutes at each model's per-second price, projected over 30 days."
                 : "Your cleanup tokens at each model's token prices, projected over 30 days. Claude models include the prompt cache, written once per session and read after that. Other models count tokens differently and some think before replying, so treat models you haven't used as estimates.")
                .settingsFooter()
        }
    }

    /// One model: its name, a bar scaled to the most expensive model, and the price.
    private func comparisonRow(_ estimate: ModelComparison.Estimate, top: Double) -> some View {
        let share = top > 0 ? (estimate.monthly ?? 0) / top : 0
        return HStack(spacing: 10) {
            HStack(spacing: 4) {
                Text(estimate.name).lineLimit(1)
                if estimate.current {
                    Text("Current").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.accentColor, in: Capsule())
                }
            }
            .frame(width: 210, alignment: .leading)
            GeometryReader { proxy in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(estimate.current ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(Color.secondary.opacity(0.3)))
                    .frame(width: max(3, proxy.size.width * share))
                    .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 10)
            Text(dollars(estimate.monthly ?? 0))
                .monospacedDigit()
                .fontWeight(estimate.current ? .semibold : .regular)
                .frame(width: 64, alignment: .trailing)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func profile(_ profile: ModelComparison.Profile, basis: String?) -> String {
        let minutes = profile.audioSeconds / 60
        var text = "From \(basis ?? "recent use"): \(profile.speechRequests) speech request\(profile.speechRequests == 1 ? "" : "s"), "
            + "\(minutes.formatted(.number.precision(.fractionLength(minutes < 10 ? 1 : 0)))) min of audio, \(profile.words.formatted()) words"
        if profile.cleanupRequests > 0 {
            let perIn = profile.inputTokens / profile.cleanupRequests, perOut = profile.outputTokens / profile.cleanupRequests
            text += "; \(profile.cleanupRequests) cleanup request\(profile.cleanupRequests == 1 ? "" : "s") with "
                + "\(profile.inputTokens.formatted()) tokens in and \(profile.outputTokens.formatted()) out "
                + "(\(perIn.formatted()) in, \(perOut.formatted()) out each)"
        }
        return text + "."
    }

    private func detail(_ line: CostForecast.Line) -> String {
        var text = "\(dollars(line.spent)) for \(line.requests) request\(line.requests == 1 ? "" : "s")"
        if line.unpriced > 0 { text += ", \(line.unpriced) without a known price" }
        return text
    }

    private func dollars(_ amount: Double) -> String {
        amount.formatted(.currency(code: "USD").precision(.fractionLength(amount < 1 ? 3 : 2)))
    }
}
