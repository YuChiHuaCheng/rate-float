import WidgetKit
import SwiftUI
import Charts

struct RateWidgetEntry: TimelineEntry {
    let date: Date
    let activePair: CurrencyPair
    let quote: Quote?
    let threeDayPoints: [HistoryPoint]
    let monthPoints: [HistoryPoint]
    let targetReached: Bool
    let isCachedFallback: Bool

    static var placeholder: RateWidgetEntry {
        let now = Date()
        let sampleShort: [HistoryPoint] = [
            HistoryPoint(time: now.addingTimeInterval(-36 * 3600), rate: 6.7120),
            HistoryPoint(time: now.addingTimeInterval(-28 * 3600), rate: 6.7040),
            HistoryPoint(time: now.addingTimeInterval(-20 * 3600), rate: 6.6980),
            HistoryPoint(time: now.addingTimeInterval(-12 * 3600), rate: 6.7015),
            HistoryPoint(time: now.addingTimeInterval(-6 * 3600), rate: 6.6890),
            HistoryPoint(time: now, rate: 6.6786)
        ]
        let sampleMonth: [HistoryPoint] = [
            HistoryPoint(time: now.addingTimeInterval(-28 * 86400), rate: 6.7420),
            HistoryPoint(time: now.addingTimeInterval(-21 * 86400), rate: 6.7250),
            HistoryPoint(time: now.addingTimeInterval(-14 * 86400), rate: 6.7310),
            HistoryPoint(time: now.addingTimeInterval(-7 * 86400), rate: 6.7060),
            HistoryPoint(time: now, rate: 6.6786)
        ]
        return RateWidgetEntry(
            date: now,
            activePair: .usd,
            quote: Quote(rate: 6.6786, previousClose: 6.7040, time: now),
            threeDayPoints: sampleShort,
            monthPoints: sampleMonth,
            targetReached: false,
            isCachedFallback: false
        )
    }
}

struct RateTrendProvider: TimelineProvider {
    let includeHistory: Bool

    func placeholder(in context: Context) -> RateWidgetEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (RateWidgetEntry) -> Void) {
        if context.isPreview {
            completion(.placeholder)
            return
        }
        Task { completion(await loadEntry()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RateWidgetEntry>) -> Void) {
        Task {
            let entry = await loadEntry()
            let nextRefresh = Date().addingTimeInterval(15 * 60)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }

    private func loadEntry() async -> RateWidgetEntry {
        let shared = WidgetSharedStore.load()
        let active = shared.selectedPair
        let reached = shared.targetReachedPairs.contains(active.rawValue)
        let cachedQuote = shared.quotes[active.rawValue]
        let now = Date()

        async let liveQuoteTask: Quote? = try? await QuoteService.fetch(pair: active)
        async let shortHistoryTask: [HistoryPoint] = includeHistory
            ? ((try? await HistoryService.fetch(.threeDays, pair: active, now: now)) ?? [])
            : []
        async let monthHistoryTask: [HistoryPoint] = includeHistory
            ? ((try? await HistoryService.fetch(.month, pair: active, now: now)) ?? [])
            : []

        let liveQuote = await liveQuoteTask
        let shortPoints = await shortHistoryTask
        let monthPoints = await monthHistoryTask

        return RateWidgetEntry(
            date: now,
            activePair: active,
            quote: liveQuote ?? cachedQuote,
            threeDayPoints: shortPoints,
            monthPoints: monthPoints,
            targetReached: reached,
            isCachedFallback: liveQuote == nil
        )
    }
}

private let widgetMint = Color(red: 0.43, green: 0.90, blue: 0.73)
private let widgetGold = Color(red: 1.0, green: 0.78, blue: 0.36)
private let widgetCoral = Color(red: 1.0, green: 0.63, blue: 0.60)
private let widgetMuted = Color.white.opacity(0.56)
private let widgetBg = Color(red: 0.065, green: 0.085, blue: 0.10)

private func formatWidgetTime(_ date: Date, format: String = "HH:mm") -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.timeZone = TimeZone(identifier: "Asia/Shanghai")
    f.dateFormat = format
    return f.string(from: date)
}

private func quoteDeltaAmount(_ quote: Quote?, pair: CurrencyPair) -> Double? {
    guard let quote, let prev = quote.previousClose, prev > 0 else { return nil }
    return pair.displayRate(quote.rate) - pair.displayRate(prev)
}

private func formatSignedDelta(_ value: Double) -> String {
    String(format: "%@%.4f", value >= 0 ? "+" : "", value)
}

private func formatSignedPercent(_ value: Double) -> String {
    String(format: "%@%.2f%%", value >= 0 ? "+" : "", value)
}

private func deltaColor(_ value: Double?) -> Color {
    guard let value else { return widgetMuted }
    return value >= 0 ? widgetMint : widgetCoral
}

private func chartDomain(for points: [HistoryPoint], pair: CurrencyPair) -> ClosedRange<Double> {
    let rates = points.map { pair.displayRate($0.rate) }
    let low = rates.min() ?? 0
    let high = rates.max() ?? 1
    let pad = max((high - low) * 0.20, 0.0005)
    return (low - pad)...(high + pad)
}

// MARK: - Widget 1: Compact Live Rate (Small)

struct CurrentRateSmallView: View {
    let entry: RateWidgetEntry
    private var accent: Color { entry.targetReached ? widgetGold : widgetMint }
    private var delta: Double? { quoteDeltaAmount(entry.quote, pair: entry.activePair) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(entry.activePair.code)
                    .font(.system(size: 12, weight: .bold))
                Image(systemName: "arrow.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(widgetMuted)
                Text("CNY")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(widgetMuted)
                Spacer()
                if entry.targetReached {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(widgetGold)
                } else {
                    Circle()
                        .fill(entry.isCachedFallback ? Color.orange : widgetMint)
                        .frame(width: 5, height: 5)
                }
            }

            Spacer(minLength: 6)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(entry.quote.map { entry.activePair.formatDisplayRate($0.rate) } ?? "—.——")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.72)
                    .lineLimit(1)
                    .foregroundStyle(entry.targetReached ? widgetGold : Color.white.opacity(0.96))
                Text("元")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(widgetMuted)
            }

            Text(entry.activePair.quoteSubtitle)
                .font(.system(size: 10))
                .foregroundStyle(widgetMuted)
                .lineLimit(1)
                .padding(.top, 2)

            Spacer(minLength: 6)

            HStack(spacing: 4) {
                if let pct = entry.quote?.changePercent {
                    Text(formatSignedPercent(pct))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(deltaColor(pct))
                    if let delta {
                        Text(formatSignedDelta(delta))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(deltaColor(delta).opacity(0.85))
                            .lineLimit(1)
                    }
                } else {
                    Text("参考行情")
                        .font(.system(size: 10))
                        .foregroundStyle(widgetMuted)
                }
                Spacer(minLength: 2)
                Text(entry.quote.map { formatWidgetTime($0.time) } ?? "—")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(widgetMuted)
            }
        }
        .padding(2)
        .foregroundStyle(Color.white.opacity(0.95))
        .widgetURL(URL(string: "currencywidget://open?pair=\(entry.activePair.rawValue)"))
        .containerBackground(for: .widget) {
            ZStack {
                widgetBg
                LinearGradient(
                    colors: [accent.opacity(entry.targetReached ? 0.22 : 0.10), .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }
}

struct CurrentRateWidget: Widget {
    let kind = "CurrentRateWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: kind,
            provider: RateTrendProvider(includeHistory: false)
        ) { entry in
            CurrentRateSmallView(entry: entry)
        }
        .configurationDisplayName("实时汇率")
        .description("紧凑展示当前关注币种的人民币实时汇率与较前收盘涨跌变动。")
        .supportedFamilies([.systemSmall])
    }
}

// MARK: - Widget 2: Exchange Rate Movement & Trend Chart (Medium + Large)

struct RateTrendWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: RateWidgetEntry

    private var accent: Color { entry.targetReached ? widgetGold : widgetMint }
    private var dayDelta: Double? { quoteDeltaAmount(entry.quote, pair: entry.activePair) }

    /// Medium widget prefers 3-day 5m curve and falls back to 1-month daily curve during extended holidays.
    private var primaryPoints: [HistoryPoint] {
        entry.threeDayPoints.count >= 2 ? entry.threeDayPoints : entry.monthPoints
    }
    private var primaryLabel: String {
        entry.threeDayPoints.count >= 2 ? "近 3 日变动" : "近 1 月变动"
    }

    var body: some View {
        Group {
            if family == .systemMedium {
                mediumBody
            } else {
                largeBody
            }
        }
        .foregroundStyle(Color.white.opacity(0.95))
        .widgetURL(URL(string: "currencywidget://open?pair=\(entry.activePair.rawValue)"))
        .containerBackground(for: .widget) {
            ZStack {
                widgetBg
                LinearGradient(
                    colors: [accent.opacity(entry.targetReached ? 0.20 : 0.10), .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }

    private var mediumBody: some View {
        let stats = TrendStats.compute(from: primaryPoints, pair: entry.activePair)
        let trendTint = deltaColor(stats?.delta ?? dayDelta)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                HStack(spacing: 4) {
                    Text(entry.activePair.code)
                        .font(.system(size: 12, weight: .bold))
                    Image(systemName: "arrow.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(widgetMuted)
                    Text("CNY")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(widgetMuted)
                    if entry.activePair.referenceUnits > 1 {
                        Text("(\(entry.activePair.referenceUnits))")
                            .font(.system(size: 9))
                            .foregroundStyle(widgetMuted)
                    }
                }
                Text(entry.quote.map { entry.activePair.formatDisplayRate($0.rate) } ?? "—.——")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(entry.targetReached ? widgetGold : Color.white.opacity(0.96))
                if let pct = entry.quote?.changePercent {
                    Text(formatSignedPercent(pct))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(deltaColor(pct))
                }
                Spacer(minLength: 4)
                Text(entry.quote.map { "\(entry.isCachedFallback ? "缓存 " : "")\(formatWidgetTime($0.time))" } ?? "—")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(widgetMuted)
            }

            trendChart(points: primaryPoints, tint: trendTint, showAxes: true)
                .frame(maxHeight: .infinity)

            HStack(spacing: 10) {
                Text(primaryLabel)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(widgetMuted)
                if let stats {
                    Text("高 \(String(format: "%.4f", stats.high))")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(widgetMuted)
                    Text("低 \(String(format: "%.4f", stats.low))")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(widgetMuted)
                    Spacer(minLength: 2)
                    Text("\(formatSignedDelta(stats.delta))\(stats.changePercent.map { " (\($0 >= 0 ? "+" : "")\(String(format: "%.2f%%", $0)))" } ?? "")")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(deltaColor(stats.delta))
                        .lineLimit(1)
                } else {
                    Spacer()
                    Text("暂无区间记录")
                        .font(.system(size: 9))
                        .foregroundStyle(widgetMuted)
                }
            }
        }
        .padding(2)
    }

    private var largeBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top live quote header
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(entry.activePair.code)
                            .font(.system(size: 13, weight: .bold))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(widgetMuted)
                        Text("CNY")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(widgetMuted)
                        Text("· \(entry.activePair.quoteSubtitle)")
                            .font(.system(size: 10))
                            .foregroundStyle(widgetMuted)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(entry.quote.map { entry.activePair.formatDisplayRate($0.rate) } ?? "—.——")
                            .font(.system(size: 32, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(entry.targetReached ? widgetGold : Color.white.opacity(0.96))
                        Text("元")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(widgetMuted)
                        if let pct = entry.quote?.changePercent {
                            Text("\(dayDelta.map(formatSignedDelta) ?? "") \(formatSignedPercent(pct))")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(deltaColor(pct))
                                .padding(.leading, 2)
                        }
                    }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(entry.isCachedFallback ? Color.orange : accent)
                            .frame(width: 5, height: 5)
                        Text(entry.targetReached ? "目标已达标" : entry.isCachedFallback ? "缓存报价" : "新浪实时")
                            .font(.system(size: 10))
                            .foregroundStyle(entry.targetReached ? widgetGold : widgetMuted)
                    }
                    Text(entry.quote.map { formatWidgetTime($0.time, format: "MM-dd HH:mm") } ?? "—")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(widgetMuted)
                }
            }

            // Section 1: 3-Day Intraday Movement
            trendSection(title: "近 3 日变动（5 分钟 K 线）", points: entry.threeDayPoints)

            // Section 2: 1-Month Daily Movement
            trendSection(title: "近 1 月变动（日收盘价）", points: entry.monthPoints)
        }
        .padding(2)
    }

    private func trendSection(title: String, points: [HistoryPoint]) -> some View {
        let stats = TrendStats.compute(from: points, pair: entry.activePair)
        let tint = deltaColor(stats?.delta)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                Spacer()
                if let stats {
                    Text("\(formatSignedDelta(stats.delta))\(stats.changePercent.map { " (\(formatSignedPercent($0)))" } ?? "")")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(tint)
                }
            }

            trendChart(points: points, tint: tint, showAxes: true)
                .frame(maxHeight: .infinity)

            HStack {
                if let stats {
                    Text("最高 \(String(format: "%.4f", stats.high))")
                    Text("·")
                    Text("最低 \(String(format: "%.4f", stats.low))")
                    Spacer()
                    Text("\(points.count) 点")
                } else {
                    Text("该区间暂无交易记录")
                    Spacer()
                }
            }
            .font(.system(size: 9, design: .monospaced))
            .foregroundStyle(widgetMuted)
        }
        .padding(9)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    @ViewBuilder
    private func trendChart(points: [HistoryPoint], tint: Color, showAxes: Bool) -> some View {
        if points.isEmpty {
            HStack {
                Spacer()
                Text("暂无走势数据")
                    .font(.system(size: 11))
                    .foregroundStyle(widgetMuted)
                Spacer()
            }
        } else {
            let domain = chartDomain(for: points, pair: entry.activePair)
            Chart {
                ForEach(points) { point in
                    let yVal = entry.activePair.displayRate(point.rate)
                    AreaMark(
                        x: .value("时间", point.time),
                        yStart: .value("底线", domain.lowerBound),
                        yEnd: .value("汇率", yVal)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [tint.opacity(0.26), tint.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.linear)

                    LineMark(
                        x: .value("时间", point.time),
                        y: .value("汇率", yVal)
                    )
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 1.8))
                    .interpolationMethod(.linear)
                }
                if let last = points.last {
                    PointMark(
                        x: .value("时间", last.time),
                        y: .value("汇率", entry.activePair.displayRate(last.rate))
                    )
                    .symbolSize(26)
                    .foregroundStyle(tint)
                }
            }
            .chartYScale(domain: domain)
            .chartXAxis(.hidden)
            .chartYAxis {
                if showAxes {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                        AxisValueLabel {
                            if let rate = value.as(Double.self) {
                                Text(String(format: "%.4f", rate))
                                    .font(.system(size: 8, design: .monospaced))
                                    .foregroundStyle(widgetMuted)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct RateTrendWidget: Widget {
    let kind = "RateTrendWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: kind,
            provider: RateTrendProvider(includeHistory: true)
        ) { entry in
            RateTrendWidgetView(entry: entry)
        }
        .configurationDisplayName("汇率变动走势")
        .description("展示当前关注币种的实时汇率、折线变动趋势、区间高低点与涨跌幅（中号近 3 日，大号含近 3 日 + 近 1 月）。")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

@main
struct CurrencyWidgetBundle: WidgetBundle {
    var body: some Widget {
        CurrentRateWidget()
        RateTrendWidget()
    }
}
