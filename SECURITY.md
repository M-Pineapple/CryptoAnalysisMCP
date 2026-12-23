# Security

CryptoAnalysisMCP is a read-only MCP server that queries CoinPaprika, DexPaprika, and Kraken public market endpoints. It never places trades, signs transactions, or accesses exchange accounts or wallets.

## API key handling

- Supply `COINPAPRIKA_API_KEY` through environment variables or your local MCP host configuration only.
- Never pass API keys as MCP tool arguments or commit them to version control.
- Diagnostics are written to `stderr` only so the `stdout` MCP wire stays clean.

## Reporting a vulnerability

Use GitHub's private advisory form:

https://github.com/M-Pineapple/CryptoAnalysisMCP/security/advisories/new

Do not open a public issue for a vulnerability.
