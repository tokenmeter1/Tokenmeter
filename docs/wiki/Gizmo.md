# Gizmo

Gizmo is a small android mascot, the same one that walks the Machine Room, that turns your token use into rewards.

![Gizmo](../images/linux-gizmo.png)

## How it works

- **Stars:** blue for input tokens, purple for output tokens, and gold for every few of those and for missions.
- **Levels** on lifetime tokens. Each unlocks an accessory, and Gizmo evolves every third level (four stages in all), bolting on machinery: Mk II gets shoulder caps, lit boots and load bars on its chest, Turbo a fan pack and ear vents, Prime gold trim and a gold antenna light. The first evolution also brings the **Hi-Vis Vest**. The **wardrobe** lets you choose what Gizmo wears, one item per slot.
- **Mood:** Gizmo's visor is a gauge. The needle swings right and the dial turns from grey to blue, amber and red as today gets busier than a typical day.
- **Daily missions**, a weekly goal, streaks, and a trophy for each record day.
- **Specialties:** titles for working well, beside the stars for working much. A finished day counts toward one when it had a real day's work and met the specialty's rule; volume alone earns nothing here. Three titles each (at 3, 10 and 30 days), with gold for each and an accessory with the second.
  - **Cache Apprentice, Cache Whisperer, Cache Wizard:** at least half of the day's input came from the prompt cache. Wizard Hat.
  - **Green Thumb, Green Knight, Green Baron:** 10% more tokens per watt-hour than your own last two weeks. Leaf Sprout.
  - **Idle Spotter, Idle Hunter, Idle Slayer:** models sat loaded and unused for under two hours. Slayer's Sword.
  - **Late Shift, Night Watch, Night Shift Operator:** at least half of the work ran between 22:00 and 06:00. Night Lantern.
  - **Tinkerer, Mechanic, Master Mechanic** (at 1, 3 and 10 fixes): a slowdown the Doctor saw on three days stayed away for a week of work. Trusty Wrench. Counted on each machine from what its own Doctor saw.
- **Machine Cup:** with another machine connected and sharing its usage history, your machines play a cup each week over five rounds: cached share of the input, tokens per watt-hour, typical writing speed and wait for the first token (on the models every machine ran), and hours a model sat loaded and unused. Every round is about how well a machine worked, never how much, and figures within 2% are a draw. The machine with the most rounds takes the week's cup.
- **Personality:** Gizmo bobs, blinks and hops when it has something to say, with lines that react to what your servers are doing. Pick a humor mode: Sarcastic, Wholesome, Unhinged, Corporate parody, or a different one each day.

Rewards are worked out from your usage history, so they include the days before Gizmo arrived.

![Specialties and the Machine Cup on Linux](../images/linux-gizmo-specialties-cup.png)

## One Gizmo on all your machines

With other machines connected, there is one Gizmo rather than one per machine. Its rewards count the tokens of every machine that shares its usage history, and a server two machines both watch is counted once. Its star economy, humor and outfit (the latest change wins), the rewards you've seen, missions and weekly goals are kept the same everywhere. Notifications stay per machine.

For it to work both ways, the machines must be in one [mesh](Mesh.md); with a Tokenmeter from before 0.7.8, each machine must list the other and both must share their usage history (see [Engines](Engines.md#one-usage-and-performance-for-all-your-machines)). Settings › Gizmo lists each connected machine and whether Gizmo is in sync with it.

## On every page

Gizmo stands in the bottom right corner of every page except the Machine Room and his own page, wearing the outfit picked in his wardrobe. He stands still and is drawn again only when something changes, so he costs nothing while you read.

- **When a page opens** he may speak up, in one line above the page (Mac and KDE app; it never covers a figure, **More** or a click on him opens his bubble with the rest, **×** waves it away), with the one thing worth knowing there: a Doctor finding, an open anomaly, a forecast with a deadline, a record day, an agent gone quiet, a machine of the mesh behind or offline, a model the Lab hasn't tested, or what the page is for on a first visit. **Show Me** scrolls to the figure and points at it with a laser; **Next** goes through the rest; **Not on This Page** and **Quiet Until Tomorrow** quiet him. Waving the same kind of note away three times keeps that kind quiet for a week.
- **Explain mode:** press **?** (or choose Explain This Page in the command palette, or click him when he has nothing to say). He stays in his corner and explains whatever figure the pointer rests on, with what his notes say about it now. On a phone, tap a figure. **Esc** ends it.
- **Where is…:** type a figure's name in the command palette ("where is first token") and it opens its page with Gizmo pointing at it.
- **Tours:** a first visit offers a three-stop tour of the page. It is offered once a page.
- **What's New:** after an update that brought something worth telling, he says it once, on the first page you open.
- **Ask Gizmo:** switched on under Settings › Gizmo, a question box joins his bubble (Mac and KDE app). Ask about the page in your own words ("why is this slower than yesterday?") and one of the models being monitored answers, as the Doctor's Explain button does. It gets only what Gizmo knows about the page: what each figure is and his notes on it now. Nothing leaves your machines, and nothing is asked unless you send a question.
- **His face** follows the page, not just the day: two serious notes make him overwhelmed, one makes him concerned, and on a page with nothing wrong a hard day shows only as busy.
- **Empty pages and a stopped service:** where a page has nothing to show yet, he stands in the middle of it instead of the corner, and on the service-stopped screen he says he can't see a thing.
- **On a phone** (web dashboard): press and hold a figure to have it explained, and swipe his bubble right or down to send it away (or end Explain mode or the tour).
- **Tour Guide:** have 15 figures explained (in Explain mode or on tours) and he earns the Tour Guide title and the **Laser Pointer** for his wardrobe.

How often he speaks up is **Gizmo on Pages**, under Settings › Gizmo:

| Level | What he does |
|---|---|
| Chatty | Says something each time a page opens: what's worth knowing there, or small talk |
| Helpful (default) | Only for a problem, something that changed, something new or a first visit, at most 6 times an hour, never the same note twice a day |
| Quiet | Never pops up; a count on him shows when he has something, and a click reads it |
| Off | Not on the pages; ? and the command palette still bring him to explain |

The level, muted pages and kinds, and tours taken are shared across the machines of your mesh. The web dashboard only reads, so what he has already said there is remembered in that browser.

## Settings

Under Settings › Gizmo (Mac) or the Gizmo section of Settings (Linux):

- **Star economy:** how many tokens a star costs. **Auto** sets it from your own history; or choose Light, Regular, Heavy or Firehose.
- **Humor** mode.
- **Notifications** for trophies, levels and evolutions.
- **Reset** starts the rewards over.

On the Mac, Gizmo's latest line, today's stars and missions are also in the menu bar panel.
