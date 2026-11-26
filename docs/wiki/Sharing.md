# Sharing a snapshot

Share a snapshot, not a stream. A share card is a frozen picture of one thing Tokenmeter shows, made to post on X, Bluesky, Mastodon, Discord or anywhere else. Tokenmeter never posts or uploads it: you copy the image, save it, or hand it to your system's share sheet.

Since 0.8.55 the service makes the cards; the buttons that open the Share sheet on Linux, the web viewer and the Mac come in the next versions.

## What a card can hold

Each card lists its fields with a box. Untick one and it leaves the picture and the file.

| Card | Made from | Fields |
| --- | --- | --- |
| Machine Room | the campus, live or a replayed moment | machines (shown by their hardware unless you tick names), engines and models, tokens a second, requests answered and waiting, power and temperature |
| Speed | the Performance page over a range | writing speed, first token (typical and slow), prompt reading, prompt cache share, tokens per watt-hour, speed by day |
| Machine | a Monitor machine card | hardware, GPU and memory bars, power, throughput, tokens per watt-hour, models running |
| Inference server | a Monitor server card | model, engine and version, generation and prompt speed, first token, tokens written, cache share, requests served (off by default), model memory |

Every figure keeps its grade (measured, timed, averaged, calculated, declared, inferred), and the card's footer names the grades on it.

## What a card never holds

There is no box for these:

- addresses, host names and ports
- folders and file paths
- agent, session, tool and MCP server names
- prompts and replies (Tokenmeter never stores them anyway)
- single requests and their times
- the time of day (a card can carry the day)
- anything live: a card is a picture, never a link back to your machine

A card is built from a list of allowed fields, not by deleting things from a page, so a figure added to Tokenmeter later stays off every card until it is added to the list on purpose.

**Machine names** are off by default: a machine is shown by its hardware ("Ryzen 9 7950X + RTX 4090", "M3 Ultra"). **Model names** are on; untick them and a model is shown by its size ("a 30B model").

## The leak check

Before a card is given out, the service looks through everything on it (and, for the Machine Room, everything in the picture's scene) for this machine's own private names: its host name, your login and home folder, the addresses and names of your connected machines, server addresses, client names you typed yourself and MCP server names. It also looks for anything shaped like an IP address, a port, a home folder or a `.local` name. A card with any of these comes back with them listed under `leaks`, and the apps won't save it.

Product names are not private: a machine called "studio" is not found in "LM Studio" or "Mac Studio", and well-known agents (Claude Code, Codex, Open WebUI, Zed, oh-my-pi…) keep their names.

## From the command line

`GET /share/card` on the status port answers a card as JSON:

```sh
curl -s 'http://127.0.0.1:7733/share/card?kind=machine'
curl -s 'http://127.0.0.1:7733/share/card?kind=server&server=<id from /status>&off=date,modelNames&size=square'
curl -s 'http://127.0.0.1:7733/share/card?kind=room&on=machineNames'
curl -s 'http://127.0.0.1:7733/share/card?kind=speed&range=last7Days'
```

- `kind`: `room`, `speed`, `machine` or `server`
- `off`, `on`: field ids to leave out or tick (`machineNames`, `modelNames`, `date`, `power`, `requests`…)
- `size`: `wide` (1600×900, the default), `square` (1080×1080) or `tall` (1080×1350)
- `range` for Speed: `all`, `thisMonth`, `last30Days`, `last7Days`, `last3Days`, `today`
- `machine` for Machine (`here` or a connected machine's address), `server` for Inference server, `at` for a replayed Machine Room moment

The answer is `{"card": …, "scene": …}`: `fields` lists every box with what it holds now, `leaks` is empty when the card is clean. A paired [viewer](Mesh.md) may ask too, but can't tick machine names, client names or request counts.
