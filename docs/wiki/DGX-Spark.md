# NVIDIA DGX Spark

Tokenmeter's Linux service runs on a DGX Spark (and on the GB10 machines other makers sell, such as the ASUS Ascent GX10 or Dell Pro Max GB10). The Spark runs DGX OS, which is Ubuntu on Arm (aarch64) with a GNOME desktop, so the usual way is to run only the **service** on the Spark and watch it from Tokenmeter on your Mac or Linux desktop, as one of your **Other Machines**.

> Nobody has tried this on a real Spark yet. It was built from NVIDIA's and the engines' documentation and tested with stand-ins (a made-up GB10 and fake SGLang and TensorRT-LLM servers). If something looks wrong, [open an issue](https://github.com/tokenmeter1/Tokenmeter/issues) with the output of `nvidia-smi` and `tokenmeter status`.

## 1. Install the service on the Spark

From a release (`Tokenmeter-<version>-linux-aarch64.tar.gz`):

```sh
tar -xzf Tokenmeter-*-linux-aarch64.tar.gz
cd Tokenmeter-*-linux-aarch64
./install.sh --service-only
```

To make that file yourself on an x86_64 Linux PC (no Arm machine needed), run `scripts/package-linux-arm64.sh` in a clone: it builds under QEMU in Docker (see [Development](Development.md#arm-aarch64-packages-on-an-x86_64-pc)).

Or from a clone, which needs the [Swift toolchain](https://www.swift.org/install/linux) for Ubuntu 24.04 on aarch64:

```sh
git clone https://github.com/tokenmeter1/Tokenmeter.git
cd Tokenmeter
Linux/install.sh --service-only
```

`--service-only` installs the `tokenmeter` service and nothing else (no app, menu entry or Plasma widget, which need KDE). It also:

- keeps the service running after you log out and starts it when the Spark boots (`loginctl enable-linger`; if your account may not do that, the installer says to run `sudo loginctl enable-linger $USER`);
- leaves the service open to your other machines on port 7733, so they can add it to the mesh. Add `--local-only` to keep it to the Spark.

Check it with `systemctl --user status tokenmeter` and `~/.local/bin/tokenmeter status`.

## 2. Add the Spark on your other machine

In Tokenmeter on your Mac or Linux desktop (the **Mesh** page), press Add beside the Spark under Found on This Network, or type its name (such as `spark-1234.local`) or address. That puts the Spark in your [mesh](Mesh.md): its GPU, memory, power and every server it runs show up on the Monitor and its Servers page, and its tokens join Usage and Performance.

For Gizmo to be shared too, the Spark has to list your machine as well. Without the app, add it from the Spark's shell:

```sh
curl -X POST http://127.0.0.1:7733/machines -d '{"address": "my-mac.local"}'
```

## What it shows on a Spark

- **GPU:** load, power, temperature and clock from NVIDIA's driver library or `nvidia-smi`. The GB10 has no memory of its own: its 128 GB are shared with the processor, and NVIDIA's tools say "Not Supported" for GPU memory. Tokenmeter shows it the way it shows a Mac's: **Memory in Use by the GPU (shared)**, measured against the whole 128 GB. In use is what the GPU's processes hold where `nvidia-smi` says, otherwise all the memory in use on the Spark (the two can't be told apart there).
- **Processor:** the Spark's Arm cores by kind, "10 × Cortex-X925 + 10 × Cortex-A725".
- **Engines:** the ones NVIDIA's Spark guides use are all found by themselves on their usual ports:

| Engine | Port | For full figures |
|---|---|---|
| vLLM | 8000 | nothing extra |
| SGLang | 30000 | start it with `--enable-metrics` for token totals and Usage (without it, newer releases still give live speed and requests) |
| TensorRT-LLM (`trtllm-serve`) | 8355 (NVIDIA's guide) or 8000 | `enable_iter_perf_stats: true` and `return_perf_metrics: true` in its `--extra_llm_api_options` file |
| llama.cpp | 8080 | start `llama-server` with `--metrics` |
| Ollama | 11434 | nothing extra |
| NInfer | 8080 | nothing extra |

Servers on other ports are found too when they're SGLang, TensorRT-LLM or NInfer processes; others can be added on the Engines page of the machine watching the Spark (by the Spark's address), with the server started on `--host 0.0.0.0`.

Engines that run in Docker containers (as NVIDIA's guides start them) are found by their ports as usual, but their process isn't visible to the service, so the card shows no CPU and RAM line.

## Building for the Spark on another computer

The release workflow builds the aarch64 download. To build one yourself on an x86 Linux machine with Docker:

```sh
docker run --rm --platform linux/arm64 -v "$PWD:/src" -w /src swift:6.2-noble \
  swift build -c release --static-swift-stdlib --scratch-path .build-arm64
```

This needs QEMU's user emulation (`qemu-user-static` on Ubuntu and Fedora) and takes a while. Copy `.build-arm64/release/tokenmeter` next to `Linux/install.sh` on the Spark and run `./install.sh --service-only`.
