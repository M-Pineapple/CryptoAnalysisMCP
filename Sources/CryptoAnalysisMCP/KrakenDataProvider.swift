import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging

/// Zero-key public exchange data provider backed by Kraken's public REST API.
/// Used as an automatic OHLCV and ticker fallback when primary providers hit
/// free-tier paywalls (HTTP 402) or rate limits (HTTP 429).
actor KrakenDataProvider: DataProvider {
    private let logger = Logger(label: "KrakenDataProvider")
    private let session: URLSession
    private let baseURL: String

    var providerName: String { "Kraken" }

    private var priceCache: [String: (data: PriceData, timestamp: Date)] = [:]
    private var historicalCache: [String: (data: [CandleData], timestamp: Date)] = [:]
    private let cacheTimeout: TimeInterval = 60
    private let historicalCacheTimeout: TimeInterval = 300

    /// Kraken-specific ticker remappings for symbols whose canonical pair
    /// name differs from `<SYMBOL>USD`.
    private static let pairOverrides: [String: String] = [
        "BTC": "XBTUSD",
        "XBT": "XBTUSD",
        "DOGE": "XDGUSD",
        "XDG": "XDGUSD",
        "MATIC": "POLUSD",
        "POL": "POLUSD",
        "RNDR": "RENDERUSD",
        "RENDER": "RENDERUSD",
        // Kraken still lists Nano under its old ticker (XNOUSD is unknown).
        "XNO": "NANOUSD"
    ]

    init(
        session: URLSession = .shared,
        baseURL: String = "https://api.kraken.com/0/public"
    ) {
        self.session = session
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
    }

    /// Normalise an incoming user symbol (for example `btc`, `BTC/USD`,
    /// `ETH-USD`, `DOGE`, `MATIC`) into a Kraken public REST USD pair.
    static func normalizePair(_ symbol: String) throws -> String {
        var cleaned = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        for suffix in ["/USD", "-USD", "_USD", "/USDT", "-USDT", "_USDT"] {
            if cleaned.hasSuffix(suffix) {
                let candidate = String(cleaned.dropLast(suffix.count))
                if !candidate.isEmpty {
                    cleaned = candidate
                }
                break
            }
        }

        guard !cleaned.isEmpty,
              cleaned.unicodeScalars.allSatisfy({
                  ($0.value >= 65 && $0.value <= 90) || ($0.value >= 48 && $0.value <= 57)
              })
        else {
            throw CryptoAnalysisError.invalidSymbol(symbol)
        }

        if let mapped = pairOverrides[cleaned] {
            return mapped
        }
        return "\(cleaned)USD"
    }

    // MARK: - DataProvider

    func getCurrentPrice(symbol: String) async throws -> PriceData {
        let upperSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let pair = try Self.normalizePair(upperSymbol)

        if let cached = priceCache[pair],
           Date().timeIntervalSince(cached.timestamp) < cacheTimeout {
            if cached.data.symbol == upperSymbol {
                return cached.data
            }
            let base = cached.data
            return PriceData(
                symbol: upperSymbol,
                price: base.price,
                change24h: base.change24h,
                changePercent24h: base.changePercent24h,
                volume24h: base.volume24h,
                marketCap: base.marketCap,
                timestamp: base.timestamp,
                rank: base.rank,
                percentChange15m: base.percentChange15m,
                percentChange30m: base.percentChange30m,
                percentChange1h: base.percentChange1h,
                percentChange6h: base.percentChange6h,
                percentChange12h: base.percentChange12h,
                percentChange7d: base.percentChange7d,
                percentChange30d: base.percentChange30d,
                percentChange1y: base.percentChange1y,
                athPrice: base.athPrice,
                athDate: base.athDate
            )
        }

        var components = URLComponents(string: "\(baseURL)/Ticker")
        components?.queryItems = [URLQueryItem(name: "pair", value: pair)]
        guard let url = components?.url else {
            throw CryptoAnalysisError.networkError("Invalid Kraken Ticker URL for \(pair)")
        }

        let (data, response) = try await session.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw CryptoAnalysisError.networkError("Invalid Kraken response")
        }
        if httpResponse.statusCode == 429 {
            throw CryptoAnalysisError.rateLimitExceeded
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw CryptoAnalysisError.networkError("Kraken HTTP Error \(httpResponse.statusCode)")
        }

        let decoded: KrakenTickerEnvelope
        do {
            decoded = try JSONDecoder().decode(KrakenTickerEnvelope.self, from: data)
        } catch {
            throw CryptoAnalysisError.dataParsingError("Failed to decode Kraken ticker for \(pair): \(error.localizedDescription)")
        }

        try Self.throwIfKrakenError(decoded.error, symbol: upperSymbol)

        guard let entry = decoded.result?.values.first,
              let closeString = entry.c.first,
              let price = Double(closeString),
              price.isFinite, price > 0
        else {
            throw CryptoAnalysisError.dataParsingError("Kraken ticker payload missing valid price for \(pair)")
        }

        // Kraken's `o` field is today's 00:00 UTC opening price (no rolling 24h open is exposed).
        let open = Double(entry.o).flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? price
        // Kraken's `v` is [today, last24h] in base-asset lots; convert to USD via 24h VWAP `p[1]`
        // (falling back to `p[0]` or spot `price`) so `volume24h` matches CoinPaprika/DexPaprika USD units.
        let volumeString = entry.v.count > 1 ? entry.v[1] : (entry.v.first ?? "0")
        let baseVolume24h = Double(volumeString).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0
        let vwapString = entry.p.flatMap { $0.count > 1 ? $0[1] : $0.first }
        let vwap24h = vwapString.flatMap(Double.init).flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? price
        let rawVolumeUSD = baseVolume24h * vwap24h
        let volume24h = (rawVolumeUSD.isFinite && rawVolumeUSD >= 0) ? rawVolumeUSD : 0
        let change24h = price - open
        let changePercent24h = open > 0 ? ((price - open) / open) * 100.0 : 0.0

        let priceData = PriceData(
            symbol: upperSymbol,
            price: price,
            change24h: change24h,
            changePercent24h: changePercent24h,
            volume24h: volume24h,
            marketCap: nil,
            timestamp: Date(),
            rank: nil,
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

        priceCache[pair] = (priceData, Date())
        logger.info("Fetched ticker for \(upperSymbol) via Kraken (\(pair))")
        return priceData
    }

    func getHistoricalData(symbol: String, timeframe: Timeframe, periods: Int = 100) async throws -> [CandleData] {
        let upperSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let pair = try Self.normalizePair(upperSymbol)
        let requestedPeriods = max(1, periods)
        let cacheKey = "\(pair)_\(timeframe.rawValue)_\(requestedPeriods)"

        if let cached = historicalCache[cacheKey],
           Date().timeIntervalSince(cached.timestamp) < historicalCacheTimeout {
            return cached.data
        }

        let intervalMinutes = Self.krakenInterval(for: timeframe, periods: requestedPeriods)

        var components = URLComponents(string: "\(baseURL)/OHLC")
        components?.queryItems = [
            URLQueryItem(name: "pair", value: pair),
            URLQueryItem(name: "interval", value: String(intervalMinutes))
        ]
        guard let url = components?.url else {
            throw CryptoAnalysisError.networkError("Invalid Kraken OHLC URL for \(pair)")
        }

        let (data, response) = try await session.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw CryptoAnalysisError.networkError("Invalid Kraken response")
        }
        if httpResponse.statusCode == 429 {
            throw CryptoAnalysisError.rateLimitExceeded
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw CryptoAnalysisError.networkError("Kraken HTTP Error \(httpResponse.statusCode)")
        }

        let decoded: KrakenOHLCEnvelope
        do {
            decoded = try JSONDecoder().decode(KrakenOHLCEnvelope.self, from: data)
        } catch {
            throw CryptoAnalysisError.dataParsingError("Failed to decode Kraken OHLC for \(pair): \(error.localizedDescription)")
        }

        try Self.throwIfKrakenError(decoded.error, symbol: upperSymbol)

        guard let rows = decoded.candles, !rows.isEmpty else {
            throw CryptoAnalysisError.insufficientData("Kraken returned no OHLCV candles for \(upperSymbol)")
        }

        var candles: [CandleData] = []
        candles.reserveCapacity(rows.count)

        for row in rows {
            guard row.count >= 7,
                  let epoch = row[0].doubleValue,
                  let open = row[1].doubleValue,
                  let high = row[2].doubleValue,
                  let low = row[3].doubleValue,
                  let close = row[4].doubleValue,
                  let volume = row[6].doubleValue,
                  epoch.isFinite, open.isFinite, high.isFinite, low.isFinite, close.isFinite, volume.isFinite,
                  open > 0, high > 0, low > 0, close > 0, high >= low, volume >= 0
            else {
                continue
            }

            candles.append(CandleData(
                timestamp: Date(timeIntervalSince1970: epoch),
                open: open,
                high: high,
                low: low,
                close: close,
                volume: volume
            ))
        }

        candles.sort { $0.timestamp < $1.timestamp }

        let finalCandles: [CandleData]
        if timeframe == .monthly {
            finalCandles = Self.aggregateMonthly(candles)
        } else {
            finalCandles = candles
        }

        let trimmed = Array(finalCandles.suffix(requestedPeriods))
        guard !trimmed.isEmpty else {
            throw CryptoAnalysisError.insufficientData("Kraken returned no valid OHLCV candles for \(upperSymbol)")
        }

        historicalCache[cacheKey] = (trimmed, Date())
        logger.info("Retrieved \(trimmed.count) \(timeframe.rawValue) candles for \(upperSymbol) via Kraken (\(pair))")
        return trimmed
    }

    func clearCache() {
        priceCache.removeAll()
        historicalCache.removeAll()
    }

    // MARK: - Helpers

    /// Kraken supports intervals `1, 5, 15, 30, 60, 240, 1440, 10080, 21600`.
    /// For `.monthly`, daily candles cover ~24 exact calendar months when
    /// `periods <= 20`, while weekly candles cover ~13+ years for longer windows.
    static func krakenInterval(for timeframe: Timeframe, periods: Int) -> Int {
        switch timeframe {
        case .fourHour:
            return 240
        case .daily:
            return 1440
        case .weekly:
            return 10080
        case .monthly:
            return periods <= 20 ? 1440 : 10080
        }
    }

    /// Aggregates daily or weekly OHLCV candles into UTC calendar-month bars.
    static func aggregateMonthly(_ candles: [CandleData]) -> [CandleData] {
        guard !candles.isEmpty else { return [] }

        let sorted = candles.sorted { $0.timestamp < $1.timestamp }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt

        struct MonthKey: Hashable, Comparable {
            let year: Int
            let month: Int

            static func < (lhs: MonthKey, rhs: MonthKey) -> Bool {
                if lhs.year != rhs.year { return lhs.year < rhs.year }
                return lhs.month < rhs.month
            }
        }

        var buckets: [MonthKey: [CandleData]] = [:]
        for candle in sorted {
            let comps = calendar.dateComponents([.year, .month], from: candle.timestamp)
            guard let year = comps.year, let month = comps.month else { continue }
            buckets[MonthKey(year: year, month: month), default: []].append(candle)
        }

        return buckets.keys.sorted().compactMap { key in
            guard let group = buckets[key], let first = group.first, let last = group.last else {
                return nil
            }
            let monthStart = calendar.date(from: DateComponents(year: key.year, month: key.month, day: 1)) ?? first.timestamp
            let high = group.map(\.high).max() ?? first.high
            let low = group.map(\.low).min() ?? first.low
            let volume = group.reduce(0.0) { $0 + $1.volume }
            return CandleData(
                timestamp: monthStart,
                open: first.open,
                high: high,
                low: low,
                close: last.close,
                volume: volume
            )
        }
    }

    private static func throwIfKrakenError(_ errors: [String], symbol: String) throws {
        guard !errors.isEmpty else { return }
        let joined = errors.joined(separator: ", ")
        let lower = joined.lowercased()
        if lower.contains("unknown asset pair") || lower.contains("invalid asset pair") {
            throw CryptoAnalysisError.invalidSymbol("\(symbol) (not listed on Kraken USD pairs)")
        }
        if lower.contains("rate limit")
            || lower.contains("too many requests")
            || lower.contains("temporary lockout")
        {
            throw CryptoAnalysisError.rateLimitExceeded
        }
        throw CryptoAnalysisError.networkError("Kraken API error: \(joined)")
    }
}

// MARK: - Kraken JSON Models

private struct KrakenTickerEnvelope: Decodable {
    let error: [String]
    let result: [String: KrakenTickerEntry]?
}

private struct KrakenTickerEntry: Decodable {
    let c: [String]
    let v: [String]
    let p: [String]?
    let o: String
}

private struct KrakenDynamicKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue: Int) {
        nil
    }
}

private enum KrakenScalar: Decodable {
    case string(String)
    case double(Double)
    case int(Int)

    var doubleValue: Double? {
        switch self {
        case .string(let s): return Double(s)
        case .double(let d): return d
        case .int(let i): return Double(i)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intVal = try? container.decode(Int.self) {
            self = .int(intVal)
        } else if let doubleVal = try? container.decode(Double.self) {
            self = .double(doubleVal)
        } else if let stringVal = try? container.decode(String.self) {
            self = .string(stringVal)
        } else {
            throw DecodingError.typeMismatch(
                KrakenScalar.self,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected number or string in Kraken OHLC row")
            )
        }
    }
}

private struct KrakenOHLCEnvelope: Decodable {
    let error: [String]
    let candles: [[KrakenScalar]]?

    private enum CodingKeys: String, CodingKey {
        case error
        case result
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.error = try container.decode([String].self, forKey: .error)

        if container.contains(.result),
           let resultContainer = try? container.nestedContainer(keyedBy: KrakenDynamicKey.self, forKey: .result) {
            var extracted: [[KrakenScalar]]?
            for key in resultContainer.allKeys where key.stringValue != "last" {
                if let rows = try? resultContainer.decode([[KrakenScalar]].self, forKey: key) {
                    extracted = rows
                    break
                }
            }
            self.candles = extracted
        } else {
            self.candles = nil
        }
    }
}
