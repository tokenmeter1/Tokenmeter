# Alerts

Tokenmeter can send a notification when something goes wrong. Alerts are off until you switch them on.

- **Mac:** Settings › Alerts.
- **Linux:** Settings › Alerts. Notifications are sent with `notify-send` (package `libnotify`, or `libnotify-bin` on Debian and Ubuntu).
- **Your phone:** through ntfy, see [On your phone](#on-your-phone).

| Alert | Severity | When |
|---|---|---|
| A server stops | Critical | A server that was up for 30 seconds or more stops answering for 10 seconds |
| Memory pressure turns critical | Warning | The system runs short of memory |
| Swap grows while a model is working | Warning | Swap grows by 1 GB or more within a minute while a model is working, a sign the model doesn't fit in memory |
| A machine runs hot or throttles | Warning | This computer or another one under Machines reaches 95 °C (CPU) or 90 °C (GPU), or slows down to cool off. Said again once it has cooled by 10 °C |
| A machine's disk is nearly full | Warning | Less than 5% or 10 GB is free where the home folder is |
| Another machine stops answering | Critical | A machine of the mesh, or one added on the Mesh page, that was answering hasn't for half a minute |
| Insights finds something high priority | Warning | A new [finding](Features.md#insights) of high priority opens, once per finding (at Aggressive sensitivity, the worth-knowing ones too). Since 0.9.9 that includes a model whose requests end badly: a quarter or more of its recent ones cut off, aborted or failed, well above its normal |
| A target burns its budget | Critical or Warning | A [target](Targets.md) burns fast (Critical), steadily or has used its budget up (Warning). Each target can be told not to alert |
| Spending jumps | Warning, or Critical at a cap | A key's hour runs 3× its usual and $1 above it, a new key spends over $5 in its first hour, or a key reaches 80% (Warning) or 100% (Critical) of its daily cap. See [Spend](Spend.md); `tokenmeter spend rules --alert off` stops them |
| A forecast says something will run out | Info | A memory or queue forecast is made, only for a kind that has been scored at least 3 times and held at least 60% of them. It says it is a prediction |

Since 0.8.81 each alert also has its **all clear**: when the server answers again, memory pressure eases, the machine cools down, the disk has room again, the machine answers again or the Insights finding closes, the same places get a short message saying so (✅ on ntfy). Swap growth and forecasts are moments, so they have none.

## The rate limit

**Settings › Alerts › Rate Limit** sends at most **1 alert every 2 minutes** until you change it (1 to 60 alerts, every 0 to 60 minutes; 0 sends each as it comes). Alerts that come faster are held, not dropped: when the time is up, the held ones go out together as one summary ("3 alerts held back by the rate limit", a line each), as loud as the loudest of them. When an alert eases before it went out, neither it nor its all clear is sent. The same alert told again within 10 minutes (two machines both seeing a third one stop answering) goes out once.

The rate limit is for the channels (your phone). This computer's own desktop notifications show as they come.

## One machine sends for the mesh

In a [mesh](Mesh.md), one machine sends everyone's alerts: the first by name that the others can reach. Every machine still watches itself and shows its own desktop notifications, then hands the alert to the sender over the mesh, and the sender's channels and rate limit send it, with the machine's name on it. If the sender stops answering, the next machine by name takes over by itself, and its first alert is usually that the sender stopped answering. A machine that reaches no other member, or whose sender has no channel set, sends its own alerts with its own channels. Settings › Alerts says which machine sends.

So set the ntfy topic on the machine that sends (the first by name), and on any machine you want to send for itself when it is cut off.

## Recent alerts and the command

Settings › Alerts › Recent Alerts lists the last ones with what happened to each: sent to ntfy (or what ntfy answered), handed to the sender, held by the rate limit, sent in a summary. The service keeps 30 days in `alerts-log.json`; `GET /alerts/log` reads it.

On a machine with no screen, such as a [DGX Spark](DGX-Spark.md) installed with `--service-only`, the `tokenmeter` command does the same:

```
tokenmeter alerts                         which alerts are on, where they go, the rate limit and the sender
tokenmeter alerts on server-down          or off; also memory-pressure, swap-growth, too-hot, disk-full,
                                          machine-offline, insights, forecasts, all
tokenmeter alerts rate 1 2                at most 1 alert every 2 minutes (alerts rate off: no limit)
tokenmeter alerts ntfy https://ntfy.sh/your-topic     (alerts ntfy off: stop)
tokenmeter alerts test                    send a test alert to the topic
tokenmeter alerts log                     the last alerts and what each channel answered
tokenmeter alerts add email --server smtp.gmail.com --from spark@example.com --to you@example.com --user you@gmail.com
tokenmeter alerts add webhook --url https://hooks.slack.com/services/… --format slack
tokenmeter alerts add pushover --user <your user key>
tokenmeter alerts add gotify --url https://gotify.example.com
                                          each also takes --name, --min critical|warning|info, --quiet 23:00-07:00
tokenmeter alerts test Email              test one channel (alerts test alone tests ntfy)
tokenmeter alerts min ntfy warning        a channel's lowest severity; alerts quiet ntfy 23:00-07:00 (or off)
tokenmeter alerts remove Email
tokenmeter alerts heartbeat https://hc-ping.com/your-check   (alerts heartbeat off: stop)
```

`alerts add` asks for the password or token without showing it; a script can set `TOKENMETER_SECRET` instead. It is never put on the command line, where other users of the machine could see it.

## On your phone

Since 0.8.17 each alert you switched on can also go to your phone through [ntfy](https://ntfy.sh), a free notification service with apps for iPhone and Android, so no push server of Tokenmeter's own is needed.

1. Install the ntfy app on the phone (App Store or Google Play; F-Droid has it too).
2. In Tokenmeter, under **Settings › Alerts › On Your Phone**, press **New Private Topic**. It fills in an address such as `https://ntfy.sh/tokenmeter-4k2q9x7m1c8v3b6nqz5w`.
3. In the ntfy app, subscribe to the same topic: its name is the part after the last `/` (`tokenmeter-4k2q9x7m1c8v3b6nqz5w`).
4. Press **Send a Test**. A notification from this machine should arrive, and Settings says when it went or why it didn't.

Each alert shows its title and text, the machine's name as a tag beside 🚨 (Critical, sent as urgent), ⚠️ (Warning), ℹ️ (Info) or ✅ (all clear), and opens the [web dashboard](Mesh.md#the-web-dashboard) on Insights when tapped. The link uses the machine's HTTPS address from `tailscale serve` when there is one, or else its Tailscale name. A machine without Tailscale sends no link, because its address at home wouldn't open anywhere else.

In a mesh the machine that sends for the mesh needs the topic (see [One machine sends for the mesh](#one-machine-sends-for-the-mesh)); the same topic on every machine is fine. Besides the rate limit, at most 20 go out an hour from one machine, so a burst doesn't get the topic refused by ntfy.sh.

**Privacy:** anyone who knows a topic's name on ntfy.sh can read what is sent to it, which is why New Private Topic makes a long random one. The alerts say which model, server and machine they are about. To keep them to yourself entirely, run your own ntfy server (it can be on a machine of the mesh), put its address and topic in the field instead, such as `https://ntfy.example.com/tokenmeter`, and add an **Access Token** if the server asks for one. The token is sent as `Authorization: Bearer` and is never shown again or sent to another machine. Leave the address empty to send nothing.

The service sends the alerts, so they arrive whether a window is open or not. Nothing is sent to ntfy until a topic is set.

## Email, webhooks, Pushover and Gotify

Since 0.8.82 alerts can also go, under **Settings › Alerts › Where Alerts Go** or with `tokenmeter alerts add`, to:

| Channel | What it needs | What is sent |
| --- | --- | --- |
| Email | The mail server (such as `smtp.gmail.com`), STARTTLS on 587, TLS on 465 or neither, the address it is from and the addresses it goes to, and a user name and password if the server asks (for Gmail or iCloud, an app password) | Subject `[Critical] spark-1234: vLLM stopped`, the alert's text and the dashboard's link, in plain text. Sent with the system's `curl`, which is on macOS, Windows and nearly every Linux. |
| Webhook | An address | Tokenmeter's JSON (`status` `firing` or `resolved`, `id`, `severity`, `title`, `body`, `machine`, `sentBy`, `time`, `link`), or the message Slack's or Discord's incoming webhooks take. With a signing secret, `X-Tokenmeter-Signature: sha256=` the HMAC-SHA-256 of the body in hex, so your receiver can check it came from Tokenmeter. |
| [Pushover](https://pushover.net) | Your user key and an application's API token | Critical as an emergency, repeated every 5 minutes for an hour until you acknowledge it; Warning as normal; Info and every all clear quietly. |
| [Gotify](https://gotify.net) | Your server's address and an application's token | Priority 8 for Critical, 5 for Warning, 2 for Info and every all clear. |

Each channel, and ntfy too, has a **lowest severity** (only alerts at it or above go there) and **quiet hours** such as 23:00 to 07:00 in the machine's time, when only Critical alerts go. An all clear goes wherever its alert went. Recent Alerts and `tokenmeter alerts log` say, for each alert, which channels took it, which refused it and why, and which skipped it for quiet hours or severity. **Send a Test** sends one channel an Info alert whatever its rules.

Passwords and tokens are kept by the service on that machine and are never shown again, sent to another machine, or written to the alert log. In a mesh, set the channels on the machine that sends for the mesh (see [One machine sends for the mesh](#one-machine-sends-for-the-mesh)); a machine with no channel at all hands its alerts on.

## Setting another machine's alerts

Since 0.8.83, in a mesh, **Settings › Alerts › Settings For** picks another machine of the mesh: its switches, rate limit, ntfy topic, channels and heartbeat show and change there as they would on that machine, which keeps them. On a Mac the same is under **Settings › Alerts › Other Machines**. The command does it with `--machine`:

```
tokenmeter alerts --machine spark-1234                 what spark-1234's alerts are and where they go
tokenmeter alerts on disk-full --machine spark-1234
TOKENMETER_SECRET=… tokenmeter alerts add pushover --user <key> --machine spark-1234
tokenmeter alerts copy                                 this machine's channels on every machine of the mesh
```

**Use These Channels on Every Machine** (`tokenmeter alerts copy`) gives every member this machine's channels, ntfy topic and rate limit, passwords and tokens included, so whichever machine sends for the mesh sends the same way. Each machine's switches stay its own.

The machines ask each other over the signed `POST /mesh/alerts`, which only members may use. The mesh signs its requests but doesn't encrypt them, so these questions and answers are sealed as well: encrypted and checked with the asking member's key (HMAC-SHA-256 in counter mode with a separate check), and refused when older than 5 minutes. A password crosses the network only that way, and is never read back. Each machine notes in its log which member changed its alerts.

## Heartbeat

No alert can say that a machine lost power or that its service died. For that, make a check at a monitoring service of your own ([healthchecks.io](https://healthchecks.io), Uptime Kuma's push monitor, Better Stack's heartbeats) and put its address under **Settings › Alerts › Heartbeat**, or run `tokenmeter alerts heartbeat <address>`. The service calls it every 5 minutes, and when the calls stop, that service tells you. Each machine calls its own address. It is the only call Tokenmeter makes on a timer, and it goes to nothing but that address.

Gizmo has its own notifications (trophies, levels, evolutions), set under Settings › Gizmo. See [Gizmo](Gizmo.md).
