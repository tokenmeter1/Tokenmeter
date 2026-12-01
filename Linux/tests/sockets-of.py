#!/usr/bin/env python3
"""Lists a process's open sockets from /proc: protocol, local and remote address, TCP state. Used by
idle-budget.sh to show what an idle service still waits on.

    Linux/tests/sockets-of.py <pid>
"""
import os, socket, struct, sys

pid = sys.argv[1]
inodes = {}
for fd in os.listdir(f"/proc/{pid}/fd"):
    try:
        target = os.readlink(f"/proc/{pid}/fd/{fd}")
    except OSError:
        continue
    if target.startswith("socket:["):
        inodes[target[8:-1]] = fd
states = {"01": "ESTABLISHED", "02": "SYN_SENT", "03": "SYN_RECV", "04": "FIN_WAIT1", "05": "FIN_WAIT2",
          "06": "TIME_WAIT", "07": "CLOSE", "08": "CLOSE_WAIT", "09": "LAST_ACK", "0A": "LISTEN", "0B": "CLOSING"}

def address(text, six):
    host, port = text.split(":")
    raw = bytes.fromhex(host)
    if six:
        raw = b"".join(struct.pack("<I", struct.unpack(">I", raw[i:i + 4])[0]) for i in range(0, 16, 4))
        return f"[{socket.inet_ntop(socket.AF_INET6, raw)}]:{int(port, 16)}"
    return f"{socket.inet_ntop(socket.AF_INET, raw[::-1])}:{int(port, 16)}"

found = set()
for table in ("tcp", "tcp6", "udp", "udp6", "raw", "raw6"):
    try:
        lines = open(f"/proc/{pid}/net/{table}").read().splitlines()[1:]
    except OSError:
        continue
    for line in lines:
        f = line.split()
        if f[9] in inodes:
            found.add(f[9])
            state = states.get(f[3], f[3]) if table.startswith("tcp") else ""
            print(f"fd {inodes[f[9]]:>3} {table:<4} {address(f[1], table.endswith('6')):<28} -> {address(f[2], table.endswith('6')):<28} {state}")
others = len(inodes) - len(found)
if others:
    print(f"{others} other sockets (unix, netlink)")
