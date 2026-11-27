# Spend

Since 0.8.86 Tokenmeter keeps an hourly cost ledger: for every hour, key, model and server, the requests, the tokens, and two kinds of money that are never added together.

| Kind | Where it comes from | Example |
| --- | --- | --- |
| **Spent** (reported) | The engine's own figure: LiteLLM's `spend` on each row of its spend logs. Real money for cloud models behind it. | ci-bot spent $14.20 on claude-sonnet in the last 24 hours |
| **Would cost** (calculated) | Your local models' tokens at their cloud twin's price, as the [Usage page](Features.md#usage) finds it on OpenRouter | qwen3-coder-30b would have cost $6.87 from an API |

A request an engine reported at $0 (a local model behind LiteLLM) still gets a Would Cost. Nothing is sent to an engine to measure any of this: the ledger is made from the request log.

![Spend by Key on KDE](../images/linux-spend-by-key.png)

## What a key is

- **LiteLLM**: the key's alias, else `key` and the last 6 characters of LiteLLM's own hash of it (`key fe6b4b`).
- **Engine Proxy**: `key` and the first 8 hex digits of the SHA-256 of the key the client sent (`Authorization: Bearer …` or `x-api-key`), such as `key 3f9a2c1b`. The key itself is never kept, written or shown.
- Otherwise the client's name, as the proxy or an agent reporter gives it, then **Unidentified**.

Name a key so it reads as who it is: **Name a Key** under the card, or `tokenmeter spend name "key 3f9a2c1b" CI bot`. An empty name forgets it.

## The ledger

Each hour is closed five minutes after it ends, so LiteLLM's late rows and the proxy's timings still count, and kept for 90 days in `spend-ledger.json`. The hour running now is added up live. Each closed hour keeps the price it was costed at, so a later price change never rewrites it. The first time, the ledger is filled from the request log's last 90 days at today's prices.

OpenRouter's prices are fetched at most once a day (the service checks hourly). When one changes for a model the ledger used in the last 30 days, the change is noted and shown under the card for a week.

The ledger is this machine's: on a [mesh](Mesh.md) each member keeps its own, for the requests its service saw.

## Where it shows

- **Usage › Spend by Key** on the Mac, KDE and the web dashboard: the last 24 hours, by key or by model, Spent and Would Cost side by side.
- `tokenmeter spend [--hours 24] [--by key|model]`, and `tokenmeter spend name <key> <name>`.
- `GET /spend?hours=24&by=key|model` (viewers may read it) and `POST /spend` `{"action": "name", "key", "name"}`. See [Status endpoint](Status-Endpoint.md).
