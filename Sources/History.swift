import Foundation

enum HistoryPeriod: String, CaseIterable, Identifiable {
    case today, threeDays, month
    var id: String { rawValue }
    var title: String {
        switch self { case .today: return "当日"; case .threeDays: return "近 3 日"; case .month: return "一个月" }
    }
    var sampling: String { self == .month ? "每日收盘价" : "5 分钟收盘价" }
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }
    func start(at now: Date) -> Date {
        let day = Self.calendar.startOfDay(for: now)
        switch self {
        case .today: return day
        case .threeDays: return Self.calendar.date(byAdding: .day, value: -2, to: day)!
        case .month: return Self.calendar.date(byAdding: .month, value: -1, to: day)!
        }
    }
    func end(at now: Date) -> Date {
        Self.calendar.date(byAdding: .day, value: 1, to: Self.calendar.startOfDay(for: now))!
    }
}

struct HistoryPoint: Identifiable, Equatable {
    let time: Date
    let rate: Double
    var id: Date { time }
}

struct TrendStats: Equatable {
    let high: Double
    let low: Double
    let first: Double
    let last: Double

    var delta: Double { last - first }
    var changePercent: Double? {
        guard first > 0 else { return nil }
        return (last / first - 1) * 100
    }

    static func compute(from points: [HistoryPoint], pair: CurrencyPair) -> TrendStats? {
        guard let firstPoint = points.first, let lastPoint = points.last else { return nil }
        let rates = points.map { pair.displayRate($0.rate) }
        guard let low = rates.min(), let high = rates.max() else { return nil }
        return TrendStats(
            high: high,
            low: low,
            first: pair.displayRate(firstPoint.rate),
            last: pair.displayRate(lastPoint.rate)
        )
    }
}

enum HistoryError: Error, LocalizedError {
    case invalidData
    var errorDescription: String? { "历史行情格式异常，请稍后重试" }
}

private struct MinuteBar: Decodable {
    let d: String
    let c: String
}

enum HistoryService {
    static func url(for period: HistoryPeriod, pair: CurrencyPair = .usd) -> URL {
        var parts = URLComponents(string: "https://vip.stock.finance.sina.com.cn/forex/api/jsonp.php/widgetHistory/NewForexService.\(period == .month ? "getDayKLine" : "getMinKline")")!
        parts.queryItems = [URLQueryItem(name: "symbol", value: pair.sinaSymbol)]
        if period != .month {
            parts.queryItems! += [URLQueryItem(name: "scale", value: "5"), URLQueryItem(name: "datalen", value: "1000")]
        }
        parts.queryItems!.append(URLQueryItem(name: "_", value: String(Int(Date().timeIntervalSince1970))))
        return parts.url!
    }

    static func parse(_ data: Data, period: HistoryPeriod, now: Date = Date()) throws -> [HistoryPoint] {
        guard var text = String(data: data, encoding: .utf8) else { throw HistoryError.invalidData }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "/*<script>location.href='//sina.com';</script>*/"
        if text.hasPrefix(prefix) { text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines) }
        guard text.hasPrefix("widgetHistory("), text.hasSuffix(");") || text.hasSuffix(")") else { throw HistoryError.invalidData }
        if text.hasSuffix(";") { text.removeLast() }
        let payload = Data(text.dropFirst("widgetHistory(".count).dropLast().utf8)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = HistoryPeriod.calendar
        formatter.timeZone = HistoryPeriod.calendar.timeZone
        formatter.isLenient = false
        formatter.dateFormat = period == .month ? "yyyy-MM-dd" : "yyyy-MM-dd HH:mm:ss"
        var values: [(String, String)] = []
        if period == .month {
            let raw = try JSONDecoder().decode(String.self, from: payload)
            for row in raw.split(separator: "|", omittingEmptySubsequences: true) {
                let fields = row.split(separator: ",", omittingEmptySubsequences: false)
                guard fields.count >= 5 else { throw HistoryError.invalidData }
                values.append((String(fields[0]), String(fields[4])))
            }
        } else {
            values = try JSONDecoder().decode([MinuteBar].self, from: payload).map { ($0.d, $0.c) }
        }
        let start = period.start(at: now), end = period.end(at: now)
        var result: [Date: Double] = [:]
        for (stamp, rawRate) in values {
            guard let date = formatter.date(from: stamp), formatter.string(from: date) == stamp,
                  let rate = Double(rawRate), rate.isFinite, rate > 0 else { throw HistoryError.invalidData }
            // d is the provider's bar label in Beijing time, not the request timestamp.
            guard date >= start, date < end, date <= now else { continue }
            // Conflicting duplicates indicate an ambiguous payload; never arbitrarily pick a price.
            if let old = result[date], old != rate { throw HistoryError.invalidData }
            result[date] = rate
        }
        return result.map { HistoryPoint(time: $0.key, rate: $0.value) }.sorted { $0.time < $1.time }
    }

    static func fetch(_ period: HistoryPeriod, pair: CurrencyPair = .usd, now: Date = Date()) async throws -> [HistoryPoint] {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url(for: period, pair: pair), cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(pair.sourceURL.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 Currency-Widget/1.4", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
            throw QuoteError.http((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return try parse(data, period: period, now: now)
    }
}
