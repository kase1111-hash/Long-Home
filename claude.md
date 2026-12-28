# Claude.md - Long-Home

## Project Overview

Long-Home is an atmospheric, narrative-driven mountaineering descent simulation built with Godot Engine 4.2 in GDScript. The game focuses on the psychological and physical challenges of returning from a mountain summit - not the climb itself.

**Philosophy:** "The game is about consequence, not conquest. You don't win by reaching the summit. You win by returning intact, having made good decisions."

**Status:** v0.1.0-alpha | 195 GDScript files | boots to the menu and plays end to end
(summit → base camp → resolution → post-game) with procedural terrain, sky, clouds, weather
particles, a climber and a full set of synthesized sound effects

## Tech Stack

- **Engine:** Godot 4.2
- **Language:** GDScript
- **Rendering:** Forward Plus
- **Resolution:** 1920x1080 (viewport stretching)
- **Physics:** 3D with 9.8 m/s² gravity

## Architecture

### Core Patterns

1. **Event Bus Pattern** - `EventBus` singleton with 72 signals for cross-system communication
2. **Service Locator Pattern** - `ServiceLocator` singleton for dependency injection
3. **State Machine Pattern** - `GameStateManager` for game lifecycle, `PlayerStateMachine` for player states
4. **Component-Based Architecture** - Player uses composable component systems

### Autoloaded Singletons

- `EventBus` - Central event dispatcher (`src/core/event_bus.gd`)
- `GameEnums` - Shared enumerations (`src/core/enums.gd`)
- `ServiceLocator` - Service registry (`src/core/service_locator.gd`)
- `GameStateManager` - Global state machine (`src/core/game_state_manager.gd`)

### Communication Patterns

```gdscript
# Cross-system events
EventBus.signal_name.emit(args)
EventBus.signal_name.connect(callback)

# Service access
var service = ServiceLocator.get_service("ServiceName")
await ServiceLocator.wait_for_service("ServiceName")

# Registration (in _ready)
ServiceLocator.register_service("ServiceName", self)
```

## Project Structure

```
src/
├── core/               # Singletons, data classes (EventBus, ServiceLocator, RunContext)
│   └── data/           # Core data structures (RunContext, BodyState, GearState, etc.)
├── entities/
│   └── player/         # Player controller, components, surface particles (11 files)
│       └── climber/    # The climber as seen: model, outfit, pose, one file per kind of movement (18 files)
├── systems/            # Game systems
│   ├── descent_goal.gd # Base camp marker + run completion (win condition; retreats on a full route)
│   ├── summit_goal.gd  # Summit cairn + full-route summit check
│   ├── high_camp.gd    # Where a full route sets out from, 600 m of line below the summit
│   ├── planning/       # RouteSurvey (guidebook lines; RouteDrawing finds them, RouteSurveyor does it
│   │                   # while the game runs), RouteMetrics (pitches, book times; RouteMeasurement in
│   │                   # slices), ForestMap, AlpineGrade (F..ED, I..VI), RouteScorer (logbook scoring)
│   ├── terrain/        # The generator (mountain_plan: what lies where, mountain_ground/face/ice/landforms/
│   │                   # outcrops/rockwork/cover); TerrainGrid + TerrainOverview (all heights, a coarse
│   │                   # reading), TerrainLoader (loading in steps), TerrainDetail (what gets its detail
│   │                   # next); TerrainGenerator (meshes, colliders), terrain_ground shader +
│   │                   # MountainPalette; TerrainScatter with scatter_* (trees, boulders); GlacierField
│   ├── glacier/        # CrevasseSystem: bridge collapse, falls into the slot, climbing out, probing
│   ├── avalanche/      # AvalancheConditions (day + bulletin), AvalancheService, AvalancheField,
│   │                   # AvalancheFlow (Voellmy), AvalancheSystem (triggers, caught, burial), ReductionMethod
│   ├── sliding/        # Slide physics (5 files)
│   ├── rope/           # Rope and rappelling (7 files)
│   ├── environment/    # Weather, time, temperature, sky/clouds/ranges/fog/precipitation visuals (9 files)
│   ├── body/           # Fatigue, cold, injuries (4 files)
│   ├── drone/          # Drone camera system (5 files)
│   ├── camera_director/# AI Camera Director (5 files)
│   ├── fatal_event/    # Ethical death handling (5 files)
│   ├── risk/           # Risk detection (5 files)
│   ├── audio/          # SoundLibrary (ids -> files), AudioService (voices, mix), AudioFader,
│   │                   # and the Ambient/Player/Gear/Hazard/UI managers (10 files)
│   ├── tutorial/       # Onboarding (4 files)
│   ├── save/           # Persistence, and runs set aside on older ground (OldGround) (6 files)
│   ├── replay/         # Recording and playback (6 files)
│   ├── streaming/      # OBS integration (1 file)
│   └── web/            # BrowserHost: what a browser asks of the game (web builds only)
├── ui/                 # User interface (maps/: MapPane, a window on the printed map; MapStrip, all of it)
├── data/               # Gear and mountain databases (2 files)
└── scenes/             # Scene management (1 file)
assets/audio/           # Every sound effect: <folder>/<id>_<NN>.wav (+ .import); see its README
assets/climber/         # climber.glb: the climber with all clothes and gear (made by tools/climber)
assets/fonts/           # symbols.ttf: characters Godot's own font lacks, for the browser build
tools/climber/          # The scripts that build the climber (Python + bpy); the README is the contract
tools/sfx/              # The synthesizer that renders assets/audio (Python + numpy)
tools/web/              # The browser build: build.py, export preset, the page around the game
tests/                  # Godot-native checks (check_scripts, smoke_goal, ui_tour,
                        # screenshot_tour, test_route_scoring, smoke_full_route, test_scatter,
                        # test_glacier, test_avalanche, test_audio, test_browser, ...) + Python validators
```

## Key Systems

### 19 Major Systems

1. **Terrain** - Five mountains built from lists of stretches, loaded in slices, detail near the climber; 12 surface types, 6 terrain zones by slope angle
2. **Sliding** - Slope-plane glissade physics, braking, physical self-arrest; control spectrum (CONTROLLED → MARGINAL → UNSTABLE → LOST)
3. **Rope** - Anchor building/testing, doubled-rope rappels under brake-hand control, re-anchoring, rope pulls
4. **Environment** - Day/night, 9 weather states, temperature with wind chill
5. **Body Condition** - Fatigue, cold exposure, location-specific injuries
6. **Drone** - The film crew's drone: keeps station beside the climber with a line of sight, `B` looks through it, fatal events are watched through it
7. **Camera Director AI** - Shot-based thinking with emotional rhythm
8. **Fatal Events** - 5-phase ethical death handling
9. **Risk Detection** - Terrain analysis and fall prediction
10. **Audio** - 123 synthesized effects by id, layered wind, breath engine, event-driven gear and hazard sound; no music
11. **UI** - Minimalist, diegetic (in-world) design
12. **Tutorial** - Organic instructor-based learning
13. **Save/Progression** - Player profiles, run history, achievements; a run set aside (Save and Quit) and picked up again (Continue)
14. **Streaming** - Recording, OBS integration; after a run, the replay on the mountain (with highlights) and the map replay
15. **Gear Database** - Equipment definitions
16. **Mountain Database** - Mountain metadata, progress, logbook, full-route unlock
17. **Planning & Scoring** - Guidebook lines per mountain, alpine grades, book times, logbook scoring, full route
18. **Glaciers & Crevasses** - Glacier tongues with icefalls and moraines, open and snow-bridged crevasses, probing, bridge collapse, climbing out
19. **Avalanches** - Daily snowpack and bulletin, release field, Voellmy flows with entrainment and debris, warning signs, caught/buried/airbag/rescue, snow pits, ATES and the reduction method

### State Machines

```
Game States:
MAIN_MENU → MOUNTAIN_SELECT → LOADOUT_CONFIG → PLANNING →
TUTORIAL → DESCENT → RESOLUTION → POST_GAME (PAUSED as overlay)
PAUSED → MAIN_MENU (Save and Quit) and MAIN_MENU → DESCENT (Continue)

Player Movement States:
STANDING ↔ WALKING ↔ DOWNCLIMBING ↔ TRAVERSING
    ↓
SLIDING ↔ ARRESTED ↔ FALLING → INCAPACITATED (→ rescue after 5 s)
SKIING (while skis/board are on; crashes → SLIDING)
CAUGHT (AvalancheSystem holds the body: carried, then buried or free)
(ROPING and RESTING as parallel states)
```

### Mountain physics (who owns the motion)

All footing, sliding and ski numbers live in `TractionModel` (static, pinned by
`tests/test_physics_model.gd`). `PlayerController._physics_process` runs: input → gear
changes (F crampons, T skis) → `PostureSystem` (grip margin → stability, slips) → state machine
→ `PlayerMovement.update` (which steps `SlideSystem.physics_step` while SLIDING and
`SkiPhysics.physics_step` while SKIING) → `_apply_physics` (move_and_slide, landing impacts,
fall detection). ROPING is kinematic: `RappelController` places the climber on the face.
DOWNCLIMBING and ARRESTED cling (no gravity, vertical follows the terrain).

### The ground and what lies beyond it (who owns what)

**What a mountain is.** `MountainDatabase._create_stretches()` lists the stretches of each mountain
from the summit down (the comment above it explains every entry); `MountainPlan` turns the list into
the line, its steepness and what lies across the face, and `ProceduralMountainGenerator` builds it in
passes (`begin`, `step`; `generate` for all at once). Some mountains run towards +z, some towards -z,
some are mirrored: go by `terrain.corridor` and `procedural_result.stretches`, never by "z grows
downhill". Within 8 m of the line no landform may change a height. `built_line` is the length of the
built line (`TerrainService` prints it on load); time on foot, arrival and weather windows come from
it, and `test_stretches` compares the two.

**What is known when.** `TerrainGrid` holds height, first surface, `bareness` and `rubble` (test for
bare rock with >= 0.5: a small value only keeps ice off) of every vertex, `TerrainOverview` a coarse
reading of the whole mountain. Exact slopes, surfaces and cliff distances are worked out chunk by
chunk (`TerrainChunk.work_on`) when somebody asks or comes near. `SurfaceClassifier.read_surfaces`
decides the surfaces, so the look and the footing agree.
- Ask with `read_ground(place, sample)`, `overview` or `exit_zones_in_radius`. `TerrainCell` is a
  read-only copy made on demand: never loop over the cells of a wide area. Exact cliff distance ends at
  about 50 m (1000 beyond); rules that look further use `overview.cliff_distance`.
- `terrain_updated` means that the ground changed, `chunk_ready` / `chunk_dropped` only that detail
  came or went. What is worked out once per mountain and kept goes by `fresh_serial` (every load, and
  when a day's changes are taken back), not by `load_serial`.
- Loading goes in slices (`start_loading`, `step_loading`; `load_terrain` for all at once), taking a
  day's changes back too (`start_undoing`, `undo_changes`): a mountain is not loaded again for the
  next run.
- **`TerrainDetail`** is the one place where fine work is started: 1.5 ms a frame on the move. It asks
  `TerrainGenerator` and `TerrainScatter` for a chunk with `detail_step(coords, budget)`, and
  `drop_detail` takes it away. `RouteSurveyor` has what that leaves of the frame, and a turn in
  every other frame where it leaves nothing. Before the climber is put far away call
  `ensure_area(place, radius)`. It takes the fine work there, away from where the climber is, so
  whoever only asks what a place is like goes by the shape of the ground instead (as `HighCamp` does).

**How it is drawn.** `TerrainGenerator` makes the colliders of the whole mountain and tiles with a
vertex every 8, 16 and 32 m at load (`mountain_step`); the 2 m and 4 m meshes of a chunk come and go. A
tile stays drawn until its parts are ready, so there is never a hole. Surfaces are written into the
vertices (COLOR and UV) for `terrain_ground.gdshader`.

When the ground of a mountain comes out differently, raise `TerrainService.GROUND_SHAPE`: best times,
scores, splits, remembered routes and hazards belong to it. Older ones are then shown as "old map", and
a run set aside on older ground is brought over by `OldGround` to the same share of the way down
(`RunContext.is_on_its_own_ground()` is false for it: no records).

`HorizonRange` (built by `EnvironmentVisuals` on `terrain_loaded`) continues the rim vertex by vertex
and reads the terrain's material, type shares and treeline. A place in it is how far round the mountain
(a lap) and how many metres from its edge. Land that nobody on the mountain or in the drone can see is
left out of the mesh: if the drone may fly further out or higher, raise `EYES_BEYOND` and `EYES_ABOVE`.
The cameras see 6000 m (player.tscn, `drone_service.gd`, `replay_stage.gd`), and `SIGHT` in
`horizon_ground.gdshader` must agree. The land has no colliders: `PlayerController._keep_off_the_edge`
keeps the climber 3 m inside the map.

### What a picture costs (who owns what)

- **`PictureQuality`** (service, `src/systems/settings/picture_quality.gd`) owns the level of
  detail, the resolution and the anti-aliasing, and finds the automatic ones. Whatever can be drawn at
  several costs joins the group `PictureQuality.GROUP`, has `set_picture_detail(level)`, and reads
  `PictureQuality.detail` when it is built (`EnvironmentVisuals`, `ScatterRings`,
  `TerrainGenerator`). A level must not need a shader the others do not: a browser stops for
  seconds to build one. Nothing switches headless, with `--fixed-fps`, or with
  `GameSettings.persist` off; a tool that takes pictures in a window turns `persist` off.
- **Brightness in the browser.** Every step there is drawn by way of a copy, with a linear curve and
  `PictureQuality.EXPOSURE`, so that is where to tune it. `EnvironmentVisuals.TONEMAP_EXPOSURE`
  counts on the desktop.
- **Light on rock and in the air.** `EnvironmentVisuals` tells the ground and the boulders how much
  light the snow gives back (`snow_light`; `AO` cannot do it: Forward+ takes the darker of `AO` and
  SSAO, so nothing above 1 counts there). Compare how bright two colours are with
  `EnvironmentVisuals.light_in`. Snow, spray or dust that is unshaded or lights itself takes its colour
  through `EnvironmentVisuals.dim`, or it glows in the dark.
- **Ground shaders.** Each kind of ground has its own branch in `terrain_ground.gdshader`; read
  pictures there only with `textureLod` and a level worked out before the branch, let a detail fade
  to its mean before it is skipped, and use no loops. `TerrainGenerator._make_cell_maps` makes
  `cell_map` and `third_cell_map`; the constants that must agree are checked by `test_ground_mesh`.
- **The sky** goes through `MountainSky.paint`. Setting any parameter of the sky's own material makes
  Godot build the reflection again over the next frames.
- **After a change of height** a `terrain_updated` handler uses `terrain.changed_area` and
  `changed_vertices`: with `defer_meshes` the signal comes once for each part, over several
  frames, while the heights are right at once.
- **Every tick** nothing may walk through all the ground around: `find_nearest_exit_zone` and
  `exit_zones_in_radius` look only at what they can reach.
- The pass for the depth alone is off for the web (`project.godot`).

### Drawn between ticks (who owns what)

`physics/common/physics_interpolation` is on, and `Main` takes everything out of it again
(`DrawnMotion.moves_with_pictures`). What `_physics_process` moves and the player sees asks to be
in it with `DrawnMotion.moves_with_ticks(self)`. Whoever puts the climber somewhere at one stroke
calls `player.jumped()` afterwards (`PlayerCamera.snap_behind_player` does), or they are seen
sliding there. Code that draws something at the climber's place in `_process` uses
`player.get_drawn_transform()` or `DrawnMotion.transform_of(node)`; the game's rules, saving and
recording use `global_transform`. World-space particle emitters are placed in ticks and never
interpolated: it shakes the whole plume. Godot 4.2 has none of this and draws the ticks.

### Trees, boulders and run history (who owns what)

Every tree (`ScatterForest`, packed) and every big block (`ScatterLayout`: landmarks, gates, séracs) is
known for the whole mountain when `terrain_loaded` comes, so maps, forest and avalanches read
`get_tree_points()` and `get_boulder_points()` anywhere. Smaller boulders, stones, logs, tufts and all
colliders belong to a `ScatterChunk` and exist only where the ground has its detail:
`get_objects_near` knows them only there (`ensure_area` first). `scatter.objects` is gathered at every
reading. Placement is seeded by mountain, step and chunk alone, so a chunk comes out the same whenever
it is made: never place anything by asking a neighbour's detail (what a chunk adds keeps 0.65 m from
its edge). `ScatterGround` keeps the line (3.5 m), the forks' direct lines, gates, the landings of
lips and the high camp clear (`HighCamp.place_on` goes by the shape of the ground alone, so its place is
known before anything grows); `ScatterRoom` keeps 1.3 m between two colliders.

Obstacles are on physics layer 3 (`OBSTACLE_LAYER`
= 4): the player's `collision_mask` is 5 (terrain + obstacles); the camera's rays use 1 only,
which blocks and séracs over 1.4 m are on too; the drone's line of sight looks at all layers, and
it keeps off the ground by the height map. `ScatterRings` draws the objects in rings round the
camera and tells the foliage shader where the climber is, so that trees in between make way.
A full mesh is handed over only as far as the ring goes, a cheap one tile by tile, and small
blocks (`SMALL_BLOCK`) only out to where they are gone. When
heights change (`terrain_updated`), what stands on lowered ground comes down with it: change heights
only through `apply_height_deltas`, `edit_heights` or `restore_changes`. A headless run does not
compile shaders: after an edit of `scatter_rock.gdshader` or `scatter_foliage.gdshader` look at a
picture or a web build.
`PlayerController._check_obstacle_impacts` turns a fast collision into `hit_obstacle` (incident
`obstacle_impact`, injury by speed, ski crash / slide upset). Systems announce incidents and
decisions with `EventBus.record_incident/record_decision`; `GameStateManager` logs them into
the active run (`RunContext.log_*`, camera-shot decisions skipped), which is what the post-game
key moments and `RouteScorer` style and abseil counts read.

### Glaciers and crevasses (who owns what)

`MountainIce` builds the glacier stretch of a mountain (none on The Knife Edge): the smooth ice
surface, lateral moraines, rows of crevasses with ways through between them, and the bridges. Open
crevasses are cut into the heights (bridged ones only sag 0.45 m). The result's `GlacierField`
(weights and moraine on the height grid, crevasses with a bucket index) becomes
`TerrainService.glacier`. `SurfaceClassifier` makes glacier cells ICE below the ELA or steeper than
40°, snow above, scree on moraine, ICE in open slots. `TerrainScatter` puts nothing but séracs on
the ice. `CrevasseSystem` (service, physics priority 10) checks the bridge under the climber each
frame (`collapse_hazard`: strength, temperature, load); a collapse calls
`TerrainService.carve_crevasse_section`, which lowers that stretch to a debris floor and works out
the slopes, surfaces, cliff distances and meshes round it at once. Climbing out holds the player
(`PlayerController.held_by` skips its own physics) and moves them up the wall. Incidents
`crevasse_fall` / `crevasse_slip` cost style; decisions `probe` and `crevasse_climbed_out` reach the
post-game moments.
`RouteMetrics` and `RouteSurvey` count glacier metres (slower book pace, grade bump, cost;
`ICEFALL_COST` turns every line away from glacier steeper than 30° where there is a way round).

### Avalanches (who owns what)

`AvalancheService` (core service) draws each mountain's day on first ask
(`AvalancheConditions.generate`: snow, wind, weak layer, warmth → problems → danger per band)
and keeps it until a run ends. `Main._on_planning_complete` puts it on
`StartConditions.avalanche` (copied by reference in `duplicate_conditions`); a run without one
(tests building their own conditions) has no avalanches. Quick start takes `--avalanche=N`.
On `descent_ready`, `AvalancheSystem` sets `TemperatureSystem.base_temperature` from the day,
begins `AvalancheField` (4 m grid: dry/wet instability, slab "pack", problem per cell, start
and icefall cells). It is worked out in squares of 16 x 16 cells where it is needed: call `know(i)`
or `know_round(place, radius)` before reading its arrays. Two of the last day's avalanches are laid
before the start, the others on the way, out of the climber's sight (`_place_next_recent`); a test
that measures the ground calls `finish_recent_avalanches()` first. Each physics tick (priority 11):
human trigger hazard `(TRIGGER_PER_METRE × metres crossed + TRIGGER_STANDING × seconds) × inst² ×
load`, warning signs (`warning`, remote triggers), naturals within `NATURAL_REACH` of the climber by
danger and warmth, serac falls; flows step in
1/30 s substeps. `AvalancheFlow` is pure data (parcels, Voellmy step, entrainment, deposit,
`lost_volume` off the map, an edge apron for the unmapped valley). A finished flow becomes one
`TerrainService.apply_height_deltas` call (vertex keys → metres: bed −depth, debris +depth),
which changes the heights at once and works out the ground under the climber. With `defer_meshes`
the slopes, surfaces and meshes of the rest follow, one square of ground or one chunk mesh a frame,
the climber's chunk first (`flush_pending_meshes` for tests).
`TerrainCell.debris_depth` / `avalanche_bed` drive the surface (packed / firm snow), and an edit
never turns snow into rock. Caught: `PlayerController.held_by = AvalancheSystem`, state CAUGHT
(travel mode ADRIFT); `_bury` → dig strokes, air timer (game minutes), deep burial →
witnessed? transceiver? `burial_survival` → RESCUE, else `FatalEventManager.trigger_avalanche`.
`terrain_service.modified` makes the next run begin by taking the day's changes back.
`RouteMetrics` measures avalanche terrain (30-50° open snow, aspects, runout below) and ATES;
`ReductionMethod.evaluate(conditions, metrics)` prints the plan's check.

### Sound (who owns what)

`AudioInitializer` (bootstrapped by `Main`) builds the buses in code, then `SoundLibrary`, then
`AudioService` and the five managers. Buses: Master (peak compressor) ← Ambient (low-pass; fed by
AmbientLeft/AmbientRight with panners), Player (reverb), Effects (low-pass, reverb), UI.
`SoundLibrary` scans `res://assets/audio`: a file `<id>_<NN>.wav` is variant NN of sound `<id>`;
`get_stream(id)` never returns the same variant twice running; `_loop` ids loop. With no files it
falls back to `ProceduralAudio` stand-ins. `AudioService.play(id, volume_db, pitch, bus)` and
`play_at(id, position, volume_db, pitch, reach)` are the only ways a one-shot is played (16 2D and
12 3D pooled voices); `set_muffle` / `set_cavern` / `set_risk_dampen` shape the world buses.

Nothing in gameplay asks for a sound (the one exception is `PhysicalMap` calling
`play_map_open/close`). The managers listen: `AmbientAudioManager` mixes wind layers through
`AudioFader`s from `wind_intensity` (set from `EventBus.wind_changed`) with its own gusts;
`PlayerAudioManager` plays breath one inhale/exhale at a time from fatigue, state, altitude and
fright, a heartbeat from `tension`, and slide/ski/air loops from speed; `GearAudioManager` follows
`RopeDeploymentSystem`, `RappelController`, `SlideSystem` arrests and the climber's `gear_action`;
`HazardAudioManager` follows `AvalancheSystem` and `CrevasseSystem` signals (the roar is a 3D
voice moved to `flow.front()` each frame); `UIAudioManager` wires every `BaseButton` and
`TabContainer` that enters the tree. `FootstepSystem` picks the id from surface and footwear (`crampon_sound_for`).
Incidents and decisions (`EventBus.incident_recorded/decision_recorded`) trigger the rest.

Rules: every random choice in audio goes through `AudioService.roll*/vary` (a private
generator), never `randf()`, so sound cannot change what a seeded test or the mountain does.
During a fatal event `PlayerAudioManager` is disabled and one-shots stopped: no impact, no cry.
`python tools/sfx/generate.py` re-renders the files (seeded by name, repeatable); run
`godot --headless --path . --import` afterwards.

### Planning and scoring (who owns what)

`RouteMetrics.measure(line, terrain, options)` is the one yardstick: it resamples a line every
2 m, classifies pitches (walk < 30°, steep 30-35°, downclimb 35-50°, rope ground), times them
with the movement model (Tobler, `TractionModel.downclimb_speed`, rope set-up/abseil timings,
85% pace, x`GameEnums.TIME_SCALE`) and grades them (`AlpineGrade`; steep, ice and glacier metres
count by the longest single stretch). `BASE_WALK_SPEED` must equal `PlayerController.base_walk_speed`.
`RouteSurveyor` prints the map and draws the guidebook a little in every frame, from the moment a
mountain is loaded: the game reads `RouteSurvey.lines(terrain)` (what is there so far) and
`is_drawn(terrain)`; `survey(terrain)` does it all at once and is for tests and tools. A plan begins
with the normal route (`RouteSurvey.normal_waypoints`, `TopoMapDisplay.copy_line`), and the first mark of
the player's own starts a new line. All maps are
`MapPane`s with one `world_to_map` / `map_to_world`; draw your own things on a `MapStrip` on its signal
`drawn`, not `draw`. `RunContext.path_modes` records how each path
sample was travelled (`GameStateManager` maps movement state + slide control to a travel mode);
`RouteScorer.score_run` measures the travelled path with those modes (out-of-control ground and
jumps earn nothing), and `Main._score_run` files it in `MountainDatabase` before `record_run`
(on-sight is judged on the knowledge the run started with). Nothing route-related is ever placed
in the 3D world; `tests/smoke_full_route.gd` asserts there is no `Label3D` on the mountain.

### Around the descent (who owns what)

- **The day.** `StartConditions.CLIMBS` and `WEATHER_WINDOWS` are the choices; the planning
  screen holds the ids (`climb_id`, `weather_id`) and Main builds the run's conditions from them
  (`StartConditions.create_for_day`). `create_moderate()` is for tests and tools: it carries no
  ids and earns no weather factor. `WeatherService.generate_weather_windows` starts the day in
  the conditions' weather and wind and steps along `WEATHER_LADDER`; stability is worn down by
  `MountainData.weather_volatility`, wind follows `wind_exposure`. To pin the weather in a test,
  clear `weather_windows` and set `base_change_probability = 0`.
- **A run set aside.** `EventBus.run_suspended` is not `run_ended`: nothing is recorded.
  `RunContext.to_save()` and the world around it (`Main._capture_suspended_run`: where the
  climber stands, the clock, the weather and its windows) go to `user://suspended_run.dat` with
  `store_var` (plain data only, never objects). Continue rebuilds the run with `from_save()`,
  draws the day's snowpack again from its seed, and hands the saved world to the descent under
  the run's `resume_world` meta; the file is deleted once the descent is built. A system that
  keeps per-run state of its own and should survive a save needs a `to_save()` too, taken in
  `Main._capture_suspended_run`: the terrain's change journal (`TerrainService.get_changes`,
  every height, debris and bed value that `apply_height_deltas` touched), what the avalanches
  left (`AvalancheSystem.to_save`), fallen bridges and probe holes (`CrevasseSystem.to_save`)
  and the recording so far (`RecordingService.to_save`) all are.
  `Main.get_suspend_block_reason()` decides when saving is allowed. Closing the window on a
  descent saves it the same way (`Main.save_run_on_close`), never over a run already set aside.
- **Settings.** `GameSettings` (service) owns values, ranges and the file; it applies sound
  levels and the display itself, and the climber's camera follows its `changed` signal. Tests
  set `persist = false` so they never write to the settings of whoever runs them.
- **The record.** `RunMoments.collect(run)` turns a run's decisions and incidents into the
  lines the post-game screen and the map replay print; times on a run are game hours, except
  `real_time_elapsed` (seconds played), which is what the run timer shows.
  Achievements and skills are saved by `SaveManager` in `user://progression.json`.
- **The drone.** `DroneController.follow_subject` keeps station in the slope's frame and lifts
  until it can see the climber; `DroneService.toggle_view` (`B`) switches cameras; during a
  fatal sequence `fatal_sequence` and `let_subject_go` stop it following or hovering overhead.
  It is taken along with the subject's evened-out way (`get_carried_velocity`) and flies only the
  difference itself (`get_movement_input`, in m/s). Its view, lens and lean are `EasedMotion`s:
  change where they should be, never set `fov` or the camera's basis, and use `look_at_position`
  only when the drone was put somewhere.
- **Controls.** `ControlsMap.ACTIONS` is the list of actions with their default key and
  gamepad button (also in `project.godot`, so they exist before anything loads); `GameSettings`
  holds the player's bindings and puts them into the `InputMap` (`ControlsMap.apply`), which
  also gives Godot's menu actions their gamepad buttons (they come with keys only). Text never
  names a key: write `{slide_initiate}`, `{move}`, `{look}` and let `ControlsMap.fill` or
  `player.say` put in what is bound on the device last touched. `UIFocus.take(control)` gives
  a screen its starting focus; every screen Main shows needs one, or a gamepad cannot use it.
- **The recording and the replay.** Read a recording with `frame_count()`, `get_frame(i)` (a copy)
  and `find_frame(time)`: it is packed arrays, thinned out when it is full. `RecordingService` records the run on its own clock
  (`real_time_elapsed`), only in DESCENT and once the climber is out, and keeps the last run in
  memory. It samples after the climber's animation (`process_priority`), so that a frame holds the
  body as it was shown. `RecordingData.loss_time()` says when control was lost for good (INF for a
  run that came home or was abandoned); replays and highlights keep clear of everything from there
  on. `ReplayPlayer` is the clock and the rules (what may be wound, sped up, re-framed; the one
  take of a fatal run), `ReplayStage` shows a moment (the game's own climber node with its
  controller asleep and only its animation and slide spray awake, the hour and weather of that
  moment, its own camera), `ReplayScreen` is the controls. `Main._show_replay` / `_hide_replay`
  put them up and take them down; `end()` restores everything `begin()` took. Wound to a moment,
  the climber's body first goes through the moments before it (`ReplayPlayer.RUN_UP`), so that it
  is in the middle of what it was doing; a paused replay stands still
  (`PlayerAnimationController.time_scale` is 0). `HighlightGenerator` picks highlights by the
  spec's rules (SPEC-SHEET 17).
- **The climber as seen** (`src/entities/player/climber/`). There are no clips: every frame a
  pose is computed and the skeleton bent into it. `PlayerAnimationController` reads
  `ClimberSense` (what the body is doing: an `Activity`, slope, speed, what is carried), runs
  the `ClimberActivity` for it (`ClimberGait`, `ClimberClimbing`, `ClimberSliding`,
  `ClimberAvalanche`, `ClimberSkiing`, `ClimberRopeWork`, `ClimberStopped`), eases between two
  of them, lays `ClimberOverlays` over the result (breath, cold, tiredness, injuries, map) and
  gives the `ClimberPose` to `ClimberRig` (two-bone reach for arms and legs). Feet that are down
  are kept in the world, not in the pose. `ClimberActivity`'s header has the rules.
  - *Nothing may ask for a random number or read input here*: a replay shows the same climber
    from the record alone (`ClimberSense.to_record` and `condition_to_record`, in every recorded
    frame as `body` and `condition`; the gear set out with is in the recording's `metadata`). What
    a service knows may only be read while `sense.puppet` is false, and only as an extra.
  - `ClimberOutfit` dresses the climber in what `GearState` says is carried, and dresses anew
    when that changes (it polls: nothing signals it). Variants are told apart by weight, so a
    new item in `gear_database.gd` needs a row in its tables; `test_climber` says when a part
    is missing. What is worn is merged into one mesh (one surface to draw, not twenty).
  - Colours are texels of a small strip: `ClimberModel.recolour({&"jacket_main": Color.TEAL})`.
    `climber.glb`, `climber_palette.gd` and `climber_places.gd` are written by the same run of
    `tools/climber/build.py` and only fit each other. The README there has the list of what a new
    axe or a new set of clothes needs, table by table.
  - `ClimberRopeWork` draws the rope (nothing else does), and a foot that comes down emits
    `footstep_triggered`, which is what `FootstepSystem` plays and `PlayerSurfaceEffects` puffs.
- **A run that is over.** The replay moves the real climber node about, so nothing may take a
  climber for a live one unless a run is going: gate on `GameStateManager.is_run_active()`
  (as `FatalityDetector`, `FatalEventManager`, `AvalancheSystem`, `CrevasseSystem`,
  `RopeService` do) or sleep between runs (`BodyConditionService`, `RiskDetectionService`).
  Following the game's state instead is how a climber came to die on the summary screen.

### In a browser (who owns what)

`tools/web/build.py` copies the project to `build/web-stage`, exports it there with Godot 4.7.2
(no threads; 4.2 cannot) and packs the result as text files for `tools/web/page/index.html`. So
**everything in `src/` has to work in 4.2.2 and in 4.7.2**, and changes for the web are gated:
`OS.has_feature("web")` in code, `setting.web=` in `project.godot`. `BrowserHost` (added by
`Main` in web builds) owns the mouse capture, pausing when the page is left, the copy of a
paused run that the page keeps, and the note before a long wait (`announce` / `done`). It talks
to the page through `window.longHome`. Browser facts it rests on:

- There is one thread: while the game works, nothing is drawn. Put `announce` before anything
  that takes over half a second, and do it in slices: `Main._work_in_slices(work)` calls
  `work(until_usec) -> bool` every frame until it says that it is done. What a descent begins with
  (`HorizonRange`, `AvalancheSystem.lay_first`) is only begun by `terrain_loaded` and
  `descent_ready` where `BrowserHost.in_slices` is set. Sound survives only with stream playback
  and a long buffer.
- Files under `user://` reach the browser's storage a frame later at the earliest, and a tab
  being closed has no more frames. What must survive that goes through `longHome.keepRun`.
- No system fonts: a new symbol on a screen has to be in Godot's own font or in
  `assets/fonts/symbols.ttf` (`test_browser.gd` checks every text in `src/`).
- A shader is compiled when it is first drawn, which stops the game for a moment: `rehearse`
  draws every particle effect once before the descent starts, and whatever is in the group
  `draw_ahead` (join it with anything that has a material of its own and is hidden at first; what
  makes such things later on joins too and hands over one of each with `get_drawn_later`). Until
  then nothing of the world is drawn (`hide_world`). Then each new look is drawn by itself, one in
  a picture, since every one takes about five programs. A plain ground behind the note covers all
  that until the whole world is there. The run's clock stands still while the note is up.

## Common Commands

```bash
# Run in Godot editor
godot --editor project.godot

# Run game directly
godot --path .

# Skip the menus (developer shortcut; add --full-route for the up-and-down mode,
# --avalanche=N for a day with that avalanche danger, 0 for none)
godot --path . -- --quick-start --mountain=north_face

# Tests (run these before every commit; all need a Godot 4.2.x binary)
godot --headless --path . -s res://tests/check_scripts.gd        # every script compiles
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_goal.gd   # menu -> descent -> base camp
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_walk.gd   # walks part of the way for real (-- --whole: all of it)
godot --headless --path . -s res://tests/test_physics_model.gd                # traction/slide/ski numbers
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_slide.gd      # glissade, brake, arrest
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_mechanics.gd  # downclimb, crampons, landings
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_rappel.gd -- --mountain=north_face  # rope
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_ski.gd        # skis (add -- --board)
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_lip.gd           # lips, hops and banks on skis (add -- --board)
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_line.gd          # couloirs and icy pitches ridden cleanly (-- --whole, --mountain=<id>, --board)
godot --headless --audio-driver Dummy --path . -s res://tests/test_long_walk.gd      # tiredness and cold on a whole walk, arrival, weather windows
godot --headless --audio-driver Dummy --path . -s res://tests/test_unstuck.gd        # away from boulders, trees, logs; uphill on skis
godot --headless --audio-driver Dummy --path . -s res://tests/test_scatter.gd        # trees, boulders, impacts, anchors
godot --headless --audio-driver Dummy --path . -s res://tests/test_scatter_meshes.gd # what they are drawn with
godot --headless --audio-driver Dummy --path . -s res://tests/test_landforms.gd      # the shape of the ground on every mountain
godot --headless --audio-driver Dummy --path . -s res://tests/test_stretches.gd      # the line, the ways round, lips, forks, building in steps
godot --headless --audio-driver Dummy --path . -s res://tests/test_ground.gd         # what is known of the ground: searches, edits in parts
godot --headless --audio-driver Dummy --path . -s res://tests/test_ground_mesh.gd    # its look and its colliders: vertex data, shader, levels, slices
godot --headless --audio-driver Dummy --path . -s res://tests/test_streaming.gd      # loading in slices, detail near the climber, undo (minutes)
godot --headless --audio-driver Dummy --path . -s res://tests/test_surroundings.gd   # beyond the edge of the map
godot --headless --audio-driver Dummy --path . -s res://tests/test_glacier.gd        # glaciers, crevasses, probe, collapse
godot --headless --audio-driver Dummy --path . -s res://tests/test_avalanche.gd      # bulletin, flows, caught, burial, pits
godot --headless --audio-driver Dummy --path . -s res://tests/test_route_scoring.gd  # grades, guidebook, scoring
godot --headless --audio-driver Dummy --path . -s res://tests/smoke_full_route.gd    # full route + retreat
godot --headless --audio-driver Dummy --path . -s res://tests/test_audio.gd          # library, mix, events -> sounds
godot --headless --audio-driver Dummy --path . -s res://tests/test_front_end.gd      # logbook, settings, controls, the day, save/continue, timer, drone
godot --headless --audio-driver Dummy --path . -s res://tests/test_replay.gd         # recording, replay, highlights, fatal-run rules
godot --headless --audio-driver Dummy --path . -s res://tests/test_browser.gd        # BrowserHost, with a stand-in page
godot --headless --audio-driver Dummy --path . -s res://tests/test_climber.gd        # the climber: parts for every loadout, poses, planted feet
godot --headless --audio-driver Dummy --path . -s res://tests/test_camera.gd         # the camera: off the ground on steep slopes, out of walls and the climber
godot --headless --audio-driver Dummy --path . -s res://tests/test_even_motion.gd    # drawn evenly at any frame rate (or --fixed-fps 45, 144, ...)
godot --headless --audio-driver Dummy --path . -s res://tests/test_picture_quality.gd # the automatic picture, on made-up computers
godot --headless --audio-driver Dummy --path . -s res://tests/test_drone.gd          # the film drone: calm view, keeps up, rests after a fatal event
godot --headless --audio-driver Dummy --path . -s res://tests/test_controller.gd     # every screen with a gamepad alone, and the Abandon Run question
godot --headless --audio-driver Dummy --path . -s res://tests/test_continue.gd -- --phase=save      # then the same with
godot --headless --audio-driver Dummy --path . -s res://tests/test_continue.gd -- --phase=continue  # --phase=continue (two launches)
godot --headless --audio-driver Dummy --path . -s res://tests/test_old_runs.gd       # runs set aside before the mountains changed
xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 \
  --audio-driver Dummy -s res://tests/ui_tour.gd -- --out=/tmp/tour    # every screen, with PNGs
xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 \
  --audio-driver Dummy -s res://tests/screenshot_tour.gd -- --out=/tmp/shots --hide-ui \
  --weather=STORM --wind=GALE --settle=400 --slide   # descent renders; also --time, --temperature
xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 \
  --audio-driver Dummy -s res://tests/climber_studio.gd -- --out=/tmp/climber.png \
  --scenes=walk,downhill   # the climber in any movement, from any side (its header has the rest)
python tests/test_gdscript_validation.py
python tests/test_procedural_generation.py
python tests/test_audio_assets.py                 # sound files and the ids the code asks for agree

# The game as a web page in build/web (Python 3.9+; the first time it downloads Godot 4.7.2)
python3 tools/web/build.py --serve                # --debug for script errors with file and line

# The climber's model after a change in tools/climber (needs bpy, see the README there), then
# let Godot import it; first look at a part with --look <name> (--list names them)
python3 tools/climber/build.py
godot --headless --path . --import

# Sound effects (Python 3.9+ and numpy), then let Godot import what changed
python tools/sfx/generate.py                      # render assets/audio (--list, --check -v, --sheet out.png <words>)
godot --headless --path . --import
```

Godot 4.2 gotchas that bit this project:
- A `var x := <Variant expression>` (Dictionary.get, untyped Array element, enum `keys()[i]`,
  `pop_back`, `get_meta`, ...) is a parse error. Always annotate: `var cell: TerrainCell = ...`
- `Array[T]` fields cannot be assigned an untyped literal at runtime; use `.assign([...])`
- New `class_name` files need an import pass (`godot --headless --path . --import`) before
  other scripts can reference them from a headless run. Two `class_name` scripts that name
  each other in typed code can fail to register at all: break the circle with untyped access
  through the `ServiceLocator` (as `ControlsMap` reaches `GameSettings`)
- Input in a headless test: `Input.parse_input_event` is not delivered. Use
  `root.push_input(event)` for what the GUI and `_input` should see, and
  `Input.action_press(action, strength)` for what `Input.get_vector` should read. A focused
  `Button` fires on release: send the press and the release
- Godot's own `ui_accept` and `ui_cancel` have keys and no gamepad buttons
- Nodes with `_unhandled_input` do not run while the tree is paused: a screen shown over a
  paused game has to listen for its own way out (see `pause_menu.gd`)
- `SceneTree.quit()` does not send `NOTIFICATION_WM_CLOSE_REQUEST`; a test of "the window was
  closed" has to call the handler
- A headless run ticks faster than it draws anything, a rendered one under xvfb far slower
  (about 8 frames a second here). Anything that happens "a frame after the state changes" is
  only caught by one of the two: the recorder's first frame was wrong only when rendered
- Test harnesses run with `-s` are compiled before the autoloads exist: reach
  `GameStateManager` etc. via `root.get_node("/root/GameStateManager")` and `load()` (see
  `tests/smoke_goal.gd`)
- On the floor, `move_and_slide()` drops the vertical part of the velocity. A slide or skis that
  keep their speed in `player.velocity` must lift it back onto the slope plane each tick
  (`TractionModel.onto_slope_plane`), or a plain projection bleeds ~20% of the speed per frame.
  Hand it the speed of the tick before: against a rising bank the lifted speed may not exceed it,
  or a body running into a steep one is thrown up with energy it never had
- Collision shapes must be scaled uniformly: the terrain `HeightMapShape3D` scaled (2, 1, 2)
  flipped contact normals and stopped fast bodies dead (heights are now pre-divided instead)
- A child's `_ready()` cannot `add_child` to its parent (the parent is still adding children);
  use `call_deferred`
- Kinematic vertical moves on steep floors: asking for more drop than the slope gives presses
  the body into the face and the physics slides the excess downhill (follow the terrain height
  change instead, as `PlayerMovement._update_downclimbing` does)
- `AudioEffectLimiter` is not a limiter in 4.2: it adds make-up gain (ceiling minus threshold)
  and then clips. `AudioEffectCompressor` reduces gain about twice as much as its ratio says
  (measured: at ratio 12, 0 dB in comes out at -11 dB), so the Master bus uses it at ratio 2,
  where it holds the output at the threshold
- A paused tree stops every `AudioStreamPlayer` in it; only `UIAudioManager` runs while paused
  (`PROCESS_MODE_ALWAYS`). Do not "restore" audio state on resume: nothing was lost
- `seed()` does not make a run repeatable: `WeatherService` draws from the global generator on
  every drawn frame, and the number of frames drawn varies from run to run. A test that scripts
  a scenario must switch off the chance it does not want (random slips, weather windows,
  natural avalanches, the wind's lulls): see `_steady_the_mountain()` in `tests/test_audio.gd`
- There is no runtime query for the rendering method in 4.2: use
  `EnvironmentVisuals.detect_rendering_method()` (project setting + whether a RenderingDevice
  exists) before touching glow, SSAO, volumetric fog, proximity fade or PSSM shadows, none of
  which the Compatibility renderer has

## Coding Conventions

### Naming

- **Classes:** `PascalCase` (e.g., `PlayerController`)
- **Functions:** `snake_case` (e.g., `update_fatigue()`)
- **Variables:** `snake_case` (e.g., `current_state`)
- **Constants:** `SCREAMING_SNAKE_CASE` (e.g., `MAX_SPEED`)
- **Signals:** `snake_case` past tense verb (e.g., `player_moved`)
- **Private members:** Prefix with `_` (e.g., `_cached_cell`)

### File Template

```gdscript
class_name ClassName
extends BaseClass

# Signals
signal something_happened

# Constants
const MAX_VALUE := 100

# Exports
@export var exported_var: int = 0

# Public variables
var public_var: String = ""

# Private variables
var _private_var: float = 0.0

# Lifecycle
func _ready() -> void:
    pass

func _process(delta: float) -> void:
    pass

# Public methods
func public_method() -> void:
    pass

# Private methods
func _private_method() -> void:
    pass
```

### Type Hints

All functions must use type hints for parameters and return values.

### Logging

```gdscript
push_error("Critical failure message")
push_warning("Non-critical warning")
print("[SystemName] Debug message")
```

## Design Principles

1. **Diegetic UI** - All feedback is in-world (breathing, frost, hand animations), not numerical HUD
2. **Indirect Control** - Sliding uses leaning for influence, never direct stopping
3. **Ethical Death** - 5-phase respectful death handling, camera pulls away
4. **Shot-Based Camera** - AI thinks in intent (CONTEXT, TENSION, COMMITMENT, CONSEQUENCE, RELEASE)

## Key Files for Common Tasks

| Task | Key Files |
|------|-----------|
| Player mechanics | `src/entities/player/player_controller.gd`, `player_movement.gd`, `player_state_machine.gd` |
| Footing, slips, friction numbers | `src/entities/player/traction_model.gd`, `posture_system.gd` |
| How the climber looks | `src/entities/player/climber/climber_outfit.gd`, `climber_model.gd`; parts, colours: `tools/climber/` |
| How the climber moves | `src/entities/player/player_animation_controller.gd`, `climber/climber_sense.gd`, `climber/climber_*.gd`; pictures: `tests/climber_studio.gd` |
| Skis and splitboard | `src/entities/player/ski_physics.gd` (gear in `gear_database.gd`, `gear_state.gd`) |
| Rope, anchors, rappels | `src/systems/rope/rope_service.gd`, `rappel_controller.gd`, `anchor_detector.gd` |
| Adding events | `src/core/event_bus.gd` |
| New service | `src/core/service_locator.gd` |
| Terrain queries | `src/systems/terrain/terrain_service.gd` |
| Sliding physics, self-arrest | `src/systems/sliding/slide_system.gd`, `slide_controller.gd` |
| Camera director | `src/systems/camera_director/camera_director.gd` |
| Fatal events | `src/systems/fatal_event/fatal_event_manager.gd` |
| Game states | `src/core/game_state_manager.gd` |
| Descent flow, spawn, HUD/goal lifecycle | `src/scenes/main.gd` |
| Win condition / base camp | `src/systems/descent_goal.gd`, `TerrainService.goal_position` |
| What a mountain consists of | `MountainDatabase._create_stretches()`, `src/systems/terrain/mountain_plan.gd` |
| How it is built | `src/systems/terrain/procedural_mountain_generator.gd`, `mountain_*.gd` |
| Loading in slices; detail near the climber | `src/systems/terrain/terrain_loader.gd`, `terrain_detail.gd` |
| Maps | `src/ui/maps/`, `src/systems/terrain/topo_map_generator.gd`; pictures: `tests/map_studio.gd` |
| Full route's start; runs from older ground | `src/systems/high_camp.gd`, `src/systems/save/old_ground.gd` |
| Sky, sun, fog, post-processing, snow/rain/spindrift | `src/systems/environment/environment_visuals.gd` |
| What the sky looks like and what the snow reflects of it | `src/systems/environment/mountain_sky.gd` |
| Cloud sheet; the land beyond the map | `src/systems/environment/cloud_layer.gd`; `horizon_range.gd`, `horizon_ground.gdshader` |
| Look of rock, snow, ice, scree | `src/systems/terrain/terrain_ground.gdshader`, `mountain_palette.gd` |
| Trees and boulders: queries and steps | `src/systems/terrain/terrain_scatter.gd` |
| - where they stand | `scatter_ground.gd` (what is known for placing), `scatter_forest.gd` (all trees), `scatter_layout.gd` (big blocks, gates), `scatter_chunk.gd` (one chunk's detail and colliders), `scatter_room.gd` (the gaps) |
| - how they are drawn, their shapes | `scatter_rings.gd`, `scatter_meshes.gd` |
| Slide spray, dust, impact bursts | `src/entities/player/surface_effects.gd` |
| Descent HUD | `src/ui/hud/descent_hud.gd` |
| Play a sound, the mix, buses | `src/systems/audio/audio_service.gd`, `audio_initializer.gd` |
| Which sound for which event | `src/systems/audio/*_audio_manager.gd`, `src/entities/player/footstep_system.gd` |
| Sound files and ids | `assets/audio/` (README there), `src/systems/audio/sound_library.gd` |
| Designing or re-rendering a sound | `tools/sfx/sounds_*.py`, `tools/sfx/generate.py` |
| Run data | `src/core/data/run_context.gd` |
| The day chosen at the hut (climb, weather window) | `src/core/data/start_conditions.gd`, `src/ui/planning/planning_screen.gd` |
| How a day's weather goes | `src/systems/environment/weather_service.gd` (`generate_weather_windows`) |
| Save and Quit / Continue | `Main._on_save_and_quit`, `_on_continue_pressed`; `to_save()`/`from_save()` on the run, body, gear and start conditions; `SaveManager.save_suspended_run` |
| Settings | `src/systems/settings/game_settings.gd`, `src/ui/settings/settings_screen.gd` |
| How much is drawn, the automatic picture | `src/systems/settings/picture_quality.gd` |
| Even movement between physics ticks | `src/core/drawn_motion.gd` |
| Heavy, soft movement at any frame rate | `src/core/eased_motion.gd` |
| Controls: actions, bindings, prompts, gamepad | `src/systems/settings/controls_map.gd`, `game_settings.gd` (`set_binding`), `src/ui/ui_focus.gd` |
| Logbook (lifetime record) | `src/ui/stats/stats_display.gd` |
| Map replay, key moments | `src/ui/analysis/topo_replay_visualization.gd`, `run_moments.gd` |
| Replay on the mountain | `src/systems/replay/recording_service.gd`, `replay_player.gd`, `replay_stage.gd`, `src/ui/analysis/replay_screen.gd`, `Main._show_replay` |
| Highlights | `src/systems/replay/highlight_generator.gd` |
| Drone | `src/systems/drone/drone_service.gd`, `drone_controller.gd`, `drone_entity.gd` |
| Run timer | `src/systems/replay/speedrun_timer.gd` (shown by `descent_hud.gd` and `resolution_screen.gd` when the `show_timer` setting is on) |
| UI screens | `src/ui/` |

## Documentation

- `README.md` - Project overview and getting started
- `SPEC-SHEET.md` - Complete game specification with detailed mechanics
- `PROGRAMMING-ROADMAP.md` - Implementation guide and extension points
- `CONTRIBUTING.md` - Contributor guidelines and PR process
- `CHANGELOG.md` - Version history
- `SECURITY.md` - Security policy
- `AUDIT-REPORT.md` - Software audit findings and known bugs
- `EVALUATION-REPORT.md` - Project quality and purpose evaluation
