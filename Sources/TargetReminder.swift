import SwiftUI
import UserNotifications

@MainActor
final class TargetReminder: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var pair: CurrencyPair
    @Published private(set) var target: TargetAlert?
    @Published private(set) var notice = ""
    @Published private(set) var notificationsAllowed = false
    @Published private(set) var notificationStatus = "正在检查系统通知权限…"
    private var store: TargetAlertStore
    private let center = UNUserNotificationCenter.current()
    private var permissionTask: Task<Bool, Never>?
    private var permissionFailure: String?
    var onChange: (() -> Void)?
    var showWindow: (() -> Void)?
    var reached: Bool { target?.triggeredAt != nil }

    init(pair: CurrencyPair = .usd) {
        self.pair = pair
        self.store = TargetAlertStore(pair: pair)
        super.init()
        target = store.target
        center.delegate = self
        Task { await refreshNotificationStatus() }
    }

    func setPair(_ newPair: CurrencyPair) {
        guard newPair != pair else { return }
        pair = newPair
        store = TargetAlertStore(pair: newPair)
        target = store.target
        notice = ""
        onChange?()
    }

    func refreshNotificationStatus() async {
        let settings = await center.notificationSettings()
        notificationsAllowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        switch settings.authorizationStatus {
        case .notDetermined: notificationStatus = permissionFailure.map { "通知申请失败：\($0)" } ?? "启用目标时会申请系统通知权限"
        case .authorized, .provisional: notificationStatus = "系统通知已允许；横幅仍受专注模式等系统设置影响"
        default: notificationStatus = "系统通知未开启，达标时仅变色提示"
        }
    }

    func arm(rate: Double, direction: TargetDirection) {
        removeNotification()
        store.arm(rate: rate, direction: direction)
        target = store.target
        notice = "只提醒一次；重新启用后才会再次提醒"
        // Permission is requested only after the user explicitly enables a target.
        permissionFailure = nil
        permissionTask = Task { [center] in
            do { return try await center.requestAuthorization(options: [.alert, .sound]) }
            catch { self.permissionFailure = error.localizedDescription; return false }
        }
        let id = target?.id
        Task {
            let allowed = await permissionTask?.value ?? false
            await refreshNotificationStatus()
            guard target?.id == id, !reached else { return }
            if !allowed { notice = "系统通知未开启，达标时仍会变色提示" }
        }
        onChange?()
    }

    func clear() {
        removeNotification()
        store.clear()
        target = nil
        notice = ""
        onChange?()
    }

    // Called only on a successful network quote matching the active pair, never on a cached quote or age timer.
    func evaluate(_ quote: Quote, for quotePair: CurrencyPair) {
        guard quotePair == pair, let triggered = store.consume(quote) else { return }
        let currentPair = pair
        target = triggered
        notice = "已达标，本目标不会再次提醒"
        onChange?()
        Task {
            if let permissionTask { _ = await permissionTask.value }
            let settings = await center.notificationSettings()
            guard pair == currentPair, target?.id == triggered.id else { return }
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                notice = "系统通知未开启 · 浮窗已变色"
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "\(currentPair.chineseName)汇率已达目标"
            content.body = "当前 \(currentPair.unitDescription) = \(currentPair.formatDisplayRate(quote.rate)) 元人民币，已\(triggered.direction.title) \(String(format: "%.4f", triggered.rate))。本目标只提醒这一次。"
            content.sound = .default
            let request = UNNotificationRequest(identifier: triggered.id.uuidString, content: content, trigger: nil)
            do {
                try await center.add(request)
                if pair == currentPair, target?.id == triggered.id {
                    notice = "已向系统提交通知 · 本目标不再提醒"
                } else {
                    center.removePendingNotificationRequests(withIdentifiers: [triggered.id.uuidString])
                    center.removeDeliveredNotifications(withIdentifiers: [triggered.id.uuidString])
                }
            } catch {
                if pair == currentPair, target?.id == triggered.id { notice = "系统通知提交失败 · 浮窗已变色" }
            }
        }
    }

    private func removeNotification() {
        guard let id = target?.id.uuidString else { return }
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in self.showWindow?() }
        completionHandler()
    }
}

@MainActor
final class TargetForm: ObservableObject {
    @Published var rate: String
    @Published var direction: TargetDirection
    init(rate: String, direction: TargetDirection) { self.rate = rate; self.direction = direction }
}

struct TargetSettingsView: View {
    @ObservedObject var reminder: TargetReminder
    @ObservedObject var form: TargetForm
    let save: (Double, TargetDirection) -> Void
    let remove: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("\(reminder.pair.chineseName)目标汇率提醒").font(.system(size: 21, weight: .semibold))
            Text("\(reminder.pair.unitDescription)兑换多少人民币时提醒你？")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Picker("提醒条件", selection: $form.direction) {
                ForEach(TargetDirection.allCases) { value in Text(value.title).tag(value) }
            }.pickerStyle(.segmented).labelsHidden()
            HStack {
                Text("目标汇率")
                TextField("例如 \(reminder.pair.referenceUnits == 100 ? "4.2000" : "6.8000")", text: $form.rate)
                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                    .accessibilityLabel("目标汇率")
                Text("元").foregroundStyle(.secondary)
            }
            Text(TargetAlert.parseRate(form.rate) == nil ? "请输入大于 0 的数字，最多 4 位小数" : "达到目标后发一条系统通知，浮窗变为金色。")
                .font(.system(size: 11)).foregroundStyle(TargetAlert.parseRate(form.rate) == nil ? Color.orange : .secondary)
            VStack(alignment: .leading, spacing: 7) {
                Text("每个目标只提醒一次").font(.system(size: 12, weight: .semibold))
                Text("达标后自动停止提醒，重启也不会重复。点击下方按钮才会重新启用；若最新报价已经达标，下次成功刷新即提醒。")
                Text("每个币种独立保存目标。仅在应用运行、联网、处于当前币种且报价未过期时检测；未允许系统通知时仍保留浮窗变色提示。")
            }.font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
            if let target = reminder.target {
                Text("当前：\(target.condition) · \(reminder.reached ? "已达标，提醒已停止" : "等待达标")")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HStack(alignment: .top) {
                Text(reminder.notificationStatus).font(.system(size: 11))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !reminder.notificationsAllowed {
                    Spacer(minLength: 8)
                    Button("通知设置") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }.font(.system(size: 11))
                }
            }
            Spacer(minLength: 0)
            HStack {
                if reminder.target != nil { Button("移除目标", action: remove) }
                Spacer()
                Button("取消", action: cancel).keyboardShortcut(.cancelAction)
                Button(reminder.reached ? "重新启用一次提醒" : "启用一次提醒") {
                    if let value = TargetAlert.parseRate(form.rate) { save(value, form.direction) }
                }.keyboardShortcut(.defaultAction).disabled(TargetAlert.parseRate(form.rate) == nil)
            }
        }.padding(24).frame(width: 420, height: 480)
            .task { await reminder.refreshNotificationStatus() }
    }
}
