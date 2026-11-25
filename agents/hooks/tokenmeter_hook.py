#!/usr/bin/env python3
# Tokenmeter reporter for coding agents that run commands on their hooks: Claude Code, Codex, GitHub Copilot CLI
# and Mistral Vibe.
#
# The agent runs this script on its hooks and hands it the hook's event as JSON on stdin. The script turns that into
# the lines Tokenmeter reads (agents/README.md of the Tokenmeter repository describes them) and appends them to
# ~/.tokenmeter/reports/<agent>.jsonl. It never writes a prompt, a reply, a tool's arguments or a tool's output:
# only names, times and token counts.
#
#   python3 tokenmeter_hook.py <agent> [event]     run as a hook (what the agent's settings call)
#   python3 tokenmeter_hook.py install <agent>     add the hooks to the agent's settings
#   python3 tokenmeter_hook.py remove <agent>      take them out again
#   python3 tokenmeter_hook.py status <agent>      print "installed" or "notInstalled"
#
# Agents: claude-code, codex, copilot-cli, mistral-vibe. Python 3.8 or newer, standard library only. Reporting must
# never disturb the agent, so a hook run swallows every failure, prints nothing and exits 0.

import json
import os
import re
import shlex
import sys
import tempfile
import time
import urllib.request
from urllib.parse import urlparse
from datetime import datetime, timezone

try:
    import fcntl
except ImportError:  # Windows: no locking, which only matters for hooks that run at the same moment.
    fcntl = None

try:
    import tomllib
except ImportError:  # Python before 3.11, such as the one macOS ships.
    tomllib = None

VERSION = 2
MARKER = "tokenmeter_hook.py"
HOME = os.path.expanduser("~")


_SETUP = None


def setup():
    """What Tokenmeter's setup script (agents/setup.py) wrote where the agent runs in a container, a VM or on another
    computer: the reports folder that reaches Tokenmeter and the machine's name. Empty on Tokenmeter's own machine."""
    global _SETUP
    if _SETUP is None:
        try:
            with open(os.path.join(HOME, ".tokenmeter", "reporter.json"), encoding="utf-8") as file:
                _SETUP = json.load(file)
            if not isinstance(_SETUP, dict):
                _SETUP = {}
        except (OSError, ValueError):
            _SETUP = {}
    return _SETUP


def reports_dir():
    return (os.environ.get("TOKENMETER_REPORTS_DIR") or setup().get("reportsDir")
            or os.path.join(HOME, ".tokenmeter", "reports"))


def machine():
    return os.environ.get("TOKENMETER_MACHINE") or setup().get("machine") or ""


def post(text):
    """Sends a line to Tokenmeter over the network, where setup.py set this machine up that way; returns whether it
    did (whether or not Tokenmeter answered)."""
    url = os.environ.get("TOKENMETER_URL") or setup().get("url")
    if not url:
        return False
    key = os.environ.get("TOKENMETER_KEY") or setup().get("key") or ""
    request = urllib.request.Request(url.rstrip("/") + "/v1/agent-reports", data=(text + "\n").encode("utf-8"),
                                     headers={"Content-Type": "application/json", "Authorization": "Bearer " + key})
    try:
        with urllib.request.urlopen(request, timeout=3) as answer:
            answer.read()
    except (OSError, ValueError):
        pass
    return True


def now_ms():
    return int(time.time() * 1000)


def count(value):
    """A whole, positive token count, or 0."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return 0
    return int(round(value)) if value > 0 else 0


def short(value, limit=200):
    if value is None:
        return None
    text = value if isinstance(value, str) else json.dumps(value) if isinstance(value, (dict, list)) else str(value)
    text = text.strip()
    return text[:limit] if text else None


def iso_ms(value):
    """Milliseconds since 1970 from an ISO 8601 time such as "2026-11-17T16:24:26.123Z", or a number of milliseconds."""
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        return int(value if value > 1e11 else value * 1000)
    if not isinstance(value, str) or not value:
        return None
    text = value.strip().replace("Z", "+00:00")
    match = re.match(r"^(.*T\d\d:\d\d:\d\d)(\.\d+)?(.*)$", text)
    if match:  # fromisoformat before 3.11 takes exactly three or six digits of fraction.
        fraction = "." + match.group(2)[1:7].ljust(6, "0") if match.group(2) else ""
        text = match.group(1) + fraction + match.group(3)
    try:
        moment = datetime.fromisoformat(text)
    except ValueError:
        return None
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=timezone.utc)
    return int(moment.timestamp() * 1000)


def size(value):
    """How big a tool's answer is in bytes, written out: the number only, never sent as text."""
    if value is None:
        return None
    try:
        text = value if isinstance(value, str) else json.dumps(value, ensure_ascii=False)
        return len(text.encode("utf-8"))
    except (TypeError, ValueError):
        return None


def report(agent, event):
    """Appends one line for `agent`. Fields that are None are left out."""
    line = {"v": VERSION, "agent": agent}
    if machine():
        line["machine"] = machine()
    line.update({key: value for key, value in event.items() if value is not None and value != ""})
    if "time" not in line:
        line["time"] = now_ms()
    text = json.dumps(line, separators=(",", ":"))
    if len(text) > 4000 or post(text):
        return
    folder = reports_dir()
    os.makedirs(folder, exist_ok=True)
    name = re.sub(r"[^A-Za-z0-9._-]+", "-", agent)
    # One write of a whole line, in append mode, so lines from hooks running at once never interleave.
    with open(os.path.join(folder, name + ".jsonl"), "a", encoding="utf-8") as file:
        file.write(text + "\n")


class State:
    """What one session's hooks remember between runs: how far a log was read, when a request started. Locked, as an
    agent can run several hooks at once."""

    def __init__(self, agent, session):
        folder = os.path.join(reports_dir(), ".state", re.sub(r"[^A-Za-z0-9._-]+", "-", agent))
        os.makedirs(folder, exist_ok=True)
        name = re.sub(r"[^A-Za-z0-9._-]+", "-", session or "default")[:120]
        self.path = os.path.join(folder, name + ".json")
        self.lock_path = self.path + ".lock"
        self.data = {}
        self.lock = None

    def __enter__(self):
        self.lock = open(self.lock_path, "a")
        if fcntl:
            fcntl.flock(self.lock.fileno(), fcntl.LOCK_EX)
        try:
            with open(self.path, encoding="utf-8") as file:
                self.data = json.load(file)
            if not isinstance(self.data, dict):
                self.data = {}
        except (OSError, ValueError):
            self.data = {}
        return self.data

    def __exit__(self, *_):
        try:
            temporary = self.path + ".tmp"
            with open(temporary, "w", encoding="utf-8") as file:
                json.dump(self.data, file)
            os.replace(temporary, self.path)
        finally:
            if fcntl:
                fcntl.flock(self.lock.fileno(), fcntl.LOCK_UN)
            self.lock.close()
        return False


def forget_old_state(agent, days=7):
    """Removes what sessions not heard from in a week remembered."""
    folder = os.path.join(reports_dir(), ".state", re.sub(r"[^A-Za-z0-9._-]+", "-", agent))
    limit = time.time() - days * 86400
    try:
        for name in os.listdir(folder):
            path = os.path.join(folder, name)
            if os.path.getmtime(path) < limit:
                os.remove(path)
    except OSError:
        pass


def new_lines(state, path, limit=8 << 20):
    """The whole lines added to `path` since the last read, which `state` remembers. Starts over when the file shrank."""
    offsets = state.setdefault("offsets", {})
    offset = offsets.get(path, 0)
    try:
        size = os.path.getsize(path)
    except OSError:
        return []
    if size < offset:
        offset = 0
    if size == offset:
        return []
    with open(path, "rb") as file:
        file.seek(offset)
        chunk = file.read(limit)
    end = chunk.rfind(b"\n")
    if end < 0:
        return []
    offsets[path] = offset + end + 1
    lines = []
    for raw in chunk[: end + 1].splitlines():
        try:
            value = json.loads(raw)
        except ValueError:
            continue
        if isinstance(value, dict):
            lines.append(value)
    return lines


def remember(state, key, value, keep=400):
    """Adds `value` to a list in `state` that keeps the latest `keep` entries; False when it was there already."""
    seen = state.setdefault(key, [])
    if value in seen:
        return False
    seen.append(value)
    del seen[:-keep]
    return True


# -- Reading TOML: tomllib when there is one, else enough of TOML for agents' settings files. -----------------------

def read_toml(path):
    try:
        with open(path, "rb") as file:
            raw = file.read()
    except OSError:
        return {}
    if tomllib:
        try:
            return tomllib.loads(raw.decode("utf-8"))
        except ValueError:
            pass
    return simple_toml(raw.decode("utf-8", "replace"))


def simple_toml(text):
    """Tables, arrays of tables and `key = value` lines with strings, numbers and booleans. Anything else is skipped."""
    root = {}
    table = root

    def keys(spec):
        return [part.strip().strip("\"'") for part in re.findall(r'"[^"]*"|\'[^\']*\'|[^.]+', spec.strip())]

    def descend(parts, array=False):
        node = root
        for index, part in enumerate(parts):
            last = index == len(parts) - 1
            if last and array:
                node = node.setdefault(part, [])
                if not isinstance(node, list):
                    return {}
                node.append({})
                return node[-1]
            node = node.setdefault(part, {})
            if isinstance(node, list):
                node = node[-1] if node else {}
            if not isinstance(node, dict):
                return {}
        return node

    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("[["):
            table = descend(keys(line.strip("[] ")), array=True)
            continue
        if line.startswith("["):
            table = descend(keys(line.strip("[] ")))
            continue
        match = re.match(r'^("[^"]*"|\'[^\']*\'|[A-Za-z0-9_.-]+)\s*=\s*(.+)$', line)
        if not match:
            continue
        key, value = match.group(1).strip("\"'"), match.group(2).strip()
        if value.startswith('"'):
            string = re.match(r'^"((?:[^"\\]|\\.)*)"', value)
            parsed = json.loads('"' + string.group(1) + '"') if string else None
        elif value.startswith("'"):
            string = re.match(r"^'([^']*)'", value)
            parsed = string.group(1) if string else None
        elif value.split("#")[0].strip() in ("true", "false"):
            parsed = value.split("#")[0].strip() == "true"
        else:
            number = value.split("#")[0].strip().replace("_", "")
            try:
                parsed = int(number)
            except ValueError:
                try:
                    parsed = float(number)
                except ValueError:
                    parsed = None
        if parsed is not None:
            table[key] = parsed
    return root


# -- MCP servers ----------------------------------------------------------------------------------------------------
#
# Tokenmeter gives each tool call its MCP server and the machine that server runs on. For that it needs the list of
# servers the agent is set up with: each one's name and either its host and port or the name of the program the agent
# starts. Nothing else of the agent's settings is sent: no arguments, headers, environment or tokens, and of a URL
# only the host and port.

def mcp_entry(name, spec):
    """One server of an agent's settings, cut down to what is sent; None when it says neither where nor what."""
    if not isinstance(name, str) or not name or not isinstance(spec, dict):
        return None
    if spec.get("disabled") is True or spec.get("enabled") is False:
        return None
    url = next((spec.get(key) for key in ("url", "serverUrl", "httpUrl", "endpoint") if isinstance(spec.get(key), str)), None)
    if url:
        try:
            parts = urlparse(url)
            port = parts.port or {"https": 443, "wss": 443, "http": 80, "ws": 80}.get(parts.scheme or "", 0)
            if parts.hostname:
                return {"name": name[:80], "host": parts.hostname.lower(), "port": port}
        except ValueError:
            pass
        return None
    command = spec.get("command")
    if isinstance(command, list):
        command = command[0] if command else None
    if isinstance(command, str) and command.strip():
        program = re.split(r"[\\/]", command.strip().split()[0])[-1]
        return {"name": name[:80], "command": program[:60]}
    return None


def soft_json(path):
    """A JSON object from a file, or {} when it is missing or isn't one."""
    try:
        with open(path, encoding="utf-8") as file:
            value = json.load(file)
        return value if isinstance(value, dict) else {}
    except (OSError, ValueError):
        return {}


def mcp_from(servers, found):
    """Adds the servers of a `{name: spec}` table, or of a list of specs with a `name`, to `found` by name."""
    if isinstance(servers, dict):
        servers = [dict(spec, name=name) for name, spec in servers.items() if isinstance(spec, dict)]
    for spec in servers if isinstance(servers, list) else []:
        entry = mcp_entry(spec.get("name"), spec) if isinstance(spec, dict) else None
        if entry:
            found[entry["name"]] = entry


def send_mcp_servers(agent, state, common):
    """Reports the agent's MCP servers once a session, and again when the list changed."""
    try:
        found = {}
        agent.mcp_servers(common.get("project") or os.getcwd(), found)
        servers = [found[name] for name in sorted(found)][:40]
    except Exception:  # an agent's settings in a shape nobody expected never stop a hook
        return
    if state.get("mcp", []) == servers:  # none set up, none sent
        return
    state["mcp"] = servers
    report(agent.agent, {"event": "mcp_servers", "session": common.get("session"), "servers": servers})


# -- Claude Code ------------------------------------------------------------------------------------------------------
#
# Claude Code's hooks say when your prompt arrives, when each tool runs and when Claude stops, but there is no hook
# around a model request. The tokens and times of each reply are read from the session's transcript, which the hooks
# name, after each batch of tools and when Claude stops. The server is ANTHROPIC_BASE_URL (Anthropic's own when it
# isn't set, which Tokenmeter ignores). The wait for the first token isn't known.

class ClaudeCode:
    agent = "claude-code"
    events = ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PostToolBatch", "PreCompact",
              "PostCompact", "SubagentStop", "Stop", "StopFailure", "SessionEnd"]
    tool_events = {"PreToolUse", "PostToolUse", "PostToolUseFailure"}

    @staticmethod
    def settings_path():
        return os.path.join(os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(HOME, ".claude"), "settings.json")

    @staticmethod
    def base_url():
        return os.environ.get("ANTHROPIC_BASE_URL") or "https://api.anthropic.com"

    @staticmethod
    def mcp_servers(project, found):
        """`mcpServers` of ~/.claude.json, of this project's entry in it, and of the project's .mcp.json."""
        folder = os.environ.get("CLAUDE_CONFIG_DIR")
        for path in ([os.path.join(folder, ".claude.json")] if folder else []) + [os.path.join(HOME, ".claude.json")]:
            settings = soft_json(path)
            if isinstance(settings, dict) and settings:
                mcp_from(settings.get("mcpServers"), found)
                projects = settings.get("projects")
                if isinstance(projects, dict) and isinstance(projects.get(project), dict):
                    mcp_from(projects[project].get("mcpServers"), found)
                break
        local = soft_json(os.path.join(project, ".mcp.json"))
        if isinstance(local, dict):
            mcp_from(local.get("mcpServers"), found)

    def handle(self, event, data):
        session = short(data.get("session_id"), 120) or "default"
        common = {"session": session, "project": data.get("cwd"), "subagent": True if data.get("agent_id") else None}
        with State(self.agent, session) as state:
            if event == "UserPromptSubmit":
                if not state.get("task"):
                    state["task"] = True
                    prompt = data.get("prompt")
                    report(self.agent, dict(common, event="task_start",
                                            askChars=len(prompt) if isinstance(prompt, str) else None))
                    send_mcp_servers(self, state, common)
                self.start(state, common)
            elif event == "PreToolUse":
                report(self.agent, dict(common, event="tool_start", tool=data.get("tool_name"),
                                        callId=data.get("tool_use_id")))
            elif event in ("PostToolUse", "PostToolUseFailure"):
                report(self.agent, dict(common, event="tool_end", tool=data.get("tool_name"),
                                        callId=data.get("tool_use_id"), ok=event == "PostToolUse",
                                        resultBytes=size(data.get("tool_response"))))
            elif event == "PostCompact":
                self.read(state, data.get("transcript_path"), common)
                report(self.agent, dict(common, event="compaction", stop=data.get("trigger")))
            elif event == "SubagentStop":
                self.read(state, data.get("agent_transcript_path"), dict(common, subagent=True))
            else:
                stop = self.read(state, data.get("transcript_path"), common)
                if event == "PostToolBatch":
                    self.start(state, common)
                elif event in ("Stop", "StopFailure") and state.get("task"):
                    state["task"] = False
                    failed = event == "StopFailure"
                    report(self.agent, dict(common, event="task_end", ok=not failed,
                                            stop="error" if failed else stop or "end_turn",
                                            error=short(data.get("error")) if failed else None))

    def start(self, state, common):
        """The next request is about to go out, to the server and model the last reply came from."""
        if state.get("model"):
            report(self.agent, dict(common, event="start", baseUrl=self.base_url(), model=state["model"]))

    def read(self, state, path, common):
        """Reports the replies added to a transcript since the last read; the last reply's stop reason."""
        if not path:
            return None
        replies = {}
        order = []
        last_other = state.get("lastOther", {}).get(path)
        for line in new_lines(state, path):
            moment = iso_ms(line.get("timestamp"))
            message = line.get("message") if isinstance(line.get("message"), dict) else {}
            usage = message.get("usage")
            if line.get("type") == "assistant" and isinstance(usage, dict):
                model = message.get("model")
                key = message.get("id") or line.get("uuid")
                if not key or not model or model.startswith("<") or key in state.get("reported", []):
                    continue
                reply = replies.get(key)
                if reply is None:
                    reply = replies[key] = {"model": model, "start": last_other, "first": moment, "last": moment,
                                            "usage": {}, "stop": None}
                    order.append(key)
                reply["last"] = moment or reply["last"]
                for name, value in usage.items():  # A block written early can carry a placeholder count.
                    if isinstance(value, (int, float)) and not isinstance(value, bool):
                        reply["usage"][name] = max(reply["usage"].get(name, 0), value)
                reply["stop"] = message.get("stop_reason") or reply["stop"]
                # The ids of the tool calls it asked for: the same ids the tool hooks report (never the arguments).
                for block in message.get("content") or []:
                    if isinstance(block, dict) and block.get("type") == "tool_use" and block.get("id"):
                        ids = reply.setdefault("calls", [])
                        if block["id"] not in ids and len(ids) < 64:
                            ids.append(short(block["id"], 80))
            elif line.get("type") == "user" and moment:
                last_other = moment
        state.setdefault("lastOther", {})[path] = last_other
        stop = None
        for key in order:
            reply = replies[key]
            usage = reply["usage"]
            duration = None
            if reply["start"] and reply["last"] and 0 < reply["last"] - reply["start"] < 1800000:
                duration = reply["last"] - reply["start"]
            cached = count(usage.get("cache_read_input_tokens"))
            report(self.agent, dict(common, event="reply", time=reply["last"], baseUrl=self.base_url(),
                                    model=reply["model"], cachedTokens=cached, outputTokens=count(usage.get("output_tokens")),
                                    promptTokens=count(usage.get("input_tokens")) + cached
                                    + count(usage.get("cache_creation_input_tokens")),
                                    cacheWriteTokens=count(usage.get("cache_creation_input_tokens")) or None,
                                    durationMs=duration, stop=reply["stop"], toolCalls=reply.get("calls") or None))
            remember(state, "reported", key)
            state["model"] = reply["model"]
            stop = reply["stop"]
        if len(state.get("lastOther", {})) > 20:
            state["lastOther"] = {path: last_other}
        return stop

    # Settings: hooks go into ~/.claude/settings.json, next to whatever hooks are there already.

    def install(self, command):
        path = self.settings_path()
        settings = load_json(path)
        hooks = remove_json_hooks(settings)
        for event in self.events:
            group = {"hooks": [{"type": "command", "command": command + " " + event, "async": True, "timeout": 30}]}
            if event in self.tool_events:
                group = dict({"matcher": "*"}, **group)
            hooks.setdefault(event, []).append(group)
        save_json(path, settings)

    def remove(self):
        path = self.settings_path()
        if os.path.exists(path):
            settings = load_json(path)
            remove_json_hooks(settings)
            save_json(path, settings)

    def installed(self):
        return file_mentions(self.settings_path(), MARKER)


# -- Codex ------------------------------------------------------------------------------------------------------------
#
# Codex has hooks around every model request (PreModelRequest, PostModelRequest) with the tokens of each, so requests
# are timed by the hooks' own clock. The wait for the first token isn't known. The server is the session's model
# provider: its base_url in ~/.codex/config.toml, or the built-in local ones (Ollama, LM Studio).

class Codex:
    agent = "codex"
    events = ["PreModelRequest", "PostModelRequest", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostCompact", "Stop"]

    @staticmethod
    def home():
        return os.environ.get("CODEX_HOME") or os.path.join(HOME, ".codex")

    @classmethod
    def mcp_servers(cls, project, found):
        """The `[mcp_servers.<name>]` tables of Codex's config.toml."""
        mcp_from(read_toml(os.path.join(cls.home(), "config.toml")).get("mcp_servers"), found)

    def base_url(self, state, data):
        if "baseUrl" in state:
            return state["baseUrl"]
        config = read_toml(os.path.join(self.home(), "config.toml"))
        provider = None
        path = data.get("transcript_path")
        if path:  # The session's first lines name the provider it runs on, whatever profile chose it.
            try:
                with open(path, encoding="utf-8") as file:
                    for _ in range(5):
                        line = json.loads(file.readline() or "{}")
                        payload = line.get("payload") if isinstance(line.get("payload"), dict) else {}
                        if line.get("type") == "session_meta" and payload.get("model_provider"):
                            provider = payload["model_provider"]
                            break
            except (OSError, ValueError):
                pass
        provider = provider or config.get("model_provider") or "openai"
        custom = (config.get("model_providers") or {}).get(provider)
        url = None
        if isinstance(custom, dict) and custom.get("base_url"):
            url = custom["base_url"]
        elif provider in ("ollama", "lmstudio"):
            port = os.environ.get("CODEX_OSS_PORT") or ("11434" if provider == "ollama" else "1234")
            url = os.environ.get("CODEX_OSS_BASE_URL") or "http://localhost:%s/v1" % port
        elif provider == "openai":
            url = config.get("openai_base_url") or os.environ.get("OPENAI_BASE_URL") or "https://api.openai.com/v1"
        state["baseUrl"] = url
        return url

    def handle(self, event, data):
        session = short(data.get("session_id") or data.get("thread_id"), 120) or "default"
        common = {"session": session, "project": data.get("cwd"), "subagent": True if data.get("agent_id") else None}
        with State(self.agent, session) as state:
            if event == "PreModelRequest":
                requests = state.setdefault("requests", {})
                requests[str(data.get("request_id"))] = now_ms()
                if len(requests) > 50:
                    for key in list(requests)[:-50]:
                        del requests[key]
                attempt = count(data.get("attempt_number"))
                if attempt > 1:
                    report(self.agent, dict(common, event="retry", attempt=attempt - 1))
                url = self.base_url(state, data)
                if url and data.get("model"):
                    report(self.agent, dict(common, event="start", baseUrl=url, model=data.get("model")))
            elif event == "PostModelRequest":
                started = state.setdefault("requests", {}).pop(str(data.get("request_id")), None)
                url = self.base_url(state, data)
                if not url or not data.get("model"):
                    return
                usage = data.get("token_usage") if isinstance(data.get("token_usage"), dict) else {}
                status = data.get("status")
                ended = now_ms()
                report(self.agent, dict(common, event="reply", time=ended, baseUrl=url, model=data.get("model"),
                                        promptTokens=count(usage.get("input_tokens")),
                                        cachedTokens=count(usage.get("cached_input_tokens")),
                                        outputTokens=count(usage.get("output_tokens")),
                                        reasoningTokens=count(usage.get("reasoning_output_tokens")) or None,
                                        durationMs=ended - started if started and ended > started else None,
                                        stop={"failed": "error", "cancelled": "aborted"}.get(status),
                                        error=short(data.get("error"))))
            elif event == "UserPromptSubmit":
                if not state.get("task"):
                    state["task"] = True
                    report(self.agent, dict(common, event="task_start"))
                    send_mcp_servers(self, state, common)
            elif event == "Stop":
                if state.get("task"):
                    state["task"] = False
                    report(self.agent, dict(common, event="task_end", ok=True, stop="stop"))
            elif event in ("PreToolUse", "PostToolUse"):
                ended = event == "PostToolUse"
                report(self.agent, dict(common, event="tool_end" if ended else "tool_start", tool=data.get("tool_name"),
                                        callId=data.get("tool_use_id"), ok=True if ended else None))
            elif event == "PostCompact":
                report(self.agent, dict(common, event="compaction", stop=data.get("trigger")))

    def path(self):
        return os.path.join(self.home(), "hooks.json")

    def install(self, command):
        settings = load_json(self.path())
        hooks = remove_json_hooks(settings)
        for event in self.events:
            hooks.setdefault(event, []).append(
                {"hooks": [{"type": "command", "command": command + " " + event, "async": True, "timeout": 30}]})
        save_json(self.path(), settings)

    def remove(self):
        if os.path.exists(self.path()):
            settings = load_json(self.path())
            remove_json_hooks(settings)
            save_json(self.path(), settings)

    def installed(self):
        return file_mentions(self.path(), MARKER)


# -- GitHub Copilot CLI ----------------------------------------------------------------------------------------------
#
# Copilot CLI's hooks say when your prompt arrives, when each tool runs and when the agent stops; none is around a
# model request. When the agent stops, the replies are read from the session's events.jsonl, which records the
# tokens of each model call. The server is COPILOT_PROVIDER_BASE_URL, the setting for your own or a local model
# (GitHub's own service when it isn't set, which Tokenmeter ignores).

class CopilotCLI:
    agent = "copilot-cli"
    events = ["userPromptSubmitted", "preToolUse", "postToolUse", "postToolUseFailure", "agentStop", "sessionEnd"]
    usage_types = {"session.usage_record", "assistant.usage"}

    @staticmethod
    def path():
        return os.path.join(os.environ.get("COPILOT_HOME") or os.path.join(HOME, ".copilot"), "hooks", "tokenmeter.json")

    @staticmethod
    def base_url():
        return os.environ.get("COPILOT_PROVIDER_BASE_URL") or "https://api.githubcopilot.com"

    @staticmethod
    def mcp_servers(project, found):
        """`mcpServers` of Copilot's mcp-config.json and of the project's .mcp.json."""
        home = os.environ.get("COPILOT_HOME") or os.path.join(HOME, ".copilot")
        for path in (os.path.join(home, "mcp-config.json"), os.path.join(project, ".mcp.json")):
            settings = soft_json(path)
            if isinstance(settings, dict):
                mcp_from(settings.get("mcpServers") or settings.get("servers"), found)

    def handle(self, event, data):
        session = short(data.get("sessionId") or data.get("session_id"), 120) or "default"
        common = {"session": session, "project": data.get("cwd"),
                  "subagent": True if data.get("agentId") or data.get("agent_id") else None}
        with State(self.agent, session) as state:
            if data.get("transcriptPath"):
                state["transcript"] = data["transcriptPath"]
            if event == "userPromptSubmitted":
                if not state.get("task"):
                    state["task"] = True
                    report(self.agent, dict(common, event="task_start"))
                    send_mcp_servers(self, state, common)
            elif event in ("preToolUse", "postToolUse", "postToolUseFailure"):
                ended = event != "preToolUse"
                report(self.agent, dict(common, event="tool_end" if ended else "tool_start", tool=data.get("toolName"),
                                        ok=(event == "postToolUse") if ended else None))
            elif event in ("agentStop", "sessionEnd"):
                self.read(state, state.get("transcript"), common)
                if event == "agentStop" and state.get("task"):
                    state["task"] = False
                    report(self.agent, dict(common, event="task_end", ok=True, stop=short(data.get("stopReason"), 40)))

    def read(self, state, path, common):
        if not path:
            return
        usage_lines, messages = [], []
        for line in new_lines(state, path):
            kind = line.get("type")
            info = line.get("data") if isinstance(line.get("data"), dict) else {}
            if kind == "session.model_change" and info.get("newModel"):
                state["model"] = info["newModel"]
            elif kind in self.usage_types:
                usage_lines.append(line)
            elif kind == "assistant.message" and "outputTokens" in info:
                messages.append(line)
        # Usage records count every token of a call; older versions recorded only the reply's output tokens.
        if usage_lines:
            state["usageRecords"] = True
        for line in usage_lines if state.get("usageRecords") else messages:
            info = line["data"]
            key = line.get("id") or info.get("apiCallId") or info.get("id")
            if key and not remember(state, "reported", key):
                continue
            model = info.get("model") or info.get("modelId") or state.get("model") or os.environ.get("COPILOT_MODEL")
            if not model:
                continue
            duration = info.get("durationMs") if info.get("durationMs") is not None else info.get("duration")
            first = info.get("timeToFirstTokenMs") if info.get("timeToFirstTokenMs") is not None else info.get("ttftMs")
            cached = count(info.get("cacheReadTokens"))
            report(self.agent, dict(common, event="reply", time=iso_ms(line.get("timestamp")), baseUrl=self.base_url(),
                                    model=model, promptTokens=count(info.get("inputTokens")), cachedTokens=cached,
                                    outputTokens=count(info.get("outputTokens")) + count(info.get("reasoningTokens")),
                                    reasoningTokens=count(info.get("reasoningTokens")) or None,
                                    cacheWriteTokens=count(info.get("cacheWriteTokens")) or None,
                                    durationMs=count(duration) or None, ttftMs=count(first) or None))

    def install(self, command):
        hooks = {event: [{"type": "command", "bash": command + " " + event, "timeoutSec": 15}] for event in self.events}
        save_json(self.path(), {"version": 1, "hooks": hooks})

    def remove(self):
        if os.path.exists(self.path()):
            os.remove(self.path())

    def installed(self):
        return file_mentions(self.path(), MARKER)


# -- Mistral Vibe -----------------------------------------------------------------------------------------------------
#
# Vibe's hooks (hooks.toml) say when your message arrives, when each tool runs and when the agent's turn ends; none
# is around a model request. At the end of a turn the tokens of each model reply are read from the session's
# journal, whose format Vibe doesn't document, so this part may stop finding them after a Vibe update. Replies
# carry no times. The server is the provider of the active model in ~/.vibe/config.toml.

class MistralVibe:
    agent = "mistral-vibe"
    events = ["pre_agent", "post_agent", "pre_tool", "post_tool"]
    begin = "# >>> tokenmeter: added by Tokenmeter, removed by its Remove button"
    end = "# <<< tokenmeter"

    @staticmethod
    def home():
        return os.environ.get("VIBE_HOME") or os.path.join(HOME, ".vibe")

    def path(self):
        return os.path.join(self.home(), "hooks.toml")

    def model(self):
        """The active model's id and its provider's base URL."""
        config = read_toml(os.path.join(self.home(), "config.toml"))
        active = config.get("active_model")
        models = [m for m in config.get("models") or [] if isinstance(m, dict)]
        chosen = next((m for m in models if active in (m.get("alias"), m.get("name"))), None)
        if not chosen:
            return active, None
        provider = next((p for p in config.get("providers") or []
                         if isinstance(p, dict) and p.get("name") == chosen.get("provider")), {})
        return chosen.get("name") or active, provider.get("api_base")

    def mcp_servers(self, project, found):
        """The `[[mcp_servers]]` tables of Vibe's config.toml."""
        mcp_from(read_toml(os.path.join(self.home(), "config.toml")).get("mcp_servers"), found)

    def handle(self, event, data):
        session = short(data.get("session_id"), 120) or "default"
        common = {"session": session, "project": data.get("cwd"),
                  "subagent": True if data.get("parent_session_id") else None}
        with State(self.agent, session) as state:
            if event == "pre_agent":
                if not state.get("task"):
                    state["task"] = True
                    report(self.agent, dict(common, event="task_start"))
                    send_mcp_servers(self, state, common)
            elif event in ("pre_tool", "post_tool"):
                ended = event == "post_tool"
                report(self.agent, dict(common, event="tool_end" if ended else "tool_start", tool=data.get("tool_name"),
                                        callId=data.get("tool_call_id"),
                                        ok=data.get("tool_status") != "failure" if ended else None))
            elif event == "post_agent":
                self.read(state, data.get("transcript_path"), common)
                if state.get("task"):
                    state["task"] = False
                    report(self.agent, dict(common, event="task_end", ok=True, stop="stop"))

    def read(self, state, root, common):
        folder = os.path.join(root, "journal") if root else None
        if not folder or not os.path.isdir(folder):
            return
        model, url = self.model()
        if not model or not url:
            return
        for name in sorted(os.listdir(folder))[-3:]:
            if not name.endswith(".jsonl"):
                continue
            for line in new_lines(state, os.path.join(folder, name)):
                for found in completions(line):
                    key = found.get("action_id")
                    usage = (found.get("result") or {}).get("usage") or {}
                    if not isinstance(usage, dict) or (key and not remember(state, "reported", key)):
                        continue
                    report(self.agent, dict(common, event="reply", baseUrl=url, model=model,
                                            promptTokens=count(usage.get("input_tokens")),
                                            cachedTokens=count(usage.get("cached_input_tokens")),
                                            outputTokens=count(usage.get("output_tokens")),
                                            stop=(found.get("result") or {}).get("finish_reason")))

    def install(self, command):
        text = strip_block(read_text(self.path()), self.begin, self.end)
        block = [self.begin]
        for event in self.events:
            block += ["[[hooks]]", 'name = "tokenmeter-%s"' % event.replace("_", "-"), 'type = "%s"' % event,
                      "command = %s" % json.dumps(command + " " + event), "timeout = 15", ""]
        block[-1] = self.end
        write_text(self.path(), (text.rstrip() + "\n\n" if text.strip() else "") + "\n".join(block) + "\n")

    def remove(self):
        if os.path.exists(self.path()):
            write_text(self.path(), strip_block(read_text(self.path()), self.begin, self.end))

    def installed(self):
        return file_mentions(self.path(), MARKER)


def completions(value, depth=0):
    """The finished model replies in a journal line, wherever in it they are."""
    if depth > 6:
        return []
    if isinstance(value, dict):
        if value.get("type") == "completion_succeeded" and isinstance(value.get("result"), dict):
            return [value]
        return [found for item in value.values() for found in completions(item, depth + 1)]
    if isinstance(value, list):
        return [found for item in value for found in completions(item, depth + 1)]
    return []


# -- Editing settings files -------------------------------------------------------------------------------------------

def read_text(path):
    try:
        with open(path, encoding="utf-8") as file:
            return file.read()
    except OSError:
        return ""


def write_text(path, text):
    folder = os.path.dirname(path)
    os.makedirs(folder, exist_ok=True)
    mode = os.stat(path).st_mode & 0o777 if os.path.exists(path) else 0o644
    handle, temporary = tempfile.mkstemp(dir=folder, prefix=".tokenmeter-")
    with os.fdopen(handle, "w", encoding="utf-8") as file:
        file.write(text)
    os.chmod(temporary, mode)
    os.replace(temporary, path)


def load_json(path):
    text = read_text(path)
    if not text.strip():
        return {}
    value = json.loads(text)  # A file that isn't JSON stops the install rather than being overwritten.
    if not isinstance(value, dict):
        raise ValueError("%s doesn't hold a JSON object" % path)
    return value


def save_json(path, value):
    write_text(path, json.dumps(value, indent=2) + "\n")


def remove_json_hooks(settings):
    """Takes this script's hooks out of a {"hooks": {event: [{"matcher"?, "hooks": [...]}]}} settings object, leaving
    every other hook; returns the "hooks" object."""
    hooks = settings.get("hooks")
    if not isinstance(hooks, dict):
        hooks = settings["hooks"] = {}
    for event in list(hooks):
        groups = hooks[event]
        if not isinstance(groups, list):
            continue
        kept = []
        for group in groups:
            if isinstance(group, dict) and isinstance(group.get("hooks"), list):
                group["hooks"] = [hook for hook in group["hooks"]
                                  if not (isinstance(hook, dict) and MARKER in str(hook.get("command", "")))]
                if not group["hooks"]:
                    continue
            kept.append(group)
        if kept:
            hooks[event] = kept
        else:
            del hooks[event]
    return hooks


def strip_block(text, begin, end):
    pattern = re.compile(r"\n*" + re.escape(begin) + r".*?" + re.escape(end) + r"\n?", re.S)
    return pattern.sub("\n", text).strip("\n") + "\n" if text.strip() else ""


def file_mentions(path, marker):
    return marker in read_text(path)


AGENTS = {agent.agent: agent for agent in (ClaudeCode, Codex, CopilotCLI, MistralVibe)}


def hook_command():
    return "python3 " + shlex.quote(os.path.abspath(__file__))


def main(argv):
    if len(argv) >= 2 and argv[0] in ("install", "remove", "status"):
        agent = AGENTS.get(argv[1])
        if agent is None:
            print("Unknown agent %s; one of %s" % (argv[1], ", ".join(sorted(AGENTS))), file=sys.stderr)
            return 2
        try:
            if argv[0] == "install":
                agent().install(hook_command() + " " + agent.agent)
            elif argv[0] == "remove":
                agent().remove()
            else:
                print("installed" if agent().installed() else "notInstalled")
        except (OSError, ValueError) as error:
            print(str(error), file=sys.stderr)
            return 1
        return 0
    # A hook run: never fail, never print.
    try:
        agent = AGENTS.get(argv[0]) if argv else None
        if agent is None:
            return 0
        raw = sys.stdin.read()
        data = json.loads(raw) if raw.strip() else {}
        if not isinstance(data, dict):
            return 0
        event = argv[1] if len(argv) > 1 else data.get("hook_event_name") or data.get("hookEventName")
        if not event:
            return 0
        agent().handle(event, data)
        if event in ("SessionEnd", "sessionEnd") or int(time.time()) % 50 == 0:
            forget_old_state(agent.agent)
    except Exception:  # noqa: BLE001 - reporting must never disturb the agent
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
