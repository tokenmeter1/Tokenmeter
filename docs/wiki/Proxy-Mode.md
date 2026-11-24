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
- **Time to first token and writing speed**, under **Named Requests** on the Monitor.
- **Token counts** from the answer's usage block, which become Usage for servers that report none.

Tokens are never counted twice: when the engine counts them already, the Engine Proxy only adds the client's name. A streamed answer without a usage block (a client that doesn't ask for `stream_options.include_usage`) is counted by its streamed pieces, close to its output tokens; its prompt isn't known.

Nothing of the requests or answers is stored, and an Engine Proxy answers this computer only until you open it as above.

## Tip: name your scripts

Send a header so your own scripts show up by name:

```sh
curl http://127.0.0.1:9000/v1/chat/completions -H 'X-Title: nightly-summaries' -H 'Content-Type: application/json' -d '{...}'
```
