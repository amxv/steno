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

    var body: some View {
        Form {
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
            } else {
                Section {
                    ContentUnavailableView {
                        Label("No Usage Yet", systemImage: "chart.bar.xaxis")
                    } description: {
                        Text("Dictate for a while. steno estimates the monthly cost from the requests it sends, starting with the first one.")
                    }
                }
            }
        }
        .formStyle(.grouped)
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

    private func detail(_ line: CostForecast.Line) -> String {
        var text = "\(dollars(line.spent)) for \(line.requests) request\(line.requests == 1 ? "" : "s")"
        if line.unpriced > 0 { text += ", \(line.unpriced) without a known price" }
        return text
    }

    private func dollars(_ amount: Double) -> String {
        amount.formatted(.currency(code: "USD").precision(.fractionLength(amount < 1 ? 3 : 2)))
    }
}
