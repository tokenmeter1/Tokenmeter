# Engines

## Supported servers

| Engine | How Tokenmeter finds it on this computer | Default port | Linux |
|---|---|---|---|
| [Kapitsa](https://github.com/nace-ai/kapitsa) | control sockets and logs in `$KAPITSA_HOME` | 8080 | on a Mac, over the network |
| [oMLX](https://github.com/jundot/omlx) | `~/.omlx/settings.json` | 8000 | on a Mac, over the network |
| [MTPLX](https://github.com/youssofal/mtplx) | the MTPLX app's settings, 8000, and 18083–18085 | 8000 | on a Mac, over the network |
| [Splash](https://github.com/incoai/splash) | the launcher's port locks | 8000 | on a Mac, over the network |
| [vLLM](https://github.com/vllm-project/vllm) and [vllm-mlx](https://github.com/waybarrios/vllm-mlx) | port 8000 | 8000 | yes |
| [SGLang](https://github.com/sgl-project/sglang) (`sglang serve`, `python -m sglang.launch_server`) | Linux: each running SGLang server on whatever port it uses, with the API key from its command line; also 30000 | 30000 | yes (NVIDIA GPU); Mac watches it over the network |
| [TensorRT-LLM](https://github.com/NVIDIA/TensorRT-LLM) (`trtllm-serve`) | Linux: each running `trtllm-serve` on whatever port it uses; also 8000 and 8355 (NVIDIA's DGX Spark guides) | 8000 | yes (NVIDIA GPU); Mac watches it over the network |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) (`llama-server`) | port 8080 | 8080 | yes |
| [LM Studio](https://lmstudio.ai) | port 1234 | 1234 | yes |
| [Ollama](https://ollama.com) | port 11434, or the one in `OLLAMA_HOST` | 11434 | yes |
| [Lemonade](https://lemonade-server.ai) | the port in Lemonade's `config.json` or `LEMONADE_PORT`, 13305, and 8000 (older versions) | 13305 | yes |
| [LiteLLM proxy](https://github.com/BerriAI/litellm) (`litellm --config …`) | port 4000, with the key in `LITELLM_MASTER_KEY` | 4000 | yes |
| [NInfer](https://github.com/Neroued/ninfer) (`ninfer-serve`) | Linux: each running `ninfer-serve` on whatever port it uses, with the API key from its command line or config; also 8080 | 8080 | yes (NVIDIA GPU); Mac watches it over the network |
| [Basalt](https://github.com/jesdga95/basalt) (`basalt serve`) | Linux: each running Basalt server on whatever port it uses, with the API key from its command line; also 8080 | 8080 | yes (NVIDIA Blackwell GPU); Mac watches it over the network |
| [Adamant](https://github.com/nixcat-dev/adamant) (`bin/basalt serve` from an Adamant checkout) | Linux: each running server run from a folder named `adamant`, and any Basalt-style server (including on 8080) whose GPUs are NVIDIA Ada or Ampere | 8080 | yes (NVIDIA RTX 40 or 30-series); Mac watches it over the network |
| [Strata](https://github.com/Niko1221/Strata) (`strata serve`, the Strata app) | 8095 and 8080 (with `STRATA_API_KEY`); on Linux also each running Strata server on whatever port it uses, with its API key | 8095 | yes |
| Other (OpenAI-compatible): [mlx-lm](https://github.com/ml-explore/mlx-lm), [TabbyAPI](https://github.com/theroyallab/tabbyAPI), [KoboldCpp](https://github.com/LostRuins/koboldcpp), [llama-swap](https://github.com/mostlygeek/llama-swap), Jan, text-generation-webui, LocalAI, Hugging Face TGI and any other server with `/v1/models` | never looked for: add it by hand (every engine answers `/v1/models`, so a search would find the named ones twice) | 8080 | yes |

Servers on their usual ports are found by themselves, however you started them. Nothing to configure.

## Adding a server by hand

Do this for a server on another port, on another machine, or one that needs an API key.

- **Mac:** in the sidebar's **Machines** section, press **+**. Choose the type, a name, the server address and port, and an API key if needed. A Kapitsa engine also takes its data folder if you set `KAPITSA_HOME`. The engine appears under **This Mac**; hover over it to edit or delete it.
- **Linux:** open the **Engines** page and press **Add Engine…**.

Click an engine in the sidebar to see Usage for that server only. Engines are listed under their machine in the sidebar's **Machines** section (since 0.9.8): this computer's under "This Mac" or "This PC", and the ones saved on another machine's Tokenmeter under that machine, where they can be looked at but not changed.

## Watching a server on another machine

Add it as above with the machine's address (such as `studio.local` or `192.168.1.40`) and its port. The server has to listen on the network, not only on `127.0.0.1`. For example:

```sh
llama-server -m model.gguf --host 0.0.0.0 --port 8080 --metrics
OLLAMA_HOST=0.0.0.0 ollama serve
```

A remote server shows its speed, tokens and models, but not its process's CPU and RAM.

### Kapitsa, oMLX, MTPLX and Splash from Linux

These run on Apple silicon only, so on Linux you watch them on a Mac: add one on the Engines page with the Mac's address and port.

- **oMLX, MTPLX, Splash** give the same figures as on the Mac.
- **Kapitsa** keeps its live figures in a control socket only its own Mac can read, so over the network it shows only which model it serves. For the rest, also run Tokenmeter on that Mac with **Status Endpoint** on and **Keep This Mac to Itself** off (Settings › Network). The Linux service then takes that server's figures from the Mac's Tokenmeter on port 7733.

### Lemonade, NInfer, SGLang, TensorRT-LLM, Basalt and Adamant from a Mac

- **Lemonade** usually runs on a Windows or Linux PC with an AMD GPU or NPU. Add it on the Mac by the PC's address, and start Lemonade with `--host 0.0.0.0` so it listens on the network. If `LEMONADE_API_KEY` is set, add the key too.
- **NInfer** needs an NVIDIA GPU on Linux, so the Mac watches it as a server on another machine added under Engines.
- **SGLang** and **TensorRT-LLM** need an NVIDIA GPU on Linux too (a [DGX Spark](DGX-Spark.md), say). Add them by that machine's address, started with `--host 0.0.0.0`. Better still, run Tokenmeter's service on that machine and add the machine itself (below).
- **Basalt** needs an NVIDIA Blackwell GPU on Linux or Windows, so the Mac watches it the same way. Start it with `--host 0.0.0.0` (and `--api-key`, which it asks for when it listens on the network), and add the key too.
- **Adamant** needs an NVIDIA Ada (RTX 40) or Ampere (RTX 30) GPU on Linux or Windows; add it the same way as Basalt.

Strata runs on Macs with Apple silicon as well, so a Mac finds its own Strata by itself, and watches one on a PC when you add it by address.

### Showing a whole other machine

Instead of single servers, you can show another computer's Tokenmeter (its GPU, memory, speed and all its servers): add it on the **Mesh** page. A Mac can show a Linux machine and the other way round. Adding it also puts it in this machine's [mesh](Mesh.md), so every machine of the mesh shows it. That machine needs its [status endpoint open to other machines](Status-Endpoint.md#let-other-machines-read-it), which it is unless someone switched it off.

The engines saved on that machine come along too. They appear in your **Engines** list with a small network mark, and opening one shows what that machine reports for it. They belong to the other machine, so they can't be edited or removed from here: change them in the Tokenmeter they are saved on. Only each engine's name, kind, address and port are shared, never its API key.

Its servers also get cards on your Monitor, after your own, each with a badge naming the machine that reports it. A server you already watch yourself keeps its one card.

### One Usage and Performance for all your machines

The machines of a [mesh](Mesh.md) read each other's history, so your Usage and Performance pages cover every machine at once, with a menu for **All Machines** or any one of them. A machine that isn't in your mesh (one running an earlier Tokenmeter, say) can hand over its history too:

1. On the other machine, switch on **Share Usage History Outside the Mesh** (Mesh page, under This Machine). It is off by default.
2. On your machine, a menu appears on Usage and Performance within half a minute: **All Machines**, this machine alone, or any one machine that shares.

All Machines adds everything up. A server that two machines both watch is counted once: from this machine's own count, or else from the machine added first. The other machine's history is kept in memory while Tokenmeter runs and is never written to your files; when that machine stops sharing, it goes from your pages.

When Tokenmeter wasn't running on your machine for a while (the machine was off, asleep or Tokenmeter was closed), the machines that share fill the gap. A server both machines watch counts this machine's own requests plus the ones only the other machine saw while yours wasn't running, and those requests show in Performance and Dig Deeper too. The Machine Room's replay fills the same stretch from what the other machines recorded (see [Replay](Features.md#replay)).

## Where the figures come from

- **Kapitsa:** each instance's control socket, `$KAPITSA_HOME/run/<instance>.sock` (`GET /status`), for model, requests in progress, slots, GPU memory, KV cache and speculative drafts. Totals and the request table come from `$KAPITSA_HOME/logs/serve-<port>.log`. The control socket is in Kapitsa builds after 0.2.33; older ones show totals from the log and the model from `/v1/models`.
- **oMLX:** `GET /health`, `GET /api/status`, and `GET /admin/api/activity` for live speed (needs the server's main API key). Each loaded model gets its own card.
- **MTPLX:** `GET /v1/mtplx/snapshot`.
- **Splash:** `GET /health`, `GET /ready`, `GET /status`. Speed is worked out from token totals between polls.
- **vLLM:** `GET /metrics`, `GET /version`, `GET /v1/models`. **vllm-mlx:** `GET /health`, `GET /v1/status`.
- **llama.cpp:** `GET /health`, `GET /props`, `GET /slots`, and `GET /metrics` **only when `llama-server` runs with `--metrics`** (without it there is no speed or token count).
- **LM Studio:** `GET /api/v1/models` (or `/api/v0/models` on 0.3.x): loaded models with context and parallel settings. No live speed or token counts; use [the Engine Proxy](Proxy-Mode.md) to count them.
- **NInfer:** `GET /health`, `GET /metrics` (Prometheus), `GET /v1/models` and `GET /monitor/info`: requests running, waiting, paused and prefilling; prompt, cached and generated tokens; speculative decoding (MTP or DFlash) acceptance; time to first token, queue wait and request time; preemptions and restores; the KV/State context pool and its prefix cache; GPU allocations against the startup budget; free GPU and system memory; expert and media caches; the model's architecture and KV type; and the GPUs it runs on.
- **Strata** and **Basalt:** `GET /health` (which names the server, so neither is taken for llama.cpp, whose `/props` and `/slots` they also answer) and `GET /metrics` (JSON, what their own Monitor page shows): the state (reading, generating, idle, loading), requests running and waiting, the batch slots, live decode and prefill speed, request and token totals since start with cache reuse and prompt and decode time, the last finished requests one by one (tokens, cache reuse, prompt and decode time, time to first token, speculative draft acceptance), the KV cache type, experts kept in VRAM and the latest request's expert-cache hit rate and PCIe share, and the GPU's memory, load, temperature and power. Strata also gives drafts offered and accepted since start, its conversation cache and repaired tool calls; Basalt the experts read from the SSD, the models it can switch between and the swap under way, and its best decode and prefill speeds. `/metrics` needs the key when the server has one.
- **Adamant** is a fork of Basalt that keeps its binary, routes and `/health` (`"service": "basalt"`), so it is read exactly like Basalt, plus the experts on a second GPU used as a peer tier and the pack's quantization. Tokenmeter tells the two apart by the GPUs `/metrics` names (Basalt runs only on Blackwell, Adamant only on Ada and Ampere) or by a server run from a folder named `adamant`. A saved Adamant or Basalt engine reads whichever of the two is at its address.
- **Lemonade:** `GET /api/v1/health` (loaded models, context and device), `GET /api/v1/stats` (live speed, time to first token of the last request, request and token totals since start) and `GET /api/v1/system-stats` (GPU memory in use and its size). All three need the key when `LEMONADE_API_KEY` is set. Lemonade before its 2026 releases reports only its last request, so it shows no totals or live speed. The `llama-server` processes Lemonade starts for its models aren't shown as servers of their own.
- **LiteLLM proxy:** one card for each model it routes to, local or cloud. `GET /health/liveliness` (public) identifies it; the rest needs its master key (`LITELLM_MASTER_KEY`) or a virtual key. `GET /v1/model/info` lists the models with where each is sent and its context. `GET /metrics` gives requests, failures, prompt, cached and output tokens, spend, time to first token and call time per model, and live speed from the token totals between polls: it needs `callbacks: ["prometheus"]` under `litellm_settings` in LiteLLM's config (open source in current LiteLLM; old releases kept it for Enterprise). `GET /health/backlog` gives the requests in flight for the whole proxy, `GET /health/readiness/details` the version, and, when LiteLLM has a database, `GET /spend/logs/v2` each finished request with its timings (asked every 15 seconds at most; LiteLLM writes them up to a minute late). A model LiteLLM sends to a server Tokenmeter already watches is counted in Usage on that server's card only, so nothing is counted twice. LiteLLM reports no memory, slots or prompt reading speed; those stay on the model server's own card.
- **Ollama:** `GET /api/ps`, `GET /api/version`: models in memory, size, context and GPU share. No live speed or token counts either; use [the Engine Proxy](Proxy-Mode.md).

Every finished request is kept as one row (time, server, model, client, token counts and timings, never the text) for 90 days (Settings › General › Storage changes that), in `~/Library/Application Support/Tokenmeter` on the Mac and `~/.local/share/Tokenmeter` on Linux. Since 0.9.0 the rows are in the database `tokenmeter.db` there, with the agents' replies; before, they were lines in `requests.jsonl`. See [Where the history is kept](Troubleshooting.md#where-the-history-is-kept).

- **Other (OpenAI-compatible)** (since 0.9.9): for a server Tokenmeter doesn't know by name. `GET /v1/models` (with the API key when one is set) gives the models it offers: one model names the card, several are counted, since a list says what a server can load and not what it holds. When the server has a Prometheus page at `GET /metrics` with series Tokenmeter knows (TGI's `tgi_`, vLLM's `vllm:` or llama.cpp's `llamacpp:`), requests running and waiting, finished requests and token totals come from it, and with them live speed and Usage; a server without such a page is asked again only every five minutes. KoboldCpp is also asked `GET /api/extra/perf` (finished requests, the queue, whether it is writing, the last request's speed, uptime) and TabbyAPI `GET /v1/model` (the loaded model and its context). Nothing is ever sent that asks a model to work. What the server doesn't report the card says plainly: send requests through the Engine Proxy and Tokenmeter times and counts them from outside.

## Writing support for a new engine

See [Development](Development.md#adding-an-engine).
