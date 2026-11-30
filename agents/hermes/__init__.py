"""Tokenmeter reporter for Hermes Agent (github.com/NousResearch/hermes-agent).

Tells Tokenmeter about every model request Hermes makes: which server it went to, the model, the tokens, how long it
took and the time to the first token. Tokenmeter shows that on the matching server's card and counts the tokens under
this agent's name. Requests to servers Tokenmeter doesn't watch (cloud providers, for example) are ignored by
Tokenmeter.

It also tells what happens around the requests, for Tokenmeter's Sessions page: each turn (your message to the
agent's answer) starting and ending, each tool running (its name only, never its arguments or output), retries, and
the context being compacted.

Install: copy this folder to ~/.hermes/plugins/tokenmeter/ (Tokenmeter's Settings can do it), then switch it on with
`hermes plugins enable tokenmeter` and restart Hermes. It writes one JSON line per event to
~/.tokenmeter/reports/<agent>.jsonl; the format is described in agents/README.md of the Tokenmeter repository. Of
the hooks' arguments it reads only names, ids, times and token counts: never a prompt, a reply or a tool's data.
"""

import json
import os
import re
import threading
import time
import urllib.request

AGENT = os.environ.get("TOKENMETER_AGENT") or "hermes"
_lock = threading.Lock()


_SETUP_PATH = os.path.join(os.path.expanduser("~"), ".tokenmeter", "reporter.json")
_where = None
_stamp = None
_looked = 0.0


def _settings():
    """Where reports go and how they are signed: (folder, file, machine, server, key). Read again whenever Tokenmeter's
    setup file (written by its setup script where the agent runs in a container, a VM or on another computer) changes,
    so an agent that was already running when the setup script ran reports to the right place without a restart.
    Looked at no more than every two seconds."""
    global _where, _stamp, _looked
    now = time.monotonic()
    if _where is not None and now - _looked < 2:
        return _where
    _looked = now
    try:
        info = os.stat(_SETUP_PATH)
        stamp = (info.st_mtime_ns, info.st_size)
    except OSError:
        stamp = None
    if _where is not None and stamp == _stamp:
        return _where
    _stamp = stamp
    setup = {}
    try:
        with open(_SETUP_PATH, encoding="utf-8") as file:
            value = json.load(file)
        setup = value if isinstance(value, dict) else {}
    except (OSError, ValueError):
        pass
    folder = (os.environ.get("TOKENMETER_REPORTS_DIR") or setup.get("reportsDir")
              or os.path.join(os.path.expanduser("~"), ".tokenmeter", "reports"))
    _where = (folder, os.path.join(folder, re.sub(r"[^A-Za-z0-9._-]+", "-", AGENT) + ".jsonl"),
              os.environ.get("TOKENMETER_MACHINE") or setup.get("machine") or "",
              # Tokenmeter's address and key, where its setup script set this machine up to report over the network.
              os.environ.get("TOKENMETER_URL") or setup.get("url") or "",
              os.environ.get("TOKENMETER_KEY") or setup.get("key") or "")
    return _where


def _post(text, server, key):
    request = urllib.request.Request(server.rstrip("/") + "/v1/agent-reports", data=(text + "\n").encode("utf-8"),
                                     headers={"Content-Type": "application/json", "Authorization": "Bearer " + key})
    try:
        with urllib.request.urlopen(request, timeout=3) as answer:
            answer.read()
    except Exception:  # noqa: BLE001
        pass


def _report(event):
    """Appends one event. Reporting must never disturb the agent, so every failure is swallowed."""
    try:
        folder, path, machine, server, key = _settings()
        line = {"v": 2, "agent": AGENT, "time": int(time.time() * 1000)}
        if machine:
            line["machine"] = machine
        line.update({key: value for key, value in event.items() if value is not None and value != ""})
        text = json.dumps(line, separators=(",", ":"))
        if len(text) > 4000:
            return
        if server:
            # Off the agent's thread, so a slow network never holds it up.
            threading.Thread(target=_post, args=(text, server, key), daemon=True).start()
            return
        with _lock:
            os.makedirs(folder, exist_ok=True)
            with open(path, "a", encoding="utf-8") as file:
                file.write(text + "\n")
    except Exception:  # noqa: BLE001
        pass


def _count(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return 0
    return int(round(value)) if value > 0 else 0


def _ms(seconds):
    """Milliseconds since 1970 from Hermes's times, which are seconds."""
    return int(seconds * 1000) if isinstance(seconds, (int, float)) and not isinstance(seconds, bool) and seconds > 0 else None


def _short(value, limit=200):
    if value is None:
        return None
    if isinstance(value, dict):
        value = value.get("message") or value.get("type")
    text = str(value).strip()
    return text[:limit] or None


def _common(kwargs):
    return {"session": kwargs.get("session_id") or None}


def on_pre_api_request(**kwargs):
    if _count(kwargs.get("retry_count")):
        _report(dict(_common(kwargs), event="retry", attempt=_count(kwargs.get("retry_count"))))
    if kwargs.get("base_url") and kwargs.get("model"):
        _report(dict(_common(kwargs), event="start", time=_ms(kwargs.get("started_at")), baseUrl=kwargs.get("base_url"),
                     provider=kwargs.get("provider"), model=kwargs.get("model")))


def on_post_api_request(**kwargs):
    if not kwargs.get("base_url") or not kwargs.get("model"):
        return
    usage = kwargs.get("usage") if isinstance(kwargs.get("usage"), dict) else {}
    cached = _count(usage.get("cache_read_tokens"))
    started, first = kwargs.get("started_at"), kwargs.get("first_chunk_at")
    ttft = None
    if isinstance(started, (int, float)) and isinstance(first, (int, float)) and first > started:
        ttft = int((first - started) * 1000)
    duration = kwargs.get("api_duration")
    _report(dict(_common(kwargs), event="reply", time=_ms(kwargs.get("ended_at")), baseUrl=kwargs.get("base_url"),
                 provider=kwargs.get("provider"), model=kwargs.get("model"),
                 promptTokens=_count(usage.get("input_tokens")) + cached + _count(usage.get("cache_write_tokens")),
                 cachedTokens=cached, outputTokens=_count(usage.get("output_tokens")),
                 durationMs=int(duration * 1000) if isinstance(duration, (int, float)) and duration > 0 else None,
                 ttftMs=ttft, stop=kwargs.get("finish_reason")))


def on_api_request_error(**kwargs):
    if not kwargs.get("base_url") or not kwargs.get("model"):
        return
    duration = kwargs.get("api_duration")
    _report(dict(_common(kwargs), event="reply", time=_ms(kwargs.get("ended_at")), baseUrl=kwargs.get("base_url"),
                 provider=kwargs.get("provider"), model=kwargs.get("model"), promptTokens=0, outputTokens=0,
                 durationMs=int(duration * 1000) if isinstance(duration, (int, float)) and duration > 0 else None,
                 stop="error", error=_short(kwargs.get("error")) or _short(kwargs.get("reason"))))


_SENT_SERVERS = []


def _mcp_servers():
    """The MCP servers of Hermes's config.yaml, each cut down to its name and either its host and port or the name
    of the program Hermes starts. Nothing else of the settings is sent: no arguments, headers, environment or tokens.
    Read with PyYAML, which Hermes itself uses; without it nothing is sent."""
    try:
        import yaml
        from urllib.parse import urlparse
        home = os.environ.get("HERMES_HOME") or os.path.join(os.path.expanduser("~"), ".hermes")
        with open(os.path.join(home, "config.yaml"), encoding="utf-8") as file:
            table = (yaml.safe_load(file) or {}).get("mcp_servers") or {}
    except Exception:
        return []
    found = []
    for name in sorted(table if isinstance(table, dict) else {}):
        spec = table[name]
        if not isinstance(name, str) or not isinstance(spec, dict) or spec.get("enabled") is False:
            continue
        if isinstance(spec.get("url"), str):
            try:
                parts = urlparse(spec["url"])
                port = parts.port or {"https": 443, "http": 80}.get(parts.scheme or "", 0)
            except ValueError:
                continue
            if parts.hostname:
                found.append({"name": name[:80], "host": parts.hostname.lower(), "port": port})
        elif isinstance(spec.get("command"), str) and spec["command"].strip():
            found.append({"name": name[:80], "command": re.split(r"[\\/]", spec["command"].strip().split()[0])[-1][:60]})
    return found[:40]


def on_pre_llm_call(**kwargs):
    global _SENT_SERVERS
    _report(dict(_common(kwargs), event="task_start"))
    servers = _mcp_servers()
    if servers != _SENT_SERVERS:  # once, and again when the list changed; none set up, none sent
        _SENT_SERVERS = servers
        _report(dict(_common(kwargs), event="mcp_servers", servers=servers))
    return None  # Nothing to add to the turn.


def on_post_llm_call(**kwargs):
    _report(dict(_common(kwargs), event="task_end", ok=True, stop="stop"))


def on_agent_loop_stopped(**kwargs):
    _report({"event": "task_end", "session": kwargs.get("session_key") or None, "ok": False, "stop": "aborted"})


def _tool(args, kwargs):
    return kwargs.get("tool_name") or (args[0] if args and isinstance(args[0], str) else None)


def on_pre_tool_call(*args, **kwargs):
    _report(dict(_common(kwargs), event="tool_start", tool=_tool(args, kwargs), callId=kwargs.get("tool_call_id")))
    return None  # Never blocks a tool.


def on_post_tool_call(*args, **kwargs):
    _report(dict(_common(kwargs), event="tool_end", tool=_tool(args, kwargs), callId=kwargs.get("tool_call_id"), ok=True))


def on_post_compaction(**kwargs):
    _report(dict(_common(kwargs), event="compaction", stop=kwargs.get("reason"),
                 tokensBefore=_count(kwargs.get("before_tokens")) or None,
                 tokensAfter=_count(kwargs.get("after_tokens")) or None))


HOOKS = {
    "pre_api_request": on_pre_api_request,
    "post_api_request": on_post_api_request,
    "api_request_error": on_api_request_error,
    "pre_llm_call": on_pre_llm_call,
    "post_llm_call": on_post_llm_call,
    "agent_loop_stopped": on_agent_loop_stopped,
    "pre_tool_call": on_pre_tool_call,
    "post_tool_call": on_post_tool_call,
    "post_compaction": on_post_compaction,
}


def register(ctx):
    for name, callback in HOOKS.items():
        ctx.register_hook(name, callback)
