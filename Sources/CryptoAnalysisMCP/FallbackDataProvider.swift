import Foundation
import Logging

/// Tries each configured `DataProvider` in order and falls through to the next
/// on error. Exposes both plain `DataProvider` methods and metadata-returning
/// helpers so callers can surface which provider answered.
actor FallbackDataProvider: DataProvider {
    private let providers: [any DataProvider]
    private let logger = Logger(label: "FallbackDataProvider")

    init(_ providers: [any DataProvider]) {
        precondition(!providers.isEmpty, "FallbackDataProvider needs at least one provider")
        self.providers = providers
    }

    var providerName: String { "Fallback" }

    func getCurrentPrice(symbol: String) async throws -> PriceData {
        try await getCurrentPriceWithProvider(symbol: symbol).data
    }

    func getCurrentPriceWithProvider(symbol: String) async throws -> (data: PriceData, provider: String) {
        var lastError: Error = CryptoAnalysisError.invalidSymbol(symbol)
        var failureNotes: [String] = []
        var allInvalidSymbol = true

        for provider in providers {
            let name = await provider.providerName
            do {
                let result = try await provider.getCurrentPrice(symbol: symbol)
                logger.info("price \(symbol) resolved via \(name)")
                return (data: result, provider: name)
            } catch {
                logger.info("\(name) price failed for \(symbol): \(error.localizedDescription)")
                lastError = error
                if case CryptoAnalysisError.invalidSymbol = error {
                    // keep allInvalidSymbol true
                } else {
                    allInvalidSymbol = false
                }
                failureNotes.append("\(name): \(error.localizedDescription)")
                continue
            }
        }

        if providers.count == 1 || allInvalidSymbol {
            throw lastError
        }
        throw CryptoAnalysisError.networkError(
            "All providers failed for \(symbol) (\(failureNotes.joined(separator: "; ")))"
        )
    }

    func getHistoricalData(symbol: String, timeframe: Timeframe, periods: Int) async throws -> [CandleData] {
        try await getHistoricalDataWithProvider(symbol: symbol, timeframe: timeframe, periods: periods).candles
    }

    func getHistoricalDataWithProvider(
        symbol: String,
        timeframe: Timeframe,
        periods: Int
    ) async throws -> (candles: [CandleData], provider: String) {
        var lastError: Error = CryptoAnalysisError.invalidSymbol(symbol)
        var failureNotes: [String] = []
        var allInvalidSymbol = true

        for provider in providers {
            let name = await provider.providerName
            do {
                let candles = try await provider.getHistoricalData(
                    symbol: symbol,
                    timeframe: timeframe,
                    periods: periods
                )
                guard !candles.isEmpty else {
                    throw CryptoAnalysisError.insufficientData("\(name) returned no OHLCV candles for \(symbol)")
                }
                logger.info("historical \(symbol) (\(timeframe.rawValue)) resolved via \(name) (\(candles.count) candles)")
                return (candles: candles, provider: name)
            } catch {
                logger.info("\(name) historical failed for \(symbol): \(error.localizedDescription)")
                lastError = error
                if case CryptoAnalysisError.invalidSymbol = error {
                    // keep allInvalidSymbol true
                } else {
                    allInvalidSymbol = false
                }
                failureNotes.append("\(name): \(error.localizedDescription)")
                continue
            }
        }

        if providers.count == 1 || allInvalidSymbol {
            throw lastError
        }
        throw CryptoAnalysisError.networkError(
            "All providers failed for \(symbol) (\(failureNotes.joined(separator: "; ")))"
        )
    }
}
