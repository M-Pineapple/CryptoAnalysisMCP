// ExchangeFallbackTests.swift
//
// Mock-transport unit tests for issue #24:
//   * Kraken pair normalisation, interval mapping, UTC monthly aggregation,
//     OHLC/Ticker parsing, and API/HTTP error mapping.
//   * CoinPaprika injectable URLSession, accurate HTTP 402 messaging, and
//     HTTP 429 rate-limit handling.
//   * FallbackDataProvider ordering (CoinPaprika -> DexPaprika -> Kraken)
//     when primary returns HTTP 402 or 429, plus error aggregation.
//   * CryptoAnalysisHandler provider attribution metadata (`data_provider`,
//     `price_provider`, `data_providers`) across analysis tools.

import Testing
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CryptoAnalysisMCP

// MARK: - Isolated URLProtocol Mock

/// Private URLProtocol used strictly via `URLSessionConfiguration.ephemeral`
/// (`protocolClasses`), never registered globally, so it cannot interfere
/// with `AuthPathTests` or `URLSession.shared`.
private final class ExchangeMockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (Int, Data))?
    private nonisolated(unsafe) static var captured: [URLRequest] = []

    static func configure(_ newHandler: @escaping @Sendable (URLRequest) throws -> (Int, Data)) {
        lock.lock()
        defer { lock.unlock() }
        captured = []
        handler = newHandler
    }

    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        captured = []
        handler = nil
    }

    static func capturedRequests() -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return captured
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ExchangeMockURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let activeHandler: (@Sendable (URLRequest) throws -> (Int, Data))?
        Self.lock.lock()
        Self.captured.append(request)
        activeHandler = Self.handler
        Self.lock.unlock()

        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        guard let activeHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotLoadFromNetwork))
            return
        }

        do {
            let (statusCode, body) = try activeHandler(request)
            let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

// MARK: - Stub DataProvider for Ordering & Handler Tests

private actor StubProvider: DataProvider {
    let providerName: String
    private let priceResult: Result<PriceData, any Error>
    private let historicalResult: Result<[CandleData], any Error>
    private(set) var priceCalls = 0
    private(set) var historicalCalls = 0

    init(
        name: String,
        price: Result<PriceData, any Error> = .failure(CryptoAnalysisError.invalidSymbol("STUB")),
        historical: Result<[CandleData], any Error> = .failure(CryptoAnalysisError.invalidSymbol("STUB"))
    ) {
        self.providerName = name
        self.priceResult = price
        self.historicalResult = historical
    }

    func getCurrentPrice(symbol: String) async throws -> PriceData {
        priceCalls += 1
        return try priceResult.get()
    }

    func getHistoricalData(symbol: String, timeframe: Timeframe, periods: Int) async throws -> [CandleData] {
        historicalCalls += 1
        return try historicalResult.get()
    }
}

// MARK: - Fixtures

private enum ExchangeFixtures {
    static let krakenOHLCJSON: Data = Data("""
    {
      "error": [],
      "result": {
        "XXBTZUSD": [
          [1704240000, "43000.0", "44000.0", "42500.0", "43500.0", "43200.0", "1200.5", 4100],
          [1704067200, "42000.0", "42800.0", "41800.0", "42500.0", "42300.0", "980.25", 3200],
          [1704153600, "42500.0", "43200.0", "42100.0", "43000.0", "42700.0", "1100.0", 3600],
          [1704326400, "0.0", "44000.0", "42000.0", "43000.0", "43000.0", "10.0", 5]
        ],
        "last": 1704240000
      }
    }
    """.utf8)

    static let krakenTickerJSON: Data = Data("""
    {
      "error": [],
      "result": {
        "XXBTZUSD": {
          "a": ["65100.0", "1", "1.000"],
          "b": ["65090.0", "1", "1.000"],
          "c": ["65000.0", "0.25"],
          "v": ["1200.0", "3456.78"],
          "p": ["64500.0", "64200.0"],
          "t": [1000, 2500],
          "l": ["63000.0", "62500.0"],
          "h": ["66000.0", "66200.0"],
          "o": "62500.0"
        }
      }
    }
    """.utf8)

    static let krakenTickerWithoutVWAPJSON: Data = Data("""
    {
      "error": [],
      "result": {
        "XXBTZUSD": {
          "c": ["65000.0", "0.25"],
          "v": ["1200.0", "10.0"],
          "o": "62500.0"
        }
      }
    }
    """.utf8)

    static let coinPaprikaOHLCVJSON: Data = Data("""
    [
      {
        "time_open": "2026-01-01T00:00:00Z",
        "time_close": "2026-01-01T23:59:59Z",
        "open": 90000.0,
        "high": 91500.0,
        "low": 89500.0,
        "close": 91000.0,
        "volume": 25000000000.0,
        "market_cap": 1800000000000.0
      },
      {
        "time_open": "2026-01-02T00:00:00Z",
        "time_close": "2026-01-02T23:59:59Z",
        "open": 91000.0,
        "high": 92500.0,
        "low": 90500.0,
        "close": 92000.0,
        "volume": 27000000000.0,
        "market_cap": 1820000000000.0
      }
    ]
    """.utf8)

    static func sampleCandles(count: Int = 60) -> [CandleData] {
        let base = Date(timeIntervalSince1970: 1_704_067_200) // 2024-01-01T00:00:00Z
        return (0..<count).map { i in
            let wave = sin(Double(i) * 0.35) * 400.0
            let open = 50_000.0 + Double(i) * 80.0 + wave
            let close = open + (i.isMultiple(of: 2) ? 150.0 : -90.0)
            let high = max(open, close) + 220.0
            let low = min(open, close) - 180.0
            return CandleData(
                timestamp: base.addingTimeInterval(Double(i) * 86_400),
                open: open,
                high: high,
                low: low,
                close: close,
                volume: 1_000.0 + Double(i) * 25.0
            )
        }
    }

    static func samplePrice(symbol: String = "BTC", price: Double = 55_000.0) -> PriceData {
        PriceData(
            symbol: symbol,
            price: price,
            change24h: 1_000.0,
            changePercent24h: 1.85,
            volume24h: 20_000_000_000.0,
            marketCap: 1_080_000_000_000.0,
            timestamp: Date(timeIntervalSince1970: 1_710_000_000),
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
}

// MARK: - Suite

@Suite("Exchange Fallback", .serialized)
struct ExchangeFallbackTests {

    init() {
        ExchangeMockURLProtocol.reset()
    }

    // MARK: - Kraken Pair Normalisation & Helpers

    @Test("Normalises common symbols, suffixes, and Kraken overrides", arguments: zip(
        ["BTC", "btc", "XBT", "ETH", "SOL", "DOGE", "XDG", "MATIC", "POL", "RNDR", "RENDER", "XNO", "xno", "NANO", "XNO/USD", "BTC/USD", "ETH-USD", "SOL_USD", "DOGE/USDT", "  eth-usdt  "],
        ["XBTUSD", "XBTUSD", "XBTUSD", "ETHUSD", "SOLUSD", "XDGUSD", "XDGUSD", "POLUSD", "POLUSD", "RENDERUSD", "RENDERUSD", "NANOUSD", "NANOUSD", "NANOUSD", "NANOUSD", "XBTUSD", "ETHUSD", "SOLUSD", "XDGUSD", "ETHUSD"]
    ))
    func normalizePairMapsCommonSymbols(input: String, expected: String) throws {
        let actual = try KrakenDataProvider.normalizePair(input)
        #expect(actual == expected)
    }

    @Test("Rejects empty or malformed symbols", arguments: ["", "   ", "BTC$USD", "../etc", "ETH/EUR", "SOL@USD"])
    func normalizePairRejectsInvalidSymbols(input: String) {
        #expect(throws: CryptoAnalysisError.self) {
            _ = try KrakenDataProvider.normalizePair(input)
        }
    }

    @Test("Maps timeframes to Kraken OHLC minute intervals")
    func krakenIntervalSelectionCoversAllTimeframes() {
        #expect(KrakenDataProvider.krakenInterval(for: .fourHour, periods: 100) == 240)
        #expect(KrakenDataProvider.krakenInterval(for: .daily, periods: 100) == 1440)
        #expect(KrakenDataProvider.krakenInterval(for: .weekly, periods: 100) == 10080)
        #expect(KrakenDataProvider.krakenInterval(for: .monthly, periods: 12) == 1440)
        #expect(KrakenDataProvider.krakenInterval(for: .monthly, periods: 20) == 1440)
        #expect(KrakenDataProvider.krakenInterval(for: .monthly, periods: 24) == 10080)
    }

    @Test("Aggregates daily candles into UTC calendar-month OHLCV bars")
    func aggregateMonthlyCombinesDailyCandles() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        func utcDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day))!
        }

        // Deliberately unsorted input to verify aggregateMonthly sorts before bucketing.
        let input: [CandleData] = [
            CandleData(timestamp: utcDate(2025, 2, 20), open: 135, high: 145, low: 128, close: 142, volume: 600),
            CandleData(timestamp: utcDate(2025, 1, 31), open: 120, high: 125, low: 90, close: 118, volume: 300),
            CandleData(timestamp: utcDate(2025, 1, 2), open: 100, high: 115, low: 95, close: 110, volume: 500),
            CandleData(timestamp: utcDate(2025, 2, 1), open: 118, high: 140, low: 112, close: 135, volume: 900),
            CandleData(timestamp: utcDate(2025, 1, 15), open: 110, high: 130, low: 105, close: 120, volume: 700)
        ]

        let monthly = KrakenDataProvider.aggregateMonthly(input)
        try #require(monthly.count == 2)

        #expect(monthly[0].timestamp == utcDate(2025, 1, 1))
        #expect(monthly[0].open == 100)
        #expect(monthly[0].high == 130)
        #expect(monthly[0].low == 90)
        #expect(monthly[0].close == 118)
        #expect(monthly[0].volume == 1500)

        #expect(monthly[1].timestamp == utcDate(2025, 2, 1))
        #expect(monthly[1].open == 118)
        #expect(monthly[1].high == 145)
        #expect(monthly[1].low == 112)
        #expect(monthly[1].close == 142)
        #expect(monthly[1].volume == 1500)
    }

    // MARK: - KrakenDataProvider Mock Transport

    @Test("Kraken OHLC parses candles, sorts ascending, drops invalid rows, and trims to periods")
    func krakenOHLCParsesSortsAndTrims() async throws {
        defer { ExchangeMockURLProtocol.reset() }
        ExchangeMockURLProtocol.configure { _ in
            (200, ExchangeFixtures.krakenOHLCJSON)
        }

        let kraken = KrakenDataProvider(session: ExchangeMockURLProtocol.makeSession())
        let candles = try await kraken.getHistoricalData(symbol: "BTC", timeframe: .daily, periods: 2)

        try #require(candles.count == 2)
        // Sorted ascending and trimmed to last 2 valid candles (invalid zero-open row dropped).
        #expect(candles[0].timestamp == Date(timeIntervalSince1970: 1704153600))
        #expect(candles[0].open == 42500.0)
        #expect(candles[0].high == 43200.0)
        #expect(candles[0].low == 42100.0)
        #expect(candles[0].close == 43000.0)
        #expect(candles[0].volume == 1100.0)

        #expect(candles[1].timestamp == Date(timeIntervalSince1970: 1704240000))
        #expect(candles[1].close == 43500.0)
        #expect(candles[1].volume == 1200.5)

        let req = try #require(ExchangeMockURLProtocol.capturedRequests().first)
        let absolute = try #require(req.url?.absoluteString)
        #expect(absolute.contains("api.kraken.com/0/public/OHLC"))
        #expect(absolute.contains("pair=XBTUSD"))
        #expect(absolute.contains("interval=1440"))
    }

    @Test("Kraken Ticker parses close price, 24h change, USD volume via VWAP, and preserves caller symbol on alias cache hits")
    func krakenTickerParsesPriceAnd24hChange() async throws {
        defer { ExchangeMockURLProtocol.reset() }
        ExchangeMockURLProtocol.configure { _ in
            (200, ExchangeFixtures.krakenTickerJSON)
        }

        let kraken = KrakenDataProvider(session: ExchangeMockURLProtocol.makeSession())
        let aliasPrice = try await kraken.getCurrentPrice(symbol: "BTC/USD")
        #expect(aliasPrice.symbol == "BTC/USD")
        #expect(aliasPrice.price == 65000.0)
        #expect(aliasPrice.change24h == 2500.0)
        #expect(abs(aliasPrice.changePercent24h - 4.0) < 1e-9)
        // Base 24h lot volume (3456.78) * 24h VWAP (64200.0) = USD volume
        #expect(abs(aliasPrice.volume24h - (3456.78 * 64200.0)) < 1e-6)
        #expect(aliasPrice.marketCap == nil)
        #expect(aliasPrice.rank == nil)

        // Second lookup via alias hits the pair cache without a second HTTP call,
        // while preserving the caller's symbol string.
        let canonicalPrice = try await kraken.getCurrentPrice(symbol: "BTC")
        #expect(canonicalPrice.symbol == "BTC")
        #expect(canonicalPrice.price == 65000.0)
        #expect(ExchangeMockURLProtocol.capturedRequests().count == 1)

        // When Kraken omits `p` (VWAP), fall back to spot price for USD volume conversion.
        ExchangeMockURLProtocol.configure { _ in
            (200, ExchangeFixtures.krakenTickerWithoutVWAPJSON)
        }
        let krakenNoVWAP = KrakenDataProvider(session: ExchangeMockURLProtocol.makeSession())
        let fallbackVolPrice = try await krakenNoVWAP.getCurrentPrice(symbol: "BTC")
        #expect(abs(fallbackVolPrice.volume24h - (10.0 * 65000.0)) < 1e-6)
    }

    @Test("Kraken maps API unknown-pair, throttle strings, malformed payloads, and HTTP 429 errors")
    func krakenMapsApiAndHttpErrors() async throws {
        defer { ExchangeMockURLProtocol.reset() }

        // Unknown asset pair -> invalidSymbol
        ExchangeMockURLProtocol.configure { _ in
            (200, Data(#"{"error":["EQuery:Unknown asset pair"]}"#.utf8))
        }
        let krakenUnknown = KrakenDataProvider(session: ExchangeMockURLProtocol.makeSession())
        do {
            _ = try await krakenUnknown.getHistoricalData(symbol: "OBSCURECOIN", timeframe: .daily, periods: 10)
            Issue.record("Expected invalidSymbol error")
        } catch CryptoAnalysisError.invalidSymbol(let msg) {
            #expect(msg.contains("OBSCURECOIN"))
        }

        // Kraken error string rate limits / public throttling -> rateLimitExceeded
        for errorString in [
            "EAPI:Rate limit exceeded",
            "EGeneral:Too many requests",
            "EGeneral:Temporary lockout"
        ] {
            ExchangeMockURLProtocol.configure { _ in
                (200, Data(#"{"error":["\#(errorString)"]}"#.utf8))
            }
            let krakenThrottle = KrakenDataProvider(session: ExchangeMockURLProtocol.makeSession())
            do {
                _ = try await krakenThrottle.getCurrentPrice(symbol: "ETH")
                Issue.record("Expected rateLimitExceeded for \(errorString)")
            } catch CryptoAnalysisError.rateLimitExceeded {
                // expected
            }
        }

        // HTTP 429 -> rateLimitExceeded
        ExchangeMockURLProtocol.configure { _ in
            (429, Data("{}".utf8))
        }
        let kraken429 = KrakenDataProvider(session: ExchangeMockURLProtocol.makeSession())
        do {
            _ = try await kraken429.getHistoricalData(symbol: "ETH", timeframe: .fourHour, periods: 10)
            Issue.record("Expected rateLimitExceeded error")
        } catch CryptoAnalysisError.rateLimitExceeded {
            // expected
        }

        // Malformed object missing `error` key -> dataParsingError
        ExchangeMockURLProtocol.configure { _ in
            (200, Data("{}".utf8))
        }
        let krakenMalformed = KrakenDataProvider(session: ExchangeMockURLProtocol.makeSession())
        do {
            _ = try await krakenMalformed.getHistoricalData(symbol: "BTC", timeframe: .daily, periods: 10)
            Issue.record("Expected dataParsingError on malformed OHLC payload")
        } catch CryptoAnalysisError.dataParsingError {
            // expected
        }
    }

    // MARK: - CoinPaprika 402 & 429 Handling

    @Test("CoinPaprika HTTP 402 reports ~1 day OHLCV limit and tickers historical endpoint accurately")
    func coinPaprika402ReportsAccurateMessage() async throws {
        defer { ExchangeMockURLProtocol.reset() }
        ExchangeMockURLProtocol.configure { _ in
            (402, Data(#"{"error":"payment required"}"#.utf8))
        }

        let coinPaprika = CryptoDataProvider(
            session: ExchangeMockURLProtocol.makeSession(),
            apiKey: nil
        )

        do {
            _ = try await coinPaprika.getHistoricalData(symbol: "BTC", timeframe: .daily, periods: 30)
            Issue.record("Expected HTTP 402 networkError")
        } catch CryptoAnalysisError.networkError(let message) {
            #expect(message.contains("402"))
            #expect(message.contains("1 day"))
            #expect(message.contains("/v1/tickers/{id}/historical?interval=1d"))
            #expect(!message.contains("try using 'daily'"))
            #expect(!message.contains("Network error:"))
        }

        do {
            _ = try await coinPaprika.getCurrentPrice(symbol: "BTC")
            Issue.record("Expected HTTP 402 networkError on price")
        } catch CryptoAnalysisError.networkError(let message) {
            #expect(message.contains("402"))
            #expect(message.contains("1 day"))
            #expect(message.contains("/v1/tickers/{id}/historical?interval=1d"))
            #expect(!message.contains("Network error:"))
        }
    }

    @Test("CoinPaprika HTTP 429 throws rateLimitExceeded across historical, price, and search")
    func coinPaprika429ThrowsRateLimitExceeded() async throws {
        defer { ExchangeMockURLProtocol.reset() }
        ExchangeMockURLProtocol.configure { _ in
            (429, Data(#"{"error":"rate limit exceeded"}"#.utf8))
        }

        let coinPaprika = CryptoDataProvider(
            session: ExchangeMockURLProtocol.makeSession(),
            apiKey: nil
        )

        do {
            _ = try await coinPaprika.getHistoricalData(symbol: "BTC", timeframe: .daily, periods: 10)
            Issue.record("Expected rateLimitExceeded on historical")
        } catch CryptoAnalysisError.rateLimitExceeded {
            // expected
        }

        do {
            _ = try await coinPaprika.getCurrentPrice(symbol: "BTC")
            Issue.record("Expected rateLimitExceeded on price")
        } catch CryptoAnalysisError.rateLimitExceeded {
            // expected
        }

        do {
            _ = try await coinPaprika.searchCrypto(query: "ZZZ")
            Issue.record("Expected rateLimitExceeded on search")
        } catch CryptoAnalysisError.rateLimitExceeded {
            // expected
        }
    }

    @Test("CoinPaprika trims whitespace-only API key to free host without Authorization header")
    func coinPaprikaTrimsBlankAPIKeyToFreeHost() async throws {
        defer { ExchangeMockURLProtocol.reset() }
        ExchangeMockURLProtocol.configure { _ in
            (200, ExchangeFixtures.coinPaprikaOHLCVJSON)
        }

        let coinPaprika = CryptoDataProvider(
            session: ExchangeMockURLProtocol.makeSession(),
            apiKey: "   \n  "
        )
        let candles = try await coinPaprika.getHistoricalData(symbol: "BTC", timeframe: .daily, periods: 2)
        #expect(candles.count == 2)

        let req = try #require(ExchangeMockURLProtocol.capturedRequests().first)
        #expect(req.url?.host == "api.coinpaprika.com")
        #expect(req.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("CoinPaprika resolves Nano (XNO and its old ticker NANO) from the static map", arguments: ["XNO", "xno", "NANO"])
    func coinPaprikaResolvesNanoStatically(input: String) async throws {
        defer { ExchangeMockURLProtocol.reset() }
        ExchangeMockURLProtocol.configure { _ in
            (200, ExchangeFixtures.coinPaprikaOHLCVJSON)
        }

        let coinPaprika = CryptoDataProvider(session: ExchangeMockURLProtocol.makeSession(), apiKey: nil)
        _ = try await coinPaprika.getHistoricalData(symbol: input, timeframe: .daily, periods: 2)

        // Straight to the xno-nano coin id, with no dynamic /search lookup first.
        let paths = ExchangeMockURLProtocol.capturedRequests().compactMap { $0.url?.path }
        #expect(!paths.isEmpty)
        #expect(paths.allSatisfy { !$0.contains("/search") })
        #expect(paths.contains { $0.contains("/coins/xno-nano/") })
        #expect(await coinPaprika.getAvailableSymbols().contains("XNO"))
    }

    @Test("FallbackDataProvider falls through CoinPaprika HTTP 200 empty candles to Kraken")
    func fallbackUsesKrakenOnCoinPaprikaEmptyCandles() async throws {
        defer { ExchangeMockURLProtocol.reset() }
        ExchangeMockURLProtocol.configure { request in
            let host = request.url?.host ?? ""
            if host == "api.coinpaprika.com" {
                return (200, Data("[]".utf8))
            }
            if host == "api.kraken.com" {
                return (200, ExchangeFixtures.krakenOHLCJSON)
            }
            return (500, Data())
        }

        let session = ExchangeMockURLProtocol.makeSession()
        let fallback = FallbackDataProvider([
            CryptoDataProvider(session: session, apiKey: nil),
            DexPaprikaDataProvider(),
            KrakenDataProvider(session: session)
        ])

        let result = try await fallback.getHistoricalDataWithProvider(
            symbol: "BTC",
            timeframe: .daily,
            periods: 3
        )

        #expect(result.provider == "Kraken")
        #expect(result.candles.count == 3)
        let hosts = ExchangeMockURLProtocol.capturedRequests().compactMap { $0.url?.host }
        #expect(hosts == ["api.coinpaprika.com", "api.kraken.com"])
    }

    // MARK: - FallbackDataProvider Integration (402 / 429 / Ordering)

    @Test("FallbackDataProvider falls through CoinPaprika 402 -> DexPaprika -> Kraken OHLCV")
    func fallbackUsesKrakenOnCoinPaprika402() async throws {
        defer { ExchangeMockURLProtocol.reset() }
        ExchangeMockURLProtocol.configure { request in
            let host = request.url?.host ?? ""
            if host == "api.coinpaprika.com" {
                return (402, Data(#"{"error":"payment required"}"#.utf8))
            }
            if host == "api.kraken.com" {
                return (200, ExchangeFixtures.krakenOHLCJSON)
            }
            return (500, Data())
        }

        let session = ExchangeMockURLProtocol.makeSession()
        let fallback = FallbackDataProvider([
            CryptoDataProvider(session: session, apiKey: nil),
            DexPaprikaDataProvider(),
            KrakenDataProvider(session: session)
        ])

        let result = try await fallback.getHistoricalDataWithProvider(
            symbol: "BTC",
            timeframe: .daily,
            periods: 3
        )

        #expect(result.provider == "Kraken")
        #expect(result.candles.count == 3)
        #expect(result.candles.last?.close == 43500.0)

        let hosts = ExchangeMockURLProtocol.capturedRequests().compactMap { $0.url?.host }
        #expect(hosts == ["api.coinpaprika.com", "api.kraken.com"])
    }

    @Test("FallbackDataProvider falls through CoinPaprika 429 -> DexPaprika -> Kraken OHLCV")
    func fallbackUsesKrakenOnCoinPaprika429() async throws {
        defer { ExchangeMockURLProtocol.reset() }
        ExchangeMockURLProtocol.configure { request in
            let host = request.url?.host ?? ""
            if host == "api.coinpaprika.com" {
                return (429, Data(#"{"error":"too many requests"}"#.utf8))
            }
            if host == "api.kraken.com" {
                return (200, ExchangeFixtures.krakenOHLCJSON)
            }
            return (500, Data())
        }

        let session = ExchangeMockURLProtocol.makeSession()
        let fallback = FallbackDataProvider([
            CryptoDataProvider(session: session, apiKey: nil),
            DexPaprikaDataProvider(),
            KrakenDataProvider(session: session)
        ])

        let result = try await fallback.getHistoricalDataWithProvider(
            symbol: "BTC",
            timeframe: .fourHour,
            periods: 3
        )

        #expect(result.provider == "Kraken")
        #expect(result.candles.count == 3)

        let hosts = ExchangeMockURLProtocol.capturedRequests().compactMap { $0.url?.host }
        #expect(hosts == ["api.coinpaprika.com", "api.kraken.com"])
    }

    @Test("FallbackDataProvider stops at CoinPaprika when primary succeeds")
    func fallbackStopsAtPrimaryOnSuccess() async throws {
        defer { ExchangeMockURLProtocol.reset() }
        ExchangeMockURLProtocol.configure { request in
            let host = request.url?.host ?? ""
            if host == "api-pro.coinpaprika.com" {
                return (200, ExchangeFixtures.coinPaprikaOHLCVJSON)
            }
            Issue.record("Fallback host \(host) should not be called when primary succeeds")
            return (500, Data())
        }

        let session = ExchangeMockURLProtocol.makeSession()
        let fallback = FallbackDataProvider([
            CryptoDataProvider(session: session, apiKey: "paid-test-key"),
            DexPaprikaDataProvider(),
            KrakenDataProvider(session: session)
        ])

        let result = try await fallback.getHistoricalDataWithProvider(
            symbol: "BTC",
            timeframe: .daily,
            periods: 2
        )

        #expect(result.provider == "CoinPaprika")
        #expect(result.candles.count == 2)
        #expect(result.candles.last?.close == 92000.0)

        let hosts = ExchangeMockURLProtocol.capturedRequests().compactMap { $0.url?.host }
        #expect(hosts == ["api-pro.coinpaprika.com"])
    }

    @Test("Price fallback tries DexPaprika before Kraken and surfaces Kraken when DexPaprika fails")
    func fallbackPriceOrderPreservesDexBeforeKraken() async throws {
        let primaryFail = StubProvider(
            name: "CoinPaprika",
            price: .failure(CryptoAnalysisError.rateLimitExceeded)
        )
        let dexOk = StubProvider(
            name: "DexPaprika",
            price: .success(ExchangeFixtures.samplePrice(symbol: "PEPE", price: 0.00001))
        )
        let krakenBackup = StubProvider(
            name: "Kraken",
            price: .success(ExchangeFixtures.samplePrice(symbol: "PEPE", price: 0.00002))
        )

        let chain1 = FallbackDataProvider([primaryFail, dexOk, krakenBackup])
        let res1 = try await chain1.getCurrentPriceWithProvider(symbol: "PEPE")
        #expect(res1.provider == "DexPaprika")
        #expect(await krakenBackup.priceCalls == 0)

        let dexFail = StubProvider(
            name: "DexPaprika",
            price: .failure(CryptoAnalysisError.networkError("DexPaprika unavailable"))
        )
        let chain2 = FallbackDataProvider([primaryFail, dexFail, krakenBackup])
        let res2 = try await chain2.getCurrentPriceWithProvider(symbol: "BTC")
        #expect(res2.provider == "Kraken")
        #expect(await krakenBackup.priceCalls == 1)
    }

    @Test("FallbackDataProvider aggregates multi-provider errors and preserves pure invalidSymbol")
    func fallbackErrorAggregation() async throws {
        // All invalidSymbol -> preserves invalidSymbol
        let p1 = StubProvider(name: "CoinPaprika", historical: .failure(CryptoAnalysisError.invalidSymbol("NOPE")))
        let p2 = StubProvider(name: "Kraken", historical: .failure(CryptoAnalysisError.invalidSymbol("NOPE")))
        let invalidChain = FallbackDataProvider([p1, p2])

        do {
            _ = try await invalidChain.getHistoricalDataWithProvider(symbol: "NOPE", timeframe: .daily, periods: 10)
            Issue.record("Expected invalidSymbol")
        } catch CryptoAnalysisError.invalidSymbol {
            // expected
        }

        // Mixed errors -> networkError listing each provider
        let m1 = StubProvider(name: "CoinPaprika", historical: .failure(CryptoAnalysisError.networkError("HTTP 402")))
        let m2 = StubProvider(name: "Kraken", historical: .failure(CryptoAnalysisError.invalidSymbol("NOPE")))
        let mixedChain = FallbackDataProvider([m1, m2])

        do {
            _ = try await mixedChain.getHistoricalDataWithProvider(symbol: "NOPE", timeframe: .daily, periods: 10)
            Issue.record("Expected aggregated networkError")
        } catch CryptoAnalysisError.networkError(let msg) {
            #expect(msg.contains("CoinPaprika"))
            #expect(msg.contains("Kraken"))
            #expect(msg.contains("HTTP 402"))
        }
    }

    // MARK: - Handler Provider Attribution Metadata

    @Test("CryptoAnalysisHandler surfaces data_provider and price_provider across tools")
    func handlerSurfacesProviderMetadata() async throws {
        let primary = StubProvider(
            name: "CoinPaprika",
            price: .success(ExchangeFixtures.samplePrice(symbol: "BTC", price: 55_000.0)),
            historical: .failure(CryptoAnalysisError.networkError(CryptoDataProvider.paymentRequiredMessage))
        )
        let kraken = StubProvider(
            name: "Kraken",
            price: .success(ExchangeFixtures.samplePrice(symbol: "BTC", price: 54_950.0)),
            historical: .success(ExchangeFixtures.sampleCandles(count: 60))
        )

        let handler = CryptoAnalysisHandler(providers: [primary, DexPaprikaDataProvider(), kraken])

        let priceOut = await handler.getCurrentPrice(arguments: ["symbol": "BTC"])
        #expect(priceOut["error"] == nil)
        #expect(priceOut["data_provider"] as? String == "CoinPaprika")

        let indicatorsOut = await handler.getTechnicalIndicators(arguments: ["symbol": "BTC", "timeframe": "daily"])
        #expect(indicatorsOut["error"] == nil)
        #expect(indicatorsOut["data_provider"] as? String == "Kraken")

        let patternsOut = await handler.detectChartPatterns(arguments: ["symbol": "BTC", "timeframe": "daily"])
        #expect(patternsOut["error"] == nil)
        #expect(patternsOut["data_provider"] as? String == "Kraken")

        let srOut = await handler.getSupportResistance(arguments: ["symbol": "BTC", "timeframe": "daily"])
        #expect(srOut["error"] == nil)
        #expect(srOut["data_provider"] as? String == "Kraken")
        #expect(srOut["price_provider"] as? String == "CoinPaprika")

        let signalsOut = await handler.getTradingSignals(arguments: ["symbol": "BTC", "timeframe": "daily"])
        #expect(signalsOut["error"] == nil)
        #expect(signalsOut["data_provider"] as? String == "Kraken")
        #expect(signalsOut["price_provider"] as? String == "CoinPaprika")

        let fullOut = await handler.getFullAnalysis(arguments: ["symbol": "BTC", "timeframe": "daily"])
        #expect(fullOut["error"] == nil)
        #expect(fullOut["data_provider"] as? String == "Kraken")
        #expect(fullOut["price_provider"] as? String == "CoinPaprika")

        let mtfOut = await handler.getMultiTimeframeAnalysis(arguments: ["symbol": "BTC"])
        #expect(mtfOut["error"] == nil)
        #expect(mtfOut["data_providers"] as? [String] == ["Kraken"])
        let timeframes = try #require(mtfOut["timeframes"] as? [String: [String: Any]])
        #expect(timeframes["4h"]?["data_provider"] as? String == "Kraken")
        #expect(timeframes["1d"]?["data_provider"] as? String == "Kraken")
        #expect(timeframes["1w"]?["data_provider"] as? String == "Kraken")
    }
}
