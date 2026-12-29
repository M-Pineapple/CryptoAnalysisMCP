// WatchlistScannerTests.swift
//
// Coverage for Issue #25 (`scan_watchlist`):
//   * Input validation, 20-symbol cap, trimming, and order-preserving deduplication
//   * Multi-symbol summary values (price, 24h change, RSI, trend, nearest S/R, providers)
//   * Bounded sliding-window concurrency verification (both upper bound and parallelism)
//   * Per-symbol inline error and partial-result handling without failing the batch
//   * Compact payload verification against 10 individual `get_full_analysis` calls
//   * Markdown table formatting and sanitization edge cases

import Testing
import Foundation
@testable import CryptoAnalysisMCP

// MARK: - Mock Data Provider

private actor WatchlistMockProvider: DataProvider {
    enum Behavior: Sendable {
        case success(price: PriceData, candles: [CandleData], delayNs: UInt64 = 0)
        case priceOnly(price: PriceData, historicalError: CryptoAnalysisError)
        case historicalOnly(priceError: CryptoAnalysisError, candles: [CandleData])
        case failure(priceError: CryptoAnalysisError, historicalError: CryptoAnalysisError)
    }

    let name: String
    private let behaviors: [String: Behavior]
    private var inFlight = 0
    private(set) var maxInFlight = 0
    private(set) var priceCalls: [String] = []
    private(set) var historicalCalls: [String] = []

    var providerName: String { name }

    init(name: String = "MockPrimary", behaviors: [String: Behavior]) {
        self.name = name
        self.behaviors = behaviors
    }

    func getCurrentPrice(symbol: String) async throws -> PriceData {
        let key = symbol.uppercased()
        priceCalls.append(key)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        defer { inFlight -= 1 }

        guard let behavior = behaviors[key] else {
            throw CryptoAnalysisError.invalidSymbol(key)
        }

        switch behavior {
        case .success(let price, _, let delayNs):
            if delayNs > 0 {
                try? await Task.sleep(nanoseconds: delayNs)
            }
            return price
        case .priceOnly(let price, _):
            return price
        case .historicalOnly(let priceError, _):
            throw priceError
        case .failure(let priceError, _):
            throw priceError
        }
    }

    func getHistoricalData(symbol: String, timeframe: Timeframe, periods: Int) async throws -> [CandleData] {
        let key = symbol.uppercased()
        historicalCalls.append(key)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        defer { inFlight -= 1 }

        guard let behavior = behaviors[key] else {
            throw CryptoAnalysisError.invalidSymbol(key)
        }

        switch behavior {
        case .success(_, let candles, let delayNs):
            if delayNs > 0 {
                try? await Task.sleep(nanoseconds: delayNs)
            }
            return candles
        case .priceOnly(_, let historicalError):
            throw historicalError
        case .historicalOnly(_, let candles):
            return candles
        case .failure(_, let historicalError):
            throw historicalError
        }
    }
}

// MARK: - Fixtures

private enum WatchlistFixtures {
    static let baseDate = Date(timeIntervalSince1970: 1_704_067_200)

    static func makePrice(symbol: String, price: Double, changePercent24h: Double) -> PriceData {
        PriceData(
            symbol: symbol,
            price: price,
            change24h: price * (changePercent24h / 100.0),
            changePercent24h: changePercent24h,
            volume24h: 1_000_000.0,
            marketCap: 10_000_000_000.0,
            timestamp: baseDate,
            rank: 1,
            percentChange15m: nil,
            percentChange30m: nil,
            percentChange1h: nil,
            percentChange6h: nil,
            percentChange12h: nil,
            percentChange7d: nil,
            percentChange30d: nil,
            percentChange1y: nil,
            athPrice: nil,
            athDate: nil
        )
    }

    /// Generates an oscillating trending series so RSI, EMA(20/50), MACD, and
    /// SupportResistanceAnalyzer all produce realistic, non-trivial outputs.
    static func makeCandles(
        startPrice: Double,
        driftPerBar: Double,
        amplitude: Double,
        count: Int = 100
    ) -> [CandleData] {
        (0..<count).map { i in
            let wave = sin(Double(i) * 0.6) * amplitude
            let close = max(0.0001, startPrice + Double(i) * driftPerBar + wave)
            let open = max(0.0001, close - driftPerBar * 0.5)
            let high = max(open, close) + amplitude * 0.4
            let low = max(0.00005, min(open, close) - amplitude * 0.4)
            return CandleData(
                timestamp: baseDate.addingTimeInterval(Double(i) * 86_400),
                open: open,
                high: high,
                low: low,
                close: close,
                volume: 5_000.0 + Double(i % 7) * 250.0
            )
        }
    }
}

// MARK: - Suite

@Suite("Watchlist Scanner")
struct WatchlistScannerTests {

    // MARK: - Input Validation

    @Test("Rejects missing, wrong-type, empty, and >20-symbol inputs")
    func validatesSymbolInputs() {
        #expect(WatchlistScanner.parseSymbols(from: [:]) == .failure(.missingSymbols))
        #expect(WatchlistScanner.parseSymbols(from: ["symbols": "BTC"]) == .failure(.invalidSymbolsType))
        #expect(WatchlistScanner.parseSymbols(from: ["symbols": ["BTC", 42] as [Any]]) == .failure(.invalidSymbolsType))
        #expect(WatchlistScanner.parseSymbols(from: ["symbols": [] as [String]]) == .failure(.emptySymbols))
        #expect(WatchlistScanner.parseSymbols(from: ["symbols": ["  ", "\n"]]) == .failure(.emptySymbols))

        let tooMany = (1...21).map { "COIN\($0)" }
        #expect(
            WatchlistScanner.parseSymbols(from: ["symbols": tooMany])
                == .failure(.tooManySymbols(received: 21, max: 20))
        )

        // Cap applies before deduplication so huge duplicate arrays are still rejected.
        let duplicatedOverflow = Array(repeating: "BTC", count: 21)
        #expect(
            WatchlistScanner.parseSymbols(from: ["symbols": duplicatedOverflow])
                == .failure(.tooManySymbols(received: 21, max: 20))
        )
    }

    @Test("Normalises, deduplicates, and preserves first-seen order up to 20 symbols")
    func normalisesAndDeduplicatesSymbols() {
        let parsed = WatchlistScanner.parseSymbols(from: [
            "symbols": [" eth ", "BTC", "btc", "", "SOL", "Eth", "  ADA\n"]
        ])
        #expect(parsed == .success(["ETH", "BTC", "SOL", "ADA"]))

        let exactlyTwenty = (1...20).map { "c\($0)" }
        let parsedTwenty = WatchlistScanner.parseSymbols(from: ["symbols": exactlyTwenty])
        #expect(parsedTwenty == .success((1...20).map { "C\($0)" }))
    }

    @Test("Handler returns error payload (isError: true) on invalid arguments")
    func handlerSurfacesValidationErrors() async {
        let handler = CryptoAnalysisHandler(providers: [WatchlistMockProvider(behaviors: [:])])

        let missing = await handler.scanWatchlist(arguments: [:])
        #expect(MCPSDKBridge.encodeToolResult(missing).isError == true)
        #expect(missing["error"] as? String == "Symbols array is required")

        let overflow = await handler.scanWatchlist(arguments: [
            "symbols": (1...21).map { "SYM\($0)" }
        ])
        #expect(MCPSDKBridge.encodeToolResult(overflow).isError == true)
        #expect((overflow["error"] as? String)?.contains("20") == true)
    }

    // MARK: - Multi-Symbol Summary & Ordering

    @Test("Returns compact structured rows and Markdown table in caller order")
    func scansMultipleSymbolsPreservingOrder() async throws {
        let btcCandles = WatchlistFixtures.makeCandles(startPrice: 40_000, driftPerBar: 250, amplitude: 80)
        // Accelerating selloff so both EMA(20 < 50) and MACD histogram (< 0) align bearish.
        let ethCandles: [CandleData] = (0..<100).map { i in
            let close = max(100.0, 4_000.0 - Double(i) * 8.0 - Double(i * i) * 0.2)
            let open = close + 6.0
            return CandleData(
                timestamp: WatchlistFixtures.baseDate.addingTimeInterval(Double(i) * 86_400),
                open: open,
                high: open + 10.0,
                low: close - 10.0,
                close: close,
                volume: 5_000.0
            )
        }
        let solCandles = WatchlistFixtures.makeCandles(startPrice: 150, driftPerBar: 0, amplitude: 2)

        // Deliberately give BTC the slowest delay so out-of-order completion still preserves [BTC, ETH, SOL].
        let mock = WatchlistMockProvider(name: "CoinPaprika", behaviors: [
            "BTC": .success(
                price: WatchlistFixtures.makePrice(symbol: "BTC", price: btcCandles.last!.close, changePercent24h: 3.25),
                candles: btcCandles,
                delayNs: 40_000_000
            ),
            "ETH": .success(
                price: WatchlistFixtures.makePrice(symbol: "ETH", price: ethCandles.last!.close, changePercent24h: -2.10),
                candles: ethCandles,
                delayNs: 5_000_000
            ),
            "SOL": .success(
                price: WatchlistFixtures.makePrice(symbol: "SOL", price: solCandles.last!.close, changePercent24h: 0.0),
                candles: solCandles,
                delayNs: 1_000_000
            )
        ])

        let handler = CryptoAnalysisHandler(providers: [mock], watchlistMaxConcurrency: 3)
        let result = await handler.scanWatchlist(arguments: [
            "symbols": ["btc", "ETH", "sol", "BTC"],
            "timeframe": "4h"
        ])

        let encoded = MCPSDKBridge.encodeToolResult(result)
        #expect(encoded.isError == false)
        #expect(result["timeframe"] as? String == "4h")
        #expect(result["requested_count"] as? Int == 3)
        #expect(result["succeeded_count"] as? Int == 3)
        #expect(result["partial_count"] as? Int == 0)
        #expect(result["failed_count"] as? Int == 0)
        #expect(result["data_providers"] as? [String] == ["CoinPaprika"])

        let rows = try #require(result["rows"] as? [[String: Any]])
        try #require(rows.count == 3)
        #expect(rows.map { $0["symbol"] as? String } == ["BTC", "ETH", "SOL"])

        let btcRow = rows[0]
        #expect(btcRow["status"] as? String == "ok")
        #expect(btcRow["trend"] as? String == "UPTREND")
        #expect(btcRow["rsi_14"] as? Double != nil)
        #expect(btcRow["change_percent_24h"] as? Double == 3.25)
        #expect(btcRow["nearest_support"] as? Double != nil || btcRow["nearest_resistance"] as? Double != nil)
        #expect(btcRow["error"] == nil)

        let ethRow = rows[1]
        #expect(ethRow["status"] as? String == "ok")
        #expect(ethRow["trend"] as? String == "DOWNTREND")

        let table = try #require(result["table"] as? String)
        #expect(table.contains("| Symbol | Price | 24h % | RSI(14) | Trend | Support | Resistance | Status |"))
        #expect(table.contains("| BTC |"))
        #expect(table.contains("| ETH |"))
        #expect(table.contains("| SOL |"))
        #expect(table.contains("UPTREND"))
        #expect(table.contains("DOWNTREND"))
    }

    // MARK: - Inline Error & Partial Failure Isolation

    @Test("Reports invalid symbols and partial fetch failures inline without failing the batch")
    func isolatesPerSymbolFailuresInline() async throws {
        let btcCandles = WatchlistFixtures.makeCandles(startPrice: 50_000, driftPerBar: 100, amplitude: 300)
        let ohlcvOnlyCandles = WatchlistFixtures.makeCandles(startPrice: 20, driftPerBar: 0.2, amplitude: 0.5)

        let mock = WatchlistMockProvider(name: "MockExchange", behaviors: [
            "BTC": .success(
                price: WatchlistFixtures.makePrice(symbol: "BTC", price: btcCandles.last!.close, changePercent24h: 1.5),
                candles: btcCandles
            ),
            "SMALLCAP": .priceOnly(
                price: WatchlistFixtures.makePrice(symbol: "SMALLCAP", price: 0.2134, changePercent24h: -4.2),
                historicalError: .networkError("OHLCV not listed | try paid plan\nline2")
            ),
            "OHLCVONLY": .historicalOnly(
                priceError: .networkError("Ticker endpoint timeout"),
                candles: ohlcvOnlyCandles
            ),
            "DOWN": .failure(
                priceError: .rateLimitExceeded,
                historicalError: .rateLimitExceeded
            )
            // "BOGUS" intentionally absent -> throws invalidSymbol
        ])

        let handler = CryptoAnalysisHandler(providers: [mock], watchlistMaxConcurrency: 3)
        let result = await handler.scanWatchlist(arguments: [
            "symbols": ["BTC", "BOGUS", "SMALLCAP", "OHLCVONLY", "DOWN"]
        ])

        // Whole batch succeeds despite per-symbol failures.
        let encoded = MCPSDKBridge.encodeToolResult(result)
        #expect(encoded.isError == false)
        #expect(result["requested_count"] as? Int == 5)
        #expect(result["succeeded_count"] as? Int == 1)
        #expect(result["partial_count"] as? Int == 2)
        #expect(result["failed_count"] as? Int == 2)

        let rows = try #require(result["rows"] as? [[String: Any]])
        try #require(rows.count == 5)

        // 1. Healthy
        #expect(rows[0]["symbol"] as? String == "BTC")
        #expect(rows[0]["status"] as? String == "ok")
        #expect(rows[0]["error"] == nil)

        // 2. Invalid symbol: error inline, AND historical fetch short-circuited to save quota.
        #expect(rows[1]["symbol"] as? String == "BOGUS")
        #expect(rows[1]["status"] as? String == "error")
        #expect((rows[1]["error"] as? String)?.contains("BOGUS") == true)
        let historicalCalls = await mock.historicalCalls
        #expect(!historicalCalls.contains("BOGUS"))

        // 3. Partial (price succeeded, historical failed)
        #expect(rows[2]["symbol"] as? String == "SMALLCAP")
        #expect(rows[2]["status"] as? String == "partial")
        #expect(rows[2]["price"] as? Double == 0.2134)
        #expect(rows[2]["rsi_14"] is NSNull)
        #expect((rows[2]["error"] as? String)?.contains("Historical data unavailable") == true)

        // 4. Partial (price failed with transient error, historical succeeded)
        #expect(rows[3]["symbol"] as? String == "OHLCVONLY")
        #expect(rows[3]["status"] as? String == "partial")
        #expect(rows[3]["price"] is NSNull)
        #expect(rows[3]["rsi_14"] as? Double != nil)
        #expect(rows[3]["trend"] as? String == "UPTREND")
        #expect((rows[3]["error"] as? String)?.contains("Price data unavailable") == true)

        // 5. Total transient failure
        #expect(rows[4]["symbol"] as? String == "DOWN")
        #expect(rows[4]["status"] as? String == "error")
        #expect((rows[4]["error"] as? String)?.lowercased().contains("rate limit") == true)

        // Markdown table sanitises embedded `|` and newlines so every row has the same column count.
        let table = try #require(result["table"] as? String)
        let tableLines = table.split(separator: "\n")
        #expect(tableLines.count == 7) // header + separator + 5 rows
        for line in tableLines {
            let pipeCount = line.filter { $0 == "|" }.count
            #expect(pipeCount == 9, "Expected 9 pipes per Markdown row, got \(pipeCount) in: \(line)")
        }
    }

    // MARK: - Bounded Concurrency

    @Test("Enforces bounded task-group concurrency across a 12-symbol watchlist")
    func enforcesBoundedConcurrency() async throws {
        let candles = WatchlistFixtures.makeCandles(startPrice: 100, driftPerBar: 1, amplitude: 2)
        let symbols = (1...12).map { "TOK\($0)" }
        var behaviors: [String: WatchlistMockProvider.Behavior] = [:]
        for sym in symbols {
            behaviors[sym] = .success(
                price: WatchlistFixtures.makePrice(symbol: sym, price: 150, changePercent24h: 1.0),
                candles: candles,
                delayNs: 20_000_000 // 20ms per request so workers genuinely overlap
            )
        }

        let mock = WatchlistMockProvider(name: "SlowMock", behaviors: behaviors)
        let handler = CryptoAnalysisHandler(providers: [mock], watchlistMaxConcurrency: 3)

        let result = await handler.scanWatchlist(arguments: ["symbols": symbols])
        #expect(result["succeeded_count"] as? Int == 12)

        let observedPeak = await mock.maxInFlight
        #expect(observedPeak <= 3, "Expected peak in-flight HTTP calls <= 3, observed \(observedPeak)")
        #expect(observedPeak >= 2, "Expected concurrent execution (>= 2 in-flight), observed \(observedPeak)")
    }

    @Test("Supports mixed provider attribution when primary handles price and fallback handles OHLCV")
    func tracksMixedProviderAttribution() async throws {
        let candles = WatchlistFixtures.makeCandles(startPrice: 60_000, driftPerBar: 100, amplitude: 300)
        let priceOnlyPrimary = WatchlistMockProvider(name: "CoinPaprika", behaviors: [
            "BTC": .priceOnly(
                price: WatchlistFixtures.makePrice(symbol: "BTC", price: 65_000, changePercent24h: 2.5),
                historicalError: .networkError("HTTP 402 Payment Required")
            )
        ])
        let krakenFallback = WatchlistMockProvider(name: "Kraken", behaviors: [
            "BTC": .success(
                price: WatchlistFixtures.makePrice(symbol: "BTC", price: 65_000, changePercent24h: 2.5),
                candles: candles
            )
        ])

        let handler = CryptoAnalysisHandler(providers: [priceOnlyPrimary, krakenFallback])
        let result = await handler.scanWatchlist(arguments: ["symbols": ["BTC"]])

        #expect(result["succeeded_count"] as? Int == 1)
        #expect(result["data_providers"] as? [String] == ["CoinPaprika", "Kraken"])
        let rows = try #require(result["rows"] as? [[String: Any]])
        #expect(rows.first?["price_provider"] as? String == "CoinPaprika")
        #expect(rows.first?["data_provider"] as? String == "Kraken")
    }

    // MARK: - Context / Token Footprint Verification

    @Test("10-symbol scan_watchlist response is dramatically smaller than 10 get_full_analysis calls")
    func watchlistIsCompactComparedToTenFullAnalyses() async throws {
        let symbols = (1...10).map { "COIN\($0)" }
        var behaviors: [String: WatchlistMockProvider.Behavior] = [:]
        for (i, sym) in symbols.enumerated() {
            let base = 50.0 + Double(i) * 25.0
            let candles = WatchlistFixtures.makeCandles(startPrice: base, driftPerBar: 0.5, amplitude: 2.0, count: 100)
            behaviors[sym] = .success(
                price: WatchlistFixtures.makePrice(symbol: sym, price: candles.last!.close, changePercent24h: Double(i) - 4.0),
                candles: candles
            )
        }

        let mock = WatchlistMockProvider(name: "MockFeed", behaviors: behaviors)
        let handler = CryptoAnalysisHandler(providers: [mock], watchlistMaxConcurrency: 3)

        let watchlistPayload = await handler.scanWatchlist(arguments: [
            "symbols": symbols,
            "timeframe": "daily"
        ])
        let watchlistEncoded = MCPSDKBridge.encodeToolResult(watchlistPayload)
        #expect(watchlistEncoded.isError == false)

        var fullAnalysisTotalBytes = 0
        for sym in symbols {
            let fullPayload = await handler.getFullAnalysis(arguments: [
                "symbol": sym,
                "timeframe": "daily"
            ])
            let fullEncoded = MCPSDKBridge.encodeToolResult(fullPayload)
            #expect(fullEncoded.isError == false)
            fullAnalysisTotalBytes += fullEncoded.text.utf8.count
        }

        let watchlistBytes = watchlistEncoded.text.utf8.count
        #expect(watchlistBytes > 0)
        // Issue #25 verification: single compact watchlist response should use a tiny
        // fraction (< 5%) of the context footprint of 10 individual full-analysis calls.
        #expect(
            watchlistBytes * 20 < fullAnalysisTotalBytes,
            "Expected scan_watchlist (\(watchlistBytes) bytes) to be >20x smaller than 10 get_full_analysis calls (\(fullAnalysisTotalBytes) bytes)"
        )
    }

    // MARK: - Formatting Helpers

    @Test("Formats prices and signed percentages across high, low, micro-cap, and zero values")
    func formatsCompactPricesAndPercentages() {
        #expect(WatchlistScanner.formatCompactPrice(65_000.0) == "$65000.00")
        #expect(WatchlistScanner.formatCompactPrice(10.0) == "$10.00")
        #expect(WatchlistScanner.formatCompactPrice(1.2345) == "$1.2345")
        #expect(WatchlistScanner.formatCompactPrice(0.2134) == "$0.2134")
        #expect(WatchlistScanner.formatCompactPrice(0.00001234) == "$0.00001234")
        #expect(WatchlistScanner.formatCompactPrice(0.0) == "$0.00")
        #expect(WatchlistScanner.formatCompactPrice(.nan) == "-")

        #expect(WatchlistScanner.formatSignedPercent(4.0) == "+4.00%")
        #expect(WatchlistScanner.formatSignedPercent(-1.45) == "-1.45%")
        #expect(WatchlistScanner.formatSignedPercent(0.0) == "0.00%")
        #expect(WatchlistScanner.formatSignedPercent(-0.0001) == "0.00%")
        #expect(WatchlistScanner.formatSignedPercent(.infinity) == "-")
    }
}
