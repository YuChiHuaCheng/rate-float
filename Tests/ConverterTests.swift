import Foundation

@main struct ConverterTests {
    @MainActor static func main() {
        precondition(CurrencyConverter.parseAmount("100") == 100)
        precondition(CurrencyConverter.parseAmount(" 1,234.56 ") == 1234.56)
        precondition(CurrencyConverter.parseAmount("0") == 0)
        precondition(CurrencyConverter.parseAmount(".5") == 0.5)
        precondition(CurrencyConverter.parseAmount("10.") == 10)
        for invalid in ["", "   ", "-10", "abc", "12.34.56", "1e3", "nan", "inf"] {
            precondition(CurrencyConverter.parseAmount(invalid) == nil, "Accepted invalid amount: \(invalid)")
        }

        // USD <-> CNY math
        let model = ConverterModel(defaultForeignAmount: "100")
        model.updateRate(6.6786)
        precondition(model.foreignText == "100")
        precondition(model.cnyText == "667.86")
        precondition(model.activeSide == .foreign && model.outputText == "667.86")

        // Edit CNY -> updates USD without touching user's raw CNY string
        model.setCNYText("1000.")
        precondition(model.cnyText == "1000.")
        precondition(model.activeSide == .cny)
        precondition(model.foreignText == "149.73")
        precondition(model.outputText == "149.73")

        // Rate refresh updates passive side while preserving active input
        model.updateRate(7.0)
        precondition(model.cnyText == "1000.")
        precondition(model.foreignText == "142.86")

        // Empty input clears passive side cleanly
        model.setForeignText("")
        precondition(model.cnyText == "")

        // Missing rate clears passive side without wiping active input
        model.setForeignText("250")
        model.updateRate(nil)
        precondition(model.foreignText == "250" && model.cnyText == "")

        // JPY conversion uses raw per-1-unit rate (10000 JPY * 0.041245 = 412.45 CNY)
        model.resetDefault(for: .jpy)
        model.updateRate(0.041245)
        precondition(model.foreignText == "10000")
        precondition(model.cnyText == "412.45")

        print("PASS: bidirectional conversion, input validation, active-side preservation, live rate update, JPY scaling")
    }
}
