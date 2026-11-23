# The mesh

Tokenmeter's service runs on every machine you want to see: the workstations, the inference servers and wherever agents run. The services that belong together form a **mesh**. Every machine of a mesh knows all the others, so the window you open on any of them shows them all, with their usage history, findings and Machine Room recordings. A machine that joins one member has joined them all.

Everything about it is on the **Mesh** page, in the sidebar under App (since 0.7.10; before that it was part of Settings). A number on its sidebar row says how many machines are waiting to be let in.

## Machines find each other

Services on the same local network find each other by themselves. Each one announces itself the way printers and AirPlay speakers do (multicast DNS, as the service `_tokenmeter._tcp`), with its name, its port, its version and how many machines its mesh has, and listens for the others' announcements. What it hears shows on the Mesh page as **Found on This Network**, and in `tokenmeter mesh`.

Finding is not joining: a found machine is only listed, with a button.

- **Add** puts it in this machine's mesh (see below for when someone has to allow it).
- **Join Its Mesh** shows instead when this machine is alone and the found one is in a mesh already: this machine then asks to be let in there.

Tokenmeter only announces and listens. It never tries addresses to see what answers, and it scans no ports. It shares the mDNS port (5353) with Avahi, systemd-resolved or the Mac's own, without changing them, and tools such as `avahi-browse -rt _tokenmeter._tcp` see the services too.

Announcements stay inside one network segment. Machines on another VLAN or subnet, over a VPN such as Tailscale, or behind a firewall that drops multicast (UDP 5353) aren't found: add those by address, once. A machine that keeps to itself neither announces nor listens. To switch only the finding off, use **Find Machines on This Network** on the Mesh page, under This Machine.

## Putting machines in a mesh

There are two ways. Both work with a machine from the found list or with one address you type.

**Add a machine from one that is in the mesh.** On the **Mesh** page, press Add beside a found machine, or type the other machine's name or address (with `:port` if its port isn't 7733) and press Add. On the command line: `tokenmeter mesh add studio.local`, or `tokenmeter mesh add <name>` with the name it was found under.

- A machine that is in no mesh yet joins at once. You added it yourself, so nobody has to allow it there.
- A machine that is already in a mesh with others shows your machine as wanting to join; allow it there.
- A machine with a Tokenmeter from before 0.7.8 is read as before (its figures, and its history if it shares it) and joins by itself once it is updated.

**Ask from the new machine.** On the machine that should join, type the address of any member and press **Join Its Mesh**, or run `tokenmeter join <address or found name of any member>`. It then shows as **wants to join** on every machine of the mesh, with a notification. Press **Allow** on any one of them, once, or run `tokenmeter mesh allow <name>`.

## Allow, Not Now, Ignore

A machine that asks waits until someone decides:

- **Allow** lets it in everywhere.
- **Not Now** puts the request away for an hour. It comes back if the machine is still asking.
- **Ignore** puts it in the **Not let in** list and stops the notifications. It stays there, on every machine of the mesh, with **Allow After All**, so a wrong click can always be undone.

`tokenmeter mesh` lists the members, who is asking and who was put away. `tokenmeter mesh not-now <name>`, `ignore <name>`, `reconsider <name>` and `allow <name>` decide from the command line. A name can also be the machine's id or the first six characters of it, for two machines with one name.

## Removing a machine

Press Remove beside it on the Mesh page (or `tokenmeter mesh remove <name>`) and it is out on every machine: the others stop reading it and stop answering it as a member. The removed machine notices and is alone again. What it sent before stays in the Machine Room's recordings. It can ask again, or be added again, later.

## Machines that can't reach each other

Not every machine reaches every other: another VLAN, a firewall, a laptop on Wi-Fi. When a member can't reach another directly, it reads it through a member that reaches both, up to three machines in between, and its row says **through** and that member's name. One machine that both sides reach is enough to join two parts of a network: add it by address from one side, and the machines behind it come along. Tuning Lab runs can't go through another member.

Members keep each other's addresses and try the one that last worked first, so a machine whose address changed is found again through the others.

## What members share, and what everyone else can read

- **Members** read each other's live figures, usage history, findings and Machine Room recordings, whatever **Share Usage History Outside the Mesh** says.
- **Any other machine** that can reach the port can read the live figures (`/status`, `/metrics`, `/machine/history`) and nothing more, unless you switch **Share Usage History Outside the Mesh** on (Mesh page, under This Machine). Switch **Keep This Machine to Itself** on in Settings › Network to close it to every other machine; it is then out of reach of its mesh too.

Each member has a key of its own, handed over when it is let in, and signs what it asks the others with it. Removing a member makes the others refuse its key. Nothing is encrypted: on a network you don't trust, anyone who can listen could read the figures and the keys as they pass, so keep the port (7733) inside your own network or a VPN.

A machine that is in no mesh takes the first invitation it gets, so that adding a new server needs nothing done on the server. To have it ask you instead, switch **Join When Another Machine Adds This One** off on its Mesh page before adding it. On a machine without a window:

```sh
curl -X POST http://127.0.0.1:7733/settings -d '{"meshInvitations": false}'
```

## Coming from an earlier version

The machines you had under Other Machines in Settings are asked to join when the service starts on 0.7.8. A machine that is in no mesh yet joins by itself, as any machine you add does; one that is already in a mesh with others shows a request to allow there. A machine still on an earlier version is read as before and is asked again every two minutes, so it joins soon after it is updated.

Since 0.7.8 the service answers other machines from the start. A machine where you had switched Let Other Machines Read It off keeps to itself as before; the switch is now called **Keep This Machine to Itself**.
