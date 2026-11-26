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
| A machine runs hot or throttles | Warning | This computer or another one under Servers reaches 95 °C (CPU) or 90 °C (GPU), or slows down to cool off. Said again once it has cooled by 10 °C |
| A machine's disk is nearly full | Warning | Less than 5% or 10 GB is free where the home folder is |
| Another machine stops answering | Critical | A machine of the mesh, or one added on the Mesh page, that was answering hasn't for half a minute |
| Insights finds something high priority | Warning | A new [finding](Features.md#insights) of high priority opens, once per finding (at Aggressive sensitivity, the worth-knowing ones too) |
| A forecast says something will run out | Info | A memory or queue forecast is made, only for a kind that has been scored at least 3 times and held at least 60% of them. It says it is a prediction |

Since 0.8.80 each alert also has its **all clear**: when the server answers again, memory pressure eases, the machine cools down, the disk has room again, the machine answers again or the Insights finding closes, the same places get a short message saying so (✅ on ntfy). Swap growth and forecasts are moments, so they have none.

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
```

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

Gizmo has its own notifications (trophies, levels, evolutions), set under Settings › Gizmo. See [Gizmo](Gizmo.md).
