import SwiftUI
import Charts
import Combine

@MainActor
final class HistoryModel: ObservableObject {
    @Published private(set) var pair: CurrencyPair
    @Published var selected: Date?
    @Published var period: HistoryPeriod = .today
    @Published var points: [HistoryPoint] = []
    @Published var loading = false
    @Published var failure: String?
    @Published var fetchedAt: Date?
    @Published var asOf = Date()
    @Published var expanded = UserDefaults.standard.object(forKey: "chartExpanded") as? Bool ?? false
    var onResize: (() -> Void)?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var timer: Timer?

    init(pair: CurrencyPair = .usd) {
        self.pair = pair
    }

    func start() {
        if expanded { load() }
        timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in if self?.expanded == true { self?.load() } }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    func setPair(_ value: CurrencyPair) {
        guard value != pair else { return }
        task?.cancel()
        generation = UUID()
        pair = value
        selected = nil
        points = []
        fetchedAt = nil
        failure = nil
        loading = false
        if expanded { load() }
    }

    func select(_ value: HistoryPeriod) {
        guard value != period else { return }
        period = value
        points = []
        fetchedAt = nil
        failure = nil
        load()
    }

    func setExpanded(_ value: Bool) {
        guard value != expanded else { return }
        expanded = value
        UserDefaults.standard.set(expanded, forKey: "chartExpanded")
        onResize?()
        if expanded && points.isEmpty { load() }
    }

    func toggle() {
        setExpanded(!expanded)
    }

    func load() {
        task?.cancel()
        let id = UUID(), selectedPeriod = period, currentPair = pair, now = Date()
        generation = id
        if HistoryPeriod.calendar.startOfDay(for: asOf) != HistoryPeriod.calendar.startOfDay(for: now) {
            points = []; fetchedAt = nil
        }
        asOf = now
        loading = true
        failure = nil
        task = Task {
            do {
                let result = try await HistoryService.fetch(selectedPeriod, pair: currentPair, now: now)
                guard !Task.isCancelled, generation == id else { return }
                points = result
                fetchedAt = Date()
            } catch {
                guard !Task.isCancelled, generation == id else { return }
                failure = error.localizedDescription
            }
            loading = false
        }
    }

    var range: ClosedRange<Double> {
        let rates = points.map { pair.displayRate($0.rate) }
        let low = rates.min() ?? 0
        let high = rates.max() ?? 1
        let padding = max((high - low) * 0.18, 0.0005)
        return (low - padding)...(high + padding)
    }

    var stats: TrendStats? {
        TrendStats.compute(from: points, pair: pair)
    }
}

struct HistoryView: View {
    @ObservedObject var model: HistoryModel

    func stamp(_ date: Date, format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = HistoryPeriod.calendar.timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    var nearest: HistoryPoint? {
        guard let selected = model.selected else { return nil }
        return model.points.min { abs($0.time.timeIntervalSince(selected)) < abs($1.time.timeIntervalSince(selected)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 4) {
                ForEach(HistoryPeriod.allCases) { period in
                    let active = model.period == period
                    Button { model.selected = nil; model.select(period) } label: {
                        Text(period.title)
                            .font(.system(size: 11, weight: active ? .semibold : .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(active ? RFTheme.surfaceElevated : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? RFTheme.borderDefault : .clear, lineWidth: 1))
                            .foregroundStyle(active ? RFTheme.fgDefault : RFTheme.fgMuted)
                    }.buttonStyle(.plain).accessibilityLabel("走势图\(period.title)")
                }
            }
            .padding(3)
            .background(RFTheme.canvasInset, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(RFTheme.borderMuted, lineWidth: 1))

            HStack {
                Text(nearest.map { "\(stamp($0.time, format: model.period == .month ? "MM-dd" : "MM-dd HH:mm"))  ¥\(model.pair.formatDisplayRate($0.rate))" }
                     ?? "\(stamp(model.period.start(at: model.asOf), format: "MM-dd")) — \(stamp(model.asOf, format: "MM-dd"))")
                Spacer()
                if let stats = model.stats {
                    Text("高 \(String(format: "%.4f", stats.high)) · 低 \(String(format: "%.4f", stats.low))")
                } else {
                    Text(model.period.sampling)
                }
            }
            .font(.system(size: 9.5, design: .monospaced))
            .foregroundStyle(RFTheme.fgMuted)

            Group {
                if model.loading && model.points.isEmpty {
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("加载历史行情…").font(.system(size: 11)).foregroundStyle(RFTheme.fgMuted)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.points.isEmpty {
                    VStack(spacing: 7) {
                        Image(systemName: "chart.xyaxis.line").font(.system(size: 22)).foregroundStyle(RFTheme.fgSubtle)
                        Text(model.failure == nil ? "这段时间暂无行情记录" : "历史行情加载失败").font(.system(size: 11)).foregroundStyle(RFTheme.fgMuted)
                        if model.failure != nil {
                            Button("重试") { model.load() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(RFTheme.accentMint)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let domain = model.range
                    Chart {
                        ForEach(model.points) { point in
                            let yVal = model.pair.displayRate(point.rate)
                            AreaMark(
                                x: .value("北京时间", point.time),
                                yStart: .value("底线", domain.lowerBound),
                                yEnd: .value("人民币", yVal)
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [RFTheme.accentMint.opacity(0.22), RFTheme.accentMint.opacity(0.0)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .interpolationMethod(.linear)

                            LineMark(x: .value("北京时间", point.time), y: .value("人民币", yVal))
                                .foregroundStyle(RFTheme.accentMint)
                                .lineStyle(StrokeStyle(lineWidth: 1.8))
                                .interpolationMethod(.linear)
                        }
                        if model.points.count == 1, let point = model.points.first {
                            PointMark(x: .value("北京时间", point.time), y: .value("人民币", model.pair.displayRate(point.rate)))
                                .foregroundStyle(RFTheme.accentMint)
                        }
                        if let point = nearest {
                            RuleMark(x: .value("北京时间", point.time)).foregroundStyle(Color.white.opacity(0.22))
                            PointMark(x: .value("北京时间", point.time), y: .value("人民币", model.pair.displayRate(point.rate)))
                                .foregroundStyle(.white)
                        }
                    }
                    .chartYScale(domain: domain)
                    .chartXScale(domain: model.period.start(at: model.asOf)...model.period.end(at: model.asOf))
                    .chartYAxis {
                        AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                            AxisGridLine().foregroundStyle(RFTheme.borderMuted)
                            AxisValueLabel {
                                if let rate = value.as(Double.self) {
                                    Text(String(format: "%.4f", rate))
                                        .foregroundStyle(RFTheme.fgMuted)
                                        .font(.system(size: 9, design: .monospaced))
                                }
                            }
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) { value in
                            AxisValueLabel {
                                if let date = value.as(Date.self) {
                                    Text(stamp(date, format: model.period == .today ? "HH:mm" : "MM-dd"))
                                        .foregroundStyle(RFTheme.fgSubtle)
                                        .font(.system(size: 9))
                                }
                            }
                        }
                    }
                    .chartOverlay { proxy in
                        GeometryReader { geo in
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let location):
                                        if let plot = proxy.plotFrame {
                                            let x = location.x - geo[plot].minX
                                            model.selected = proxy.value(atX: x, as: Date.self)
                                        }
                                    case .ended: model.selected = nil
                                    }
                                }
                        }
                    }
                    .accessibilityLabel("\(model.pair.unitDescription)\(model.period.title)汇率折线图，\(model.points.count)个数据点，\(model.period.sampling)")
                }
            }
            .frame(maxHeight: .infinity)

            HStack {
                Text(model.failure != nil ? "更新失败 · 保留已有走势" : model.loading ? "更新中…" : "\(model.points.count) 点 · \(model.period.sampling)")
                    .help(model.failure ?? "按真实记录绘制；无交易记录的时段不补造数据")
                Spacer()
                if let last = model.points.last {
                    Text("最新 \(stamp(last.time, format: model.period == .month ? "MM-dd" : "MM-dd HH:mm"))")
                }
            }
            .font(.system(size: 9, design: .monospaced))
            .foregroundStyle(model.failure == nil ? RFTheme.fgSubtle : RFTheme.warningAmber)
        }
        .padding(10)
        .background(RFTheme.canvasSubtle, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(RFTheme.borderDefault, lineWidth: 1))
        .onChange(of: model.period) { _, _ in model.selected = nil }
        .onChange(of: model.pair) { _, _ in model.selected = nil }
    }
}
