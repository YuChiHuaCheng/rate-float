import Foundation
import CoreFoundation

@main struct QuoteTests {
    static func main() async throws {
        // Frozen provider snapshot; numbers in unrelated fields intentionally differ.
        let now = Date(timeIntervalSince1970: 1791626400)
        let valid = "var hq_str_fx_susdcny=\"03:00:01,6.6925000000,6.6929000000,6.6929000000,90.0000000000,6.7000000000,6.7002000000,6.6912000000,6.6929000000,在岸人民币,0.0000,0.0000,0.0090,此行情由新浪财经计算得出,0.0000,0.0000,,2026-10-10\";"
        let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        func data(_ text: String) -> Data { text.data(using: encoding)! }
        let quote = try parseQuote(data(valid), pair: .usd, now: now)
        precondition(quote.rate == 6.6929)
        precondition(String(format: "%.2f", quote.rate) == "6.69")
        precondition(quote.previousClose == 6.6929)
        precondition(quote.time.ISO8601Format() == "2026-10-09T19:00:01Z")
        precondition(!quote.isStale(at: quote.time.addingTimeInterval(900)))
        precondition(quote.isStale(at: quote.time.addingTimeInterval(901)))
        let fields = valid.components(separatedBy: ",")
        func replaceField(_ index: Int, _ value: String) -> Data {
            var changed = fields; changed[index] = value
            return data(changed.joined(separator: ","))
        }
        // Freeze latest-price selection separately from bid, ask, previous close and opening price.
        let distinguish = try parseQuote(replaceField(8, "6.7123"), pair: .usd, now: now)
        precondition(distinguish.rate == 6.7123 && distinguish.previousClose == 6.6929)
        func rejected(_ data: Data, pair: CurrencyPair = .usd) {
            do { _ = try parseQuote(data, pair: pair, now: now); fatalError("Invalid quote accepted for \(pair)") } catch {}
        }
        rejected(data(valid.replacingOccurrences(of: "fx_susdcny", with: "fx_susdcnh")))
        rejected(replaceField(9, "离岸人民币"))
        rejected(data(valid), pair: .eur) // Cross-currency payload must be rejected.
        rejected(replaceField(8, "0")); rejected(replaceField(8, "NaN"))
        rejected(replaceField(8, "")); rejected(replaceField(8, "not-a-price"))
        rejected(replaceField(3, "-1")); rejected(replaceField(3, "Infinity"))
        rejected(data(valid.replacingOccurrences(of: "2026-10-10", with: "2026-13-40")))
        rejected(data(valid.replacingOccurrences(of: "2026-10-10", with: "2026-10-11")))
        rejected(data(valid.replacingOccurrences(of: "03:00:01", with: "29:00:01")))
        rejected(data("var hq_str_fx_susdcny=\"\";"))
        rejected(data(valid + " alert('not executed');"))
        rejected(data("<html>rate limited</html>"))

        // Multi-currency snapshots (JPY per-100 display scaling, EUR spot, HKD)
        let jpySample = "var hq_str_fx_sjpycny=\"03:00:01,0.0412,0.0412,0.0414,2.2,0.0414,0.0415,0.0411,0.041245,日元兑人民币,-0.45,-0.0002,0.0002,此行情由新浪财经计算得出,0.0000,0.0000,,2026-10-10\";"
        let jpyQuote = try parseQuote(data(jpySample), pair: .jpy, now: now)
        precondition(abs(jpyQuote.rate - 0.041245) < 1e-9)
        precondition(CurrencyPair.jpy.formatDisplayRate(jpyQuote.rate) == "4.1245")
        rejected(data(jpySample), pair: .usd)

        let eurSample = "var hq_str_fx_seurcny=\"03:00:01,7.1352,7.1376,7.1558,510,7.1538,7.1786,7.1276,7.1352,欧元兑人民币即期汇率,-0.29,-0.0206,0.0071,,8.3996,7.1303,,2026-10-10\";"
        let eurQuote = try parseQuote(data(eurSample), pair: .eur, now: now)
        precondition(abs(eurQuote.rate - 7.1352) < 1e-9)
        precondition(CurrencyPair.eur.formatDisplayRate(eurQuote.rate) == "7.1352")

        // Ensure every currency pair has a unique cache key and target alert key.
        precondition(Set(CurrencyPair.allCases.map(\.cacheKey)).count == CurrencyPair.allCases.count)
        precondition(Set(CurrencyPair.allCases.map(\.targetAlertKey)).count == CurrencyPair.allCases.count)
        precondition(QuoteService.cacheKey == "lastQuote.sina.usdcny.v1")

        _ = try acceptQuote(quote, replacing: quote)
        do {
            _ = try acceptQuote(Quote(rate: 6.7, previousClose: nil, time: quote.time.addingTimeInterval(-1)), replacing: quote)
            fatalError("Older quote overwrote current quote")
        } catch {}
        let roundTrip = try JSONDecoder().decode(Quote.self, from: JSONEncoder().encode(quote))
        precondition(roundTrip.rate == quote.rate && roundTrip.time == quote.time)

        // Batch quote parsing (multi-line Sina payload with mixed valid & invalid lines)
        let batchPayload = data([valid, jpySample, eurSample, "var hq_str_fx_susdcnh=\"invalid\";"].joined(separator: "\n"))
        let batch = parseBatchQuotes(batchPayload, pairs: [.usd, .jpy, .eur, .gbp], now: now)
        precondition(batch.count == 3)
        precondition(batch[.usd]?.rate == 6.6929)
        precondition(abs((batch[.jpy]?.rate ?? 0) - 0.041245) < 1e-9)
        precondition(abs((batch[.eur]?.rate ?? 0) - 7.1352) < 1e-9)
        precondition(batch[.gbp] == nil)

        print("PASS: multi-currency Sina parsing, batch parsing, identity guards, 100-unit scaling, cache isolation, time regression")

        if CommandLine.arguments.contains("--live") {
            let liveBatch = try await QuoteService.fetchBatch(pairs: CurrencyPair.allCases)
            precondition(liveBatch.count == CurrencyPair.allCases.count, "Expected all 9 live currencies in batch, got \(liveBatch.count)")
            for pair in CurrencyPair.allCases {
                let live = liveBatch[pair]!
                print("PASS: live batch Sina \(pair.code)/CNY (\(pair.unitDescription)) = \(pair.formatDisplayRate(live.rate)); quote time = \(live.time.ISO8601Format())")
            }
        }
    }
}
