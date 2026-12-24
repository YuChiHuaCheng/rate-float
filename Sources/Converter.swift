import Foundation
import Combine

enum ConversionSide: String, Equatable {
    case foreign
    case cny
}

enum CurrencyConverter {
    static func parseAmount(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
        guard !trimmed.isEmpty,
              trimmed.range(of: #"^(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)$"#, options: .regularExpression) != nil,
              let value = Double(trimmed), value.isFinite, value >= 0 else { return nil }
        return value
    }

    static func foreignToCNY(amount: Double, unitRate: Double) -> Double? {
        guard amount.isFinite, amount >= 0, unitRate.isFinite, unitRate > 0 else { return nil }
        let result = amount * unitRate
        return result.isFinite ? result : nil
    }

    static func cnyToForeign(amount: Double, unitRate: Double) -> Double? {
        guard amount.isFinite, amount >= 0, unitRate.isFinite, unitRate > 0 else { return nil }
        let result = amount / unitRate
        return result.isFinite ? result : nil
    }

    static func formatAmount(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return "" }
        let rounded = (value * 100).rounded() / 100
        return String(format: "%.2f", rounded == 0 ? 0 : rounded)
    }
}

@MainActor
final class ConverterModel: ObservableObject {
    @Published var foreignText: String
    @Published var cnyText: String = ""
    @Published private(set) var activeSide: ConversionSide = .foreign
    @Published var copied = false
    private var unitRate: Double?
    private var copyResetTask: Task<Void, Never>?

    init(defaultForeignAmount: String = "100") {
        self.foreignText = defaultForeignAmount
    }

    func markCopied() {
        copyResetTask?.cancel()
        copied = true
        copyResetTask = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            copied = false
        }
    }

    var outputText: String {
        activeSide == .foreign ? cnyText : foreignText
    }

    func updateRate(_ newRate: Double?) {
        unitRate = newRate
        recalculate()
    }

    func setForeignText(_ text: String) {
        activeSide = .foreign
        foreignText = text
        recalculate()
    }

    func setCNYText(_ text: String) {
        activeSide = .cny
        cnyText = text
        recalculate()
    }

    func resetDefault(for pair: CurrencyPair) {
        activeSide = .foreign
        foreignText = pair.defaultConvertAmount
        recalculate()
    }

    private func recalculate() {
        guard let rate = unitRate, rate.isFinite, rate > 0 else {
            if activeSide == .foreign { cnyText = "" } else { foreignText = "" }
            return
        }
        switch activeSide {
        case .foreign:
            if let amount = CurrencyConverter.parseAmount(foreignText),
               let converted = CurrencyConverter.foreignToCNY(amount: amount, unitRate: rate) {
                cnyText = CurrencyConverter.formatAmount(converted)
            } else {
                cnyText = ""
            }
        case .cny:
            if let amount = CurrencyConverter.parseAmount(cnyText),
               let converted = CurrencyConverter.cnyToForeign(amount: amount, unitRate: rate) {
                foreignText = CurrencyConverter.formatAmount(converted)
            } else {
                foreignText = ""
            }
        }
    }
}
