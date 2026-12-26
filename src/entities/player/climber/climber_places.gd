class_name ClimberPlaces
extends RefCounted
## Where the things that are not being used hang on each pack.
##
## Written by tools/climber/build.py from tools/climber/places.py: change them
## there. In the model's space at rest; they move with the pack.

## pack -> place -> where a prop goes
const PLACES := {
	&"pack_light": {
		&"axe": Transform3D(Vector3(7.4763e-08, -0.13917, -0.99027), Vector3(7.6916e-08, -0.99027, 0.13917), Vector3(-1, -8.6572e-08, -6.3331e-08), Vector3(-0.08, 1.04, 0.352)),
		&"ski_left": Transform3D(Vector3(-4.3711e-08, 0, 1), Vector3(-0.99452, 0.10453, -4.3472e-08), Vector3(-0.10453, -0.99452, -4.5691e-09), Vector3(-0.214, 1.125, 0.24)),
		&"ski_right": Transform3D(Vector3(7.5498e-08, 0, -1), Vector3(0.99452, 0.10453, 7.5084e-08), Vector3(0.10453, -0.99452, 7.8917e-09), Vector3(0.214, 1.125, 0.24)),
		&"board": Transform3D(Vector3(1, 0, 0), Vector3(0, 7.5498e-08, 1), Vector3(0, -1, 7.5498e-08), Vector3(0, 1.24, 0.39)),
		&"pole_left": Transform3D(Vector3(0.99452, -0.10453, 0), Vector3(0.10453, 0.99452, 0), Vector3(0, 0, 1), Vector3(-0.17, 1.45, 0.33)),
		&"pole_right": Transform3D(Vector3(0.99452, 0.10453, 0), Vector3(-0.10453, 0.99452, 0), Vector3(0, 0, 1), Vector3(0.17, 1.45, 0.33)),
		&"crampons": Transform3D(Vector3(-1, 0, -8.7423e-08), Vector3(1.3676e-08, 0.98769, -0.15643), Vector3(8.6346e-08, -0.15643, -0.98769), Vector3(0.022, 1.235, 0.382)),
		&"bivy": Transform3D(Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1), Vector3(0, 0.96, 0.25)),
		&"shovel": Transform3D(Vector3(1, 0, 0), Vector3(0, 0.99027, -0.13917), Vector3(0, 0.13917, 0.99027), Vector3(0.02, 1.23, 0.368)),
		&"guidebook": Transform3D(Vector3(-4.3711e-08, 0, 1), Vector3(0.10453, 0.99452, 4.5691e-09), Vector3(-0.99452, 0.10453, -4.3472e-08), Vector3(0.131, 1.185, 0.228)),
		&"rope": Transform3D(Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1), Vector3(0, 1.518, 0.226)),
	},
	&"pack_standard": {
		&"axe": Transform3D(Vector3(7.5394e-08, 0.052336, -0.99863), Vector3(9.1374e-08, -0.99863, -0.052336), Vector3(-1, -8.7303e-08, -8.0073e-08), Vector3(-0.104, 1.005, 0.41)),
		&"ski_left": Transform3D(Vector3(-4.3711e-08, 0, 1), Vector3(-0.99452, 0.10453, -4.3472e-08), Vector3(-0.10453, -0.99452, -4.5691e-09), Vector3(-0.233, 1.125, 0.335)),
		&"ski_right": Transform3D(Vector3(7.5498e-08, 0, -1), Vector3(0.99452, 0.10453, 7.5084e-08), Vector3(0.10453, -0.99452, 7.8917e-09), Vector3(0.233, 1.125, 0.335)),
		&"board": Transform3D(Vector3(1, 0, 0), Vector3(0, 7.5498e-08, 1), Vector3(0, -1, 7.5498e-08), Vector3(0, 1.24, 0.5)),
		&"pole_left": Transform3D(Vector3(0.99452, -0.10453, 0), Vector3(0.10453, 0.99452, 0), Vector3(0, 0, 1), Vector3(-0.19, 1.47, 0.42)),
		&"pole_right": Transform3D(Vector3(0.99452, 0.10453, 0), Vector3(-0.10453, 0.99452, 0), Vector3(0, 0, 1), Vector3(0.19, 1.47, 0.42)),
		&"crampons": Transform3D(Vector3(7.4351e-08, 0.17365, -0.98481), Vector3(1, 7.4351e-08, 8.8608e-08), Vector3(8.8608e-08, -0.98481, -0.17365), Vector3(-0.01, 1.592, 0.358)),
		&"bivy": Transform3D(Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1), Vector3(0, 0.912, 0.285)),
		&"shovel": Transform3D(Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1), Vector3(0.026, 1.205, 0.424)),
		&"guidebook": Transform3D(Vector3(-4.3711e-08, 0, 1), Vector3(0.10453, 0.99452, 4.5691e-09), Vector3(-0.99452, 0.10453, -4.3472e-08), Vector3(0.158, 1.16, 0.242)),
		&"rope": Transform3D(Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1), Vector3(0, 1.558, 0.23)),
	},
	&"pack_airbag": {
		&"axe": Transform3D(Vector3(7.5426e-08, 0.043619, -0.99905), Vector3(9.0716e-08, -0.99905, -0.043619), Vector3(-1, -8.734e-08, -7.9311e-08), Vector3(-0.114, 1, 0.414)),
		&"ski_left": Transform3D(Vector3(-4.3711e-08, 0, 1), Vector3(-0.99452, 0.10453, -4.3472e-08), Vector3(-0.10453, -0.99452, -4.5691e-09), Vector3(-0.238, 1.125, 0.335)),
		&"ski_right": Transform3D(Vector3(7.5498e-08, 0, -1), Vector3(0.99452, 0.10453, 7.5084e-08), Vector3(0.10453, -0.99452, 7.8917e-09), Vector3(0.238, 1.125, 0.335)),
		&"board": Transform3D(Vector3(1, 0, 0), Vector3(0, 7.5498e-08, 1), Vector3(0, -1, 7.5498e-08), Vector3(0, 1.24, 0.523)),
		&"pole_left": Transform3D(Vector3(0.99452, -0.10453, 0), Vector3(0.10453, 0.99452, 0), Vector3(0, 0, 1), Vector3(-0.195, 1.47, 0.42)),
		&"pole_right": Transform3D(Vector3(0.99452, 0.10453, 0), Vector3(-0.10453, 0.99452, 0), Vector3(0, 0, 1), Vector3(0.195, 1.47, 0.42)),
		&"crampons": Transform3D(Vector3(7.3255e-08, 0.24192, -0.9703), Vector3(1, 7.3255e-08, 9.3763e-08), Vector3(9.3763e-08, -0.9703, -0.24192), Vector3(-0.01, 1.612, 0.362)),
		&"bivy": Transform3D(Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1), Vector3(0, 0.908, 0.285)),
		&"shovel": Transform3D(Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1), Vector3(0.025, 1.215, 0.447)),
		&"guidebook": Transform3D(Vector3(-4.3711e-08, 0, 1), Vector3(0.10453, 0.99452, 4.5691e-09), Vector3(-0.99452, 0.10453, -4.3472e-08), Vector3(0.166, 1.16, 0.244)),
		&"rope": Transform3D(Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1), Vector3(0, 1.594, 0.236)),
	},
}

## Every place there is on any pack
const SPOTS: Array[StringName] = [&"axe", &"bivy", &"board", &"crampons", &"guidebook", &"pole_left", &"pole_right", &"rope", &"shovel", &"ski_left", &"ski_right"]


## Where a prop goes on a pack (in the model's space, at rest)
static func find(pack: StringName, spot: StringName) -> Transform3D:
	var places: Dictionary = PLACES.get(pack, {})
	return places.get(spot, Transform3D.IDENTITY)
