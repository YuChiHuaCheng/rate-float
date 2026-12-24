import Foundation

enum TargetDirection: String, Codable, CaseIterable, Identifiable {
    case atOrAbove, atOrBelow
    var id: String { rawValue }
    var title: String { self == .atOrAbove ? "涨到或高于" : "跌到或低于" }
    var symbol: String { self == .atOrAbove ? "≥" : "≤" }
    func matches(_ rate: Double, target: Double) -> Bool {
        self == .atOrAbove ? rate >= target : rate <= target
    }
}

struct TargetAlert: Codable {
    let id: UUID
    /// Target rate in the currency pair's display units (e.g. per 1 USD, per 100 JPY).
    let rate: Double
    let direction: TargetDirection
    var triggeredAt: Date?
    var triggeredRate: Double?
    var condition: String { "\(direction.symbol) \(String(format: "%.4f", rate))" }

    static func parseRate(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^[0-9]+(?:\.[0-9]{1,4})?$"#, options: .regularExpression) != nil,
              let value = Double(trimmed), value.isFinite, value > 0 else { return nil }
        return value
    }
}

// Consume and persist before attempting any notification. Relaunch, repeated polls,
// permission denial and notification errors must never automatically rearm a target.
final class TargetAlertStore {
    let pair: CurrencyPair
    private let defaults: UserDefaults
    private(set) var target: TargetAlert?

    init(pair: CurrencyPair = .usd, defaults: UserDefaults = .standard) {
        self.pair = pair
        self.defaults = defaults
        if let data = defaults.data(forKey: pair.targetAlertKey),
           let saved = try? JSONDecoder().decode(TargetAlert.self, from: data),
           saved.rate.isFinite, saved.rate > 0 {
            target = saved
        }
    }

    func arm(rate: Double, direction: TargetDirection) {
        guard rate.isFinite, rate > 0 else { return }
        target = TargetAlert(id: UUID(), rate: rate, direction: direction)
        persist()
    }

    func clear() {
        target = nil
        defaults.removeObject(forKey: pair.targetAlertKey)
        defaults.synchronize()
    }

    func consume(_ quote: Quote, now: Date = Date()) -> TargetAlert? {
        guard var current = target, current.triggeredAt == nil,
              (try? quote.validate(at: now)) != nil, !quote.isStale(at: now) else { return nil }
        let displayedRate = pair.displayRate(quote.rate)
        guard current.direction.matches(displayedRate, target: current.rate) else { return nil }
        current.triggeredAt = now
        current.triggeredRate = displayedRate
        target = current
        persist()
        return current
    }

    private func persist() {
        if let target, let data = try? JSONEncoder().encode(target) {
            defaults.set(data, forKey: pair.targetAlertKey)
            defaults.synchronize()
        }
    }
}
