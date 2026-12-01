# Sharing a snapshot

Share a snapshot, not a stream. A share card is a frozen picture of one thing Tokenmeter shows, made to post on X, Bluesky, Mastodon, Discord or anywhere else. Tokenmeter never posts or uploads it: you copy the image, save it, or hand it to your system's share sheet.

Since 0.8.55 the service makes the cards. Since 0.8.58 the Linux app and the web viewer have **Share** buttons, and since 0.8.63 the Mac app too. All three draw the card with the same painter, so it looks the same from each.

## The Share sheet

![The Share sheet with a Machine Room card](../images/share-sheet.png)

A **Share** button opens the sheet with the picture as it will be posted, and beside it:

- the size: **Wide 16:9** (1600×900, for X, Bluesky and Mastodon), **Square** (1080×1080) or **Tall 4:5** (1080×1350, for Instagram)
- the span of days, for cards that cover one (Speed, Usage, the cloud): All, This Month, Last 30 Days, Last 7 Days, Last 3 Days, Today
- a box for each field on the card, with what it holds now. Untick one and it leaves the picture. Each kind of card remembers its boxes and the size, so the next machine card starts the way you left the last one
- the card is only as big as what it shows: untick tokens by day and the models, and the bottom of the card moves up to the last tile instead of leaving an empty band; untick the chart on a wide Speed card, and its right edge moves in to the figures. The width and height are the size's at most, never so narrow that the title or the footer is cut, and the same in the PNG, GIF, video and page. The Machine Room, Topology and Performance cards spread over whatever they have, so they keep their width (and the Machine Room its height)
- what never goes on a card, and the result of the leak check. A card that holds a private name can't be saved until the field that holds it is unticked

Then:

- **Save PNG** keeps the picture, at twice the preview's size. On Linux and the Mac it goes to `Pictures/Tokenmeter`; in a browser, to your downloads
- **Copy Image** puts it on the clipboard, to paste into a post (Linux, the Mac, and browsers that allow it)
- **Save Page** (since 0.8.74) keeps the card as one HTML file (Linux, the Mac and the web viewer in a browser): the picture, its figures written out as text for anyone who can't see the picture, and the card itself in the page's head, so a friend's Tokenmeter can read it back like a PNG. Nothing on the page loads or runs: no scripts, no fonts or images from anywhere, no link back to your machine. Put it on your own website, or send it
- **Share…** hands it to the system's share menu (on the Mac once the picture is saved, then **Show in Finder** too) or the phone's share sheet (the web viewer on a phone, or the Android app)

A saved picture carries the card's own fields inside it, as a PNG text chunk named `tokenmeter-share`, so a friend's Tokenmeter can read the figures back. It holds exactly what the picture shows and nothing else.

### Moving cards

Since 0.8.66 the Machine Room and Gizmo cards can also be saved moving: six seconds that start over, with the campus's fans, dots and Gizmo moving as they do on the page. Every figure stays the frozen card's; only what already moves on the page moves. Pick **Picture**, **GIF** or **Video** above the boxes:

| | GIF (800×450 for a wide card, 12.5 frames a second) | Video (MP4, H.264, 1600×900, 30 frames a second) |
| --- | --- | --- |
| Linux app | yes | no |
| Mac app | yes | yes |
| Web viewer and the Android app | yes | where the browser can make H.264 video (Chrome, Edge, Safari 16.4 and later; most Android phones) |

GIF plays everywhere, including where a post doesn't take video; the MP4 is sharper and smaller for the same six seconds. Neither carries the card's text inside it, so a friend comparing cards needs the PNG. **Copy Image** copies only the still picture. On Android a video is saved in `Movies/Tokenmeter`.

Where the buttons are:

| Card | Linux app | Mac app (since 0.8.63) | Web viewer |
| --- | --- | --- | --- |
| Machine Room | beside **Motion**, the campus now or at the replayed moment | beside **Motion**, the same | the Machine Room's title |
| Speed | **Share Speed** on Performance, over the range picked there | **Share Speed** beside the ranges on Performance | **Share Speed** on Usage |
| Machine | each machine card on Monitor | each card under Machines on Monitor | each machine on Monitor, and a machine's own page |
| Inference server | each server card on Monitor while it is online, this computer's and a connected machine's, and on a shared engine's page | each server card on Monitor, a connected machine's while it is online, and on a shared engine's page | each online server on Monitor, this machine's and a connected machine's |
| Usage | **Share** beside the ranges on Usage, for the range and machines picked there (since 0.8.62) | **Share** beside the machine picker on Usage | **Share** on Usage |
| Week in Review | **Week in Review** beside the ranges on Usage: the last seven days whatever range the page shows, with tokens, the busiest model, tokens per watt-hour, Gizmo's level and a bar for each day | **Week in Review** beside the machine picker on Usage | **Week in Review** on Usage |
| The cloud | beside **On a Cloud API** on Usage (since 0.8.62) | beside **On a Cloud API** on Usage | the cloud heading on Usage |
| Gizmo | beside Gizmo's name on its page (since 0.8.62) | beside **GIZMO** on its page | **Share Gizmo** on Usage |
| Topology | the Machine Room's **Share** while the Topology lens shows (since 0.8.68) | the same | not yet |
| Performance | the Machine Room's **Share** while the Performance lens shows, now or at the replayed moment (since 0.8.68) | the same | not yet |
| Why Was It Slow? | **Share** on **Why Is It Slow?** on a machine's page, while it found something (since 0.8.70) | the same, on the machine's page | not yet |
| Machine Cup | **Share** beside the Machine Cup's score on the Gizmo page (since 0.8.70) | the same | not yet |
| On Battery | **Share On Battery** beside the ranges on Usage, once the machine has run unplugged (since 0.8.71) | the same | not yet |
| Standard Run v1 | **Share** on a run in the Tuning Lab made as Standard Run v1 (since 0.8.71; new runs use Standard Runs) | the same | not yet |
| Standard Run | **Export PNG** on a run opened in the Tuning Lab's Standard Run History (since 0.8.90) | **Export PNG** on a run under Standard Runs (`#/bench`) | not yet |

## What a card can hold

Each card lists its fields with a box. Untick one and it leaves the picture and the file.

| Card | Made from | Fields |
| --- | --- | --- |
| Machine Room | the campus, live or a replayed moment | machines (shown by their hardware unless you tick names), engines and models, tokens a second, requests answered and waiting, power and temperature |
| Speed | the Performance page over a range | writing speed, first token (typical and slow), prompt reading, prompt cache share, tokens per watt-hour, speed by day. No hardware, since the models may run on other machines than the one sharing |
| Machine | a Monitor machine card | hardware, GPU and memory bars, power, throughput, tokens per watt-hour, models running |
| Inference server | a Monitor server card | model, engine and version, generation and prompt speed, first token, tokens written, cache share, requests served (off by default), model memory |
| Usage | the Usage page's top tiles over a range | tokens, requests, prompt cache, streak (now and longest), busiest day, tokens by day, the top models. Clients are never named |
| What the cloud would have charged | the Usage page's cloud costs over a range | the cost on a cloud API (the model picked on the Usage page), your models on their cloud twins, model by model |
| Gizmo | the Gizmo page | input today, output today, lifetime tokens, gold today (off by default), what Gizmo says, and Gizmo itself in its outfit |
| Topology | the Machine Room's Topology lens, the last 24 hours | clients, the Engine Proxy, engines and models, the lines as they were seen (reported, timed or declared). Known apps and agents (Claude Code, Open WebUI, Zed, Codex…) keep their names; a client name you typed yourself is "Client 1" unless you tick **Your own client names**. Machines are "Machine 1", "Machine 2" unless you tick their names. Request counts are off by default; ports never show |
| Why Was It Slow? | the Doctor's most serious finding on a machine (or the one asked for) | the machine (by its hardware unless you tick its name), the model, what was found, the figures that show it, what to try, the day. Addresses, ports, folders and local host names in the Doctor's words become "a server", "a machine", "a folder" |
| On Battery | the stretch going on now, else the latest: Tokenmeter keeps each stretch the machine ran unplugged, with the tokens counted and the energy its own power meter read | tokens written per watt-hour, time on battery, tokens written, battery used, energy drawn, prompt tokens read, requests (off by default), the models, the day |
| Standard Run v1 | a Tuning Lab run made as Standard Run v1 | the model, the hardware, the engine, the recipe, writing speed, first token, reading a cold 8K prompt, the prompt cached, four at once, energy per token, why it may be off, the day |
| Standard Run | a kept standard run (`core-v2`), the newest unless one is asked for (`run`) | the model, the hardware, the engine, the recipe with its short hash, bits per weight, writing speed, first token, reading 8,192 tokens cold, the prompt cached, four at once, energy per token, why it is Unofficial (when it is), the day. A card with the same recipe and hash as yours compares like for like. Since 0.8.94, with the model name and **Signed result file inside** on (both are by default), the card also carries the run's signed `.tmbench` (every sample, no machine name, server or note), so a friend's comparison checks its signature and says whether the weights are the same file |
| Machine Cup | the Gizmo page's Machine Cup, this week | the score, the machines (by their hardware unless you tick names), each round with its winner ticked, the day |
| Performance | the Machine Room's Performance lens | one box per panel: output, time to first token, power and tokens per watt-hour on; memory and temperature off by default. Up to six rows a panel. A figure an engine doesn't report says so ("not reported", "none timed"), never zero |

Every figure keeps its grade (measured, timed, averaged, calculated, declared, inferred), and the card's footer names the grades on it.

## Standard Run v1

A Speed card shows how your own traffic ran, which no one else's machine can repeat. **Standard Run v1** in the Tuning Lab is the same test on anyone's machine: the Lab's full test at its fixed sizes (200 and 8,000 prompt tokens, 64 and 512 written), five repeats of each, then two and four requests at once, to the server you pick. Its card says `standard-v1`, so two cards with it can be set side by side. A run where anything was changed (Quick, a longer prompt, sizes from your traffic, more at once) is an ordinary run and has no Standard Run card. It is the only card that sends requests: the Lab's own made-up ones, to one server, when you press it.

## Comparing with a friend's card

Since 0.8.73 the Tuning Lab (Linux and the Mac) has **Compare With a Card**: pick a friend's Tokenmeter PNG or saved page, or drop it anywhere on the Lab. Tokenmeter reads only the card inside it and sets it beside your own card of the same kind, made from your figures now, figure by figure, with how far apart they are ("1.6× slower", "about the same", "can't compare" where one side doesn't have it).

- **Standard Run cards:** two cards of the same recipe and hash compare like for like. When the card carries its result file, the comparison says whether it is signed and unchanged ("changed" when its figures were edited) and whether both ran the exact same weights, the same model, or different models.
- **Like for like:** two Standard Run v1 cards are comparable, and the comparison says so. Other kinds compare too, but the machines and the work behind them differ, so the comparison says it is rough. A different model is named.
- **Not verified:** a card is a file anyone can edit, so its figures are what someone says, never checked. Only the card's own fields are read (numbers and short labels, cut short and capped in size); nothing in the file is run or opened, and the apps send the service only the start of the file, where the card sits.
- **Keep Beside My Runs** keeps the card (the newest 30, in `friend-cards.json`), listed under **Kept beside your runs** to compare again later. Nothing is kept until you press it.

From the command line: `POST /share/compare` with `{"data": "<base64 of the file's first 256 KB>", "keep": true}`, `GET /share/friends` (and `?id=` to compare a kept card again), `DELETE /share/friends?id=`. Only programs on the same machine may send or keep one.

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

- `kind`: `room`, `speed`, `machine`, `server`, `usage`, `cloud`, `gizmo`, `topology`, `performance`, `doctor`, `cup`, `battery` or `standard`
- `off`, `on`: field ids to leave out or tick (`machineNames`, `modelNames`, `date`, `power`, `requests`…)
- `size`: `wide` (1600×900, the default), `square` (1080×1080) or `tall` (1080×1350)
- `range` for Speed, Usage and the cloud: `all`, `thisMonth`, `last30Days`, `last7Days`, `last3Days`, `today`
- `machine` for Machine (`here` or a connected machine's address), and for Usage and the cloud (`all`, the default, `here` or an address), `machine` for Why Was It Slow? (`here` or an address) with `finding` for one finding's id, `session` for one stretch on battery (from `GET /battery`), `run` for one Standard Run (from `GET /lab`), `server` for Inference server (with `machine`, a connected machine's address, for one of its servers), `at` for a replayed Machine Room or Performance moment

The answer is `{"card": …, "scene": …}`: `fields` lists every box with what it holds now, `leaks` is empty when the card is clean. A paired [viewer](Mesh.md) may ask too, but can't tick machine names, client names or request counts.
