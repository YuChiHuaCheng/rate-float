import AppKit
import SwiftUI
import Combine
import WidgetKit

@MainActor
final class RateModel: ObservableObject {
    private static let selectedPairKey = "selectedCurrency.v1"
    private static let pinnedPairsKey = "pinnedCurrencies.v1"

    enum DrawerTab: String, CaseIterable {
        case trend = "汇率走势"
        case currencies = "全部币种"
    }

    @Published private(set) var pair: CurrencyPair
    @Published var quote: Quote?
    @Published var allQuotes: [CurrencyPair: Quote] = [:]
    @Published var pinnedPairs: [CurrencyPair]
    @Published var selectedDrawerTab: DrawerTab = .trend
    @Published var isLoading = false
    @Published var lastSuccess: Date?
    @Published var failure: String?
    @Published var now = Date()
    @Published var interval: Int

    private var refreshTimer: Timer?
    private var ageTimer: Timer?
    private var fetchTask: Task<Void, Never>?
    private var generation = UUID()
    var onChange: (() -> Void)?
    var onFreshQuote: ((CurrencyPair, Quote) -> Void)?
    var onPairChange: ((CurrencyPair) -> Void)?

    init() {
        let savedPair = UserDefaults.standard.string(forKey: Self.selectedPairKey)
            .flatMap(CurrencyPair.init(rawValue:)) ?? .usd
        pair = savedPair

        let savedPins = UserDefaults.standard.stringArray(forKey: Self.pinnedPairsKey)?
            .compactMap(CurrencyPair.init(rawValue:))
        pinnedPairs = (savedPins?.isEmpty == false) ? savedPins! : [.usd, .hkd, .jpy]

        let saved = UserDefaults.standard.integer(forKey: "refreshInterval")
        interval = [30, 60, 300].contains(saved) ? saved : 60

        for candidate in CurrencyPair.allCases {
            if let cached = Self.loadCachedQuote(for: candidate) {
                allQuotes[candidate] = cached
            }
        }
        quote = allQuotes[savedPair]
    }

    private static func loadCachedQuote(for pair: CurrencyPair) -> Quote? {
        guard let data = UserDefaults.standard.data(forKey: pair.cacheKey),
              let cached = try? JSONDecoder().decode(Quote.self, from: data),
              (try? cached.validate()) != nil else { return nil }
        return cached
    }

    var orderedPairs: [CurrencyPair] {
        let pinnedSet = Set(pinnedPairs)
        let pinnedOrdered = pinnedPairs.filter { CurrencyPair.allCases.contains($0) }
        let rest = CurrencyPair.allCases.filter { !pinnedSet.contains($0) }
        return pinnedOrdered + rest
    }

    func isPinned(_ target: CurrencyPair) -> Bool {
        pinnedPairs.contains(target)
    }

    func togglePin(_ target: CurrencyPair) {
        if let idx = pinnedPairs.firstIndex(of: target) {
            pinnedPairs.remove(at: idx)
        } else {
            pinnedPairs.insert(target, at: 0)
        }
        UserDefaults.standard.set(pinnedPairs.map(\.rawValue), forKey: Self.pinnedPairsKey)
        onChange?()
    }

    var stateText: String {
        if failure != nil { return quote == nil ? "连接失败" : "连接失败 · 旧报价" }
        if quote == nil { return isLoading ? "正在获取" : "等待报价" }
        if lastSuccess == nil { return "缓存 · 待刷新" }
        if quote!.isStale(at: now) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let weekday = calendar.component(.weekday, from: now)
            return [1, 7].contains(weekday) ? "周末 · 最近报价" : "报价较旧"
        }
        return "实时行情"
    }

    var shortBadge: String {
        if failure != nil { return "异常" }
        if quote == nil { return isLoading ? "同步" : "等待" }
        if lastSuccess == nil { return "缓存" }
        if quote!.isStale(at: now) { return "较旧" }
        return "实时"
    }

    var needsAttention: Bool { failure != nil || lastSuccess == nil || quote?.isStale(at: now) == true }

    func start() {
        scheduleRefresh()
        ageTimer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.now = Date()
                self?.onChange?()
            }
        }
        RunLoop.main.add(ageTimer!, forMode: .common)
        refresh()
    }

    private func scheduleRefresh() {
        refreshTimer?.invalidate()
        refreshTimer = Timer(timeInterval: Double(interval), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(refreshTimer!, forMode: .common)
    }

    func setInterval(_ value: Int) {
        guard [30, 60, 300].contains(value) else { return }
        interval = value
        UserDefaults.standard.set(value, forKey: "refreshInterval")
        scheduleRefresh()
        onChange?()
    }

    func selectPair(_ newPair: CurrencyPair) {
        guard newPair != pair else { return }
        fetchTask?.cancel()
        generation = UUID()
        pair = newPair
        UserDefaults.standard.set(newPair.rawValue, forKey: Self.selectedPairKey)
        quote = allQuotes[newPair] ?? Self.loadCachedQuote(for: newPair)
        failure = nil
        isLoading = false
        now = Date()
        onPairChange?(newPair)
        onChange?()
        refresh(force: true)
    }

    func refresh(force: Bool = false) {
        if isLoading && !force { return }
        fetchTask?.cancel()
        let requestID = UUID()
        let currentPair = pair
        generation = requestID
        isLoading = true
        onChange?()

        fetchTask = Task {
            do {
                let batch = try await QuoteService.fetchBatch(pairs: CurrencyPair.allCases)
                guard !Task.isCancelled, generation == requestID, pair == currentPair else { return }
                for (p, fresh) in batch {
                    if let accepted = try? acceptQuote(fresh, replacing: allQuotes[p]) {
                        allQuotes[p] = accepted
                        if let data = try? JSONEncoder().encode(accepted) {
                            UserDefaults.standard.set(data, forKey: p.cacheKey)
                        }
                    }
                }
                if let activeFresh = batch[currentPair] {
                    quote = try acceptQuote(activeFresh, replacing: quote)
                    lastSuccess = Date()
                    failure = nil
                    onFreshQuote?(currentPair, activeFresh)
                } else {
                    let single = try await QuoteService.fetch(pair: currentPair)
                    guard !Task.isCancelled, generation == requestID, pair == currentPair else { return }
                    let accepted = try acceptQuote(single, replacing: quote)
                    quote = accepted
                    allQuotes[currentPair] = accepted
                    lastSuccess = Date()
                    failure = nil
                    if let data = try? JSONEncoder().encode(accepted) {
                        UserDefaults.standard.set(data, forKey: currentPair.cacheKey)
                    }
                    onFreshQuote?(currentPair, accepted)
                }
            } catch {
                guard !Task.isCancelled, generation == requestID, pair == currentPair else { return }
                failure = error.localizedDescription
            }
            guard !Task.isCancelled, generation == requestID else { return }
            now = Date()
            isLoading = false
            onChange?()
        }
    }
}

struct WidgetView: View {
    @ObservedObject var model: RateModel
    @ObservedObject var history: HistoryModel
    @ObservedObject var reminder: TargetReminder
    @ObservedObject var converter: ConverterModel
    let hide: () -> Void
    let menu: () -> Void
    let pickCurrency: () -> Void
    let setTarget: () -> Void

    private var accent: Color { reminder.reached ? RFTheme.alertGold : RFTheme.accentMint }
    private var cardWidth: CGFloat { history.expanded ? 428 : 356 }
    private var cardHeight: CGFloat { history.expanded ? 672 : 494 }

    func time(_ date: Date, full: Bool = false) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = full ? "MM-dd HH:mm:ss" : "HH:mm:ss"
        return formatter.string(from: date)
    }

    private var foreignBinding: Binding<String> {
        Binding(get: { converter.foreignText }, set: { converter.setForeignText($0) })
    }

    private var cnyBinding: Binding<String> {
        Binding(get: { converter.cnyText }, set: { converter.setCNYText($0) })
    }

    private var dayDeltaAmount: Double? {
        guard let q = model.quote, let prev = q.previousClose, prev > 0 else { return nil }
        return model.pair.displayRate(q.rate) - model.pair.displayRate(prev)
    }

    private func copyResult() {
        let value = converter.outputText
        guard !value.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        converter.markCopied()
    }

    private func pasteIntoActiveField() {
        guard let raw = NSPasteboard.general.string(forType: .string) else { return }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if converter.activeSide == .foreign {
            converter.setForeignText(cleaned)
        } else {
            converter.setCNYText(cleaned)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
                .padding(.bottom, 12)

            heroQuoteCard
                .padding(.bottom, 10)

            kpiRow
                .padding(.bottom, 10)

            if let failure = model.failure {
                errorBanner(failure)
                    .padding(.bottom, 8)
            }

            converterCard
                .padding(.bottom, 10)

            if history.expanded {
                expandedDrawer
            } else {
                compactWatchlist
            }

            Spacer(minLength: 6)

            expandToggleBar
            footerStatusBar
        }
        .foregroundStyle(RFTheme.fgDefault)
        .padding(16)
        .frame(width: cardWidth, height: cardHeight)
        .background(RFTheme.canvasDefault)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(reminder.reached ? RFTheme.alertGold.opacity(0.65) : RFTheme.borderDefault, lineWidth: 1)
        )
        .padding(1)
        .preferredColorScheme(.dark)
    }

    // MARK: - Header Bar (GitHubRepoPulse HUD pattern)

    private var headerBar: some View {
        HStack(spacing: 6) {
            Button(action: pickCurrency) {
                HStack(spacing: 5) {
                    Text(model.pair.code)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(RFTheme.fgDefault)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(RFTheme.fgSubtle)
                    Text("CNY")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(RFTheme.fgMuted)
                    Text(reminder.reached ? "达标" : model.shortBadge)
                        .font(.system(size: 9, weight: .semibold))
                        .fixedSize()
                        .foregroundStyle(reminder.reached ? RFTheme.alertGold : (model.needsAttention ? RFTheme.warningAmber : RFTheme.accentMint))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            (reminder.reached ? RFTheme.alertGold : (model.needsAttention ? RFTheme.warningAmber : RFTheme.accentMint)).opacity(0.14),
                            in: Capsule()
                        )
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(RFTheme.fgSubtle)
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RFTheme.canvasSubtle, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(RFTheme.borderDefault, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
            .help("点击切换基础币种（当前：\(model.pair.chineseName)）")
            .accessibilityLabel("切换币种，当前 \(model.pair.code) 兑人民币")

            // Center drag handle affordance (covered by AppKit WindowDragView)
            HStack {
                Spacer(minLength: 2)
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(RFTheme.fgSubtle)
                Spacer(minLength: 2)
            }
            .frame(minWidth: 20, maxWidth: .infinity)
            .frame(height: 26)
            .help("按住此处拖动浮窗")

            headerButton(
                reminder.reached ? "bell.badge.fill" : "bell",
                tint: reminder.reached ? RFTheme.alertGold : (reminder.target != nil ? RFTheme.accentMint : RFTheme.fgMuted),
                help: reminder.target.map { "目标提醒：\($0.condition)（\(reminder.reached ? "已达标" : "等待中")）" } ?? "设置目标汇率提醒",
                action: setTarget
            )
            headerButton(
                "arrow.clockwise",
                tint: RFTheme.fgMuted,
                disabled: model.isLoading,
                help: "立即刷新全部币种行情"
            ) {
                model.refresh(force: true)
                if history.expanded { history.load() }
            }
            headerButton("ellipsis", tint: RFTheme.fgMuted, help: "菜单与偏好设置", action: menu)
            headerButton("minus", tint: RFTheme.fgMuted, help: "隐藏浮窗（可从菜单栏重新显示）", action: hide)
        }
    }

    private func headerButton(
        _ symbol: String,
        tint: Color,
        disabled: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(disabled ? RFTheme.fgSubtle : tint)
                .frame(width: 24, height: 24)
                .background(RFTheme.canvasSubtle.opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(RFTheme.borderMuted, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: - Hero Live Quote Card

    private var heroQuoteCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(model.pair.quoteSubtitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(RFTheme.fgMuted)
                Spacer()
                Text(model.quote.map { "行情 \(time($0.time, full: true))" } ?? "等待行情")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(RFTheme.fgSubtle)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(model.quote.map { model.pair.formatDisplayRate($0.rate) } ?? "—.——")
                    .font(.system(size: 36, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .tracking(-1.0)
                    .foregroundStyle(reminder.reached ? RFTheme.alertGold : RFTheme.fgDefault)
                    .accessibilityLabel(model.quote.map { "\(model.pair.unitDescription)兑换 \(model.pair.formatDisplayRate($0.rate)) 元人民币" } ?? "等待\(model.pair.chineseName)兑人民币报价")
                Text("元")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(RFTheme.fgMuted)
                Spacer()
                if let change = model.quote?.changePercent {
                    let up = change >= 0
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(String(format: "%@%.2f%%", up ? "+" : "", change))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(up ? RFTheme.accentMint : RFTheme.coralDown)
                        if let delta = dayDeltaAmount {
                            Text(String(format: "%@%.4f", delta >= 0 ? "+" : "", delta))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle((up ? RFTheme.accentMint : RFTheme.coralDown).opacity(0.8))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            ZStack {
                RFTheme.canvasSubtle
                LinearGradient(
                    colors: [accent.opacity(reminder.reached ? 0.16 : 0.08), .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(reminder.reached ? RFTheme.alertGold.opacity(0.55) : RFTheme.borderDefault, lineWidth: 1)
        )
    }

    // MARK: - 3-Column KPI Strip (Change / Target Alert / Currencies)

    private var kpiRow: some View {
        HStack(spacing: 8) {
            // Card 1: Target Alert (clickable)
            Button(action: setTarget) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Image(systemName: reminder.reached ? "checkmark.circle.fill" : "bell.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(reminder.reached ? RFTheme.alertGold : RFTheme.accentMint)
                        Text("目标提醒")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(RFTheme.fgMuted)
                    }
                    Text(reminder.target.map(\.condition) ?? "未设置")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(reminder.reached ? RFTheme.alertGold : RFTheme.fgDefault)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(reminder.reached ? "已达标 · 提醒停止" : (reminder.target != nil ? "等待触发一次" : "点击设置阈值"))
                        .font(.system(size: 8.5))
                        .foregroundStyle(RFTheme.fgSubtle)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RFTheme.canvasSubtle, in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(reminder.reached ? RFTheme.alertGold.opacity(0.55) : RFTheme.borderDefault, lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Card 2: Trend Quick Jump
            Button {
                model.selectedDrawerTab = .trend
                if !history.expanded { history.setExpanded(true) }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Image(systemName: "chart.xyaxis.line")
                            .font(.system(size: 9.5))
                            .foregroundStyle(RFTheme.accentBlue)
                        Text("行情走势")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(RFTheme.fgMuted)
                    }
                    Text(history.stats.map { String(format: "%.4f", $0.high) } ?? history.period.title)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(RFTheme.fgDefault)
                        .lineLimit(1)
                    Text(history.stats.map { "低 \(String(format: "%.4f", $0.low))" } ?? "当日 / 3日 / 月")
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(RFTheme.fgSubtle)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RFTheme.canvasSubtle, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(RFTheme.borderDefault, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Card 3: All Currencies Jump
            Button {
                model.selectedDrawerTab = .currencies
                if !history.expanded { history.setExpanded(true) }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Image(systemName: "globe")
                            .font(.system(size: 9.5))
                            .foregroundStyle(RFTheme.accentMint)
                        Text("关注币种")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(RFTheme.fgMuted)
                    }
                    Text("\(CurrencyPair.allCases.count) 币种")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(RFTheme.fgDefault)
                        .lineLimit(1)
                    Text("已置顶 \(model.pinnedPairs.count) 个")
                        .font(.system(size: 8.5))
                        .foregroundStyle(RFTheme.fgSubtle)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RFTheme.canvasSubtle, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(RFTheme.borderDefault, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(RFTheme.warningAmber)
            Text(message)
                .font(.system(size: 10))
                .foregroundStyle(RFTheme.fgDefault)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(RFTheme.warningAmber.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(RFTheme.warningAmber.opacity(0.35), lineWidth: 1))
    }

    // MARK: - Inline Bidirectional Converter

    private var converterCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("双向换算")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(RFTheme.fgMuted)
                Spacer()
                Button(action: pasteIntoActiveField) {
                    Text("粘贴")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(RFTheme.fgMuted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RFTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(RFTheme.borderDefault, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .help("从剪贴板粘贴金额（也支持 ⌘V）")

                Button(action: copyResult) {
                    HStack(spacing: 3) {
                        Image(systemName: converter.copied ? "checkmark" : "doc.on.doc").font(.system(size: 8.5))
                        Text(converter.copied ? "已复制" : "复制结果").font(.system(size: 9, weight: .medium))
                    }
                    .foregroundStyle(converter.copied ? RFTheme.accentMint : RFTheme.fgMuted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RFTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(converter.copied ? RFTheme.accentMint.opacity(0.45) : RFTheme.borderDefault, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .disabled(converter.outputText.isEmpty)
                .help("复制换算结果")
            }

            HStack(spacing: 6) {
                converterField(text: foreignBinding, code: model.pair.code, active: converter.activeSide == .foreign,
                               label: "\(model.pair.chineseName)金额")
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(RFTheme.fgSubtle)
                converterField(text: cnyBinding, code: "CNY", active: converter.activeSide == .cny,
                               label: "人民币金额")
            }
        }
        .padding(10)
        .background(RFTheme.canvasSubtle, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(RFTheme.borderDefault, lineWidth: 1))
    }

    func converterField(text: Binding<String>, code: String, active: Bool, label: String) -> some View {
        HStack(spacing: 4) {
            TextField("0", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .foregroundStyle(RFTheme.fgDefault)
                .accessibilityLabel(label)
            Text(code)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(active ? RFTheme.accentMint : RFTheme.fgMuted)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RFTheme.canvasInset, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? RFTheme.accentMint.opacity(0.45) : RFTheme.borderMuted, lineWidth: 1))
    }

    // MARK: - Compact Watchlist (Top 3 Pinned/Ordered Currencies)

    private var compactWatchlist: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("常用币种速切")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(RFTheme.fgDefault)
                Text("\(model.pinnedPairs.count) 置顶")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(RFTheme.fgMuted)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(RFTheme.surfaceElevated, in: Capsule())
                Spacer()
                Text("点击切换 · 图钉置顶")
                    .font(.system(size: 9))
                    .foregroundStyle(RFTheme.fgSubtle)
            }

            VStack(spacing: 5) {
                ForEach(Array(model.orderedPairs.prefix(3))) { pair in
                    currencyRow(pair)
                }
            }
        }
    }

    // MARK: - Expanded Tabbed Drawer (Trend Chart | All 9 Currencies)

    private var expandedDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                drawerTabButton(.trend, badge: history.period.title)
                drawerTabButton(.currencies, badge: "\(CurrencyPair.allCases.count)")
                Spacer()
                if model.selectedDrawerTab == .currencies {
                    Text("置顶币种居首")
                        .font(.system(size: 9))
                        .foregroundStyle(RFTheme.fgSubtle)
                }
            }

            if model.selectedDrawerTab == .trend {
                HistoryView(model: history)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(model.orderedPairs) { pair in
                            currencyRow(pair)
                        }
                    }
                    .padding(.trailing, 2)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    private func drawerTabButton(_ tab: RateModel.DrawerTab, badge: String) -> some View {
        let active = model.selectedDrawerTab == tab
        return Button {
            model.selectedDrawerTab = tab
            if tab == .trend && history.points.isEmpty { history.load() }
        } label: {
            HStack(spacing: 5) {
                Text(tab.rawValue)
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                Text(badge)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(RFTheme.surfaceElevated, in: Capsule())
            }
            .foregroundStyle(active ? RFTheme.fgDefault : RFTheme.fgMuted)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(active ? RFTheme.canvasSubtle : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? RFTheme.borderDefault : Color.clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func currencyRow(_ pair: CurrencyPair) -> some View {
        let isSelected = pair == model.pair
        let isPinned = model.isPinned(pair)
        let q = model.allQuotes[pair]
        return HStack(spacing: 7) {
            Button {
                model.togglePin(pair)
            } label: {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isPinned ? RFTheme.accentBlue : RFTheme.fgSubtle)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isPinned ? "取消置顶" : "置顶到常用列表最前")

            Button {
                model.selectPair(pair)
            } label: {
                HStack(spacing: 6) {
                    Text(pair.code)
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(isSelected ? RFTheme.accentMint : RFTheme.fgDefault)
                        .frame(width: 30, alignment: .leading)
                    Text(pair.referenceUnits > 1 ? "\(pair.chineseName)·百" : pair.chineseName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(RFTheme.fgMuted)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(q.map { pair.formatDisplayRate($0.rate) } ?? "—")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(RFTheme.fgDefault)
                    if let pct = q?.changePercent {
                        let up = pct >= 0
                        Text(String(format: "%@%.2f%%", up ? "+" : "", pct))
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(up ? RFTheme.accentMint : RFTheme.coralDown)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background((up ? RFTheme.accentMint : RFTheme.coralDown).opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                            .frame(width: 56, alignment: .trailing)
                    } else {
                        Text("—")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(RFTheme.fgSubtle)
                            .frame(width: 56, alignment: .trailing)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(isSelected ? RFTheme.surfaceElevated.opacity(0.7) : RFTheme.canvasSubtle, in: RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(isSelected ? RFTheme.accentMint.opacity(0.45) : (isPinned ? RFTheme.accentBlue.opacity(0.32) : RFTheme.borderMuted), lineWidth: 1)
        )
    }

    // MARK: - Bottom Expand Toggle & Footer Status Bar

    private var expandToggleBar: some View {
        Button {
            history.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: history.expanded ? "chevron.up" : "chart.xyaxis.line")
                    .font(.system(size: 10))
                Text(history.expanded ? "收起走势与币种抽屉" : "展开走势图与全部 9 币种")
                    .font(.system(size: 11, weight: .medium))
                Spacer()
                Image(systemName: history.expanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9))
            }
            .foregroundStyle(RFTheme.accentMint)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(history.expanded ? "收起走势图与全部币种" : "展开走势图与全部币种")
    }

    private var footerStatusBar: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(model.needsAttention ? RFTheme.warningAmber : RFTheme.accentMint)
                .frame(width: 5, height: 5)
            Text("新浪财经 · 北京时间")
                .font(.system(size: 9))
                .foregroundStyle(RFTheme.fgSubtle)
            Spacer()
            Text(model.isLoading ? "同步中…" : model.lastSuccess.map { "更新 \(time($0)) · \(model.interval)s" } ?? "每 \(model.interval) 秒刷新")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(RFTheme.fgSubtle)
        }
        .padding(.top, 3)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let model: RateModel
    let history: HistoryModel
    let reminder: TargetReminder
    let converter: ConverterModel
    var targetWindow: NSWindow?
    var targetForm: TargetForm?
    var targetOpenedAt: Date = .distantPast
    var globalClickMonitor: Any?
    var localClickMonitor: Any?
    var panel: FloatingPanel!
    var statusItem: NSStatusItem!
    var quoteMenuItem: NSMenuItem!
    var currencySubmenu: NSMenu!
    var pinned = UserDefaults.standard.object(forKey: "pinned") as? Bool ?? true
    var subscriptions = Set<AnyCancellable>()

    override init() {
        let rateModel = RateModel()
        self.model = rateModel
        self.history = HistoryModel(pair: rateModel.pair)
        self.reminder = TargetReminder(pair: rateModel.pair)
        self.converter = ConverterModel(defaultForeignAmount: rateModel.pair.defaultConvertAmount)
        super.init()
        self.converter.updateRate(rateModel.quote?.rate)
    }

    func installMainMenu() {
        // Accessory/LSUIElement apps need an explicit Edit menu so Cmd+C/V/X/A/Z work in TextFields.
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "汇率浮窗")
        appMenu.addItem(withTitle: "退出汇率浮窗", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        let bundleID = Bundle.main.bundleIdentifier ?? "com.yuchihuacheng.ratefloat"
        let showNotification = Notification.Name("\(bundleID).show")
        let peers = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        if peers.first != nil {
            DistributedNotificationCenter.default().postNotificationName(
                showNotification, object: nil)
            NSApp.terminate(nil)
            return
        }
        panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: history.expanded ? 430 : 358, height: history.expanded ? 674 : 496),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "\(model.pair.chineseName)汇率"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.level = pinned ? .floating : .normal
        panel.delegate = self
        panel.contentView = WidgetHostingView(rootView: WidgetView(
            model: model,
            history: history,
            reminder: reminder,
            converter: converter,
            hide: { [weak self] in self?.hideWindow() },
            menu: { [weak self] in self?.showSettings() },
            pickCurrency: { [weak self] in self?.showCurrencyPicker() },
            setTarget: { [weak self] in self?.showTargetSettings() }
        ))
        if let saved = UserDefaults.standard.string(forKey: "windowFrame") {
            let old = NSRectFromString(saved)
            panel.setFrameOrigin(NSPoint(x: old.minX, y: old.maxY - panel.frame.height))
        } else if let screen = NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.maxX - panel.frame.width - 24, y: screen.visibleFrame.maxY - panel.frame.height - 24))
        }
        clampToScreen()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        statusItem.menu = makeMenu()
        statusItem.menu?.delegate = self
        model.onChange = { [weak self] in
            guard let self else { return }
            self.converter.updateRate(self.model.quote?.rate)
            self.syncWidgetSharedState(reloadTimelines: false)
            self.updateStatus()
        }
        model.onFreshQuote = { [weak self] pair, quote in
            guard let self else { return }
            self.reminder.evaluate(quote, for: pair)
            self.syncWidgetSharedState(reloadTimelines: true)
        }
        model.onPairChange = { [weak self] newPair in
            guard let self else { return }
            self.panel.title = "\(newPair.chineseName)汇率"
            self.history.setPair(newPair)
            self.reminder.setPair(newPair)
            self.converter.resetDefault(for: newPair)
            self.converter.updateRate(self.model.quote?.rate)
            self.hideTargetWindow(discardDraft: true)
            self.syncWidgetSharedState(reloadTimelines: true)
            self.updateStatus()
        }
        reminder.onChange = { [weak self] in
            guard let self else { return }
            self.syncWidgetSharedState(reloadTimelines: true)
            self.updateStatus()
        }
        reminder.showWindow = { [weak self] in self?.showWindow() }
        history.onResize = { [weak self] in self?.resizeWindow() }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(handleShowNotification(_:)),
            name: showNotification, object: nil)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.model.refresh() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.clampToScreen() }.store(in: &subscriptions)
        syncWidgetSharedState(reloadTimelines: true)
        updateStatus()
        panel.orderFrontRegardless()
        model.start()
        history.start()
    }

    func makeCurrencyMenu() -> NSMenu {
        let menu = NSMenu()
        for pair in model.orderedPairs {
            let suffix = pair.referenceUnits > 1 ? "（\(pair.referenceUnits)）" : ""
            let pinMark = model.isPinned(pair) ? "📌 " : ""
            let rateText = model.allQuotes[pair].map { "  ¥\(pair.formatDisplayRate($0.rate))" } ?? ""
            let item = add(menu, "\(pinMark)\(pair.code) · \(pair.chineseName)\(suffix)\(rateText)", #selector(changeCurrency))
            item.representedObject = pair.rawValue
            item.state = pair == model.pair ? .on : .off
        }
        return menu
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        quoteMenuItem = menu.addItem(withTitle: "正在获取 \(model.pair.code)/CNY…", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        let currencyItem = NSMenuItem(title: "切换币种", action: nil, keyEquivalent: "")
        currencySubmenu = makeCurrencyMenu()
        currencyItem.submenu = currencySubmenu
        menu.addItem(currencyItem)
        add(menu, "显示浮窗", #selector(showWindow), key: "w")
        add(menu, "隐藏浮窗", #selector(hideWindow))
        add(menu, "立即刷新", #selector(refresh), key: "r")
        add(menu, "设置目标汇率…", #selector(showTargetSettings), key: "t")
        let pin = add(menu, "始终置顶", #selector(togglePin))
        pin.tag = 100
        let intervalItem = NSMenuItem(title: "刷新频率", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for seconds in [30, 60, 300] {
            let item = add(sub, seconds == 300 ? "每 5 分钟" : "每 \(seconds) 秒", #selector(changeInterval))
            item.tag = seconds
        }
        intervalItem.submenu = sub
        menu.addItem(intervalItem)
        menu.addItem(.separator())
        add(menu, "查看行情来源", #selector(openSource))
        let note = menu.addItem(withTitle: "参考行情可能延迟 · 非银行结售汇价", action: nil, keyEquivalent: "")
        note.isEnabled = false
        menu.addItem(.separator())
        add(menu, "退出汇率浮窗", #selector(quit), key: "q")
        return menu
    }

    @discardableResult func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    func updateStatus() {
        let pair = model.pair
        statusItem.button?.title = model.quote.map {
            "\(reminder.reached ? "✓ " : "")\(pair.code) ¥\(pair.formatDisplayRate($0.rate))\(model.needsAttention ? " ·" : "")"
        } ?? "\(pair.code)/CNY"
        statusItem.button?.toolTip = "\(pair.chineseName)兑人民币 · \(model.stateText)\(model.failure.map { "\n\($0)" } ?? "")"
        quoteMenuItem.title = model.quote.map {
            "\(pair.referenceUnits) \(pair.code) = \(pair.formatDisplayRate($0.rate)) CNY · \(model.stateText)"
        } ?? model.stateText
    }

    func menuWillOpen(_ menu: NSMenu) {
        menu.item(withTag: 100)?.state = pinned ? .on : .off
        if let currencyItem = menu.items.first(where: { $0.submenu === currencySubmenu }) {
            let freshSub = makeCurrencyMenu()
            currencySubmenu = freshSub
            currencyItem.submenu = freshSub
        }
        for item in menu.items where item.submenu !== currencySubmenu {
            for child in item.submenu?.items ?? [] {
                child.state = child.tag == model.interval ? .on : .off
            }
        }
    }

    func clampToScreen() {
        guard let panel else { return }
        let screen = NSScreen.screens.first { $0.visibleFrame.intersects(panel.frame) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let x = max(area.minX, min(panel.frame.minX, area.maxX - panel.frame.width))
        let y = max(area.minY, min(panel.frame.minY, area.maxY - panel.frame.height))
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func resizeWindow() {
        guard let panel else { return }
        let size = NSSize(width: history.expanded ? 430 : 358, height: history.expanded ? 674 : 496)
        let top = panel.frame.maxY
        let rect = NSRect(x: panel.frame.minX, y: top - size.height, width: size.width, height: size.height)
        panel.setFrame(rect, display: true)
        clampToScreen()
        UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: "windowFrame")
    }

    func windowDidMove(_ notification: Notification) {
        if (notification.object as? NSWindow) === panel {
            UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: "windowFrame")
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let win = notification.object as? NSWindow, win === targetWindow, win.isVisible else { return }
        guard Date().timeIntervalSince(targetOpenedAt) > 0.35 else { return }
        hideTargetWindow(discardDraft: false)
    }

    func applicationDidResignActive(_ notification: Notification) {
        guard let win = targetWindow, win.isVisible else { return }
        guard Date().timeIntervalSince(targetOpenedAt) > 0.35 else { return }
        hideTargetWindow(discardDraft: false)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === targetWindow {
            hideTargetWindow(discardDraft: false)
            return false
        }
        hideWindow()
        return false
    }

    private func installTargetDismissMonitors() {
        removeTargetDismissMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, let win = self.targetWindow, win.isVisible else { return }
                guard Date().timeIntervalSince(self.targetOpenedAt) > 0.25 else { return }
                self.hideTargetWindow(discardDraft: false)
            }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let win = self.targetWindow, win.isVisible else { return event }
            guard Date().timeIntervalSince(self.targetOpenedAt) > 0.25 else { return event }
            if event.window !== win {
                self.hideTargetWindow(discardDraft: false)
            }
            return event
        }
    }

    private func removeTargetDismissMonitors() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
    }

    func hideTargetWindow(discardDraft: Bool) {
        removeTargetDismissMonitors()
        targetWindow?.orderOut(nil)
        if discardDraft {
            targetForm = nil
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { await reminder.refreshNotificationStatus() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showWindow(); return true }
    func showSettings() {
        let menu = statusItem.menu!
        menuWillOpen(menu)
        let y: CGFloat = panel.contentView?.isFlipped == true ? 48 : panel.frame.height - 48
        menu.popUp(positioning: nil, at: NSPoint(x: panel.frame.width - 70, y: y), in: panel.contentView)
    }
    func showCurrencyPicker() {
        let menu = makeCurrencyMenu()
        let y: CGFloat = panel.contentView?.isFlipped == true ? 48 : panel.frame.height - 48
        menu.popUp(positioning: nil, at: NSPoint(x: 17, y: y), in: panel.contentView)
    }
    @objc func changeCurrency(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let selected = CurrencyPair(rawValue: raw) else { return }
        model.selectPair(selected)
    }
    func syncWidgetSharedState(reloadTimelines: Bool) {
        var quotes: [String: Quote] = [:]
        var reached: [String] = []
        for pair in CurrencyPair.allCases {
            if let q = model.allQuotes[pair] {
                quotes[pair.rawValue] = q
            } else if let data = UserDefaults.standard.data(forKey: pair.cacheKey),
                      let cached = try? JSONDecoder().decode(Quote.self, from: data),
                      (try? cached.validate()) != nil {
                quotes[pair.rawValue] = cached
            }
            let store = TargetAlertStore(pair: pair)
            if store.target?.triggeredAt != nil {
                reached.append(pair.rawValue)
            }
        }
        if let currentQuote = model.quote {
            quotes[model.pair.rawValue] = currentQuote
        }
        let state = WidgetSharedState(
            selectedPair: model.pair,
            quotes: quotes,
            targetReachedPairs: reached,
            updatedAt: Date()
        )
        WidgetSharedStore.save(state)
        if reloadTimelines {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "currencywidget" {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let rawPair = components.queryItems?.first(where: { $0.name == "pair" })?.value?.uppercased(),
               let pair = CurrencyPair(rawValue: rawPair) {
                model.selectPair(pair)
            }
            showWindow()
        }
    }

    @objc func handleShowNotification(_ notification: Notification) {
        if let rawPair = notification.object as? String,
           let pair = CurrencyPair(rawValue: rawPair.uppercased()) {
            model.selectPair(pair)
        }
        showWindow()
    }

    @objc func showWindow() { clampToScreen(); panel.orderFrontRegardless() }
    @objc func showTargetSettings() {
        if let targetWindow, targetWindow.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            targetWindow.makeKeyAndOrderFront(nil)
            return
        }
        let form = targetForm ?? TargetForm(
            rate: (reminder.target?.rate ?? model.quote.map { model.pair.displayRate($0.rate) })
                .map { String(format: "%.4f", $0) } ?? "",
            direction: reminder.target?.direction ?? .atOrAbove
        )
        targetForm = form

        let window: NSWindow
        if let existing = targetWindow {
            window = existing
        } else {
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 420, height: 468),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.delegate = self
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(red: 0.055, green: 0.075, blue: 0.092, alpha: 1)
            targetWindow = window
        }
        window.title = "\(model.pair.chineseName)目标汇率提醒"
        window.contentView = NSHostingView(rootView: TargetSettingsView(
            reminder: reminder,
            form: form,
            save: { [weak self] value, direction in
                self?.reminder.arm(rate: value, direction: direction)
                self?.hideTargetWindow(discardDraft: true)
                self?.model.refresh(force: true)
            },
            remove: { [weak self] in
                self?.reminder.clear()
                self?.hideTargetWindow(discardDraft: true)
            },
            cancel: { [weak self] in
                self?.hideTargetWindow(discardDraft: true)
            }
        ))
        window.center()
        targetOpenedAt = Date()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        installTargetDismissMonitors()
    }
    @objc func hideWindow() { panel.orderOut(nil) }
    @objc func refresh() { model.refresh(force: true); if history.expanded { history.load() } }
    @objc func togglePin() {
        pinned.toggle()
        panel.level = pinned ? .floating : .normal
        UserDefaults.standard.set(pinned, forKey: "pinned")
    }
    @objc func changeInterval(_ sender: NSMenuItem) { model.setInterval(sender.tag) }
    @objc func openSource() { NSWorkspace.shared.open(model.pair.sourceURL) }
    @objc func quit() { NSApp.terminate(nil) }
}

@main
struct CurrencyWidget {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
