#!/usr/bin/env python3
"""Tests for tokenmeter_hook.py: each agent's hooks fed made-up events the way the agent sends them, and the
installers run on made-up settings files. Run with `python3 agents/hooks/test_tokenmeter_hook.py`."""

import json
import os
import subprocess
import sys
import tempfile
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "tokenmeter_hook.py")


class Hooks(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.mkdtemp(prefix="tokenmeter-hook-")
        self.reports = os.path.join(self.folder, "reports")
        self.env = dict(os.environ, HOME=self.folder, TOKENMETER_REPORTS_DIR=self.reports,
                        CLAUDE_CONFIG_DIR=os.path.join(self.folder, ".claude"),
                        CODEX_HOME=os.path.join(self.folder, ".codex"),
                        COPILOT_HOME=os.path.join(self.folder, ".copilot"),
                        VIBE_HOME=os.path.join(self.folder, ".vibe"))
        for name in ("ANTHROPIC_BASE_URL", "COPILOT_PROVIDER_BASE_URL", "COPILOT_MODEL", "OPENAI_BASE_URL",
                     "CODEX_OSS_BASE_URL", "CODEX_OSS_PORT"):
            self.env.pop(name, None)

    def hook(self, agent, event, data, **env):
        result = subprocess.run([sys.executable, SCRIPT, agent] + ([event] if event else []),
                                input=json.dumps(data), capture_output=True, text=True,
                                env=dict(self.env, **env), timeout=30)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "", "a hook prints nothing: some agents read what it prints")
        return result

    def lines(self, agent):
        try:
            with open(os.path.join(self.reports, agent + ".jsonl")) as file:
                return [json.loads(line) for line in file]
        except OSError:
            return []

    def write_lines(self, path, lines, mode="w"):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, mode) as file:
            for line in lines:
                file.write(json.dumps(line) + "\n")

    def run_script(self, *args):
        return subprocess.run([sys.executable, SCRIPT] + list(args), capture_output=True, text=True, env=self.env)

    # Claude Code

    def test_claude_code(self):
        transcript = os.path.join(self.folder, "session.jsonl")
        usage1 = {"input_tokens": 12, "cache_read_input_tokens": 4000, "cache_creation_input_tokens": 300, "output_tokens": 2}
        usage1b = dict(usage1, output_tokens=180)
        self.write_lines(transcript, [
            {"type": "user", "timestamp": "2026-11-17T10:00:00.000Z", "message": {"role": "user", "content": "hi"}},
            {"type": "assistant", "timestamp": "2026-11-17T10:00:03.000Z",
             "message": {"id": "msg_1", "model": "qwen3-coder", "usage": usage1, "stop_reason": None}},
            {"type": "assistant", "timestamp": "2026-11-17T10:00:05.500Z",
             "message": {"id": "msg_1", "model": "qwen3-coder", "usage": usage1b, "stop_reason": "tool_use",
                         "content": [{"type": "text", "text": "secret plan"},
                                     {"type": "tool_use", "id": "t1", "name": "Bash", "input": {"command": "ls"}}]}},
        ])
        common = {"session_id": "s1", "transcript_path": transcript, "cwd": "/work/app"}
        url = {"ANTHROPIC_BASE_URL": "http://127.0.0.1:8080"}
        self.hook("claude-code", None, dict(common, hook_event_name="UserPromptSubmit", prompt="secret prompt"), **url)
        self.hook("claude-code", "PreToolUse", dict(common, tool_name="Bash", tool_use_id="t1", tool_input={"command": "ls"}), **url)
        self.hook("claude-code", "PostToolUse", dict(common, tool_name="Bash", tool_use_id="t1", tool_response="files"), **url)
        self.write_lines(transcript, [
            {"type": "user", "timestamp": "2026-11-17T10:00:07.000Z", "message": {"role": "user", "content": [{"type": "tool_result"}]}},
        ], "a")
        self.hook("claude-code", "PostToolBatch", common, **url)
        self.write_lines(transcript, [
            {"type": "assistant", "timestamp": "2026-11-17T10:00:09.000Z",
             "message": {"id": "msg_2", "model": "qwen3-coder", "stop_reason": "end_turn",
                         "usage": {"input_tokens": 50, "cache_read_input_tokens": 4300, "output_tokens": 40}}},
            {"type": "assistant", "timestamp": "2026-11-17T10:00:09.100Z",
             "message": {"id": "msg_x", "model": "<synthetic>", "usage": {"input_tokens": 0, "output_tokens": 0}}},
        ], "a")
        self.hook("claude-code", "Stop", common, **url)
        self.hook("claude-code", "Stop", common, **url)  # Again: nothing new to report.

        lines = self.lines("claude-code")
        self.assertEqual([line["event"] for line in lines],
                         ["task_start", "tool_start", "tool_end", "reply", "start", "reply", "task_end"])
        self.assertNotIn("secret", json.dumps(lines), "no prompt is written")
        self.assertEqual(lines[0]["askChars"], 13, "only the prompt's length")
        self.assertEqual(lines[2]["resultBytes"], 5, "and the size of the tool's answer, not the answer")
        self.assertNotIn("files", json.dumps(lines[2]))
        first, second = lines[3], lines[5]
        self.assertEqual(first["baseUrl"], "http://127.0.0.1:8080")
        self.assertEqual(first["promptTokens"], 4312)
        self.assertEqual(first["cachedTokens"], 4000)
        self.assertEqual(first["outputTokens"], 180, "the largest count of the message's blocks")
        self.assertEqual(first["durationMs"], 5500)
        self.assertEqual(first["stop"], "tool_use")
        self.assertEqual(first["toolCalls"], ["t1"], "the ids of the tool calls it asked for")
        self.assertNotIn("toolCalls", lines[5], "none when it asked for none")
        self.assertEqual(first["project"], "/work/app")
        self.assertEqual(second["durationMs"], 2000, "from the tool result to the reply")
        self.assertEqual(lines[4]["model"], "qwen3-coder", "the next request goes to the last model")
        self.assertEqual(lines[6]["stop"], "end_turn")
        self.assertTrue(all(line["v"] == 2 and line["agent"] == "claude-code" for line in lines))

    def test_claude_code_without_base_url(self):
        transcript = os.path.join(self.folder, "t.jsonl")
        self.write_lines(transcript, [{"type": "assistant", "timestamp": "2026-11-17T10:00:03Z",
                                       "message": {"id": "m", "model": "claude-x", "usage": {"input_tokens": 1, "output_tokens": 1}}}])
        self.hook("claude-code", "Stop", {"session_id": "s", "transcript_path": transcript})
        self.assertEqual(self.lines("claude-code")[0]["baseUrl"], "https://api.anthropic.com",
                         "Anthropic's own servers, which Tokenmeter ignores")

    def test_claude_code_install(self):
        settings = os.path.join(self.folder, ".claude", "settings.json")
        os.makedirs(os.path.dirname(settings))
        mine = {"matcher": "Bash", "hooks": [{"type": "command", "command": "echo mine"}]}
        with open(settings, "w") as file:
            json.dump({"model": "opus", "hooks": {"PreToolUse": [mine]}}, file)
        self.assertEqual(self.run_script("status", "claude-code").stdout.strip(), "notInstalled")
        self.assertEqual(self.run_script("install", "claude-code").returncode, 0)
        self.assertEqual(self.run_script("install", "claude-code").returncode, 0)  # Twice: still one of each.
        with open(settings) as file:
            value = json.load(file)
        self.assertEqual(value["model"], "opus", "other settings stay")
        self.assertEqual(value["hooks"]["PreToolUse"][0], mine, "other hooks stay")
        self.assertEqual(len(value["hooks"]["PreToolUse"]), 2)
        self.assertEqual(len(value["hooks"]["Stop"]), 1)
        hook = value["hooks"]["Stop"][0]["hooks"][0]
        self.assertTrue(hook["async"])
        self.assertTrue(hook["command"].startswith("python3 ") and hook["command"].endswith("tokenmeter_hook.py claude-code Stop"))
        self.assertEqual(self.run_script("status", "claude-code").stdout.strip(), "installed")
        self.assertEqual(self.run_script("remove", "claude-code").returncode, 0)
        with open(settings) as file:
            self.assertEqual(json.load(file), {"model": "opus", "hooks": {"PreToolUse": [mine]}})

    def test_broken_settings_are_left_alone(self):
        settings = os.path.join(self.folder, ".claude", "settings.json")
        os.makedirs(os.path.dirname(settings))
        with open(settings, "w") as file:
            file.write("{ not json")
        result = self.run_script("install", "claude-code")
        self.assertEqual(result.returncode, 1)
        with open(settings) as file:
            self.assertEqual(file.read(), "{ not json")

    # Codex

    def test_codex(self):
        os.makedirs(self.env["CODEX_HOME"])
        with open(os.path.join(self.env["CODEX_HOME"], "config.toml"), "w") as file:
            file.write('model = "gpt-5"\nmodel_provider = "openai"\n\n[model_providers.kapitsa]\nname = "Kapitsa"\n'
                       'base_url = "http://127.0.0.1:8000/v1" # local\n\n[profiles.local]\nmodel_provider = "kapitsa"\n')
        rollout = os.path.join(self.folder, "rollout.jsonl")
        self.write_lines(rollout, [{"timestamp": "x", "type": "session_meta", "payload": {"id": "th", "model_provider": "kapitsa"}}])
        common = {"session_id": "s2", "thread_id": "th", "turn_id": "u1", "transcript_path": rollout, "cwd": "/w",
                  "model": "qwen3-coder"}
        self.hook("codex", None, dict(common, hook_event_name="UserPromptSubmit", prompt="p"))
        self.hook("codex", None, dict(common, hook_event_name="PreModelRequest", request_id="r1", attempt_number=1, kind="sampling"))
        self.hook("codex", None, dict(common, hook_event_name="PostModelRequest", request_id="r1", status="completed",
                                       error=None, response_id="x",
                                       token_usage={"input_tokens": 9000, "cached_input_tokens": 8000, "output_tokens": 300,
                                                    "reasoning_output_tokens": 100, "total_tokens": 9300}))
        self.hook("codex", None, dict(common, hook_event_name="PreModelRequest", request_id="r2", attempt_number=2, kind="sampling"))
        self.hook("codex", None, dict(common, hook_event_name="PostModelRequest", request_id="r2", status="failed",
                                       error="connection refused", response_id=None, token_usage=None))
        self.hook("codex", None, dict(common, hook_event_name="PreToolUse", tool_name="shell", tool_use_id="c1", tool_input={}))
        self.hook("codex", None, dict(common, hook_event_name="PostToolUse", tool_name="shell", tool_use_id="c1", tool_input={}, tool_response={}))
        self.hook("codex", None, dict(common, hook_event_name="Stop", last_assistant_message="done", stop_hook_active=False))
        lines = self.lines("codex")
        self.assertEqual([line["event"] for line in lines],
                         ["task_start", "start", "reply", "retry", "start", "reply", "tool_start", "tool_end", "task_end"])
        reply = lines[2]
        self.assertEqual(reply["baseUrl"], "http://127.0.0.1:8000/v1", "the session's provider, from its rollout")
        self.assertEqual((reply["promptTokens"], reply["cachedTokens"], reply["outputTokens"]), (9000, 8000, 300))
        self.assertEqual(reply["reasoningTokens"], 100, "the thinking part of the output")
        self.assertIn("durationMs", reply)
        self.assertEqual(lines[3]["attempt"], 1)
        self.assertEqual((lines[5]["stop"], lines[5]["error"]), ("error", "connection refused"))

    def test_codex_built_in_local_provider(self):
        rollout = os.path.join(self.folder, "rollout.jsonl")
        self.write_lines(rollout, [{"type": "session_meta", "payload": {"model_provider": "lmstudio"}}])
        self.hook("codex", None, {"hook_event_name": "PreModelRequest", "session_id": "s", "request_id": "r",
                                  "attempt_number": 1, "model": "m", "transcript_path": rollout})
        self.assertEqual(self.lines("codex")[0]["baseUrl"], "http://localhost:1234/v1")

    def test_codex_install(self):
        path = os.path.join(self.env["CODEX_HOME"], "hooks.json")
        self.assertEqual(self.run_script("install", "codex").returncode, 0)
        with open(path) as file:
            value = json.load(file)
        self.assertEqual(sorted(value["hooks"]), sorted(["PreModelRequest", "PostModelRequest", "UserPromptSubmit",
                                                         "PreToolUse", "PostToolUse", "PostCompact", "Stop"]))
        self.assertTrue(value["hooks"]["PostModelRequest"][0]["hooks"][0]["async"])
        self.run_script("remove", "codex")
        with open(path) as file:
            self.assertEqual(json.load(file), {"hooks": {}})

    # Copilot CLI

    def test_copilot(self):
        events = os.path.join(self.folder, ".copilot", "session-state", "s3", "events.jsonl")
        self.write_lines(events, [
            {"type": "session.start", "data": {"sessionId": "s3"}, "timestamp": "2026-11-17T10:00:00Z"},
            {"type": "assistant.message", "data": {"content": "x", "outputTokens": 99}, "timestamp": "2026-11-17T10:00:02Z", "id": "a1"},
            {"type": "session.usage_record", "id": "u1", "timestamp": "2026-11-17T10:00:02Z",
             "data": {"model": "gpt-oss-20b", "inputTokens": 7000, "cacheReadTokens": 6000, "cacheWriteTokens": 0,
                      "outputTokens": 90, "reasoningTokens": 9, "durationMs": 3100}},
        ])
        url = {"COPILOT_PROVIDER_BASE_URL": "http://localhost:11434"}
        common = {"sessionId": "s3", "timestamp": 1800000000000, "cwd": "/w"}
        self.hook("copilot-cli", "userPromptSubmitted", dict(common, prompt="p"), **url)
        self.hook("copilot-cli", "preToolUse", dict(common, toolName="bash", toolArgs="{}"), **url)
        self.hook("copilot-cli", "postToolUse", dict(common, toolName="bash", toolArgs="{}", toolResult={}), **url)
        self.hook("copilot-cli", "agentStop", dict(common, transcriptPath=events, stopReason="end_turn"), **url)
        self.hook("copilot-cli", "sessionEnd", dict(common, reason="complete"), **url)
        lines = self.lines("copilot-cli")
        self.assertEqual([line["event"] for line in lines], ["task_start", "tool_start", "tool_end", "reply", "task_end"])
        reply = lines[3]
        self.assertEqual(reply["baseUrl"], "http://localhost:11434")
        self.assertEqual((reply["promptTokens"], reply["cachedTokens"], reply["outputTokens"], reply["durationMs"]),
                         (7000, 6000, 99, 3100), "a usage record, not the message's own output count")
        self.assertEqual(reply["reasoningTokens"], 9)
        self.assertNotIn("cacheWriteTokens", reply, "none written")

    def test_copilot_install(self):
        self.assertEqual(self.run_script("install", "copilot-cli").returncode, 0)
        with open(os.path.join(self.env["COPILOT_HOME"], "hooks", "tokenmeter.json")) as file:
            value = json.load(file)
        self.assertEqual(value["version"], 1)
        self.assertTrue(value["hooks"]["agentStop"][0]["bash"].endswith("copilot-cli agentStop"))
        self.assertEqual(self.run_script("status", "copilot-cli").stdout.strip(), "installed")
        self.run_script("remove", "copilot-cli")
        self.assertEqual(self.run_script("status", "copilot-cli").stdout.strip(), "notInstalled")

    # Mistral Vibe

    def test_vibe(self):
        home = self.env["VIBE_HOME"]
        os.makedirs(home)
        with open(os.path.join(home, "config.toml"), "w") as file:
            file.write('active_model = "local"\n\n[[providers]]\nname = "llamacpp"\napi_base = "http://127.0.0.1:8080/v1"\n\n'
                       '[[providers]]\nname = "mistral"\napi_base = "https://api.mistral.ai/v1"\n\n'
                       '[[models]]\nname = "devstral-small"\nprovider = "llamacpp"\nalias = "local"\n')
        session = os.path.join(home, "logs", "session", "s4")
        record = {"type": "action_result", "sequence": 3,
                  "payload": {"command": {"type": "completion_succeeded", "action_id": "a1",
                                          "result": {"finish_reason": "tool_calls", "parts": [],
                                                     "usage": {"input_tokens": 5000, "output_tokens": 70, "total_tokens": 5070,
                                                               "cached_input_tokens": 4500}}}}}
        self.write_lines(os.path.join(session, "journal", "0000000000000001.jsonl"), [{"type": "core_input", "sequence": 1}, record])
        common = {"session_id": "s4", "transcript_path": session, "cwd": "/w", "parent_session_id": None}
        self.hook("mistral-vibe", None, dict(common, hook_event_name="pre_agent", prompt="p"))
        self.hook("mistral-vibe", None, dict(common, hook_event_name="pre_tool", tool_name="bash", tool_call_id="c"))
        self.hook("mistral-vibe", None, dict(common, hook_event_name="post_tool", tool_name="bash", tool_call_id="c", tool_status="failure"))
        self.hook("mistral-vibe", None, dict(common, hook_event_name="post_agent", agent_name="default"))
        self.hook("mistral-vibe", None, dict(common, hook_event_name="post_agent", agent_name="default"))
        lines = self.lines("mistral-vibe")
        self.assertEqual([line["event"] for line in lines], ["task_start", "tool_start", "tool_end", "reply", "task_end"])
        self.assertFalse(lines[2]["ok"])
        reply = lines[3]
        self.assertEqual((reply["baseUrl"], reply["model"]), ("http://127.0.0.1:8080/v1", "devstral-small"))
        self.assertEqual((reply["promptTokens"], reply["cachedTokens"], reply["outputTokens"]), (5000, 4500, 70))

    def test_vibe_install(self):
        path = os.path.join(self.env["VIBE_HOME"], "hooks.toml")
        os.makedirs(os.path.dirname(path))
        with open(path, "w") as file:
            file.write('[[hooks]]\nname = "mine"\ntype = "post_tool"\ncommand = "echo"\n')
        self.run_script("install", "mistral-vibe")
        self.run_script("install", "mistral-vibe")
        with open(path) as file:
            text = file.read()
        self.assertEqual(text.count("tokenmeter-pre-agent"), 1)
        self.assertIn('name = "mine"', text)
        sys.path.insert(0, os.path.dirname(SCRIPT))
        import tokenmeter_hook
        hooks = tokenmeter_hook.simple_toml(text)["hooks"]
        self.assertEqual([hook["name"] for hook in hooks],
                         ["mine", "tokenmeter-pre-agent", "tokenmeter-post-agent", "tokenmeter-pre-tool", "tokenmeter-post-tool"])
        self.assertTrue(hooks[1]["command"].endswith("mistral-vibe pre_agent"))
        self.run_script("remove", "mistral-vibe")
        with open(path) as file:
            self.assertEqual(file.read(), '[[hooks]]\nname = "mine"\ntype = "post_tool"\ncommand = "echo"\n')

    # Odds and ends

    # MCP servers

    def write(self, path, text):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as file:
            file.write(text)

    def test_mcp_servers(self):
        project = os.path.join(self.folder, "work")
        self.write(os.path.join(self.folder, ".claude", ".claude.json"), json.dumps({
            "mcpServers": {"search": {"type": "http", "url": "https://mcp-box.local:8931/mcp?key=SECRET", "headers": {"Authorization": "Bearer SECRET"}}},
            "projects": {project: {"mcpServers": {"files": {"command": "/usr/local/bin/npx", "args": ["-y", "server", "--token", "SECRET"], "env": {"KEY": "SECRET"}}}}}}))
        self.write(os.path.join(project, ".mcp.json"), json.dumps({"mcpServers": {"github": {"url": "https://api.githubcopilot.com/mcp/"}, "off": {"command": "x", "disabled": True}}}))
        common = {"session_id": "m1", "cwd": project}
        self.hook("claude-code", None, dict(common, hook_event_name="UserPromptSubmit"))
        self.hook("claude-code", "Stop", common)
        self.hook("claude-code", None, dict(common, hook_event_name="UserPromptSubmit"))  # the same list isn't sent twice
        lines = [line for line in self.lines("claude-code") if line["event"] == "mcp_servers"]
        self.assertEqual(len(lines), 1)
        self.assertEqual(lines[0]["servers"], [{"name": "files", "command": "npx"},
                                               {"name": "github", "host": "api.githubcopilot.com", "port": 443},
                                               {"name": "search", "host": "mcp-box.local", "port": 8931}])
        self.assertNotIn("SECRET", json.dumps(self.lines("claude-code")), "no argument, header, key or path is sent")

        self.write(os.path.join(self.folder, ".codex", "config.toml"),
                   'model = "x"\n\n[mcp_servers.docs]\ncommand = "uvx"\nargs = ["docs-mcp", "--key", "SECRET"]\n\n[mcp_servers.search]\nurl = "http://10.0.0.7:8931/mcp"\n')
        self.hook("codex", "UserPromptSubmit", {"session_id": "c1", "cwd": project})
        sent = [line for line in self.lines("codex") if line["event"] == "mcp_servers"]
        self.assertEqual(sent[0]["servers"], [{"name": "docs", "command": "uvx"}, {"name": "search", "host": "10.0.0.7", "port": 8931}])

        self.write(os.path.join(self.folder, ".copilot", "mcp-config.json"), json.dumps({"mcpServers": {"notes": {"type": "local", "command": "node", "args": ["notes.js"]}}}))
        self.hook("copilot-cli", "userPromptSubmitted", {"sessionId": "p1", "cwd": project})
        sent = [line for line in self.lines("copilot-cli") if line["event"] == "mcp_servers"]
        self.assertEqual([server["name"] for server in sent[0]["servers"]], ["github", "notes"], "with the project's .mcp.json")

        self.write(os.path.join(self.folder, ".vibe", "config.toml"),
                   'active_model = "m"\n\n[[mcp_servers]]\nname = "fetch"\ntransport = "stdio"\ncommand = "uvx"\n\n[[mcp_servers]]\nname = "wiki"\ntransport = "http"\nurl = "http://wiki-box:9000/mcp"\n')
        self.hook("mistral-vibe", "pre_agent", {"session_id": "v1", "cwd": project})
        sent = [line for line in self.lines("mistral-vibe") if line["event"] == "mcp_servers"]
        self.assertEqual(sent[0]["servers"], [{"name": "fetch", "command": "uvx"}, {"name": "wiki", "host": "wiki-box", "port": 9000}])

    def test_bad_input_is_ignored(self):
        result = subprocess.run([sys.executable, SCRIPT, "claude-code"], input="not json", capture_output=True,
                                text=True, env=self.env)
        self.assertEqual((result.returncode, result.stdout), (0, ""))
        result = subprocess.run([sys.executable, SCRIPT, "nobody"], input="{}", capture_output=True, text=True, env=self.env)
        self.assertEqual(result.returncode, 0)

    def test_toml_reader(self):
        sys.path.insert(0, os.path.dirname(SCRIPT))
        import tokenmeter_hook
        value = tokenmeter_hook.simple_toml('a = 1\nb = "x # y"\n[t."k.q"]\nc = true\n[[arr]]\nn = 2\n[[arr]]\nn = 3\n')
        self.assertEqual(value, {"a": 1, "b": "x # y", "t": {"k.q": {"c": True}}, "arr": [{"n": 2}, {"n": 3}]})

    def test_iso_times(self):
        sys.path.insert(0, os.path.dirname(SCRIPT))
        import tokenmeter_hook
        self.assertEqual(tokenmeter_hook.iso_ms("2026-11-17T10:00:00.123456789Z"), 1794909600123)
        self.assertEqual(tokenmeter_hook.iso_ms("2026-11-17T10:00:00Z"), 1794909600000)
        self.assertEqual(tokenmeter_hook.iso_ms("2026-11-17T10:00:00.5+00:00"), 1794909600500)
        self.assertEqual(tokenmeter_hook.iso_ms(1794909600), 1794909600000)


if __name__ == "__main__":
    unittest.main()
