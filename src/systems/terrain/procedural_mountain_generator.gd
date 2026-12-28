class_name ProceduralMountainGenerator
extends RefCounted
## Builds a procedural mountain heightfield for mountains that ship without DEM data.
##
## The ground is a rectangle, the summit near one of its short sides and base camp
## near the other. Which side is up, and which way the mountain is mirrored, comes
## from the seed. Between them lies a chain of stretches (Stretch), each of which
## asks something else of the climber: a bowl with lips to jump, a couloir, a cliff
## band with one way through it, a glacier with its crevasses, gates between trees.
## What there is to it is data (MountainDatabase.MountainData.stretches).
##
## Playability guarantee: a line links summit and base camp (Result.corridor). It
## lies on snow all the way, is level across its core and never so steep that one
## has to climb down. Round every hard stretch the easiest other way is steeper
## than the way through it.
##
## The work is shared out: MountainPlan says what lies where, MountainFace lays
## the bare ground, MountainIce the glacier, MountainLandforms the ribs, crags,
## gullies and knolls, MountainOutcrops the rock, stones and drifts beside the
## line, MountainCover the snow and ice. They work in the mountain's own frame
## (summit up, camp down, MountainGround holds it); the last thing done is to turn
## the result to where it looks.
##
## begin() and then step() until it says so builds a mountain a few milliseconds
## at a time. The pieces are the same however long a step may take, and so is the
## mountain.


# =============================================================================
# RESULT
# =============================================================================

## Output of a generation pass: a grid of height samples plus what is known of its layout
class Result:
	## Samples along x and along z (chunks * chunk_resolution + 1 each)
	var grid_width: int = 0
	var grid_depth: int = 0
	## Samples per side, of a square mountain
	var grid_size: int:
		get:
			return grid_width
		set(side):
			grid_width = side
			grid_depth = side
	## Height samples, row-major (z * grid_width + x)
	var heights: PackedFloat32Array = PackedFloat32Array()
	## World xz of sample (0, 0)
	var world_min: Vector2 = Vector2.ZERO
	## Spacing between samples (metres)
	var cell_size: float = 2.0
	## Summit plateau centre (xz)
	var start_xz: Vector2 = Vector2.ZERO
	## Base camp plateau centre (xz)
	var goal_xz: Vector2 = Vector2.ZERO
	## Corridor polyline summit -> base camp (xz), ~1 m spacing
	var corridor: PackedVector2Array = PackedVector2Array()
	## Corridor arc length (metres)
	var corridor_length: float = 0.0
	## Summit elevation (metres)
	var summit_elevation: float = 0.0
	## Base camp elevation (metres)
	var base_elevation: float = 0.0
	## Achieved vertical drop summit -> base camp
	var drop: float = 0.0
	## Vertical drop requested from the mountain data
	var requested_drop: float = 0.0
	## Seed used for all noise
	var seed: int = 0
	## Number of cliffs laid across the face
	var cliff_band_count: int = 0
	## The glacier and its crevasses (null when the mountain has none)
	var glacier: GlacierField = null
	## Ribs, crags, gullies and knolls stamped onto the heights
	var landforms: Array[Landform] = []
	## Per height sample (empty without landforms): how bare the wind keeps the
	## ground (0 = snow lies, 1 = always clear rock), and how much of it is
	## loose stones off the rock above (0-1)
	var bareness: PackedFloat32Array = PackedFloat32Array()
	var rubble: PackedFloat32Array = PackedFloat32Array()
	## Per height sample (empty: the classifier's rules decide everywhere): what
	## the layout wants to lie there (Cover)
	var cover: PackedByteArray = PackedByteArray()
	## Per height sample: metres to the guaranteed line, up to LINE_DISTANCE_MAX
	var line_distance: PackedFloat32Array = PackedFloat32Array()
	## The stretches the descent is made of, from the summit down
	var stretches: Array[Stretch] = []
	## Elevation below which the snow gives way to rock and scree (NAN: the
	## lowest fifth of the mountain)
	var snow_line_elevation: float = NAN

	func sample(x: int, z: int) -> float:
		return heights[z * grid_width + x]


## What lies on the ground where the layout decides it (Result.cover)
enum Cover { BY_RULE, POWDER, ICE, FIRM_SNOW }

## Result.line_distance goes no further than this (metres)
const LINE_DISTANCE_MAX := 60.0

## What a part of the descent is
enum StretchKind { SUMMIT, RUN, BENCH, BOWL, COULOIR, BAND, SHELF, GLACIER, GATES, ICY_PITCH, FORK, RUN_OUT }


## One part of the descent, told apart from the next by what it asks of the climber
class Stretch:
	var kind: int = StretchKind.RUN
	## Where on the guaranteed line it begins and ends (index into Result.corridor)
	var from_index: int = 0
	var to_index: int = 0
	## The other way down it, where there is one (a fork's direct line, xz)
	var direct_line: PackedVector2Array = PackedVector2Array()
	## Gaps to be left between trees or boulders, set from side to side (xz), the
	## half width of each (metres), and whether trees or boulders make them
	var gates: PackedVector2Array = PackedVector2Array()
	var gate_half_width: float = 4.0
	var gates_of_trees: bool = true
	## Lips built up by the wind that throw a rider into the air (xz)
	var lips: PackedVector2Array = PackedVector2Array()
	## How densely trees and stones stand here (1 = as anywhere)
	var scatter_density: float = 1.0


enum LandformKind { RIB, CRAG, GULLY, KNOLL, OUTCROP }

## What an outcrop looks like
enum OutcropShape { SLAB, LEDGES, BAND, TOR, SPINE }


## One thing standing on (or cut into) the face
class Landform:
	var kind: int = LandformKind.RIB
	## An OutcropShape (outcrops only)
	var shape: int = 0
	## Middle of its footprint (world xz)
	var center: Vector2 = Vector2.ZERO
	## Unit direction it runs in: down the fall line, or with the wind (knolls)
	var along: Vector2 = Vector2.RIGHT
	## Half its extent along that direction and across it (metres)
	var half_length: float = 10.0
	var half_width: float = 5.0
	## Highest point above the ground it stands on (metres; a gully's depth is negative)
	var height: float = 3.0
	## How clear of snow the wind keeps its rock (0-1)
	var bare: float = 0.7
	## Seed of everything about its shape that is not listed above
	var variation: int = 0


## How densely trees and stones stand on the stretches where it is not as anywhere
const SCATTER_DENSITY := {
	StretchKind.BOWL: 0.35,
	StretchKind.COULOIR: 0.3,
	StretchKind.SHELF: 0.4,
	StretchKind.GLACIER: 0.25,
	StretchKind.GATES: 2.2,
	StretchKind.ICY_PITCH: 0.4,
	StretchKind.RUN_OUT: 0.8,
}


# =============================================================================
# STATE
# =============================================================================

## Build ribs, crags, gullies and knolls at all (tests compare with the bare face)
var with_landforms: bool = true
## Break up the snow between them: outcrops, clear patches, drifts
var with_near_ground: bool = true
## Which way the mountain looks: 1 = the summit lies towards +z instead of -z,
## 2 = left and right are swapped, 3 = both (-1: as the seed will have it)
var orientation: int = -1

## The mountain that is built; complete once step() has returned true
var result: Result = null

var _mountain: MountainDatabase.MountainData = null
var _plan: MountainPlan
var _ground: MountainGround
var _face: MountainFace
var _ice: MountainIce
var _landforms: MountainLandforms
var _outcrops: MountainOutcrops
var _cover: MountainCover
## What is still to be done: each pass does a piece of its work and says how much
## of it is done (0-1), and its share of the whole
var _passes: Array[Callable] = []
var _shares: PackedFloat32Array = PackedFloat32Array()
var _pass: int = 0
var _done: float = 0.0
## Microseconds that the passes have taken so far, for whoever measures them
var pass_times: PackedInt64Array = PackedInt64Array()


# =============================================================================
# PUBLIC API
# =============================================================================

## Generate a heightfield in one go. mountain may be null (defaults are used).
## world_chunks: how many chunks there are along x and along z. Their coordinates
## run from -world_chunks / 2 to world_chunks - world_chunks / 2 - 1.
func generate(
	mountain_id: String,
	mountain: MountainDatabase.MountainData,
	world_chunks: Vector2i,
	chunk_size: float,
	chunk_resolution: int
) -> Result:
	begin(mountain_id, mountain, world_chunks, chunk_size, chunk_resolution)
	while not step(1000.0):
		pass
	return result


## Set out to generate a heightfield (see generate); step() does the work
func begin(
	mountain_id: String,
	mountain: MountainDatabase.MountainData,
	world_chunks: Vector2i,
	chunk_size: float,
	chunk_resolution: int
) -> void:
	_mountain = mountain
	result = Result.new()
	result.seed = hash(mountain_id)
	result.cell_size = chunk_size / float(chunk_resolution)
	result.grid_width = world_chunks.x * chunk_resolution + 1
	result.grid_depth = world_chunks.y * chunk_resolution + 1
	result.world_min = -Vector2(world_chunks / 2) * chunk_size
	result.summit_elevation = mountain.summit_elevation if mountain != null else 3400.0
	result.requested_drop = mountain.get_built_descent() if mountain != null else 400.0
	_passes.clear()
	_shares.clear()
	pass_times.clear()
	_pass = 0
	_done = 0.0
	_plan = MountainPlan.new()
	_ground = MountainGround.new()
	_face = MountainFace.new()
	_ice = MountainIce.new()
	_landforms = MountainLandforms.new()
	_outcrops = MountainOutcrops.new()
	_cover = MountainCover.new()
	_add_pass(_lay_plan, 0.015)
	_add_pass(_face.brinks_step, 0.015)
	_add_pass(_face.noise_step, 0.03)
	_add_pass(_face.coarse_step, 0.16)
	_add_pass(_face.enlarge_step, 0.03)
	_add_pass(_face.cliffs_step, 0.02)
	_add_pass(_ice.ice_step, 0.01)
	_add_pass(_follow_line, 0.005)
	_add_pass(_face.distance_step, 0.075)
	_add_pass(_face.bench_step, 0.017)
	_add_pass(_face.direct_step, 0.002)
	_add_pass(_face.lips_step, 0.001)
	_add_pass(_ice.crevasses_step, 0.007)
	if with_landforms:
		_add_pass(_begin_landforms, 0.001)
		_add_pass(_landforms.keep_step, 0.035)
		_add_pass(_landforms.plan_step, 0.04)
		_add_pass(_landforms.stamp_step, 0.15)
		_add_pass(_landforms.faces_step, 0.085)
		if with_near_ground:
			_add_pass(_begin_outcrops, 0.001)
			_add_pass(_outcrops.dress_step, 0.13)
			_add_pass(_outcrops.gaps_step, 0.016)
			_add_pass(_outcrops.drifts_step, 0.055)
			_add_pass(_outcrops.dry_step, 0.008)
		_add_pass(_landforms.raise_step, 0.11)
	_add_pass(_begin_cover, 0.001)
	_add_pass(_cover.cover_step, 0.02)
	_add_pass(_finish, 0.003)


## Go on with the work for about so many milliseconds; true when it is done
func step(budget_ms: float) -> bool:
	var started := Time.get_ticks_usec()
	var until := started + int(budget_ms * 1000.0)
	while _pass < _passes.size():
		var share: float = _passes[_pass].call()
		var now := Time.get_ticks_usec()
		pass_times[_pass] += now - started
		started = now
		_done = 0.0 if share >= 1.0 else share
		if share >= 1.0:
			_pass += 1
		if now >= until:
			break
	return _pass >= _passes.size()


## How much of the work is done (0-1)
func get_progress() -> float:
	var all := 0.0
	var behind := 0.0
	for k in range(_shares.size()):
		all += _shares[k]
		if k < _pass:
			behind += _shares[k]
		elif k == _pass:
			behind += _shares[k] * _done
	return behind / all if all > 0.0 else 0.0


func _add_pass(work: Callable, share: float) -> void:
	_passes.append(work)
	_shares.append(share)
	pass_times.append(0)


# =============================================================================
# PASSES
# =============================================================================

## A mountain that says nothing about its way down
func _plain_descent() -> Array[Dictionary]:
	return [
		{"kind": StretchKind.SUMMIT, "length": 60.0, "grade": 20.0},
		{"kind": StretchKind.RUN, "length": 160.0, "grade": 23.0, "shift": 40.0},
		{"kind": StretchKind.BOWL, "length": 240.0, "grade": 26.0, "foot": 18.0, "shift": -30.0, "lips": 2},
		{"kind": StretchKind.RUN, "length": 200.0, "grade": 21.0, "shift": -30.0},
		{"kind": StretchKind.RUN_OUT, "length": 180.0, "grade": 18.0},
	]


func _lay_plan() -> float:
	var cell := result.cell_size
	var across := float(result.grid_width - 1) * cell
	var down := float(result.grid_depth - 1) * cell
	var recipe: Array[Dictionary] = _plain_descent()
	var difficulty := 2
	if _mountain != null:
		difficulty = _mountain.difficulty
		if not _mountain.stretches.is_empty():
			recipe = _mountain.stretches
	_plan.build(recipe, down - MountainPlan.BEHIND - MountainPlan.BEYOND, across, result.requested_drop, difficulty, result.seed)
	_ground.setup(_plan, result.grid_width, result.grid_depth, cell, result.seed)
	_ground.top = result.summit_elevation
	_ground.base = _ground.top - _plan.drop
	_ground.snow_line = _ground.base + (_mountain.snow_line if _mountain != null else 60.0)
	_face.setup(_ground, result.seed)
	_ice.setup(_ground, result.seed)
	return 1.0


func _follow_line() -> float:
	_face.follow_line()
	return 1.0


func _begin_landforms() -> float:
	_landforms.take_up(_ground, _ice, result.seed + 90173)
	_landforms.setup(
		clampf(_mountain.cliff_exposure, 0.0, 1.0) if _mountain != null else 0.4,
		_mountain.typical_temperature if _mountain != null else -12.0)
	return 1.0


func _begin_cover() -> float:
	_cover.take_up(_ground, _ice, result.seed + 60013)
	return 1.0


func _begin_outcrops() -> float:
	var turn := Turn.new()
	turn.of(self)
	_outcrops.take_up(_ground, _ice, result.seed + 51437)
	_outcrops.setup(_landforms.forms, _ground.snow_line, turn.direction(prevailing_wind(result.seed)))
	return 1.0


## Hand it all over, turned to where the mountain looks
func _finish() -> float:
	result.base_elevation = _ground.base
	result.drop = _plan.drop
	result.cliff_band_count = _plan.barriers.size()
	result.heights = _ground.heights
	result.line_distance = _ground.line_distance
	result.bareness = _ground.bareness
	result.rubble = _ground.rubble
	result.cover = _ground.cover
	var turn := Turn.new()
	turn.of(self)
	result.corridor = turn.points(_face.line.points)
	result.corridor_length = _length_of(result.corridor)
	result.start_xz = turn.point(_ground.summit)
	result.goal_xz = turn.point(_ground.camp)
	result.heights = turn.samples(result.heights)
	result.line_distance = turn.samples(result.line_distance)
	result.bareness = turn.samples(result.bareness)
	result.rubble = turn.samples(result.rubble)
	result.cover = turn.bytes(result.cover)
	result.glacier = _ice.hand_over(turn)
	result.snow_line_elevation = _ground.snow_line
	result.landforms = _landforms.forms
	for form in result.landforms:
		form.center = turn.point(form.center)
		form.along = turn.direction(form.along)
	for part in _plan.parts:
		result.stretches.append(_stretch_of(part, turn))
	return 1.0


func _stretch_of(part: MountainPlan.Part, turn: Turn) -> Stretch:
	var stretch := Stretch.new()
	stretch.kind = part.kind
	stretch.from_index = clampi(_face.line.at.bsearch(part.from), 0, _face.line.points.size() - 1)
	stretch.to_index = clampi(_face.line.at.bsearch(part.to), 0, _face.line.points.size() - 1)
	stretch.direct_line = turn.points(part.direct_line)
	for lip in part.lips:
		stretch.lips.append(turn.point(lip.at))
	if part.kind == StretchKind.GATES:
		for s in part.marks:
			stretch.gates.append(turn.point(_plan.line_point(s)))
		stretch.gate_half_width = float(part.recipe.get("gate", 4.0))
		stretch.gates_of_trees = bool(part.recipe.get("trees", true))
	stretch.scatter_density = float(SCATTER_DENSITY.get(part.kind, 1.0))
	return stretch


## Which way round a mountain is built (see orientation)
static func orientation_for(seed_value: int) -> int:
	return (absi(seed_value) / 1000) % 4


## The way the wind blows that shapes the snow of a mountain (xz, unit length).
## TerrainGenerator draws the ripples in the snow along the same one.
static func prevailing_wind(seed_value: int) -> Vector2:
	return Vector2.RIGHT.rotated(float(absi(seed_value) % 1000) / 1000.0 - 0.5)


static func _length_of(points: PackedVector2Array) -> float:
	var sum := 0.0
	for i in range(points.size() - 1):
		sum += points[i].distance_to(points[i + 1])
	return sum


## From the mountain's own frame to the world: the summit may lie towards +z, and
## left may be right
class Turn:
	var upside: bool = false
	var mirrored: bool = false
	var width: int = 0
	var depth: int = 0
	var corner: Vector2 = Vector2.ZERO
	var from: Vector2 = Vector2.ZERO
	var size: Vector2 = Vector2.ZERO

	func of(generator: ProceduralMountainGenerator) -> void:
		var result := generator.result
		var way := generator.orientation
		if way < 0:
			way = ProceduralMountainGenerator.orientation_for(result.seed)
		upside = way & 1 != 0
		mirrored = way & 2 != 0
		width = result.grid_width
		depth = result.grid_depth
		corner = result.world_min
		size = Vector2(width - 1, depth - 1) * result.cell_size
		from = Vector2(-0.5 * size.x, -MountainPlan.BEHIND)

	func point(p: Vector2) -> Vector2:
		var q := p - from
		return corner + Vector2(size.x - q.x if mirrored else q.x, size.y - q.y if upside else q.y)

	func direction(d: Vector2) -> Vector2:
		return Vector2(-d.x if mirrored else d.x, -d.y if upside else d.y)

	func points(list: PackedVector2Array) -> PackedVector2Array:
		var out := PackedVector2Array()
		out.resize(list.size())
		for i in range(list.size()):
			out[i] = point(list[i])
		return out

	## One value per sample, laid out the other way
	func samples(values: PackedFloat32Array) -> PackedFloat32Array:
		if values.is_empty() or not (upside or mirrored):
			return values
		return _turned(values.to_byte_array(), Image.FORMAT_RF).to_float32_array()

	func bytes(values: PackedByteArray) -> PackedByteArray:
		if values.is_empty() or not (upside or mirrored):
			return values
		return _turned(values, Image.FORMAT_R8)

	func _turned(data: PackedByteArray, format: int) -> PackedByteArray:
		var image := Image.create_from_data(width, depth, false, format, data)
		if upside:
			image.flip_y()
		if mirrored:
			image.flip_x()
		return image.get_data()
