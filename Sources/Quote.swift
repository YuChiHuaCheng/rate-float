import Foundation
import CoreFoundation

enum CurrencyPair: String, CaseIterable, Codable, Identifiable {
    case usd = "USD"
    case hkd = "HKD"
    case eur = "EUR"
    case gbp = "GBP"
    case jpy = "JPY"
    case aud = "AUD"
    case cad = "CAD"
    case sgd = "SGD"
    case krw = "KRW"

    var id: String { rawValue }
    var code: String { rawValue }

    var chineseName: String {
        switch self {
        case .usd: return "美元"
        case .hkd: return "港元"
        case .eur: return "欧元"
        case .gbp: return "英镑"
        case .jpy: return "日元"
        case .aud: return "澳元"
        case .cad: return "加元"
        case .sgd: return "新加坡元"
        case .krw: return "韩元"
        }
    }

    var shortSymbol: String {
        switch self {
        case .usd: return "$"
        case .hkd: return "HK$"
        case .eur: return "€"
        case .gbp: return "£"
        case .jpy: return "JP¥"
        case .aud: return "A$"
        case .cad: return "C$"
        case .sgd: return "S$"
        case .krw: return "₩"
        }
    }

    /// Number of foreign currency units used for headline rate, chart axis and target alerts.
    /// JPY and KRW follow the Chinese banking/FX convention of quoting per 100 units.
    var referenceUnits: Int {
        switch self {
        case .jpy, .krw: return 100
        default: return 1
        }
    }

    var defaultConvertAmount: String {
        switch self {
        case .jpy: return "10000"
        case .krw: return "10000"
        default: return "100"
        }
    }

    var sinaSymbol: String { "fx_s\(rawValue.lowercased())cny" }

    var expectedSinaName: String {
        switch self {
        case .usd: return "在岸人民币"
        case .hkd: return "港元兑人民币"
        case .eur: return "欧元兑人民币即期汇率"
        case .gbp: return "英镑兑人民币"
        case .jpy: return "日元兑人民币"
        case .aud: return "澳元兑人民币"
        case .cad: return "加元兑人民币"
        case .sgd: return "新加坡元兑人民币"
        case .krw: return "韩元兑人民币"
        }
    }

    var quoteSubtitle: String {
        switch self {
        case .usd: return "1 美元 · 在岸人民币"
        case .eur: return "1 欧元 · 即期汇率"
        default: return "\(referenceUnits) \(chineseName) · 参考行情"
        }
    }

    var unitDescription: String { "\(referenceUnits) \(chineseName)" }

    var cacheKey: String { "lastQuote.sina.\(rawValue.lowercased())cny.v1" }

    var targetAlertKey: String { "targetAlert.\(rawValue.lowercased())cny.v1" }

    var sourceURL: URL {
        URL(string: "https://finance.sina.com.cn/money/forex/hq/\(rawValue)CNY.shtml")!
    }

    func displayRate(_ unitRate: Double) -> Double {
        unitRate * Double(referenceUnits)
    }

    func formatDisplayRate(_ unitRate: Double) -> String {
        String(format: "%.4f", displayRate(unitRate))
    }
}

struct Quote: Codable {
    /// Rate for 1 unit of foreign currency in CNY (e.g. 1 USD = 6.6786 CNY, 1 JPY = 0.041245 CNY).
    let rate: Double
    let previousClose: Double?
    let time: Date

    var changePercent: Double? {
        guard let previousClose, previousClose > 0 else { return nil }
        return (rate / previousClose - 1) * 100
    }

    func isStale(at now: Date = Date()) -> Bool {
        now.timeIntervalSince(time) > 15 * 60
    }

    func validate(at now: Date = Date()) throws {
        guard rate.isFinite, rate > 0,
              time.timeIntervalSince1970 > 0,
              time <= now.addingTimeInterval(300),
              previousClose == nil || (previousClose!.isFinite && previousClose! > 0)
        else { throw QuoteError.invalidData }
    }
}

enum QuoteError: Error, LocalizedError {
    case invalidData, http(Int), olderQuote
    var errorDescription: String? {
        switch self {
        case .invalidData: return "数据源没有返回有效的汇率报价"
        case .http(let code): return "行情接口返回 HTTP \(code)"
        case .olderQuote: return "数据源返回了更早的报价"
        }
    }
}

// Mirrors the latest-price field used by Sina's FX quote pages (d[8]).
// This endpoint is a JavaScript assignment; parse it as data, never execute it.
func parseQuote(_ data: Data, pair: CurrencyPair = .usd, now: Date = Date()) throws -> Quote {
    let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    guard let text = String(data: data, encoding: encoding) else { throw QuoteError.invalidData }
    let escapedSymbol = NSRegularExpression.escapedPattern(for: pair.sinaSymbol)
    let expression = try NSRegularExpression(pattern: #"\A\s*var\s+hq_str_\#(escapedSymbol)\s*=\s*"([^"\r\n]*)";\s*\z"#)
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    guard let match = expression.firstMatch(in: text, range: range),
          let payloadRange = Range(match.range(at: 1), in: text) else { throw QuoteError.invalidData }
    let fields = text[payloadRange].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
    guard fields.count == 18, fields[9] == pair.expectedSinaName,
          let rate = Double(fields[8]), let close = Double(fields[3]), close.isFinite, close >= 0
    else { throw QuoteError.invalidData }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    formatter.isLenient = false
    let timestamp = "\(fields[17]) \(fields[0])"
    guard let time = formatter.date(from: timestamp), formatter.string(from: time) == timestamp
    else { throw QuoteError.invalidData }
    let quote = Quote(rate: rate, previousClose: close > 0 ? close : nil, time: time)
    try quote.validate(at: now)
    return quote
}

func parseBatchQuotes(_ data: Data, pairs: [CurrencyPair], now: Date = Date()) -> [CurrencyPair: Quote] {
    let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    guard let text = String(data: data, encoding: encoding) else { return [:] }
    let lines = text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
    var parsed: [CurrencyPair: Quote] = [:]
    for line in lines where !line.isEmpty {
        guard let lineData = line.data(using: encoding) else { continue }
        for pair in pairs where parsed[pair] == nil {
            if let quote = try? parseQuote(lineData, pair: pair, now: now) {
                parsed[pair] = quote
                break
            }
        }
    }
    return parsed
}

func acceptQuote(_ candidate: Quote, replacing previous: Quote?) throws -> Quote {
    guard previous == nil || candidate.time >= previous!.time else { throw QuoteError.olderQuote }
    return candidate
}

enum QuoteService {
    // Legacy USD cacheKey/sourceURL preserved for compatibility.
    static let cacheKey = CurrencyPair.usd.cacheKey
    static let sourceURL = CurrencyPair.usd.sourceURL

    static func fetch(pair: CurrencyPair = .usd) async throws -> Quote {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let nonce = Int(Date().timeIntervalSince1970 * 1000)
        let url = URL(string: "https://hq.sinajs.cn/?rn=\(nonce)&list=\(pair.sinaSymbol)")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Mozilla/5.0 Currency-Widget/1.4", forHTTPHeaderField: "User-Agent")
        request.setValue(pair.sourceURL.absoluteString, forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw QuoteError.invalidData }
        guard http.statusCode == 200 else { throw QuoteError.http(http.statusCode) }
        return try parseQuote(data, pair: pair)
    }

    static func fetchBatch(pairs: [CurrencyPair] = CurrencyPair.allCases) async throws -> [CurrencyPair: Quote] {
        guard !pairs.isEmpty else { return [:] }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let nonce = Int(Date().timeIntervalSince1970 * 1000)
        let list = pairs.map(\.sinaSymbol).joined(separator: ",")
        let url = URL(string: "https://hq.sinajs.cn/?rn=\(nonce)&list=\(list)")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Mozilla/5.0 Currency-Widget/1.5", forHTTPHeaderField: "User-Agent")
        request.setValue(CurrencyPair.usd.sourceURL.absoluteString, forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw QuoteError.invalidData }
        guard http.statusCode == 200 else { throw QuoteError.http(http.statusCode) }
        let quotes = parseBatchQuotes(data, pairs: pairs)
        guard !quotes.isEmpty else { throw QuoteError.invalidData }
        return quotes
    }
}
