# Long-Home

An atmospheric indie game and narrative-driven mountaineering descent simulation built with Godot Engine 4.2.

> *"The game is about consequence, not conquest. You don't win by reaching the summit. You win by returning intact, having made good decisions before and after the summit."*

## Table of Contents

- [Overview](#overview)
- [Core Philosophy](#core-philosophy)
- [Features](#features)
- [Getting Started](#getting-started)
- [Controls](#controls)
- [Project Structure](#project-structure)
- [Architecture](#architecture)
- [Game Systems](#game-systems)
- [Documentation](#documentation)
- [Development Status](#development-status)
- [Related Repositories](#related-repositories)

---

## Overview

**Long-Home** is an atmospheric indie Godot game that delivers a narrative-driven mountaineering descent simulation focusing on the psychological tension of returning from a summit. This indie survival game explores what traditional mountain games ignore - what happens after the climb, when fatigue sets in, weather turns, and every decision carries weight.

As a first-person mountain survival experience, Long-Home combines realistic terrain simulation with consequence-driven gameplay. The game emphasizes environmental storytelling and diegetic feedback systems, creating an immersive alpine descent where players must read the mountain rather than a dashboard.

**Engine:** Godot 4.2
**Language:** GDScript
**Version:** 0.1.0-alpha

---

## Core Philosophy

### Design Pillars

1. **Consequence over Conquest** - Focus on the descent, not the ascent
2. **Judgment Under Fatigue** - Decision-making deteriorates with exhaustion
3. **Organic Teaching** - No UI popups; players learn through environment and consequences
4. **Diegetic First** - In-world perspective (maps are physical, info is earned)
5. **Ethical Streaming** - Respectful handling of failure/death moments
6. **Silence as Tool** - Audio and quiet moments create tension
7. **Realistic Risk** - Based on actual mountaineering accident reports

### Key Mantras

- *"The player should feel like they are reading the mountain, not a dashboard"*
- *"The drone never steals focus from the mountain"*
- *"The camera does not look away—but it does not exploit"*
- *"Witness without harm"*

---

## Features

### 19 Major Systems

| System | Status | Description |
|--------|--------|-------------|
| **Terrain & World** | Complete | Five procedural mountains with descents of 600 to 1350 m over 1.7 to 3.9 km of line, each a chain of stretches: couloirs, bowls, cliff bands, glaciers, gates, icy pitches, forks (DEM loading optional); rendered meshes + collision, slope analysis, 12 surface types, 6 terrain zones; ribs, crags, gullies and outcrops, with drawn rock, snow, ice and scree; low-poly forests, krummholz, snags, logs, boulders and talus placed from the terrain, with colliders; the range, its valley and its forests beyond the edge of the map; glaciers with icefalls, moraines and open or snow-bridged crevasses |
| **Footing & Movement** | Complete | One traction model for boots, crampons, axe and hands: Tobler walking pace, grip-margin slips, slow face-in downclimbing, timed crampon changes, landing impacts; a jointed climber in the clothes and with the gear that was packed, animated for each of these movements and for how tired, cold or hurt they are |
| **Glaciers & Crevasses** | Complete | Probing ahead with the axe, snow bridges that give way under load and warmth, falls into the slot carved into the terrain, front-pointing out or waiting for a rescue |
| **Avalanches** | Complete | A daily snowpack and bulletin (five-level danger, avalanche problems by aspect and elevation), human-triggered and natural slabs, sluffs, wet slides and serac falls run as Voellmy flows over the terrain, crowns and debris carved in, being caught, the airbag, burial and digging out, snow pits |
| **Sliding Mechanics** | Complete | Slope-plane glissade physics with braking, crampon catches and rock impacts; physical self-arrest; snow spray or dust trails the climber |
| **Rope System** | Complete | Anchor building and testing, doubled-rope rappels under brake-hand control, re-anchoring, rope pulls that can snag |
| **Skiing & Snowboarding** | Complete | Touring skis or a splitboard: carving, skidding, hockey stops, crashes into slides, rock damage |
| **Planning & Route Scoring** | Complete | A guidebook per mountain (lines graded F-ED with pitch topos and book times), navigation gear, the day chosen at the hut (how the climb went, which weather window), a day plan with turnaround time, logbook scoring of the line actually climbed, and an unlockable full route (up and down) |
| **Time & Environment** | Complete | Day/night cycles with a sun-lit procedural sky, wind-driven cloud sheet and distant ranges, 9 weather states with fog, snow, rain and spindrift, temperature; a day's weather that starts in the window chosen and moves on a step at a time, faster on a volatile mountain; glow/SSAO/cascaded shadows on Forward+ |
| **Body Condition** | Complete | Fatigue, cold exposure, injuries (diegetic feedback) |
| **Risk Detection** | Complete | Terrain analysis, fall prediction, diegetic risk cues |
| **Drone Camera** | Partial | The film crew's drone flies with the climber, keeps them in sight, and can be looked through (`B`); a fatal event is watched through it. Scout drone not yet implemented |
| **Camera Director AI** | Complete | AI filmmaker with 5 shot intent types |
| **Fatal Event Handling** | Complete | Ethical 5-phase death sequence system |
| **User Interface** | Complete | Minimalist UI across all game phases plus a small descent HUD and control hints; settings for sound, display, camera and controls; a Logbook of the lifetime record. Every key and gamepad button can be rebound, and the whole game, menus included, plays on a gamepad |
| **Tutorial System** | Structural | Framework exists; instructor dialogue and interactions incomplete |
| **Audio Design** | Complete | 123 synthesized sound effects (no music): wind in layers that follow its strength, breath and heartbeat that follow the climber, footsteps for every surface and footwear, sliding, skis, rope, anchors, avalanches and crevasses. Tuned by measurement, not yet by ear; recordings drop in by file name |
| **Streaming & Replay** | Partial | A run just finished can be watched again on the mountain (three cameras, speed, a timeline, the day's moments and highlights; a run that ended in a fatal event under the spec's rules for one) and replayed on the topo map. An optional run timer with splits. OBS integration. Recordings are not kept on disk, so only the run just finished can be watched; an avalanche is not run again in a replay |
| **Save & Progression** | Complete | Route memory, run history, player profile, achievements and skills; Save and Quit from the pause menu sets a descent aside and Continue picks it up, also after closing the game, with the mountain as it was left (one run at a time, used up when continued) |

---

## Getting Started

### Prerequisites

- [Godot Engine 4.2.x](https://godotengine.org/download) (developed and tested with 4.2.2; the
  project uses the Forward+ renderer but also runs with the Compatibility/OpenGL 3 renderer)
- No external assets are required: terrain, sky, clouds, distant ranges, particles and base camp are
  procedural; the climber, the clothes and the gear are built by the scripts in `tools/climber`

### Installation

1. Clone the repository:
   ```bash
   git clone https://github.com/kase1111-hash/Long-Home.git
   cd Long-Home
   ```

2. Open the project in Godot:
   ```bash
   godot --editor project.godot
   ```

3. Run the game:
   - Press `F5` in the Godot editor, or
   - Click the "Play" button in the top-right corner, or
   - From a terminal: `godot --path .`

4. Play: **New Descent** → pick a mountain → choose your kit → look at the topo map
   (the normal route is on it already: double-click to draw a line of your own, or just
   **Begin Descent**) and choose the day → walk, slide and rope your way from the summit
   plateau down to the lit base camp beacon. **Esc** pauses; **Save and Quit** there leaves the mountain as it is, and
   **Continue** on the main menu takes you back to it.
   Reaching base camp ends the run and opens the resolution and post-game analysis.

### Developer quick start

Skip the menus and drop straight onto a mountain:

```bash
godot --path . -- --quick-start                 # The Knife Edge
godot --path . -- --quick-start --mountain=north_face
```

Mountain ids: `knife_edge`, `north_face`, `the_couloir`, `storm_peak`, `long_way_down`.
The quick start draws today's snowpack; `--avalanche=4` picks a day with that danger (1-5), and
`--avalanche=0` runs without avalanches.
Add `--full-route` to start a full route (up from base camp, then down) without beating the
game first.

### Play in a browser

The game can be built as a web page, for trying it out without Godot:

```bash
python3 tools/web/build.py --serve
```

This makes `build/web` and serves it on your own machine; open the address it prints. The
folder is plain files (about 22 MB) that any web host can serve. It needs Python 3.9 or newer
and git, in a clone of the repository. The page has the controls, buttons that start a descent on any mountain without the
menus, and **Copy test report**, which collects the build, the browser, the graphics card, how
smoothly the last half minute ran and what held it up, where the climber is and the game's last
messages for a bug report.

The web version is made with Godot 4.7.2, which the script downloads the first time (about
90 MB, 180 MB on a Mac, into `build/`): Godot 4.2's own web export only runs on servers that send special
headers. The project itself stays with 4.2. What is different in a browser:

- The picture is the Compatibility renderer's: no volumetric fog, for one.
- In the first seconds of the first descent the game finds out how much picture the computer can
  draw smoothly, and remembers it (see [Picture quality](#picture-quality)).
- The climber is drawn between two ticks of the physics, so movement stays even at any frame rate.
  Godot 4.2 cannot do that; on the desktop it is even at 60 frames a second.
- The browser hands the mouse over after a click, and takes it back on `Esc`, which pauses. In
  full screen the same `Esc` leaves full screen, so `P` pauses as well.
- A mountain takes some seconds to load, and the page stands still meanwhile.
- Progress is kept in the browser. A tab closed on a descent offers **Continue** next
  time, unless another descent is already set aside.
- There is no OBS connection, and no **Quit**.

### Picture quality

**Settings > Display > Picture** is **Automatic** unless you choose otherwise: the game watches how
long frames take on a descent and goes down a step at a time until they come evenly, from
everything drawn at full resolution to half the resolution and the least detail. Menus and text stay
sharp. It never goes up in the middle of a descent; after several that ran well it tries one step
more at the start of the next. **Low**, **Medium** and **High** are fixed. Changing anti-aliasing, 3D
resolution or "Trees, stones and shadows" yourself makes the picture your **Own**.

### Running Tests

The Godot-native checks need the `godot` binary on your `PATH` (a 4.2.x release build):

```bash
# Every script must compile (Godot 4.2 treats several inference warnings as errors)
godot --headless --path . -s res://tests/check_scripts.gd

# Boot headless, walk into a descent, reach base camp, land on the resolution screen
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_goal.gd

# Actually walk the climber down two minutes of the way, work out the rest, and walk the last
# 60 m to base camp (~1.5 min); `-- --whole [--mountain=long_way_down]` walks all of it (5-13 min)
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_walk.gd -- --mountain=knife_edge

# The mountain physics model: footing, downclimbing, walking pace, glissade, arrest, skis
godot --headless --path . -s res://tests/test_physics_model.gd

# Crampons off, glissade a firm slope, brake with S, self-arrest with Space
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_slide.gd

# Downclimb a steep snow face, take crampons off and on (F), land 1/3/6 m drops
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_mechanics.gd

# Build an anchor at a cliff band (R), strip it, build again, rappel down, pull the rope
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_rappel.gd -- --mountain=north_face

# Step into skis (T), run the fall line, skid to a stop, step out (add --board for the splitboard)
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_ski.gd

# Behind boulders, trees and logs, and between two: every footwear gets away, also after a crash;
# uphill on skis and board, nobody flickers between two states on the spot (about a minute)
godot --headless --audio-driver Dummy --path . -s res://tests/test_unstuck.gd

# Rides the lips on skis (add -- --board for the splitboard): airborne where the ground says so
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_lip.gd

# A plain skier at 8 m/s comes down every couloir and icy pitch of The Couloir without a fall
# (add -- --board, --mountain=<id>, or --whole for the line from the summit to base camp)
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_line.gd

# Fatigue and cold on a walk down the shortest and the longest mountain, arrival hours, weather
# windows, achievements: all computed, no mountain is loaded (seconds)
godot --headless --audio-driver Dummy --path . -s res://tests/test_long_walk.gd

# Trees and boulders on all five mountains (about 200 s; `-- --mountain=<id>` checks one): placement
# rules, the same chunk in any order, gates, lips, colliders, mesh overrides, anchors, map
# symbols, and in a live descent: blocked by a boulder at walking pace, hurt by a tree at speed
godot --headless --audio-driver Dummy --path . -s res://tests/test_scatter.gd

# What they are drawn with: every mesh whole and closed, its size, colours and cost, the shaders
godot --headless --path . -s res://tests/test_scatter_meshes.gd

# The shape of the ground on every mountain: ribs, crags, gullies, outcrops and drifts, the route
# left as it is, no pits or steps beside it, open slopes left; the same every time
# (`-- --mountain=<id>` checks one)
godot --headless --audio-driver Dummy --path . -s res://tests/test_landforms.gd

# The stretches of every mountain: the line, that no way round one is easier, lips, forks, building
# in steps (`-- --mountain=<id>` checks one, `-- --seeds=5` tries other mountains as well)
godot --headless --audio-driver Dummy --path . -s res://tests/test_stretches.gd

# What is known of the ground: searches, and edits done in parts
godot --headless --audio-driver Dummy --path . -s res://tests/test_ground.gd

# Loading in slices, detail near the climber that comes and goes, a chunk made again is the same,
# a day's changes taken back give the mountain of a fresh load (several minutes)
godot --headless --audio-driver Dummy --path . -s res://tests/test_streaming.gd

# How the ground is drawn and what stands under it: vertex data, the shader, seams between fine and
# coarse ground, the colliders of the whole mountain, a ride down 3.4 km without a hole
godot --headless --audio-driver Dummy --path . -s res://tests/test_ground_mesh.gd

# Beyond the edge of the map: no gap at the rim, ground wherever one looks, the weather in it
godot --headless --audio-driver Dummy --path . -s res://tests/test_surroundings.gd

# The automatic picture: which step it finds on made-up computers, and when it leaves things alone
godot --headless --audio-driver Dummy --path . -s res://tests/test_picture_quality.gd

# What moves is drawn moving evenly at any frame rate (add --fixed-fps 45, 50, 75 or 144 before -s
# for just that rate; Godot 4.2 draws nothing between two ticks, so there it checks less)
godot --headless --audio-driver Dummy --path . -s res://tests/test_even_motion.gd

# Glaciers and crevasses: generation on every mountain, ice and snow zones, open slots and
# walkable bridges, maps and grades, and in a live descent: probe, a bridge collapse, climbing
# out with axe and crampons, and a rescue without them
godot --headless --audio-driver Dummy --path . -s res://tests/test_glacier.gd

# Avalanches: the bulletin's rules, where slopes can release, Voellmy runout and mass, the bed
# and debris carved in, the planning tools; and in a live descent at High danger: naturals, a
# serac fall, a whumpf, a snow pit, a slope released underfoot, the airbag, digging out, and a
# burial nobody digs out
godot --headless --audio-driver Dummy --path . -s res://tests/test_avalanche.gd

# Alpine grades, guidebook lines on every mountain, book times, route scoring and the logbook
godot --headless --audio-driver Dummy --path . -s res://tests/test_route_scoring.gd

# Full route: plan both legs from the guidebook, base camp -> summit -> base camp, then a retreat
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_full_route.gd

# Sound: every file loads and loops as it should, the wind follows its strength, one footstep
# per step and the right one for the footwear, a real glissade and self-arrest are heard,
# avalanche / burial / crevasse / rope events ask for their sounds, a fatal event is silent
godot --headless --audio-driver Dummy --path . -s res://tests/test_audio.gd

# The screens around a descent: key moments, the Logbook and saved achievements, settings,
# rebinding and the gamepad, the day chosen at the hut and the weather that follows from it,
# Save and Quit and Continue, the run timer and its splits, and the film crew's drone
godot --headless --audio-driver Dummy --path . -s res://tests/test_front_end.gd

# The browser build's own part (BrowserHost), with a stand-in for the page: the mouse taken away,
# a tab hidden or closed and the descent picked up again, a click beside the game, long waits
godot --headless --audio-driver Dummy --path . -s res://tests/test_browser.gd

# Watching a run again: the recording, the replay on the mountain and its controls, highlights,
# the rules for a run that ended in a fatal event, and that a run that is over stays over
godot --headless --audio-driver Dummy --path . -s res://tests/test_replay.gd

# The climber: every loadout has its parts, every movement gives a sound pose, planted feet
# stay where they are, and a recording keeps what a replay has to show
godot --headless --audio-driver Dummy --path . -s res://tests/test_climber.gd

# The camera: off the ground when looking down steep slopes, standing, downclimbing and sliding,
# and not thrown on top of a wall beside the climber
godot --headless --audio-driver Dummy --path . -s res://tests/test_camera.gd

# The film crew's drone: a calm view in still air and in a storm, soft changes of shot, keeping
# up with a fast skier, at rest after a fatal event
godot --headless --audio-driver Dummy --path . -s res://tests/test_drone.gd

# Every screen with a gamepad alone, and the question before a run is abandoned
godot --headless --audio-driver Dummy --path . -s res://tests/test_controller.gd

# Continue after the game has been closed: two launches, in this order (add --full-route to
# both to save part-way up a full route). An avalanche and a fallen snow bridge are saved too
godot --headless --audio-driver Dummy --path . -s res://tests/test_continue.gd -- --phase=save
godot --headless --audio-driver Dummy --path . -s res://tests/test_continue.gd -- --phase=continue

# Runs set aside before the mountains changed (tests/old_runs) go on, damaged ones too (~4 min)
godot --headless --audio-driver Dummy --path . -s res://tests/test_old_runs.gd

# Walk every screen with the real buttons and save a screenshot of each (needs a display;
# xvfb-run works on a headless Linux box)
mkdir -p /tmp/tour && xvfb-run -a -s "-screen 0 1280x720x24" \
  godot --path . --rendering-driver opengl3 --audio-driver Dummy \
  -s res://tests/ui_tour.gd -- --out=/tmp/tour

# Pictures of the climber in any movement, from any side, without a mountain (the script's header
# lists the scenes and options)
xvfb-run -a -s "-screen 0 1280x720x24" \
  godot --path . --rendering-driver opengl3 --audio-driver Dummy \
  -s res://tests/climber_studio.gd -- --scenes=walk,downhill --out=/tmp/climber.png

# Pictures of the planning, pause and replay maps (needs a display)
mkdir -p /tmp/maps && xvfb-run -a -s "-screen 0 1280x720x24" \
  godot --path . --rendering-driver opengl3 --audio-driver Dummy \
  -s res://tests/map_studio.gd -- --mountain=long_way_down --out=/tmp/maps

# Render the descent itself to PNGs (supports --weather=STORM, --time=18.5, --hide-ui,
# --slide, and --gear for skiing, a downclimb, a glissade and a rappel)
mkdir -p /tmp/shots && xvfb-run -a -s "-screen 0 1280x720x24" \
  godot --path . --rendering-driver opengl3 --audio-driver Dummy \
  -s res://tests/screenshot_tour.gd -- --out=/tmp/shots --quick-start
```

Python-only checks (regex based, no Godot needed):

```bash
python tests/test_gdscript_validation.py
python tests/test_procedural_generation.py
python tests/test_audio_assets.py      # sound files: names, format, loops, and that code and files agree
```

---

## Controls

The keys and buttons below are the defaults. Every one of them can be changed (see
[Your own keys, and a gamepad](#your-own-keys-and-a-gamepad)).

### Movement

| Action | Key | Gamepad |
|--------|-----|---------|
| Move Forward | `W` | Left stick |
| Move Back | `S` | Left stick |
| Move Left | `A` | Left stick |
| Move Right | `D` | Left stick |
| Look | Mouse (captured during the descent) | Right stick |

Movement is camera-relative everywhere: walking, downclimbing (push toward the slope you want to
descend), on the rope (push down the face to let rope run) and on skis (`A`/`D` turn the skis).
A stick pushed part of the way walks slower.

### Actions

| Action | Key | Gamepad |
|--------|-----|---------|
| Glissade (sit down on a 20-42° snow or scree slope) / self-arrest while sliding | `Space` | `A` |
| Brake a glissade (heels and axe spike) | hold `S` | stick back |
| Lean a glissade | `A` / `D` or `Q` / `E` | stick, or `LB` / `RB` |
| Rope: build an anchor and rappel, then unclip on a ledge or build the next anchor; strip the anchor while building | `R` | `X` |
| Let the rope run fast while rappelling | hold `Space` | hold `A` |
| Strap crampons on / take them off (timed) | `F` | `B` |
| Step into skis or a splitboard / step out (timed, on snow, ≤ 38°) | `T` | D-pad down |
| Probe the snow ahead with the axe shaft, a ski pole or an avalanche probe (on a glacier) | `G` | D-pad left |
| Dig a snow pit and run an extended column test (with a shovel, standing still on snow) | `V` | D-pad right |
| Caught in an avalanche: pull the airbag (first seconds), then swim; as it slows, a hand up for an air pocket | `Space` | `A` |
| Caught: fight across the flow toward its edge | push sideways | stick |
| Buried: dig | `Space` (again and again) | `A` |
| On skis: turn, skid to slow or stop, tuck, pole or work uphill | `A`/`D`, `S`, `W` | stick |
| Check Self (Body Status) | `C` | D-pad up |
| Open Map (needs the topo map in your pack) | `M` | `Y` |
| Look through the film crew's drone / back to your own view | `B` | `Back` |
| Pause / resume | `Esc` | `Start` |
| Toggle control hints | `H` | `L3` (press the left stick) |

The HUD is deliberately small: elevation, how far you have descended, distance to base camp,
what you are doing, what is on your feet, the time and the temperature. Without an altimeter
the elevation is an estimate to the nearest 50 m. On the way up a full route, "Descended" and
"Base camp" read "Climbed" and "Summit". While you glissade, ski or work the rope, the hint line
swaps to the controls of that activity. Everything else is read from the mountain.

### Your own keys, and a gamepad

**Settings > Controls** lists every action with its key and its gamepad button. Choose one and
press the key or button you want instead (`Esc` or a click leaves it as it was). If something
else was using it, the two swap, so nothing is ever left without a control. "Reset controls to
defaults" puts them back. The sticks are fixed: the left one moves, the right one looks
("Stick look speed" sets how fast).

In the menus `A` chooses, `B` goes back, the D-pad or the left stick moves between buttons, and
`LB` / `RB` turn the pages of the settings and planning screens. The hints on screen, and
every message that names a control, show the keys or buttons you have actually bound, for
whichever of keyboard and gamepad you touched last, with a PlayStation pad's own button names
when one is plugged in.

Without a mouse, "Draw Route" on the planning screen gives you a pencil: the left stick or the
D-pad moves it, `A` marks a waypoint, `X` (or Backspace) takes the last one back, `LB` / `RB` zoom and
`B` puts it down. The strip beside the
map moves along the mountain when it has the focus. Left and right wind the replays, and the right stick scrolls long text.

Not there: the triggers cannot be bound and there is no vibration. The page round the browser build
(its Play button among them) needs a mouse, a finger or a keyboard.

### The day you choose

The Plan tab of the planning screen has two choices. Neither is a difficulty setting; each is a
trade (`StartConditions.CLIMBS` and `WEATHER_WINDOWS`).

- **The climb.** Pushed hard: on top at 10:00, tired and dry, with the whole day ahead. Steady:
  12:00. Slow, with rests: 14:30, fresh, with the afternoon already going. Those are the hours on
  a short mountain; a longer one is set out for earlier, up to an hour and a quarter on the
  longest. (On a full route the climb is yours to do: you leave the high camp rested at 05:00.)
- **The weather.** Settled, changeable, a front coming in, or a storm day. Each says what the
  sky is doing on the summit and how likely it is to hold. A route brought home in a harder
  window counts for more in the logbook (x1.00, x1.05, x1.15, x1.30).

The descent starts in that weather, and the day moves on from it a step at a time, about a third
of the way down on foot at a stretch: it holds, worsens or improves, as likely as the day is
settled, less settled in the afternoon and on a mountain whose weather turns fast. Nothing forecasts it for
you on the mountain; you read the sky.

### Leaving and coming back

**Save and Quit** in the pause menu writes the descent to disk and returns to the main menu;
nothing is recorded, because the run has no outcome yet. **Continue** on the main menu puts you
back where you stood: the mountain, the clock, the weather and the rest of its day, your body
and pack, what is on your feet and the day's record so far. There is one place for a run set
aside (saving another replaces it), and continuing uses it up, so a bad turn cannot be undone
by loading. You can save standing and in control, not on the rope, in a slide, in moving snow
or in a crevasse. Closing the game window on a descent keeps it the same way, unless another
run is already set aside or it is a moment when saving is refused. The mountain comes back as
you left it: where snow slid and what it left behind, snow bridges that fell in, the holes you
probed. So does the recording of the day so far, so the replay at the end is of the whole day.

A run set aside before the mountains changed is brought over: as far along on the new line, with
the same body, pack, clock and weather. Its path, plan and replay begin there, and it sets no
records. Best times and scores belong to the ground they were set on; older ones are kept and shown
as "old map".

### After the run

The summary of a finished run has two ways to look at it again.

**Watch it again** replays the run on the mountain: the climber where they were, doing what they
did and carrying what they still had, in the light and the weather of that hour. There are three
cameras (behind the climber, the film crew's drone as it flew and looked on the day, and from
across the slope), speeds from half to eight times, and a timeline to wind along (the replay
stands still while you hold it). **Moments** lists what the day recorded and its highlights, and
jumps to them. Highlights are long glissades you chose and stopped, slips caught with the axe,
the rope going out, the weather turning, and getting home after trouble; they are named for the
place and what was done ("Upper Face - Weather Turn"), never for the danger, and no slide you
did not choose is one.

A run that ended in a fatal event is replayed under rules of its own (SPEC-SHEET 11 and 17):
normal speed and one camera, the drone, which on the day already kept its distance. The replay
cannot be wound into the fatal moments. Played into them, they are shown once, as one
continuous take with nothing else on the screen and no pause, and not a second time; after
that the replay stops where control was lost and points to the map. (A run you abandoned is
filed as not returned, but nothing fatal is in it: it replays like any other.)

**Replay on the map** draws the day's line on the topo map, coloured by how each stretch was
travelled, with the key moments on a timeline.

Only the run just finished can be watched: recordings are kept in memory (and with a run set
aside), not in the logbook. A recording holds two hours (ten pictures a second on foot, thirty when
it goes fast); a longer day loses every other picture of its older half, never the end. An avalanche is not run again in a replay (the climber it carried
is), and the mountain is shown as the run left it.

**The run timer** (Settings > Display, off by default) shows the time played, with your
fastest return on that mountain. It splits at a quarter, half and three quarters of the way
down (on a full route: halfway up, the summit, halfway down), each compared with the same
point of your best run, on the HUD as you pass and listed at the end.

### How the mountain behaves

Every way down runs on one footing model (`src/entities/player/traction_model.gd`): the grip of
what is on your feet against `tan(slope)` plus a little for every step's braking.

- **Walking** follows Tobler's hiking function: steep descents are slower than the flat, side
  slopes slow you, soft snow and powder make you posthole, crampons scrape over rock. Boots hold
  firm snow to about 35°, but on ice they skate past about 7°. Crampons bite on ice and hard
  snow, but they ball up in warm slush.
- **Slips** happen on thin grip margins. Most are a stagger. On snow, ice, scree or broken rock
  steeper than a body can rest on, a slip becomes a slide; off a face, it becomes a fall. A
  plunged axe shaft, or the other holds while downclimbing, catches many of them.
- **Downclimbing** starts above 35°. The climber turns side-on, then faces in, and moves one
  placement at a time: about 0.3-0.5 m/s on snow with crampons and axe, slower on steep rock and
  ice. Hand holds (glove dexterity, cold fingers) and the axe add grip. Rock steeper than about
  52° needs the rope.
- **Rappelling** is a timed job before it is a descent. Find an anchor (a horn, a boulder, a
  crack for a nut, screws or a V-thread in ice, a buried picket or a cut bollard in snow), build
  it, weight-test it (it can fail the test) and thread a doubled rope (half its length reaches
  down). That takes 30-45 s, longer tired, cold-handed or in wind. You go down at about 1 m/s,
  faster with Space (more anchor load, snags and wear), and brake when you let go. You come off
  on easier ground, and the rope can snag when you pull it down.
- **Glissading** integrates gravity, friction, drag and your lean on the slope plane. Soft snow
  is controllable, hard snow runs away, and nothing brakes on ice. Glissading with crampons on
  can catch a point and flip you. **Self-arrest** is a roll onto the axe and then real arrest
  friction: it stops you in a few metres on firm snow, fails on ice, and can tear the axe out
  of your hands at speed.
- **Skiing and snowboarding** carve and skid. The edges carry your momentum round until the turn
  asks more than the snow and your legs can hold. Past that the skis skid, and the skid scrubs
  speed. A hockey stop works on snow but not on ice. Straight-lining a 35° slope tops out at
  about 40 m/s, so you control speed by turning. Crashes come from speed, hard skids, ice and
  tired legs: below 8 m/s it takes ice, a hard skid or worn out legs. A crash on a steep slope
  becomes a slide, and skis grind to a halt on rock. `W` also works its way up a slope of up to
  40°, slowly and at a cost to your legs: enough to get out from behind a boulder, not to climb a
  mountain.
- **Falls** are judged on landing from the impact speed, cushioned by the surface. A hop is
  nothing, about 3 m is a hard landing, about 6 m breaks something, and a disabling injury ends
  the run with a rescue. On skis and board and in a slide the slope counts: coming down along it is
  soft, coming down on the flat or against a bank is not.

### Ground, trees and boulders

- **The way down.** Each mountain is a chain of stretches between the summit and base camp, listed in
  `MountainDatabase._create_stretches()`: ramps and ridges, narrow couloirs between rock walls, wide
  bowls, cliff bands with one way through, a glacier to slalom down between crevasses, gates between
  trees or boulders, icy pitches with gentle snow below to stop on, and forks with a short steep way
  and a longer gentle one. No way round a hard stretch is easier than the stretch, and every couloir
  ends in a bench where you can stop. From The Knife Edge (600 m down) to The Long Way Down (1350 m)
  they get longer and harder.
- **Lips.** Some rolls in the bowls are sharp enough to throw skis and a snowboard into the air, for
  up to a second. Their landings are kept clear.
- **The ground.** Ribs of rock, crags, gullies and rolling snow shape each mountain, and outcrops,
  wind-cleared rock and drifts lie beside the route
  (`src/systems/terrain/procedural_mountain_generator.gd`). What looks like rock, snow, ice or
  scree is just that to the boots, the axe and the skis.
- **Trees and boulders** (`src/systems/terrain/terrain_scatter.gd`). Every tree and every big block
  of the mountain is known once it is loaded: what you see in the distance is what you come to.
  Smaller boulders, stones and logs are laid out near the climber and cleared away behind them. Conifers of six kinds stand in woods below a treeline
  set by the mountain's climate, with logs on the forest floor, and thin into krummholz, heather
  and dead snags. Boulders lie on rock, scree and snow, from stones to blocks as big as a house,
  and pile up as talus under the cliffs. Ice towers stand in the icefalls.
- **Clear ground.** Nothing solid stands within 3.5 m of the normal route, and the summit, the base
  camp and the high camp are kept clear.
- **The range.** Beyond the edge of the map lie a valley with a lake and forests, and the peaks of
  the range (`src/systems/environment/horizon_range.gd`). They are only to look at: at the edge the
  climber is slowed down and says to turn back.
- **Obstacles.** You walk round trunks and boulders. Sliding, skiing or falling into one at
  speed hurts, and the faster you are, the worse it is. Getting up beside one, the climber moves
  clear of it.
- **Anchors and maps.** A sound tree or a boulder up to 4 m makes the best rappel anchor, and the
  topo maps print woodland, boulders and the biggest blocks as landmarks.

**Swapping in better meshes.** The meshes are built in code (`scatter_meshes.gd`). To replace
one, put a Mesh resource (`.tres`, `.res`, `.mesh`) or a model (`.glb`, `.gltf`, `.tscn`) in
`res://assets/scatter/`:

- **Names:** `conifer_0` … `conifer_5`, `snag_0`, `snag_1`, `shrub_0` … `shrub_2`, `boulder_0` …
  `boulder_8`, `rock_0` … `rock_3`, `log_0`, `log_1`, `tuft_0`, `tuft_1`, `serac_0` … `serac_2`.
  A bare `conifer`, `boulder` and so on replaces every variant of that kind.
- **Further off** a simpler mesh is drawn. Name it `conifer_far_0`, `boulder_far` and so on;
  without one your mesh is drawn at every distance.
- **Fitting:** each mesh is fitted from its bounding box, base down, to the object's size, so it
  can be authored at any scale: trees, shrubs, snags and séracs by their height, boulders, stones,
  logs and tufts by their longer side on the ground. Model the origin at the base of the trunk, or the middle of the
  rock's footprint.
- **Materials:** the mesh's own materials are kept.

### Glaciers and crevasses

Most peaks carry a glacier (`glacier_field.gd`, built by the procedural generator; *The Knife Edge*
has none). The ice flows down the fall line between lateral moraines and steepens into icefalls
where the rock steps are. Below the equilibrium line it is bare ice; above it, snow lies on top.

- **Crevasses** open where the ice stretches: rows across the icefalls, chevrons along the
  edges, and the bergschrund at the head. Open slots are cut into the terrain, several metres
  deep. Others are hidden under snow bridges, which show only a faint sag.
- **Probing** (`G`, with an axe or ski poles). The shaft goes into the snow ahead and tells you
  whether it is hollow, and it leaves a dark probe hole. Nothing on the mountain is labelled; a
  probe and the sag are all you get.
- **Bridges give way.** A thin bridge goes in about a second under a walker, and a thick one
  nearly always holds. Afternoon warmth weakens them; skis and a glissade spread the load. When
  a bridge goes, that stretch of the crevasse is carved open to the debris below (4-8.5 m) and
  you fall in for real.
- **Getting out.** With an axe in hand and crampons on, push against a wall to front-point out
  at about 0.2 m/s. It is tiring, and a tired climber can skate back down. Without them there
  is no way up the ice, and after a long wait the run ends in a rescue.
- **On paper.** The topo map shades the glacier and draws the open crevasses (not the hidden
  ones). The guidebook adds half a grade or more for a crevassed glacier, slows its book time
  and notes "crosses the glacier (probe ahead)". The normal route goes over the ice from its head to
  its snout, through the openings between the crevasses and at least 5 m from any open one.

### Avalanches

Every day on a mountain has its own snowpack (`src/systems/avalanche/`). It is drawn from the
mountain's climate: the snow of the last three days, the wind that moved it, whether a weak
layer is buried, and how warm the afternoon will be. The run's temperatures follow that day.

- **The bulletin** (Planning screen, *Avalanche* tab) is printed the way avalanche services print
  theirs:
  - the danger for the lower, middle and upper mountain on the five-level scale (Low, Moderate,
    Considerable, High, Very High), in the bulletin colours
  - the avalanche problems: storm slab, wind slab, persistent slab, loose dry, wet loose and wet
    slab. Each has an aspect-and-elevation rose and its likelihood, size and depth.
  - the snowpack, the freezing level, seracs where there is a glacier, and travel advice
  The mountain select screen gives the day's danger, and the gear check asks for the avalanche
  kit when it is Considerable or worse.
- **Where it can go.** Slabs release on open snow of about 30° and steeper, most readily at
  35-45°, on the aspects and elevations the problems name. Convex rolls are more sensitive, and
  dense forest anchors the snow. The snowpack also varies from slope to slope, so two slopes that
  look the same rarely are. The normal route keeps off most of the start zones, but not all of them.
- **Triggering.** Every metre of an unstable slope that you cross loads it, on foot or gliding;
  standing still loads it little. A crash or a hard landing loads it most of all. Slabs give
  warning first: a *whumpf* as the snowpack collapses underfoot, or cracks shooting out from your
  feet. A collapse can release a steep slope nearby. Natural avalanches follow the danger: none at
  Low, several an hour at High, and wet snow in the afternoon warmth. They start within 400 m of
  you. Icefalls shed seracs. The last day's avalanches have already run, and their crowns and debris
  lie along the whole route to be read.
- **The flow.** Each avalanche runs over the real terrain under the Voellmy friction law that
  avalanche engineers use. Small ones stop sooner, wet snow is slow, and ice blocks bounce. The
  snow follows gullies, spills over cliffs and picks up snow along its track. Where it stops,
  the debris is carved into the terrain as hard, lumpy snow, and the slab's bed is left firm
  under a white crown wall. Most runout angles come out between 20° and 32°, as avalanche atlases
  give them, and steeper where the snow falls over a cliff band.
- **Caught.** You are carried with the snow:
  - Space in the first seconds pulls the airbag (if you carry one), and after that you swim.
  - Pushing across the flow fights toward its edge.
  - Trees, rocks and cliffs on the way hurt.
  - As it slows, Space thrusts a hand up and makes an air pocket.
  - Where the snow stops decides the burial. You may end up on top, buried to the waist (dig
    out), or with your head under, where you must dig before the air runs out. Deeper than a
    metre, only rescuers can help: a party that saw it go, homing on your transceiver, or a slow
    probe line without one.
- **Avalanche gear** (new *Avalanche* category): a *transceiver*, a *shovel & probe* (snow pits,
  faster digging, probing crevasses) and an *airbag* pack. The ski preset carries the transceiver
  and shovel, and Heavy & Safe carries all three.
- **Snow pit (V).** With a shovel, dig in and run an extended column test. "ECTP 8: the crack
  runs clean across, 45 cm down" is the snowpack telling you to go elsewhere.

### Planning, the guidebook and the logbook

Planning happens at the hut, on paper. Nothing about a route is ever drawn, labelled or marked
on the mountain itself.

- **The guidebook** (Planning screen, *Guidebook* tab) lists each mountain's lines: the *Normal
  Route* (the easiest way off), a *Face Direct* down the fall line (the cliff bands abseiled), a
  snow *Couloir* or *Snowfield* (the ski and glissade line) and a *Rib* or *Spur* off to one
  side. The printed guide has the first two; the others come from the hut book once you have been
  on the mountain. Each line has a grade (IFAS F … ED, plus a commitment grade I-VI from its
  length), a book time, the abseils and rope it needs, and a pitch-by-pitch topo with altitudes.
  The lines are inked on the paper map; *Follow this line* copies one onto your plan.
- **Book times** come from the game's own movement model (Tobler pace, downclimbing speed, rope
  set-up and abseil times), so they are what a competent party actually takes. The *Plan* tab
  times your own line for your own pack, and sets out the day: start, back by, sunset, daylight
  to spare. A full route adds a turnaround time.
- **Avalanche terrain.** Every guidebook line has an ATES class: Simple, Challenging or Complex,
  from how much of it lies on or below open 30-50° snow slopes (and crevassed glacier). Its card
  also gives the aspects of those slopes. The map's *Slope angle* toggle shades the classes
  avalanche maps print (30°, 35°, 40°, 45°+). The *Plan* tab checks your line against today's
  bulletin: the metres on the aspects it names, and the reduction method after Werner Munter
  (danger potential ÷ the steepest slope's factor ÷ the aspect factor; 1 or less is acceptable).
- **Navigation gear** (new *Navigation* category): a *guidebook* puts the route card beside your
  map on the mountain; without a *topo map* there is nothing to pull out; a *compass* steadies
  your position in cloud; an *altimeter* gives your height to the metre, which is how you find
  yourself on a topo given in metres.
- **The logbook.** Every run is scored on the line you actually climbed, measured with the
  guidebook's yardstick: `line points (grade, height) × outcome × style × pace × plan × on-sight`.
  Falls and tumbling slides earn no difficulty, and only abseils actually made count. Pace is
  against the book time of the same line, so a hard line is not punished for being slow. Each
  mountain keeps its best score and the last 25 entries; the resolution screen shows the line,
  style and score, and the post-game screen the breakdown.

### The full route

Come down **The Long Way Down** alive and every mountain opens a *full route* (toggle it on the
mountain select screen): an alpine start at a high camp about 600 m of line below the summit, the
climb, and the whole way home to base camp. Plan both legs; lines with an abseil pitch cannot be climbed on foot. The summit is a cairn with
prayer flags and no marker; standing on top turns you round. Walk back into the high camp, or down
to base camp, without the summit and the run ends as a retreat: home safe, a fraction of the
points.

### The climber

You see the climber from behind, and they are worth a look: no gauge says how they are doing.

- **What was packed is what is worn.** Three sets of clothes, gloves or mittens, hat or helmet,
  goggles or glasses, the size of the pack, the length of the axe: all of it follows the gear
  check. What is not in use hangs on the pack and the harness, and what is lost or left behind
  on the mountain is gone from there.
- **How they are doing shows.** A tired climber lets the head hang, takes shorter steps and heaves
  for breath. A cold one shivers, and hugs themselves when they stand still. A hurt leg limps.
- **The feet know the slope.** They are set down on the ground that is there and stay where they
  are put, with the axe for a stick; on foot, every step you hear is one you see.

The movement is computed, not played back from clips, and the model is built by scripts:
`tools/climber/README.md` says how to change a colour, an axe or a jacket.

### What you hear

There is no music. Everything you hear has a source on the mountain, and most of it is telling
you something.

- **Wind** is built from layers that follow its strength: a gale is brighter and howls, not just
  louder, and from about 13 m/s it drives spindrift you can hear as well as see. Gusts come
  through on their own. Now and then it drops away altogether.
- **Breath** is the fatigue gauge. It quickens and deepens with tiredness, steep ground, thin air
  and fright; at the limit every breath is a gasp. A heartbeat only appears when things are
  going badly: a slide getting away from you, a fall, a burial.
- **Footsteps** come as the climber's feet come down, and are the ground: firm snow crunches, soft
  snow is muffled, ice ticks, scree clatters. Crampons change the sound, so you can hear what is
  on your feet.
- **Sliding and skis** are heard by speed: the scrape rises in level and pitch, the air starts
  to rush past, and the axe drags when you brake or arrest.
- **Rope work** has its mechanics: flaking the rope, building the anchor it is built from (a nut
  seated, an ice screw wound in, snow stamped down), tugs on the test, the rope running through
  the device, a creak when the anchor is loaded.
- **The snowpack warns before it kills.** A whumpf or shooting cracks are quiet and close. An
  avalanche is heard where it is; caught in one, the world goes dark and muffled and what is left
  is your own heart and breath. Down a crevasse the wind stays above and the ice answers back.
- **A fatal event is silent.** The climber's sounds are cut and only the wind is left.

---

## Project Structure

```
Long-Home/
├── src/
│   ├── core/                          # Architecture & state management
│   │   ├── event_bus.gd              # 72 signals for cross-system communication
│   │   ├── enums.gd                  # Game enumerations & constants
│   │   ├── service_locator.gd        # Dependency injection system
│   │   ├── game_state_manager.gd     # Global state machine
│   │   ├── drawn_motion.gd           # Where moving things are drawn between two physics ticks
│   │   ├── eased_motion.gd           # Something heavy that comes to rest where it is wanted
│   │   └── data/                     # Core data structures
│   │       ├── run_context.gd        # Complete run state
│   │       ├── body_state.gd         # Physical condition tracking
│   │       ├── gear_state.gd         # Equipment state
│   │       ├── start_conditions.gd   # The day: how the climb went, the weather window, the pack
│   │       └── injury.gd             # Injury data class
│   │
│   ├── entities/
│   │   └── player/                   # Player controller and its components (11 files)
│   │       ├── player_controller.gd  # Main CharacterBody3D
│   │       ├── player_movement.gd    # Movement physics
│   │       ├── player_input.gd       # Input handling
│   │       ├── player_animation_controller.gd  # Which animation, and when
│   │       ├── climber/              # The climber: model, outfit, poses, one file per kind of
│   │       │                         # movement (18 files)
│   │       ├── player_camera.gd      # Third-person chase camera
│   │       ├── player.tscn
│   │       ├── player_state_machine.gd
│   │       ├── posture_system.gd     # Stance & posture
│   │       ├── traction_model.gd     # What holds and what slides: every footing number
│   │       ├── ski_physics.gd        # Skis and splitboard
│   │       ├── surface_effects.gd    # Snow spray, dust, footstep puffs
│   │       └── footstep_system.gd    # Footstep audio
│   │
│   ├── systems/                      # Game mechanics
│   │   ├── planning/                 # Guidebook survey, alpine grades, book times, route scoring
│   │   ├── summit_goal.gd            # Summit cairn + full-route summit check
│   │   ├── audio/                    # Sound library, mix, and the managers that play it (10 files)
│   │   ├── body/                     # Physical condition (4 files)
│   │   ├── sliding/                  # Slide mechanics (5 files)
│   │   ├── rope/                     # Rope system (7 files)
│   │   ├── terrain/                  # Procedural mountains and their landforms, meshes, collision,
│   │   │                             # analysis, the look of the ground (terrain_ground shader,
│   │   │                             # mountain_palette), trees and boulders (terrain_scatter: where,
│   │   │                             # scatter_rings: drawing them, scatter_meshes: their shapes),
│   │   │                             # glacier and crevasse data (glacier_field)
│   │   ├── glacier/                  # Crevasse falls, bridge collapse, climbing out, probing
│   │   ├── avalanche/                # Snowpack + bulletin, release field, Voellmy flow, caught/buried,
│   │   │                             # snow pits, reduction method
│   │   ├── environment/              # Weather, time, sky/clouds/ranges/fog/precipitation visuals (9 files)
│   │   ├── descent_goal.gd           # Base camp marker + run completion
│   │   ├── risk/                     # Risk detection (5 files)
│   │   ├── drone/                    # Drone camera (5 files)
│   │   ├── camera_director/          # AI film director (5 files)
│   │   ├── fatal_event/              # Death sequence (5 files)
│   │   ├── replay/                   # Recording, the replay on the mountain (clock + stage),
│   │   │                             # highlights, the run timer (6 files)
│   │   ├── tutorial/                 # First-time experience (4 files)
│   │   ├── save/                     # Persistence: profile, history, progression, a run set aside (5 files)
│   │   ├── settings/                 # The player's settings: sound levels, display, camera,
│   │   │                             # the picture and what it may cost (picture_quality), and the
│   │   │                             # controls (controls_map: actions, bindings, prompts)
│   │   ├── streaming/                # OBS integration (1 file)
│   │   └── web/                      # What a browser asks of the game (web builds only)
│   │
│   ├── ui/                           # User interface
│   │   ├── main_menu.gd
│   │   ├── selection/                # Gear & mountain selection
│   │   ├── planning/                 # Route planning: topo map, guidebook tab, route cards
│   │   ├── hud/                      # Descent HUD, physical map, self-check
│   │   ├── pause/                    # Pause menu
│   │   ├── analysis/                 # The replay's controls, the map replay, the day's key moments
│   │   ├── stats/                    # The Logbook (lifetime record)
│   │   ├── settings/                 # Settings screen, streaming settings
│   │   ├── ui_focus.gd               # Keyboard and gamepad focus for the menus
│   │   ├── post_game_screen.gd
│   │   └── resolution_screen.gd
│   │
│   ├── data/                         # Game databases
│   │   ├── gear_database.gd
│   │   └── mountain_database.gd
│   │
│   └── scenes/
│       └── main.gd                   # Main scene controller
│
├── assets/
│   ├── audio/                        # Every sound effect, as <id>_<NN>.wav (see its README)
│   ├── climber/                      # The climber with all clothes and gear, one file
│   └── fonts/                        # A few symbols for the browser build, which has no system fonts
│
├── tools/
│   ├── climber/                      # The scripts that build assets/climber (Python + Blender's bpy)
│   ├── sfx/                          # The synthesizer that renders assets/audio (Python + numpy)
│   └── web/                          # The browser build: build.py and the page around the game
│
├── data/                             # Game data files
│   └── mountains/
│       └── sample_mountain/
│           └── manifest.json
│
├── tests/                            # Godot-native checks (check_scripts, smoke_goal, ui_tour,
│                                     # screenshot_tour, test_route_scoring, smoke_full_route,
│                                     # test_scatter, test_glacier, test_avalanche, test_audio,
│                                     # test_front_end, test_continue, test_replay, test_browser,
│                                     # test_climber, test_camera, test_landforms, test_ground,
│                                     # test_scatter_meshes, test_surroundings, test_even_motion,
│                                     # test_picture_quality, test_drone, test_unstuck,
│                                     # test_controller), climber_studio
│                                     # (pictures of the climber) and Python validators
├── SPEC-SHEET.md                     # Complete game specification
├── PROGRAMMING-ROADMAP.md            # Implementation guide
├── project.godot                     # Godot configuration
└── icon.svg                          # Project icon
```

---

## Architecture

### Core Systems

The game uses a **Service Locator** pattern with an **Event Bus** for cross-system communication.

#### Autoloaded Singletons

| Service | Purpose |
|---------|---------|
| `EventBus` | Global event communication (72 signals) |
| `GameEnums` | Shared enumerations and constants |
| `ServiceLocator` | Dependency injection registry |
| `GameStateManager` | Global state machine |

#### Game States

```
MAIN_MENU → MOUNTAIN_SELECT → LOADOUT_CONFIG → PLANNING → TUTORIAL → DESCENT → RESOLUTION → POST_GAME
                                                              ↓
                                                          PAUSED
```

#### Player Movement States

```
STANDING ↔ WALKING ↔ DOWNCLIMBING ↔ TRAVERSING
    ↓
SLIDING ↔ ARRESTED
    ↓
FALLING → INCAPACITATED

ROPING (parallel state during rope operations)
RESTING (temporary recovery state)
```

### Event-Driven Architecture

The `EventBus` contains **72 signals** organized by category:

- **Game State** (7 signals): `game_state_changed`, `run_started`, `run_ended`, `run_suspended`, etc.
- **Player** (8 signals): `player_movement_changed`, `micro_slip_occurred`, etc.
- **Sliding** (4 signals): `slide_started`, `slide_state_updated`, etc.
- **Rope** (7 signals): `rope_deployment_started`, `rappel_started`, etc.
- **Body Condition** (4 signals): `fatigue_threshold_crossed`, `injury_occurred`, etc.
- **Camera/Drone** (5 signals): `shot_intent_changed`, `drone_mode_changed`, etc.
- **Fatal Events** (3 signals): `fatal_event_started`, `fatal_phase_changed`, etc.
- **Audio** (7 signals): `audio_ready`, `wind_audio_changed`, etc.

---

## Game Systems

### Sliding System

The most complex mechanic - sliding is never fully safe.

**Control Spectrum:**
- **Controlled** (0.8-1.0): Player can steer and initiate stop
- **Marginal** (0.5-0.8): Limited steering, stopping difficult
- **Unstable** (0.2-0.5): Minimal control, exit zones only option
- **Lost** (0.0-0.2): No control, outcome determined by terrain

**Key Parameters:**
- Minimum slide slope: 25°
- Maximum slide slope: 45°
- Terminal velocity: 25 m/s
- Lean influence: 0.3 (indirect control)

### Camera Director AI

A three-layer AI that thinks in shots, not coordinates.

**Layers:**
1. **Situation Awareness** - Detects interesting moments via 15+ signals
2. **Directorial Intent** - Selects shot type (5 types)
3. **Camera Behavior** - Executes movement with human-like imperfection

**Shot Types:**
- **CONTEXT** - Wide, show scale
- **TENSION** - Medium, close, stay near
- **COMMITMENT** - Lower altitude, forward-tracking
- **CONSEQUENCE** - Hold longer, let it play out
- **RELEASE** - Pull back, breathe

### Fatal Event System

Ethically handles player death in 5 phases:

1. **Moment of Error** (1.5s) - Camera hesitates, framing error
2. **Loss of Control** (4s) - Wide shot, drone pulls away (not in)
3. **Vanishing** (3s) - Subject disappears behind terrain
4. **Aftermath** (6s) - Silence, wind only, emptiness
5. **Acknowledgment** (5s) - Drone ascends, terrain enormity revealed

**Ethical Constraints:**
- Drone NEVER zooms in on impact
- Drone NEVER confirms death
- Death inferred by absence of recovery

### Body Condition System

All feedback is diegetic - no numerical displays.

| Variable | Diegetic Expression |
|----------|---------------------|
| Fatigue | Breathing audio, camera sway, delayed inputs; a hanging head, short steps, a heaving chest |
| Cold Exposure | Frost on screen, shivering; stiff hands on boots and rope |
| Hydration | None of its own yet (it counts toward the overall condition) |
| Injuries | Localized movement penalties; a limp |

**Self-Check Action:** Player can stop to check condition, revealing descriptive messages like:
- *"Legs burning. Pace unsustainable."*
- *"Fingers going numb. Need to keep moving."*

---

## Documentation

| Document | Purpose |
|----------|---------|
| [SPEC-SHEET.md](SPEC-SHEET.md) | Complete game specification covering all 16 major systems |
| [PROGRAMMING-ROADMAP.md](PROGRAMMING-ROADMAP.md) | Implementation guide with code structure and data models |
| [CHANGELOG.md](CHANGELOG.md) | Version history and release notes |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Contributor guidelines, coding standards, and PR process |
| [AUDIT-REPORT.md](AUDIT-REPORT.md) | Software audit findings and known bugs |
| [EVALUATION-REPORT.md](EVALUATION-REPORT.md) | Project quality and purpose evaluation |
| [SECURITY.md](SECURITY.md) | Security policy and vulnerability reporting |
| [claude.md](claude.md) | Quick developer reference for the codebase |
| [assets/audio/README.md](assets/audio/README.md) | The sound effects: how they are named, replaced and regenerated |
| [tools/climber/README.md](tools/climber/README.md) | The climber's model: how it is built, and how a colour, an axe or a jacket is changed or added |

---

## Development Status

### Complete (v0.1.0)

- [x] Core architecture (Event Bus, State Manager, Service Locator)
- [x] Player controller with multi-state movement
- [x] Sliding system with control spectrum
- [x] Rope and anchor system
- [x] Terrain system with DEM support
- [x] Body condition tracking (fatigue, cold, injuries)
- [x] Camera Director AI with 5 shot intents
- [x] Drone camera system (spectator mode)
- [x] Fatal event handling (5 phases)
- [x] Planning phase with topo maps, a graded guidebook and a day plan
- [x] Route scoring and a per-mountain logbook
- [x] Full route (high camp to the summit and down to base camp), unlocked after The Long Way Down
- [x] Save and progression system
- [x] OBS/streaming integration
- [x] Replay and analysis tools
- [x] Risk detection system
- [x] Trees and boulders, glaciers and crevasses
- [x] Avalanches: daily snowpack and bulletin, triggered and natural releases, burial and rescue
- [x] Sound: a synthesized effect for every mechanic, mixed by wind, speed and the climber's state
- [x] Settings (sound, display, camera), a Logbook of the lifetime record, a map replay after each run
- [x] The day chosen at the hut (how the climb went, the weather window), and weather that follows it
- [x] Save and Quit, and Continue
- [x] The film crew's drone on screen (`B`)
- [x] A picture quality that finds itself, or is chosen (Settings > Display)
- [x] An optional run timer with splits (Settings > Display)
- [x] A saved run keeps the mountain as it was left (debris, fallen bridges, probe holes)
- [x] Key and gamepad-button rebinding; gamepad play, menus included
- [x] The replay on the mountain, with the day's moments and highlights
- [x] A jointed climber, dressed in what was packed, with computed animation for every movement
- [x] A browser build for trying the game out (tested in Chromium; not yet in Firefox or Safari)

### Partial / Structural

- [ ] Tutorial system (framework exists; instructor dialogue incomplete)
- [ ] Scout drone (diegetic easy-mode drone not yet implemented)
- [ ] Replays of earlier runs (only the run just finished can be watched: recordings are not
      kept on disk), and the moving snow of an avalanche in a replay
- [ ] Gamepad: triggers, vibration, and the page round the browser build

### Planned

- [ ] Advanced rescue mechanics
- [ ] Gear damage system
- [ ] Recorded audio where it matters most (wind, breath, footsteps) in place of the synthesized set
- [ ] Drone motor audio (the spec's "loud in tension shots")
- [ ] Real USGS mountain data integration
- [ ] Accessibility features

---

## Comparable Inspirations

| Game | What Inspired |
|------|---------------|
| Journey | Emotional pacing, contemplative moments |
| Death Stranding | Terrain respect, environment as antagonist |
| The Long Dark | Survival mechanics, consequence-driven |
| Real mountaineering reports | Authentic accident scenarios |

**Unique differentiator:** None of these focus on descent psychology specifically.

---

## Related Repositories

Long-Home is part of a larger ecosystem of projects exploring natural language interfaces, AI agents, and indie game development.

### Game Development

| Repository | Description |
|------------|-------------|
| [Shredsquatch](https://github.com/kase1111-hash/Shredsquatch) | 3D first-person snowboarding infinite runner (SkiFree homage) |
| [Midnight-pulse](https://github.com/kase1111-hash/Midnight-pulse) | Procedurally generated night drive with synthwave aesthetics |

### NatLangChain Ecosystem

| Repository | Description |
|------------|-------------|
| [NatLangChain](https://github.com/kase1111-hash/NatLangChain) | Prose-first, intent-native blockchain protocol for natural language |
| [IntentLog](https://github.com/kase1111-hash/IntentLog) | Git for human reasoning - tracks "why" changes happen via prose commits |
| [RRA-Module](https://github.com/kase1111-hash/RRA-Module) | Revenant Repo Agent - converts abandoned repos into autonomous licensing agents |
| [mediator-node](https://github.com/kase1111-hash/mediator-node) | LLM mediation layer for matching, negotiation, and closure proposals |
| [ILR-module](https://github.com/kase1111-hash/ILR-module) | IP & Licensing Reconciliation for dispute resolution |
| [Finite-Intent-Executor](https://github.com/kase1111-hash/Finite-Intent-Executor) | Posthumous execution of predefined intent (Solidity smart contract) |

### Agent-OS Ecosystem

| Repository | Description |
|------------|-------------|
| [Agent-OS](https://github.com/kase1111-hash/Agent-OS) | Natural-language native operating system for AI agents |
| [synth-mind](https://github.com/kase1111-hash/synth-mind) | NLOS-based agent with six psychological modules for emergent continuity |
| [boundary-daemon-](https://github.com/kase1111-hash/boundary-daemon-) | Trust enforcement layer defining cognition boundaries for Agent OS |
| [memory-vault](https://github.com/kase1111-hash/memory-vault) | Secure, offline-capable, owner-sovereign storage for cognitive artifacts |
| [value-ledger](https://github.com/kase1111-hash/value-ledger) | Economic accounting layer for cognitive work (ideas, effort, novelty) |
| [learning-contracts](https://github.com/kase1111-hash/learning-contracts) | Safety protocols for AI learning and data management |

### Security Infrastructure

| Repository | Description |
|------------|-------------|
| [Boundary-SIEM](https://github.com/kase1111-hash/Boundary-SIEM) | Security Information and Event Management for AI systems |

---

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

---

*Long-Home v0.1.0-alpha - A mountaineering descent simulation*
