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

    private var parsedRate: Double? { TargetAlert.parseRate(form.rate) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("\(reminder.pair.chineseName)目标汇率提醒")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(RFTheme.fgDefault)
                    Text("\(reminder.pair.code)/CNY")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(RFTheme.accentMint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RFTheme.accentMint.opacity(0.14), in: Capsule())
                }
                Text("\(reminder.pair.unitDescription)兑换多少人民币时提醒你？")
                    .font(.system(size: 12))
                    .foregroundStyle(RFTheme.fgMuted)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(TargetDirection.allCases) { dir in
                        let selected = form.direction == dir
                        Button { form.direction = dir } label: {
                            HStack(spacing: 4) {
                                Text(dir.symbol).font(.system(size: 12, weight: .bold, design: .monospaced))
                                Text(dir.title).font(.system(size: 12, weight: selected ? .semibold : .medium))
                            }
                            .foregroundStyle(selected ? RFTheme.fgDefault : RFTheme.fgMuted)
                            .frame(maxWidth: .infinity)
                            .frame(height: 30)
                            .background(selected ? RFTheme.surfaceElevated : RFTheme.canvasInset, in: RoundedRectangle(cornerRadius: 7))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(selected ? RFTheme.accentMint.opacity(0.55) : RFTheme.borderDefault, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Text("目标汇率")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(RFTheme.fgMuted)
                    TextField("例如 \(reminder.pair.referenceUnits == 100 ? "4.2000" : "6.8000")", text: $form.rate)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(RFTheme.fgDefault)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(RFTheme.canvasInset, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(parsedRate == nil ? RFTheme.warningAmber.opacity(0.6) : RFTheme.borderDefault, lineWidth: 1)
                        )
                        .accessibilityLabel("目标汇率")
                    Text("元")
                        .font(.system(size: 12))
                        .foregroundStyle(RFTheme.fgMuted)
                }

                Text(parsedRate == nil ? "请输入大于 0 的数字，最多 4 位小数" : "达到目标后发一条系统通知，浮窗与桌面小组件变为金色。")
                    .font(.system(size: 11))
                    .foregroundStyle(parsedRate == nil ? RFTheme.warningAmber : RFTheme.fgMuted)
            }
            .padding(14)
            .background(RFTheme.canvasSubtle, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(RFTheme.borderDefault, lineWidth: 1))

            VStack(alignment: .leading, spacing: 6) {
                Text("每个目标只提醒一次")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(RFTheme.fgDefault)
                Text("达标后自动停止提醒，重启也不会重复。点击下方按钮才会重新启用；若最新报价已经达标，下次成功刷新即提醒。")
                Text("每个币种独立保存目标。仅在应用运行、联网、处于当前币种且报价未过期时检测；未允许系统通知时仍保留浮窗变色提示。")
            }
            .font(.system(size: 11))
            .foregroundStyle(RFTheme.fgMuted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RFTheme.canvasSubtle, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(RFTheme.borderMuted, lineWidth: 1))

            if let target = reminder.target {
                HStack(spacing: 6) {
                    Image(systemName: reminder.reached ? "checkmark.circle.fill" : "bell.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(reminder.reached ? RFTheme.alertGold : RFTheme.accentMint)
                    Text("当前：\(target.condition) · \(reminder.reached ? "已达标，提醒已停止" : "等待达标")")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(RFTheme.fgDefault)
                }
            }

            HStack(alignment: .center) {
                Text(reminder.notificationStatus)
                    .font(.system(size: 11))
                    .foregroundStyle(RFTheme.fgSubtle)
                    .fixedSize(horizontal: false, vertical: true)
                if !reminder.notificationsAllowed {
                    Spacer(minLength: 8)
                    Button("通知设置") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(RFTheme.accentBlue)
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                if reminder.target != nil {
                    Button(action: remove) {
                        Text("移除目标")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(RFTheme.coralDown)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(RFTheme.coralDown.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(RFTheme.coralDown.opacity(0.35), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button(action: cancel) {
                    Text("取消")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(RFTheme.fgMuted)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(RFTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(RFTheme.borderDefault, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)

                Button {
                    if let value = parsedRate { save(value, form.direction) }
                } label: {
                    Text(reminder.reached ? "重新启用一次提醒" : "启用一次提醒")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(parsedRate != nil ? RFTheme.btnPrimaryBg : RFTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.14), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .disabled(parsedRate == nil)
            }
        }
        .padding(20)
        .frame(width: 420, height: 468)
        .background(RFTheme.canvasDefault)
        .preferredColorScheme(.dark)
        .task { await reminder.refreshNotificationStatus() }
    }
}
