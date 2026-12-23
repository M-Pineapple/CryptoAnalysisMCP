// SafetyAndProtocolTests.swift
//
// Regression tests for:
//   * #26: JSONSerialization NaN/Infinity/boxed-nil sanitisation in MCPSDKBridge
//          plus division guards in TechnicalAnalyzer (Bollinger Bands),
//          CryptoDataProvider (-100% 24h change), DexPaprikaTools (empty/zero
//          getPoolOHLCV and compareDexPrices), and DexPaprikaAdvanced.
//   * #27: RSI flat-market (50.0 / .hold) and pure-gain (100.0 / .sell) math.
//   * #28: MCPSDKBridge error-payload detection setting `isError: true`.

import Testing
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CryptoAnalysisMCP

// MARK: - Isolated URLProtocol Mock

private final class SafetyMockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (Int, Data))?

    static func configure(_ newHandler: @escaping @Sendable (URLRequest) throws -> (Int, Data)) {
        lock.lock()
        defer { lock.unlock() }
        handler = newHandler
    }

    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        handler = nil
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SafetyMockURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let activeHandler = Self.handler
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

// MARK: - Fixtures

private enum SafetyFixtures {
    static let baseDate = Date(timeIntervalSince1970: 1_704_067_200)

    static func flatCandles(price: Double, count: Int = 25) -> [CandleData] {
        (0..<count).map { i in
            CandleData(
                timestamp: baseDate.addingTimeInterval(Double(i) * 86_400),
                open: price,
                high: price,
                low: price,
                close: price,
                volume: 1_000.0
            )
        }
    }

    static func monotonicCandles(start: Double, step: Double, count: Int = 25) -> [CandleData] {
        (0..<count).map { i in
            let close = start + Double(i) * step
            return CandleData(
                timestamp: baseDate.addingTimeInterval(Double(i) * 86_400),
                open: close,
                high: close + 1.0,
                low: max(0.01, close - 1.0),
                close: close,
                volume: 500.0
            )
        }
    }

    static func coinPaprikaTickerJSON(price: Double, percentChange24h: Double) -> Data {
        Data("""
        {
          "id": "btc-bitcoin",
          "name": "Bitcoin",
          "symbol": "BTC",
          "rank": 1,
          "quotes": {
            "USD": {
              "price": \(price),
              "volume_24h": 1000000.0,
              "percent_change_24h": \(percentChange24h),
              "percent_change_7d": 0.0,
              "percent_change_30d": 0.0,
              "percent_change_1y": 0.0,
              "market_cap": 100000000.0
            }
          }
        }
        """.utf8)
    }

    static let dexSearchJSON: Data = Data("""
    {
      "tokens": [
        {
          "id": "0xabc123",
          "name": "Zero Token",
          "symbol": "ZERO",
          "chain": "ethereum",
          "price_usd": 0.0,
          "liquidity_usd": 0.0,
          "volume_usd": 0.0
        }
      ]
    }
    """.utf8)
}

// MARK: - Suite

@Suite("Safety and Protocol Guards", .serialized)
struct SafetyAndProtocolTests {

    init() {
        SafetyMockURLProtocol.reset()
    }

    // MARK: - #26 JSONSerialization NaN / Infinity / Boxed-Nil Guard

    @Test("MCPSDKBridge.encodeToolResult sanitises NaN, Infinity, -Infinity, and boxed nil without crashing")
    func encodeToolResultSanitisesNonFiniteAndBoxedNil() throws {
        let optionalNilDouble: Double? = nil
        let optionalNaN: Double? = Double.nan
        let payload: [String: Any] = [
            "symbol": "STABLE",
            "ok": true,
            "count": 42,
            "price": 1.0,
            "nan_double": Double.nan,
            "pos_inf": Double.infinity,
            "neg_inf": -Double.infinity,
            "nan_float": Float.nan,
            "ns_nan": NSNumber(value: Double.nan),
            "ns_bool": NSNumber(value: true),
            "ns_int": NSNumber(value: 7),
            "nil_opt": optionalNilDouble as Any,
            "nan_opt": optionalNaN as Any,
            "nested": [
                "percentB": Double.nan,
                "list": [1.5, Double.infinity, -Double.infinity, "ok"]
            ] as [String: Any]
        ]

        // Precondition: raw payload is NOT valid JSON for JSONSerialization on macOS.
        #expect(!JSONSerialization.isValidJSONObject(payload))

        let encoded = MCPSDKBridge.encodeToolResult(payload)
        #expect(encoded.isError == false)

        let parsedData = try #require(encoded.text.data(using: .utf8))
        let parsed = try #require(try JSONSerialization.jsonObject(with: parsedData) as? [String: Any])

        #expect(parsed["symbol"] as? String == "STABLE")
        #expect(parsed["ok"] as? Bool == true)
        #expect(parsed["count"] as? Int == 42)
        #expect(parsed["price"] as? Double == 1.0)
        #expect(parsed["ns_bool"] as? Bool == true)
        #expect(parsed["ns_int"] as? Int == 7)
        #expect(parsed["nan_double"] is NSNull)
        #expect(parsed["pos_inf"] is NSNull)
        #expect(parsed["neg_inf"] is NSNull)
        #expect(parsed["nan_float"] is NSNull)
        #expect(parsed["ns_nan"] is NSNull)
        #expect(parsed["nil_opt"] is NSNull)
        #expect(parsed["nan_opt"] is NSNull)

        let nested = try #require(parsed["nested"] as? [String: Any])
        #expect(nested["percentB"] is NSNull)
        let list = try #require(nested["list"] as? [Any])
        try #require(list.count == 4)
        #expect(list[0] as? Double == 1.5)
        #expect(list[1] is NSNull)
        #expect(list[2] is NSNull)
        #expect(list[3] as? String == "ok")
    }

    @Test("Bollinger Bands on flat and all-zero windows emit finite bandwidth and percentB with HOLD signal")
    func bollingerBandsFlatAndZeroWindowsAreFinite() async throws {
        let analyzer = TechnicalAnalyzer()

        let flat = await analyzer.calculateBollingerBands(
            data: SafetyFixtures.flatCandles(price: 1.0, count: 25),
            period: 20,
            standardDeviations: 2.0
        )
        try #require(flat.count == 6)
        for result in flat {
            #expect(result.value == 1.0)
            #expect(result.signal == .hold)
            let bandwidth = try #require(result.parameters["bandwidth"] as? Double)
            let percentB = try #require(result.parameters["percentB"] as? Double)
            #expect(bandwidth == 0.0)
            #expect(percentB == 0.5)
            #expect(bandwidth.isFinite && percentB.isFinite)
        }

        // Serialising formatted indicator output must be valid JSON without sanitisation fallback.
        let latest = getLatestIndicatorValues(flat)
        #expect(JSONSerialization.isValidJSONObject(latest))

        // All-zero prices: sma == 0 must not divide by zero.
        let zero = await analyzer.calculateBollingerBands(
            data: SafetyFixtures.flatCandles(price: 0.0, count: 20),
            period: 20,
            standardDeviations: 2.0
        )
        try #require(zero.count == 1)
        let zeroBandwidth = try #require(zero[0].parameters["bandwidth"] as? Double)
        let zeroPercentB = try #require(zero[0].parameters["percentB"] as? Double)
        #expect(zeroBandwidth == 0.0)
        #expect(zeroPercentB == 0.5)
        #expect(zero[0].signal == .hold)
    }

    @Test("CryptoDataProvider.getCurrentPrice guards -100% 24h change against division by zero")
    func cryptoDataProviderGuardsMinus100PercentChange() async throws {
        defer { SafetyMockURLProtocol.reset() }
        SafetyMockURLProtocol.configure { _ in
            (200, SafetyFixtures.coinPaprikaTickerJSON(price: 0.001, percentChange24h: -100.0))
        }

        let provider = CryptoDataProvider(session: SafetyMockURLProtocol.makeSession(), apiKey: nil)
        let priceData = try await provider.getCurrentPrice(symbol: "BTC")
        #expect(priceData.change24h == 0.0)
        #expect(priceData.change24h.isFinite)

        let formatted = formatPriceData(priceData, provider: "CoinPaprika")
        #expect(JSONSerialization.isValidJSONObject(formatted))
    }

    @Test("DexPaprika getPoolOHLCV handles empty arrays and all-zero closes without NaN or Infinity")
    func dexGetPoolOHLCVHandlesEmptyAndZeroData() async throws {
        defer { SafetyMockURLProtocol.reset() }

        // Empty OHLCV array
        SafetyMockURLProtocol.configure { _ in
            (200, Data("[]".utf8))
        }
        let dexEmpty = DexPaprikaDataProvider(session: SafetyMockURLProtocol.makeSession())
        let handlerEmpty = CryptoAnalysisHandler(providers: [dexEmpty], dexProvider: dexEmpty)
        let emptyResult = await handlerEmpty.getPoolOHLCV(arguments: [
            "network": "ethereum",
            "pool_address": "0xpool",
            "start_date": "2026-01-01"
        ])
        #expect(emptyResult["error"] == nil)
        #expect(emptyResult["data_points"] as? Int == 0)
        let emptyStats = try #require(emptyResult["statistics"] as? [String: Any])
        #expect(emptyStats["average_price"] as? Double == 0.0)
        #expect(emptyStats["volatility"] as? Double == 0.0)
        #expect(JSONSerialization.isValidJSONObject(emptyResult))

        // All-zero close prices (avgPrice == 0)
        let zeroCandlesJSON = Data("""
        [
          {"timestamp":"2026-01-01T00:00:00Z","open":0,"high":0,"low":0,"close":0,"volume":10},
          {"timestamp":"2026-01-02T00:00:00Z","open":0,"high":0,"low":0,"close":0,"volume":20}
        ]
        """.utf8)
        SafetyMockURLProtocol.configure { _ in
            (200, zeroCandlesJSON)
        }
        let dexZero = DexPaprikaDataProvider(session: SafetyMockURLProtocol.makeSession())
        let handlerZero = CryptoAnalysisHandler(providers: [dexZero], dexProvider: dexZero)
        let zeroResult = await handlerZero.getPoolOHLCV(arguments: [
            "network": "ethereum",
            "pool_address": "0xpool",
            "start_date": "2026-01-01"
        ])
        #expect(zeroResult["error"] == nil)
        let zeroStats = try #require(zeroResult["statistics"] as? [String: Any])
        #expect(zeroStats["average_price"] as? Double == 0.0)
        #expect(zeroStats["volatility"] as? Double == 0.0)
        #expect(JSONSerialization.isValidJSONObject(zeroResult))
    }

    @Test("DexPaprika compareDexPrices handles empty pools without NaN or boxed nil")
    func dexComparePricesHandlesEmptyPools() async throws {
        defer { SafetyMockURLProtocol.reset() }
        SafetyMockURLProtocol.configure { request in
            let path = request.url?.path ?? ""
            if path.contains("/search") {
                return (200, SafetyFixtures.dexSearchJSON)
            }
            return (200, Data(#"{"pools":[]}"#.utf8))
        }

        let dex = DexPaprikaDataProvider(session: SafetyMockURLProtocol.makeSession())
        let handler = CryptoAnalysisHandler(providers: [dex], dexProvider: dex)
        let result = await handler.compareDexPrices(arguments: [
            "symbol": "ZERO",
            "network": "ethereum"
        ])
        #expect(result["error"] == nil)
        #expect(result["average_price"] as? Double == 0.0)
        #expect(result["price_spread_percent"] as? Double == 0.0)
        #expect(result["best_price"] is NSNull)
        #expect(result["worst_price"] is NSNull)
        #expect(JSONSerialization.isValidJSONObject(result))
    }

    // MARK: - #27 RSI Flat & Pure-Gain Calculations

    @Test("RSI returns 50.0 (HOLD) on completely flat series")
    func rsiReturnsNeutral50OnFlatMarket() async throws {
        let analyzer = TechnicalAnalyzer()
        let results = await analyzer.calculateRSI(
            data: SafetyFixtures.flatCandles(price: 100.0, count: 25),
            period: 14
        )
        try #require(results.count == 11)
        for r in results {
            #expect(r.value == 50.0)
            #expect(r.signal == .hold)
        }
    }

    @Test("RSI returns 100.0 (SELL) on monotonic-up series and 0.0 (BUY) on monotonic-down series")
    func rsiReturns100OnPureGainAnd0OnPureLoss() async throws {
        let analyzer = TechnicalAnalyzer()

        let upResults = await analyzer.calculateRSI(
            data: SafetyFixtures.monotonicCandles(start: 100.0, step: 2.0, count: 25),
            period: 14
        )
        try #require(upResults.count == 11)
        for r in upResults {
            #expect(r.value == 100.0)
            #expect(r.signal == .sell)
        }

        let downResults = await analyzer.calculateRSI(
            data: SafetyFixtures.monotonicCandles(start: 200.0, step: -2.0, count: 25),
            period: 14
        )
        try #require(downResults.count == 11)
        for r in downResults {
            #expect(r.value == 0.0)
            #expect(r.signal == .buy)
        }
    }

    // MARK: - #28 MCPSDKBridge Error Payload Detection

    @Test("MCPSDKBridge sets isError true on error payloads and false on success payloads")
    func sdkBridgeSetsIsErrorOnErrorPayloads() throws {
        let errEncoded = MCPSDKBridge.encodeToolResult(["error": "Symbol is required"])
        #expect(errEncoded.isError == true)
        #expect(errEncoded.text.contains("Symbol is required"))

        let okEncoded = MCPSDKBridge.encodeToolResult(["symbol": "BTC", "price": 50000.0])
        #expect(okEncoded.isError == false)

        let nullErrEncoded = MCPSDKBridge.encodeToolResult(["error": NSNull(), "symbol": "BTC"])
        #expect(nullErrEncoded.isError == false)

        let nilOptErr: String? = nil
        let nilOptEncoded = MCPSDKBridge.encodeToolResult(["error": nilOptErr as Any, "symbol": "BTC"])
        #expect(nilOptEncoded.isError == false)
    }
}
