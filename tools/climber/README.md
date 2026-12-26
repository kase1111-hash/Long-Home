# The climber's model

The climber, their clothes and all their gear, as Python that Blender runs. It
builds `assets/climber/climber.glb`: a skeleton, everything that can be worn on it,
and everything that can be held or hung on a pack. The game decides what is shown
(`src/entities/player/climber/climber_outfit.gd`) and moves it
(`player_animation_controller.gd`).

```
pip install bpy                    # Blender as a Python module, 5.0 or newer; each
                                   # version wants one Python (5.3: Python 3.13)
python3 tools/climber/build.py     # all of it, 1-2 minutes
godot --headless --path . --import # then let Godot see the new model
```

A build writes three files, which only fit each other: commit them together.

| File | What the game has from it |
|---|---|
| `assets/climber/climber.glb` | the skeleton and the parts |
| `src/entities/player/climber/climber_palette.gd` | the names and values of the colours |
| `src/entities/player/climber/climber_places.gd` | where gear hangs on the packs |

They are committed, so nobody needs any of this to play or build the game. The
.glb also opens in Blender (File > Import > glTF); a model changed by hand there can
be exported over it, as long as the names of the parts and bones stay.

After a change of nothing but a colour's value in `palette.py` or a place in
`places.py`, `build.py --tables` writes the two tables without building the model. A
colour more or less, or in another order, needs the whole build.

| File | What is in it |
|---|---|
| `build.py` | the command: builds, or draws parts while they are being made |
| `rig.py` | the skeleton's joints, binding things to it, test poses |
| `kit.py` | the workbench: making, shaping, painting, finishing |
| `palette.py` | every colour, by name |
| `places.py` | where gear hangs on each pack |
| `look.py` | the pictures `--look` draws |
| `parts/*.py` | the parts themselves |

## Looking at a part

```
build.py --list                    the names of the parts
build.py --look helmet_light --zoom head --views front,three,right,back --out /tmp/helmet.png
build.py --look jacket_shell,harness_shell --pose highstep
build.py --look axe_60 --zoom prop --views right,front,top
build.py --look pack_standard,axe_60@axe --zoom pack --views back,right
build.py --look @standard --pose stride --fine
```

`--look` draws parts instead of building the model, into `--out` or the folder for
temporary files, and says what is wrong with them.

`--views`: front, three, right, behind, back, backleft, left, threeleft, top, under.
`--zoom`: all, torso, head, chest, hips, legs, feet, hand, pack for things in their
place on the body; small (25 cm), prop (90 cm), long (2 m) for things modelled at
the origin. `--pose`: rest, stand, stride, highstep, sit, reach. `--size`: pixels
across each view. `--fine`: smoother edges, four times slower. `--body` shows the
mannequin as well.

## Adding a part

A part is a function with `@kit.part` in one of `parts/*.py`: `kit.py`'s header says
how that works, and `parts/clothes_shell.py` is the pattern for clothes (its tools for
sleeves, seams and zips are there for the others). Once it is modelled the game still
has to be told when to show it. The kinds of one piece of gear are told apart by their
weight, so every table in `climber_outfit.gd` goes from the lightest to the heaviest,
and its last row has no limit (`INF`).

Another axe, say `axe_80`:

1. `axe_80` in `parts/hardware.py`, with `prop=True`; look at it on every pack, as in
   `--look pack_light,axe_80@axe --zoom pack --views back,right`
2. its row in `AXES` in `climber_outfit.gd`
3. its length in `AXE_LENGTHS` in `climber_props.gd`: the hand and the spike go by it
4. the variant, with its weight, in `src/data/gear_database.gd`

Another set of clothes, say `storm`:

1. `jacket_storm` and `trousers_storm` in a file of their own in `parts/`
2. `storm` in `LAYERS` in `kit.py`: everything worn over clothes is made for it too
3. how far down the sleeve the watch sits, in `WATCH_AT` in `parts/on_the_body.py`
4. its row in `CLOTHES` in `climber_outfit.gd`, and an entry in `COLOURS` (empty for
   the palette's own) and in `WATCH_COVERED_BY` there
5. the variant, with its weight, in `src/data/gear_database.gd`

Gloves, helmets, crampons and ropes go like the axe, without the third step. Then
build all of it, import, and run `tests/test_climber.gd`: it dresses the climber in
every variant there is and names the parts that are missing.

## Rules a part keeps

* **Axes**: metres; the climber stands on z = 0, faces **+y**, right hand at +x.
  Joints are in `rig.py`. The rest pose has the arms 45 degrees out.
* **Closed shapes**, or sheets given a thickness (`kit.thicken`). Every face painted.
  Every edge that is meant to be crisp gets a small bevel or sits above the
  part's crease angle.
* **Budget**: triangles, given with `@part`. `finish()` complains when it is broken.
* **Fit**: parts are worn over each other. From the inside out: body, trousers and
  boots, jacket (hem at z 0.80 over the trousers), harness, pack straps. Belts sit
  where every jacket is drawn in: the harness at z 0.985-1.045, the pack's belt
  above it at 1.06-1.11. What goes over clothes is made with `over=True` and wrapped
  round `worn`, so it fits all three layers. Gloves end at the wrist and cover the
  end of the sleeve (sleeves end where t = 2.03 of `clothes_shell.sleeve`, trousers at
  z 0.20); boots reach up into the trouser legs to z 0.30.
* **Binding**: cloth with `rig.bind_like_body` (give it the bones it may follow),
  hard things with `rig.bind_rigid` to one bone, anything on a pack to `Pack`.
* **Colours** by name from `palette.py`. Real-world colours, not black: under snow
  light, below about `1c1d21` everything is a hole.
* **Seen from 5 metres** most of the time, from behind and to the side, about 300
  pixels tall, in hard sun and in flat light. The outline and the big colour fields
  come first; then the details someone would look for up close (buckles, zips,
  laces); nothing smaller than about 4 mm is worth a triangle.

## The parts

Worn (bound to the skeleton):

| Part | Budget | |
|---|---|---|
| `head` | 2600 | face, ears, neck, a little hair showing under the hat |
| `hat`, `helmet_light`, `helmet_hard` | 700, 1700, 1900 | exactly one is worn. Helmets carry a head torch |
| `goggles_on`, `goggles_up`, `glasses` | 900, 900, 500 | over the eyes; pushed up on a helmet; glacier glasses |
| `buff` | 700 | tube scarf, from the collar to under the chin |
| `jacket_light`, `_shell`, `_down` | 4200, 4200, 5000 | soft shell; hard shell with its hood down; big down parka |
| `trousers_light`, `_shell`, `_down` | 2600, 2600, 3000 | |
| `hands` | 1600 | bare, both |
| `gloves_light`, `gloves_insulated`, `mittens` | 1800, 2000, 1400 | both |
| `boots`, `boots_ski` | 3000, 3000 | mountain boots with a gaiter; touring ski boots |
| `crampons_light`, `_hybrid`, `_steel` | 2000, 2600, 3000 | on either boot: the soles have the same outline |
| `pack_light`, `_standard`, `_airbag` | 2200, 3500, 3700 | 20, 38 and 45 litres; the back panel's shape is the same |
| `airbag_balloon` | 1400 | out of the airbag pack, blown up |

Worn over the clothes (`over=True`, so three of each):

| Part | Budget | |
|---|---|---|
| `straps` | 1600 | the pack's shoulder straps, chest strap and belt |
| `harness` | 1800 | belt, leg loops, belay loop, gear loops |
| `rack` | 2600 | on the harness: carabiners, slings, belay device |
| `anchor_kit` | 2600 | on the harness: ice screws, pitons or cams, a cord |
| `transceiver` | 500 | avalanche beacon in its chest harness |
| `altimeter` | 320 | watch, over the left sleeve's cuff |
| `compass` | 320 | on a cord at the chest |
| `map_pocket` | 240 | folded map sticking out of the right thigh pocket |
| `airbag_handle` | 260 | on the left shoulder strap |

Props (`prop=True`, modelled at the origin as used standing up: the origin where
they are usually gripped, shaft down along -z, business end toward +y):

| Part | Budget | Origin | |
|---|---|---|---|
| `axe_50`, `axe_60`, `axe_70` | 900 | middle of the head, on the shaft's axis | pick to +y, spike 0.50/0.60/0.70 m below |
| `ski` | 1200 | on the top sheet under the ankle | 1.75 m, tip to +y, with binding; the base at z -0.025. Used for both feet |
| `board` | 1200 | on the top sheet, midway between the bindings | 1.60 m, nose to +y; bindings turned across it at y +-0.26 |
| `pole` | 500 | middle of the grip | 1.20 m to the tip |
| `pole_short` | 400 | middle of the grip | the same pole collapsed to 0.60 m, for the pack |
| `map` | 400 | middle of the near edge | 0.60 x 0.42 m, unfolded with its creases, printed side up, far edge to +y |
| `shovel` | 700 | middle of the T-grip | 0.95 m, blade to +y |
| `shovel_stowed` | 600 | middle of the blade | blade and shaft side by side, for the outside of a pack |
| `probe` | 300 | 1.1 m above the tip | 2.4 m |
| `crampons_stowed` | 1500 | middle | a pair strapped sole to sole |
| `rope_coil_short`, `rope_coil_long` | 2200, 2800 | middle | a mountaineer's coil: a rope of up to 50 m, and one of 60 m or more |
| `rope_hank` | 700 | middle, where a fist closes round it | a handful of loops, hanging |
| `bivy_roll` | 900 | middle | mat with the sack rolled in it, along x, 0.46 m |
| `guidebook` | 160 | middle | a small book, 12 x 18 cm |
