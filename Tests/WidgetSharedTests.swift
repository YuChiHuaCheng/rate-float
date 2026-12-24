import Foundation

@main struct WidgetSharedTests {
    static func main() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("currency-widget-shared-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let empty = WidgetSharedStore.load(baseDirectory: tempDir)
        precondition(empty.selectedPair == .usd && empty.quotes.isEmpty && empty.targetReachedPairs.isEmpty)

        let now = Date(timeIntervalSince1970: 1792100000)
        let state = WidgetSharedState(
            selectedPair: .jpy,
            quotes: [
                CurrencyPair.jpy.rawValue: Quote(rate: 0.041245, previousClose: 0.0414, time: now),
                CurrencyPair.usd.rawValue: Quote(rate: 6.6786, previousClose: 6.7040, time: now)
            ],
            targetReachedPairs: [CurrencyPair.jpy.rawValue],
            updatedAt: now
        )
        WidgetSharedStore.save(state, baseDirectory: tempDir)

        let loaded = WidgetSharedStore.load(baseDirectory: tempDir)
        precondition(loaded.selectedPair == .jpy)
        precondition(loaded.quotes.count == 2)
        precondition(abs((loaded.quotes["JPY"]?.rate ?? 0) - 0.041245) < 1e-9)
        precondition(loaded.targetReachedPairs == ["JPY"])
        print("PASS: WidgetSharedStore round-trip persistence, empty fallback, multi-currency quote snapshot")
    }
}
