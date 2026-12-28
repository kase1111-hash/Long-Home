class_name ScatterRings
extends Node3D
## Draws what TerrainScatter has placed: the full meshes round the camera, cheap
## stand-ins beyond, cheaper ones still in the distance, and the small things not
## at all from further away.
##
## Each mesh variant has a few MultiMeshInstance3D nodes, one per ring round the
## camera (_rings_for). What a chunk holds of it stands in one buffer, sorted by
## tiles of 16 m, so what lies in a ring is a handful of slices, put together
## afresh when the camera has moved a few metres (_fill). That takes in what the
## ring comes to until the next time; the shader leaves out what is nearer or
## further than the ring's own edges (view_from, drawn_from, drawn_to), so that
## every object is drawn exactly once, and lets things shrink away where they are
## no longer seen.
##
## Trees and big blocks are known for the whole mountain (add_known), and so is
## the forest in the distance: it stands still in blocks as deep as BAND, each
## with its own bounds, so that the engine passes over what is behind the camera or
## out of sight. All else comes and goes with its chunk (add_chunk, drop_chunk).
##
## Why rings that follow the camera and not a MultiMeshInstance3D per map tile
## and mesh with a visibility range: tiles small enough to change meshes at the
## right distance make several hundred draw calls in a view down the mountain,
## which is what a browser is slowest at; the rings make the same few dozen
## everywhere, for some triangles behind the camera.
##
## Trees sway with the wind. Any mesh can be swapped for an authored one in the
## override folder (ScatterMeshes.load_override).

# =============================================================================
# CONSTANTS
# =============================================================================

## Tiles to a side of a chunk, and in all
const TILES := 4
const TILE_COUNT := TILES * TILES

## The rings follow the camera in two companies, the near ones and those that
## reach further than WIDE (metres). For each: how far the camera moves before they
## follow, a few of them in every frame, and how much further it may be by when
## the last of them has. So much further than its edges a ring takes things in.
## After a longer jump (a cut to another camera) they follow at once
const WIDE := 100.0
const FOLLOW: Array[float] = [4.0, 20.0]
const LAG: Array[float] = [4.0, 8.0]
## Time for filling them in one frame while that is enough (microseconds)
const FILL_USEC := 400

## The forest in the distance: so many chunks deep is a block of it
const BAND := 8

## For each PictureQuality.Detail, in metres: out to where the full mesh of a tree
## and a boulder is drawn, from where on the cheapest one will do, where trees and
## blocks are gone, how far off the other things can be seen, and out to where
## trees throw shadows, which is a little less than the sun's shadow map reaches
## (EnvironmentVisuals.SHADOWS)
const REACH := {
	PictureQuality.Detail.LOW: {
		"trees": 36.0, "trees_distant": 110.0, "gone": 600.0, "boulders": 32.0, "boulders_distant": 130.0, "boulders_small": 57.0,
		"snags_near": 30.0, "snags": 180.0, "shrubs_near": 20.0, "shrubs": 70.0, "logs": 60.0, "rocks": 32.0, "tufts": 22.0, "shade": 60.0,
	},
	PictureQuality.Detail.MEDIUM: {
		"trees": 52.0, "trees_distant": 150.0, "gone": 750.0, "boulders": 40.0, "boulders_distant": 160.0, "boulders_small": 75.0,
		"snags_near": 42.0, "snags": 240.0, "shrubs_near": 30.0, "shrubs": 92.0, "logs": 90.0, "rocks": 46.0, "tufts": 30.0, "shade": 90.0,
	},
	PictureQuality.Detail.HIGH: {
		"trees": 70.0, "trees_distant": 200.0, "gone": 900.0, "boulders": 50.0, "boulders_distant": 190.0, "boulders_small": 96.0,
		"snags_near": 58.0, "snags": 300.0, "shrubs_near": 42.0, "shrubs": 115.0, "logs": 120.0, "rocks": 62.0, "tufts": 40.0, "shade": 150.0,
	},
}
## With Forward+ the sun's shadow map ends at 420 m, whatever the detail
const SHADE_FORWARD := 260.0
## In the distance a thing is gone at so many times its size: a few pixels
const GONE_PER_METRE := 200.0

## What a ring draws: the full mesh, the cheap one, the cheap one in the shadow
## map only, the cheapest in the distance, or that one round the camera
enum Look { NEAR, FAR, SHADOW, DISTANT, MIDDLE }
const LOOK_NAMES := { Look.NEAR: "near", Look.FAR: "far", Look.SHADOW: "shadow", Look.DISTANT: "distant", Look.MIDDLE: "middle" }

## How a ring holds what it draws: what lies round the camera now, or all that is
## known of the mountain, in one piece or in blocks (BAND)
enum Hold { ROUND, WHOLE, BANDS }

## Blocks smaller than this (metres) can no longer be seen where the distance
## begins ("boulders_small" against "boulders_distant" above): they are drawn with
## the detail of their chunk
const LEAST_DISTANT := 2.3
## A block that only the detail of its chunk knows is drawn so much narrower than
## it is: nobody sees it, but the shader can tell by it which of two rings the block
## is in (shown() in scatter_rock.gdshader)
const PASSING := 0.998
## Such a block is a few pixels wide where one of 1 m is gone ("boulders_small"):
## from there on it is drawn as one of the cheapest (Look.MIDDLE), and those smaller
## than this (metres), half of them all, are not even handed over
const SMALL_BLOCK := 1.0

## In the distance all trees are drawn as one of three (by variant, a
## ScatterMeshes.Conifer), and boulders as a bare or as a snowy block
const DISTANT_CONIFERS: Array[int] = [
	ScatterMeshes.Conifer.SPRUCE, ScatterMeshes.Conifer.SPRUCE, ScatterMeshes.Conifer.PINE,
	ScatterMeshes.Conifer.LADEN, ScatterMeshes.Conifer.PINE, ScatterMeshes.Conifer.SPRUCE,
]
const DISTANT_BOULDERS: Array[int] = [0, 0, 0, 0, 4, 4, 4, 4, 4]

## A camera this close to the climber (metres) follows them: trees between the
## two make way (scatter_foliage.gdshader). The line ends at their chest
const FOLLOWS_WITHIN := 14.0
const CHEST := 1.1

## The shadow of a tree is thrown by its cheap mesh, drawn in by this much, so
## that it lies inside the tree and does not darken its sunny side
const SHADOW_SHRINK := Vector3(0.8, 0.96, 0.8)

## ScatterMeshes style of each boulder and stone variant: those for bare ground
## first (TerrainScatter.BARE_VARIANTS), then those for snow, which lie capped
const BOULDER_STYLES: Array[int] = [
	ScatterMeshes.Boulder.BLOCK, ScatterMeshes.Boulder.SLAB, ScatterMeshes.Boulder.ROUNDED, ScatterMeshes.Boulder.FIN,
	ScatterMeshes.Boulder.BLOCK, ScatterMeshes.Boulder.SPLIT, ScatterMeshes.Boulder.STACKED, ScatterMeshes.Boulder.WEDGE, ScatterMeshes.Boulder.OUTCROP,
]



# =============================================================================
# DATA
# =============================================================================

## What one chunk holds of a mesh variant: the placement of every instance, 12
## floats each, and which is the first of each tile (and at the end how many
## there are). Small blocks (SMALL_BLOCK) come after all others, tile by tile again
class Part:
	var transforms: PackedFloat32Array = PackedFloat32Array()
	## Where each of them stands
	var places: PackedVector3Array = PackedVector3Array()
	var firsts: PackedInt32Array = PackedInt32Array()


## One ring round the camera in which a mesh is drawn
class Ring:
	var look: int = ScatterRings.Look.NEAR
	var hold: int = ScatterRings.Hold.ROUND
	## Which block of the distant forest it is (BANDS), from the north on
	var band: int = 0
	var instance: MultiMeshInstance3D = null
	var mesh: Mesh = null
	var shadow: int = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	## Our own shader, which leaves out what lies outside the ring (null: an
	## authored mesh with a material of its own; its ring is as exact as the tiles)
	var material: ShaderMaterial = null
	var inner: float = 0.0
	var outer: float = INF
	## Out to where blocks are in it that only the detail of their chunk knows
	var passing_outer: float = INF
	## Which of the two companies it follows the camera with (WIDE)
	var company: int = 0
	var is_waiting: bool = false


## Every object of one mesh variant, chunk by chunk (counted from the
## north-western one), and its rings
class DrawSet:
	var kind: int = 0
	var variant: int = 0
	## Whether its near mesh comes from the override folder
	var authored: bool = false
	## What is known of the whole mountain, and what came with a chunk's detail
	var known: Dictionary = {}
	var near: Dictionary = {}
	var rings: Array[Ring] = []
	## The sets whose things its last ring draws, for all of them (DISTANT_*), and
	## the number of the set that draws its own there
	var stands_for: Array[int] = []
	var in_distance: int = 0


# =============================================================================
# STATE
# =============================================================================

## What is drawn: one set per mesh variant
var draw_sets: Array[DrawSet] = []
## Vector2i(kind, variant) -> its number in draw_sets
var _set_numbers: Dictionary = {}

var _ground: ScatterGround = null
var _everywhere: AABB = AABB()
## Chunk -> its lowest and its highest ground (asked for so far)
var _ranges: Dictionary = {}

var _palette: MountainPalette = null
var _snow: float = 0.5
var _seed: int = 0
var _override_directory: String = ""
## Vector3i(kind, variant, look) -> Mesh, and which of them were authored
var _meshes: Dictionary = {}
var _authored: Dictionary = {}
## Vector2i(kind, variant) -> AABB (see _box_of)
var _boxes: Dictionary = {}
## Vector2i(kind, variant) -> Array[PackedVector3Array] (see solids_of)
var _solids: Dictionary = {}
## Meshes still to be made (Vector3i as above)
var _to_make: Array[Vector3i] = []

## Vector2i(kind, look) -> the material of that ring, for all variants
var _materials: Dictionary = {}

## Out to where what is drawn (one of REACH)
var _reach: Dictionary = REACH[PictureQuality.Detail.HIGH]

## The points the two companies of rings are drawn round
var _focuses: Array[Vector3] = [Vector3.INF, Vector3.INF]
## Where the shader measures from
var _eye: Vector3 = Vector3.INF
## Rings to be filled, for each company: number of the set * 64 + number of the
## ring
var _waiting: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
## Ring's edges and company -> the tiles in it: chunk, first tile, past-the-last
## tile, whether all that stands there is taken, ...
var _tile_lists: Dictionary = {}


# =============================================================================
# LIFECYCLE
# =============================================================================

func _ready() -> void:
	# After the cameras have moved, also while a paused game's camera moves
	process_priority = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group(PictureQuality.GROUP)


func _process(_delta: float) -> void:
	if draw_sets.is_empty():
		return
	var camera := get_viewport().get_camera_3d()
	if camera != null:
		follow(camera.global_position)


## The camera is here now: draw what it needs, a little in every frame
func follow(eye: Vector3) -> void:
	_make_way(eye)
	if not _eye.is_finite():
		focus_on(eye)
		return
	var moved := eye.distance_to(_eye)
	_measure_from(eye)
	var until := Time.get_ticks_usec() + FILL_USEC
	for company in range(2):
		var away := eye.distance_to(_focuses[company])
		if away > FOLLOW[company] + LAG[company]:
			_set_focus(company, eye)
			_fill_waiting(company, _waiting[company].size(), 0)
			continue
		if _waiting[company].is_empty() and away > FOLLOW[company]:
			_set_focus(company, eye)
			away = 0.0
		if _waiting[company].is_empty():
			continue
		# As many as it takes to be done with them all before the camera is where
		# they no longer reach, and as many more as there is time for
		var left := FOLLOW[company] + LAG[company] - away
		_fill_waiting(company, ceili(float(_waiting[company].size()) * minf(moved / left, 1.0)), until)


## Fill at least so many of the rings that wait, and more of them until this time
func _fill_waiting(company: int, least: int, until: int) -> void:
	while not _waiting[company].is_empty() and (least > 0 or Time.get_ticks_usec() < until):
		var last := _waiting[company].size() - 1
		var number := _waiting[company][last]
		_waiting[company].resize(last)
		_fill(draw_sets[number / 64], draw_sets[number / 64].rings[number % 64])
		least -= 1


## How much the picture may cost (PictureQuality.Detail): how far off what is drawn
func set_picture_detail(level: int) -> void:
	_reach = REACH.get(level, REACH[PictureQuality.Detail.HIGH])
	for draw_set in draw_sets:
		for spec in _rings_for(draw_set.kind, draw_set.authored):
			for ring in draw_set.rings:
				if ring.look != spec["look"]:
					continue
				_set_edges(ring, spec)
				if ring.hold == Hold.BANDS:
					_see_no_further(ring.instance)
	if _eye.is_finite():
		focus_on(_eye)


## Tell the trees where the climber is whom a camera at eye follows
func _make_way(eye: Vector3) -> void:
	var climber := ServiceLocator.get_service("PlayerController") as Node3D
	var between := Vector4.ZERO
	if climber != null and climber.is_inside_tree():
		var chest := DrawnMotion.transform_of(climber).origin + Vector3.UP * CHEST
		between = Vector4(chest.x, chest.y, chest.z, 1.0 if eye.distance_to(chest) < FOLLOWS_WITHIN else 0.0)
	# (what is further away than the camera is from the climber is in nobody's way)
	for key: Vector2i in _materials:
		if key.y == Look.NEAR and _is_foliage(key.x):
			(_materials[key] as ShaderMaterial).set_shader_parameter("climber", between)


## How hard the trees sway (0-1) and which way (unit, xz)
func set_wind(strength: float, direction: Vector2) -> void:
	for key: Vector2i in _materials:
		if _is_foliage(key.x):
			(_materials[key] as ShaderMaterial).set_shader_parameter("wind_strength", strength)
			(_materials[key] as ShaderMaterial).set_shader_parameter("wind_direction", direction)


# =============================================================================
# MESHES
# =============================================================================

## What a mountain's meshes are made of (before anything is asked of them)
func prepare(palette: MountainPalette, snow: float, seed_value: int, override_directory: String) -> void:
	_palette = palette
	_snow = snow
	_seed = seed_value
	_override_directory = override_directory
	_reach = REACH.get(PictureQuality.detail, REACH[PictureQuality.Detail.HIGH])
	_make_materials()
	_to_make.clear()
	for kind: int in TerrainScatter.Kind.values():
		for variant in range(int(TerrainScatter.VARIANTS[kind])):
			for spec in _rings_for(kind, false):
				if spec["look"] in [Look.DISTANT, Look.MIDDLE] and _distant_variant(kind, variant) != variant:
					continue
				_to_make.append(Vector3i(kind, variant, spec["look"]))
			if kind in [TerrainScatter.Kind.BOULDER, TerrainScatter.Kind.SERAC]:
				_to_make.append(Vector3i(kind, variant, -1))
	_to_make.reverse()


## Make the meshes, and the hulls of the blocks, until this time
## (Time.get_ticks_usec). True when all are there: nothing has to be made at first
## sight of it.
func make_meshes(until: int) -> bool:
	while not _to_make.is_empty():
		var key: Vector3i = _to_make.pop_back()
		if key.z < 0:
			solids_of(key.x, key.y)
		else:
			_mesh_for(key.x, key.y, key.z)
			half_width(key.x, key.y)
		if Time.get_ticks_usec() >= until:
			break
	return _to_make.is_empty()


## Half the width of a kind's full mesh, for an object of size 1. (Stones and
## tufts are made about 1 across)
func half_width(kind: int, variant: int) -> float:
	if kind == TerrainScatter.Kind.ROCK or kind == TerrainScatter.Kind.TUFT:
		return 0.5
	var box := _box_of(kind, variant)
	return clampf(0.5 * maxf(box.size.x, box.size.z), 0.05, 1.0)


## How high a kind's full mesh stands above its base, for an object of size 1
func height_of(kind: int, variant: int) -> float:
	return clampf(_box_of(kind, variant).end.y, 0.1, 1.2)


func _box_of(kind: int, variant: int) -> AABB:
	var key := Vector2i(kind, variant)
	if not _boxes.has(key):
		_boxes[key] = _own_mesh(kind, variant, Look.NEAR).get_aabb()
	return _boxes[key]


## The solids a boulder or a sérac is put together from, for an object of size 1:
## the corners of each (ScatterMeshes.solids_of). Those of the cheap mesh will do:
## it lacks the small breaks, a hand deep on most blocks, which would cost the
## physics twice as much
func solids_of(kind: int, variant: int) -> Array[PackedVector3Array]:
	var key := Vector2i(kind, variant)
	if not _solids.has(key):
		_solids[key] = ScatterMeshes.solids_of(_own_mesh(kind, variant, Look.FAR))
	return _solids[key]


## The mesh made here, also where an authored one is drawn: the same things stand
## in the same places whatever they are drawn with
func _own_mesh(kind: int, variant: int, look: Look) -> Mesh:
	var mesh := _mesh_for(kind, variant, look)
	return _build_mesh(kind, variant, look) if _authored.has(Vector3i(kind, variant, look)) else mesh


## A kind's mesh for one look, for an object of size 1. An authored mesh from the
## override folder takes the place of the near one, <kind>_far_<variant> that of
## the far one; without a far one it is drawn there too. The forest in the distance
## and its shadows are always those made here.
func _mesh_for(kind: int, variant: int, look: Look) -> Mesh:
	if look == Look.MIDDLE:
		look = Look.DISTANT
	var key := Vector3i(kind, variant, look)
	if _meshes.has(key):
		return _meshes[key]
	var kind_name: String = TerrainScatter.KIND_NAMES[kind]
	# What an object's size measures (TerrainScatter.ScatterObject.size)
	var across := kind in [TerrainScatter.Kind.BOULDER, TerrainScatter.Kind.ROCK, TerrainScatter.Kind.LOG, TerrainScatter.Kind.TUFT]
	var found := {}
	if look == Look.FAR:
		found = ScatterMeshes.load_override(_override_directory, kind_name + "_far", variant, across)
	if found.is_empty() and (look == Look.NEAR or look == Look.FAR):
		found = ScatterMeshes.load_override(_override_directory, kind_name, variant, across)
	if not found.is_empty():
		_authored[key] = true
		_meshes[key] = _fitted(found["mesh"], found["fit"])
	elif look == Look.SHADOW:
		# It is the shadow of the tree made here, whatever stands in for it far off
		_meshes[key] = _changed(_own_mesh(kind, variant, Look.FAR), Transform3D(Basis.from_scale(SHADOW_SHRINK), Vector3.ZERO))
	else:
		_meshes[key] = _build_mesh(kind, variant, look)
	return _meshes[key]


func _build_mesh(kind: int, variant: int, look: Look) -> Mesh:
	var mesh_seed := _seed + kind * 1009 + variant * 97
	var detail: int = {Look.FAR: 0, Look.DISTANT: -1}.get(look, 1)
	# On snow boulders and stones are capped with it
	var capped := variant >= int(TerrainScatter.BARE_VARIANTS.get(kind, 0))
	var stone_snow := maxf(_snow, 0.6) if capped else _snow * 0.2
	match kind:
		TerrainScatter.Kind.CONIFER:
			return ScatterMeshes.build_conifer(mesh_seed, variant, _snow, detail)
		TerrainScatter.Kind.SNAG:
			return ScatterMeshes.build_snag(mesh_seed, detail)
		TerrainScatter.Kind.SHRUB:
			return ScatterMeshes.build_shrub(mesh_seed, variant, _snow, detail)
		TerrainScatter.Kind.BOULDER:
			return ScatterMeshes.build_boulder(mesh_seed, BOULDER_STYLES[variant], stone_snow, detail, _palette)
		TerrainScatter.Kind.ROCK:
			return ScatterMeshes.build_rock(mesh_seed, variant, stone_snow, _palette)
		TerrainScatter.Kind.LOG:
			return ScatterMeshes.build_log(mesh_seed, _snow)
		TerrainScatter.Kind.TUFT:
			return ScatterMeshes.build_tuft(mesh_seed, variant, _snow * 0.3)
	return ScatterMeshes.build_serac(mesh_seed, variant)


## An authored mesh brought to the size of ours, with the materials it came with
func _fitted(mesh: Mesh, fit: Transform3D) -> Mesh:
	return mesh if fit == Transform3D.IDENTITY else _changed(mesh, fit)


## A copy of a mesh, every corner of it moved
func _changed(mesh: Mesh, by: Transform3D) -> Mesh:
	var copy := ArrayMesh.new()
	for s in range(mesh.get_surface_count()):
		var arrays := mesh.surface_get_arrays(s)
		arrays[Mesh.ARRAY_VERTEX] = by * (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array)
		copy.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		copy.surface_set_material(s, mesh.surface_get_material(s))
	return copy


# =============================================================================
# LOOKS
# =============================================================================

static func _is_foliage(kind: int) -> bool:
	return kind not in [TerrainScatter.Kind.BOULDER, TerrainScatter.Kind.ROCK, TerrainScatter.Kind.SERAC]


## One material for each ring of a kind: they differ in the edges the shader
## keeps to
func _make_materials() -> void:
	_materials.clear()
	var foliage := ScatterMeshes.foliage_material()
	var rock := ScatterMeshes.rock_material(_palette, _snow)
	var ice := ScatterMeshes.ice_material()
	for kind: int in TerrainScatter.Kind.values():
		var usual: ShaderMaterial = foliage if _is_foliage(kind) else (ice if kind == TerrainScatter.Kind.SERAC else rock)
		for spec in _rings_for(kind, false):
			_materials[Vector2i(kind, spec["look"])] = usual.duplicate()


## Where a ring begins and ends, for itself and for its shader. (An authored mesh
## has none that could leave out some of its blocks: it keeps them all)
func _set_edges(ring: Ring, spec: Dictionary) -> void:
	ring.inner = spec["from"]
	ring.outer = spec["to"]
	ring.passing_outer = spec["passing_to"] if ring.material != null else ring.outer
	ring.company = 1 if ring.outer >= WIDE else 0
	if ring.material == null:
		return
	ring.material.set_shader_parameter("passing_to", minf(ring.passing_outer, 1.0e6))
	ring.material.set_shader_parameter("drawn_from", ring.inner)
	ring.material.set_shader_parameter("drawn_to", minf(ring.outer, 1.0e6))
	ring.material.set_shader_parameter("gone_at", spec["gone"])
	ring.material.set_shader_parameter("gone_per_metre", spec["gone_per_metre"])


## The shader measures from here on
func _measure_from(eye: Vector3) -> void:
	if eye == _eye:
		return
	_eye = eye
	for key: Vector2i in _materials:
		(_materials[key] as ShaderMaterial).set_shader_parameter("view_from", eye)


## One of everything that is drawn sooner or later on this mountain, for
## BrowserHost.rehearse: the first ice, the first tree or the first block would
## stop a browser for as long as it takes to link its shader
func get_drawn_later() -> Array[GeometryInstance3D]:
	var all: Array[GeometryInstance3D] = []
	var seen := {}
	for kind: int in TerrainScatter.Kind.values():
		if kind == TerrainScatter.Kind.SERAC and (_ground == null or _ground.glacier == null):
			continue
		for spec in _rings_for(kind, false):
			var mesh := _mesh_for(kind, 0, spec["look"])
			var is_authored: bool = _authored.has(Vector3i(kind, 0, spec["look"]))
			var material: Material = mesh.surface_get_material(0) if is_authored else _materials[Vector2i(kind, spec["look"])]
			# (What shares a shader and throws its shadow alike is drawn by one program)
			var program := [(material as ShaderMaterial).shader if material is ShaderMaterial else material, spec["shadow"]]
			if material == null or seen.has(program):
				continue
			seen[program] = true
			var one := MultiMeshInstance3D.new()
			one.multimesh = MultiMesh.new()
			one.multimesh.transform_format = MultiMesh.TRANSFORM_3D
			one.multimesh.mesh = mesh
			one.material_override = null if is_authored else material
			one.cast_shadow = spec["shadow"]
			all.append(one)
	return all


# =============================================================================
# SETS AND RINGS
# =============================================================================

## Rings of a kind, from the camera outwards: which look, from where to where
## (metres), whether it throws a shadow, how it is held, and where its things are
## gone, whatever their size and for each metre of it
func _rings_for(kind: int, authored: bool) -> Array[Dictionary]:
	var shade: float = _reach["shade"]
	if EnvironmentVisuals.detect_rendering_method() == "forward_plus":
		shade = SHADE_FORWARD
	var off := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var on := GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var only := GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	var gone: float = _reach["gone"]
	match kind:
		TerrainScatter.Kind.CONIFER:
			var trees: float = _reach["trees"]
			var distant: float = _reach["trees_distant"]
			return [
				_ring(Look.NEAR, 0.0, trees, on if authored else off),
				_ring(Look.FAR, trees, distant, off),
				_ring(Look.DISTANT, distant, INF, off, Hold.BANDS, gone, GONE_PER_METRE),
				_ring(Look.SHADOW, 0.0, 0.0 if authored else shade, only),
			]
		TerrainScatter.Kind.BOULDER:
			var boulders: float = _reach["boulders"]
			var distant: float = _reach["boulders_distant"]
			var small: float = _reach["boulders_small"]
			var far := _ring(Look.FAR, boulders, distant, off, Hold.ROUND, distant * 1.2, small)
			far["passing_to"] = small * SMALL_BLOCK
			return [
				_ring(Look.NEAR, 0.0, boulders, on, Hold.ROUND, distant, small),
				far,
				_ring(Look.MIDDLE, small * SMALL_BLOCK, distant, off, Hold.ROUND, distant, small),
				_ring(Look.DISTANT, distant, INF, off, Hold.WHOLE, gone, GONE_PER_METRE),
			]
		# Of these there are so few that a second ring costs more than it saves
		TerrainScatter.Kind.SERAC:
			return [_ring(Look.NEAR, 0.0, INF, on, Hold.WHOLE, gone, GONE_PER_METRE)]
		TerrainScatter.Kind.SNAG:
			return [_ring(Look.NEAR, 0.0, _reach["snags_near"], on), _ring(Look.FAR, _reach["snags_near"], _reach["snags"], on, Hold.ROUND, _reach["snags"])]
		TerrainScatter.Kind.SHRUB:
			return [_ring(Look.NEAR, 0.0, _reach["shrubs_near"], on), _ring(Look.FAR, _reach["shrubs_near"], _reach["shrubs"], on, Hold.ROUND, _reach["shrubs"])]
		TerrainScatter.Kind.LOG:
			return [_ring(Look.NEAR, 0.0, _reach["logs"], on, Hold.ROUND, _reach["logs"])]
		TerrainScatter.Kind.ROCK:
			return [_ring(Look.NEAR, 0.0, _reach["rocks"], off, Hold.ROUND, _reach["rocks"])]
	return [_ring(Look.NEAR, 0.0, _reach["tufts"], off, Hold.ROUND, _reach["tufts"])]


static func _ring(look: Look, from: float, to: float, shadow: int, hold: Hold = Hold.ROUND, gone: float = 1.0e6, gone_per_metre: float = 1.0e6) -> Dictionary:
	return {"look": look, "from": from, "to": to, "passing_to": to, "shadow": shadow, "hold": hold, "gone": gone, "gone_per_metre": gone_per_metre}


## The mountain whose things are drawn from now on
func begin(ground: ScatterGround) -> void:
	_ground = ground
	var size := ground.grid.extent()
	_everywhere = AABB(
		Vector3(ground.origin.x, ground.grid.lowest, ground.origin.y),
		Vector3(size.x, ground.grid.highest - ground.grid.lowest, size.y)).grow(20.0)


## The set for a mesh variant, made when the first of it is placed
func set_number(kind: int, variant: int) -> int:
	var key := Vector2i(kind, variant)
	if _set_numbers.has(key):
		return _set_numbers[key]
	var draw_set := DrawSet.new()
	draw_set.kind = kind
	draw_set.variant = variant
	_mesh_for(kind, variant, Look.NEAR)
	draw_set.authored = _authored.has(Vector3i(kind, variant, Look.NEAR))
	var far_variant := _distant_variant(kind, variant)
	for spec in _rings_for(kind, draw_set.authored):
		if spec["look"] in [Look.DISTANT, Look.MIDDLE] and far_variant != variant:
			continue
		for band in range(ceili(float(_ground.grid.squares.y) / float(BAND)) if spec["hold"] == Hold.BANDS else 1):
			draw_set.rings.append(_new_ring(draw_set, spec, band))
	var number := draw_sets.size()
	_set_numbers[key] = number
	draw_sets.append(draw_set)
	draw_set.in_distance = number if far_variant == variant else set_number(kind, far_variant)
	draw_sets[draw_set.in_distance].stands_for.append(number)
	return number


## Which variant a thing is drawn as in the distance
static func _distant_variant(kind: int, variant: int) -> int:
	match kind:
		TerrainScatter.Kind.CONIFER:
			return DISTANT_CONIFERS[variant]
		TerrainScatter.Kind.BOULDER:
			return DISTANT_BOULDERS[variant]
	return variant


func _new_ring(draw_set: DrawSet, spec: Dictionary, band: int) -> Ring:
	var ring := Ring.new()
	ring.look = spec["look"]
	ring.hold = spec["hold"]
	ring.band = band
	ring.shadow = spec["shadow"]
	ring.mesh = _mesh_for(draw_set.kind, draw_set.variant, ring.look)
	if not _authored.has(Vector3i(draw_set.kind, draw_set.variant, ring.look)):
		ring.material = _materials[Vector2i(draw_set.kind, ring.look)]
	_set_edges(ring, spec)
	var instance := MultiMeshInstance3D.new()
	instance.name = "%s_%d_%s" % [TerrainScatter.KIND_NAMES[draw_set.kind], draw_set.variant, LOOK_NAMES[ring.look]]
	if ring.hold == Hold.BANDS:
		instance.name += "_%d" % band
	instance.multimesh = MultiMesh.new()
	instance.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	instance.multimesh.mesh = ring.mesh
	instance.cast_shadow = ring.shadow as GeometryInstance3D.ShadowCastingSetting
	# (a ring lies round the camera, and is always in view)
	instance.custom_aabb = _everywhere
	instance.material_override = ring.material
	instance.visible = false
	ring.instance = instance
	add_child(instance)
	return ring


## What a chunk holds of what is known of the whole mountain: its trees, from one
## to before the other, and its big blocks
func add_known(square: Vector2i, forest: ScatterForest, from: int, to: int, blocks: Array) -> void:
	var by_set := {}
	for tree in range(from, to):
		_sort_in(by_set, set_number(forest.kind_of(tree), forest.variant_of(tree)), square, forest.places[tree], tree)
	for number: int in by_set:
		var order: PackedInt32Array = by_set[number]
		order.sort()
		var part := _new_part(order)
		for n in range(order.size()):
			var tree := order[n] & 0xFFFFFF
			_write(part.transforms, n * 12, forest.basis_of(tree), forest.sizes[tree], forest.places[tree])
			part.places[n] = forest.places[tree]
			forest.draw_places[tree] = n
		draw_sets[number].known[square] = part
	_add_objects(square, blocks.filter(is_drawn_afar), true)


## Is this one of the blocks that are drawn wherever they stand on the mountain?
static func is_drawn_afar(block: TerrainScatter.ScatterObject) -> bool:
	return block.size >= LEAST_DISTANT or block.kind == TerrainScatter.Kind.SERAC


## What came with a chunk's detail, all of it of one kind
func add_chunk(square: Vector2i, objects: Array) -> void:
	for number: int in _add_objects(square, objects, false):
		_touch(number, square, false)


func drop_chunk(square: Vector2i) -> void:
	for number in range(draw_sets.size()):
		if draw_sets[number].near.erase(square):
			_touch(number, square, false)


## Returns the sets that got something
func _add_objects(square: Vector2i, objects: Array, is_known: bool) -> Array:
	var by_set := {}
	for index in range(objects.size()):
		var obj: TerrainScatter.ScatterObject = objects[index]
		_sort_in(by_set, set_number(obj.kind, obj.variant), square, obj.position, index, obj.kind == TerrainScatter.Kind.BOULDER and obj.size < SMALL_BLOCK)
	for number: int in by_set:
		var order: PackedInt32Array = by_set[number]
		order.sort()
		var part := _new_part(order)
		for n in range(order.size()):
			var obj: TerrainScatter.ScatterObject = objects[order[n] & 0xFFFFFF]
			var basis := obj.basis
			if not is_known and obj.kind == TerrainScatter.Kind.BOULDER:
				basis.x *= PASSING
			_write(part.transforms, n * 12, basis, obj.size, obj.position)
			part.places[n] = obj.position
			obj.draw_place = Vector2i(number, n)
		(draw_sets[number].known if is_known else draw_sets[number].near)[square] = part
	return by_set.keys()


## Enter something in the list of its set: the tile it lies in, then its number
func _sort_in(by_set: Dictionary, number: int, square: Vector2i, position: Vector3, index: int, is_small: bool = false) -> void:
	var side := _ground.cell * float(_ground.grid.chunk_resolution)
	var x := clampi(int(((position.x - _ground.origin.x) / side - float(square.x)) * float(TILES)), 0, TILES - 1)
	var z := clampi(int(((position.z - _ground.origin.y) / side - float(square.y)) * float(TILES)), 0, TILES - 1)
	var list: PackedInt32Array = by_set.get(number, PackedInt32Array())
	list.append((z * TILES + x + (TILE_COUNT if is_small else 0)) << 24 | index)
	by_set[number] = list


## Room for the things in a list, which is sorted by tile
func _new_part(order: PackedInt32Array) -> Part:
	var part := Part.new()
	part.transforms.resize(order.size() * 12)
	part.places.resize(order.size())
	part.firsts.resize(TILE_COUNT * 2 + 1)
	for tile in range(TILE_COUNT * 2 + 1):
		part.firsts[tile] = order.bsearch(tile << 24)
	return part


## One instance of a MultiMesh buffer: the rows of its matrix
static func _write(buffer: PackedFloat32Array, at: int, basis: Basis, size: float, position: Vector3) -> void:
	var x := basis.x * size
	var y := basis.y * size
	var z := basis.z * size
	buffer[at] = x.x
	buffer[at + 1] = y.x
	buffer[at + 2] = z.x
	buffer[at + 3] = position.x
	buffer[at + 4] = x.y
	buffer[at + 5] = y.y
	buffer[at + 6] = z.y
	buffer[at + 7] = position.y
	buffer[at + 8] = x.z
	buffer[at + 9] = y.z
	buffer[at + 10] = z.z
	buffer[at + 11] = position.z


## Something is drawn so much higher or lower from now on (a few frames later).
## place: number of the set, number in it (draw_place)
func move(square: Vector2i, place: Vector2i, is_known: bool, by: float) -> void:
	var draw_set := draw_sets[place.x]
	var part: Part = (draw_set.known if is_known else draw_set.near).get(square)
	if part != null:
		part.transforms[place.y * 12 + 7] += by
		part.places[place.y].y += by


## A chunk's part of a set is not what it was: fill the rings that show it anew.
## is_known: also what is known of the whole mountain has changed
func _touch(number: int, square: Vector2i, is_known: bool) -> void:
	if not _eye.is_finite():
		return
	var draw_set := draw_sets[number]
	for r in range(draw_set.rings.size()):
		if draw_set.rings[r].hold == Hold.ROUND and _is_in_reach(square, draw_set.rings[r]):
			_let_wait(number, r)
	var distant := draw_sets[draw_set.in_distance]
	for r in range(distant.rings.size()):
		var ring := distant.rings[r]
		if (ring.look == Look.MIDDLE and _is_in_reach(square, ring)
				or is_known and (ring.hold == Hold.WHOLE or ring.hold == Hold.BANDS and ring.band == square.y / BAND)):
			_let_wait(draw_set.in_distance, r)


func _let_wait(number: int, r: int) -> void:
	var ring := draw_sets[number].rings[r]
	if not ring.is_waiting:
		ring.is_waiting = true
		_waiting[ring.company].append(number * 64 + r)


## The same for whoever has moved something
func touch(places: Dictionary) -> void:
	for place: Vector3i in places:
		_touch(place.x, Vector2i(place.y, place.z), true)


# =============================================================================
# FOLLOWING THE CAMERA
# =============================================================================

## Draw the rings round this point (a camera's position) at once
func focus_on(point: Vector3) -> void:
	_measure_from(point)
	for company in range(2):
		_set_focus(company, point)
		_fill_waiting(company, _waiting[company].size(), 0)


func _set_focus(company: int, point: Vector3) -> void:
	_focuses[company] = point
	for key: Vector4 in _tile_lists.keys():
		if int(key.z) == company:
			_tile_lists.erase(key)
	for number in range(draw_sets.size()):
		var rings := draw_sets[number].rings
		for r in range(rings.size()):
			if rings[r].hold == Hold.ROUND and rings[r].company == company:
				_let_wait(number, r)


## Hand a ring the instances that lie in it now
func _fill(draw_set: DrawSet, ring: Ring) -> void:
	ring.is_waiting = false
	var drawn := _gather(draw_set, ring)
	ring.instance.visible = not drawn.is_empty()
	if ring.instance.multimesh.instance_count != drawn.size() / 12:
		ring.instance.multimesh.instance_count = drawn.size() / 12
	if not drawn.is_empty():
		ring.instance.multimesh.buffer = drawn


## The placements of what lies in a ring
func _gather(draw_set: DrawSet, ring: Ring) -> PackedFloat32Array:
	if ring.hold == Hold.BANDS:
		return _gather_band(draw_set, ring)
	var drawn := PackedFloat32Array()
	if ring.hold == Hold.WHOLE:
		for number in draw_set.stands_for:
			for part: Part in draw_sets[number].known.values():
				drawn.append_array(part.transforms)
		return drawn
	if ring.look == Look.MIDDLE:
		for number in draw_set.stands_for:
			if not _authored.has(Vector3i(draw_sets[number].kind, draw_sets[number].variant, Look.FAR)):
				_take(drawn, draw_sets[number].near, ring, ring.outer, false)
		return drawn
	if not draw_set.known.is_empty():
		_take(drawn, draw_set.known, ring, ring.outer, true)
	if not draw_set.near.is_empty():
		_take(drawn, draw_set.near, ring, ring.passing_outer, true)
	return drawn


## Add what stands in a ring out to an edge, with the small blocks among it or
## without. Of tiles that an edge goes through, full meshes are picked one by one:
## a third of them would lie outside. For cheap ones that would cost more than it
## saves
func _take(drawn: PackedFloat32Array, parts: Dictionary, ring: Ring, edge: float, with_small: bool) -> void:
	var tiles := _tiles_in(ring, edge)
	var middle := _focuses[ring.company]
	var inner := pow(maxf(ring.inner - _slack_of(ring), 0.0), 2.0)
	var outer := pow(edge + _slack_of(ring), 2.0)
	for n in range(0, tiles.size(), 5):
		var part: Part = parts.get(Vector2i(tiles[n], tiles[n + 1]))
		if part == null:
			continue
		var is_whole := tiles[n + 4] == 1
		if is_whole and with_small and tiles[n + 2] == 0 and tiles[n + 3] == TILE_COUNT:
			drawn.append_array(part.transforms)
			continue
		for of_small in range(2 if with_small else 1):
			var from := part.firsts[of_small * TILE_COUNT + tiles[n + 2]]
			var to := part.firsts[of_small * TILE_COUNT + tiles[n + 3]]
			if not is_whole:
				# An edge goes through these tiles: only what is within it, up to the
				# first that is not, and on from there
				var places := part.places
				for i in range(from, to):
					var away := middle.distance_squared_to(places[i])
					if away < outer and away >= inner:
						continue
					if i > from:
						drawn.append_array(part.transforms.slice(from * 12, i * 12))
					from = i + 1
			if to > from:
				drawn.append_array(part.transforms.slice(from * 12, to * 12))


## One block of the forest in the distance, and how far it reaches
func _gather_band(draw_set: DrawSet, ring: Ring) -> PackedFloat32Array:
	var drawn := PackedFloat32Array()
	var low := INF
	var high := -INF
	var from := Vector2i(_ground.grid.squares.x, 0)
	for z in range(ring.band * BAND, mini((ring.band + 1) * BAND, _ground.grid.squares.y)):
		for x in range(_ground.grid.squares.x):
			var before := drawn.size()
			for number in draw_set.stands_for:
				var part: Part = draw_sets[number].known.get(Vector2i(x, z))
				if part != null:
					drawn.append_array(part.transforms)
			if drawn.size() == before:
				continue
			var heights := _range_of(Vector2i(x, z))
			low = minf(low, heights.x)
			high = maxf(high, heights.y)
			from = Vector2i(mini(from.x, x), maxi(from.y, x))
	if drawn.is_empty():
		return drawn
	var side := _ground.cell * float(_ground.grid.chunk_resolution)
	var corner := Vector3(_ground.origin.x + float(from.x) * side, low, _ground.origin.y + float(ring.band * BAND) * side)
	ring.instance.custom_aabb = AABB(corner, Vector3(float(from.y + 1 - from.x) * side, high - low + 16.0, float(BAND) * side)).grow(2.0)
	_see_no_further(ring.instance)
	return drawn


## A block of the forest is passed over where all its trees are gone
func _see_no_further(instance: MultiMeshInstance3D) -> void:
	instance.visibility_range_end = float(_reach["gone"]) + instance.custom_aabb.size.length() * 0.5


## Lowest and highest ground of a chunk
func _range_of(square: Vector2i) -> Vector2:
	if _ranges.has(square):
		return _ranges[square]
	var area := _ground.square_rect(square)
	var from := _ground.node_of(area.position + Vector2.ONE)
	var side := maxi(roundi(area.size.x / _ground.node_step), 1)
	var low := INF
	var high := -INF
	for z in range(side):
		for height in _ground.node_heights.slice(from + z * _ground.nodes.x, from + z * _ground.nodes.x + side):
			low = minf(low, height)
			high = maxf(high, height)
	_ranges[square] = Vector2(low - 8.0, high + 8.0)
	return _ranges[square]


## How far from the camera a box over some ground begins and ends (metres)
func _span_of(middle: Vector3, low: Vector2, high: Vector2, heights: Vector2) -> Vector2:
	var x := maxf(maxf(low.x - middle.x, middle.x - high.x), 0.0)
	var y := maxf(maxf(heights.x - middle.y, middle.y - heights.y), 0.0)
	var z := maxf(maxf(low.y - middle.z, middle.z - high.y), 0.0)
	var far_x := maxf(absf(low.x - middle.x), absf(high.x - middle.x))
	var far_y := maxf(absf(heights.x - middle.y), absf(heights.y - middle.y))
	var far_z := maxf(absf(low.y - middle.z), absf(high.y - middle.z))
	return Vector2(sqrt(x * x + y * y + z * z), sqrt(far_x * far_x + far_y * far_y + far_z * far_z))


func _slack_of(ring: Ring) -> float:
	return FOLLOW[ring.company] + LAG[ring.company]


func _is_in_reach(square: Vector2i, ring: Ring) -> bool:
	var area := _ground.square_rect(square)
	var middle := _focuses[ring.company]
	return _span_of(middle, area.position, area.end, _range_of(square)).x <= ring.outer + _slack_of(ring)


## Along one axis: how near and how far each of so many strips of ground comes to
## the camera, in squares of metres, the first of them beginning so far from it.
## to_middle: to the middle of the strip, both
static func _spans_along(begin: float, width: float, count: int, to_middle: bool = false) -> PackedFloat32Array:
	var spans := PackedFloat32Array()
	spans.resize(count * 2)
	for n in range(count):
		var low := begin + width * float(n)
		var high := low + width
		if to_middle:
			low = (low + high) * 0.5
			high = low
		var near := maxf(maxf(low, -high), 0.0)
		var far := maxf(absf(low), absf(high))
		spans[n * 2] = near * near
		spans[n * 2 + 1] = far * far
	return spans


## The tiles a ring takes in out to an edge, as runs: chunk x, chunk z, first tile,
## past-the-last tile, and 0 if an edge goes through them and what stands there is
## to be picked one by one (_take), else 1. With our own shader those that can hold
## anything between its edges; for an authored mesh those whose middle lies there
func _tiles_in(ring: Ring, edge: float) -> PackedInt32Array:
	var is_exact := ring.material == null
	var is_picked := ring.look == Look.NEAR and not is_exact
	var key := Vector4(ring.inner - (0.5 if is_exact else 0.0), edge, ring.company, 1.0 if is_picked else 0.0)
	if _tile_lists.has(key):
		return _tile_lists[key]
	var runs := PackedInt32Array()
	_tile_lists[key] = runs
	if edge <= ring.inner:
		return runs
	var middle := _focuses[ring.company]
	var slack := 0.0 if is_exact else _slack_of(ring)
	var inner := maxf(ring.inner - slack, 0.0)
	var outer := edge + slack
	var side := _ground.cell * float(_ground.grid.chunk_resolution)
	var at := (Vector2(middle.x, middle.z) - _ground.origin) / side
	var reach := outer / side
	var first := Vector2i(maxi(floori(at.x - reach), 0), maxi(floori(at.y - reach), 0))
	var count := Vector2i(mini(floori(at.x + reach), _ground.grid.squares.x - 1), mini(floori(at.y + reach), _ground.grid.squares.y - 1)) - first + Vector2i.ONE
	if count.x <= 0 or count.y <= 0:
		return runs
	# How near and how far it is along x and along z, for the chunks and for the
	# tiles in them: every one is then a sum or two
	var corner := _ground.origin + Vector2(first) * side - Vector2(middle.x, middle.z)
	var chunks_x := _spans_along(corner.x, side, count.x)
	var chunks_z := _spans_along(corner.y, side, count.y)
	var tiles_x := _spans_along(corner.x, side / float(TILES), count.x * TILES, is_exact)
	var tiles_z := _spans_along(corner.y, side / float(TILES), count.y * TILES, is_exact)
	inner *= inner
	outer *= outer
	for z in range(count.y):
		for x in range(count.x):
			var square := first + Vector2i(x, z)
			var heights := _range_of(square)
			var below := middle.y - heights.x
			var above := heights.y - middle.y
			var near_y := 0.0 if is_exact else maxf(maxf(-below, -above), 0.0)
			var far_y := 0.0 if is_exact else maxf(absf(below), absf(above))
			near_y *= near_y
			far_y *= far_y
			var near := chunks_x[x * 2] + chunks_z[z * 2] + near_y
			var far := chunks_x[x * 2 + 1] + chunks_z[z * 2 + 1] + far_y
			if near >= outer or far < inner:
				continue
			if far < outer and near >= inner:
				runs.append_array(PackedInt32Array([square.x, square.y, 0, TILE_COUNT, 1]))
				continue
			var from := 0
			var was := -1
			for n in range(TILE_COUNT):
				var on_x := (x * TILES + n % TILES) * 2
				var on_z := (z * TILES + n / TILES) * 2
				near = tiles_x[on_x] + tiles_z[on_z] + near_y
				far = tiles_x[on_x + 1] + tiles_z[on_z + 1] + far_y
				# (-1: outside, 0: an edge goes through it, 1: inside)
				var how := -1
				if near < outer and far >= inner:
					how = 1 if not is_picked or far < outer and near >= inner else 0
				if how == was:
					continue
				if was >= 0:
					runs.append_array(PackedInt32Array([square.x, square.y, from, n, was]))
				from = n
				was = how
			if was >= 0:
				runs.append_array(PackedInt32Array([square.x, square.y, from, TILE_COUNT, was]))
	_tile_lists[key] = runs
	return runs


## Fill what is known of the whole mountain (once it is all there)
func show_known() -> void:
	for draw_set in draw_sets:
		for ring in draw_set.rings:
			if ring.hold != Hold.ROUND:
				_fill(draw_set, ring)
