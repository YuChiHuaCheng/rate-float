import AppKit
import SwiftUI
import Combine
import WidgetKit

@MainActor
final class RateModel: ObservableObject {
    private static let selectedPairKey = "selectedCurrency.v1"

    @Published private(set) var pair: CurrencyPair
    @Published var quote: Quote?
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
        let saved = UserDefaults.standard.integer(forKey: "refreshInterval")
        interval = [30, 60, 300].contains(saved) ? saved : 60
        quote = Self.loadCachedQuote(for: savedPair)
    }

    private static func loadCachedQuote(for pair: CurrencyPair) -> Quote? {
        guard let data = UserDefaults.standard.data(forKey: pair.cacheKey),
              let cached = try? JSONDecoder().decode(Quote.self, from: data),
              (try? cached.validate()) != nil else { return nil }
        return cached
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
        return "参考行情"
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
        quote = Self.loadCachedQuote(for: newPair)
        lastSuccess = nil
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
                let fresh = try await QuoteService.fetch(pair: currentPair)
                guard !Task.isCancelled, generation == requestID, pair == currentPair else { return }
                quote = try acceptQuote(fresh, replacing: quote)
                lastSuccess = Date()
                failure = nil
                if let data = try? JSONEncoder().encode(fresh) {
                    UserDefaults.standard.set(data, forKey: currentPair.cacheKey)
                }
                onFreshQuote?(currentPair, fresh)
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

private let mint = Color(red: 0.43, green: 0.90, blue: 0.73)
private let muted = Color.white.opacity(0.52)

struct WidgetView: View {
    @ObservedObject var model: RateModel
    @ObservedObject var history: HistoryModel
    @ObservedObject var reminder: TargetReminder
    @ObservedObject var converter: ConverterModel
    let hide: () -> Void
    let menu: () -> Void
    let pickCurrency: () -> Void
    let setTarget: () -> Void
    private var accent: Color { reminder.reached ? Color(red: 1, green: 0.78, blue: 0.36) : mint }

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

    private func copyResult() {
        let value = converter.outputText
        guard !value.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        converter.markCopied()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button(action: pickCurrency) {
                    HStack(spacing: 5) {
                        Text(model.pair.code).font(.system(size: 12, weight: .bold))
                        Image(systemName: "arrow.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(muted)
                        Text("CNY").font(.system(size: 11, weight: .semibold)).foregroundStyle(muted)
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(mint)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("切换币种（当前：\(model.pair.chineseName)）")
                .accessibilityLabel("切换币种，当前 \(model.pair.code) 兑人民币")

                HStack {
                    Spacer()
                    Image(systemName: "hand.draw").font(.system(size: 11)).foregroundStyle(muted)
                }.frame(height: 24).help("按住这里拖动窗口")

                control("arrow.clockwise", help: "立即刷新", disabled: model.isLoading) {
                    model.refresh(); if history.expanded { history.load() }
                }
                control("ellipsis", help: "设置与退出", action: menu)
                control("minus", help: "隐藏浮窗，可从菜单栏重新显示", action: hide)
            }
            .padding(.bottom, 16)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(model.quote.map { model.pair.formatDisplayRate($0.rate) } ?? "—.——")
                    .font(.system(size: 43, weight: .semibold, design: .rounded))
                    .monospacedDigit().tracking(-1.5)
                    .foregroundStyle(reminder.reached ? accent : Color.white.opacity(0.95))
                    .accessibilityLabel(model.quote.map { "\(model.pair.unitDescription)兑换 \(model.pair.formatDisplayRate($0.rate)) 元人民币" } ?? "等待\(model.pair.chineseName)兑人民币报价")
                Text("元").font(.system(size: 13, weight: .medium)).foregroundStyle(muted)
            }
            Text(model.pair.quoteSubtitle).font(.system(size: 11)).foregroundStyle(muted)
                .padding(.top, 2)

            HStack(spacing: 7) {
                if let change = model.quote?.changePercent {
                    Text(String(format: "%@%.2f%%", change >= 0 ? "+" : "", change))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(change >= 0 ? mint : Color(red: 1, green: 0.63, blue: 0.60))
                    Text("较前收盘").font(.system(size: 10)).foregroundStyle(muted)
                }
                Spacer()
                Circle().fill(model.needsAttention ? Color.orange : mint).frame(width: 4, height: 4)
                Text(model.stateText).font(.system(size: 10)).foregroundStyle(muted)
                    .help(model.failure ?? "报价时间超过 15 分钟时显示为较旧报价")
            }.padding(.top, 12)

            Rectangle().fill(Color.white.opacity(0.09)).frame(height: 1).padding(.vertical, 11)
            HStack {
                Text(model.quote.map { "行情 \(time($0.time, full: true))" } ?? "行情时间 —")
                Spacer()
                Text("北京时间")
            }.font(.system(size: 10)).foregroundStyle(muted)
            HStack {
                Text("新浪财经")
                Spacer()
                Text(model.isLoading ? "刷新中…" : model.lastSuccess.map { "刷新 \(time($0)) · \(model.interval)s" } ?? "每 \(model.interval) 秒刷新")
            }.font(.system(size: 10)).foregroundStyle(muted.opacity(0.85)).padding(.top, 5)

            // Inline bidirectional currency converter
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("双向换算").font(.system(size: 10, weight: .medium)).foregroundStyle(muted)
                    Spacer()
                    Button(action: copyResult) {
                        HStack(spacing: 3) {
                            Image(systemName: converter.copied ? "checkmark" : "doc.on.doc").font(.system(size: 9))
                            Text(converter.copied ? "已复制" : "复制结果").font(.system(size: 9))
                        }
                        .foregroundStyle(converter.copied ? mint : muted)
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
                        .foregroundStyle(muted)
                    converterField(text: cnyBinding, code: "CNY", active: converter.activeSide == .cny,
                                   label: "人民币金额")
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
            .padding(.top, 12)

            Button(action: setTarget) {
                HStack(spacing: 9) {
                    Image(systemName: reminder.reached ? "checkmark.circle.fill" : "bell")
                        .font(.system(size: 14))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(reminder.target.map { "目标 \($0.condition) · \(reminder.reached ? "已达标" : "等待中")" } ?? "设置目标汇率")
                            .font(.system(size: 11, weight: .medium))
                        Text(reminder.reached ? "本目标提醒已停止 · 点击可重新启用" : reminder.target != nil && !reminder.notificationsAllowed ? "通知未开启 · 达标时变色提示" : "到达提醒一次 · 支持上涨或下跌目标")
                            .font(.system(size: 9)).foregroundStyle(muted)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 9))
                }.foregroundStyle(accent).padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(accent.opacity(reminder.reached ? 0.14 : 0.065), in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.top, 10)
                .help(reminder.notice.isEmpty ? "设置一个只提醒一次的目标汇率" : reminder.notice)
                .accessibilityLabel("目标汇率设置，\(reminder.target?.condition ?? "未设置")，\(reminder.reached ? "已达标，提醒已停止" : "等待达标")")

            Button { history.toggle() } label: {
                HStack {
                    Image(systemName: "chart.xyaxis.line")
                    Text(history.expanded ? "汇率走势" : "展开走势图")
                    Spacer()
                    Image(systemName: history.expanded ? "chevron.up" : "chevron.down")
                }.font(.system(size: 11, weight: .medium)).foregroundStyle(mint)
                    .frame(height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.top, 6).accessibilityLabel(history.expanded ? "收起走势图" : "展开走势图")

            if history.expanded {
                Rectangle().fill(Color.white.opacity(0.09)).frame(height: 1).padding(.bottom, 12)
                HistoryView(model: history)
            }
        }
        .foregroundStyle(Color.white.opacity(0.95))
        .padding(20)
        .frame(width: history.expanded ? 400 : 320, height: history.expanded ? 692 : 424)
        .background {
            ZStack {
                Color(red: 0.065, green: 0.085, blue: 0.10)
                LinearGradient(colors: [accent.opacity(reminder.reached ? 0.20 : 0.08), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).stroke(reminder.reached ? accent.opacity(0.65) : Color.white.opacity(0.13), lineWidth: 1))
        .padding(1)
    }

    func converterField(text: Binding<String>, code: String, active: Bool, label: String) -> some View {
        HStack(spacing: 4) {
            TextField("0", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .foregroundStyle(Color.white.opacity(0.95))
                .accessibilityLabel(label)
            Text(code)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(active ? mint : muted)
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? mint.opacity(0.45) : Color.white.opacity(0.08), lineWidth: 1))
    }

    func control(_ symbol: String, help: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                .foregroundStyle(muted).frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(disabled).help(help).accessibilityLabel(help)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let model: RateModel
    let history: HistoryModel
    let reminder: TargetReminder
    let converter: ConverterModel
    var targetWindow: NSWindow?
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

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Avoid duplicate polling processes when opening a second copy of the app.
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
        panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: history.expanded ? 402 : 322, height: history.expanded ? 694 : 426),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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
        panel.contentView = WidgetHostingView(rootView: WidgetView(model: model, history: history, reminder: reminder, converter: converter,
            hide: { [weak self] in self?.hideWindow() },
            menu: { [weak self] in self?.showSettings() },
            pickCurrency: { [weak self] in self?.showCurrencyPicker() },
            setTarget: { [weak self] in self?.showTargetSettings() }))
        if let saved = UserDefaults.standard.string(forKey: "windowFrame") {
            let old = NSRectFromString(saved)
            panel.setFrameOrigin(NSPoint(x: old.minX, y: old.maxY - panel.frame.height))
        } else if let screen = NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.maxX - 346, y: screen.visibleFrame.maxY - panel.frame.height - 24))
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
            self.targetWindow?.close()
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
        panel.orderFrontRegardless()
        model.start()
        history.start()
    }

    func makeCurrencyMenu() -> NSMenu {
        let menu = NSMenu()
        for pair in CurrencyPair.allCases {
            let suffix = pair.referenceUnits > 1 ? "（\(pair.referenceUnits)）" : ""
            let item = add(menu, "\(pair.code) · \(pair.chineseName)\(suffix)", #selector(changeCurrency))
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
        for item in currencySubmenu?.items ?? [] {
            item.state = (item.representedObject as? String) == model.pair.rawValue ? .on : .off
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
        let size = NSSize(width: history.expanded ? 402 : 322, height: history.expanded ? 694 : 426)
        let top = panel.frame.maxY
        let rect = NSRect(x: panel.frame.minX, y: top - size.height, width: size.width, height: size.height)
        panel.setFrame(rect, display: true)
        clampToScreen()
        UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: "windowFrame")
    }

    func windowDidMove(_ notification: Notification) {
        UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: "windowFrame")
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { hideWindow(); return false }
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
        menu.popUp(positioning: nil, at: NSPoint(x: 21, y: y), in: panel.contentView)
    }
    @objc func changeCurrency(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let selected = CurrencyPair(rawValue: raw) else { return }
        model.selectPair(selected)
    }
    func syncWidgetSharedState(reloadTimelines: Bool) {
        var quotes: [String: Quote] = [:]
        var reached: [String] = []
        for pair in CurrencyPair.allCases {
            if let data = UserDefaults.standard.data(forKey: pair.cacheKey),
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
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 480),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "\(model.pair.chineseName)目标汇率提醒"
        window.isReleasedWhenClosed = false
        window.level = .floating
        let initial = reminder.target?.rate ?? model.quote.map { model.pair.displayRate($0.rate) }
        window.contentView = NSHostingView(rootView: TargetSettingsView(reminder: reminder,
            form: TargetForm(rate: initial.map { String(format: "%.4f", $0) } ?? "",
                direction: reminder.target?.direction ?? .atOrAbove),
            save: { [weak self, weak window] value, direction in
                self?.reminder.arm(rate: value, direction: direction)
                window?.close()
                self?.model.refresh(force: true)
            }, remove: { [weak self, weak window] in self?.reminder.clear(); window?.close() },
            cancel: { [weak window] in window?.close() }))
        window.center()
        targetWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    @objc func hideWindow() { panel.orderOut(nil) }
    @objc func refresh() { model.refresh(); if history.expanded { history.load() } }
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
