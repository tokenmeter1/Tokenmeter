#!/usr/bin/env python3
"""Sums up `strace -f -tt -k` output: the system calls of the last N seconds by thread, and for the busiest
threads the code that made them (the first frames of the program's own, demangled with `swift demangle`).

    Linux/tests/trace-summary.py <trace file> [seconds, 15 by default]
"""
import collections, re, subprocess, sys

path, window = sys.argv[1], float(sys.argv[2]) if len(sys.argv) > 2 else 15
calls = []  # (thread, seconds, name, frames)
for line in open(path, errors="replace"):
    if line.startswith(" > "):
        if calls:
            calls[-1][3].append(line[3:].strip())
        continue
    m = re.match(r"(\d+)\s+(\d+):(\d+):([\d.]+) (?:<\.\.\. )?(\w+)", line)
    if m:
        t = int(m.group(2)) * 3600 + int(m.group(3)) * 60 + float(m.group(4))
        calls.append((m.group(1), t, m.group(5), []))
if not calls:
    sys.exit("Nothing was traced.")
end = calls[-1][1]
recent = [c for c in calls if c[1] >= end - window]
by_thread = collections.Counter(c[0] for c in recent)
print(f"System calls of the last {window:g} s, by thread (a second):")
for thread, n in by_thread.most_common(8):
    names = collections.Counter(c[2] for c in recent if c[0] == thread)
    print(f"  {thread}: {n / window:.1f}  " + ", ".join(f"{k} {v}" for k, v in names.most_common(6)))

symbols = set()
def own(frames):
    picked = []
    for f in frames:
        m = re.search(r"\(([^+)]+)\+0x", f)
        if m and m.group(1).startswith("$s"):
            picked.append(m.group(1))
        if len(picked) == 4:
            break
    return tuple(picked)
for thread, _ in by_thread.most_common(3):
    stacks = collections.Counter(own(c[3]) for c in recent if c[0] == thread)
    for stack, _ in stacks.most_common(4):
        symbols.update(stack)
names = {}
if symbols:
    try:
        ordered = sorted(symbols)
        out = subprocess.run(["swift", "demangle", "--simplified", "--compact"], input="\n".join(ordered),
                             capture_output=True, text=True, timeout=60).stdout.splitlines()
        names = dict(zip(ordered, out))
    except Exception:
        pass
for thread, n in by_thread.most_common(3):
    print(f"Thread {thread}, the code behind its calls:")
    stacks = collections.Counter(own(c[3]) for c in recent if c[0] == thread)
    for stack, count in stacks.most_common(4):
        print(f"  {count}x")
        for s in stack or ("(no frame of the program's own)",):
            print("     " + names.get(s, s)[:200])
