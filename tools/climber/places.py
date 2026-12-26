"""Where the things that are not being used hang on each pack.

pack -> place -> (where, turned): metres and degrees about x, y, z, in the
climber's rest pose and Blender's axes (see rig.py), applied to the prop as it
is modelled. Everything here moves with the pack's own bone. build.py writes the
table into src/entities/player/climber/climber_places.gd for the game, and
draws it: build.py --look pack_standard,axe_60@axe

The axe hangs head down in its loop on the left, the shovel beside it; the rope
lies over the top with its lobes down the sides, the crampons behind it; the mat
under the bottom; skis lean together along the sides with a pole behind each.
The board covers the back, over axe and shovel.
"""

PLACES = {
    "pack_light": {
        "axe": ((-0.080, -0.352, 1.040), (180, 8, 90)),
        "ski_left": ((-0.214, -0.240, 1.125), (84, 0, -90)),
        "ski_right": ((0.214, -0.240, 1.125), (84, 0, 90)),
        "board": ((0.0, -0.390, 1.240), (90, 0, 0)),
        "pole_left": ((-0.170, -0.330, 1.450), (0, 6, 0)),
        "pole_right": ((0.170, -0.330, 1.450), (0, -6, 0)),
        "crampons": ((0.022, -0.382, 1.235), (9, 0, 180)),
        "bivy": ((0.0, -0.250, 0.960), (0, 0, 0)),
        "shovel": ((0.020, -0.368, 1.230), (-8, 0, 0)),
        "guidebook": ((0.131, -0.228, 1.185), (-6, 0, -90)),
        "rope": ((0.0, -0.226, 1.518), (0, 0, 0)),
    },
    "pack_standard": {
        "axe": ((-0.104, -0.410, 1.005), (180, -3, 90)),
        "ski_left": ((-0.233, -0.335, 1.125), (84, 0, -90)),
        "ski_right": ((0.233, -0.335, 1.125), (84, 0, 90)),
        "board": ((0.0, -0.500, 1.240), (90, 0, 0)),
        "pole_left": ((-0.190, -0.420, 1.470), (0, 6, 0)),
        "pole_right": ((0.190, -0.420, 1.470), (0, -6, 0)),
        "crampons": ((-0.010, -0.358, 1.592), (90, -10, 90)),
        "bivy": ((0.0, -0.285, 0.912), (0, 0, 0)),
        "shovel": ((0.026, -0.424, 1.205), (0, 0, 0)),
        "guidebook": ((0.158, -0.242, 1.160), (-6, 0, -90)),
        "rope": ((0.0, -0.230, 1.558), (0, 0, 0)),
    },
    "pack_airbag": {
        "axe": ((-0.114, -0.414, 1.000), (180, -2.5, 90)),
        "ski_left": ((-0.238, -0.335, 1.125), (84, 0, -90)),
        "ski_right": ((0.238, -0.335, 1.125), (84, 0, 90)),
        "board": ((0.0, -0.523, 1.240), (90, 0, 0)),
        "pole_left": ((-0.195, -0.420, 1.470), (0, 6, 0)),
        "pole_right": ((0.195, -0.420, 1.470), (0, -6, 0)),
        "crampons": ((-0.010, -0.362, 1.612), (90, -14, 90)),
        "bivy": ((0.0, -0.285, 0.908), (0, 0, 0)),
        "shovel": ((0.025, -0.447, 1.215), (0, 0, 0)),
        "guidebook": ((0.166, -0.244, 1.160), (-6, 0, -90)),
        "rope": ((0.0, -0.236, 1.594), (0, 0, 0)),
    },
}
