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

For it to work both ways, the machines must be in one [mesh](Mesh.md); with a Tokenmeter from before 0.7.8, each machine must list the other under Other Machines and both must have **Share Usage History** switched on (see [Engines](Engines.md#one-usage-and-performance-for-all-your-machines)). Settings › Gizmo lists each connected machine and whether Gizmo is in sync with it.

## Settings

Under Settings › Gizmo (Mac) or the Gizmo section of Settings (Linux):

- **Star economy:** how many tokens a star costs. **Auto** sets it from your own history; or choose Light, Regular, Heavy or Firehose.
- **Humor** mode.
- **Notifications** for trophies, levels and evolutions.
- **Reset** starts the rewards over.

On the Mac, Gizmo's latest line, today's stars and missions are also in the menu bar panel.
