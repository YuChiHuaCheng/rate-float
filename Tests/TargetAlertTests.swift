import Foundation

@main struct TargetAlertTests {
    static func main() throws {
        let suite = "local.master.usdcny.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1792100000)
        func quote(_ rate: Double, age: TimeInterval = 0) -> Quote {
            Quote(rate: rate, previousClose: nil, time: now.addingTimeInterval(-age))
        }
        func store(_ pair: CurrencyPair = .usd) -> TargetAlertStore {
            TargetAlertStore(pair: pair, defaults: defaults)
        }
        let alerts = store(.usd)
        precondition(alerts.target == nil)
        precondition(TargetAlert.parseRate(" 6.8000 ") == 6.8)
        for invalid in ["", "0", "-1", "nan", "inf", "6,8", "6.12345", "1e3"] {
            precondition(TargetAlert.parseRate(invalid) == nil, "Accepted \(invalid)")
        }
        alerts.arm(rate: 6.8, direction: .atOrAbove)
        precondition(alerts.consume(quote(6.7999), now: now) == nil)
        precondition(alerts.consume(quote(6.8, age: 901), now: now) == nil)
        precondition(alerts.consume(quote(.nan), now: now) == nil)
        precondition(alerts.consume(Quote(rate: 6.9, previousClose: nil, time: now.addingTimeInterval(301)), now: now) == nil)
        precondition(alerts.target?.triggeredAt == nil)
        let first = alerts.consume(quote(6.8), now: now)
        precondition(first?.triggeredRate == 6.8 && first?.triggeredAt == now)
        precondition(alerts.consume(quote(6.9), now: now) == nil)
        precondition(alerts.consume(quote(6.7), now: now) == nil)
        precondition(alerts.consume(quote(6.8), now: now) == nil)
        let restarted = store(.usd)
        precondition(restarted.target?.triggeredAt == now)
        precondition(restarted.consume(quote(6.9), now: now) == nil, "Restart must not notify again")
        restarted.arm(rate: 6.8, direction: .atOrAbove)
        precondition(restarted.target?.id != first?.id)
        precondition(restarted.consume(quote(6.9), now: now) != nil, "Explicit rearm allows one new reminder")
        restarted.arm(rate: 6.7, direction: .atOrBelow)
        let waitingAfterRestart = store(.usd)
        precondition(waitingAfterRestart.consume(quote(6.7001), now: now) == nil)
        precondition(waitingAfterRestart.consume(quote(6.7), now: now) != nil)
        precondition(waitingAfterRestart.consume(quote(6.6), now: now) == nil)

        // Per-currency isolation + JPY per-100 display scaling
        let jpyAlerts = store(.jpy)
        precondition(jpyAlerts.target == nil)
        jpyAlerts.arm(rate: 4.15, direction: .atOrBelow)
        precondition(store(.usd).target?.rate == 6.7, "Arming JPY must not overwrite USD target")
        precondition(jpyAlerts.consume(quote(0.0416), now: now) == nil)
        let jpyHit = jpyAlerts.consume(quote(0.0412), now: now)
        precondition(jpyHit != nil && abs((jpyHit?.triggeredRate ?? 0) - 4.12) < 1e-6)
        precondition(jpyAlerts.consume(quote(0.0400), now: now) == nil)

        waitingAfterRestart.clear()
        precondition(store(.usd).target == nil)
        precondition(store(.jpy).target?.triggeredAt == now, "Clearing USD must not clear JPY target")
        print("PASS: target validation, inclusive up/down thresholds, stale/invalid rejection, once-only across polling/restart, per-currency isolation and JPY scaling")
    }
}
