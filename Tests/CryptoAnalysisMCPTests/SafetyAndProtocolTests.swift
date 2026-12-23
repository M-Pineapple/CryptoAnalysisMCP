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

    @Test("MCPSDKBridge.encodeToolResult sanitises NaN, Infinity, -Infinity, Decimal, integer widths, and boxed nil without crashing")
    func encodeToolResultSanitisesNonFiniteAndBoxedNil() throws {
        struct CustomMarker: CustomStringConvertible {
            var description: String { "custom-marker" }
        }

        struct DecodedSanitizedPayload: Decodable {
            struct Nested: Decodable {
                let percentB: Double?
                let list: [StringOrNumberOrNull]
            }

            let symbol: String
            let ok: Bool
            let count: Int
            let i8: Int
            let i16: Int
            let u8: Int
            let u16: Int
            let u32: Int
            let price: Double
            let finite_dec: Double
            let nan_dec: Double?
            let nan_double: Double?
            let pos_inf: Double?
            let neg_inf: Double?
            let nan_float: Double?
            let inf_float: Double?
            let ns_nan: Double?
            let ns_inf: Double?
            let ns_bool: Bool
            let ns_int: Int
            let nil_opt: Double?
            let nan_opt: Double?
            let fallback_type: String
            let nested: Nested
        }

        enum StringOrNumberOrNull: Decodable, Equatable {
            case number(Double)
            case string(String)
            case null

            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if c.decodeNil() {
                    self = .null
                } else if let d = try? c.decode(Double.self) {
                    self = .number(d)
                } else {
                    self = .string(try c.decode(String.self))
                }
            }
        }

        let optionalNilDouble: Double? = nil
        let optionalNaN: Double? = Double.nan
        let payload: [String: Any] = [
            "symbol": "STABLE",
            "ok": true,
            "count": 42,
            "i8": Int8(-8),
            "i16": Int16(-16),
            "u8": UInt8(8),
            "u16": UInt16(16),
            "u32": UInt32(32),
            "price": 1.25,
            "finite_dec": Decimal(string: "12.5")!,
            "nan_dec": Decimal.nan,
            "nan_double": Double.nan,
            "pos_inf": Double.infinity,
            "neg_inf": -Double.infinity,
            "nan_float": Float.nan,
            "inf_float": Float.infinity,
            "ns_nan": NSNumber(value: Double.nan),
            "ns_inf": NSNumber(value: Double.infinity),
            "ns_bool": NSNumber(value: true),
            "ns_int": NSNumber(value: 7),
            "nil_opt": optionalNilDouble as Any,
            "nan_opt": optionalNaN as Any,
            "fallback_type": CustomMarker(),
            "nested": [
                "percentB": Double.nan,
                "list": [1.5, Double.infinity, -Double.infinity, "ok"]
            ] as [String: Any]
        ]

        // Precondition: raw payload is NOT valid JSON for JSONSerialization on macOS.
        #expect(!JSONSerialization.isValidJSONObject(payload))

        let encoded = MCPSDKBridge.encodeToolResult(payload, options: [.sortedKeys])
        #expect(encoded.isError == false)

        // Strict JSONDecoder decoding ensures JSON `true` cannot alias `1`,
        // integer widths serialise as JSON numbers on both macOS and Linux,
        // and non-integral floats decode cleanly as Double on both platforms.
        let parsedData = try #require(encoded.text.data(using: .utf8))
        let decoded = try JSONDecoder().decode(DecodedSanitizedPayload.self, from: parsedData)

        #expect(decoded.symbol == "STABLE")
        #expect(decoded.ok == true)
        #expect(decoded.count == 42)
        #expect(decoded.i8 == -8)
        #expect(decoded.i16 == -16)
        #expect(decoded.u8 == 8)
        #expect(decoded.u16 == 16)
        #expect(decoded.u32 == 32)
        #expect(decoded.price == 1.25)
        #expect(decoded.finite_dec == 12.5)
        #expect(decoded.nan_dec == nil)
        #expect(decoded.nan_double == nil)
        #expect(decoded.pos_inf == nil)
        #expect(decoded.neg_inf == nil)
        #expect(decoded.nan_float == nil)
        #expect(decoded.inf_float == nil)
        #expect(decoded.ns_nan == nil)
        #expect(decoded.ns_inf == nil)
        #expect(decoded.ns_bool == true)
        #expect(decoded.ns_int == 7)
        #expect(decoded.nil_opt == nil)
        #expect(decoded.nan_opt == nil)
        #expect(decoded.fallback_type == "custom-marker")
        #expect(decoded.nested.percentB == nil)
        #expect(decoded.nested.list == [.number(1.5), .null, .null, .string("ok")])
        #expect(encoded.text.contains(#""ns_bool":true"#))
        #expect(encoded.text.contains(#""ok":true"#))
    }

    @Test("SupportResistanceAnalyzer handles all-zero-volume candles without emitting NaN strengths")
    func supportResistanceHandlesZeroVolumeWithoutNaN() async throws {
        let base = SafetyFixtures.baseDate
        let closes: [Double] = [
            100, 104, 108, 105, 101, 100, 103, 108, 106, 102,
            100, 105, 109, 107, 103, 100, 104, 108, 104, 101,
            100, 105, 108, 106, 102
        ]
        let zeroVolumeCandles = closes.enumerated().map { i, c in
            CandleData(
                timestamp: base.addingTimeInterval(Double(i) * 86_400),
                open: c,
                high: c + 1.0,
                low: c - 1.0,
                close: c,
                volume: 0.0
            )
        }

        let analyzer = SupportResistanceAnalyzer()
        let levels = await analyzer.findKeyLevels(data: zeroVolumeCandles, timeframe: .daily)
        for level in levels {
            #expect(level.price.isFinite)
            #expect(level.strength.isFinite)
            #expect(level.strength >= 0.0 && level.strength <= 1.0)
        }
        let formatted = levels.map(formatSupportResistance)
        #expect(JSONSerialization.isValidJSONObject(formatted))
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

        let nestedNilOptErr: String?? = .some(nil)
        let nestedNilOptEncoded = MCPSDKBridge.encodeToolResult(["error": nestedNilOptErr as Any, "symbol": "BTC"])
        #expect(nestedNilOptEncoded.isError == false)

        let nestedSomeOptErr: String?? = .some(.some("nested failure"))
        let nestedSomeOptEncoded = MCPSDKBridge.encodeToolResult(["error": nestedSomeOptErr as Any])
        #expect(nestedSomeOptEncoded.isError == true)
    }
}
