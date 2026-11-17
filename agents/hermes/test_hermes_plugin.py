"""Checks the Hermes plugin against made-up hook calls. Run: python3 agents/hermes/test_hermes_plugin.py"""

import importlib.util
import json
import os
import shutil
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))


class HermesPluginTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.mkdtemp()
        os.environ["TOKENMETER_REPORTS_DIR"] = self.folder
        spec = importlib.util.spec_from_file_location("tokenmeter_hermes", os.path.join(HERE, "__init__.py"))
        self.plugin = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.plugin)

    def tearDown(self):
        shutil.rmtree(self.folder, ignore_errors=True)
        os.environ.pop("TOKENMETER_REPORTS_DIR", None)

    def lines(self):
        with open(os.path.join(self.folder, "hermes.jsonl"), encoding="utf-8") as file:
            return [json.loads(line) for line in file]

    def test_registers_every_hook(self):
        names = []

        class Context:
            def register_hook(self, name, callback):
                names.append(name)

        self.plugin.register(Context())
        self.assertEqual(sorted(names), sorted(self.plugin.HOOKS))

    def test_a_request_and_its_reply(self):
        p = self.plugin
        p.on_pre_llm_call(session_id="s", user_message="never written")
        p.on_pre_api_request(session_id="s", base_url="http://127.0.0.1:8000/v1", provider="custom", model="qwen",
                             started_at=1790000000.0, retry_count=1)
        p.on_post_api_request(session_id="s", base_url="http://127.0.0.1:8000/v1", provider="custom", model="qwen",
                              started_at=1790000000.0, first_chunk_at=1790000000.25, ended_at=1790000002.0,
                              api_duration=2.0, finish_reason="tool_calls",
                              usage={"input_tokens": 10, "cache_read_tokens": 30, "cache_write_tokens": 5, "output_tokens": 7})
        p.on_pre_tool_call("terminal", {"command": "secret"}, session_id="s", tool_call_id="c1")
        p.on_post_tool_call(tool_name="terminal", result="secret", session_id="s", tool_call_id="c1")
        p.on_api_request_error(session_id="s", base_url="http://127.0.0.1:8000/v1", model="qwen", error={"message": "busy"})
        p.on_post_compaction(session_id="s", before_tokens=9000, after_tokens=1000, reason="auto")
        p.on_post_llm_call(session_id="s", assistant_response="never written")
        lines = self.lines()
        self.assertEqual([line["event"] for line in lines],
                         ["task_start", "retry", "start", "reply", "tool_start", "tool_end", "reply", "compaction", "task_end"])
        reply = lines[3]
        self.assertEqual((reply["promptTokens"], reply["cachedTokens"], reply["outputTokens"], reply["durationMs"],
                          reply["ttftMs"], reply["time"]), (45, 30, 7, 2000, 250, 1790000002000))
        self.assertEqual(lines[2]["time"], 1790000000000)
        self.assertEqual((lines[4]["tool"], lines[5]["tool"], lines[5]["callId"]), ("terminal", "terminal", "c1"))
        self.assertEqual((lines[6]["stop"], lines[6]["error"]), ("error", "busy"))
        self.assertEqual((lines[7]["tokensBefore"], lines[7]["tokensAfter"]), (9000, 1000))
        self.assertNotIn("secret", open(os.path.join(self.folder, "hermes.jsonl")).read())
        self.assertNotIn("never written", open(os.path.join(self.folder, "hermes.jsonl")).read())

    def test_requests_without_a_server_are_left_out(self):
        self.plugin.on_post_api_request(session_id="s", model="qwen", usage={})
        self.assertFalse(os.path.exists(os.path.join(self.folder, "hermes.jsonl")))


if __name__ == "__main__":
    unittest.main()
