#!/usr/bin/env python3
# Checks agents/setup.py against a made-up home folder and a made-up shared Tokenmeter folder:
#   python3 agents/test_setup.py

import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
import urllib.parse
from http.server import BaseHTTPRequestHandler, HTTPServer

AGENTS = os.path.dirname(os.path.abspath(__file__))
KIT_FILES = ["setup.py", "hooks/tokenmeter_hook.py", "oh-my-pi/tokenmeter.ts", "pi/tokenmeter.ts", "opencode/tokenmeter.ts",
             "openclaw/index.ts", "openclaw/package.json", "openclaw/openclaw.plugin.json", "hermes/__init__.py",
             "hermes/plugin.yaml", "deepseek-harness/tokenmeter.mjs"]


class SetupTests(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp(prefix="tokenmeter-setup-")
        self.home = os.path.join(self.root, "home")
        self.share = os.path.join(self.root, "tokenmeter")
        os.makedirs(self.home)
        self.kit = self.make_kit(os.path.join(self.share, "kit"))
        os.makedirs(os.path.join(self.share, "reports"))

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    def make_kit(self, folder):
        for path in KIT_FILES:
            target = os.path.join(folder, path)
            os.makedirs(os.path.dirname(target), exist_ok=True)
            shutil.copy(os.path.join(AGENTS, path), target)
        return folder

    def run_setup(self, *args, kit=None, env=None):
        environment = {key: value for key, value in os.environ.items()
                       if key not in ("CLAUDE_CONFIG_DIR", "CODEX_HOME", "COPILOT_HOME", "VIBE_HOME",
                                      "TOKENMETER_REPORTS_DIR", "TOKENMETER_MACHINE")}
        environment["HOME"] = self.home
        environment.update(env or {})
        return subprocess.run([sys.executable, os.path.join(kit or self.kit, "setup.py")] + list(args),
                              env=environment, capture_output=True, text=True)

    def read(self, *parts):
        with open(os.path.join(*parts), encoding="utf-8") as file:
            return file.read()

    def lines(self, agent):
        path = os.path.join(self.share, "reports", agent + ".jsonl")
        return [json.loads(line) for line in self.read(path).splitlines() if line.strip()]

    def test_hook_agent_in_a_container(self):
        answer = self.run_setup("install", "claude-code", "--name", "dev-box")
        self.assertEqual(answer.returncode, 0, answer.stderr)
        settings = json.loads(self.read(self.home, ".claude", "settings.json"))
        self.assertIn("tokenmeter_hook.py", json.dumps(settings["hooks"]))
        setup = json.loads(self.read(self.home, ".tokenmeter", "reporter.json"))
        self.assertEqual(setup["machine"], "dev-box")
        self.assertEqual(os.path.realpath(setup["reportsDir"]), os.path.realpath(os.path.join(self.share, "reports")))
        hello = self.lines("claude-code")[-1]
        self.assertEqual((hello["event"], hello["agent"], hello["machine"]), ("hello", "claude-code", "dev-box"))
        self.assertIn(hello["place"], ("docker", "container", "vm", "computer"))
        self.assertEqual(self.run_setup("status", "claude-code").stdout.strip(), "installed")

        # A hook run there signs its lines with the machine's name and writes them to the shared folder.
        hook = os.path.join(self.home, ".tokenmeter", "agents", "tokenmeter_hook.py")
        event = json.dumps({"hook_event_name": "UserPromptSubmit", "session_id": "s1", "cwd": "/work"})
        subprocess.run([sys.executable, hook, "claude-code"], input=event, text=True,
                       env={"HOME": self.home, "PATH": os.environ.get("PATH", "")}, check=True)
        task = self.lines("claude-code")[-1]
        self.assertEqual((task["event"], task["machine"]), ("task_start", "dev-box"))

        self.assertEqual(self.run_setup("remove", "claude-code").returncode, 0)
        self.assertNotIn("tokenmeter_hook.py", self.read(self.home, ".claude", "settings.json"))

    def test_plugin_agent_and_its_status(self):
        self.assertEqual(self.run_setup("status", "oh-my-pi").stdout.strip(), "missing")
        os.makedirs(os.path.join(self.home, ".omp"))
        self.assertEqual(self.run_setup("status", "oh-my-pi").stdout.strip(), "notInstalled")
        self.assertEqual(self.run_setup("install", "oh-my-pi", "--name", "vm1").returncode, 0)
        installed = self.read(self.home, ".omp", "agent", "extensions", "tokenmeter.ts")
        self.assertEqual(installed, self.read(AGENTS, "oh-my-pi", "tokenmeter.ts"))
        self.assertEqual(self.run_setup("status", "oh-my-pi").stdout.strip(), "installed")
        self.assertEqual(self.run_setup("remove", "oh-my-pi").returncode, 0)
        self.assertEqual(self.run_setup("status", "oh-my-pi").stdout.strip(), "notInstalled")

    def test_custom_folder(self):
        custom = os.path.join(self.root, "codex-home")
        os.makedirs(custom)
        answer = self.run_setup("install", "codex", "--home", custom, "--name", "box")
        self.assertEqual(answer.returncode, 0, answer.stderr)
        self.assertIn("tokenmeter_hook.py", self.read(custom, "hooks.json"))
        self.assertFalse(os.path.exists(os.path.join(self.home, ".codex", "hooks.json")))
        # The agent's own variable names the folder just as well.
        self.assertEqual(self.run_setup("status", "codex", env={"CODEX_HOME": custom}).stdout.strip(), "installed")

    def test_deepseek_profiles(self):
        profile = os.path.join(self.home, ".dsh", "profiles", "work")
        os.makedirs(profile)
        open(os.path.join(profile, "package.json"), "w").close()
        with open(os.path.join(profile, "cordis.patch.yml"), "w") as file:
            file.write("[]\n")
        self.assertEqual(self.run_setup("install", "deepseek-harness", "--name", "box").returncode, 0)
        patch = self.read(profile, "cordis.patch.yml")
        self.assertIn("id: tokenmeter", patch)
        self.assertNotIn("[]", patch)
        self.assertIn(os.path.join(self.home, ".dsh", "tokenmeter", "tokenmeter.mjs"), patch)
        self.assertEqual(self.run_setup("remove", "deepseek-harness").returncode, 0)
        self.assertEqual(self.read(profile, "cordis.patch.yml").strip(), "[]")

    def test_folder_shared_at_home_keeps_the_host_unsigned(self):
        # The container sees Tokenmeter's folder at its own ~/.tokenmeter: a reporter.json there would sign the
        # reports of Tokenmeter's own machine too, so none is written.
        shutil.rmtree(self.share)
        tokenmeter = os.path.join(self.home, ".tokenmeter")
        kit = self.make_kit(os.path.join(tokenmeter, "kit"))
        os.makedirs(os.path.join(tokenmeter, "reports"))
        answer = self.run_setup("install", "pi", "--name", "box", kit=kit)
        self.assertEqual(answer.returncode, 0, answer.stderr)
        self.assertIn("/tokenmeter", answer.stderr)
        self.assertFalse(os.path.exists(os.path.join(tokenmeter, "reporter.json")))

    def test_same_share_mounted_twice_is_one_folder(self):
        # Colima and Lima can mount Tokenmeter's folder at both /tokenmeter and ~/.tokenmeter: neither the paths nor
        # the inode numbers tell, so a file made in one is looked for in the other.
        import importlib.util
        from unittest import mock
        spec = importlib.util.spec_from_file_location("tokenmeter_setup", os.path.join(AGENTS, "setup.py"))
        setup = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(setup)
        other = os.path.join(self.root, "other")
        os.makedirs(other)
        with mock.patch.object(setup, "same_folder", return_value=False), \
                mock.patch.object(setup.os.path, "samefile", return_value=False):
            self.assertTrue(setup.same_place(self.share, self.share))
            self.assertFalse(setup.same_place(self.share, other))
        self.assertEqual(sorted(os.listdir(self.share)), ["kit", "reports"], "the marker is cleaned up")

    def test_over_the_network(self):
        # A stand-in for Tokenmeter's status endpoint: the kit by ?file=, the setup script with its address and key
        # written in, and reports that need the key.
        received = []

        class Tokenmeter(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def answer(self, code, text):
                self.send_response(code)
                self.end_headers()
                self.wfile.write(text.encode())

            def do_GET(self):
                url = urllib.parse.urlparse(self.path)
                query = urllib.parse.parse_qs(url.query)
                if query.get("key") != ["k1"]:
                    return self.answer(403, "key")
                if url.path == "/agents/setup.py":
                    with open(os.path.join(AGENTS, "setup.py"), encoding="utf-8") as file:
                        script = file.read()
                    server = "http://" + self.headers["Host"]
                    script = script.replace('SERVER = ""  # written in when Tokenmeter serves this script', 'SERVER = "%s"' % server)
                    script = script.replace('KEY = ""  # written in when Tokenmeter serves this script', 'KEY = "k1"')
                    return self.answer(200, script)
                if url.path == "/agents/kit" and query.get("file", [""])[0] in KIT_FILES:
                    with open(os.path.join(AGENTS, query["file"][0]), encoding="utf-8") as file:
                        return self.answer(200, file.read())
                self.answer(404, "no")

            def do_POST(self):
                body = self.rfile.read(int(self.headers["Content-Length"])).decode()
                if self.headers.get("Authorization") != "Bearer k1":
                    return self.answer(403, "key")
                received.extend(json.loads(line) for line in body.splitlines() if line.strip())
                self.answer(200, "{}")

        server = HTTPServer(("127.0.0.1", 0), Tokenmeter)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        address = "http://127.0.0.1:%d" % server.server_port

        # The command Settings gives: the served script, piped into python3.
        script = subprocess.run(["python3", "-c", "import urllib.request,sys; sys.stdout.write(urllib.request.urlopen("
                                 "'%s/agents/setup.py?key=k1').read().decode())" % address], capture_output=True, text=True).stdout
        environment = {"HOME": self.home, "PATH": os.environ.get("PATH", "")}
        answer = subprocess.run([sys.executable, "-", "install", "claude-code", "--name", "vm1"], input=script,
                                env=environment, capture_output=True, text=True)
        self.assertEqual(answer.returncode, 0, answer.stderr)
        self.assertIn("tokenmeter_hook.py", self.read(self.home, ".claude", "settings.json"))
        setup = json.loads(self.read(self.home, ".tokenmeter", "reporter.json"))
        self.assertEqual((setup["url"], setup["key"], setup["machine"]), (address, "k1", "vm1"))
        self.assertNotIn("reportsDir", setup)
        self.assertEqual((received[-1]["event"], received[-1]["machine"]), ("hello", "vm1"))

        # The hooks post their lines there, signed with the machine's name, and write no file.
        hook = os.path.join(self.home, ".tokenmeter", "agents", "tokenmeter_hook.py")
        event = json.dumps({"hook_event_name": "UserPromptSubmit", "session_id": "s1", "cwd": "/work"})
        subprocess.run([sys.executable, hook, "claude-code"], input=event, text=True, env=environment, check=True)
        self.assertEqual((received[-1]["event"], received[-1]["machine"]), ("task_start", "vm1"))
        self.assertFalse(os.path.exists(os.path.join(self.home, ".tokenmeter", "reports", "claude-code.jsonl")))

        # A plugin agent, from a copy of the kit with --server and --key.
        os.makedirs(os.path.join(self.home, ".pi"))
        answer = self.run_setup("install", "pi", "--server", address, "--key", "k1")
        self.assertEqual(answer.returncode, 0, answer.stderr)
        self.assertEqual(self.read(self.home, ".pi", "agent", "extensions", "tokenmeter.ts"), self.read(AGENTS, "pi", "tokenmeter.ts"))

        # A wrong key is refused, and says so.
        answer = self.run_setup("install", "pi", "--server", address, "--key", "nope")
        self.assertEqual(answer.returncode, 1)
        self.assertIn("Couldn't fetch", answer.stderr)

    def test_unknown_agent(self):
        answer = self.run_setup("install", "nope")
        self.assertEqual(answer.returncode, 1)
        self.assertIn("Unknown agent", answer.stderr)


if __name__ == "__main__":
    unittest.main()
