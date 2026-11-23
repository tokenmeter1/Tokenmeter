# Alerts

Tokenmeter can send a notification when something goes wrong. Alerts are off until you switch them on.

- **Mac:** Settings › Alerts.
- **Linux:** Settings › Alerts. Notifications are sent with `notify-send` (package `libnotify`, or `libnotify-bin` on Debian and Ubuntu).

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

Gizmo has its own notifications (trophies, levels, evolutions), set under Settings › Gizmo. See [Gizmo](Gizmo.md).
