# Working on Tokenmeter for Linux

How to install and use it is in the wiki: [Install on Linux](../docs/wiki/Install-Linux.md). This is for changing it.

## What is where

| Path | What |
|---|---|
| `../Package.swift` | Builds the `tokenmeter` service from the shared files in `App/` and the Swift files here |
| `LinuxSystem.swift` | Memory, processes, listening ports and power from `/proc` and `/sys` |
| `LinuxGPU.swift` | The graphics cards: NVIDIA through `libnvidia-ml` or `nvidia-smi` (integrated graphics then left out), else AMD and others from sysfs |
| `CombineShim.swift` | Stand-ins for `ObservableObject`, `@Published` and `sink`, which Linux lacks |
| `Service.swift` | The command's entry point, the HTTP listener, and the routes every client reads |
| `Endpoints.swift` | The routes behind the app's Settings, Performance, Usage and Gizmo pages |
| `MonitorRoutes.swift` | The routes behind the Monitor's details, chart history and card order, "That's Like Reading" and other machines |
| `ServerRoutes.swift` | The routes behind the Servers section: the list of machines and each one's page |
| `Sockets.swift` | Plain-socket listener and connection (the Engine Proxy's client side), and desktop notifications |
| `kde/ui` | The pages, in plain Qt Quick, shared by the app and the widget |
| `kde/app` | The app's window |
| `kde/plasmoid` | The Plasma 6 widget; `install.sh` copies `kde/ui` into it as `contents/ui/shared` |
| `kde/mock` | Sample answers from the service, for working on the pages |
| `tests/fake_llama.py` | A stand-in llama.cpp server, used by CI and handy by hand |
| `tests/gpu.sh` | Checks which graphics card is reported on made-up computers (fake sysfs, nvidia-smi and NVIDIA library) |
| `tests/machines.sh` | Checks sharing the endpoint, watching another machine and its engines, and the Monitor's routes against a running service |
| `install.sh`, `tokenmeter.service` | The per-user installer and the systemd user unit |
| `flatpak/` | The Flatpak: its manifest, a small Qt window that opens `kde/app/main.qml` (install.sh compiles it too when it can, so Plasma shows Tokenmeter's task bar icon) and, with `--tray`, is Tokenmeter's icon in the notification area (`window/tray.cpp`), `tokenmeter-app` (its command) and `host-setup.sh`, which installs the service and widget outside the sandbox |

## The service

    swift build -c release
    .build/release/tokenmeter serve        # then, in another terminal:
    .build/release/tokenmeter status
    python3 Linux/tests/fake_llama.py      # a pretend llama-server on port 8080

Besides the routes the Mac app answers (`/status`, `/metrics`, `POST /v1/agent-reports`), the service answers
what the app's pages ask. Anything that changes a setting is accepted from this machine only, and once the
endpoint is open to the network other machines can read `/`, `/status`, `/metrics` and `/machine/history`, plus `/shared/history` once Share Usage History is on, and nothing else.

| Route | What |
|---|---|
| `GET /usage?machine=` | Tokens by day, all servers together and per server. `machine` is `all` (with the machines that share their history, the default), `here` or a machine's address |
| `GET`, `POST`, `DELETE /engines` | Servers added by hand |
| `GET`, `POST /settings` | Which alerts are on, and whether other machines can read the status endpoint (`shareStatus`) |
| `GET`, `POST /monitor` | What the status report leaves out about each server (extra figures, latest requests), named requests, and the order of the cards (`POST` saves `order`) |
| `GET /history?span=hour\|day` | The charts' last hour or day, one sample a minute |
| `GET /reading?prompt=&output=` | The Usage page's "That's Like Reading" comparison for that many tokens |
| `GET`, `POST`, `DELETE /machines` | Other machines running Tokenmeter, each with its last status report, whether its usage history is here (`sharesHistory`) and which of its servers get a Monitor card (`cards`) |
| `GET /servers`, `POST /servers` | The Servers section: this machine (`here`) then every other machine, each with whether it answers and its power, CPU, GPU and memory now; `POST` sets the electricity price (`rate` per kWh, `currency`) |
| `GET /server?id=&span=` | One machine's Servers page: its `MachineStats`, chart points over `minutes`, `hour` or `day`, and its inference servers with their share of memory and power |
| `GET /machine/history` | This machine's Servers charts for another Tokenmeter; other machines can read it like `/status` |
| `GET /shared/history` | This machine's usage and request history for another Tokenmeter, only while `shareHistory` is on in `/settings`; the one history route other machines can read |
| `GET`, `POST`, `DELETE /proxies` | Proxy routes |
| `GET`, `POST /agents` | Coding-agent reporters (install, remove) and the latest reports |
| `GET /performance?range=&machine=` | The Performance page's figures |
| `GET /costs?range=&server=&machine=`, `GET /costs/models?q=`, `POST /costs` | Cloud prices: the comparison, searching models, choosing one or fetching prices again |
| `GET`, `POST /gizmo` | The Gizmo page, and its actions (`open`, `close`, `seen`, `wear`, `preset`, `recalibrate`, `humor`, `notify`, `reset`) |
| `GET /room` | The Machine Room: every server as a room (desks, requests waiting, tokens flowing) with the Doctor's top finding |
| `GET /room/campus` | The Machine Room page: the campus scene, each building's drawer and inside (`insides`), the Activity lanes (`lanes`), the Topology lens (`topology`), the Performance lens's panels (`measures`), the live feed, the replay bar's track and marks (`timeline`) the service's clock and whether the campus was arranged by hand (`arranged`). `?at=<seconds since 1970>` answers with the room as it was recorded at that moment, with `replay` saying which moment and whether anything was recorded |
| `GET /drills` | Gizmo's incident drills: each one's number, title, question and the three verdicts. A drill is a slow agent task recorded on made-up machines; nothing of it reaches this machine's own pages |
| `GET /drill?drill=` | One drill's question, hints and recording span, never its answer |
| `GET /drill/room/campus?drill=&at=` | The drill's Machine Room at a moment of its recording (its moment when `at` is left out), shaped like `GET /room/campus`, with `drill` set for the drill bar |
| `GET /drill/xray?drill=`, `GET /drill/xray/session?drill=` | The drill's sessions, and its slow task's session with the wait strip, shaped like `GET /xray` and `GET /xray/session` |
| `GET /drill/reveal?drill=&verdict=&pin=` | The answer for a verdict (`model`, `tool` or `unseen`) and the figure pinned (its anchor): right or not, the figures that prove it, the red herring, the Doctor's finding then |
| `GET /drill/check?drill=` | Whether every figure the drill rests on is still there and still says what it did (`solvable`), for the tests |
| `POST /room/layout` | The Machine Room's own layout: `{"move": id, "onto": id}` makes two connected machines, or two buildings on one machine, trade places (add `at` when the page shows a recorded moment), and `{"reset": true}` puts the campus back as the Monitor lists it |

The rewards, missions, proxy, alerts and analysis are the Mac app's own code (`App/Gizmo*.swift`, `App/Proxy.swift`,
`App/Alerts.swift`, `App/RequestLog.swift`), so a change there changes both. The Gizmo answer carries its
sentences already written; the page only draws Gizmo (`kde/ui/GizmoAvatar.qml`, a port of `App/GizmoAvatar.swift`)
and lays the cards out.

## The pages

They run without a service on the sample answers in `kde/mock`:

    cd Linux/kde
    export QT_QUICK_CONTROLS_STYLE=RoomStyle QML_IMPORT_PATH="$PWD/ui" QML_XHR_ALLOW_FILE_READ=1
    qml6 app/main.qml -- --mock "file://$PWD/mock"
    qml6 app/main.qml -- --mock "file://$PWD/mock" --page usage

`--page` takes `monitor`, `usage`, `performance`, `sessions`, `lab`, `gizmo`, `room`, `engines` or `settings`, or `server:here` and `dig:here` for this machine's Servers and Dig Deeper pages. Each sample file is named
after its route (`mock/gizmo.json` for `GET /gizmo`); sample data can't be changed, so switches and buttons that
change a setting do nothing there. With `--mock` the window also leaves alone the size and place it keeps
(the `Window` group of `~/.config/tokenmeter-kde.conf`), so it always opens at 1180 x 800.

(`qml6` is `qml-qt6` or `/usr/lib/qt6/bin/qml` on some distributions.) The pages use only Qt Quick and Qt Quick
Controls. Every page of the window wears the Machine Room's colours, whatever the Plasma colour scheme: `app/main.qml`
gives the window the Room's navy palette (`Format.room` in `kde/ui/Format.js`), panels are `Card`s in the Room's
surface colour, and `QT_QUICK_CONTROLS_STYLE=RoomStyle` draws buttons, fields, switches and menus as the Room
does (`kde/ui/RoomStyle`, Fusion underneath; without it the pages still take the palette, in plain Fusion or
your desktop's controls). The state colours (violet answering, blue loading, green healthy, amber warning, red
serious, grey not running) come from `Format.tones(palette.window)`. The widget keeps following the Plasma theme,
since Plasma draws its pop-up, with the same state colours (a deeper shade of each on a light theme).

To try the widget without installing it, copy `kde/ui` to `kde/plasmoid/contents/ui/shared` and run
`plasmoidviewer -a kde/plasmoid` (from the `plasma-sdk` package).
