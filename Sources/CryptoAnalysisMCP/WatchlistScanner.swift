import Foundation

// MARK: - Watchlist Models

/// Status of a single symbol entry in a `scan_watchlist` batch response.
enum WatchlistRowStatus: String, Sendable {
    case ok
    case partial
    case error
}

/// Compact per-symbol summary produced by `WatchlistScanner`.
struct WatchlistRow: Sendable {
    let symbol: String
    let status: WatchlistRowStatus
    let price: Double?
    let changePercent24h: Double?
    let rsi14: Double?
    let trend: String?
    let nearestSupport: Double?
    let nearestResistance: Double?
    let priceProvider: String?
    let dataProvider: String?
    let error: String?
}

/// Complete batch scan result across a watchlist.
struct WatchlistScanResult: Sendable {
    let timeframe: Timeframe
    let timestamp: Date
    let rows: [WatchlistRow]

    var succeededCount: Int {
        rows.filter { $0.status == .ok }.count
    }

    var partialCount: Int {
        rows.filter { $0.status == .partial }.count
    }

    var failedCount: Int {
        rows.filter { $0.status == .error }.count
    }

    var dataProviders: [String] {
        var providers: Set<String> = []
        for row in rows {
            if let priceProvider = row.priceProvider {
                providers.insert(priceProvider)
            }
            if let dataProvider = row.dataProvider {
                providers.insert(dataProvider)
            }
        }
        return providers.sorted()
    }
}

/// Validation errors for `scan_watchlist` inputs.
enum WatchlistInputError: Error, Equatable, Sendable {
    case missingSymbols
    case invalidSymbolsType
    case emptySymbols
    case tooManySymbols(received: Int, max: Int)

    var message: String {
        switch self {
        case .missingSymbols:
            return "Symbols array is required"
        case .invalidSymbolsType:
            return "Symbols must be an array of strings"
        case .emptySymbols:
            return "At least one non-empty symbol is required"
        case .tooManySymbols(let received, let max):
            return "Watchlist cannot exceed \(max) symbols (received \(received))"
        }
    }
}

// MARK: - Watchlist Scanner

/// Scans multiple cryptocurrency symbols in a single bounded-concurrency batch,
/// returning compact structured rows plus a Markdown summary table.
enum WatchlistScanner {
    /// Hard cap on symbols per `scan_watchlist` call to protect upstream
    /// free-tier rate limits and response latency.
    static let maxSymbols = 20

    /// Default ceiling on concurrently scanned symbols. Because each symbol
    /// worker fetches price and then historical candles sequentially, total
    /// in-flight upstream HTTP requests stay <= `defaultMaxConcurrency`.
    static let defaultMaxConcurrency = 3

    /// Candle window used for RSI(14), EMA(20/50), MACD(12/26/9), and
    /// support/resistance level detection (matches single-symbol analysis tools).
    static let historicalPeriods = 100

    static let columns: [String] = [
        "symbol",
        "price",
        "change_percent_24h",
        "rsi_14",
        "trend",
        "nearest_support",
        "nearest_resistance",
        "status"
    ]

    /// Validate, trim, uppercase, and deduplicate (preserving first-seen order)
    /// the `symbols` argument from an MCP tool call.
    static func parseSymbols(from arguments: [String: Any]) -> Result<[String], WatchlistInputError> {
        guard let rawValue = arguments["symbols"] else {
            return .failure(.missingSymbols)
        }

        let rawStrings: [String]
        if let strings = rawValue as? [String] {
            rawStrings = strings
        } else if let anyArray = rawValue as? [Any] {
            if anyArray.isEmpty {
                return .failure(.emptySymbols)
            }
            var extracted: [String] = []
            extracted.reserveCapacity(anyArray.count)
            for element in anyArray {
                guard let str = element as? String else {
                    return .failure(.invalidSymbolsType)
                }
                extracted.append(str)
            }
            rawStrings = extracted
        } else {
            return .failure(.invalidSymbolsType)
        }

        if rawStrings.count > maxSymbols {
            return .failure(.tooManySymbols(received: rawStrings.count, max: maxSymbols))
        }

        var seen: Set<String> = []
        var normalized: [String] = []
        normalized.reserveCapacity(rawStrings.count)

        for entry in rawStrings {
            let symbol = entry.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !symbol.isEmpty else { continue }
            if seen.insert(symbol).inserted {
                normalized.append(symbol)
            }
        }

        guard !normalized.isEmpty else {
            return .failure(.emptySymbols)
        }

        return .success(normalized)
    }

    /// Execute a bounded-concurrency watchlist scan, preserving input symbol order
    /// and reporting per-symbol fetch failures inline without failing the batch.
    static func scan(
        symbols: [String],
        timeframe: Timeframe,
        fallbackProvider: FallbackDataProvider,
        technicalAnalyzer: TechnicalAnalyzer,
        supportResistanceAnalyzer: SupportResistanceAnalyzer,
        maxConcurrency: Int = defaultMaxConcurrency
    ) async -> WatchlistScanResult {
        guard !symbols.isEmpty else {
            return WatchlistScanResult(timeframe: timeframe, timestamp: Date(), rows: [])
        }

        let effectiveConcurrency = max(1, min(maxConcurrency, symbols.count))
        var indexedRows: [Int: WatchlistRow] = [:]
        indexedRows.reserveCapacity(symbols.count)

        await withTaskGroup(of: (Int, WatchlistRow).self) { group in
            var nextIndex = 0

            while nextIndex < effectiveConcurrency {
                let idx = nextIndex
                let symbol = symbols[idx]
                nextIndex += 1
                group.addTask {
                    let row = await scanSingleSymbol(
                        symbol: symbol,
                        timeframe: timeframe,
                        fallbackProvider: fallbackProvider,
                        technicalAnalyzer: technicalAnalyzer,
                        supportResistanceAnalyzer: supportResistanceAnalyzer
                    )
                    return (idx, row)
                }
            }

            while let (idx, row) = await group.next() {
                indexedRows[idx] = row
                if nextIndex < symbols.count {
                    let currentIdx = nextIndex
                    let symbol = symbols[currentIdx]
                    nextIndex += 1
                    group.addTask {
                        let row = await scanSingleSymbol(
                            symbol: symbol,
                            timeframe: timeframe,
                            fallbackProvider: fallbackProvider,
                            technicalAnalyzer: technicalAnalyzer,
                            supportResistanceAnalyzer: supportResistanceAnalyzer
                        )
                        return (currentIdx, row)
                    }
                }
            }
        }

        let orderedRows = (0..<symbols.count).compactMap { indexedRows[$0] }
        return WatchlistScanResult(
            timeframe: timeframe,
            timestamp: Date(),
            rows: orderedRows
        )
    }

    private static func scanSingleSymbol(
        symbol: String,
        timeframe: Timeframe,
        fallbackProvider: FallbackDataProvider,
        technicalAnalyzer: TechnicalAnalyzer,
        supportResistanceAnalyzer: SupportResistanceAnalyzer
    ) async -> WatchlistRow {
        var priceData: PriceData?
        var priceProvider: String?
        var priceError: String?
        var priceWasInvalidSymbol = false

        do {
            let result = try await fallbackProvider.getCurrentPriceWithProvider(symbol: symbol)
            priceData = result.data
            priceProvider = result.provider
        } catch let error as CryptoAnalysisError {
            if case .invalidSymbol = error {
                priceWasInvalidSymbol = true
            }
            priceError = error.localizedDescription
        } catch {
            priceError = error.localizedDescription
        }

        var candles: [CandleData]?
        var dataProvider: String?
        var historicalError: String?

        // If every configured provider rejected the symbol as invalid on the
        // price lookup, skip the redundant historical chain to save rate quota.
        if !priceWasInvalidSymbol {
            do {
                let result = try await fallbackProvider.getHistoricalDataWithProvider(
                    symbol: symbol,
                    timeframe: timeframe,
                    periods: historicalPeriods
                )
                candles = result.candles
                dataProvider = result.provider
            } catch {
                historicalError = error.localizedDescription
            }
        }

        var rsi14: Double?
        var trend: String?
        var nearestSupport: Double?
        var nearestResistance: Double?

        if let candles, !candles.isEmpty {
            let rsiResults = await technicalAnalyzer.calculateRSI(data: candles, period: 14)
            if let value = rsiResults.last?.value, value.isFinite {
                rsi14 = value
            }

            let ema20 = await technicalAnalyzer.calculateEMA(data: candles, period: 20)
            let ema50 = await technicalAnalyzer.calculateEMA(data: candles, period: 50)
            let macd = await technicalAnalyzer.calculateMACD(data: candles)
            trend = determineTrend(from: ema20 + ema50 + macd)

            let levels = await supportResistanceAnalyzer.findKeyLevels(data: candles, timeframe: timeframe)
            if let referencePrice = priceData?.price ?? candles.last?.close, referencePrice.isFinite {
                if let support = findNearestLevel(levels.filter { $0.type == .support }, to: referencePrice),
                   support.isFinite {
                    nearestSupport = support
                }
                if let resistance = findNearestLevel(levels.filter { $0.type == .resistance }, to: referencePrice),
                   resistance.isFinite {
                    nearestResistance = resistance
                }
            }
        }

        let hasPrice = priceData != nil
        let hasHistorical = (candles?.isEmpty == false)

        let status: WatchlistRowStatus
        let combinedError: String?

        switch (hasPrice, hasHistorical) {
        case (true, true):
            status = .ok
            combinedError = nil
        case (true, false):
            status = .partial
            combinedError = "Historical data unavailable: \(historicalError ?? "unknown error")"
        case (false, true):
            status = .partial
            combinedError = "Price data unavailable: \(priceError ?? "unknown error")"
        case (false, false):
            status = .error
            if priceWasInvalidSymbol {
                combinedError = priceError ?? "Invalid symbol: \(symbol)"
            } else if let pErr = priceError, let hErr = historicalError, pErr != hErr {
                combinedError = "Price: \(pErr); Historical: \(hErr)"
            } else {
                combinedError = priceError ?? historicalError ?? "Failed to fetch data for \(symbol)"
            }
        }

        return WatchlistRow(
            symbol: symbol,
            status: status,
            price: priceData?.price,
            changePercent24h: priceData?.changePercent24h,
            rsi14: rsi14,
            trend: trend,
            nearestSupport: nearestSupport,
            nearestResistance: nearestResistance,
            priceProvider: priceProvider,
            dataProvider: dataProvider,
            error: combinedError
        )
    }

    // MARK: - Formatting

    /// Format a `WatchlistScanResult` into the compact JSON payload returned by
    /// the `scan_watchlist` MCP tool.
    static func formatJSON(_ result: WatchlistScanResult) -> sending [String: Any] {
        let rowsJSON: [[String: Any]] = result.rows.map { row in
            var dict: [String: Any] = [
                "symbol": row.symbol,
                "status": row.status.rawValue
            ]

            if row.status != .error {
                dict["price"] = row.price ?? NSNull()
                dict["change_percent_24h"] = row.changePercent24h ?? NSNull()
                dict["rsi_14"] = row.rsi14 ?? NSNull()
                dict["trend"] = row.trend ?? NSNull()
                dict["nearest_support"] = row.nearestSupport ?? NSNull()
                dict["nearest_resistance"] = row.nearestResistance ?? NSNull()
                if let priceProvider = row.priceProvider {
                    dict["price_provider"] = priceProvider
                }
                if let dataProvider = row.dataProvider {
                    dict["data_provider"] = dataProvider
                }
            }

            if let error = row.error {
                dict["error"] = error
            }

            return dict
        }

        return [
            "timeframe": result.timeframe.rawValue,
            "timestamp": ISO8601DateFormatter().string(from: result.timestamp),
            "requested_count": result.rows.count,
            "succeeded_count": result.succeededCount,
            "partial_count": result.partialCount,
            "failed_count": result.failedCount,
            "data_providers": result.dataProviders,
            "columns": columns,
            "rows": rowsJSON,
            "table": formatMarkdownTable(result.rows)
        ]
    }

    /// Render a compact Markdown table suitable for direct display in LLM contexts.
    static func formatMarkdownTable(_ rows: [WatchlistRow]) -> String {
        var lines: [String] = [
            "| Symbol | Price | 24h % | RSI(14) | Trend | Support | Resistance | Status |",
            "|---|---|---|---|---|---|---|---|"
        ]
        lines.reserveCapacity(rows.count + 2)

        for row in rows {
            let priceText = row.price.map(formatCompactPrice) ?? "-"
            let changeText = row.changePercent24h.map(formatSignedPercent) ?? "-"
            let rsiText = row.rsi14.map { String(format: "%.1f", $0) } ?? "-"
            let trendText = row.trend ?? "-"
            let supportText = row.nearestSupport.map(formatCompactPrice) ?? "-"
            let resistanceText = row.nearestResistance.map(formatCompactPrice) ?? "-"

            let statusText: String
            switch row.status {
            case .ok:
                statusText = "ok"
            case .partial:
                let note = sanitizeTableCell(row.error ?? "partial data")
                statusText = "partial: \(note)"
            case .error:
                let note = sanitizeTableCell(row.error ?? "fetch failed")
                statusText = "error: \(note)"
            }

            lines.append(
                "| \(sanitizeTableCell(row.symbol)) | \(priceText) | \(changeText) | \(rsiText) | \(trendText) | \(supportText) | \(resistanceText) | \(statusText) |"
            )
        }

        return lines.joined(separator: "\n")
    }

    static func formatCompactPrice(_ price: Double) -> String {
        guard price.isFinite else { return "-" }
        let absPrice = abs(price)
        if absPrice == 0 {
            return "$0.00"
        } else if absPrice >= 10 {
            return String(format: "$%.2f", price)
        } else if absPrice >= 0.01 {
            return String(format: "$%.4f", price)
        } else {
            return String(format: "$%.8f", price)
        }
    }

    static func formatSignedPercent(_ value: Double) -> String {
        guard value.isFinite else { return "-" }
        if abs(value) < 0.005 {
            return "0.00%"
        }
        return value > 0
            ? String(format: "+%.2f%%", value)
            : String(format: "%.2f%%", value)
    }

    private static func sanitizeTableCell(_ text: String, maxLength: Int = 120) -> String {
        let collapsed = text
            .replacingOccurrences(of: "|", with: "/")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.count > maxLength else { return collapsed }
        return String(collapsed.prefix(maxLength - 1)) + "…"
    }
}
