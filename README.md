<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/logo-light.svg">
    <img src="assets/logo-light.svg" alt="CryptoAnalysisMCP Paprika Pulse logo" width="560">
  </picture>
</div>

# CryptoAnalysisMCP v1.3.5

[![Release](https://img.shields.io/github/v/release/M-Pineapple/CryptoAnalysisMCP)](https://github.com/M-Pineapple/CryptoAnalysisMCP/releases/latest)
[![M-Pineapple/CryptoAnalysisMCP MCP server](https://glama.ai/mcp/servers/M-Pineapple/CryptoAnalysisMCP/badges/score.svg)](https://glama.ai/mcp/servers/M-Pineapple/CryptoAnalysisMCP)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-000000?logo=apple&logoColor=white)](https://developer.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6.1-F05138?logo=swift&logoColor=white)](https://swift.org)
[![Licence](https://img.shields.io/github/license/M-Pineapple/CryptoAnalysisMCP?label=Licence)](LICENSE)
[![Stars](https://img.shields.io/github/stars/M-Pineapple/CryptoAnalysisMCP)](https://github.com/M-Pineapple/CryptoAnalysisMCP/stargazers)
[![Ask DeepWiki](https://img.shields.io/badge/Ask-DeepWiki-blue)](https://deepwiki.com/M-Pineapple/CryptoAnalysisMCP)
[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-support-FFDD00?logo=buymeacoffee&logoColor=black)](https://www.buymeacoffee.com/mpineapple)

**Ask your MCP client about a coin. Get live prices, RSI, support/resistance, chart patterns, and DEX pool analytics back in one call.**

Works with **Claude Desktop**, **Cursor**, **Claude Code**, and any stdio MCP host on macOS 13+ or Linux (Docker).

<div align="center">
  <img src="docs/demo-get-full-analysis.gif" alt="Simulated MCP client walkthrough: a request for a full BTC analysis returns RSI, support/resistance levels and a HOLD signal" width="880">
  <br>
  <sub>Simulated walkthrough of <code>get_full_analysis</code>. Values are illustrative. Live output uses current market data and the same fields (<code>RSI_14</code>, <code>support_resistance</code>, <code>overall_signal</code>, <code>data_provider</code>).</sub>
</div>

## Quick start

1. **Install or build**
   ```bash
   # Option A: Homebrew (macOS universal binary)
   brew install m-pineapple/tap/crypto-analysis-mcp

   # Option B: Prebuilt universal macOS binary (Apple silicon and Intel) from the release
   curl -LO https://github.com/M-Pineapple/CryptoAnalysisMCP/releases/download/v1.3.5/CryptoAnalysisMCP-v1.3.5-macos-universal.tar.gz
   tar -xzf CryptoAnalysisMCP-v1.3.5-macos-universal.tar.gz   # unpacks ./CryptoAnalysisMCP

   # Option C: Clone and build from source (macOS 13+ or Linux, Swift 6.1+)
   git clone https://github.com/M-Pineapple/CryptoAnalysisMCP.git
   cd CryptoAnalysisMCP
   ./build-release.sh
   ```
2. **Point your MCP client at the binary** (for example `~/Library/Application Support/Claude/claude_desktop_config.json`)
   ```json
   {
     "mcpServers": {
       "crypto-analysis": {
         "command": "/path/to/CryptoAnalysisMCP/crypto-analysis-mcp"
       }
     }
   }
   ```
3. **Restart your MCP client** and ask: `Give me a full analysis of BTC`

**No API key is required for core analysis.** Price and DEX queries work without a key via CoinPaprika and DexPaprika, and full OHLCV technical analysis (`4h`, `daily`, `weekly`, `monthly`) falls back automatically to Kraken's zero-key public REST API whenever CoinPaprika returns HTTP 402 or 429 on Kraken-listed USD pairs. Set an optional paid `COINPAPRIKA_API_KEY` only if you want CoinPaprika OHLCV history for coins not listed on Kraken USD spot markets. Full setup is in [Installation](#installation).

**New in v1.3.5.** `scan_watchlist` checks 1 to 20 symbols in one call and returns a compact table with price, 24h change, RSI(14), trend and the nearest support and resistance for each. Nano (`XNO`) is now recognised, and each release includes a prebuilt universal macOS binary.

**Not financial advice.** Indicators, levels, and signals are computed from public market data. They are not a recommendation to buy, sell, or hold. See the [Disclaimer](#disclaimer) and [DISCLAIMER.md](DISCLAIMER.md).

## Who is this for?

- **Swing and position traders checking setups in chat.** You want indicators, patterns, and key levels without switching tabs.
  - *"Give me a full analysis of BTC on the daily timeframe"*
  - *"Run multi-timeframe analysis on ETH"*
  - *"Find key support and resistance levels for SOL on 4h"*
  - You get back structured JSON with RSI, MACD, moving averages, Bollinger Bands, detected patterns, support/resistance levels, and the `data_provider` that supplied the candles.
- **On-chain and DEX researchers checking smaller tokens.** You need liquidity depth, pool spreads, and pool-level candlesticks across chains.
  - *"What is the liquidity for PEPE on Ethereum?"*
  - *"Compare SHIB prices across DEXes on Ethereum"*
  - *"Show me the top 10 pools by volume on Solana"*
  - You get back cross-DEX liquidity, pool volume, best/worst prices, and per-pool OHLCV data across 23+ networks via DexPaprika.
- **Developers running local MCP stacks or agent workflows.** You want a fast compiled Swift binary with strict JSON-RPC schemas and zero runtime dependencies.
  - *"Check BTC price and tell me which provider answered"*
  - *"Get conservative trading signals for LINK on the weekly chart"*
  - *"List all available DexPaprika networks"*
  - You get back deterministic JSON over stdio via the official `mcp-swift-sdk`, with stderr-only diagnostics and a container `Dockerfile` for Linux hosts.

## Disclaimer

CryptoAnalysisMCP is provided **for informational and educational purposes only**. It is **not** financial, investment, trading, or tax advice, and nothing it outputs should be treated as a recommendation to buy, sell, or hold any asset.

- Technical indicators, chart patterns, and trading signals are computed from public market data using well-known formulas. They are imperfect, can be wrong, and offer no predictive guarantee.
- Cryptocurrency markets are highly volatile. You can lose your entire investment, and more than you put in if you use leverage or margin. Never trade with money you cannot afford to lose.
- Past performance, including any examples, backtests, or sample outputs in this repository, does not predict future returns.
- The author and contributors are not licensed financial advisors. This project is not affiliated with, endorsed by, or operated by any exchange, broker, regulator, or data provider.
- Always do your own research (DYOR), consult a qualified financial professional about your specific situation, and verify any data this tool produces against an authoritative source before acting on it.
- The software is provided "as is", without warranty of any kind, per the [MIT Licence](LICENSE). The author and contributors are not liable for any losses, damages, or consequences arising from your use of this tool.

**By using CryptoAnalysisMCP you acknowledge and accept these terms.** See [DISCLAIMER.md](DISCLAIMER.md) for the full text.

## What's new in v1.3

### Batch watchlist scanning and Nano (`XNO`) mappings (v1.3.5)
- Added `scan_watchlist` (17th tool across both transports) to scan up to 20 symbols in a single bounded-concurrency call, returning compact structured rows plus a Markdown summary table (price, 24h change, RSI(14), trend, nearest support/resistance) with inline per-symbol error reporting (#25).
- Added Nano (`XNO` / `NANO`) static mappings in `CryptoDataProvider` (`xno-nano`) and Kraken pair override (`XNO` -> `NANOUSD`) in `KrakenDataProvider` (#32, #33).
- Added animated Paprika Pulse SVG logos for light and dark themes (#31) and isolated `AuthPathTests` so the full test suite passes offline on both Linux and macOS.

### Exchange fallback, safety guards, and protocol fixes (v1.3.4)
- Added `KrakenDataProvider`, a zero-key public exchange provider appended to `FallbackDataProvider` (`CoinPaprika -> DexPaprika -> Kraken`).
- Automatically resolves `4h`, `daily`, `weekly`, and UTC-aggregated `monthly` OHLCV candles from Kraken's public `/0/public/OHLC` API (and ticker fallback via `/0/public/Ticker`) when CoinPaprika returns HTTP 402 or 429.
- Added `data_provider`, `price_provider`, and `data_providers` fields to tool outputs so callers can see which provider answered.
- Fixed CoinPaprika 402 error text to reflect the free plan's roughly 1-day `/ohlcv/historical` window and note `/v1/tickers/{id}/historical?interval=1d` for 1-year close/volume history without highs and lows, plus explicit HTTP 429 handling.
- Guarded `JSONSerialization` against `NaN`, `Infinity`, and boxed `nil` optionals across both transports and added division guards in Bollinger Bands, `get_pool_ohlcv`, `compare_dex_prices`, `SupportResistanceAnalyzer`, and CoinPaprika 24h price change (#26).
- Fixed RSI to return `50.0` (hold) on flat windows and `100.0` (sell) on pure-gain windows (#27).
- Updated `MCPSDKBridge` (and `--use-legacy`) to return `isError: true` when a tool handler reports an error payload (#28).
- Added mock-transport and protocol regression suites (`ExchangeFallbackTests`, `SafetyAndProtocolTests`, and stdio `isError` coverage).

### Linux, CI, and security boundaries (v1.3.3)
- Added Linux build support and a `Dockerfile` (`swift:6.1-jammy`) for containerised stdio hosts.
- Added macOS GitHub Actions CI (`swift test` on `macos-15` with Swift 6.1) and `SECURITY.md`.
- Added prebuilt universal macOS release binaries (`arm64` + `x86_64`) and Homebrew installation.

### Default SDK transport and Swift 6.1 (v1.3.0)
- Moved from in-tree `SimpleMCP` to the official `mcp-swift-sdk` (v0.12.1) as the default stdio transport.
- Retained legacy `SimpleMCP` via `--use-legacy` as a one-release safety valve (scheduled for removal in v1.4).
- Verified byte-equivalent input schemas across both transports on all 16 tools.
- Golden-vector, timestamp-alignment, auth-path, exchange-fallback, dependency-floor, and stdio schema-parity tests cover indicator math, transport parity, and provider fallback.

Follow [@m_pineapple__](https://x.com/m_pineapple__) for updates.

## Features

> Not sure what to ask? Read the [Crypto Analysis Prompts Guide](./PROMPTS.md) for over 100 example prompts.

**Market data and fallback**
- **Three-provider fallback chain**: CoinPaprika primary, DexPaprika for DEX tokens and pool analytics, and Kraken public REST for zero-key OHLCV and ticker fallback.
- **Provider attribution**: Responses include `data_provider` (and `price_provider` or `data_providers`) showing which upstream source supplied the figures.
- **Real-time price data**: Spot prices, 24h volume, market cap, rank, percentage changes, and ATH metadata (fields vary by answering provider).
- **Dynamic symbol resolution**: Static mappings for major assets plus dynamic CoinPaprika/DexPaprika search and Kraken pair normalisation (`BTC` -> `XBTUSD`, `DOGE` -> `XDGUSD`, `MATIC` -> `POLUSD`, `RNDR` -> `RENDERUSD`, `XNO` -> `NANOUSD`).

**Technical analysis**
- **Technical indicators**: RSI, MACD, SMA, EMA, Bollinger Bands, Stochastic, Williams %R, and OBV.
- **Chart pattern detection**: Head and shoulders, inverse head and shoulders, double/triple tops and bottoms, triangles, flags, pennants, rectangles, wedges, and candlestick patterns.
- **Support and resistance levels**: Automatic key price levels, strength scores, touch counts, and nearest levels.
- **Trading signals**: Risk-adjusted `conservative`, `moderate`, and `aggressive` buy/sell/hold outputs with heuristic stop-loss and take-profit levels.
- **Multi-timeframe analysis**: Combines `4h`, `daily`, and `weekly` views in one tool call.
- **Batch watchlist scanning**: `scan_watchlist` scans up to 20 symbols in a single bounded-concurrency call and returns a compact structured table (price, 24h change, RSI, trend, nearest support/resistance) with inline per-symbol errors.

**DEX and liquidity analytics**
- **Universal DEX coverage**: 7+ million tokens across 23+ blockchains via DexPaprika with no API key.
- **Liquidity and pool analytics**: Inspect pool liquidity, 24h volume, fees, and token breakdown.
- **Cross-DEX price comparison**: Compare prices and spreads across DEXes on the same network.
- **Per-pool OHLCV**: Historical candlesticks for specific liquidity pools on `5m`, `15m`, `30m`, `1h`, `4h`, `1d`, and `1w` intervals.

## All MCP tools

All 17 tools registered by both the default `mcp-swift-sdk` transport and `--use-legacy`:

### Price and technical analysis (8 tools)

| Tool | Parameters | Purpose |
|---|---|---|
| `get_crypto_price` | `symbol` (required) | Current price, 24h change, volume, and available market metrics, plus `data_provider`. |
| `get_technical_indicators` | `symbol` (required), `timeframe` (`4h`, `daily`, `weekly`, `monthly`, default `daily`), `indicators` (optional array) | Calculate technical indicators (RSI, MACD, SMA, EMA, Bollinger Bands, Stochastic, Williams %R, OBV) and return `data_provider`. |
| `detect_chart_patterns` | `symbol` (required), `timeframe` (default `daily`) | Detect chart and candlestick patterns with confidence scores and key points. |
| `multi_timeframe_analysis` | `symbol` (required) | Run indicators, patterns, levels, and trend summary across `4h`, `daily`, and `weekly` timeframes. |
| `get_trading_signals` | `symbol` (required), `risk_level` (`conservative`, `moderate`, `aggressive`, default `moderate`), `timeframe` (default `daily`) | Generate combined buy/sell/hold signal, reasoning, and stop-loss/take-profit levels. |
| `get_support_resistance` | `symbol` (required), `timeframe` (default `daily`) | Identify active support and resistance levels and nearest bounds to current price. |
| `get_full_analysis` | `symbol` (required), `timeframe` (default `daily`), `risk_level` (default `moderate`) | Run indicators, patterns, support/resistance, signal, summary, and recommendations in one call (2-minute cache). |
| `scan_watchlist` | `symbols` (required array, 1–20 symbols), `timeframe` (default `daily`) | Scan up to 20 symbols in one bounded-concurrency call, returning compact rows and a Markdown table (price, 24h %, RSI(14), trend, nearest support/resistance) with inline per-symbol errors. |

### DEX and liquidity analytics (9 tools, via DexPaprika)

| Tool | Parameters | Purpose |
|---|---|---|
| `get_token_liquidity` | `symbol` (required), `network` (optional) | Total liquidity and top pools for a token on a specific chain or across networks. |
| `search_tokens_by_network` | `network` (required), `query` (optional), `limit` (default `20`, max `100`) | Extract and filter tokens from top volume pools on one blockchain network. |
| `compare_dex_prices` | `symbol` (required), `network` (required) | Compare prices, spreads, and liquidity for a token across DEXes on the same chain. |
| `get_network_pools` | `network` (required), `sort_by` (`volume_usd`, `liquidity_usd`, `price_change`, default `volume_usd`), `limit` (default `20`) | List top liquidity pools on a blockchain network. |
| `get_dex_info` | `network` (required) | List DEXes and protocols available on a network. |
| `get_pool_analytics` | `network` (required), `pool_address` (required) | Detailed pricing, liquidity, 24h volume, fee rate, and token breakdown for one pool. |
| `get_pool_ohlcv` | `network` (required), `pool_address` (required), `start_date` (`YYYY-MM-DD`, required), `end_date` (optional), `interval` (`5m`, `15m`, `30m`, `1h`, `4h`, `1d`, `1w`, default `1d`) | Historical OHLCV candlesticks and summary statistics for a liquidity pool. |
| `get_available_networks` | None | List all blockchain networks supported by DexPaprika. |
| `search_tokens_advanced` | `query` (required), `min_liquidity` (optional), `min_volume` (optional), `limit` (default `20`) | Cross-network token search with minimum USD liquidity and 24h volume filters. |

## Data providers and API keys

CryptoAnalysisMCP chains three providers through `FallbackDataProvider`:

| Provider | Role in chain | API key needed? | What it serves |
|---|---|---|---|
| **CoinPaprika** | 1st (primary) | Optional (`COINPAPRIKA_API_KEY`) | Live tickers (price, market cap, rank, multi-period changes, ATH). Free plan `/v1/coins/{id}/ohlcv/historical` only goes back about 1 day and returns HTTP 402 for longer windows. Paid keys switch automatically to `api-pro.coinpaprika.com` with bare `Authorization` header for longer CoinPaprika OHLCV history. |
| **DexPaprika** | 2nd (DEX fallback + 9 DEX tools) | No | Price fallback for 7+ million DEX tokens across 23+ chains, plus all DEX pool analytics and per-pool OHLCV (`get_pool_ohlcv`). Does not expose per-symbol OHLCV, so historical analysis falls through locally to Kraken with no extra network call. |
| **Kraken** | 3rd (public exchange fallback) | No | Zero-key public REST `/0/public/OHLC` (up to 720 candles per request) and `/0/public/Ticker` for Kraken-listed USD spot pairs (`BTC` -> `XBTUSD`, `DOGE` -> `XDGUSD`, `MATIC` -> `POLUSD`, `RNDR` -> `RENDERUSD`, `XNO` -> `NANOUSD`, plus standard `<SYMBOL>USD` pairs like `ETHUSD`, `SOLUSD`, `ADAUSD`, `LINKUSD`, `XRPUSD`). |

> Note on CoinPaprika's free plan: CoinPaprika's `/v1/tickers/{id}/historical?interval=1d` endpoint does cover 1 year on the free plan, returning close price and volume without highs and lows. Because technical indicators like Bollinger Bands, Stochastic, Williams %R, chart patterns, and support/resistance require full OHLCV candles (including highs and lows), CryptoAnalysisMCP uses Kraken's zero-key public OHLC feed as its automatic exchange fallback.

## Timeframes

**Technical analysis tools (`get_technical_indicators`, `detect_chart_patterns`, `get_trading_signals`, `get_support_resistance`, `get_full_analysis`, `scan_watchlist`):**
- `4h` (4-hour candles)
- `daily` (daily candles, default)
- `weekly` (weekly candles)
- `monthly` (monthly candles, aggregated on Kraken into UTC calendar-month bars from daily candles when `periods <= 20` or weekly candles when `periods > 20`)

All four timeframes work **without an API key** for Kraken-listed USD pairs via the automatic fallback, or via CoinPaprika when a paid `COINPAPRIKA_API_KEY` is configured. `multi_timeframe_analysis` analyses `4h`, `daily`, and `weekly`.

**DEX pool candlesticks (`get_pool_ohlcv` via DexPaprika, no API key required):**
- `5m`, `15m`, `30m`, `1h`, `4h`, `1d` (default), `1w`

## Risk levels

- `conservative`: stricter confirmation threshold (`0.8`)
- `moderate`: balanced threshold (`0.6`, default)
- `aggressive`: lower threshold (`0.4`), more sensitive signals

## Prerequisites

- **macOS:** macOS 13 (Ventura) or later. Prebuilt universal binaries (`arm64` + `x86_64`) are published on [GitHub Releases](https://github.com/M-Pineapple/CryptoAnalysisMCP/releases) and via Homebrew. Building from source requires Swift 6.1 or later (Xcode 16.4+).
- **Linux / Docker:** Swift 6.1+ (`swift:6.1-jammy` via the included `Dockerfile`) builds and runs the stdio server on Linux. CI runs `swift test` on `macos-15`.
- **MCP host:** Claude Desktop, Cursor, Claude Code, or any stdio-compatible MCP client.

## Installation

### 1. Install the binary

**Homebrew (macOS):**
```bash
brew install m-pineapple/tap/crypto-analysis-mcp
```

**Build from source (macOS 13+ or Linux, Swift 6.1+):**
```bash
git clone https://github.com/M-Pineapple/CryptoAnalysisMCP.git
cd CryptoAnalysisMCP
./build-release.sh
```

Or copy the built binary onto your `PATH`:
```bash
sudo cp ./.build/release/CryptoAnalysisMCP /usr/local/bin/crypto-analysis-mcp
```

**Docker (Linux container):**
```bash
docker build -t crypto-analysis-mcp .
docker run -i --rm crypto-analysis-mcp
```

### 2. Configure your MCP host

Replace `/path/to/crypto-analysis-mcp` with the absolute path to your binary (for example `/opt/homebrew/bin/crypto-analysis-mcp` or `/path/to/CryptoAnalysisMCP/crypto-analysis-mcp`). Omit the `env` block unless you have a paid `COINPAPRIKA_API_KEY`.

**Claude Desktop** (`~/Library/Application Support/Claude/claude_desktop_config.json`):
```json
{
  "mcpServers": {
    "crypto-analysis": {
      "command": "/path/to/crypto-analysis-mcp"
    }
  }
}
```

**Cursor** (`.cursor/mcp.json` or `~/.cursor/mcp.json`):
```json
{
  "mcpServers": {
    "crypto-analysis": {
      "command": "/path/to/crypto-analysis-mcp"
    }
  }
}
```

**Claude Code:**
```bash
claude mcp add crypto-analysis /path/to/crypto-analysis-mcp
```

**Optional paid CoinPaprika API key:**
Add `"env": { "COINPAPRIKA_API_KEY": "your-paid-api-key" }` inside the server object above if you need CoinPaprika Pro OHLCV windows for coins not listed on Kraken USD spot markets. When set, the server automatically sends requests to `api-pro.coinpaprika.com` with the bare `Authorization` header.

> As of v1.3.0 the server runs on the official [`mcp-swift-sdk`](https://github.com/modelcontextprotocol/swift-sdk) transport by default. To opt back into the legacy `SimpleMCP` transport (one-release safety valve, removed in v1.4), pass `"args": ["--use-legacy"]` in your host config.

## Example workflow

1. **You ask:** *"Give me a full analysis of BTC on the 4h timeframe with moderate risk."*
2. **Your MCP host calls:** `get_full_analysis` with `{"symbol": "BTC", "timeframe": "4h", "risk_level": "moderate"}`.
3. **Under the hood:** CoinPaprika returns the live BTC quote (`price_provider: "CoinPaprika"`). If no paid key is set, CoinPaprika's `/ohlcv/historical` returns HTTP 402, DexPaprika defers per-symbol OHLCV, and Kraken serves 200 real `4h` candles for `XBTUSD` (`data_provider: "Kraken"`).
4. **You get back:** Current price, latest RSI/MACD/SMA/EMA/Bollinger/Stochastic/Williams %R/OBV values, detected chart patterns, support and resistance levels, overall signal, confidence score, and both `price_provider` and `data_provider`.

More examples are in [EXAMPLES.md](./EXAMPLES.md), [QUICK_REFERENCE.md](./QUICK_REFERENCE.md), and [PROMPTS.md](./PROMPTS.md).

## Configuration

### Transport

CryptoAnalysisMCP v1.3+ runs on the official `mcp-swift-sdk` (v0.12.1) by default.
A legacy in-tree `SimpleMCP` transport is retained for one release as an opt-out:

- **Default (recommended):** no flag needed.
- **Opt out:** pass `"args": ["--use-legacy"]` in your MCP client config.
- **`--use-sdk`:** accepted as a no-op for v1.2.x backward compatibility, emitting a deprecation warning to stderr. Removed in v1.4.
- **`--debug`:** enables info-level diagnostic logging to stderr (stdout stays strictly JSON-RPC).

Both transports expose the same 17 tools with byte-equivalent input schemas, verified by `StdioIntegrationTests.schemaParityAcrossTransports`. Wire-format differences:

- The SDK serialises JSON with sorted keys.
- The SDK emits `"description": null` for tools without a description, while the legacy path omits the key.

## Frequently asked questions

### Do I need a paid API key to use this MCP?

No. Core analysis works without any API key:

- **Live prices and market metadata:** CoinPaprika public tickers (major coins), DexPaprika (7+ million DEX tokens), and Kraken ticker fallback.
- **Technical analysis (`4h`, `daily`, `weekly`, `monthly`):** Automatic zero-key fallback to Kraken's public `/0/public/OHLC` API for Kraken-listed USD pairs (BTC, ETH, SOL, ADA, DOT, LINK, XRP, DOGE, AVAX, UNI, LTC, NEAR, AAVE, SUI, APT, ARB, OP, and more).
- **DEX liquidity, price comparison, and per-pool OHLCV:** DexPaprika with no API key.

A paid [CoinPaprika API key](https://coinpaprika.com/api/) (`COINPAPRIKA_API_KEY`) is optional and only needed if you want CoinPaprika OHLCV history for coins that do not trade as USD spot pairs on Kraken, or higher CoinPaprika request limits.

### Why did CoinPaprika return 402 Payment Required?

CoinPaprika's free plan limits `/v1/coins/{id}/ohlcv/historical` to roughly 1 day of history, returning HTTP 402 Payment Required for longer windows even on the `daily` timeframe. (CoinPaprika's `/v1/tickers/{id}/historical?interval=1d` goes back 1 year on the free plan, with close price and volume only, no highs or lows.)

As of v1.3.4, CryptoAnalysisMCP handles HTTP 402 and 429 from CoinPaprika by automatically falling back to Kraken's public OHLCV API and reporting `"data_provider": "Kraken"` in the response. You only see an end-to-end failure if the requested coin is not listed as a USD pair on Kraken, in which case you can either set a paid `COINPAPRIKA_API_KEY` or inspect its on-chain pool via `get_pool_ohlcv`.

### Can I add another data provider?

Yes. `DataProvider` (`Sources/CryptoAnalysisMCP/DataProvider.swift`) is a small protocol (`providerName`, `getCurrentPrice`, `getHistoricalData`) composed by `FallbackDataProvider`. You can implement another exchange or market-data provider and plug it into the fallback chain. Open an issue or PR to propose one.

### How often does the data update?

Upstream data is fetched live on demand and cached in memory to avoid unnecessary API calls:
- **Price cache:** 60 seconds per provider.
- **Historical OHLCV cache:** 5 minutes per provider.
- **Full analysis cache:** 2 minutes per symbol, timeframe, and risk level.

### Is my API key secure?

Yes. If you configure `COINPAPRIKA_API_KEY`:
- It is only read from environment variables, never hardcoded or accepted as an MCP tool argument.
- It is never logged or written to stdout.
- It is sent only to `api-pro.coinpaprika.com` as the `Authorization` header.

See [SECURITY.md](SECURITY.md) for security boundaries and private vulnerability reporting.

### How accurate are the trading signals?

Trading signals are for informational and educational purposes only. See the [Disclaimer](#disclaimer) and [DISCLAIMER.md](DISCLAIMER.md). Indicators and pattern heuristics describe past price action and carry no predictive guarantee.

## Roadmap

### v1.4 (Planned)
- Remove legacy `SimpleMCP` transport (`mcp-swift-sdk` becomes the sole transport).

Want to suggest a feature? [Open an issue](https://github.com/M-Pineapple/CryptoAnalysisMCP/issues) on GitHub.

## Development

### Building from source

```bash
# Clone the repository
git clone https://github.com/M-Pineapple/CryptoAnalysisMCP.git
cd CryptoAnalysisMCP

# Build debug version
swift build

# Build release version
swift build -c release

# Run tests (run swift build first so StdioIntegrationTests finds the debug binary)
swift test
```

### Project structure

```
CryptoAnalysisMCP/
├── assets/
│   ├── logo-dark.svg                       # Animated Paprika Pulse README logo (dark mode)
│   ├── logo-light.svg                      # Animated Paprika Pulse README logo (light mode)
│   └── icon.svg                            # Standalone square Paprika Pulse icon
├── Sources/
│   └── CryptoAnalysisMCP/
│       ├── Main.swift                      # Entry point, CLI flags, core tool handlers
│       ├── MCPSDKBridge.swift              # Default mcp-swift-sdk transport bridge
│       ├── SimpleMCP.swift                 # Legacy stdio transport (--use-legacy, removed in v1.4)
│       ├── DataProvider.swift              # Pluggable DataProvider protocol
│       ├── FallbackDataProvider.swift      # Ordered fallback chain with provider attribution
│       ├── CryptoDataProvider.swift        # CoinPaprika API provider
│       ├── DexPaprikaDataProvider.swift    # DexPaprika API provider
│       ├── DexPaprikaAdvanced.swift        # Extended DexPaprika pool & analytics methods
│       ├── DexPaprikaTools.swift           # DexPaprika MCP tool registrations & handlers
│       ├── KrakenDataProvider.swift        # Zero-key Kraken public REST OHLCV & ticker provider
│       ├── TechnicalAnalyzer.swift         # Indicator calculations
│       ├── ChartPatternRecognizer.swift    # Chart and candlestick pattern detection
│       ├── SupportResistanceAnalyzer.swift # Support/resistance level detection
│       ├── AnalysisFormatters.swift        # JSON response formatting & timeframe parsing
│       └── Models.swift                    # Core data models & errors
├── Tests/
│   └── CryptoAnalysisMCPTests/
│       ├── AuthPathTests.swift             # CoinPaprika free/paid host & auth header tests
│       ├── ExchangeFallbackTests.swift     # Kraken fallback, 402/429, & provider metadata tests
│       ├── SafetyAndProtocolTests.swift    # NaN/Infinity JSON guard, RSI edge cases, & isError tests
│       ├── GoldenVectorTests.swift         # Indicator math & timestamp alignment tests
│       ├── DependencyFloorTests.swift      # Minimum safe dependency floor guard
│       ├── StdioIntegrationTests.swift     # End-to-end stdio & schema-parity tests
│       └── CryptoAnalysisMCPTests.swift    # Core model & analyser tests
├── Dockerfile                              # Linux swift:6.1-jammy container build
├── Package.swift                           # Swift 6.1 package manifest
├── SECURITY.md                             # Security boundaries & vulnerability reporting
└── README.md                               # This file
```

## Contributing

Contributions are welcome. Please open an issue or submit a pull request:

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/your-change`)
3. Commit your changes
4. Push the branch and open a pull request

## Licence

This project is licensed under the MIT Licence. See the [LICENSE](LICENSE) file for details. Provided "as is", without warranty or support obligation. Report security issues privately via [SECURITY.md](SECURITY.md).

## Acknowledgements

- Built with Swift and the [Model Context Protocol](https://modelcontextprotocol.io/) (`mcp-swift-sdk`)
- Market data via CoinPaprika, DexPaprika, and Kraken public REST APIs
- Special thanks to [@donbagger](https://github.com/donbagger) and the CoinPaprika team for upstream API guidance

## Troubleshooting

### MCP not appearing in your host

1. Ensure the path in your MCP config is absolute.
2. Check that the binary is executable: `chmod +x crypto-analysis-mcp`.
3. Restart your MCP client after configuration changes.
4. Run with `--debug` to inspect stderr logs if startup fails.

### All providers failed for a symbol

- Major coins listed as USD spot pairs on Kraken fall back automatically when CoinPaprika returns 402 or 429.
- If a coin is not listed on Kraken USD pairs and you do not have a paid `COINPAPRIKA_API_KEY`, CoinPaprika's free `/ohlcv/historical` window is limited to about 1 day. For on-chain DEX tokens, use `get_token_liquidity` or `get_network_pools` to find a pool address, then call `get_pool_ohlcv`.

### Build issues

1. Ensure Swift 6.1+ is installed: `swift --version`
2. Clean the build: `swift package clean`
3. Rebuild: `swift build -c release`

## 💖 Support This Project

If this saves you time, a star helps others find it.

If CryptoAnalysisMCP has helped your crypto analysis workflow or saved you time with technical indicators, consider supporting its development:

<a href="https://www.buymeacoffee.com/mpineapple" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy Me A Coffee" style="height: 60px !important;width: 217px !important;" ></a>

Your support helps me:
* Maintain and improve CryptoAnalysisMCP with new features
* Keep the project open-source and free for everyone
* Dedicate more time to addressing user requests and bug fixes
* Explore new indicators and analysis techniques

Thank you for considering supporting my work!

## More MCP servers by M-Pineapple

- [Dev Project Coordinator](https://github.com/M-Pineapple/Dev-Project-Coordinator). Local desk for AI agents to track coding and non-coding projects, with Analytics and Kanban views.
- [Warp Command Runner](https://github.com/M-Pineapple/warp-command-runner). Run terminal commands from any MCP host into Warp.
- [Msty Admin MCP](https://github.com/M-Pineapple/msty-admin-mcp). Administer Msty Studio from an MCP client.
- [Member Berries](https://github.com/M-Pineapple/member-berries-apple-mcp). Calendar, Notes and Reminders on macOS with a local day memory.
- [SeaShell](https://github.com/M-Pineapple/seashell). Bridge Wave Terminal, Claude Desktop and Claude Code sessions.
- [TextEdit MCP](https://github.com/M-Pineapple/TextEdit-MCP). Create RTF documents for macOS TextEdit.
- [HubSpot Auditor](https://github.com/M-Pineapple/hubspot-auditor). Read-only scored audit of a HubSpot portal.

## Support

For issues, questions, or suggestions, please open an issue on GitHub.

## Connect

Follow for updates and crypto analysis notes:
- Twitter/X: [@m_pineapple__](https://x.com/m_pineapple__)
- GitHub: [@M-Pineapple](https://github.com/M-Pineapple)

---

Made with ❤️ by 🍍
