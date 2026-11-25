# Alerts

Tokenmeter can send a notification when something goes wrong. Alerts are off until you switch them on.

- **Mac:** Settings › Alerts.
- **Linux:** Settings › Alerts. Notifications are sent with `notify-send` (package `libnotify`, or `libnotify-bin` on Debian and Ubuntu).
- **Your phone:** through ntfy, see [On your phone](#on-your-phone).

| Alert | When |
|---|---|
| A server stops | A server that was up for 30 seconds or more stops answering for 10 seconds |
| Memory pressure turns critical | The system runs short of memory |
| Swap grows while a model is working | Swap grows by 1 GB or more within a minute while a model is working, a sign the model doesn't fit in memory |
| A machine runs hot or throttles | This computer or another one under Servers reaches 95 °C (CPU) or 90 °C (GPU), or slows down to cool off. Said again once it has cooled by 10 °C |
| A machine's disk is nearly full | Less than 5% or 10 GB is free where the home folder is |
| Another machine stops answering | A machine of the mesh, or one added on the Mesh page, that was answering hasn't for half a minute |
| Insights finds something high priority | A new [finding](Features.md#insights) of high priority opens, once per finding (at Aggressive sensitivity, the worth-knowing ones too) |
| A forecast says something will run out | A memory or queue forecast is made, only for a kind that has been scored at least 3 times and held at least 60% of them. It says it is a prediction |

## On your phone

Since 0.8.17 each alert you switched on can also go to your phone through [ntfy](https://ntfy.sh), a free notification service with apps for iPhone and Android, so no push server of Tokenmeter's own is needed.

1. Install the ntfy app on the phone (App Store or Google Play; F-Droid has it too).
2. In Tokenmeter, under **Settings › Alerts › On Your Phone**, press **New Private Topic**. It fills in an address such as `https://ntfy.sh/tokenmeter-4k2q9x7m1c8v3b6nqz5w`.
3. In the ntfy app, subscribe to the same topic: its name is the part after the last `/` (`tokenmeter-4k2q9x7m1c8v3b6nqz5w`).
4. Press **Send a Test**. A notification from this machine should arrive, and Settings says when it went or why it didn't.

Each alert shows its title and text, the machine's name as a tag beside a ⚠️, and opens the [web dashboard](Mesh.md#the-web-dashboard) on Insights when tapped. The link uses the machine's HTTPS address from `tailscale serve` when there is one, or else its Tailscale name. A machine without Tailscale sends no link, because its address at home wouldn't open anywhere else.

Every machine sends its own alerts, so set the topic on each machine whose alerts you want (the same topic is fine). At most 20 go out an hour from one machine, so a burst doesn't get the topic refused by ntfy.sh.

**Privacy:** anyone who knows a topic's name on ntfy.sh can read what is sent to it, which is why New Private Topic makes a long random one. The alerts say which model, server and machine they are about. To keep them to yourself entirely, run your own ntfy server (it can be on a machine of the mesh), put its address and topic in the field instead, such as `https://ntfy.example.com/tokenmeter`, and add an **Access Token** if the server asks for one. The token is sent as `Authorization: Bearer` and is never shown again or sent to another machine. Leave the address empty to send nothing.

The service sends the alerts, so they arrive whether a window is open or not. Nothing is sent to ntfy until a topic is set.

Gizmo has its own notifications (trophies, levels, evolutions), set under Settings › Gizmo. See [Gizmo](Gizmo.md).
