# Spend

Since 0.8.86 Tokenmeter keeps an hourly cost ledger, and since 0.8.87 it alerts when spending jumps: for every hour, key, model and server, the requests, the tokens, and two kinds of money that are never added together.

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

## Cost alerts

| Rule | Fires when | Severity |
| --- | --- | --- |
| Spike | This hour so far, or the last, is at least 3× the key's usual, at least $1 above it, over 10 requests or more | Warning |
| New key spending | A key first seen this hour or the last spends over $5 | Warning |
| Daily cap | A cap you set ("ci-bot: $20 a day") reaches 80%, then 100% | Warning, then Critical |

A key's money is what was reported where an engine said, else what it would cost. **Usual** is the median of the same hour of the week over the last 4 weeks (an hour with no use counts as $0) when at least 2 of them had use; with less history, the median of every hour with use in the last 7 days. 2×, 3× and 5× are offered, and the floors can be changed: `tokenmeter spend rules --factor 5 --floor 2 --new-key 10`, or `--alert off`.

Tokenmeter can't stop spending, so a cap only warns, and the alert says so: for a hard stop, set `max_budget` on the key in LiteLLM. Set one with **Daily Cap** under the card or `tokenmeter spend cap ci-bot 20` (0 removes it).

### Why it jumped

Each spike is split into factors that multiply to the whole jump, from what the ledger already holds:

> ci-bot spent $6.40 this hour so far, 3.4× its usual $1.90.
> more requests 2.1× · more tokens a request 1.6× · price, cache and model mix 1.0×
> prompts longer (1.7×); cache hits lost: 12% of the prompt read from cache, usually 48%; 78% on claude-sonnet-5.5

The last factor is what is left once requests and tokens are taken out: a different model, a price change, or fewer cache hits. A price change for a model in use is named when OpenRouter's daily list brings one. Each notice is also an Insights finding with these factors as its evidence, goes wherever [your alerts go](Alerts.md), within the rate limit and through the mesh's sender, and the all clear follows when it is over.

## Where it shows

- **Usage › Spend by Key** on the Mac, KDE and the web dashboard: the last 24 hours, by key or by model, Spent and Would Cost side by side, what the rules found with its factors, and on the Mac and KDE the daily caps and the spike rule.
- **Insights**: each spike, new key or cap reached is a finding. The MCP `insights` tool's answer ends with the day's spend by key.
- `tokenmeter spend [--hours 24] [--by key|model]`, `tokenmeter spend name <key> <name>`, `tokenmeter spend cap <key> <dollars>` and `tokenmeter spend rules`.
- `GET /spend?hours=24&by=key|model` (viewers may read it) and `POST /spend` `{"action": "name", "key", "name"}`, `{"action": "cap", "key", "dollars"}` or `{"action": "rules", "factor"?, "floor"?, "newKey"?, "alert"?}`. See [Status endpoint](Status-Endpoint.md).
