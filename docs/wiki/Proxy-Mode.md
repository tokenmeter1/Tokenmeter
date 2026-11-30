# Engine Proxy

Most servers count tokens but don't say which app sent them, and Ollama and LM Studio count nothing. An Engine Proxy fixes both: your app talks to Tokenmeter, which passes every request on unchanged and streams the answer back.

## Setting one up

1. Open Settings (Settings › **Engine Proxy**).
2. Enter a port to listen on (such as `9000`) and the server to pass requests to (such as `127.0.0.1:11434` for Ollama). Press **Add**.
3. In your app, change the server address to `http://127.0.0.1:9000/v1`. **Copy Address** next to the Engine Proxy copies it.

You can add one proxy per server.

## From Docker, a VM or another machine

A new Engine Proxy answers this computer only (127.0.0.1), and inside a container or a VM 127.0.0.1 is the guest itself. Switch on **Open to Docker, VMs and Other Machines** under the Engine Proxy, and it listens on every IPv4 address of this computer. The addresses a guest can use are listed under it, each with a copy button:

- **Docker on Linux:** `http://172.17.0.1:9000/v1` (the `docker0` bridge). Containers on a network of their own use that network's gateway, also listed.
- **Docker Desktop on a Mac:** `http://host.docker.internal:9000/v1`.
- **A VM:** the host's bridge address, such as `192.168.64.1` (UTM on a Mac) or `192.168.122.1` (libvirt).
- **Another computer:** this computer's LAN address.

The Engine Proxy has no key of its own, so anyone who can reach the port can send requests through it to the server. It only takes connections from this computer and from private and local addresses (10.x, 172.16–31.x, 192.168.x, link-local, and the 100.64.x range Tailscale uses); a public address is turned away. On Linux, your firewall may need the port opened (for example `firewall-cmd --add-port=9000/tcp`).

## What it records

- **Which app sent the request**, from its `User-Agent`, or an `X-Title` or `X-Client-Name` header. Usage's **By Client** then names it instead of "Unidentified".
- **Time to first token and writing speed**, under **Named Requests** on the Monitor (with the machine each request came from, on every machine of the mesh).
- **Token counts** from the answer's usage block, which become Usage for servers that report none.
- **How the answer streamed** (since 0.8.21): when the first content came (a piece with text, thinking or a tool call; an empty opening piece doesn't count), when the visible answer started after any thinking, the longest quiet stretch and where it fell, how many stalls there were, and how the request ended: completed, cancelled by the client, engine error, cut off with no finish, or timed out. See [Stream heartbeat](#stream-heartbeat).

Tokens are never counted twice: when the engine counts them already, the Engine Proxy only adds the client's name. A streamed answer without a usage block (a client that doesn't ask for `stream_options.include_usage`) is counted by its streamed pieces, close to its output tokens; its prompt isn't known.

Nothing of the requests or answers is stored, and an Engine Proxy answers this computer only until you open it as above.

## Stream heartbeat

A fast engine can still deliver a frustrating stream. For every streamed answer the Engine Proxy keeps a small heartbeat, so "waited six seconds to start" reads differently from "started at once, then froze for six seconds".

- **Proxy-observed.** Every figure is what the proxy saw pass. A piece (one SSE event or NDJSON line) is not a token, and handing a piece to the client is not proof the client got it. The proxy can see one thing of the client: how long it took to take the bytes, shown as "the client stopped reading" when that is a second or more.
- **Stalls.** A quiet stretch counts as a stall when it is longer than 2 s and ten times the stream's usual time between pieces, so a server that sends several tokens per piece on a steady beat doesn't look frozen.
- **First token.** Since 0.8.21 the proxy's time to first token is the first piece with content, not the first byte: servers such as vLLM and llama.cpp send an empty opening piece at once, which made a slow start look quick. A marker on the History graphs says when this changed.
- **Given-up requests.** A request the client cancelled, or that failed, is kept with how it ended but stays out of writing and reading speeds.

Since 0.8.23 the Performance page has a **How Answers Streamed** card (the wait for the first content, how many stalled, cancelled, failed or were cut off) and Dig Deeper shows each request's stream in one line under its headline. Each heartbeat is kept on its request (Dig Deeper's `GET /dig/request` returns it as `stream` and `streamNote`, `GET /performance` the card as `streams`) and shared with connected machines along with the rest of the request history. Nothing extra is sent anywhere: it only times the traffic your clients already send.

## Tip: name your scripts

Send a header so your own scripts show up by name:

```sh
curl http://127.0.0.1:9000/v1/chat/completions -H 'X-Title: nightly-summaries' -H 'Content-Type: application/json' -d '{...}'
```
