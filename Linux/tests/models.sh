#!/bin/sh
# The Models page (GET /models, GET /models/fit): the model files the model managers keep in a home folder are
# found with their sizes, without a model file being opened; a model that never ran gets an estimate from its
# file's size against this machine's memory; and what a member of the mesh would ask is refused to anyone else.
# Starts its own service on port 7799 with a home folder of its own. No model is loaded or asked to work.
#
#   Linux/tests/models.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    [ -f "$work/service.log" ] && { echo "--- service" >&2; tail -5 "$work/service.log" >&2; }
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
url=http://127.0.0.1:7799
until_is() { # url expression expected what
    for _ in $(seq 1 40); do
        got=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$got" = "$3" ] && return 0
        sleep 1
    done
    fail "$4 (got: $got)"
}

home=$work/home
# Ollama: a manifest that names its layers' sizes (the layers themselves needn't be there).
mkdir -p "$home/.ollama/models/manifests/registry.ollama.ai/library/qwen3-coder"
echo '{"config":{"size":500},"layers":[{"size":2000000000},{"size":1500}]}' > "$home/.ollama/models/manifests/registry.ollama.ai/library/qwen3-coder/30b"
# LM Studio, the Hugging Face cache and llama.cpp: files, whose sizes are added up. (Sparse, so they take no room.)
mkdir -p "$home/.lmstudio/models/lmstudio-community/gemma-3-12b-it-GGUF" "$home/.cache/huggingface/hub/models--mlx-community--Qwen3-8B-4bit/blobs" \
    "$home/.cache/huggingface/hub/models--mlx-community--Qwen3-8B-4bit/snapshots/main" "$home/.cache/llama.cpp"
truncate -s 700000000 "$home/.lmstudio/models/lmstudio-community/gemma-3-12b-it-GGUF/gemma-3-12b-it-Q4_K_M.gguf"
truncate -s 500000000 "$home/.cache/huggingface/hub/models--mlx-community--Qwen3-8B-4bit/blobs/abc"
ln -s ../../blobs/abc "$home/.cache/huggingface/hub/models--mlx-community--Qwen3-8B-4bit/snapshots/main/model.safetensors"
truncate -s 250000000 "$home/.cache/llama.cpp/Phi-4-mini-Q4_K_M.gguf"
# A model far larger than any machine this runs on.
truncate -s 900000000000 "$home/.cache/llama.cpp/Giant-900B-Q8_0.gguf"

env HOME="$home" XDG_DATA_HOME="$home/share" XDG_CONFIG_HOME="$home/config" TOKENMETER_NAME=shelf \
    "$tokenmeter" serve --port 7799 >"$work/service.log" 2>&1 &
pids="$pids $!"
until_is $url/mesh 'len(d["members"])' 1 "the service didn't start"

# 1. The first answer starts the look through the folders; soon after, the files are there, largest first.
until_is $url/models 'len(d["machines"][0]["files"])' 5 "the model files weren't found"
curl -sf $url/models > "$work/models"
field '[f["name"] for f in d["machines"][0]["files"]]' < "$work/models" \
    | grep -q "^\['Giant-900B-Q8_0.gguf', 'qwen3-coder:30b', 'lmstudio-community/gemma-3-12b-it-GGUF', 'mlx-community/Qwen3-8B-4bit', 'Phi-4-mini-Q4_K_M.gguf'\]$" \
    || fail "the files, largest first: $(field '[f["name"] for f in d["machines"][0]["files"]]' < "$work/models")"
field '[f["source"] for f in d["machines"][0]["files"]]' < "$work/models" | grep -q "^\['llama.cpp', 'Ollama', 'LM Studio', 'Hugging Face cache', 'llama.cpp'\]$" || fail "who keeps each file"
field '[f["bytes"] for f in d["machines"][0]["files"]][1:]' < "$work/models" | grep -q "^\[2000002000, 700000000, 500000000, 250000000\]$" \
    || fail "the sizes (a linked snapshot counted once): $(field '[f["bytes"] for f in d["machines"][0]["files"]]' < "$work/models")"
field '(d["machines"][0]["id"], d["machines"][0]["name"], d["machines"][0]["memoryGB"] > 0, d["idleDays"], d["rows"])' < "$work/models" \
    | grep -q "^('here', 'shelf', True, 30, \[\])$" || fail "this machine's part: $(field '(d["machines"][0]["id"], d["machines"][0]["name"], d["machines"][0]["memoryGB"], d["idleDays"])' < "$work/models")"
# Nothing ran, so Will it fit offers the files, and none counts as unused yet (they were written a moment ago).
field '(sorted(d["choices"]) == sorted(f["name"] for f in d["machines"][0]["files"]), d["idleBytes"])' < "$work/models" | grep -q "^(True, 0)$" || fail "the choices"

# 2. Will it fit: from the file's size, with a tenth on top, against this machine's memory.
curl -sf "$url/models/fit?model=Phi-4-mini-Q4_K_M.gguf" > "$work/fit"
field '(d["fits"][0]["verdict"], d["fits"][0]["grade"], round(d["fits"][0]["needGB"], 3), d["fits"][0]["machine"])' < "$work/fit" \
    | grep -q "^('fits', 'estimate', 0.275, 'shelf')$" || fail "a small model's estimate: $(cat "$work/fit")"
curl -sf "$url/models/fit?model=Giant-900B-Q8_0.gguf&context=32768" | field '(d["fits"][0]["verdict"], d["context"])' | grep -q "^('no', 32768)$" || fail "a model larger than the machine"
curl -sf "$url/models/fit?model=never-heard-of" | field '(d["fits"][0]["verdict"], d["fits"][0].get("needGB"))' | grep -q "^('unknown', None)$" || fail "a model nothing is known of"
[ "$(curl -s -o /dev/null -w '%{http_code}' "$url/models/fit")" = 400 ] || fail "a question without a model"

# 3. What a member asks is for members only.
[ "$(curl -s -o /dev/null -w '%{http_code}' "$url/mesh/models")" = 403 ] || fail "/mesh/models answered someone who isn't a member"

echo "ok: the Models page finds the model files of Ollama, LM Studio, Hugging Face and llama.cpp, and Will it fit estimates from a file's size"
