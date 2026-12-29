import ArgumentParser
import Foundation
import Logging

@main
struct CryptoAnalysisMCP: AsyncParsableCommand {
    /// Single source of truth for the server version.
    static let serverVersion = "1.3.4"

    static let configuration = CommandConfiguration(
        commandName: "crypto-analysis-mcp",
        abstract: "A Model Context Protocol server for cryptocurrency technical analysis",
        version: serverVersion
    )
    
    @Option(help: "Transport method")
    var transport: String = "stdio"

    @Flag(help: "Enable debug logging to stderr")
    var debug = false

    @Flag(help: ArgumentHelp("(Deprecated) No-op as of v1.3 — SDK transport is now the default. Use --use-legacy to opt out.", visibility: .hidden))
    var useSDK: Bool = false

    @Flag(help: "Use the legacy in-tree SimpleMCP transport instead of the official mcp-swift-sdk (one-release safety valve; SimpleMCP is removed in v1.4)")
    var useLegacy: Bool = false

    func run() async throws {
        // Set up logging - only if debug flag is set
        if debug {
            LoggingSystem.bootstrap { label in
                var handler = StreamLogHandler.standardError(label: label)
                handler.logLevel = .info
                return handler
            }
        } else {
            // Silent logger for production
            LoggingSystem.bootstrap { label in
                return SwiftLogNoOpLogHandler()
            }
        }
        
        let logger = Logger(label: "CryptoAnalysisMCP")
        logger.info("🚀 Starting Crypto Analysis MCP Server v\(Self.serverVersion)")

        // --use-sdk is now a no-op (SDK is the default). Keep accepting it
        // for v1.2.x backward compatibility but warn so configs get cleaned
        // up before v1.4 removes the flag entirely.
        if useSDK {
            FileHandle.standardError.write(Data(
                "warning: --use-sdk is deprecated as of v1.3.0 (SDK transport is now default). The flag is a no-op and will be removed in v1.4. Remove it from your config to silence this warning.\n".utf8
            ))
        }

        // Create the analysis handler
        let analysisHandler = CryptoAnalysisHandler()

        // Validate transport up front so `--use-legacy http` (etc.) fails fast.
        guard transport == "stdio" else {
            throw ValidationError("Unsupported transport: \(transport)")
        }

        if useLegacy {
            // Explicit opt-out to legacy SimpleMCP. Retained as a one-release
            // safety valve; SimpleMCP itself is removed in v1.4.
            let server = MCPServer(
                name: "crypto-analysis",
                version: Self.serverVersion,
                debugMode: debug
            )
            await registerTools(server: server, handler: analysisHandler)
            await registerDexPaprikaTools(server: server, handler: analysisHandler)
            logger.info("✅ Registered crypto analysis tools (legacy SimpleMCP, --use-legacy)")
            await server.runStdio()
        } else {
            // Default path: official mcp-swift-sdk.
            let bridge = MCPSDKBridge(name: "crypto-analysis", version: Self.serverVersion)
            await registerTools(server: bridge, handler: analysisHandler)
            await registerDexPaprikaTools(server: bridge, handler: analysisHandler)
            logger.info("✅ Registered crypto analysis tools via mcp-swift-sdk (default)")
            try await bridge.runStdio()
        }
    }
    
    private func registerTools(server: any ToolRegistrar, handler: CryptoAnalysisHandler) async {
        // Price tool
        await server.register(MCPTool(
            name: "get_crypto_price",
            description: "Get current price and market data for a cryptocurrency",
            inputSchema: createToolSchema(
                properties: [
                    "symbol": createProperty(
                        type: "string",
                        description: "Cryptocurrency symbol (e.g., BTC, ETH, ADA)"
                    )
                ],
                required: ["symbol"]
            )
        ) { arguments in
            await handler.getCurrentPrice(arguments: arguments)
        })
        
        // Technical indicators tool
        await server.register(MCPTool(
            name: "get_technical_indicators",
            description: "Calculate technical indicators (RSI, MACD, SMA, EMA, Bollinger Bands)",
            inputSchema: createToolSchema(
                properties: [
                    "symbol": createProperty(
                        type: "string",
                        description: "Cryptocurrency symbol"
                    ),
                    "timeframe": createProperty(
                        type: "string",
                        description: "Timeframe: 4h, daily, weekly, monthly (default: daily)"
                    ),
                    "indicators": createProperty(
                        type: "array",
                        description: "Specific indicators to calculate (optional)",
                        items: ["type": "string"]
                    )
                ],
                required: ["symbol"]
            )
        ) { arguments in
            await handler.getTechnicalIndicators(arguments: arguments)
        })
        
        // Chart patterns tool
        await server.register(MCPTool(
            name: "detect_chart_patterns",
            description: "Detect chart patterns like head & shoulders, triangles, double tops/bottoms",
            inputSchema: createToolSchema(
                properties: [
                    "symbol": createProperty(
                        type: "string",
                        description: "Cryptocurrency symbol"
                    ),
                    "timeframe": createProperty(
                        type: "string",
                        description: "Timeframe: 4h, daily, weekly, monthly (default: daily)"
                    )
                ],
                required: ["symbol"]
            )
        ) { arguments in
            await handler.detectChartPatterns(arguments: arguments)
        })
        
        // Multi-timeframe analysis tool
        await server.register(MCPTool(
            name: "multi_timeframe_analysis",
            description: "Analyze trends and signals across multiple timeframes",
            inputSchema: createToolSchema(
                properties: [
                    "symbol": createProperty(
                        type: "string",
                        description: "Cryptocurrency symbol"
                    )
                ],
                required: ["symbol"]
            )
        ) { arguments in
            await handler.getMultiTimeframeAnalysis(arguments: arguments)
        })
        
        // Trading signals tool
        await server.register(MCPTool(
            name: "get_trading_signals",
            description: "Generate buy/sell/hold signals based on technical analysis",
            inputSchema: createToolSchema(
                properties: [
                    "symbol": createProperty(
                        type: "string",
                        description: "Cryptocurrency symbol"
                    ),
                    "risk_level": createProperty(
                        type: "string",
                        description: "Risk level: conservative, moderate, aggressive (default: moderate)"
                    ),
                    "timeframe": createProperty(
                        type: "string",
                        description: "Timeframe: 4h, daily, weekly, monthly (default: daily)"
                    )
                ],
                required: ["symbol"]
            )
        ) { arguments in
            await handler.getTradingSignals(arguments: arguments)
        })
        
        // Support/Resistance tool
        await server.register(MCPTool(
            name: "get_support_resistance",
            description: "Find key support and resistance levels",
            inputSchema: createToolSchema(
                properties: [
                    "symbol": createProperty(
                        type: "string",
                        description: "Cryptocurrency symbol"
                    ),
                    "timeframe": createProperty(
                        type: "string",
                        description: "Timeframe: 4h, daily, weekly, monthly (default: daily)"
                    )
                ],
                required: ["symbol"]
            )
        ) { arguments in
            await handler.getSupportResistance(arguments: arguments)
        })
        
        // Full analysis tool
        await server.register(MCPTool(
            name: "get_full_analysis",
            description: "Get comprehensive technical analysis including all indicators, patterns, and signals",
            inputSchema: createToolSchema(
                properties: [
                    "symbol": createProperty(
                        type: "string",
                        description: "Cryptocurrency symbol"
                    ),
                    "timeframe": createProperty(
                        type: "string",
                        description: "Timeframe: 4h, daily, weekly, monthly (default: daily)"
                    ),
                    "risk_level": createProperty(
                        type: "string",
                        description: "Risk level: conservative, moderate, aggressive (default: moderate)"
                    )
                ],
                required: ["symbol"]
            )
        ) { arguments in
            await handler.getFullAnalysis(arguments: arguments)
        })

        // Batch watchlist scan tool
        await server.register(MCPTool(
            name: "scan_watchlist",
            description: "Scan a watchlist of up to 20 cryptocurrency symbols in a single call, returning a compact structured table with price, 24h change, RSI(14), trend direction, and nearest support/resistance",
            inputSchema: createToolSchema(
                properties: [
                    "symbols": createProperty(
                        type: "array",
                        description: "Array of cryptocurrency symbols to scan (1 to 20 symbols, e.g., [\"BTC\", \"ETH\", \"SOL\"])",
                        items: ["type": "string"]
                    ),
                    "timeframe": createProperty(
                        type: "string",
                        description: "Timeframe: 4h, daily, weekly, monthly (default: daily)"
                    )
                ],
                required: ["symbols"]
            )
        ) { arguments in
            await handler.scanWatchlist(arguments: arguments)
        })
    }
}

// MARK: - Crypto Analysis Handler

actor CryptoAnalysisHandler {
    private let dexProvider: DexPaprikaDataProvider
    private let fallbackProvider: FallbackDataProvider
    private let technicalAnalyzer = TechnicalAnalyzer()
    private let patternRecognizer = ChartPatternRecognizer()
    private let supportResistanceAnalyzer = SupportResistanceAnalyzer()
    private let watchlistMaxConcurrency: Int
    let logger = Logger(label: "CryptoAnalysisHandler")

    // Cache for performance
    private var analysisCache: [String: (data: AnalysisResult, timestamp: Date)] = [:]
    private let cacheTimeout: TimeInterval = 120 // 2 minutes

    init() {
        let dex = DexPaprikaDataProvider()
        self.dexProvider = dex
        self.fallbackProvider = FallbackDataProvider([
            CryptoDataProvider(),
            dex,
            KrakenDataProvider()
        ])
        self.watchlistMaxConcurrency = WatchlistScanner.defaultMaxConcurrency
    }

    /// Testable initializer allowing injected mock providers and DEX provider.
    init(
        providers: [any DataProvider],
        dexProvider: DexPaprikaDataProvider = DexPaprikaDataProvider(),
        watchlistMaxConcurrency: Int = WatchlistScanner.defaultMaxConcurrency
    ) {
        self.dexProvider = dexProvider
        self.fallbackProvider = FallbackDataProvider(providers)
        self.watchlistMaxConcurrency = max(1, watchlistMaxConcurrency)
    }

    /// Direct DEX accessor for v1.1 DexPaprika-specific tools that need
    /// pool/network methods not on the generic DataProvider protocol.
    var dexPaprikaProvider: DexPaprikaDataProvider {
        get async { dexProvider }
    }
    
    // MARK: - Tool Implementation Methods
    
    nonisolated func getCurrentPrice(arguments: sending [String: Any]) async -> sending [String: Any] {
        guard let symbol = arguments["symbol"] as? String else {
            return ["error": "Symbol is required"]
        }

        do {
            let priceResult = try await fallbackProvider.getCurrentPriceWithProvider(symbol: symbol.uppercased())
            logger.info("Retrieved price data for \(symbol) via \(priceResult.provider): $\(String(format: "%.2f", priceResult.data.price))")
            return formatPriceData(priceResult.data, provider: priceResult.provider)
        } catch {
            logger.error("Failed to get price for \(symbol): \(error)")
            return ["error": "Failed to fetch price data: \(error.localizedDescription)"]
        }
    }

    nonisolated func getTechnicalIndicators(arguments: sending [String: Any]) async -> sending [String: Any] {
        guard let symbol = arguments["symbol"] as? String else {
            return ["error": "Symbol is required"]
        }
        
        let timeframe = parseTimeframe(arguments["timeframe"] as? String)
        
        do {
            let histResult = try await fallbackProvider.getHistoricalDataWithProvider(
                symbol: symbol.uppercased(),
                timeframe: timeframe,
                periods: 200
            )
            let historicalData = histResult.candles
            
            guard !historicalData.isEmpty else {
                return ["error": "No historical data available for \(symbol)"]
            }
            
            let indicators = await technicalAnalyzer.calculateAllIndicators(data: historicalData)
            let latestIndicators = getLatestIndicatorValues(indicators)
            
            logger.info("Calculated \(indicators.count) indicators for \(symbol) via \(histResult.provider)")
            
            return [
                "symbol": symbol.uppercased(),
                "timeframe": timeframe.rawValue,
                "timestamp": ISO8601DateFormatter().string(from: Date()),
                "data_provider": histResult.provider,
                "indicators": latestIndicators,
                "data_points": historicalData.count
            ]
        } catch {
            logger.error("Failed to calculate indicators: \(error)")
            return ["error": error.localizedDescription]
        }
    }
    
    nonisolated func detectChartPatterns(arguments: sending [String: Any]) async -> sending [String: Any] {
        guard let symbol = arguments["symbol"] as? String else {
            return ["error": "Symbol is required"]
        }
        
        let timeframe = parseTimeframe(arguments["timeframe"] as? String)
        
        do {
            let histResult = try await fallbackProvider.getHistoricalDataWithProvider(
                symbol: symbol.uppercased(),
                timeframe: timeframe,
                periods: 100
            )
            let historicalData = histResult.candles
            
            guard !historicalData.isEmpty else {
                return ["error": "No historical data available for \(symbol)"]
            }
            
            let patterns = await patternRecognizer.detectPatterns(data: historicalData)
            
            logger.info("Detected \(patterns.count) patterns for \(symbol) via \(histResult.provider)")
            
            return [
                "symbol": symbol.uppercased(),
                "timeframe": timeframe.rawValue,
                "timestamp": ISO8601DateFormatter().string(from: Date()),
                "data_provider": histResult.provider,
                "patterns": patterns.map(formatPattern),
                "pattern_count": patterns.count
            ]
        } catch {
            logger.error("Failed to detect patterns: \(error)")
            return ["error": error.localizedDescription]
        }
    }
    
    nonisolated func getMultiTimeframeAnalysis(arguments: sending [String: Any]) async -> sending [String: Any] {
        guard let symbol = arguments["symbol"] as? String else {
            return ["error": "Symbol is required"]
        }
        
        var timeframeResults: [String: [String: Any]] = [:]
        var providersUsed: Set<String> = []
        let timeframes: [Timeframe] = [.fourHour, .daily, .weekly]
        
        for timeframe in timeframes {
            do {
                let histResult = try await fallbackProvider.getHistoricalDataWithProvider(
                    symbol: symbol.uppercased(),
                    timeframe: timeframe,
                    periods: 100
                )
                let data = histResult.candles
                
                if !data.isEmpty {
                    providersUsed.insert(histResult.provider)
                    let indicators = await technicalAnalyzer.calculateAllIndicators(data: data)
                    let patterns = await patternRecognizer.detectPatterns(data: data)
                    let levels = await supportResistanceAnalyzer.findKeyLevels(data: data, timeframe: timeframe)
                    
                    let (overallSignal, confidence) = await technicalAnalyzer.generateOverallSignal(indicators: indicators)
                    
                    timeframeResults[timeframe.rawValue] = [
                        "data_provider": histResult.provider,
                        "indicators": getLatestIndicatorValues(indicators),
                        "patterns": patterns.map(formatPattern),
                        "key_levels": levels.prefix(5).map(formatSupportResistance),
                        "overall_signal": overallSignal.rawValue,
                        "confidence": confidence,
                        "trend": determineTrend(from: indicators)
                    ]
                }
            } catch {
                logger.warning("Failed to analyze \(timeframe.rawValue): \(error)")
            }
        }
        
        return [
            "symbol": symbol.uppercased(),
            "timestamp": ISO8601DateFormatter().string(from: Date()),
            "data_providers": providersUsed.sorted(),
            "timeframes": timeframeResults,
            "analysis_summary": generateMultiTimeframeSummary(timeframeResults)
        ]
    }
    
    nonisolated func getTradingSignals(arguments: sending [String: Any]) async -> sending [String: Any] {
        guard let symbol = arguments["symbol"] as? String else {
            return ["error": "Symbol is required"]
        }
        
        let riskLevel = parseRiskLevel(arguments["risk_level"] as? String)
        let timeframe = parseTimeframe(arguments["timeframe"] as? String)
        
        do {
            let histResult = try await fallbackProvider.getHistoricalDataWithProvider(
                symbol: symbol.uppercased(),
                timeframe: timeframe,
                periods: 100
            )
            let data = histResult.candles
            
            let priceResult = try await fallbackProvider.getCurrentPriceWithProvider(symbol: symbol.uppercased())
            let currentPrice = priceResult.data
            let indicators = await technicalAnalyzer.calculateAllIndicators(data: data)
            let patterns = await patternRecognizer.detectPatterns(data: data)
            let levels = await supportResistanceAnalyzer.findKeyLevels(data: data)
            
            // The result dictionary is not Sendable. Build it outside this
            // actor so the `sending` return does not capture actor-isolated state.
            return await tradingSignalsJSON(
                symbol: symbol.uppercased(),
                timeframe: timeframe,
                riskLevel: riskLevel,
                indicators: indicators,
                patterns: patterns,
                levels: levels,
                currentPrice: currentPrice,
                dataProvider: histResult.provider,
                priceProvider: priceResult.provider,
                analyzer: technicalAnalyzer
            )
        } catch {
            logger.error("Failed to generate signals: \(error)")
            return ["error": error.localizedDescription]
        }
    }
    
    nonisolated func getSupportResistance(arguments: sending [String: Any]) async -> sending [String: Any] {
        guard let symbol = arguments["symbol"] as? String else {
            return ["error": "Symbol is required"]
        }
        
        let timeframe = parseTimeframe(arguments["timeframe"] as? String)
        
        do {
            let histResult = try await fallbackProvider.getHistoricalDataWithProvider(
                symbol: symbol.uppercased(),
                timeframe: timeframe,
                periods: 100
            )
            let data = histResult.candles
            
            let levels = await supportResistanceAnalyzer.findKeyLevels(data: data, timeframe: timeframe)
            let priceResult = try await fallbackProvider.getCurrentPriceWithProvider(symbol: symbol.uppercased())
            let currentPrice = priceResult.data
            
            return supportResistanceJSON(
                symbol: symbol.uppercased(),
                timeframeRaw: timeframe.rawValue,
                currentPrice: currentPrice.price,
                levels: levels,
                timestamp: ISO8601DateFormatter().string(from: Date()),
                dataProvider: histResult.provider,
                priceProvider: priceResult.provider
            )
        } catch {
            logger.error("Failed to find levels: \(error)")
            return ["error": error.localizedDescription]
        }
    }
    
    nonisolated func getFullAnalysis(arguments: sending [String: Any]) async -> sending [String: Any] {
        guard let symbol = arguments["symbol"] as? String else {
            return ["error": "Symbol is required"]
        }
        
        let timeframe = parseTimeframe(arguments["timeframe"] as? String)
        let riskLevel = parseRiskLevel(arguments["risk_level"] as? String)
        let cacheKey = "\(symbol.uppercased())_\(timeframe.rawValue)_\(riskLevel.rawValue)"
        
        // Check cache. The cache stays on the actor. This method is
        // nonisolated so its JSON result can cross into the tool closure.
        if let cached = await cachedAnalysis(for: cacheKey) {
            logger.info("Returning cached analysis for \(symbol)")
            return formatAnalysisResult(cached)
        }
        
        do {
            logger.info("Performing full analysis for \(symbol)")
            
            let priceResult = try await fallbackProvider.getCurrentPriceWithProvider(symbol: symbol.uppercased())
            let currentPrice = priceResult.data
            let histResult = try await fallbackProvider.getHistoricalDataWithProvider(
                symbol: symbol.uppercased(),
                timeframe: timeframe,
                periods: 200
            )
            let historicalData = histResult.candles
            
            // Perform all analyses
            async let indicators = technicalAnalyzer.calculateAllIndicators(data: historicalData)
            async let patterns = patternRecognizer.detectPatterns(data: historicalData)
            async let levels = supportResistanceAnalyzer.findKeyLevels(data: historicalData, timeframe: timeframe)
            
            let (calculatedIndicators, detectedPatterns, keyLevels) = await (indicators, patterns, levels)
            
            let (overallSignal, confidence) = await technicalAnalyzer.generateOverallSignal(indicators: calculatedIndicators)
            
            let analysisResult = AnalysisResult(
                symbol: symbol.uppercased(),
                timestamp: Date(),
                currentPrice: currentPrice.price,
                indicators: calculatedIndicators,
                patterns: detectedPatterns,
                supportResistance: keyLevels,
                signals: [overallSignal],
                overallSignal: overallSignal,
                confidence: confidence,
                summary: generateComprehensiveSummary(
                    symbol: symbol,
                    price: currentPrice,
                    indicators: calculatedIndicators,
                    patterns: detectedPatterns,
                    levels: keyLevels,
                    signal: overallSignal,
                    confidence: confidence
                ),
                recommendations: generateRecommendations(
                    indicators: calculatedIndicators,
                    patterns: detectedPatterns,
                    levels: keyLevels,
                    riskLevel: riskLevel
                ),
                dataProvider: histResult.provider,
                priceProvider: priceResult.provider
            )
            
            // Cache the result
            await storeAnalysis(analysisResult, for: cacheKey)
            
            logger.info("Completed full analysis for \(symbol) via \(histResult.provider)")
            
            return formatAnalysisResult(analysisResult)
        } catch {
            logger.error("Full analysis failed: \(error)")
            return ["error": error.localizedDescription]
        }
    }

    nonisolated func scanWatchlist(arguments: sending [String: Any]) async -> sending [String: Any] {
        let symbols: [String]
        switch WatchlistScanner.parseSymbols(from: arguments) {
        case .success(let parsed):
            symbols = parsed
        case .failure(let error):
            return ["error": error.message]
        }

        let timeframe = parseTimeframe(arguments["timeframe"] as? String)
        logger.info("Scanning watchlist of \(symbols.count) symbol(s) on \(timeframe.rawValue) timeframe")

        let result = await WatchlistScanner.scan(
            symbols: symbols,
            timeframe: timeframe,
            fallbackProvider: fallbackProvider,
            technicalAnalyzer: technicalAnalyzer,
            supportResistanceAnalyzer: supportResistanceAnalyzer,
            maxConcurrency: watchlistMaxConcurrency
        )

        logger.info(
            "Completed watchlist scan: \(result.succeededCount) ok, \(result.partialCount) partial, \(result.failedCount) failed"
        )

        return WatchlistScanner.formatJSON(result)
    }

    // MARK: - Helper Methods
    
    /// JSON body for `getTradingSignals`, built off the actor so Linux Swift 6
    /// can return it as `sending`.
    private nonisolated func tradingSignalsJSON(
        symbol: String,
        timeframe: Timeframe,
        riskLevel: RiskLevel,
        indicators: [IndicatorResult],
        patterns: [ChartPattern],
        levels: [SupportResistanceLevel],
        currentPrice: PriceData,
        dataProvider: String,
        priceProvider: String,
        analyzer: TechnicalAnalyzer
    ) async -> sending [String: Any] {
        let signals = await generateTradingSignals(
            analyzer: analyzer,
            indicators: indicators,
            patterns: patterns,
            levels: levels,
            currentPrice: currentPrice,
            riskLevel: riskLevel
        )
        return [
            "symbol": symbol,
            "timeframe": timeframe.rawValue,
            "risk_level": riskLevel.rawValue,
            "current_price": currentPrice.price,
            "data_provider": dataProvider,
            "price_provider": priceProvider,
            "timestamp": ISO8601DateFormatter().string(from: Date()),
            "signals": signals
        ]
    }

    /// JSON body for `getSupportResistance`, built off the actor.
    private nonisolated func supportResistanceJSON(
        symbol: String,
        timeframeRaw: String,
        currentPrice: Double,
        levels: [SupportResistanceLevel],
        timestamp: String,
        dataProvider: String,
        priceProvider: String
    ) -> sending [String: Any] {
        [
            "symbol": symbol,
            "timeframe": timeframeRaw,
            "current_price": currentPrice,
            "data_provider": dataProvider,
            "price_provider": priceProvider,
            "timestamp": timestamp,
            "support_levels": levels.filter { $0.type == .support }.map(formatSupportResistance),
            "resistance_levels": levels.filter { $0.type == .resistance }.map(formatSupportResistance),
            "nearest_support": findNearestLevel(levels.filter { $0.type == .support }, to: currentPrice) ?? NSNull(),
            "nearest_resistance": findNearestLevel(levels.filter { $0.type == .resistance }, to: currentPrice) ?? NSNull()
        ]
    }

    private nonisolated func generateTradingSignals(
        analyzer: TechnicalAnalyzer,
        indicators: [IndicatorResult],
        patterns: [ChartPattern],
        levels: [SupportResistanceLevel],
        currentPrice: PriceData,
        riskLevel: RiskLevel
    ) async -> [String: Any] {
        
        let (indicatorSignal, indicatorConfidence) = await analyzer.generateOverallSignal(indicators: indicators)
        
        // Pattern-based signals
        let recentPatterns = patterns.filter { $0.confidence >= riskLevel.signalThreshold }
        let patternSignals = recentPatterns.map { $0.type.isBullish ? TradingSignal.buy : TradingSignal.sell }
        
        // Support/Resistance signals
        let nearestSupport = findNearestLevel(levels.filter { $0.type == .support }, to: currentPrice.price)
        let nearestResistance = findNearestLevel(levels.filter { $0.type == .resistance }, to: currentPrice.price)
        
        var levelSignal = TradingSignal.hold
        if let support = nearestSupport, abs(currentPrice.price - support) / currentPrice.price < 0.02 {
            levelSignal = .buy
        } else if let resistance = nearestResistance, abs(currentPrice.price - resistance) / currentPrice.price < 0.02 {
            levelSignal = .sell
        }
        
        // Combine signals
        let allSignals = [indicatorSignal, levelSignal] + patternSignals
        let signalCounts = allSignals.reduce(into: [TradingSignal: Int]()) { counts, signal in
            counts[signal, default: 0] += 1
        }
        
        let totalSignals = allSignals.count
        let buySignals = signalCounts[.buy, default: 0] + signalCounts[.strongBuy, default: 0]
        let sellSignals = signalCounts[.sell, default: 0] + signalCounts[.strongSell, default: 0]
        
        let finalSignal: TradingSignal
        let confidence: Double
        
        if Double(buySignals) / Double(totalSignals) >= 0.6 {
            finalSignal = .buy
            confidence = Double(buySignals) / Double(totalSignals)
        } else if Double(sellSignals) / Double(totalSignals) >= 0.6 {
            finalSignal = .sell
            confidence = Double(sellSignals) / Double(totalSignals)
        } else {
            finalSignal = .hold
            confidence = 0.5
        }
        
        return [
            "primary_signal": finalSignal.rawValue,
            "confidence": confidence,
            "signal_breakdown": [
                "indicator_signal": indicatorSignal.rawValue,
                "indicator_confidence": indicatorConfidence,
                "pattern_signals": patternSignals.map { $0.rawValue },
                "level_signal": levelSignal.rawValue
            ],
            "risk_adjusted": confidence >= riskLevel.signalThreshold,
            "entry_price": currentPrice.price,
            "stop_loss": calculateStopLoss(signal: finalSignal, price: currentPrice.price, levels: levels) ?? NSNull(),
            "take_profit": calculateTakeProfit(signal: finalSignal, price: currentPrice.price, levels: levels) ?? NSNull(),
            "reasoning": generateSignalReasoning(
                signal: finalSignal,
                indicators: indicators,
                patterns: recentPatterns,
                levels: levels,
                currentPrice: currentPrice.price
            )
        ]
    }
    
    private func cachedAnalysis(for key: String) -> AnalysisResult? {
        guard let cached = analysisCache[key],
              Date().timeIntervalSince(cached.timestamp) < cacheTimeout else {
            return nil
        }
        return cached.data
    }

    private func storeAnalysis(_ result: AnalysisResult, for key: String) {
        analysisCache[key] = (result, Date())
    }

    private nonisolated func generateMultiTimeframeSummary(_ timeframeResults: [String: [String: Any]]) -> String {
        let timeframes = timeframeResults.keys.sorted()
        let summary = "Multi-timeframe analysis shows: "
        
        let summaryParts = timeframes.compactMap { timeframe -> String? in
            guard let results = timeframeResults[timeframe],
                  let trend = results["trend"] as? String,
                  let signal = results["overall_signal"] as? String else { return nil }
            
            return "\(timeframe) \(trend.lowercased()) with \(signal.lowercased()) signal"
        }
        
        return summary + summaryParts.joined(separator: ", ")
    }
}
