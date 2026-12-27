class_name ProceduralMountainGenerator
extends RefCounted
## Builds a procedural mountain heightfield for mountains that ship without DEM data.
##
## Layout: the summit sits toward one side of a square world, base camp toward the
## opposite side (direction picked from the seed). Elevation falls from the summit to
## base camp along a designed profile with benches (< 25 deg), broad slideable snow
## slopes (30-35 deg), steeper downclimb faces (35-50 deg) and cliff bands (> 70 deg)
## whose count and coverage scale with the mountain's cliff exposure.
##
## Playability guarantee: a gently S-curving corridor links summit and base camp. Inside
## the corridor core the surface is the analytic profile only (no noise, no cliff step,
## flat across), and the profile is built so the corridor grade never exceeds
## MAX_CORRIDOR_GRADE. Cliff bands are crossed through ramps carved into the band.
## Both the summit and base camp are flattened plateaus.
##
## Glacier (mountains with glacier_extent > 0): a tongue of ice in the flank
## beside the corridor, outside its blend. Its surface is smooth (no noise),
## its profile the face's with the cliff bands turned into icefalls, lateral
## and terminal moraines line it, and its crevasses (GlacierField) are cut
## into the surface: open slots carved deep, snow bridges as a faint sag.
##
## Landforms: rock ribs and gullies running down the fall line, crags and tors,
## and rolls of wind-packed snow, laid out as an explicit list (Landform) with
## random numbers of their own and stamped onto the finished heights. They keep
## off the corridor, the ramps through the cliff bands, both plateaus and the
## glacier with its moraines, which stay exactly as they are without them; near
## the corridor their sides stay below cliff steepness.
## Faces too steep to hold snow are broken into buttresses and hollows as well.
## With them comes what the ground is made of: how bare the wind keeps it
## (Result.bareness) and where loose stones have gathered below the rock
## (Result.rubble).
##
## Close to the route, where the climber sees most of it, the snow between the
## landforms is broken up as well: outcrops (low rock, Landforms like the
## others), patches the wind has blown clear, which change what the ground is
## made of but not its height, and drifts lying across the prevailing wind.
## Each stretch gets as much as it lacks. The ice that gathers in the hollows
## there is broken up into sheets. The first few metres either side of the
## corridor's line keep their snow, and their height for a little further.

# =============================================================================
# CONSTANTS
# =============================================================================

## Half-width of the corridor core (metres): pure analytic surface
const CORE_HALF_WIDTH := 3.0
## Width of the blend from corridor core to wild terrain (metres)
const BLEND_WIDTH := 14.0
## Extra blend width around cliff-band ramps (banks are taller there)
const BAND_BLEND_EXTRA := 12.0
## Corridor distance at which noise reaches full amplitude
const NOISE_ENVELOPE_END := 45.0
## Flat plateau radius at summit / base camp, and the blend beyond it
const PLATEAU_RADIUS := 9.0
const PLATEAU_BLEND := 9.0
## tan(32 deg): hard cap on the corridor grade
const MAX_CORRIDOR_GRADE := 0.5095  # tan(27 deg): the safe line is a cautious walk
## tan(36 deg): cap on the face grade where the corridor runs diagonally
const MAX_FACE_GRADE := 0.7265
## Bench grade for the shelves that host cliff-band ramps: tan(9 deg)
const RAMP_SHELF_GRADE := 0.1584
## Grade behind the summit (tan 28 deg) and beyond base camp (tan 12 deg)
const BACK_GRADE := 0.5317
const RUNOUT_GRADE := 0.2126
## Horizontal width of a cliff band step (metres)
const BAND_STEP_WIDTH := 4.0
## Half-width of the profile grade smoothing (metres)
const GRADE_BLUR_RADIUS := 3

## Glacier: edge transition width, gap kept from the corridor centre line
## (beyond its blend), half-length of an icefall over a cliff band,
## moraine ridge height, and the sag over a snow bridge (metres)
const GLACIER_EDGE := 10.0
const GLACIER_CORRIDOR_GAP := 26.0
const ICEFALL_HALF := 22.0
const MORAINE_HEIGHT := 3.5
const BRIDGE_SAG := 0.45

## Landforms: the metres either side of the corridor's centre line that they
## leave alone, and the metres over which they then rise to their full height
const LANDFORM_ROUTE_CLEAR := 10.0
const LANDFORM_ROUTE_FADE := 7.0
## The same beside a ramp through a cliff band, whose banks are wider, and how
## far beyond the ramp's ends that holds (metres along the axis)
const LANDFORM_RAMP_CLEAR := 13.0
const LANDFORM_RAMP_FADE := 8.0
const LANDFORM_RAMP_END := 8
## Clear of the summit and of base camp (radius, and the blend beyond it)
const LANDFORM_SUMMIT_CLEAR := 20.0
const LANDFORM_CAMP_CLEAR := 26.0
const LANDFORM_PLATEAU_FADE := 10.0
## The straight way down from the summit to base camp stays open too, wherever
## the corridor swings further from it than the first of these: no rock closer
## to it than the second (metres). It is the line of the direct route.
const LANDFORM_DIRECT_FROM := 22.0
const LANDFORM_DIRECT_CLEAR := 7.0
## Clear of the ice: moraines reach this far from its edge (metres)
const LANDFORM_ICE_CLEAR := 12.0
const LANDFORM_ICE_FADE := 5.0
## Closer to the corridor than this, a landform's sides are held to a step of
## LANDFORM_MAX_STEP metres from one sample to the next (60 deg along the
## grid, 68 deg across its diagonal): steep rock, but no cliff
const LANDFORM_GENTLE_DISTANCE := 50.0
const LANDFORM_MAX_STEP := 3.4
## Out to the first distance from the corridor's centre line nothing changes the
## ground by more than the step from one sample to the next (metres). A sample
## that far off has neighbours further out, so all within the reach are looked at
const LANDFORM_LOW_DISTANCE := 14.2
const LANDFORM_LOW_REACH := 17.1
const LANDFORM_LOW_STEP := 1.15
## A single sample stands no higher over all those around it than this, and lies
## no deeper below them (metres): two metres wide, it would be a needle or a hole
const LANDFORM_MAX_TOOTH := 0.5
const LANDFORM_MAX_HOLE := 0.25
## Faces steeper than this are broken up (the grade squared: 41 deg)
const FACE_GRADE_SQUARED := 0.75
## Share of the ground off the glacier that ribs and crags take up, on the
## mildest mountain and on the wildest
const LANDFORM_COVER_MILD := 0.145
const LANDFORM_COVER_WILD := 0.165
## Bareness of ground that stands out in the wind though snow lies on it
const LANDFORM_WINDSWEPT := 0.05
## Size of the squares that placed landforms are looked up by (metres)
const LANDFORM_BUCKET := 32.0
## Gullies are cut into slopes at least this steep (the grade: 30 deg)
const LANDFORM_GULLY_GRADE := 0.577

## Close to the route: no height changes nearer to its centre line than this,
## and over the second an outcrop rises to its full height (metres)
const OUTCROP_ROUTE_CLEAR := 8.0
const OUTCROP_ROUTE_FADE := 2.0
## Out to here an outcrop is a stair one can walk over: no sample stands more
## than the low step over the one beside it, further off the other (metres)
const OUTCROP_LOW_DISTANCE := 14.2
const OUTCROP_LOW_STEP := 1.12
const OUTCROP_STEP := 2.2
## Lower than this it is counted as a clear patch (metres), and on ground
## steeper than this (the grade: 38 deg) there is rock enough without it
const OUTCROP_LEAST_HEIGHT := 0.7
const OUTCROP_MAX_GRADE := 0.78
## How many of the outcrops beside the route stand right next to it
const OUTCROP_CLOSE := 0.7
## No bare ground nearer to the route's centre line than this (metres), nor to
## the middle of base camp, where the tents stand
const PATCH_ROUTE_CLEAR := 4.6
const PATCH_CAMP_CLEAR := 10.0
## Snow that is left between a clear patch and the next rock (metres)
const PATCH_GAP := 2.5
## On ground steeper than this (the grade: 38 deg) loose stones do not stay: a
## patch there is bedrock
const PATCH_STONES_GRADE := 0.78
## Ice beside the route: it is looked at from the first to the second distance
## from the centre line (metres), and left where the noise that breaks it up is
## above this
const ICE_FROM := 2.5
const ICE_REACH := 18.0
const ICE_LEFT_ABOVE := 0.12
## What the ground beside a stretch of the route is brought to where less of it
## is clear of snow: from x to y metres off the line, a share drawn between z
## and w. Little is asked for further off, where the older landforms stand. A
## stretch is NEAR_WINDOW metres long
const NEAR_BANDS: Array[Vector4] = [
	Vector4(PATCH_ROUTE_CLEAR, 9.0, 0.15, 0.45),
	Vector4(9.0, 16.0, 0.1, 0.3),
	Vector4(16.0, 32.0, 0.03, 0.12),
]
const NEAR_WINDOW := 14.0
## Separate pieces of rock round every point of the route, 7 to 27 m away
const NEAR_PIECES := 5
## Places tried for outcrops and patches on the rest of the mountain
const FACE_TRIES := 420
## Drifts: the lee side's width, the reach of the longest and the distance over
## which they rise beside the route (metres), how many different ones there
## are, and how many trains of them lie on a mountain
const DRIFT_LEE := 2.0
const DRIFT_REACH := 12.0
const DRIFT_ROUTE_FADE := 1.5
const DRIFT_MOULDS := 9
const DRIFT_TRAINS := 440
## A drift's lee side adds a quarter of its height to the grade of the slope it
## lies on. Together they stay below this (the grade: 43 deg), where snow still
## holds, so on steep ground drifts are lower; none is lower than the second (metres)
const DRIFT_MAX_GRADE := 0.93
const DRIFT_LEAST_HEIGHT := 0.3
## The part of the mountain's height that lies below the snow line
## (SurfaceClassifier.configure_for_elevation_range)
const SNOW_LINE_FRACTION := 0.2


# =============================================================================
# RESULT
# =============================================================================

## Output of a generation pass: a square grid of height samples plus layout data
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
	## Number of cliff bands laid across the face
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


## One cliff band across the face
class CliffBand:
	## Axis coordinate of the band (metres from the summit along the axis)
	var s: float = 0.0
	## Vertical height of the step (metres)
	var height: float = 0.0
	## Half-length of the corridor ramp through the band (metres, along the axis)
	var ramp_half: float = 0.0
	## Lateral coverage bias (0-1): higher = band spans more of the face
	var coverage: float = 0.5
	## Offset into the band noise so each band has its own shape
	var noise_offset: float = 0.0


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


# =============================================================================
# STATE
# =============================================================================

var _rng: RandomNumberGenerator
var _fbm: FastNoiseLite
var _ridge: FastNoiseLite
var _fine: FastNoiseLite
var _band_noise: FastNoiseLite

## Axis from summit to base camp, its perpendicular, and endpoints (xz)
var _dir: Vector2 = Vector2.RIGHT
var _perp: Vector2 = Vector2.DOWN
var _summit_xz: Vector2 = Vector2.ZERO
var _base_xz: Vector2 = Vector2.ZERO
var _axis_length: float = 1.0

## Corridor lateral offset: a1 * sin(pi s / L) + a2 * sin(2 pi s / L)
var _a1: float = 0.0
var _a2: float = 0.0

## Tabulated profiles at 1 m steps along the axis (metres of descent from the summit)
var _profile_face: PackedFloat32Array = PackedFloat32Array()
var _profile_corridor: PackedFloat32Array = PackedFloat32Array()
## 1.0 inside a ramp window (for widening the corridor blend), 0 elsewhere
var _ramp_zone: PackedFloat32Array = PackedFloat32Array()
var _profile_scale: float = 1.0
var _bands: Array[CliffBand] = []

## Glacier layout in axis coordinates (see _setup_glacier)
var _glacier: GlacierField = null
var _g_side: float = 1.0
var _g_top: float = 0.0
var _g_snout: float = 0.0
var _g_offset: float = 0.0
var _g_width_top: float = 0.0
var _g_width_snout: float = 0.0
var _g_ela: float = 0.0
var _profile_glacier: PackedFloat32Array = PackedFloat32Array()

## Build ribs, crags, gullies and knolls at all (tests compare with the bare face)
var with_landforms: bool = true
## Break up the snow between them: outcrops, clear patches, drifts
var with_near_ground: bool = true

## Per height sample, for the landforms: distance to the corridor's centre line
## (metres), and how much of a landform the ground may take (0 = must stay as it is)
var _route_distance: PackedFloat32Array = PackedFloat32Array()
var _free_ground: PackedFloat32Array = PackedFloat32Array()
## Outline and surface of the rock
var _outline: FastNoiseLite
var _facets: FastNoiseLite
## Which parts of the face are rocky and which are open snow
var _rocky: FastNoiseLite
var _landforms: Array[Landform] = []
## Discs that placed landforms stand on, by square: Vector2i -> Array[Vector3] (x, z, radius)
var _taken: Dictionary = {}
## The middles of the outcrops and clear patches made so far (xz)
var _pieces: Array[Vector2] = []
## How many outcrops of each shape there are
var _shapes_made := PackedInt32Array()
## What the stamps add to each sample: rock above the face, and snow heaped up or cut away
var _rock: PackedFloat32Array = PackedFloat32Array()
var _soft: PackedFloat32Array = PackedFloat32Array()
## See Result.bareness and Result.rubble
var _bareness: PackedFloat32Array = PackedFloat32Array()
var _rubble: PackedFloat32Array = PackedFloat32Array()

var _summit_elevation: float = 3400.0
var _lateral_grade: float = 0.194
var _fbm_amplitude: float = 8.0
var _ridge_amplitude: float = 4.0
var _fine_amplitude: float = 0.3


# =============================================================================
# PUBLIC API
# =============================================================================

## Generate a heightfield. mountain may be null (defaults are used).
## world_chunks: how many chunks there are along x and along z. Their coordinates
## run from -world_chunks / 2 to world_chunks - world_chunks / 2 - 1.
func generate(
	mountain_id: String,
	mountain: MountainDatabase.MountainData,
	world_chunks: Vector2i,
	chunk_size: float,
	chunk_resolution: int
) -> Result:
	var result := Result.new()
	result.seed = hash(mountain_id)
	_rng = RandomNumberGenerator.new()
	_rng.seed = result.seed

	var world_size := world_chunks.x * chunk_size
	var cell := chunk_size / chunk_resolution
	var grid := world_chunks.x * chunk_resolution + 1
	var world_min := Vector2(-float(world_chunks.x / 2) * chunk_size, -float(world_chunks.y / 2) * chunk_size)
	var centre := world_min + Vector2(world_size, world_size) * 0.5

	result.grid_size = grid
	result.world_min = world_min
	result.cell_size = cell

	# Mountain parameters (fallbacks when the database has no entry)
	var cliff_exposure := 0.4
	_summit_elevation = 3400.0
	if mountain != null:
		_summit_elevation = mountain.summit_elevation
		cliff_exposure = clampf(mountain.cliff_exposure, 0.0, 1.0)
	result.summit_elevation = _summit_elevation
	result.requested_drop = mountain.get_built_descent() if mountain != null else 400.0

	_setup_noise(result.seed)
	_setup_layout(centre, world_size)
	_setup_bands(cliff_exposure)
	_build_profiles(result.requested_drop)

	var glacier_extent := 0.0
	if mountain != null:
		glacier_extent = clampf(mountain.glacier_extent, 0.0, 1.0)
	_setup_glacier(glacier_extent, result.seed)

	result.start_xz = _summit_xz
	result.goal_xz = _base_xz
	result.corridor = _build_corridor_polyline()
	result.corridor_length = _polyline_length(result.corridor)
	result.cliff_band_count = _bands.size()
	result.base_elevation = _summit_elevation - _profile_scale * _profile_corridor[_profile_corridor.size() - 1]
	result.drop = _summit_elevation - result.base_elevation

	_fill_heights(result)
	if with_landforms:
		var temperature := -12.0
		if mountain != null:
			temperature = mountain.typical_temperature
		_build_landforms(result, cliff_exposure, temperature)
	if _glacier != null:
		_finish_glacier(result)
	result.glacier = _glacier

	return result


# =============================================================================
# SETUP
# =============================================================================

func _setup_noise(seed_value: int) -> void:
	_fbm = FastNoiseLite.new()
	_fbm.seed = seed_value
	_fbm.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_fbm.fractal_type = FastNoiseLite.FRACTAL_FBM
	_fbm.fractal_octaves = 3
	_fbm.fractal_gain = 0.45
	_fbm.fractal_lacunarity = 2.0
	_fbm.frequency = 1.0 / 160.0

	_ridge = FastNoiseLite.new()
	_ridge.seed = seed_value + 101
	_ridge.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_ridge.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_ridge.fractal_octaves = 2
	_ridge.fractal_gain = 0.5
	_ridge.frequency = 1.0 / 48.0

	_fine = FastNoiseLite.new()
	_fine.seed = seed_value + 202
	_fine.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_fine.fractal_type = FastNoiseLite.FRACTAL_NONE
	_fine.frequency = 1.0 / 16.0

	_band_noise = FastNoiseLite.new()
	_band_noise.seed = seed_value + 303
	_band_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_band_noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	_band_noise.frequency = 1.0 / 70.0


func _setup_layout(centre: Vector2, world_size: float) -> void:
	var theta := _rng.randf_range(0.0, TAU)
	_dir = Vector2(cos(theta), sin(theta))
	_perp = Vector2(-_dir.y, _dir.x)

	_summit_xz = centre - _dir * (0.36 * world_size)
	_base_xz = centre + _dir * (0.42 * world_size)
	_axis_length = 0.78 * world_size

	# S-curve amplitudes (signs randomised); kept well inside the world
	_a1 = _rng.randf_range(0.06, 0.10) * world_size * (1.0 if _rng.randf() < 0.5 else -1.0)
	_a2 = _rng.randf_range(0.03, 0.06) * world_size * (1.0 if _rng.randf() < 0.5 else -1.0)

	_lateral_grade = _rng.randf_range(0.16, 0.22)
	_fbm_amplitude = _rng.randf_range(6.5, 9.0)
	_ridge_amplitude = _rng.randf_range(2.5, 4.0)


func _setup_bands(cliff_exposure: float) -> void:
	_bands.clear()
	var count := clampi(roundi(cliff_exposure * 3.3), 0, 3)
	if cliff_exposure > 0.05 and count == 0:
		count = 1

	for k in range(count):
		var band := CliffBand.new()
		# Spread bands over the middle of the descent, jittered
		var frac := 0.25 + 0.55 * (float(k) + 0.5) / float(count)
		frac += _rng.randf_range(-0.02, 0.02)
		band.s = frac * _axis_length
		band.height = 12.0 + 16.0 * cliff_exposure + _rng.randf_range(-2.0, 2.0)
		band.coverage = clampf(0.55 + 0.45 * cliff_exposure, 0.0, 1.0)
		band.noise_offset = 1000.0 * float(k + 1)

		# Ramp long enough that shelf grade + ramp grade stays under the corridor cap
		var cos_angle := 1.0 / sqrt(1.0 + _offset_d1(band.s) * _offset_d1(band.s))
		var available := MAX_CORRIDOR_GRADE / cos_angle - RAMP_SHELF_GRADE
		band.ramp_half = 0.55 * band.height / available
		_bands.append(band)


## Tabulate face and corridor profiles (metres of descent) at 1 m steps along the axis.
func _build_profiles(requested_drop: float) -> void:
	var n := int(ceil(_axis_length)) + 1
	var grade_face := PackedFloat32Array()
	var grade_ramp := PackedFloat32Array()
	_ramp_zone = PackedFloat32Array()
	grade_face.resize(n)
	grade_ramp.resize(n)
	_ramp_zone.resize(n)
	_ramp_zone.fill(0.0)

	# 1. Base: slope sections at the corridor cap, adjusted for the corridor's diagonal
	for i in range(n):
		var s := float(i)
		var d1 := _offset_d1(s)
		var cos_angle := 1.0 / sqrt(1.0 + d1 * d1)
		grade_face[i] = minf(MAX_CORRIDOR_GRADE / cos_angle, MAX_FACE_GRADE)
		grade_ramp[i] = 0.0

	# 2. Plateau ends
	var plateau_len := PLATEAU_RADIUS + PLATEAU_BLEND
	for i in range(n):
		var s := float(i)
		if s < plateau_len or s > _axis_length - plateau_len:
			grade_face[i] = 0.03

	# 3. Cliff bands: shelf + ramp windows
	var blocked: Array[Vector2] = []
	for band in _bands:
		var lo := band.s - band.ramp_half - 6.0
		var hi := band.s + band.ramp_half + 6.0
		blocked.append(Vector2(lo, hi))
		var ramp_grade := band.height / (2.0 * band.ramp_half)
		for i in range(maxi(0, int(floor(lo))), mini(n, int(ceil(hi)) + 1)):
			var s := float(i)
			grade_face[i] = RAMP_SHELF_GRADE
			if s >= band.s - band.ramp_half and s <= band.s + band.ramp_half:
				grade_ramp[i] = ramp_grade
				_ramp_zone[i] = 1.0

	# 4. Benches in the free gaps between plateaus and band shelves
	var free_lo := plateau_len
	var gap_edges: Array[float] = []
	blocked.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	for block in blocked:
		gap_edges.append(free_lo)
		gap_edges.append(block.x)
		free_lo = block.y
	gap_edges.append(free_lo)
	gap_edges.append(_axis_length - plateau_len)

	var gap_index := 0
	while gap_index + 1 < gap_edges.size():
		var lo := gap_edges[gap_index]
		var hi := gap_edges[gap_index + 1]
		gap_index += 2
		var length := hi - lo
		if length < 45.0:
			continue
		var bench_len := _rng.randf_range(14.0, minf(30.0, length * 0.4))
		var bench_start := _rng.randf_range(lo + 8.0, hi - bench_len - 8.0)
		var bench_grade := tan(deg_to_rad(_rng.randf_range(12.0, 20.0)))
		for i in range(int(floor(bench_start)), mini(n, int(ceil(bench_start + bench_len)) + 1)):
			grade_face[i] = bench_grade
		# Vary the slope sections a little so faces are not all one angle
		var factor := _rng.randf_range(0.9, 1.0)
		for i in range(int(floor(lo)), mini(n, int(ceil(hi)) + 1)):
			if float(i) < bench_start or float(i) > bench_start + bench_len:
				grade_face[i] *= factor

	# 5. Smooth grades (box blur never exceeds the local maximum) and integrate
	var face_smooth := _box_blur(grade_face, GRADE_BLUR_RADIUS)
	var ramp_smooth := _box_blur(grade_ramp, GRADE_BLUR_RADIUS)

	_profile_face.resize(n)
	_profile_corridor.resize(n)
	var acc_face := 0.0
	var acc_corr := 0.0
	for i in range(n):
		_profile_face[i] = acc_face
		_profile_corridor[i] = acc_corr
		acc_face += face_smooth[i]
		acc_corr += face_smooth[i] + ramp_smooth[i]

	# 6. Scale down if the mountain asks for less drop than the profile delivers
	var delivered := _profile_corridor[n - 1]
	_profile_scale = 1.0
	if delivered > requested_drop and delivered > 0.0:
		_profile_scale = requested_drop / delivered


func _box_blur(values: PackedFloat32Array, radius: int) -> PackedFloat32Array:
	var n := values.size()
	var out := PackedFloat32Array()
	out.resize(n)
	for i in range(n):
		var sum := 0.0
		var count := 0
		for k in range(-radius, radius + 1):
			var j := clampi(i + k, 0, n - 1)
			sum += values[j]
			count += 1
		out[i] = sum / float(count)
	return out


# =============================================================================
# CORRIDOR GEOMETRY
# =============================================================================

func _offset(s: float) -> float:
	var t := s / _axis_length
	return _a1 * sin(PI * t) + _a2 * sin(TAU * t)


func _offset_d1(s: float) -> float:
	var t := s / _axis_length
	return (_a1 * PI * cos(PI * t) + _a2 * TAU * cos(TAU * t)) / _axis_length


func _offset_d2(s: float) -> float:
	var t := s / _axis_length
	return -(_a1 * PI * PI * sin(PI * t) + _a2 * TAU * TAU * sin(TAU * t)) / (_axis_length * _axis_length)


func _corridor_point(s: float) -> Vector2:
	return _summit_xz + _dir * s + _perp * _offset(s)


func _build_corridor_polyline() -> PackedVector2Array:
	var points := PackedVector2Array()
	var steps := int(ceil(_axis_length))
	for i in range(steps + 1):
		var s := minf(float(i), _axis_length)
		points.append(_corridor_point(s))
	return points


func _polyline_length(points: PackedVector2Array) -> float:
	var length := 0.0
	for i in range(1, points.size()):
		length += points[i].distance_to(points[i - 1])
	return length


## Profile lookup with linear interpolation, extended beyond both ends
func _profile_at(table: PackedFloat32Array, s: float) -> float:
	var last := table.size() - 1
	if s <= 0.0:
		return table[0] - s * BACK_GRADE
	if s >= float(last):
		return table[last] + (s - float(last)) * RUNOUT_GRADE
	var i := int(s)
	var f := s - float(i)
	return table[i] + (table[i + 1] - table[i]) * f


# =============================================================================
# GLACIER
# =============================================================================

## Lay out the glacier for this mountain (none below a trace of extent)
func _setup_glacier(extent: float, seed_value: int) -> void:
	_glacier = null
	if extent <= 0.01:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value + 4241
	var length := _axis_length
	_g_top = length * lerpf(0.5, 0.16, extent)
	_g_snout = length * lerpf(0.82, 0.95, extent)
	_g_width_top = lerpf(32.0, 72.0, extent)
	_g_width_snout = lerpf(16.0, 30.0, extent)
	_g_offset = _g_width_top + GLACIER_CORRIDOR_GAP
	# Away from the corridor's main bow, so the ice stays well inside the world
	_g_side = -signf(_a1) if absf(_a1) > 0.001 else 1.0
	_g_ela = lerpf(_g_top, _g_snout, 0.45)
	_build_glacier_profile()

	_glacier = GlacierField.new()
	_glacier.flow_direction = _dir
	_plan_crevasses(rng)


## The face profile with each cliff band spread into an icefall, smoothed:
## ice flows over the rock steps instead of breaking off them
func _build_glacier_profile() -> void:
	var n := _profile_face.size()
	var raw := PackedFloat32Array()
	raw.resize(n)
	for i in range(n):
		var s := float(i)
		var value := _profile_face[i]
		for band in _bands:
			value += band.height * band.coverage * smoothstep(-ICEFALL_HALF, ICEFALL_HALF, s - band.s)
		raw[i] = value
	_profile_glacier = _box_blur(raw, 8)


func _glacier_centre_v(s: float) -> float:
	return _offset(s) + _g_side * _g_offset


## Half width of the ice at s: a rounded cirque at the head, a tongue at the snout
func _glacier_half_width(s: float) -> float:
	if s < _g_top - 6.0 or s > _g_snout:
		return 0.0
	var t := clampf((s - _g_top) / maxf(_g_snout - _g_top, 1.0), 0.0, 1.0)
	var w := lerpf(_g_width_top, _g_width_snout, smoothstep(0.0, 1.0, t))
	w *= sqrt(clampf((s - _g_top + 6.0) / 22.0, 0.0, 1.0))
	w *= sqrt(clampf((_g_snout - s) / 28.0, 0.0, 1.0))
	return w


## Coverage of the ice at (s, v)
func _glacier_weight(s: float, v: float) -> float:
	var w := _glacier_half_width(s)
	if w <= 0.5:
		return 0.0
	var lateral := absf(v - _glacier_centre_v(s))
	return 1.0 - smoothstep(w - GLACIER_EDGE, w + 2.0, lateral)


## Rubble ridges: lateral moraines along the edges, a terminal moraine round the snout
func _moraine_height(s: float, v: float) -> float:
	var height := 0.0
	var centre := _glacier_centre_v(clampf(s, _g_top, _g_snout))
	var tongue_start := _g_snout - _g_width_snout
	if s >= _g_top + 10.0 and s <= tongue_start:
		var w := _glacier_half_width(s)
		var lateral := absf(v - centre)
		var x := (lateral - (w + 5.0)) / 4.0
		height = MORAINE_HEIGHT * exp(-x * x)
	elif s > tongue_start and s < _g_snout + 20.0:
		var radial := Vector2(s - tongue_start, v - centre).length()
		var x := (radial - (_g_width_snout + 5.0)) / 4.0
		height = MORAINE_HEIGHT * exp(-x * x)
	return height


## Crevasse layout: the bergschrund at the head, transverse rows where the ice
## steepens (dense in the icefalls), chevrons at the margins. Above the
## equilibrium line most are bridged by snow; below it most are open.
func _plan_crevasses(rng: RandomNumberGenerator) -> void:
	var specs: Array[Dictionary] = []
	var head := _g_top + 4.0

	# Bergschrund: the ice pulls away from the face at the head
	var head_width := _glacier_half_width(head + 6.0)
	if head_width > 10.0:
		var half := head_width * rng.randf_range(0.6, 0.85)
		var bend := half * 0.12
		specs.append(_crevasse_spec(GlacierField.CrevasseKind.BERGSCHRUND,
			[Vector2(head + 6.0 + bend, -half), Vector2(head + 6.0, 0.0), Vector2(head + 6.0 + bend, half)],
			rng.randf_range(2.0, 3.4), rng.randf_range(10.0, 15.0), rng.randf() < 0.6, rng.randf_range(0.3, 0.8)))

	# Transverse rows
	var s := head + 16.0
	while s < _g_snout - 14.0:
		var w := _glacier_half_width(s)
		var icefall := 0.0
		for band in _bands:
			icefall = maxf(icefall, 1.0 - clampf(absf(s - band.s) / (ICEFALL_HALF + 6.0), 0.0, 1.0))
		if w > 9.0 and rng.randf() < 0.22 + 0.7 * icefall:
			var pieces := rng.randi_range(1, 2 if icefall < 0.5 else 3)
			for _k in range(pieces):
				var span := minf(w * rng.randf_range(0.5, 1.1) / float(pieces), 2.0 * w - 8.0)
				if span < 6.0:
					continue
				var centre := rng.randf_range(-w + span * 0.5 + 3.0, w - span * 0.5 - 3.0)
				var bend := span * 0.08
				var above := s < _g_ela
				specs.append(_crevasse_spec(GlacierField.CrevasseKind.TRANSVERSE,
					[Vector2(s + bend, centre - span * 0.5), Vector2(s, centre), Vector2(s + bend, centre + span * 0.5)],
					lerpf(1.2, 3.4, rng.randf()) * (1.0 + 0.3 * icefall), rng.randf_range(7.0, 13.0),
					rng.randf() < (0.8 if above else 0.15), pow(rng.randf(), 0.8)))
			s += rng.randf_range(7.0, 12.0) * (1.0 - 0.4 * icefall)
		else:
			s += rng.randf_range(6.0, 10.0)

	# Chevrons: from the edges, angled inward and up-glacier
	for side_sign in [-1.0, 1.0]:
		var sm := head + 20.0
		while sm < _g_snout - 16.0:
			var w := _glacier_half_width(sm)
			if w > 12.0 and rng.randf() < 0.55:
				var length := rng.randf_range(8.0, 15.0)
				var v0: float = side_sign * (w - 3.0)
				var v1: float = side_sign * (w - 3.0 - length * 0.7)
				specs.append(_crevasse_spec(GlacierField.CrevasseKind.MARGINAL,
					[Vector2(sm, v0), Vector2(sm - length * 0.7, v1)],
					rng.randf_range(0.9, 1.8), rng.randf_range(5.0, 9.0),
					rng.randf() < (0.7 if sm < _g_ela else 0.2), pow(rng.randf(), 0.8)))
			sm += rng.randf_range(12.0, 22.0)

	# Into world space, dropping any that crowd one already placed
	var placed: Array[GlacierField.Crevasse] = []
	for spec in specs:
		var crevasse := GlacierField.Crevasse.new()
		crevasse.kind = spec["kind"]
		crevasse.width = spec["width"]
		crevasse.depth = spec["depth"]
		crevasse.bridged = spec["bridged"]
		crevasse.bridge_strength = clampf(spec["strength"], 0.05, 1.0)
		for sv in spec["points"]:
			crevasse.points.append(_axis_to_world(sv.x, _glacier_centre_v(sv.x) + sv.y))
		var crowded := false
		for other in placed:
			for p in crevasse.points:
				if other.distance_to(p) < (other.width + crevasse.width) * 0.5 + 3.0:
					crowded = true
		if crowded:
			continue
		crevasse.id = placed.size()
		placed.append(crevasse)
	_glacier.crevasses = placed
	_glacier.build_index()


func _crevasse_spec(kind: int, points: Array, width: float, depth: float, bridged: bool, strength: float) -> Dictionary:
	return {"kind": kind, "points": points, "width": width, "depth": depth, "bridged": bridged, "strength": strength}


func _axis_to_world(s: float, v: float) -> Vector2:
	return _summit_xz + _dir * s + _perp * v


## How far a crevasse lowers the surface at a world point: the full depth
## inside an open slot (tapering at the ends), a faint sag over a bridge
func _crevasse_cut(p: Vector2) -> float:
	var cut := 0.0
	for crevasse in _glacier.crevasses_near(p, 4.0):
		var where := crevasse.locate(p)
		var seg := int(where.z)
		var along := 0.0
		for i in range(seg):
			along += crevasse.points[i].distance_to(crevasse.points[i + 1])
		along += crevasse.points[seg].distance_to(crevasse.points[seg + 1]) * where.y
		var from_end := minf(along, crevasse.length() - along)
		var taper := smoothstep(0.0, 2.5, from_end)
		# At least the nearest row of terrain samples (2 m apart) goes the full
		# depth, so a narrow slot is never lost between them
		var half := maxf(crevasse.width * 0.5, 1.1)
		if crevasse.bridged:
			cut = maxf(cut, BRIDGE_SAG * (1.0 - smoothstep(half, half + 2.5, where.x)) * taper)
		else:
			cut = maxf(cut, crevasse.depth * (1.0 - smoothstep(half - 0.3, half + 1.0, where.x)) * taper)
	return cut


## After the heights: lips, elevations and the centre line for the field
func _finish_glacier(result: Result) -> void:
	_glacier.grid_width = result.grid_width
	_glacier.grid_depth = result.grid_depth
	_glacier.grid_min = result.world_min
	_glacier.cell_size = result.cell_size
	for crevasse in _glacier.crevasses:
		crevasse.lip_heights.clear()
		for i in range(crevasse.points.size()):
			var p := crevasse.points[i]
			var along_dir := (crevasse.points[mini(i + 1, crevasse.points.size() - 1)] - crevasse.points[maxi(i - 1, 0)]).normalized()
			var across := Vector2(-along_dir.y, along_dir.x)
			var reach := crevasse.width * 0.5 + 2.5
			var lip := minf(_height_at(result, p + across * reach), _height_at(result, p - across * reach))
			if crevasse.bridged:
				lip = maxf(lip, _height_at(result, p) + BRIDGE_SAG)
			crevasse.lip_heights.append(lip)
	var s := _g_top
	while s <= _g_snout:
		_glacier.centreline.append(_axis_to_world(s, _glacier_centre_v(s)))
		_glacier.half_widths.append(_glacier_half_width(s))
		s += 4.0
	_glacier.head_elevation = _height_at(result, _axis_to_world(_g_top + 8.0, _glacier_centre_v(_g_top + 8.0)))
	_glacier.snout_elevation = _height_at(result, _axis_to_world(_g_snout - 6.0, _glacier_centre_v(_g_snout - 6.0)))
	_glacier.ela_elevation = _height_at(result, _axis_to_world(_g_ela, _glacier_centre_v(_g_ela)))


## Bilinear height from the result grid at a world point
func _height_at(result: Result, p: Vector2) -> float:
	var fx := clampf((p.x - result.world_min.x) / result.cell_size, 0.0, float(result.grid_size - 1))
	var fz := clampf((p.y - result.world_min.y) / result.cell_size, 0.0, float(result.grid_size - 1))
	var x0 := mini(int(fx), result.grid_size - 2)
	var z0 := mini(int(fz), result.grid_size - 2)
	var tx := fx - float(x0)
	var tz := fz - float(z0)
	var top := lerpf(result.sample(x0, z0), result.sample(x0 + 1, z0), tx)
	var bottom := lerpf(result.sample(x0, z0 + 1), result.sample(x0 + 1, z0 + 1), tx)
	return lerpf(top, bottom, tz)


# =============================================================================
# HEIGHTFIELD
# =============================================================================

func _fill_heights(result: Result) -> void:
	var grid := result.grid_size
	var cell := result.cell_size
	var heights := PackedFloat32Array()
	heights.resize(grid * grid)

	var summit := _summit_elevation
	var base_height := result.base_elevation
	var scale := _profile_scale
	var dir_x := _dir.x
	var dir_y := _dir.y
	var sx := _summit_xz.x
	var sz := _summit_xz.y
	var bx := _base_xz.x
	var bz := _base_xz.y
	var axis_len := _axis_length
	var band_count := _bands.size()
	var plateau_outer := PLATEAU_RADIUS + PLATEAU_BLEND
	var near_limit := NOISE_ENVELOPE_END + BLEND_WIDTH + BAND_BLEND_EXTRA + 10.0

	var has_glacier := _glacier != null
	var glacier_s_min := _g_top - 8.0
	var glacier_s_max := _g_snout + 22.0
	var ice_s_min := _g_top - LANDFORM_ICE_CLEAR - LANDFORM_ICE_FADE - 6.0
	var ice_s_max := _g_snout + LANDFORM_ICE_CLEAR + LANDFORM_ICE_FADE
	if has_glacier:
		_glacier.weights.resize(grid * grid)
		_glacier.weights.fill(0.0)
		_glacier.moraine.resize(grid * grid)
		_glacier.moraine.fill(0.0)

	var ramp_near := _widened_ramp_zone()
	_route_distance.resize(grid * grid)
	_free_ground.resize(grid * grid)

	for gz in range(grid):
		var wz := result.world_min.y + float(gz) * cell
		var row := gz * grid
		for gx in range(grid):
			var wx := result.world_min.x + float(gx) * cell
			var px := wx - sx
			var pz := wz - sz
			var s := px * dir_x + pz * dir_y
			var v := -px * dir_y + pz * dir_x

			# --- distance to the corridor (Newton refinement, only where it matters)
			var rough := absf(v - _offset(clampf(s, 0.0, axis_len)))
			var d := rough
			var st := clampf(s, 0.0, axis_len)
			if rough < near_limit:
				for _iter in range(2):
					var off := _offset(st)
					var d1 := _offset_d1(st)
					var d2 := _offset_d2(st)
					var f1 := 2.0 * (st - s) + 2.0 * (off - v) * d1
					var f2 := 2.0 + 2.0 * d1 * d1 + 2.0 * (off - v) * d2
					st = clampf(st - f1 / maxf(f2, 0.5), 0.0, axis_len)
				var dv := _offset(st) - v
				var ds := st - s
				d = sqrt(ds * ds + dv * dv)

			# --- face (wild terrain in axis coordinates)
			var lateral := _lateral_grade * (sqrt(v * v + 400.0) - 20.0)
			var face := summit - scale * _profile_at(_profile_face, s) - lateral
			for k in range(band_count):
				var band: CliffBand = _bands[k]
				var rel := s - band.s
				if rel < -30.0:
					continue
				var coverage := clampf(band.coverage + 0.9 * _band_noise.get_noise_2d(band.noise_offset, v), 0.0, 1.0)
				var step_h := band.height * scale * coverage
				if rel > 30.0:
					face -= step_h
				else:
					var warped := rel + 12.0 * _band_noise.get_noise_2d(wx + band.noise_offset, wz)
					face -= step_h * smoothstep(-BAND_STEP_WIDTH * 0.5, BAND_STEP_WIDTH * 0.5, warped)

			# --- glacier: smooth ice over the face, moraines along its edges
			var g := 0.0
			if has_glacier and s > glacier_s_min and s < glacier_s_max:
				var moraine_h := _moraine_height(s, v)
				if moraine_h > 0.01:
					face += moraine_h
					_glacier.moraine[row + gx] = moraine_h
				g = _glacier_weight(s, v)
				if g > 0.0:
					var ice := summit - scale * _profile_at(_profile_glacier, s) - lateral - 1.0
					face = lerpf(face, ice, g)
					_glacier.weights[row + gx] = g

			# --- corridor surface: analytic profile, flat across
			var corridor_h := summit - scale * _profile_at(_profile_corridor, st)

			# --- blend corridor into face
			var ramp_zone := 0.0
			if st > 0.0 and st < axis_len:
				ramp_zone = _ramp_zone[int(st)]
			var blend_w := BLEND_WIDTH + BAND_BLEND_EXTRA * ramp_zone
			var w_core := 1.0 - smoothstep(CORE_HALF_WIDTH, CORE_HALF_WIDTH + blend_w, d)
			var h := face + (corridor_h - face) * w_core

			# --- noise, damped near the corridor
			var env := smoothstep(CORE_HALF_WIDTH, NOISE_ENVELOPE_END, d)
			if env > 0.0:
				var n := _fbm.get_noise_2d(wx, wz) * _fbm_amplitude
				n -= (_ridge.get_noise_2d(s * 0.35, v) * 0.5 + 0.5) * _ridge_amplitude
				n += _fine.get_noise_2d(wx, wz) * _fine_amplitude
				# Ice is smooth: only a faint texture survives on the glacier
				h += n * env * (1.0 - g)
			if g > 0.0:
				h += _fine.get_noise_2d(wx * 2.0, wz * 2.0) * 0.25 * g
				h -= _crevasse_cut(Vector2(wx, wz))

			# --- plateaus
			var dsx := wx - sx
			var dsz := wz - sz
			var dist_summit := sqrt(dsx * dsx + dsz * dsz)
			if dist_summit < plateau_outer:
				h = lerpf(summit, h, smoothstep(PLATEAU_RADIUS, plateau_outer, dist_summit))
			var dbx := wx - bx
			var dbz := wz - bz
			var dist_base := sqrt(dbx * dbx + dbz * dbz)
			if dist_base < plateau_outer:
				h = lerpf(base_height, h, smoothstep(PLATEAU_RADIUS, plateau_outer, dist_base))

			heights[row + gx] = h

			# --- where landforms may stand
			_route_distance[row + gx] = d
			var room := 1.0
			if d < LANDFORM_RAMP_CLEAR + LANDFORM_RAMP_FADE:
				if ramp_near[int(st)] > 0.0:
					room = smoothstep(LANDFORM_RAMP_CLEAR, LANDFORM_RAMP_CLEAR + LANDFORM_RAMP_FADE, d)
				else:
					room = smoothstep(LANDFORM_ROUTE_CLEAR, LANDFORM_ROUTE_CLEAR + LANDFORM_ROUTE_FADE, d)
			if dist_summit < LANDFORM_SUMMIT_CLEAR + LANDFORM_PLATEAU_FADE:
				room *= smoothstep(LANDFORM_SUMMIT_CLEAR, LANDFORM_SUMMIT_CLEAR + LANDFORM_PLATEAU_FADE, dist_summit)
			if dist_base < LANDFORM_CAMP_CLEAR + LANDFORM_PLATEAU_FADE:
				room *= smoothstep(LANDFORM_CAMP_CLEAR, LANDFORM_CAMP_CLEAR + LANDFORM_PLATEAU_FADE, dist_base)
			if has_glacier and room > 0.0 and s > ice_s_min and s < ice_s_max:
				room *= smoothstep(LANDFORM_ICE_CLEAR, LANDFORM_ICE_CLEAR + LANDFORM_ICE_FADE, _distance_to_ice(s, v))
			_free_ground[row + gx] = room

	result.heights = heights


## The ramp windows with LANDFORM_RAMP_END more at either end (1 inside, per metre of the axis)
func _widened_ramp_zone() -> PackedFloat32Array:
	var n := _ramp_zone.size()
	var wide := PackedFloat32Array()
	wide.resize(n)
	wide.fill(0.0)
	for i in range(n):
		if _ramp_zone[i] > 0.0:
			for k in range(maxi(0, i - LANDFORM_RAMP_END), mini(n, i + LANDFORM_RAMP_END + 1)):
				wide[k] = 1.0
	return wide


## Metres from a point in axis coordinates to the edge of the ice (0 on it).
## Near its rounded ends the tongue counts as wide as it is further in.
func _distance_to_ice(s: float, v: float) -> float:
	var beyond := maxf(maxf(_g_top - 6.0 - s, s - _g_snout), 0.0)
	var inside := clampf(s, _g_top + 16.0, _g_snout - 28.0)
	var beside := maxf(absf(v - _glacier_centre_v(clampf(s, _g_top, _g_snout))) - _glacier_half_width(inside), 0.0)
	return sqrt(beyond * beyond + beside * beside)


# =============================================================================
# LANDFORMS: WHERE THEY STAND
# =============================================================================

## Lay the landforms out and stamp them onto the heights
func _build_landforms(result: Result, cliff_exposure: float, temperature: float) -> void:
	_landforms = []
	_taken.clear()
	var count := result.grid_size * result.grid_size
	_rock = _zeros(count)
	_soft = _zeros(count)
	_bareness = _zeros(count)
	_rubble = _zeros(count)

	_outline = FastNoiseLite.new()
	_outline.seed = result.seed + 505
	_outline.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_outline.fractal_type = FastNoiseLite.FRACTAL_FBM
	_outline.fractal_octaves = 2
	_outline.frequency = 1.0 / 17.0
	_facets = FastNoiseLite.new()
	_facets.seed = result.seed + 606
	_facets.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_facets.fractal_type = FastNoiseLite.FRACTAL_NONE
	_facets.frequency = 1.0 / 6.5
	_rocky = FastNoiseLite.new()
	_rocky.seed = result.seed + 707
	_rocky.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_rocky.fractal_type = FastNoiseLite.FRACTAL_NONE
	_rocky.frequency = 1.0 / 150.0

	var rng := RandomNumberGenerator.new()
	rng.seed = result.seed + 90173
	var wild := clampf((cliff_exposure - 0.2) / 0.7, 0.0, 1.0)
	# On a cold mountain the wind packs snow onto every ledge
	var cold := clampf((-5.0 - temperature) / 20.0, 0.0, 1.0)
	_plan_beside_the_route(result, rng, wild, cold)
	_plan_on_the_face(result, rng, wild, cold)
	_plan_knolls(result, rng)

	_break_up_faces(result)
	for form in _landforms:
		match form.kind:
			LandformKind.RIB:
				_stamp_rib(result, form)
			LandformKind.CRAG:
				_stamp_crag(result, form)
			LandformKind.GULLY:
				_stamp_gully(result, form)
			LandformKind.KNOLL:
				_stamp_knoll(result, form)
	var lowest := INF
	for height in result.heights:
		lowest = minf(lowest, height)
	if with_near_ground:
		_build_near_ground(result, lowest)
	_raise_landforms(result, lowest)
	result.landforms = _landforms
	result.bareness = _bareness
	result.rubble = _rubble


func _zeros(count: int) -> PackedFloat32Array:
	var grid := PackedFloat32Array()
	grid.resize(count)
	grid.fill(0.0)
	return grid


## Ribs and crags down both sides of the corridor, close enough to be seen well from it
func _plan_beside_the_route(result: Result, rng: RandomNumberGenerator, wild: float, cold: float) -> void:
	for side: float in [-1.0, 1.0]:
		var quarters := {}
		var s := rng.randf_range(34.0, 52.0)
		while s < _axis_length - 36.0:
			for attempt in range(7):
				# Where there is little room, something smaller
				var scale := 1.0 - 0.1 * float(attempt)
				var at := clampf(s + rng.randf_range(-9.0, 9.0), 26.0, _axis_length - 30.0)
				var form: Landform = null
				if rng.randf() < lerpf(0.5, 0.42, wild):
					form = _new_crag(rng, wild, cold, scale)
				else:
					form = _new_rib(rng, wild, cold, scale)
					form.half_length = minf(form.half_length, rng.randf_range(20.0, 38.0))
				var reach := form.half_width if form.kind == LandformKind.RIB else maxf(form.half_width, form.half_length)
				var off := LANDFORM_ROUTE_CLEAR + 1.0 + reach + rng.randf_range(0.0, 13.0) * scale
				var tangent := (_dir + _perp * _offset_d1(at)).normalized()
				form.center = _corridor_point(at) + Vector2(-tangent.y, tangent.x) * side * off
				# Down the fall line, turned towards the route's own direction beside it
				form.along = (_fall_line(result, form.center) + tangent * 1.2).normalized()
				if _place(result, form, lerpf(12.0, 8.0, wild)):
					quarters[int(4.0 * at / _axis_length)] = true
					break
			s += rng.randf_range(lerpf(38.0, 26.0, wild), lerpf(56.0, 42.0, wild))
		for quarter in range(4):
			if not quarters.has(quarter):
				_place_in_quarter(result, rng, quarter, side, wild, cold)


## A quarter of the way down with nothing on one side of the corridor, because
## the glacier leaves little room there: a small crag where there is most of it
func _place_in_quarter(result: Result, rng: RandomNumberGenerator, quarter: int, side: float, wild: float, cold: float) -> void:
	var spots: Array[Vector3] = []
	var form := _new_crag(rng, wild, cold, 0.1)
	form.height = rng.randf_range(3.0, 4.0)
	var at := maxf(26.0, _axis_length * float(quarter) * 0.25 + 4.0)
	while at < minf(_axis_length - 30.0, _axis_length * float(quarter + 1) * 0.25 - 4.0):
		var tangent := (_dir + _perp * _offset_d1(at)).normalized()
		var across := Vector2(-tangent.y, tangent.x) * side
		for off: float in [13.5, 15.5, 18.0, 21.0, 25.0, 30.0, 36.0]:
			var p := _corridor_point(at) + across * off
			var room := _sample_grid(result, _free_ground, p) * 2.0
			for corner: Vector2 in [Vector2(3.0, 0.0), Vector2(-3.0, 0.0), Vector2(0.0, 3.0), Vector2(0.0, -3.0)]:
				room += _sample_grid(result, _free_ground, p + corner)
			spots.append(Vector3(p.x, p.y, room - off * 0.01))
		at += 6.0
	spots.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.z > b.z)
	for spot in spots:
		form.center = Vector2(spot.x, spot.y)
		form.along = _fall_line(result, form.center)
		if _place(result, form, 3.0):
			return


## Ribs with gullies beside them, and crags, over the rest of the face
func _plan_on_the_face(result: Result, rng: RandomNumberGenerator, wild: float, cold: float) -> void:
	var span := float(result.grid_size - 1) * result.cell_size
	var ice := 0.0
	if _glacier != null:
		for weight in _glacier.weights:
			if weight >= 0.5:
				ice += result.cell_size * result.cell_size
	var wanted := (span * span - ice) * lerpf(LANDFORM_COVER_MILD, LANDFORM_COVER_WILD, wild)
	var taken := 0.0
	for form in _landforms:
		taken += _footprint(form)
	for _try in range(1600):
		if taken >= wanted:
			break
		var p := result.world_min + Vector2(rng.randf_range(12.0, span - 12.0), rng.randf_range(12.0, span - 12.0))
		var away := _sample_grid(result, _route_distance, p)
		if away < 34.0:
			continue
		# Rock comes in fields, with open slopes between them; thinner where
		# nobody looks: far out on the flanks, behind the summit
		var rocky := smoothstep(-0.25, 0.45, _rocky.get_noise_2d(p.x, p.y))
		var behind := (p - _summit_xz).dot(_dir) < -24.0
		if rng.randf() > (0.06 + 0.94 * rocky) * (0.35 if behind else 1.0 - 0.5 * smoothstep(150.0, 330.0, away)):
			continue
		var rib := rng.randf() < 0.62
		var form := _new_rib(rng, wild, cold, 1.0) if rib else _new_crag(rng, wild, cold, 1.0)
		form.center = p
		form.along = _fall_line(result, p)
		if not _place(result, form, lerpf(30.0, 9.0, rocky) + rng.randf_range(0.0, 6.0)):
			continue
		taken += _footprint(form)
		if not rib:
			continue
		# A gully down one side of it, and often another rib beyond. Only where
		# it is steep enough for snow to run down it and not lie where it falls in
		var fall := _height_at(result, p - form.along * 18.0) - _height_at(result, p + form.along * 18.0)
		if fall < 36.0 * LANDFORM_GULLY_GRADE:
			continue
		var across := Vector2(-form.along.y, form.along.x) * (1.0 if rng.randf() < 0.5 else -1.0)
		var gully := Landform.new()
		gully.kind = LandformKind.GULLY
		gully.half_width = rng.randf_range(4.5, 7.0)
		gully.half_length = form.half_length * rng.randf_range(0.8, 1.15)
		gully.height = -rng.randf_range(2.0, 4.0)
		gully.along = form.along
		gully.center = form.center + across * (form.half_width + gully.half_width) + form.along * rng.randf_range(-8.0, 8.0)
		gully.variation = rng.randi()
		if not _place(result, gully, -3.0):
			continue
		if rng.randf() < 0.6:
			var twin := _new_rib(rng, wild, cold, 0.85)
			twin.half_length = maxf(minf(twin.half_length, form.half_length * rng.randf_range(0.6, 1.1)), 18.0)
			twin.along = form.along.rotated(rng.randf_range(-0.12, 0.12))
			twin.center = gully.center + across * (gully.half_width + twin.half_width) + form.along * rng.randf_range(-14.0, 14.0)
			if _place(result, twin, -3.0):
				taken += _footprint(twin)


## Rolls and drifts of snow, most of them where the route passes
func _plan_knolls(result: Result, rng: RandomNumberGenerator) -> void:
	var span := float(result.grid_size - 1) * result.cell_size
	var wind := Vector2.from_angle(rng.randf_range(0.0, TAU))
	for k in range(320):
		var form := Landform.new()
		form.kind = LandformKind.KNOLL
		form.half_width = rng.randf_range(4.0, 9.0)
		form.half_length = form.half_width * rng.randf_range(1.2, 2.6)
		form.height = clampf(form.half_width * rng.randf_range(0.17, 0.34), 0.7, 2.5)
		form.along = wind.rotated(rng.randf_range(-0.4, 0.4))
		form.bare = rng.randf_range(0.5, 1.0) if rng.randf() < 0.22 else 0.0
		form.variation = rng.randi()
		if k % 5 < 3:
			var at := rng.randf_range(24.0, _axis_length - 28.0)
			var tangent := (_dir + _perp * _offset_d1(at)).normalized()
			var side := 1.0 if rng.randf() < 0.5 else -1.0
			form.center = _corridor_point(at) + Vector2(-tangent.y, tangent.x) * side * rng.randf_range(14.0, 60.0)
		else:
			form.center = result.world_min + Vector2(rng.randf_range(8.0, span - 8.0), rng.randf_range(8.0, span - 8.0))
		_place(result, form, 1.0)


func _new_rib(rng: RandomNumberGenerator, wild: float, cold: float, scale: float) -> Landform:
	var form := Landform.new()
	form.kind = LandformKind.RIB
	form.half_width = maxf(rng.randf_range(4.2, 8.8) * scale, 4.0)
	form.half_length = maxf(lerpf(20.0, 68.0, pow(rng.randf(), 1.4)) * scale, 18.0)
	form.height = clampf(form.half_width * rng.randf_range(0.85, 1.35) * lerpf(0.85, 1.1, wild), 3.0, 10.0)
	form.bare = rng.randf_range(0.55, 1.0) - 0.3 * cold
	form.variation = rng.randi()
	return form


func _new_crag(rng: RandomNumberGenerator, wild: float, cold: float, scale: float) -> Landform:
	var form := Landform.new()
	form.kind = LandformKind.CRAG
	var across := lerpf(5.2, 11.5, rng.randf()) * scale
	# From a buttress to a wall across the slope
	var stretch := rng.randf_range(0.75, 1.6)
	form.half_width = clampf(across * stretch, 4.0, 12.5)
	form.half_length = clampf(across / stretch, 4.0, 12.5)
	form.height = clampf(across * rng.randf_range(0.7, 1.15) * lerpf(0.85, 1.1, wild), 3.0, 10.0)
	form.bare = rng.randf_range(0.5, 1.0) - 0.3 * cold
	form.variation = rng.randi()
	return form


## Ground a rib or a crag stands on (square metres)
func _footprint(form: Landform) -> float:
	match form.kind:
		LandformKind.RIB:
			return 3.4 * form.half_length * form.half_width
		LandformKind.CRAG:
			return 2.8 * form.half_length * form.half_width
	return 0.0


## Straight down the mountain at a point, taken over a wide enough stretch
## that a hollow in the snow does not turn it
func _fall_line(result: Result, p: Vector2) -> Vector2:
	var reach := 18.0
	var down := Vector2(
		_height_at(result, p - Vector2(reach, 0.0)) - _height_at(result, p + Vector2(reach, 0.0)),
		_height_at(result, p - Vector2(0.0, reach)) - _height_at(result, p + Vector2(0.0, reach)))
	if down.length() < 1.0:
		return _dir
	return down.normalized()


## Nearest sample of one of the grids to a world point (0 beyond the edge)
func _sample_grid(result: Result, grid: PackedFloat32Array, p: Vector2) -> float:
	var x := roundi((p.x - result.world_min.x) / result.cell_size)
	var z := roundi((p.y - result.world_min.y) / result.cell_size)
	if x < 0 or z < 0 or x >= result.grid_size or z >= result.grid_size:
		return 0.0
	return grid[z * result.grid_size + x]


## Take a landform into the list if the ground under it is free and nothing
## else stands within gap metres (negative: they may touch). Returns whether it was.
func _place(result: Result, form: Landform, gap: float) -> bool:
	var radius := form.half_width
	var ends := form.half_length - form.half_width
	if ends < 0.0:
		radius = form.half_length
		ends = 0.0
	var steps := int(ceil(ends / 7.0))
	var spots: Array[Vector3] = []
	for i in range(-steps, steps + 1):
		var p := form.center + form.along * (ends * float(i) / float(maxi(steps, 1)))
		if _sample_grid(result, _free_ground, p) < 0.8:
			return false
		# Its flanks may run out where the ground has to stay, its body may not
		if form.kind != LandformKind.KNOLL and _sample_grid(result, _route_distance, p) < LANDFORM_ROUTE_CLEAR + radius * 0.8:
			return false
		if form.kind == LandformKind.RIB or form.kind == LandformKind.CRAG:
			var s := (p - _summit_xz).dot(_dir)
			if s > 0.0 and s < _axis_length and absf(_offset(s)) > LANDFORM_DIRECT_FROM \
					and absf((p - _summit_xz).dot(_perp)) < LANDFORM_DIRECT_CLEAR + radius:
				return false
		var key := Vector2i((p / LANDFORM_BUCKET).floor())
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				for other: Vector3 in _taken.get(key + Vector2i(dx, dz), []):
					if Vector2(other.x, other.y).distance_to(p) < other.z + radius + gap:
						return false
		spots.append(Vector3(p.x, p.y, radius))
	for spot in spots:
		var key := Vector2i((Vector2(spot.x, spot.y) / LANDFORM_BUCKET).floor())
		if not _taken.has(key):
			_taken[key] = []
		(_taken[key] as Array).append(spot)
	_landforms.append(form)
	return true


# =============================================================================
# LANDFORMS: THEIR SHAPE
# =============================================================================

## The samples of row z (metres from the landform's middle) that lie within
## reach along and beside of it: first and last column, relative to nothing
## but the grid (x > y when there are none)
func _row_span(result: Result, form: Landform, z: float, reach: float, beside: float) -> Vector2i:
	var lo := -INF
	var hi := INF
	var a := form.along
	for strip: Vector3 in [Vector3(a.x, z * a.y, reach), Vector3(-a.y, z * a.x, beside)]:
		if absf(strip.x) < 0.0001:
			if absf(strip.y) > strip.z:
				return Vector2i(1, 0)
			continue
		var e0 := (-strip.z - strip.y) / strip.x
		var e1 := (strip.z - strip.y) / strip.x
		lo = maxf(lo, minf(e0, e1))
		hi = minf(hi, maxf(e0, e1))
	if lo > hi:
		return Vector2i(1, 0)
	var x0 := form.center.x - result.world_min.x
	return Vector2i(
		maxi(0, int(ceil((x0 + lo) / result.cell_size))),
		mini(result.grid_size - 1, int(floor((x0 + hi) / result.cell_size))))


## First and last row of the grid within reach metres of a landform's middle
func _rows(result: Result, form: Landform, reach: float) -> Vector2i:
	var z0 := form.center.y - result.world_min.y
	return Vector2i(
		maxi(0, int(ceil((z0 - reach) / result.cell_size))),
		mini(result.grid_size - 1, int(floor((z0 + reach) / result.cell_size))))


## A rib: a broken crest running down the fall line. It rises in steps, each
## one levelling off towards its lower end and breaking away there, with gaps
## between some of them; one flank is steeper than the other.
func _stamp_rib(result: Result, form: Landform) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = form.variation
	var n := int(ceil(2.0 * form.half_length)) + 1
	var crest := _zeros(n)
	var ledge := _zeros(n)
	var bend := _zeros(n)
	var width := _zeros(n)
	var i := 0
	while i < n:
		var length := rng.randi_range(8, 22)
		var top := rng.randf_range(0.7, 1.0)
		if i > 10 and rng.randf() < 0.24:
			top = rng.randf_range(0.02, 0.25)
			length = rng.randi_range(5, 10)
		var foot := top * rng.randf_range(0.4, 0.8)
		for k in range(mini(length, n - i)):
			var f := float(k) / float(length)
			crest[i + k] = lerpf(foot, top, f)
			ledge[i + k] = 1.0 - f
		i += length
	crest = _box_blur(crest, 1)
	var wander := rng.randf_range(-5000.0, 5000.0)
	for k in range(n):
		var ends := smoothstep(0.0, 13.0, float(k)) * smoothstep(0.0, 7.0, float(n - 1 - k))
		crest[k] *= ends
		bend[k] = _outline.get_noise_2d(wander + float(k) * 0.4, 0.0) * form.half_width * 1.1
		width[k] = form.half_width * (0.9 + 0.45 * _outline.get_noise_2d(wander + float(k) * 0.9, 400.0)) * lerpf(0.55, 1.0, ends)
	# Flat top as a share of the width: the flanks stay two samples wide, or the
	# grid would cut them into a row of even teeth
	var broadest := clampf(1.0 - 4.4 / form.half_width, 0.0, 0.5)
	var core_left := rng.randf_range(0.0, broadest)
	var core_right := rng.randf_range(0.0, broadest)
	var rubble_side := -1.0 if core_left < core_right else 1.0
	var snow_kept := 0.75 - 0.55 * form.bare

	var cell := result.cell_size
	var ax := form.along.x
	var az := form.along.y
	var beside := form.half_width * 2.1 + 3.0
	var below := form.half_width * 1.4 + 3.0
	var rows := _rows(result, form, form.half_length + below + beside)
	for gz in range(rows.x, rows.y + 1):
		var wz := result.world_min.y + float(gz) * cell
		var rz := wz - form.center.y
		var span := _row_span(result, form, rz, form.half_length + below, beside)
		for gx in range(span.x, span.y + 1):
			var index := gz * result.grid_size + gx
			var room := _free_ground[index]
			if room <= 0.0:
				continue
			var wx := result.world_min.x + float(gx) * cell
			var rx := wx - form.center.x
			var t := rx * ax + rz * az + form.half_length
			if t < 0.0:
				continue
			var k := mini(int(t), n - 1)
			var u := rz * ax - rx * az - bend[k]
			var edge := _outline.get_noise_2d(wx, wz)
			var facet := _facets.get_noise_2d(wx, wz)
			var r := absf(u) / width[k] + 0.4 * edge + 0.14 * facet
			var core := core_left if u < 0.0 else core_right
			var body := clampf((1.0 - r) / (1.0 - core), 0.0, 1.0)
			var h := 0.0
			if body > 0.0 and t < float(n):
				h = form.height * crest[k] * (body + 0.2 * facet * minf(body * 2.0, 1.0))
				if h > 0.0:
					h *= room
					if h > _rock[index]:
						_rock[index] = h
					# Bare along the shoulders, snow where the crest lies back
					var stands := clampf(h / 1.8, 0.0, 1.0)
					var bare := stands * (0.66 + 0.3 * body) + 0.3 * facet + 0.5 * edge
					bare -= snow_kept * ledge[k] * smoothstep(0.55, 0.95, body)
					bare = clampf(bare * (0.75 + 0.25 * form.bare), LANDFORM_WINDSWEPT, 1.0) * room
					if bare > _bareness[index]:
						_bareness[index] = bare
			# Stones along the foot of the gentler flank and below the end
			if h < 1.0:
				var fan := 0.0
				if t >= float(n) - 7.0:
					fan = 1.05 - (t - float(n) + 7.0) / (below + 7.0) - 0.6 * maxf(absf(u) / form.half_width - 0.7, 0.0)
				elif u * rubble_side > 0.0:
					fan = 0.95 - 1.1 * maxf(r - 1.0, 0.0) - 0.5 * (1.0 - crest[k])
				var stones := clampf((fan + 0.2 * facet + 0.8 * edge) * room, 0.0, 1.0)
				if stones > _rubble[index]:
					_rubble[index] = stones


## A crag: one to three blocks standing out of the slope, their tops lying
## nearer level than the ground, so that they are highest and steepest on the
## downhill side, and a fan of stones below
func _stamp_crag(result: Result, form: Landform) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = form.variation
	# Blocks: middle (along, across), radius as a share of the crag's, height share
	var blocks: Array[Vector4] = [Vector4(rng.randf_range(-0.1, 0.15), rng.randf_range(-0.15, 0.15), rng.randf_range(0.68, 0.9), 1.0)]
	for _k in range(rng.randi_range(0, 2)):
		var angle := rng.randf_range(0.0, TAU)
		blocks.append(Vector4(0.55 * cos(angle), 0.6 * sin(angle), rng.randf_range(0.35, 0.55), rng.randf_range(0.45, 0.85)))
	var snow_kept := 0.95 - 0.6 * form.bare

	var cell := result.cell_size
	var ax := form.along.x
	var az := form.along.y
	var fan_length := form.half_length * 1.5 + 4.0
	var reach := form.half_length + fan_length
	var beside := form.half_width * 1.5 + 2.0
	var rows := _rows(result, form, reach + beside)
	for gz in range(rows.x, rows.y + 1):
		var wz := result.world_min.y + float(gz) * cell
		var rz := wz - form.center.y
		var span := _row_span(result, form, rz, reach, beside)
		for gx in range(span.x, span.y + 1):
			var index := gz * result.grid_size + gx
			var room := _free_ground[index]
			if room <= 0.0:
				continue
			var wx := result.world_min.x + float(gx) * cell
			var rx := wx - form.center.x
			var t := (rx * ax + rz * az) / form.half_length
			if t < -1.4:
				continue
			var u := (rz * ax - rx * az) / form.half_width
			var edge := _outline.get_noise_2d(wx, wz)
			var facet := _facets.get_noise_2d(wx, wz)
			var h := 0.0
			var body := 0.0
			for block in blocks:
				var dt := (t - block.x) / block.z
				var du := (u - block.y) / block.z
				var r := sqrt(dt * dt + du * du) + 0.38 * edge
				if r >= 1.0:
					continue
				# Steep below, running back into the slope above
				var core := lerpf(0.15, 0.62, clampf(dt * 0.7 + 0.5, 0.0, 1.0))
				var b := minf((1.0 - r) / (1.0 - core), 1.0)
				var top := form.height * block.w * lerpf(0.4, 1.0, clampf(dt * 0.6 + 0.6, 0.0, 1.0))
				if top * b > h:
					h = top * b
					body = b
			if h > 0.0:
				h *= (1.0 + 0.22 * facet) * room
				if h > _rock[index]:
					_rock[index] = h
				var stands := clampf(h / 1.8, 0.0, 1.0)
				# The top keeps snow on its uphill part, the lip and the faces are blown clear
				var bare := stands * (0.95 - 0.15 * body) + 0.3 * facet + 0.5 * edge
				bare -= snow_kept * smoothstep(0.7, 1.0, body) * clampf(0.75 - 0.9 * t, 0.0, 1.0)
				bare = clampf(bare * (0.75 + 0.25 * form.bare), LANDFORM_WINDSWEPT, 1.0) * room
				if bare > _bareness[index]:
					_bareness[index] = bare
			if h < 1.0 and t > 0.1:
				var out := (t * form.half_length - 0.55 * form.half_length) / fan_length
				var fan := 1.15 - out - 0.75 * maxf(absf(u) - 0.55 - 0.35 * out, 0.0)
				var stones := clampf((fan + 0.2 * facet + 0.8 * edge) * room, 0.0, 1.0)
				if stones > _rubble[index]:
					_rubble[index] = stones
				# The stones lie a little proud of the slope
				_soft[index] += 0.09 * form.height * clampf(fan, 0.0, 1.0) * room


## A gully: a trough down the fall line, deepest part-way down
func _stamp_gully(result: Result, form: Landform) -> void:
	var cell := result.cell_size
	var ax := form.along.x
	var az := form.along.y
	var wander := float(form.variation % 9973)
	var beside := form.half_width * 1.7
	var rows := _rows(result, form, form.half_length + beside)
	for gz in range(rows.x, rows.y + 1):
		var wz := result.world_min.y + float(gz) * cell
		var rz := wz - form.center.y
		var span := _row_span(result, form, rz, form.half_length, beside)
		for gx in range(span.x, span.y + 1):
			var index := gz * result.grid_size + gx
			var room := _free_ground[index]
			if room <= 0.0:
				continue
			var wx := result.world_min.x + float(gx) * cell
			var rx := wx - form.center.x
			var t := (rx * ax + rz * az) / form.half_length
			var u := rz * ax - rx * az
			u -= _outline.get_noise_2d(wander + t * form.half_length * 0.5, 900.0) * form.half_width * 0.9
			var r := absf(u) / form.half_width + 0.3 * _outline.get_noise_2d(wx, wz)
			if r >= 1.0:
				continue
			var depth := (1.0 - smoothstep(0.05, 1.0, r)) * smoothstep(0.0, 0.35, 1.0 - absf(t))
			_soft[index] += form.height * depth * room


## A knoll: a roll of old snow, long with the wind, its lee side the steeper
func _stamp_knoll(result: Result, form: Landform) -> void:
	var cell := result.cell_size
	var ax := form.along.x
	var az := form.along.y
	var rows := _rows(result, form, (form.half_length + form.half_width) * 1.2)
	for gz in range(rows.x, rows.y + 1):
		var wz := result.world_min.y + float(gz) * cell
		var rz := wz - form.center.y
		var span := _row_span(result, form, rz, form.half_length * 1.2, form.half_width * 1.2)
		for gx in range(span.x, span.y + 1):
			var index := gz * result.grid_size + gx
			var room := _free_ground[index]
			if room <= 0.0:
				continue
			var wx := result.world_min.x + float(gx) * cell
			var rx := wx - form.center.x
			var t := (rx * ax + rz * az) / form.half_length
			var u := (rz * ax - rx * az) / form.half_width
			# The highest point lies towards the lee
			t = (t - 0.3) / (0.7 if t > 0.3 else 1.3)
			var edge := _outline.get_noise_2d(wx, wz)
			var r2 := t * t + u * u + 0.55 * edge
			if r2 >= 1.0:
				continue
			var body := 1.0 - maxf(r2, 0.0)
			body *= body
			_soft[index] += form.height * body * room
			var bare := LANDFORM_WINDSWEPT * room
			if form.bare > 0.0:
				# Scoured on the side the wind comes from
				bare = clampf((form.bare * (body - 0.25 * t) + 0.6 * _facets.get_noise_2d(wx, wz)) * room, bare, 0.7)
			if bare > _bareness[index]:
				_bareness[index] = bare


## Steep ground is rock, and rock is not smooth: buttresses and hollows on the
## cliff bands and on every other face too steep to hold snow
func _break_up_faces(result: Result) -> void:
	var grid := result.grid_size
	var heights := result.heights
	var over := 1.0 / (2.0 * result.cell_size)
	for z in range(1, grid - 1):
		var row := z * grid
		var wz := result.world_min.y + float(z) * result.cell_size
		for index in range(row + 1, row + grid - 1):
			var gx := heights[index + 1] - heights[index - 1]
			var gz := heights[index + grid] - heights[index - grid]
			var steep := (gx * gx + gz * gz) * over * over
			if steep < FACE_GRADE_SQUARED:
				continue
			var room := _free_ground[index]
			if room <= 0.0:
				continue
			var wx := result.world_min.x + float(index - row) * result.cell_size
			var rough := 3.4 * _outline.get_noise_2d(wx * 1.3, wz * 1.3) + 1.5 * _facets.get_noise_2d(wx, wz)
			_soft[index] += rough * room * smoothstep(FACE_GRADE_SQUARED, 1.9, steep)


## Put what was stamped onto the heights. Near the corridor the rock is then
## brought down wherever it stands more than a step above the sample beside
## it, never below the face it stands on; and single samples that stick out of
## the ground everywhere are brought in line with those around them.
func _raise_landforms(result: Result, bottom: float) -> void:
	var ground := result.heights.duplicate()
	var heights := result.heights
	var shaped := PackedInt32Array()
	var near := PackedInt32Array()
	var bed := PackedFloat32Array()
	var grid := result.grid_size
	# The summit stays the highest point and the foot of the mountain the
	# lowest: the snow line and the treeline are measured between them
	var top := _summit_elevation - 1.0
	var low := PackedInt32Array()
	for index in range(_rock.size()):
		var rock := _rock[index]
		var soft := _soft[index]
		if rock == 0.0 and soft == 0.0:
			continue
		var before := heights[index]
		heights[index] = clampf(before + rock + soft, minf(before, bottom), maxf(before, top))
		var x := index % grid
		if x == 0 or x == grid - 1 or index < grid or index >= grid * (grid - 1):
			continue
		shaped.append(index)
		if _route_distance[index] < LANDFORM_LOW_REACH:
			low.append(index)
		if rock > 0.0 and _route_distance[index] < LANDFORM_GENTLE_DISTANCE:
			near.append(index)
			bed.append(before)
	for sweep in range(4):
		for k in range(near.size()):
			var from := k if sweep % 2 == 0 else near.size() - 1 - k
			var i := near[from]
			var most := minf(minf(heights[i - 1], heights[i + 1]), minf(heights[i - grid], heights[i + grid])) + LANDFORM_MAX_STEP
			if heights[i] > most:
				heights[i] = minf(heights[i], maxf(most, bed[from]))
	_lower_steps_by_the_route(heights, ground, low, grid)
	for i in shaped:
		var height := heights[i]
		var west := heights[i - 1]
		var east := heights[i + 1]
		if height > west + LANDFORM_MAX_TOOTH and height > east + LANDFORM_MAX_TOOTH:
			var most := maxf(maxf(west, east), maxf(heights[i - grid], heights[i + grid]))
			most = maxf(most, maxf(maxf(heights[i - grid - 1], heights[i - grid + 1]), maxf(heights[i + grid - 1], heights[i + grid + 1])))
			heights[i] = minf(height, most + LANDFORM_MAX_TOOTH)
		elif height < west - LANDFORM_MAX_HOLE and height < east - LANDFORM_MAX_HOLE:
			var least := minf(minf(west, east), minf(heights[i - grid], heights[i + grid]))
			least = minf(least, minf(minf(heights[i - grid - 1], heights[i - grid + 1]), minf(heights[i + grid - 1], heights[i + grid + 1])))
			heights[i] = maxf(height, least - LANDFORM_MAX_HOLE)
	result.heights = heights


## Whatever stands or is cut close to the route comes down in steps that one
## can take without hands: nowhere there does the change from one sample to the
## next, across the corner too, exceed LANDFORM_LOW_STEP. ground is the
## mountain without landforms, low the samples to look at, in the grid's order.
## Going over them there and back carries the limit on from one to the next.
func _lower_steps_by_the_route(heights: PackedFloat32Array, ground: PackedFloat32Array, low: PackedInt32Array, grid: int) -> void:
	var around: Array[int] = [-1, 1, -grid, grid, -grid - 1, -grid + 1, grid - 1, grid + 1]
	for sweep in range(4):
		var lowered := false
		for k in range(low.size()):
			var i := low[k if sweep % 2 == 0 else low.size() - 1 - k]
			var change := heights[i] - ground[i]
			if absf(change) < 0.05:
				continue
			var limit := change
			for step in around:
				if minf(_route_distance[i], _route_distance[i + step]) > LANDFORM_LOW_DISTANCE:
					continue
				var beside := heights[i + step] - ground[i + step]
				if change > 0.0:
					limit = minf(limit, maxf(beside + LANDFORM_LOW_STEP, 0.0))
				else:
					limit = maxf(limit, minf(beside - LANDFORM_LOW_STEP, 0.0))
			if limit != change:
				heights[i] = ground[i] + limit
				lowered = true
		if not lowered:
			return


# =============================================================================
# CLOSE TO THE ROUTE: OUTCROPS, CLEAR PATCHES, DRIFTS
# =============================================================================

## Break up the open snow where the climber passes. Comes after the other
## landforms have been stamped, because it fills in what they leave empty: a
## stretch with a rib beside it gets little, a bare one gets the most.
func _build_near_ground(result: Result, lowest: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = result.seed + 51437
	_pieces.clear()
	_shapes_made.resize(OutcropShape.size())
	_shapes_made.fill(0)
	var snow_line := lowest + (_summit_elevation - lowest) * SNOW_LINE_FRACTION
	_dress_plateaus(result, rng)
	for side: float in [-1.0, 1.0]:
		var s := rng.randf_range(20.0, 30.0)
		while s < _axis_length - 26.0:
			_outcrop_beside_route(result, rng, s, side, snow_line)
			s += rng.randf_range(6.0, 18.0)
	for side: float in [-1.0, 1.0]:
		var s := rng.randf_range(3.0, 10.0)
		while s < _axis_length - 6.0:
			_dress_stretch(result, rng, s, side, snow_line)
			s += rng.randf_range(6.5, 12.5)
	_fill_gaps(result, rng, snow_line)
	_dress_face(result, rng)
	_lay_drifts(result, rng)
	_break_up_ice(result)


## An outcrop beside the route, more often close to it than further off. Fewer
## come where rock takes up much of the ground already.
func _outcrop_beside_route(result: Result, rng: RandomNumberGenerator, s: float, side: float, snow_line: float) -> void:
	var share := _covered_share(result, s, side, NEAR_BANDS[1], snow_line)
	if rng.randf() < smoothstep(0.2, 0.6, share):
		return
	var close := rng.randf() < OUTCROP_CLOSE
	for _try in range(8):
		var form := _new_outcrop(rng, rng.randf_range(0.8, 1.25) if close else 1.0)
		# Close by, its near side lies level with the snow, as bare slabs
		var off := OUTCROP_ROUTE_CLEAR + 0.8 * minf(form.half_width, form.half_length) + rng.randf_range(0.0, 4.5)
		if not close:
			off = rng.randf_range(15.0, 32.0)
		if _outcrop_at(result, form, _beside_route(s + rng.randf_range(-6.0, 6.0), side, off), 2.5):
			return


## Patches on one side of about ten metres of the route. What lies next to the
## line, close to it and further off are looked at by themselves: the nearest
## ground fills most of the view and must not be bare because a crag stands
## behind it
func _dress_stretch(result: Result, rng: RandomNumberGenerator, s: float, side: float, snow_line: float) -> void:
	for band in NEAR_BANDS:
		var area := NEAR_WINDOW * (band.y - band.x)
		var wanted := (rng.randf_range(band.z, band.w) - _covered_share(result, s, side, band, snow_line)) * area
		for _try in range(4):
			if wanted < 8.0:
				break
			# Of a few places the one that stands out most in the wind
			var best := Vector2.ZERO
			var most := -INF
			for _k in range(6):
				var p := _beside_route(s + rng.randf_range(-6.0, 6.0), side, rng.randf_range(band.x + 1.0, band.y))
				var exposure := _exposure(result, p) + rng.randf_range(0.0, 0.15)
				if exposure > most:
					most = exposure
					best = p
			wanted -= _clear_patch(result, rng, best, rng.randf_range(0.55, 0.85) if band.x < 15.0 else 0.95)


## From every point of the route a few separate pieces of rock are to be seen
## close by. Counts the outcrops and patches made so far, which never touch each
## other, and clears another patch wherever there are too few. Those below the
## snow line do not count: the ground round them is rock as well.
func _fill_gaps(result: Result, rng: RandomNumberGenerator, snow_line: float) -> void:
	var separate: Array[Vector2] = []
	for piece in _pieces:
		if _sample_grid(result, result.heights, piece) > snow_line:
			separate.append(piece)
	var s := 0.0
	while s <= _axis_length:
		var here := _corridor_point(s)
		var seen := 0
		for piece in separate:
			var away := piece.distance_squared_to(here)
			if away > 49.0 and away < 729.0:
				seen += 1
		for attempt in range(40):
			if seen >= NEAR_PIECES:
				break
			var side := 1.0 if rng.randf() < 0.5 else -1.0
			var p := _beside_route(s + rng.randf_range(-15.0, 15.0), side, rng.randf_range(7.0, 21.0))
			# In a hollow only where nothing else is free
			if attempt < 24 and _exposure(result, p) < 0.1:
				continue
			if _sample_grid(result, result.heights, p) > snow_line and _clear_patch(result, rng, p, 0.7) >= 12.0:
				separate.append(p)
				seen += 1
		s += 6.0


## The summit and base camp are seen all round: patches on them and round
## them, and rock where their level ground ends
func _dress_plateaus(result: Result, rng: RandomNumberGenerator) -> void:
	for middle: Vector2 in [_summit_xz, _base_xz]:
		var nearest := 7.5 if middle == _summit_xz else 15.0
		var turn := rng.randf_range(0.0, TAU)
		for k in range(9):
			var angle := turn + (float(k) + rng.randf_range(-0.3, 0.3)) * TAU / 9.0
			_clear_patch(result, rng, middle + Vector2.from_angle(angle) * rng.randf_range(nearest, nearest + 13.0), 0.75)
		for k in range(5):
			var angle := turn + (float(k) + rng.randf_range(-0.3, 0.3)) * TAU / 5.0
			for _try in range(3):
				var form := _new_outcrop(rng, 0.9)
				if _outcrop_at(result, form, middle + Vector2.from_angle(angle) * rng.randf_range(26.0, 36.0), 2.5):
					break


## The same further off, thinly: most of it where rock shows already and on
## shoulders and level ground, so that the long steep slopes stay open
func _dress_face(result: Result, rng: RandomNumberGenerator) -> void:
	var span := float(result.grid_size - 1) * result.cell_size
	for _k in range(FACE_TRIES):
		var p := result.world_min + Vector2(rng.randf_range(10.0, span - 10.0), rng.randf_range(10.0, span - 10.0))
		var chance := rng.randf()
		var outcrop := rng.randf() < 0.4
		var away := _sample_grid(result, _route_distance, p)
		if away < 34.0:
			continue
		var rocky := smoothstep(-0.2, 0.5, _rocky.get_noise_2d(p.x, p.y))
		var level := 1.0 - smoothstep(0.42, 0.55, _grade(result, p))
		if chance > maxf(0.7 * level, 0.45 * rocky) * (1.0 - 0.5 * smoothstep(120.0, 300.0, away)):
			continue
		if outcrop:
			_outcrop_at(result, _new_outcrop(rng, 1.0), p, 4.0)
		elif _exposure(result, p) > -0.3:
			_clear_patch(result, rng, p, 1.0)


func _beside_route(s: float, side: float, off: float) -> Vector2:
	var at := clampf(s, 0.0, _axis_length)
	var tangent := (_dir + _perp * _offset_d1(at)).normalized()
	return _corridor_point(at) + Vector2(-tangent.y, tangent.x) * side * off


## How much of the ground beside the route is no snow, in a window that is
## NEAR_WINDOW long and reaches from band.x to band.y metres off the line
func _covered_share(result: Result, s: float, side: float, band: Vector4, snow_line: float) -> float:
	var covered := 0
	var seen := 0
	var rows := ceili((band.y - band.x) / 2.6)
	for step in range(5):
		var at := clampf(s + NEAR_WINDOW * (0.25 * float(step) - 0.5), 0.0, _axis_length)
		var tangent := (_dir + _perp * _offset_d1(at)).normalized()
		var foot := _corridor_point(at)
		var across := Vector2(-tangent.y, tangent.x) * side
		for k in range(rows):
			var index := _index_at(result, foot + across * lerpf(band.x, band.y, (float(k) + 0.5) / float(rows)))
			if index < 0:
				continue
			seen += 1
			if _is_covered(index) or result.heights[index] < snow_line or _is_steep(result, index):
				covered += 1
	return float(covered) / float(maxi(seen, 1))


## Rock or stones show here, or will when the landforms are raised
func _is_covered(index: int) -> bool:
	return _bareness[index] >= 0.45 or _rubble[index] >= 0.45 or _rock[index] > 0.3


## Too steep for snow to stay (about 44 degrees)
func _is_steep(result: Result, index: int) -> bool:
	var heights := result.heights
	var gx := heights[index + 1] - heights[index - 1]
	var gz := heights[index + result.grid_size] - heights[index - result.grid_size]
	var limit := 2.0 * result.cell_size * 0.96
	return gx * gx + gz * gz > limit * limit


## Index of the sample nearest a world point, -1 at the edge and beyond it
func _index_at(result: Result, p: Vector2) -> int:
	var x := roundi((p.x - result.world_min.x) / result.cell_size)
	var z := roundi((p.y - result.world_min.y) / result.cell_size)
	if x < 1 or z < 1 or x >= result.grid_size - 1 or z >= result.grid_size - 1:
		return -1
	return z * result.grid_size + x


## How far a place stands out over the ground round it (metres)
func _exposure(result: Result, p: Vector2) -> float:
	var sum := 0.0
	for out: Vector2 in [Vector2(7.0, 0.0), Vector2(-7.0, 0.0), Vector2(0.0, 7.0), Vector2(0.0, -7.0)]:
		sum += _sample_grid(result, result.heights, p + out)
	return _sample_grid(result, result.heights, p) - 0.25 * sum


## Steepness of the ground, taken over eight metres (rise over run)
func _grade(result: Result, p: Vector2) -> float:
	return Vector2(
		_sample_grid(result, result.heights, p + Vector2(4.0, 0.0)) - _sample_grid(result, result.heights, p - Vector2(4.0, 0.0)),
		_sample_grid(result, result.heights, p + Vector2(0.0, 4.0)) - _sample_grid(result, result.heights, p - Vector2(0.0, 4.0))).length() / 8.0


## Off the ice and its moraines with reach metres to spare
func _is_off_the_ice(p: Vector2, reach: float) -> bool:
	if _glacier == null:
		return true
	var from_summit := p - _summit_xz
	return _distance_to_ice(from_summit.dot(_dir), from_summit.dot(_perp)) > LANDFORM_ICE_CLEAR + reach


func _new_outcrop(rng: RandomNumberGenerator, scale: float) -> Landform:
	var form := Landform.new()
	form.kind = LandformKind.OUTCROP
	# Of two shapes the one that stands here less often, so that all are to be seen
	form.shape = rng.randi_range(0, OutcropShape.size() - 1)
	var other := rng.randi_range(0, OutcropShape.size() - 1)
	if _shapes_made[other] < _shapes_made[form.shape]:
		form.shape = other
	match form.shape:
		OutcropShape.SLAB:
			form.half_length = rng.randf_range(2.8, 5.0)
			form.half_width = rng.randf_range(3.0, 5.4)
			form.height = rng.randf_range(1.2, 2.8)
		OutcropShape.LEDGES:
			form.half_length = rng.randf_range(4.2, 6.8)
			form.half_width = rng.randf_range(3.2, 6.0)
			form.height = rng.randf_range(1.2, 2.4)
		OutcropShape.BAND:
			form.half_length = rng.randf_range(2.5, 3.4)
			form.half_width = rng.randf_range(4.2, 7.0)
			form.height = rng.randf_range(1.5, 3.2)
		OutcropShape.TOR:
			form.half_length = rng.randf_range(3.0, 4.2)
			form.half_width = form.half_length * rng.randf_range(0.85, 1.2)
			form.height = rng.randf_range(2.4, 4.0)
		OutcropShape.SPINE:
			form.half_length = rng.randf_range(4.2, 7.0)
			form.half_width = rng.randf_range(2.6, 3.4)
			form.height = rng.randf_range(1.4, 3.0)
	form.half_length = minf(form.half_length * scale, 7.0)
	form.half_width = minf(form.half_width * scale, 7.0)
	form.bare = rng.randf_range(0.6, 1.0)
	form.variation = rng.randi()
	return form


## Build an outcrop at a point if the ground there is free: nothing else
## within gap metres of it, not too steep, clear of the ice, of both plateaus
## and of the direct route. Returns whether it was.
func _outcrop_at(result: Result, form: Landform, p: Vector2, gap: float) -> bool:
	var index := _index_at(result, p)
	var reach := maxf(form.half_length, form.half_width)
	if index < 0 or _is_covered(index) or _route_distance[index] < OUTCROP_ROUTE_CLEAR + minf(form.half_length, form.half_width) * 0.5:
		return false
	if p.distance_to(_summit_xz) < LANDFORM_SUMMIT_CLEAR + reach or p.distance_to(_base_xz) < LANDFORM_CAMP_CLEAR + reach:
		return false
	var s := (p - _summit_xz).dot(_dir)
	if s > 0.0 and s < _axis_length and absf(_offset(s)) > LANDFORM_DIRECT_FROM \
			and absf((p - _summit_xz).dot(_perp)) < LANDFORM_DIRECT_CLEAR + reach:
		return false
	if not _is_off_the_ice(p, reach * 1.5) or _grade(result, p) > OUTCROP_MAX_GRADE:
		return false
	form.center = p
	form.along = _fall_line(result, p).rotated(float(form.variation % 100) * 0.01 - 0.5)
	var across := Vector2(-form.along.y, form.along.x)
	var ahead := form.along * (form.half_length + gap)
	var aside := across * (form.half_width + gap)
	for out: Vector2 in [ahead, -ahead, aside, -aside, (ahead + aside) * 0.7, (ahead - aside) * 0.7, (aside - ahead) * 0.7, (ahead + aside) * -0.7]:
		index = _index_at(result, p + out)
		if index < 0 or _is_covered(index) or _soft[index] < -0.5:
			return false
	_stamp_outcrop(result, form)
	_shapes_made[form.shape] += 1
	return true


## An outcrop: bedrock breaking through the snow. Seen from above it is buried
## in the slope, on its lower side it breaks off: as one slab, in ledges, as a
## band across the slope, as a pile of blocks or as a low broken spine.
func _stamp_outcrop(result: Result, form: Landform) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = form.variation
	var ax := form.along.x
	var az := form.along.y
	var bend := rng.randf_range(-1.4, 1.4)
	var lean := rng.randf_range(-0.35, 0.35)
	var ledges := 3.0 if form.half_length > 5.4 else 2.0
	var beat := rng.randf_range(3.6, 5.2)
	var offset := rng.randf_range(0.0, beat)
	var split := Vector2(rng.randf_range(-0.4, 0.4), rng.randf_range(0.3, 0.6) * (1.0 if rng.randf() < 0.5 else -1.0))
	var snow_kept := rng.randf_range(0.2, 0.9) * (1.3 - form.bare)

	# Its shape is worked out on a patch of its own first, with a rim left free
	var cell := result.cell_size
	var reach := maxf(form.half_length, form.half_width) * 1.25 + 3.0
	var side := int(ceil(2.0 * reach / cell)) + 3
	var x0 := int(floor((form.center.x - reach - result.world_min.x) / cell)) - 1
	var z0 := int(floor((form.center.y - reach - result.world_min.y) / cell)) - 1
	var grid := result.grid_size
	if x0 < 1 or z0 < 1 or x0 + side >= grid - 1 or z0 + side >= grid - 1:
		return
	var rise := _zeros(side * side)
	var bare := _zeros(side * side)
	for gz in range(1, side - 1):
		var wz := result.world_min.y + float(z0 + gz) * cell
		var rz := wz - form.center.y
		for gx in range(1, side - 1):
			var wx := result.world_min.x + float(x0 + gx) * cell
			var rx := wx - form.center.x
			var along := rx * ax + rz * az
			var t := along / form.half_length
			var u := (rz * ax - rx * az) / form.half_width
			if absf(t) > 1.7 or absf(u) > 1.7:
				continue
			var index := (z0 + gz) * grid + x0 + gx
			var route := _route_distance[index]
			if route < PATCH_ROUTE_CLEAR:
				continue
			var edge := _outline.get_noise_2d(wx * 2.3, wz * 2.3)
			var facet := _facets.get_noise_2d(wx * 1.3, wz * 1.3)
			# Between a square and a circle, with a ragged outline
			var r := 0.5 * (maxf(absf(t), absf(u)) + sqrt(t * t + u * u)) + 0.34 * edge + 0.12 * facet
			var h := 0.0
			match form.shape:
				OutcropShape.SLAB:
					h = lerpf(0.3, 1.0, smoothstep(-0.9, 0.5, t + lean * u)) * clampf((1.0 - r) / 0.3, 0.0, 1.0)
				OutcropShape.LEDGES:
					var stair := (t + 1.0 + 0.25 * bend * u) * 0.5 * ledges
					h = lerpf(0.3, 1.0, stair - floorf(stair)) * clampf((1.0 - r) / 0.3, 0.0, 1.0)
				OutcropShape.BAND:
					r = maxf(absf(t - bend * 0.4 * (u * u - 0.4)), absf(u)) + 0.3 * edge + 0.1 * facet
					h = lerpf(0.55, 1.0, clampf(0.5 + 0.5 * facet + lean * u, 0.0, 1.0)) * clampf((1.0 - r) / 0.35, 0.0, 1.0)
				OutcropShape.TOR:
					var other := sqrt((t - split.x) * (t - split.x) + (u - split.y) * (u - split.y)) / 0.62 + 0.3 * edge
					var main := sqrt((t + split.x) * (t + split.x) + (u + split.y * 0.6) * (u + split.y * 0.6)) / 0.8 + 0.3 * edge
					h = maxf(clampf((1.0 - main) / 0.55, 0.0, 1.0), 0.62 * clampf((1.0 - other) / 0.5, 0.0, 1.0))
					r = minf(main, other)
				OutcropShape.SPINE:
					r = sqrt(t * t * t * t + (u + 0.5 * bend * t * 0.5) * (u + 0.5 * bend * t * 0.5)) + 0.35 * edge
					h = lerpf(0.35, 1.0, fposmod(along + offset, beat) / beat) * clampf((1.0 - r) / 0.5, 0.0, 1.0)
			var at := gz * side + gx
			var stones := 0.0
			if h > 0.0:
				bare[at] = 0.5 + 0.55 * minf(h * 2.0, 1.0) + 0.3 * facet - snow_kept * smoothstep(0.35, -0.7, t)
				rise[at] = form.height * h * (1.0 + 0.25 * facet) * clampf((route - OUTCROP_ROUTE_CLEAR) / OUTCROP_ROUTE_FADE, 0.0, 1.0)
			else:
				# Stones along its foot, most of them below it
				stones = 0.95 - (0.55 if t > 0.3 else 1.5) * (r - 1.0) * minf(form.half_length, form.half_width) / 1.6 + 0.9 * facet
			if stones > _rubble[index]:
				_rubble[index] = minf(stones, 1.0)
	form.height = _ease_steps(rise, side, x0, z0, grid)
	for at in range(side * side):
		var clear := bare[at]
		if clear <= 0.0:
			continue
		var index := (z0 + at / side) * grid + x0 + at % side
		if rise[at] > _rock[index]:
			_rock[index] = rise[at]
		clear = clampf(clear, LANDFORM_WINDSWEPT, 1.0)
		if clear > _bareness[index]:
			_bareness[index] = clear
	# What the edge of the free ground has left flat is a clear patch and no more
	if form.height >= OUTCROP_LEAST_HEIGHT:
		_landforms.append(form)
	_pieces.append(form.center)


## Bring a square of raised ground down until no sample stands more than a step
## over any beside it: a low one close to the route, so that it can be walked
## over there. Two passes, there and back, carry the limit all the way across.
## Returns the highest that is left.
func _ease_steps(rise: PackedFloat32Array, side: int, x0: int, z0: int, grid: int) -> float:
	var highest := 0.0
	for at in range(side + 1, side * (side - 1) - 1):
		if rise[at] > 0.0:
			_ease_step(rise, at, [-1, -side - 1, -side, -side + 1], side, x0, z0, grid)
	for at in range(side * (side - 1) - 2, side, -1):
		if rise[at] > 0.0:
			_ease_step(rise, at, [1, side - 1, side, side + 1], side, x0, z0, grid)
			highest = maxf(highest, rise[at])
	return highest


func _ease_step(rise: PackedFloat32Array, at: int, steps: Array[int], side: int, x0: int, z0: int, grid: int) -> void:
	var here := _route_distance[(z0 + at / side) * grid + x0 + at % side]
	for step in steps:
		var other := at + step
		var most := rise[other] + OUTCROP_LOW_STEP
		if rise[at] <= most:
			continue
		if minf(here, _route_distance[(z0 + other / side) * grid + x0 + other % side]) > OUTCROP_LOW_DISTANCE:
			most += OUTCROP_STEP - OUTCROP_LOW_STEP
		rise[at] = minf(rise[at], most)


## A patch the wind has blown clear: bedrock or frost-shattered stones, long
## down the slope, with snow left in it and stones round its edge. The ground
## keeps its height. Returns the square metres it took, 0 where something
## shows already.
func _clear_patch(result: Result, rng: RandomNumberGenerator, p: Vector2, scale: float) -> float:
	var half_length := rng.randf_range(2.4, 7.0) * scale
	var half_width := minf(rng.randf_range(1.6, 4.2) * scale, half_length)
	var stony := rng.randf()
	var turn := rng.randf_range(-0.6, 0.6)
	var middle := _index_at(result, p)
	if middle < 0 or _is_covered(middle) or _route_distance[middle] < PATCH_ROUTE_CLEAR:
		return 0.0
	if p.distance_to(_base_xz) < PATCH_CAMP_CLEAR + half_width or not _is_off_the_ice(p, 0.0):
		return 0.0
	var along := _fall_line(result, p).rotated(turn)
	for reach_down: float in [-0.7, 0.0, 0.7]:
		if _grade(result, p + along * half_length * reach_down) > PATCH_STONES_GRADE:
			stony = 0.0
	# Snow all round it keeps it a piece of its own
	var ahead := along * (half_length + PATCH_GAP)
	var aside := Vector2(-along.y, along.x) * (half_width + PATCH_GAP)
	for out: Vector2 in [ahead, -ahead, aside, -aside, (ahead + aside) * 0.7, (ahead - aside) * 0.7, (aside - ahead) * 0.7, (ahead + aside) * -0.7]:
		var index := _index_at(result, p + out)
		if index < 0 or _is_covered(index):
			return 0.0

	var cell := result.cell_size
	var grid := result.grid_size
	var reach := half_length * 1.45
	var x0 := maxi(1, int(ceil((p.x - reach - result.world_min.x) / cell)))
	var x1 := mini(grid - 2, int(floor((p.x + reach - result.world_min.x) / cell)))
	var z0 := maxi(1, int(ceil((p.y - reach - result.world_min.y) / cell)))
	var z1 := mini(grid - 2, int(floor((p.y + reach - result.world_min.y) / cell)))
	var taken := 0
	for gz in range(z0, z1 + 1):
		var wz := result.world_min.y + float(gz) * cell
		var rz := wz - p.y
		for gx in range(x0, x1 + 1):
			var rx := result.world_min.x + float(gx) * cell - p.x
			var t := (rx * along.x + rz * along.y) / half_length
			var u := (rz * along.x - rx * along.y) / half_width
			var r := sqrt(t * t + u * u)
			if r > 1.5:
				continue
			var index := gz * grid + gx
			var route := _route_distance[index]
			if route < PATCH_ROUTE_CLEAR:
				continue
			var edge := _outline.get_noise_2d((rx + p.x) * 2.3, wz * 2.3)
			var facet := _facets.get_noise_2d((rx + p.x) * 1.3, wz * 1.3)
			var inside := 1.0 - r + 0.55 * edge + 0.35 * facet - 0.08 * maxf(PATCH_ROUTE_CLEAR + 2.5 - route, 0.0)
			if inside <= 0.0:
				continue
			# Bedrock in the middle of the one, stones all over the other
			var clear := clampf(0.42 + 1.1 * inside + 0.35 * facet - 0.75 * stony, LANDFORM_WINDSWEPT, 1.0)
			var stones := clampf(0.4 + 1.2 * inside - 0.4 * facet, 0.0, 1.0)
			if clear > _bareness[index]:
				_bareness[index] = clear
			if stones > _rubble[index]:
				_rubble[index] = stones
			if clear >= 0.5 or stones >= 0.5:
				taken += 1
	if taken >= 3:
		_pieces.append(p)
	return float(taken) * cell * cell


## Drifts and wind lips: low waves in the snow, their crests across the wind,
## rising gently on the side it comes from and dropping off in its lee. They
## come in trains, one behind the other, most of them where the route passes.
## All of them lie the same way, so a few are worked out once and laid down
## many times over.
func _lay_drifts(result: Result, rng: RandomNumberGenerator) -> void:
	var wind := prevailing_wind(result.seed)
	var crest := Vector2(-wind.y, wind.x)
	var cell := result.cell_size
	var grid := result.grid_size
	var moulds: Array[PackedInt32Array] = []
	var profiles: Array[PackedFloat32Array] = []
	var halves := PackedFloat32Array()
	var span := int(ceil(DRIFT_REACH / cell))
	for k in range(DRIFT_MOULDS):
		var half := lerpf(4.0, 10.0, float(k) / float(DRIFT_MOULDS - 1))
		var rise := rng.randf_range(5.0, 7.0)
		var bow := rng.randf_range(-1.8, 3.0)
		var swing := rng.randf_range(-0.9, 0.9)
		var places := PackedInt32Array()
		var profile := PackedFloat32Array()
		for dz in range(-span, span + 1):
			for dx in range(-span, span + 1):
				var out := Vector2(dx, dz) * cell
				var b := out.dot(crest) / half
				if absf(b) > 1.2:
					continue
				var a := out.dot(wind) - bow * b * b - swing * sin(3.0 * b)
				if a < -rise - 1.0 or a > DRIFT_LEE + 2.0:
					continue
				var h := pow(maxf(1.0 + a / rise, 0.0), 1.4) if a < 0.0 else maxf(1.0 - a / DRIFT_LEE, 0.0)
				places.append(dz * grid + dx)
				profile.append(h * clampf(2.2 * (1.0 - b * b), 0.0, 1.0))
		moulds.append(places)
		profiles.append(profile)
		halves.append(half)

	var world := float(grid - 1) * cell
	for k in range(DRIFT_TRAINS):
		var p := result.world_min + Vector2(rng.randf(), rng.randf()) * world
		if k % 3 < 2:
			var side := 1.0 if rng.randf() < 0.5 else -1.0
			p = _beside_route(rng.randf_range(4.0, _axis_length - 6.0), side, 9.0 + 45.0 * pow(rng.randf(), 1.6))
		for _wave in range(rng.randi_range(2, 4)):
			var mould := rng.randi_range(0, DRIFT_MOULDS - 1)
			var height := rng.randf_range(0.5, 0.9)
			_lay_drift(result, p, crest * halves[mould], moulds[mould], profiles[mould], height)
			p += wind * rng.randf_range(7.5, 12.0) + crest * rng.randf_range(-5.0, 5.0)


## One drift with its middle at p. end is the way from there to the end of its crest.
func _lay_drift(result: Result, p: Vector2, end: Vector2, places: PackedInt32Array, profile: PackedFloat32Array, height: float) -> void:
	var middle := _index_at(result, p)
	# On open snow, and not on the crest of another
	if middle < 0 or _is_covered(middle) or _soft[middle] > DRIFT_LEAST_HEIGHT:
		return
	var crest := end.normalized()
	if not _is_off_the_ice(p, 7.0) or not _is_off_the_ice(p + crest * 9.0, 2.0) or not _is_off_the_ice(p - crest * 9.0, 2.0):
		return
	var by_the_ice := not _is_off_the_ice(p, DRIFT_REACH + 4.0)
	var inset := DRIFT_REACH + result.cell_size
	var corner := p - result.world_min
	var world := float(result.grid_size - 1) * result.cell_size - inset
	if corner.x < inset or corner.y < inset or corner.x > world or corner.y > world:
		return
	if p.distance_to(_summit_xz) < LANDFORM_SUMMIT_CLEAR + DRIFT_REACH or p.distance_to(_base_xz) < LANDFORM_CAMP_CLEAR + DRIFT_REACH:
		return
	var grade := maxf(_grade(result, p), maxf(_grade(result, p + end * 0.7), _grade(result, p - end * 0.7)))
	height = minf(height, (DRIFT_MAX_GRADE - grade) * 4.0)
	if height < DRIFT_LEAST_HEIGHT:
		return
	for k in range(places.size()):
		var index := middle + places[k]
		var route := _route_distance[index]
		if route < OUTCROP_ROUTE_CLEAR or _rock[index] > 0.0 or _bareness[index] > 0.4 or _rubble[index] > 0.4:
			continue
		if _soft[index] < 0.0:
			continue
		var h := profile[k] * height * clampf((route - OUTCROP_ROUTE_CLEAR) / DRIFT_ROUTE_FADE, 0.0, 1.0)
		if by_the_ice and not _is_off_the_ice(result.world_min + Vector2(index % result.grid_size, index / result.grid_size) * result.cell_size, 0.0):
			continue
		if h > _soft[index]:
			_soft[index] = h
		# No water gathers in the hollows between them, so no ice does
		if _bareness[index] < LANDFORM_WINDSWEPT:
			_bareness[index] = LANDFORM_WINDSWEPT


## Water gathers where the route's bench meets the slope beside it, and would
## freeze into a ribbon that runs along the route for hundreds of metres. The
## wind keeps most of that ground dry, so it is snow, or rock where it is steep,
## and what is left of the ice lies in separate sheets.
func _break_up_ice(result: Result) -> void:
	var grid := result.grid_size
	var distances := _route_distance
	for z in range(1, grid - 1):
		var wz := result.world_min.y + float(z) * result.cell_size
		for index in range(z * grid + 1, z * grid + grid - 1):
			var route := distances[index]
			if route > ICE_REACH or route < ICE_FROM:
				continue
			if _bareness[index] > 0.0:
				continue
			var wx := result.world_min.x + float(index % grid) * result.cell_size
			if _outline.get_noise_2d(wx + 900.0, wz) < ICE_LEFT_ABOVE:
				_bareness[index] = LANDFORM_WINDSWEPT


## The way the wind blows that shapes the snow of a mountain (xz, unit length).
## TerrainGenerator draws the ripples in the snow along the same one.
static func prevailing_wind(seed_value: int) -> Vector2:
	return Vector2.RIGHT.rotated(float(absi(seed_value) % 1000) / 1000.0 - 0.5)
