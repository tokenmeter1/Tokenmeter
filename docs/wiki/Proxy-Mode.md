# Proxy mode

Most servers count tokens but don't say which app sent them, and Ollama and LM Studio count nothing. A proxy fixes both: your app talks to Tokenmeter, which passes every request on unchanged and streams the answer back.

## Setting one up

1. Open Settings (Mac: Settings › General › **Proxy**; Linux: Settings › **Proxy**).
2. Enter a port to listen on (such as `9000`) and the server to pass requests to (such as `127.0.0.1:11434` for Ollama). Press **Add**.
3. In your app, change the server address to `http://127.0.0.1:9000/v1`. **Copy Address** next to the proxy copies it.

You can add one proxy per server.

## What it records

- **Which app sent the request**, from its `User-Agent`, or an `X-Title` or `X-Client-Name` header. Usage's **By Client** then names it instead of "Unidentified".
- **Time to first token and writing speed**, under **Named Requests** on the Monitor.
- **Token counts** from the answer's usage block, which become Usage for servers that report none.

Tokens are never counted twice: when the engine counts them already, the proxy only adds the client's name. A streamed answer without a usage block (a client that doesn't ask for `stream_options.include_usage`) is counted by its streamed pieces, close to its output tokens; its prompt isn't known.

Nothing of the requests or answers is stored, and the proxy answers this computer only.

## Tip: name your scripts

Send a header so your own scripts show up by name:

```sh
curl http://127.0.0.1:9000/v1/chat/completions -H 'X-Title: nightly-summaries' -H 'Content-Type: application/json' -d '{...}'
```
