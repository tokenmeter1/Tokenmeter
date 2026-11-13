# Alerts

Tokenmeter can send a notification when something goes wrong. Alerts are off until you switch them on.

- **Mac:** Settings › General › Alerts.
- **Linux:** Settings › Alerts. Notifications are sent with `notify-send` (package `libnotify`, or `libnotify-bin` on Debian and Ubuntu).

| Alert | When |
|---|---|
| A server stops | A server that was up for 30 seconds or more stops answering for 10 seconds |
| Memory pressure turns critical | The system runs short of memory |
| Swap grows while a model is working | Swap grows by 1 GB or more within a minute while a model is working, a sign the model doesn't fit in memory |
| A machine runs hot or throttles | This computer or another one under Servers reaches 95 °C (CPU) or 90 °C (GPU), or slows down to cool off. Said again once it has cooled by 10 °C |
| A machine's disk is nearly full | Less than 5% or 10 GB is free where the home folder is |
| Another machine stops answering | A machine added under Other Machines that was answering hasn't for half a minute |

Gizmo has its own notifications (trophies, levels, evolutions), set under Settings › Gizmo. See [Gizmo](Gizmo.md).
