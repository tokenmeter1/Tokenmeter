# The mesh

Tokenmeter's service runs on every machine you want to see: the workstations, the inference servers and wherever agents run. The services that belong together form a **mesh**. Every machine of a mesh knows all the others, so the window you open on any of them shows them all, with their usage history, findings and Machine Room recordings. A machine that joins one member has joined them all.

Everything about it is on the **Mesh** page, in the sidebar under App (since 0.7.10; before that it was part of Settings). A number on its sidebar row says how many machines are waiting to be let in.

![The Mesh page](../images/linux-mesh.png)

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

## Installing on another machine

A machine without Tokenmeter can get its service from one that has it. **Install on Another Machine**, on the Mesh page, takes what you would give `ssh`: `machine`, `user@machine`, `user@machine:port`, or a name from your SSH configuration. Press **Install** and the service:

1. connects over SSH and asks what the machine is (Linux or macOS, and its processor),
2. finds the service package for it,
3. copies the package there and runs its installer,
4. waits for the new service to answer and adds it to this mesh. Nobody has to allow it there, because a fresh install is in no mesh.

On the command line: `tokenmeter mesh install user@machine`, which prints each step as it finishes.

SSH has to get in without asking for anything: with a key (`ssh-copy-id user@machine` sets one up), and to a machine it has connected to before. Tokenmeter never types a password and never accepts a new host's key for you; when either is what stops it, the card says so and what to run.

**Known here** lists machines this one already knows how to reach: the hosts of your SSH configuration, servers you added under Engines at another address, and hosts SSH has connected to before. They are read from files on this machine. Nothing is looked for on the network, and no machine is connected to until you press Install. `tokenmeter mesh install` without a machine prints the same list.

**Which machines it can install on.** Any machine of the same kind as this one (the service packs itself), and every kind whose service package is in `~/.tokenmeter/updates` here: put `tokenmeter-service-<version>-linux-aarch64.tar.gz` from the release there to install on a DGX Spark from an x86 desktop, for instance. On a Mac the service is set to start when you log in; for a Mac nobody logs in to, run its `install.sh --system` there afterwards (see [Install on macOS](Install-macOS.md)).

**Where SSH can't get in from here.** Press **Copy the Command** (or run `tokenmeter mesh offer`) and paste the line on the other machine:

```sh
curl -fsS http://<this machine>:7733/mesh/install.sh | sh
```

It fetches the service from this machine, installs it and asks to join; then press **Allow** here. This machine hands out the script and the package for half an hour after you press the button, and not otherwise. Like everything else between the machines, this goes over plain HTTP on your network.

## Allow, Not Now, Ignore

A machine that asks waits until someone decides:

- **Allow** lets it in everywhere.
- **Not Now** puts the request away for an hour. It comes back if the machine is still asking.
- **Ignore** puts it in the **Not let in** list and stops the notifications. It stays there, on every machine of the mesh, with **Allow After All**, so a wrong click can always be undone.

`tokenmeter mesh` lists the members, who is asking and who was put away. `tokenmeter mesh not-now <name>`, `ignore <name>`, `reconsider <name>` and `allow <name>` decide from the command line. A name can also be the machine's id or the first six characters of it, for two machines with one name.

## Removing a machine

Press Remove beside it on the Mesh page (or `tokenmeter mesh remove <name>`) and it is out on every machine: the others stop reading it and stop answering it as a member. The removed machine notices and is alone again. What it sent before stays in the Machine Room's recordings. It can ask again, or be added again, later.

## Updating the machines

Tokenmeter's service updates itself, and the mesh passes updates along. It is all under **Settings › General › Updates** (since 0.8.0) and in `tokenmeter update`.

**Where a later version comes from.** A machine looks in three places and takes the latest version it finds, the nearest copy first:

1. **The updates folder**, `~/.tokenmeter/updates` on that machine: service packages you built yourself (`scripts/package-service.sh`) or downloaded, named `tokenmeter-service-<version>-<platform>.tar.gz`. A service started with `TOKENMETER_UPDATES_FOLDER=/some/folder` looks there instead, for a folder several machines share.
2. **The other machines of the mesh.** They are always asked. A member hands over the latest package it has for the asking machine's platform: from its own updates folder, one it fetched before, or, for a machine of its own kind, a package made of the service it runs. So one machine with a way out, or one folder with the packages in it, is enough for the whole mesh, also for machines that reach it only through another member.
3. **The project's releases** on GitHub (once the repository is public; until then this finds nothing and says nothing).

**The three settings** are the mesh's, not one machine's: change one anywhere and it reaches every machine, the later change winning.

| Setting | Choices | At first |
|---|---|---|
| Look for Updates | Never, Every Day, Every Two Days | Every Day |
| Look In | Releases, Updates Folder, Both | Both |
| When One Is Found | Tell Me, Download and Tell Me, Install It | Download and Tell Me |

With **Install It**, every machine installs a later version when it finds one. With the other two, a notification says there is one, and you install it with a button:

- **Install on This Machine**, or `tokenmeter update install`.
- **Install on Every Machine**, or `tokenmeter update install --all`: this machine installs it, starts again and tells the others, which each fetch the package for their own platform and install it. The list under the buttons shows each machine's version and what it is doing. Each machine that installs it tells the ones it reaches in turn, so a machine this one can't reach directly hears of it from a member that can.
- **Update the Others** shows when this machine is ahead of some of them.

**Check Now** (`tokenmeter update check`) looks at once. When it finds nothing later (since 0.8.54) it says so, and what each place had: the updates folder empty, or holding only files that aren't service packages (a DMG, say) or packages for other systems; the other machines not answering or without a later one; the releases unreadable. When this machine is up to date but the updates folder holds a later package for another system (a Mac's package kept on a Linux machine, since 0.8.76), the machines running an earlier version are told to look for it, and it says so; **Update the Others** installs it on them at once. `tokenmeter update` prints how this machine and the mesh stand; `tokenmeter update set action install` (or `check`, `source`) changes a setting.

**What installing does.** The package is unpacked and checked: it has to be a service package for this platform, of the version that was offered, later than what runs, holding the program its manifest's checksum names, and that program has to start and say its version. A download is also checked against the checksum the release or the member gave. Then the new program is put where the running one is, and it takes over in the same process, so systemd, launchd or a terminal that started the service notices nothing. It is back in a second or two; nothing of the history is touched.

**Going back.** The program that ran before stays beside the new one (`tokenmeter.previous`). **Go Back** (`tokenmeter update back`) returns to it, and that machine doesn't install the version it left again by itself. Since 0.9.0 there is no going back to a version that can't read the history as the running one keeps it (0.9.0 moved it into a database; see [Troubleshooting](Troubleshooting.md#this-history-was-written-by-a-later-version)): Go Back is not offered then.

**Tokenmeter.app on a Mac** (since 0.8.56). A Mac service package can carry Tokenmeter.app beside the service: `scripts/package.sh` packs it in, and `scripts/package-service.sh` does when `TOKENMETER_APP` names one or the app `build-library-app.sh` left in the project folder is of the package's version. A Mac that installs such a package also puts the app in the place of its own (the copy that last opened, else /Applications), checked against the manifest's `app` checksum, keeps the old one for **Go Back**, quits the running window and opens the new one once the new service runs. A Mac hands on a package of its own service with its app inside when the two are of the same version. An app on a disk image is left alone, and so is one in a folder this user can't write to (Settings says so).

**What it doesn't update.** The KDE app and widget, and Tokenmeter.app from a package that doesn't carry it: they are updated with their own download, and keeps working with a later service. On Linux (since 0.8.56) the KDE window shows its own version, and when the service runs another one (install.sh or an update ran while the window was open) both show in amber; a click opens the window again as the installed version. On a Mac whose window is earlier than its service, the sidebar shows both versions in amber ("App 0.8.1 · Service 0.8.53", since 0.8.54) and Settings › General › Background Service says to install the later Tokenmeter.app. A Flatpak is updated by Flatpak, and a service whose program sits where it may not write says so instead of updating. A member with a Tokenmeter from before 0.8.0 has no updates through the mesh yet: update it once by hand, or [install over it](#installing-on-another-machine).

Members are trusted with this: a member can make the others install a package it hands them. That is what letting a machine into the mesh means, and it is why joining needs someone to allow it.

## Machines that host tools

A machine that runs only an MCP server belongs in the mesh like any other: install the service there (`install.sh --service-only`, or **Install on Another Machine**) and it reports its processor, memory, disk and network. Once a coding agent's reporter has sent its [MCP servers](Coding-Agents.md#mcp-servers-and-tool-hosts), a member one of them runs on says **hosts tools** on the Mesh page, with the servers' names, and the Agents page shows the process behind each server's port (since 0.8.3). Since 0.8.5 the Machine Room draws its servers as a teal workshop on its plot, with tool calls on their way to it.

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

## Viewers: phones, tablets and browsers

Since 0.8.10 a phone, a tablet or a browser on another machine can be let in as a **viewer**: it reads the mesh's pages and changes nothing. A viewer can't change a setting, add or remove a machine, run a Tuning Lab test or make a model write anything, and the service checks that on every request, so no app or web page can do more.

To add one, press **Add a Viewer** under **Viewers** on any member's Mesh page (or run `tokenmeter mesh viewer` on a machine without a window). It shows a six-digit code and a QR code for ten minutes. Scan the QR code with the phone's camera, or open the link and type the code. A code works once; five wrong codes in a row make it stop working.

![The Viewers section of the Mesh page with a pairing code and its QR code](../images/linux-mesh-viewers.png)

The link uses the machine's Tailscale name when Tailscale runs on it (read from `tailscale status`, which asks nothing of the network), else its Tailscale address, else its address on the local network. A phone with the Tailscale app switched on reaches the mesh from anywhere; without it, it has to be on the same network.

A viewer is let in on every member: the members pass the list of viewers on as they pass the list of machines. **Remove** on any member's Mesh page (or `tokenmeter mesh remove-viewer <name>`) shuts it out of all of them.

What a viewer may read: the live figures and the Monitor (`/status`, `/monitor`, `/servers`, `/server`, `/gpu`, `/machines`), the Machine Room (`/room`, `/room/campus`, `/room/history`, `/topology`), history and usage (`/history`, `/river`, `/performance`, `/performance/history`, `/usage`, `/costs`), Insights (`/insights`, `/insights/history`, `/insights/visibility`), sessions (`/xray`, `/xray/session`, `/xray/trace`, `/xray/tools`, `/dig`), what agents are running now (`/agents/live`), share cards (`/share/card`, with machine names, client names and request counts locked off), a picked stretch and the workload tests (`/room/stretch`, `/lab/workloads`, `/lab/workload/compare`), Gizmo, the Mesh page without its viewers and code, and `/feed` with those pages inside. Never the settings, saved engines (their keys), proxies, agents' setup, the MCP endpoint, or anything sent with a method other than GET.

How it signs in:

- An app keeps the viewer's key and signs each request with it, as members do (`x-tokenmeter-viewer`, `x-tokenmeter-time`, `x-tokenmeter-sign`: an HMAC-SHA256 of the method, path, time and viewer id). The key itself never crosses the network after pairing.
- A browser can't sign over plain `http://` (its crypto needs https), so pairing gives it a cookie instead: HttpOnly, SameSite=Strict, good for 30 days, made from the viewer's key so every member can check it and removing the viewer voids it.

The routes, for an app: `POST /viewer/pair` with `{"code": "123456", "name": "J's phone"}` answers the viewer's id and key and the mesh's machines with their addresses (`"browser": true` leaves the key out and sets the cookie only); `POST /viewer/session`, signed, sets the cookie for an app's web view; `GET /viewer` says who the viewer is and where the machines are (each with `dashboards`, where its web dashboard answers); `POST /viewer/signout` takes the cookie away. `GET /viewer/pass` (a viewer only) and `POST /viewer/pass` with `{"pass": "…"}` move a browser to another machine (see [When the viewer's machine stops answering](#when-the-viewers-machine-stops-answering)).

### The web dashboard

Since 0.8.12 every member serves a read-only dashboard at `/view/` on its status port, such as `http://studio.tail1234.ts.net:7733/view/`. The pairing link opens it: the code is filled in, so pressing **Pair** is all it takes. On a computer, type the code shown under Viewers. After that the browser keeps its cookie for 30 days.

It has six pages. **Mesh** shows every machine with its processor, graphics and memory use, and a machine's card opens its own page: its figures, its servers, what the Doctor found and its graphics cards. **Monitor** shows every inference server on every machine, with what the mesh writes in total. **Insights** lists what needs attention on every machine, the forecasts, what was found recently and the models still being learned; the number on its tab counts what needs attention (red when something is urgent), and the browser tab shows it too. **Machine Room** (since 0.8.13) draws the campus as the apps do, from the same painter files as the KDE app: tap a building for its drawer, and **Go inside** to watch its room. On a phone the campus is as wide as a small window, so swipe across it. **Sessions** (since 0.8.14) lists the coding agents' sessions of the last week, and one opens its tasks, where the time went, its tools and what happened along the way. **Usage** (since 0.8.14) shows the tokens of the last two weeks by day, the last week by model, and what the same tokens would have cost from the cloud. Since 0.8.52 a machine's page links the Doctor's **A batch slowed your chats** to its stretch (lanes, first tokens and the slowest tasks' wait strips), and this machine's page to its **workload tests** with the slots question's answer, both read only: a test is started from the app. All of them stay live through `/feed`, and when the service can't be reached the page keeps what it last read under a banner. Since 0.8.16 the browser also keeps each page's last answers, so the dashboard opened while no machine answers shows them, with the time they were read. On a phone the sidebar becomes a bar at the bottom.

![The web dashboard: the Monitor on a computer and the Mesh page on a phone](../images/web-mesh.png)

![The web dashboard's Machine Room on a computer and on a phone](../images/web-room.png)

![The web dashboard's Usage on a computer and Sessions on a phone](../images/web-usage.png)

The dashboard's files hold no figures, so the service hands them to anyone who reaches it; the pages behind them read as a viewer, and a browser that isn't paired only gets the sign-in form.

### On Android and iPhone

**Android:** the Tokenmeter app (`Android/`, since 0.8.15) shows the same dashboard full screen. It is installed from the `.apk` (there is no store listing): build it with `Android/build.sh` or take it from a CI run, copy it to the phone and open it. Scan the QR code from **Add a Viewer** with the camera and Android offers to open the link in Tokenmeter, which pairs with it; or type the machine and the code in the app. The app keeps the viewer's key and signs with it, so each time it opens it gets a fresh cookie from whichever machine of the mesh answers: the one that answered last, then every member's other addresses (its Tailscale name and address, its address at home). It asks nothing else of the network. Since 0.8.18 it can also join the tailnet itself, for a phone without the Tailscale app (or whose VPN slot another app holds): **Use Built-in Tailscale**, sign in once, and it reaches the machines over its own Tailscale node, which carries only Tokenmeter's requests. [More →](../../Android/README.md)

**iPhone and iPad:** there is no App Store app; the dashboard becomes one on the Home Screen instead (since 0.8.16). Open the machine's HTTPS address in Safari (see below), tap **Share**, then **Add to Home Screen**. Open Tokenmeter from its new icon and type the code from **Add a Viewer**: the Home Screen app keeps its own sign-in, apart from Safari's, so pair in the app itself. It opens full screen with the Tokenmeter icon, and when the mesh can't be reached (the Tailscale app off, say) it still opens and shows each page as it was last read, with the time under a banner; it picks up again as soon as a machine answers. What it keeps stays on the phone and is forgotten when the viewer is removed. Android's Chrome and desktop browsers can install the dashboard the same way (**Install app** or **Add to Home screen**).

![Pairing in Safari on an iPhone, with the Add to Home Screen tip, and the home-screen app opened with no connection, showing what it read last](../images/web-iphone.png)

**Alerts on the phone:** the dashboard shows what needs attention while it is open; for a notification when it isn't, set a ntfy topic under **Settings › Alerts › On Your Phone** (since 0.8.17). See [Alerts](Alerts.md#on-your-phone).

#### HTTPS with `tailscale serve`

Safari keeps the dashboard's files for opening offline only over HTTPS, and the status port speaks plain HTTP. Tailscale can put it on HTTPS with a certificate for the machine's Tailscale name, reachable only on your tailnet:

1. In the Tailscale admin console, under **DNS**, turn on **MagicDNS** and **HTTPS Certificates** (once for the tailnet).
2. On one machine of the mesh (any, but one that is usually on), run `tailscale serve --bg 7733` (with your status port if it isn't 7733). On a Mac with the Tailscale app it is `/Applications/Tailscale.app/Contents/MacOS/Tailscale serve --bg 7733`.
3. The dashboard is then at `https://studio.tail1234.ts.net/view/` (that machine's name). **Add a Viewer** on that machine notices and puts this address in its link and QR code.

`tailscale serve status` shows it and `tailscale serve --https=443 off` stops it. Use `serve`, not `funnel`, which would put the address on the public internet. Requests that come through `tailscale serve` (or any proxy on the machine, told apart by the X-Forwarded-For, Forwarded or Tailscale-User-Login headers it adds) are answered as another machine's, never as this machine's own, so they read only what a viewer may, and the cookie is marked Secure. The plain `http://…:7733/view/` address keeps working, as a dashboard without the offline copy.


### When the viewer's machine stops answering

Since 0.8.64 a viewer carries on with the next machine of the mesh when the one it reads through goes down (switched off, asleep, restarting). Every member knows every viewer, so any of them can let it in.

- **Android:** while the dashboard shows, the app asks its machine who the viewer is every 15 seconds. After two misses in a row it moves to the next machine that answers, trying the one that stopped last (with all its addresses), and opens the same page there. A message says which machine stopped answering. When none answers, the dashboard stays with what it read last under its banner, and the app keeps trying.
- **Web dashboard and iPhone:** a browser's cookie belongs to the machine that set it, so the dashboard also keeps a **pass**: signed with the viewer's key like the cookie, good for a week and fetched again every hour while the dashboard is open. When its machine misses a few times in a row (and doesn't answer once more), the dashboard asks the other members' dashboards whether they answer, in the mesh's order, and opens the first that does, on the same page. That machine trades the pass for a cookie of its own (`POST /viewer/pass`), and a blue banner says which machine stopped answering. Removing the viewer voids its pass on every member, as it does the cookie.

The dashboard asks only the mesh's own machines, and only while its machine doesn't answer; the page's security policy lets it ask those and nothing else. A page opened over HTTPS can't ask a plain `http://` address, so on HTTPS it moves only to machines that run `tailscale serve` too ([above](#https-with-tailscale-serve)): for an iPhone, run it on two or more machines. Each member tells the others its HTTPS address as it changes. On an iPhone the Home Screen app opens the other machine's dashboard in a sheet inside the app (iOS keeps a Home Screen app to its own address); it reads live there, and the next time the app opens on its own machine while that is still down, it moves again.


## Coming from an earlier version

The machines you had under Other Machines in Settings are asked to join when the service starts on 0.7.8. A machine that is in no mesh yet joins by itself, as any machine you add does; one that is already in a mesh with others shows a request to allow there. A machine still on an earlier version is read as before and is asked again every two minutes, so it joins soon after it is updated.

Since 0.7.8 the service answers other machines from the start. A machine where you had switched Let Other Machines Read It off keeps to itself as before; the switch is now called **Keep This Machine to Itself**.
