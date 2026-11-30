#!/usr/bin/env python3
# Installs a Tokenmeter reporter for a coding agent that runs where the Tokenmeter app can't install it itself: in a
# Docker container, a VM or on another computer. The app keeps a copy of this folder in ~/.tokenmeter/kit; share
# Tokenmeter's folder with the container (docker run -v ~/.tokenmeter:/tokenmeter) and run, inside it,
#
#   python3 /tokenmeter/kit/setup.py install <agent> [--name NAME] [--home FOLDER]
#   python3 /tokenmeter/kit/setup.py remove <agent> [--home FOLDER]
#   python3 /tokenmeter/kit/setup.py status <agent> [--home FOLDER]
#   python3 /tokenmeter/kit/setup.py list
#
# On a VM or another computer that shares no folder, Tokenmeter serves this script itself, with its address and key
# written in, and the reporters then post their reports to it over the network:
#
#   curl -fsS 'http://<tokenmeter's machine>:7733/agents/setup.py?key=<key>' | python3 - install <agent>
#
# (or --server http://<machine>:7733 --key <key> with a copy of the kit). The key is in Settings → Agents → Set Up.
#
# It puts the agent's reporter in place, as Settings → Agents does on Tokenmeter's own machine, and tells the
# reporters on this machine where their reports go (~/.tokenmeter/reporter.json) and which name to sign them with,
# so Settings shows the agent under Elsewhere. --name gives that name (the host name otherwise), and --home the
# agent's folder when it isn't the usual one. Python 3.8 or newer, standard library only.

import json
import os
import re
import socket
import subprocess
import sys
import time
import urllib.parse
import urllib.request

SERVER = ""  # written in when Tokenmeter serves this script
KEY = ""  # written in when Tokenmeter serves this script

# Where this script is; nothing when it was piped into python3, and then the kit comes from SERVER.
_HERE = globals().get("__file__")
KIT = os.path.dirname(os.path.abspath(_HERE)) if _HERE and _HERE != "<stdin>" else ""
HOME = os.path.expanduser("~")
TOKENMETER = os.path.join(HOME, ".tokenmeter")

# Each agent: its usual folder in the home folder, the variable that names another, the files its reporter needs
# (where in the agent's folder, and where in this kit), and what to do by hand afterwards. "hooks" agents run the
# shared hook script, which edits their settings; DeepSeek Harness loads its plugin from each profile's patch list.
AGENTS = {
    "oh-my-pi": {"title": "oh-my-pi", "folder": ".omp",
                 "files": [("agent/extensions/tokenmeter.ts", "oh-my-pi/tokenmeter.ts")],
                 "after": "Restart oh-my-pi."},
    "claude-code": {"title": "Claude Code", "folder": ".claude", "variable": "CLAUDE_CONFIG_DIR", "hooks": True,
                    "after": "Start a new Claude Code session. Requests count when ANTHROPIC_BASE_URL points at a "
                             "server Tokenmeter watches."},
    "codex": {"title": "Codex", "folder": ".codex", "variable": "CODEX_HOME", "hooks": True,
              "after": "Codex asks you to review the new hooks the next time it starts: approve them."},
    "copilot-cli": {"title": "GitHub Copilot CLI", "folder": ".copilot", "variable": "COPILOT_HOME", "hooks": True,
                    "after": "Requests count when COPILOT_PROVIDER_BASE_URL points at a server Tokenmeter watches."},
    "mistral-vibe": {"title": "Mistral Vibe", "folder": ".vibe", "variable": "VIBE_HOME", "hooks": True,
                     "after": "Requests count when the active model's provider is a server Tokenmeter watches."},
    "pi": {"title": "Pi", "folder": ".pi", "files": [("agent/extensions/tokenmeter.ts", "pi/tokenmeter.ts")],
           "after": "Restart Pi."},
    "opencode": {"title": "OpenCode", "folder": ".config/opencode",
                 "files": [("plugins/tokenmeter.ts", "opencode/tokenmeter.ts")], "after": "Restart OpenCode."},
    "openclaw": {"title": "OpenClaw", "folder": ".openclaw",
                 "files": [("extensions/tokenmeter/index.ts", "openclaw/index.ts"),
                           ("extensions/tokenmeter/package.json", "openclaw/package.json"),
                           ("extensions/tokenmeter/openclaw.plugin.json", "openclaw/openclaw.plugin.json")],
                 "after": "Run `openclaw plugins enable tokenmeter` and `openclaw config set "
                          "plugins.entries.tokenmeter.hooks.allowConversationAccess true`, then restart the gateway."},
    "hermes": {"title": "Hermes Agent", "folder": ".hermes",
               "files": [("plugins/tokenmeter/__init__.py", "hermes/__init__.py"),
                         ("plugins/tokenmeter/plugin.yaml", "hermes/plugin.yaml")],
               "after": "Run `hermes plugins enable tokenmeter`, then restart Hermes."},
    "deepseek-harness": {"title": "DeepSeek Harness", "folder": ".dsh",
                         "files": [("tokenmeter/tokenmeter.mjs", "deepseek-harness/tokenmeter.mjs")], "profiles": True,
                         "after": "Restart dsh. A profile made after installing needs installing again."},
}

HOOK_SCRIPT = os.path.join(TOKENMETER, "agents", "tokenmeter_hook.py")
BLOCK_START = "# >>> tokenmeter: added by Tokenmeter, removed by its Remove button"
BLOCK_END = "# <<< tokenmeter"


class Failure(Exception):
    pass


# -- Where things are --------------------------------------------------------------------------------------------------

def agent_home(agent, chosen=None):
    """The agent's folder: the one given, else the one its variable names, else the usual one."""
    if chosen:
        return os.path.abspath(os.path.expanduser(chosen))
    variable = AGENTS[agent].get("variable")
    if variable and os.environ.get(variable):
        return os.path.abspath(os.path.expanduser(os.environ[variable]))
    return os.path.join(HOME, AGENTS[agent]["folder"])


def detect_place():
    """"docker", "container" (Podman and others), "vm" or "computer"."""
    if os.path.exists("/.dockerenv"):
        return "docker"
    if os.path.exists("/run/.containerenv"):
        return "container"
    try:
        with open("/proc/1/cgroup", encoding="utf-8") as file:
            groups = file.read()
        if "docker" in groups:
            return "docker"
        if "kubepods" in groups or "containerd" in groups or "lxc" in groups:
            return "container"
    except OSError:
        pass
    try:
        answer = subprocess.run(["systemd-detect-virt", "--vm"], capture_output=True, text=True, timeout=3)
        if answer.returncode == 0 and answer.stdout.strip() not in ("", "none"):
            return "vm"
    except (OSError, subprocess.SubprocessError):
        pass
    for name in ("product_name", "sys_vendor"):
        try:
            with open("/sys/class/dmi/id/" + name, encoding="utf-8") as file:
                text = file.read().lower()
            if any(word in text for word in ("qemu", "kvm", "virtualbox", "vmware", "parallels", "utm", "virtual machine",
                                             "hyper-v", "apple virtualization", "bochs", "xen")):
                return "vm"
        except OSError:
            pass
    return "computer"


def shared_reports():
    """The reports folder next to this kit, when the kit is in a shared copy of Tokenmeter's folder."""
    if not KIT or SERVER:
        return None
    folder = os.path.join(os.path.dirname(KIT), "reports")
    return folder if os.path.isdir(folder) and os.path.basename(KIT) == "kit" else None


def same_folder(one, other):
    return os.path.realpath(one) == os.path.realpath(other)


def same_place(one, other):
    """Whether two folders are one, even when they are two mounts of the same shared folder (a container can see
    Tokenmeter's folder at both /tokenmeter and ~/.tokenmeter), which their paths can't tell: a file made in one is
    looked for in the other."""
    if same_folder(one, other):
        return True
    if not os.path.isdir(one) or not os.path.isdir(other):
        return False
    try:
        if os.path.samefile(one, other):
            return True
    except OSError:
        pass
    marker = os.path.join(other, ".tokenmeter-setup-%d-%d" % (os.getpid(), int(time.time() * 1000)))
    try:
        with open(marker, "w", encoding="utf-8") as file:
            file.write("")
    except OSError:
        return False
    try:
        return os.path.exists(os.path.join(one, os.path.basename(marker)))
    finally:
        try:
            os.remove(marker)
        except OSError:
            pass


# -- The reporters' settings on this machine -----------------------------------------------------------------------------

def read_setup():
    try:
        with open(os.path.join(TOKENMETER, "reporter.json"), encoding="utf-8") as file:
            value = json.load(file)
        return value if isinstance(value, dict) else {}
    except (OSError, ValueError):
        return {}


def write_setup(values):
    os.makedirs(TOKENMETER, exist_ok=True)
    path = os.path.join(TOKENMETER, "reporter.json")
    with open(path + ".tmp", "w", encoding="utf-8") as file:
        json.dump(values, file, indent=2)
        file.write("\n")
    os.replace(path + ".tmp", path)


def configure(name, reports):
    """Tells this machine's reporters where reports go and which name to sign them with; returns (folder, machine,
    place), with machine empty when this is Tokenmeter's own machine."""
    place = detect_place()
    if SERVER:
        # Over the network: the reporters post to Tokenmeter's machine instead of writing a file.
        machine = (name or socket.gethostname() or place).strip()[:80]
        values = read_setup()
        values.pop("reportsDir", None)
        values.update({"url": SERVER, "key": KEY, "machine": machine, "place": place})
        write_setup(values)
        return os.path.join(TOKENMETER, "reports"), machine, place
    reports = reports or shared_reports() or os.path.join(TOKENMETER, "reports")
    usual = os.path.join(TOKENMETER, "reports")
    elsewhere = bool(name) or place != "computer" or not same_folder(reports, usual)
    if not elsewhere:
        return reports, "", place
    if os.path.isdir(TOKENMETER) and shared_reports() and same_place(TOKENMETER, os.path.dirname(KIT)):
        # This machine's ~/.tokenmeter is Tokenmeter's own folder (the same share mounted twice, say), so a
        # reporter.json here would sign the reports of Tokenmeter's own machine too, and send them to a folder that
        # only exists in here.
        print("Tokenmeter's folder is shared at ~/.tokenmeter too, so this machine's reports can't carry their own "
              "name. Share it at /tokenmeter only to see this machine under Elsewhere.", file=sys.stderr)
        return reports, "", place
    machine = (name or socket.gethostname() or place).strip()[:80]
    values = read_setup()
    values["machine"] = machine
    values["place"] = place
    values.pop("url", None)
    values.pop("key", None)
    if same_folder(reports, usual):
        values.pop("reportsDir", None)
    else:
        values["reportsDir"] = os.path.abspath(reports)
    write_setup(values)
    return reports, machine, place


def say_hello(agent, reports, machine, place):
    """Tells Tokenmeter the reporter is in place, so Settings shows the agent under Elsewhere right away."""
    line = {"v": 2, "event": "hello", "agent": agent, "machine": machine, "place": place, "time": int(time.time() * 1000)}
    if SERVER:
        request = urllib.request.Request(SERVER.rstrip("/") + "/v1/agent-reports",
                                         data=json.dumps(line, separators=(",", ":")).encode() + b"\n",
                                         headers={"Content-Type": "application/json", "Authorization": "Bearer " + KEY})
        try:
            with urllib.request.urlopen(request, timeout=10) as answer:
                answer.read()
        except OSError as error:
            raise Failure("The reporter is installed, but Tokenmeter at %s didn't answer (%s). Check that this machine "
                          "can reach it and that Accept Reports From Other Machines is on." % (SERVER, error))
        return
    os.makedirs(reports, exist_ok=True)
    name = re.sub(r"[^A-Za-z0-9._-]+", "-", agent)
    with open(os.path.join(reports, name + ".jsonl"), "a", encoding="utf-8") as file:
        file.write(json.dumps(line, separators=(",", ":")) + "\n")


# -- Files -------------------------------------------------------------------------------------------------------------

def source(path):
    """A reporter file from the kit, or from Tokenmeter over the network."""
    if SERVER:
        url = "%s/agents/kit?file=%s&key=%s" % (SERVER.rstrip("/"), urllib.parse.quote(path), urllib.parse.quote(KEY))
        try:
            with urllib.request.urlopen(url, timeout=20) as answer:
                text = answer.read().decode("utf-8")
        except OSError as error:
            raise Failure("Couldn't fetch %s from Tokenmeter at %s: %s" % (path, SERVER, error))
        return text if text.endswith("\n") else text + "\n"
    try:
        with open(os.path.join(KIT, path), encoding="utf-8") as file:
            text = file.read()
    except OSError:
        raise Failure("The kit has no %s. Open Tokenmeter once on its own machine, which writes the kit again." % path)
    return text if text.endswith("\n") else text + "\n"


def read_text(path):
    try:
        with open(path, encoding="utf-8") as file:
            return file.read()
    except OSError:
        return ""


def write_text(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".tmp", "w", encoding="utf-8") as file:
        file.write(text)
    os.replace(path + ".tmp", path)


def replacing_block(text, lines):
    """`text` with the marked block replaced by `lines` (added at the end when there is none), or taken out when
    `lines` is None. The same as the app's AgentReporter.replacingBlock."""
    rest = text
    start = rest.find(BLOCK_START)
    if start >= 0:
        end = rest.find(BLOCK_END, start + len(BLOCK_START))
        if end >= 0:
            upper = end + len(BLOCK_END)
            if upper < len(rest) and rest[upper] == "\n":
                upper += 1
            lower = start
            while lower > 0 and rest[lower - 1] == "\n":
                lower -= 1
            rest = rest[:lower] + ("" if lower == 0 else "\n") + rest[upper:]
    if lines is None:
        return rest
    body = lines if lines.endswith("\n") else lines + "\n"
    kept = "" if not rest.strip() else (rest if rest.endswith("\n") else rest + "\n") + "\n"
    return kept + BLOCK_START + "\n" + body + BLOCK_END + "\n"


def entries(text):
    return [line for line in text.split("\n") if line.strip() and not line.strip().startswith("#")]


def adding_patch(text, lines):
    """A DeepSeek Harness patch list with the marked entries in it; a new profile's `[]` makes way for them."""
    rest = replacing_block(text, None)
    found = entries(rest)
    if len(found) == 1 and found[0].strip() == "[]":
        rest = "\n".join(line for line in rest.split("\n") if line.strip() != "[]")
    return replacing_block(rest, lines)


def removing_patch(text):
    rest = replacing_block(text, None)
    if entries(rest) or BLOCK_START not in text:
        return rest
    return (rest if rest.endswith("\n") or not rest else rest + "\n") + "[]\n"


def profile_patches(home):
    folder = os.path.join(home, "profiles")
    try:
        names = sorted(os.listdir(folder))
    except OSError:
        return []
    return [os.path.join(folder, name, "cordis.patch.yml") for name in names
            if os.path.exists(os.path.join(folder, name, "package.json"))]


def patch_lines(home):
    plugin = os.path.join(home, "tokenmeter", "tokenmeter.mjs")
    return "- insert:\n    - id: tokenmeter\n      name: '%s'\n      config: {}\n" % plugin


def run_hook_script(action, agent, home):
    environment = dict(os.environ)
    variable = AGENTS[agent].get("variable")
    if variable:
        environment[variable] = home
    answer = subprocess.run([sys.executable, HOOK_SCRIPT, action, agent], env=environment, capture_output=True, text=True)
    if answer.returncode != 0:
        raise Failure(answer.stderr.strip() or "The hook script couldn't change %s's settings." % AGENTS[agent]["title"])
    return answer.stdout.strip()


# -- Actions -----------------------------------------------------------------------------------------------------------

def install(agent, home):
    spec = AGENTS[agent]
    if spec.get("hooks"):
        write_text(HOOK_SCRIPT, source("hooks/tokenmeter_hook.py"))
        run_hook_script("install", agent, home)
    for target, path in spec.get("files", []):
        write_text(os.path.join(home, target), source(path))
    if spec.get("profiles"):
        patches = profile_patches(home)
        if not patches:
            raise Failure("DeepSeek Harness has no profile yet: run dsh once, then install again.")
        for patch in patches:
            write_text(patch, adding_patch(read_text(patch), patch_lines(home)))


def remove(agent, home):
    spec = AGENTS[agent]
    if spec.get("hooks") and os.path.exists(HOOK_SCRIPT):
        run_hook_script("remove", agent, home)
    if spec.get("profiles"):
        for patch in profile_patches(home):
            write_text(patch, removing_patch(read_text(patch)))
    for target, _ in spec.get("files", []):
        path = os.path.join(home, target)
        if os.path.exists(path):
            os.remove(path)


def status(agent, home):
    spec = AGENTS[agent]
    if not os.path.isdir(home):
        return "missing"
    if spec.get("hooks"):
        if not os.path.exists(HOOK_SCRIPT) or run_hook_script("status", agent, home) != "installed":
            return "notInstalled"
    for target, path in spec.get("files", []):
        installed = read_text(os.path.join(home, target))
        if not installed:
            return "notInstalled"
        if installed != source(path):
            return "outdated"
    if spec.get("profiles") and not any(BLOCK_START in read_text(patch) for patch in profile_patches(home)):
        return "notInstalled"
    return "installed"


def options(argv):
    """The words and the --name, --home, --reports, --server and --key options."""
    words, values = [], {}
    index = 0
    while index < len(argv):
        word = argv[index]
        if word in ("--name", "--home", "--reports", "--server", "--key"):
            if index + 1 >= len(argv):
                raise Failure("%s needs a value." % word)
            values[word[2:]] = argv[index + 1]
            index += 2
            continue
        if word.startswith(("--name=", "--home=", "--reports=", "--server=", "--key=")):
            key, value = word[2:].split("=", 1)
            values[key] = value
        else:
            words.append(word)
        index += 1
    return words, values


def main(argv):
    global SERVER, KEY
    try:
        words, values = options(argv)
        if values.get("server"):
            SERVER = values["server"].rstrip("/")
            SERVER = SERVER if "://" in SERVER else "http://" + SERVER
            KEY = values.get("key", KEY)
        if words[:1] == ["list"]:
            for agent, spec in AGENTS.items():
                print("%-18s %s" % (agent, spec["title"]))
            return 0
        if len(words) != 2 or words[0] not in ("install", "remove", "status"):
            print("usage: setup.py install|remove|status <agent> [--name NAME] [--home FOLDER] | list", file=sys.stderr)
            return 2
        action, agent = words
        if agent not in AGENTS:
            raise Failure("Unknown agent %s; one of %s." % (agent, ", ".join(AGENTS)))
        home = agent_home(agent, values.get("home"))
        title = AGENTS[agent]["title"]
        if action == "status":
            print(status(agent, home))
            return 0
        if action == "remove":
            remove(agent, home)
            print("Removed Tokenmeter's reporter from %s." % title)
            return 0
        if not os.path.isdir(home):
            print("%s isn't at %s yet; installing there anyway. Use --home if its folder is somewhere else." % (title, home))
        reports, machine, place = configure(values.get("name"), values.get("reports"))
        install(agent, home)
        if machine:
            say_hello(agent, reports, machine, place)
        print("Installed Tokenmeter's reporter for %s in %s." % (title, home))
        if machine:
            where = SERVER if SERVER else reports
            print("Reports go to %s, signed %s. Tokenmeter shows it under Elsewhere in Settings → Agents." % (where, machine))
        print(AGENTS[agent]["after"])
        return 0
    except Failure as error:
        print(str(error), file=sys.stderr)
        return 1
    except (OSError, ValueError) as error:
        print(str(error), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
