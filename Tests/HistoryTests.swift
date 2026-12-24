import Foundation

@main struct HistoryTests {
    static func main() async throws {
        let now = ISO8601DateFormatter().date(from: "2026-10-10T10:00:00Z")!
        func minute(_ body: String) -> Data { Data("/*<script>location.href='//sina.com';</script>*/\nwidgetHistory(\(body));".utf8) }
        let payload = minute("""
        [{"d":"2026-10-07 23:55:00","c":"6.72"},
         {"d":"2026-10-08 10:00:00","c":"6.71"},
         {"d":"2026-10-09 14:00:00","c":"6.70"},
         {"d":"2026-10-10 00:00:00","c":"6.69"},
         {"d":"2026-10-10 00:00:00","c":"6.69"},
         {"d":"2026-10-10 19:00:00","c":"6.68"}]
        """)
        let today = try HistoryService.parse(payload, period: .today, now: now)
        precondition(today.count == 1 && today[0].rate == 6.69)
        precondition(today[0].time.ISO8601Format() == "2026-10-09T16:00:00Z")
        let three = try HistoryService.parse(payload, period: .threeDays, now: now)
        precondition(three.count == 3 && three.map(\.rate) == [6.71, 6.70, 6.69])
        let monthData = minute("\"2026-09-09,6.5,6.4,6.7,6.6,|2026-09-10,6.5,6.4,6.7,6.6,|2026-10-09,6.8,6.6,6.9,6.7,\"")
        let month = try HistoryService.parse(monthData, period: .month, now: now)
        precondition(month.count == 2 && month.map(\.rate) == [6.6, 6.7])
        let empty = try HistoryService.parse(minute("[]"), period: .today, now: now)
        precondition(empty.isEmpty)
        func reject(_ data: Data, _ period: HistoryPeriod = .today) {
            do { _ = try HistoryService.parse(data, period: period, now: now); fatalError("Invalid history accepted") } catch {}
        }
        reject(minute("[{\"d\":\"2026-10-10 12:00:00\",\"c\":\"0\"}]"))
        reject(minute("[{\"d\":\"2026-10-10 12:00:00\",\"c\":\"NaN\"}]"))
        reject(minute("[{\"d\":\"2026-02-30 12:00:00\",\"c\":\"6.69\"}]"))
        reject(minute("[{\"d\":\"2026-10-10 12:00:00\",\"c\":\"6.69\"},{\"d\":\"2026-10-10 12:00:00\",\"c\":\"6.70\"}]"))
        reject(Data("widgetHistory([]); alert('external code');".utf8))
        reject(Data("<html>403 forbidden</html>".utf8))
        reject(minute("\"2026-10-09,6.8,6.6\""), .month)
        precondition(HistoryService.url(for: .today, pair: .usd).absoluteString.contains("getMinKline"))
        precondition(HistoryService.url(for: .month, pair: .usd).absoluteString.contains("getDayKLine"))
        precondition(HistoryService.url(for: .today, pair: .usd).absoluteString.contains("fx_susdcny"))
        precondition(HistoryService.url(for: .today, pair: .jpy).absoluteString.contains("fx_sjpycny"))
        precondition(HistoryService.url(for: .month, pair: .eur).absoluteString.contains("fx_seurcny"))

        // TrendStats computation for USD (1x) and JPY (100x)
        let usdStats = TrendStats.compute(from: three, pair: .usd)
        precondition(usdStats != nil)
        precondition(abs((usdStats?.high ?? 0) - 6.71) < 1e-9)
        precondition(abs((usdStats?.low ?? 0) - 6.69) < 1e-9)
        precondition(abs((usdStats?.delta ?? 0) - (-0.02)) < 1e-9)
        let jpyPoints = [
            HistoryPoint(time: now.addingTimeInterval(-3600), rate: 0.0410),
            HistoryPoint(time: now, rate: 0.0415)
        ]
        let jpyStats = TrendStats.compute(from: jpyPoints, pair: .jpy)
        precondition(abs((jpyStats?.high ?? 0) - 4.15) < 1e-9)
        precondition(abs((jpyStats?.low ?? 0) - 4.10) < 1e-9)
        precondition(abs((jpyStats?.delta ?? 0) - 0.05) < 1e-9)
        precondition(TrendStats.compute(from: [], pair: .usd) == nil)

        print("PASS: history date ranges, Beijing timezone, close-field mapping, multi-currency URLs, TrendStats, invalid payloads")
        if CommandLine.arguments.contains("--live") {
            for pair in [CurrencyPair.usd, CurrencyPair.jpy, CurrencyPair.eur] {
                for period in HistoryPeriod.allCases {
                    let points = try await HistoryService.fetch(period, pair: pair)
                    guard let first = points.first, let last = points.last else { fatalError("Live range unexpectedly empty: \(pair) \(period)") }
                    print("PASS: live \(pair.code) \(period.title), \(points.count) points; \(first.time.ISO8601Format()) → \(last.time.ISO8601Format()), last = \(pair.formatDisplayRate(last.rate))")
                }
            }
        }
    }
}
