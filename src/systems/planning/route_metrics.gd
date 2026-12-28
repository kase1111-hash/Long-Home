class_name RouteMetrics
extends RefCounted
## Measures a line on the loaded terrain the way a guidebook author would:
## where it is steep and for how long, where the rope comes out, how exposed
## it is, what it is graded, and how long a competent party takes.
##
## Book times come from the game's own movement model (Tobler pace on foot,
## TractionModel downclimbing speed, the rope system's set-up and abseil
## timings) at a sustainable pace, converted to game minutes. A player who
## moves well matches the book; one who glides or skis where the book walks
## beats it.
##
## The same measurement grades a planned line (guidebook, planning screen)
## and the line actually travelled (scoring). For a travelled line, optional
## per-sample travel modes say how each stretch was covered: ground crossed
## out of control (falls, tumbling slides) earns no difficulty, and only
## abseils actually made count as abseils.

# =============================================================================
# CONSTANTS
# =============================================================================

## Resampling step along the line (horizontal metres)
const SAMPLE_STEP := 2.0
## Shorter sections fold into their neighbours (a pitch is a stretch, not a cell)
const MIN_PITCH_LENGTH := 12.0
## A rope section needs at least this much height to be an abseil
## (RopeService.mandatory_rope_cliff_height)
const MIN_RAPPEL_HEIGHT := 3.0
## A rope section this high cannot be climbed on foot
const MIN_BLOCKING_HEIGHT := 6.0
## A drop this close below makes the ground exposed (metres)
const EXPOSURE_CLIFF_DISTANCE := 12.0
## Window for the steepest sustained slope (samples: 10 x 2 m)
const SUSTAINED_WINDOW := 10

## Sustainable pace as a fraction of flat-out (stops, route finding, breathing)
const PACE := 0.85
## Walking speed on the flat (m/s real time, PlayerController.base_walk_speed)
const BASE_WALK_SPEED := 3.2
## Pace on a glacier: route finding round crevasses, probing ahead
const GLACIER_PACE := 0.85
## Average of the downclimbing placement pulse (0.3 + 0.7 * mean sin^2)
const CLIMB_PULSE_MEAN := 0.65
## Abseil timing (real seconds): find and build an anchor, thread, rope down,
## pull it through
const RAPPEL_ANCHOR_SEARCH := 10.0
const RAPPEL_SETUP := 26.0
const RAPPEL_SPEED := 1.0
const RAPPEL_PULL := 14.0
## Default rope when none is given (60 m doubled: 30 m abseils)
const DEFAULT_ROPE_LENGTH := 60.0

## Travel modes for a travelled line (RunContext.path_modes)
const MODE_FOOT := 0
const MODE_CLIMB := 1
const MODE_ROPE := 2
const MODE_GLIDE := 3
const MODE_ADRIFT := 4

## Pitch kinds: WALK below 30 deg, STEEP 30-35 (a slip slides), DOWNCLIMB
## 35-50 (facing in), RAPPEL on rope ground; GLIDE and ADRIFT only on a
## travelled line (skied or glissaded; out of control)
enum Kind { WALK, STEEP, DOWNCLIMB, RAPPEL, GLIDE, ADRIFT }

const KIND_NAMES := {
	Kind.WALK: "walk",
	Kind.STEEP: "steep",
	Kind.DOWNCLIMB: "downclimb",
	Kind.RAPPEL: "rappel",
	Kind.GLIDE: "glide",
	Kind.ADRIFT: "adrift",
}


# =============================================================================
# DATA
# =============================================================================

## One stretch of uniform character, as a guidebook topo lists it
class Pitch:
	var kind: int = Kind.WALK
	var first_sample: int = 0
	var last_sample: int = 0
	## Horizontal metres from the start of the line
	var start_distance: float = 0.0
	var length: float = 0.0
	var start_elevation: float = 0.0
	var end_elevation: float = 0.0
	var min_slope: float = 90.0
	var max_slope: float = 0.0
	var mean_slope: float = 0.0
	var surface: int = 0
	var exposed: bool = false
	var icy: bool = false
	## Crosses a glacier (crevasses)
	var glacier: bool = false
	var rappels: int = 0
	var longest_rappel: float = 0.0
	## Book time for the pitch (game minutes)
	var minutes: float = 0.0
	var start_point: Vector3 = Vector3.ZERO
	var end_point: Vector3 = Vector3.ZERO

	func get_height() -> float:
		return absf(start_elevation - end_elevation)

	func to_dict() -> Dictionary:
		return {
			"kind": KIND_NAMES.get(kind, "walk"),
			"length": length,
			"start_elevation": start_elevation,
			"end_elevation": end_elevation,
			"max_slope": max_slope,
			"rappels": rappels,
			"minutes": minutes,
		}


## Adds up the metres of a stretch that comes and goes along a line
class Tally:
	## All of them, and the longest single one. A gap shorter than BRIDGED does
	## not part it
	var metres: float = 0.0
	var longest: float = 0.0
	var _run: float = 0.0
	var _gap: float = 0.0
	const BRIDGED := 8.0

	func go_on(is_there: bool, distance: float) -> void:
		if is_there:
			metres += distance
			_run += distance
			_gap = 0.0
			longest = maxf(longest, _run)
			return
		_gap += distance
		if _gap >= BRIDGED:
			_run = 0.0


class Result:
	## Resampled line (y = ground)
	var points: PackedVector3Array = PackedVector3Array()
	## Horizontal distance from the start at each point
	var distances: PackedFloat32Array = PackedFloat32Array()
	## Pitch kind of the step that starts at each point
	var step_kinds: PackedByteArray = PackedByteArray()
	var length: float = 0.0
	var surface_length: float = 0.0
	var start_elevation: float = 0.0
	var end_elevation: float = 0.0
	var height_loss: float = 0.0
	var height_gain: float = 0.0
	## Height lost (or, going up, gained) under control: out-of-control
	## stretches and jumps excluded
	var controlled_vertical: float = 0.0
	var ascending: bool = false
	## Steepest cell crossed (deg)
	var max_slope: float = 0.0
	## Steepest ~20 m stretch walked, climbed or skied (deg, abseils excluded)
	var sustained_slope: float = 0.0
	## Half of the line is less steep than this (deg, abseils excluded)
	var median_slope: float = 0.0
	## Horizontal metres of each kind
	var metres_by_kind: Dictionary = {}
	## Horizontal metres at downclimbing angles, on steep ice and on a glacier,
	## in all and in the longest single stretch (that is what grades a line)
	var steep_metres: float = 0.0
	var ice_metres: float = 0.0
	var glacier_metres: float = 0.0
	var longest_steep: float = 0.0
	var longest_ice: float = 0.0
	var longest_glacier: float = 0.0
	var exposed_metres: float = 0.0
	var exposure: float = 0.0
	var snow_fraction: float = 0.0
	var rappels: int = 0
	var rappel_height: float = 0.0
	var longest_rappel: float = 0.0
	var pitches: Array[Pitch] = []
	## Book time (game minutes)
	var minutes: float = 0.0
	## A rope pitch stands in the way of going up this line on foot
	var ascent_blocked: bool = false
	var grade_value: float = 0.0
	var grade: String = "F"
	var commitment: String = "I"
	var crampons_advised: bool = false
	var rope_required: bool = false
	## Shortest rope that makes the abseils (metres, 0 = none needed)
	var min_rope_length: float = 0.0
	## Avalanche terrain (the ground itself, not the day's snowpack):
	## horizontal metres on open snow slopes of 30-50 deg (where slabs start),
	## on the longest of them, per aspect (AvalancheConditions sectors), the
	## steepest of them, metres in the paths below such slopes, and the ATES
	## class (1 Simple, 2 Challenging, 3 Complex)
	var avalanche_metres: float = 0.0
	var longest_avalanche_slope: float = 0.0
	var avalanche_aspect_metres: PackedFloat32Array = PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0])
	var avalanche_max_slope: float = 0.0
	var runout_metres: float = 0.0
	var ates: int = 1

	## Aspects with at least min_metres of avalanche terrain (bit mask)
	func avalanche_aspects(min_metres: float = 6.0) -> int:
		var mask := 0
		for i in range(8):
			if avalanche_aspect_metres[i] >= min_metres:
				mask |= 1 << i
		return mask

	## Metres of avalanche terrain on the aspects of a mask
	func avalanche_metres_on(mask: int) -> float:
		var total := 0.0
		for i in range(8):
			if (mask >> i) & 1 == 1:
				total += avalanche_aspect_metres[i]
		return total

	func get_full_grade() -> String:
		return "%s %s" % [grade, commitment]

	func get_vertical() -> float:
		return absf(start_elevation - end_elevation)

	func to_dict() -> Dictionary:
		return {
			"length": length,
			"vertical": get_vertical(),
			"grade": grade,
			"grade_value": grade_value,
			"commitment": commitment,
			"minutes": minutes,
			"rappels": rappels,
			"sustained_slope": sustained_slope,
			"exposure": exposure,
		}


## Travel mode for a player movement state (and slide control while sliding)
static func travel_mode_for(state: int, slide_control: int) -> int:
	match state:
		GameEnums.PlayerMovementState.DOWNCLIMBING:
			return MODE_CLIMB
		GameEnums.PlayerMovementState.ROPING:
			return MODE_ROPE
		GameEnums.PlayerMovementState.SKIING:
			return MODE_GLIDE
		GameEnums.PlayerMovementState.SLIDING:
			if slide_control == GameEnums.SlideControlLevel.CONTROLLED or slide_control == GameEnums.SlideControlLevel.MARGINAL:
				return MODE_GLIDE
			return MODE_ADRIFT
		GameEnums.PlayerMovementState.FALLING, GameEnums.PlayerMovementState.ARRESTED, GameEnums.PlayerMovementState.INCAPACITATED, GameEnums.PlayerMovementState.CAUGHT:
			return MODE_ADRIFT
	return MODE_FOOT


# =============================================================================
# MEASUREMENT
# =============================================================================

## Measure a line, in one piece (RouteMeasurement does it a little at a time).
## options:
##   rope_length    float  rope carried (abseil = half of it); default 60
##   has_crampons   bool   pace and footing with crampons where they help; default true
##   weight_modifier float pack weight pace factor; default 0.95
##   modes          PackedByteArray  travel mode per input point (travelled lines)
##   rappels_made   int    abseils actually made (travelled lines); -1 = from the terrain
static func measure(line: PackedVector3Array, terrain: TerrainService, options: Dictionary = {}) -> Result:
	var work := RouteMeasurement.new()
	work.begin(line, terrain, options)
	while not work.step(1 << 62):
		pass
	return work.result


const ATES_NAMES: Array[String] = ["", "Simple", "Challenging", "Complex"]
## Avalanche terrain: open snow slopes between these angles (deg)
const AVALANCHE_MIN_SLOPE := 30.0
const AVALANCHE_MAX_SLOPE := 50.0
## One such slope longer than this makes a line Complex by itself (metres)
const ATES_OPEN_SLOPE := 150.0


## The class of a line. The Avalanche Terrain Exposure Scale rates a route by
## how much of it lies in or below avalanche start zones: Simple (low angle or
## forest, the odd runout), Challenging (well-defined paths and start zones, with
## ways to limit the exposure), Complex (large open slopes, overlapping paths,
## terrain traps, crevassed icefalls; little way to limit it). A share of the
## line counts, not metres in all: a route is not Complex for being long. One
## slope that is wide open counts by itself.
static func ates_class(result: Result) -> int:
	var length := maxf(result.length, 1.0)
	var start_share := result.avalanche_metres / length
	var runout_share := result.runout_metres / length
	var glacier_share := result.glacier_metres / length
	if (result.longest_avalanche_slope > ATES_OPEN_SLOPE or start_share > 0.3
			or runout_share > 0.45 or glacier_share > 0.33):
		return 3
	if start_share < 0.03 and result.longest_avalanche_slope < 30.0 and runout_share < 0.1 and glacier_share < 0.09:
		return 1
	return 2


## "Challenging (ATES 2) · 120 m of 30-50° slopes facing N, NE"
static func avalanche_line(metrics: Result) -> String:
	var text := "Avalanche terrain: %s (ATES %d)" % [ATES_NAMES[metrics.ates], metrics.ates]
	if metrics.avalanche_metres >= 6.0:
		text += " · %d m of 30-50° slopes facing %s" % [roundi(metrics.avalanche_metres), AvalancheConditions.aspect_list(metrics.avalanche_aspects())]
	if metrics.runout_metres >= 20.0:
		text += " · %d m below them" % roundi(metrics.runout_metres)
	return text


## Group steps into pitches: runs of one kind, short runs folded into the
## run before them, rope runs too short to abseil turned into downclimbing
static func build_pitches(
	result: Result,
	kinds: PackedByteArray,
	slopes: PackedFloat32Array,
	surfaces: PackedInt32Array,
	exposed: PackedByteArray,
	max_rappel: float
) -> Array[Pitch]:
	var steps := kinds.size()

	# Runs as [kind, first, last) triples
	var runs: Array[Vector3i] = []
	var start := 0
	for i in range(1, steps + 1):
		if i == steps or kinds[i] != kinds[start]:
			runs.append(Vector3i(kinds[start], start, i))
			start = i

	# Rope runs with little height are a step, not an abseil
	for r in range(runs.size()):
		var run := runs[r]
		if run.x == Kind.RAPPEL:
			var height := absf(result.points[run.y].y - result.points[run.z].y)
			if height < MIN_RAPPEL_HEIGHT:
				runs[r] = Vector3i(Kind.DOWNCLIMB, run.y, run.z)

	# Fold short runs into a neighbour (abseils and out-of-control stretches stay)
	var folded: Array[Vector3i] = []
	for run in runs:
		var length := result.distances[run.z] - result.distances[run.y]
		var keep := run.x == Kind.RAPPEL or run.x == Kind.ADRIFT or length >= MIN_PITCH_LENGTH
		if not keep and not folded.is_empty():
			var prev := folded[folded.size() - 1]
			if prev.x != Kind.RAPPEL and prev.x != Kind.ADRIFT:
				folded[folded.size() - 1] = Vector3i(prev.x, prev.y, run.z)
				continue
		if not folded.is_empty() and folded[folded.size() - 1].x == run.x:
			var prev2 := folded[folded.size() - 1]
			folded[folded.size() - 1] = Vector3i(prev2.x, prev2.y, run.z)
			continue
		folded.append(run)

	# A short first run had nothing before it: give it to the next one
	if folded.size() >= 2:
		var first := folded[0]
		var first_length := result.distances[first.z] - result.distances[first.y]
		if first_length < MIN_PITCH_LENGTH and first.x != Kind.RAPPEL and first.x != Kind.ADRIFT and folded[1].x != Kind.RAPPEL:
			folded[1] = Vector3i(folded[1].x, first.y, folded[1].z)
			folded.remove_at(0)

	var pitches: Array[Pitch] = []
	for run in folded:
		var pitch := Pitch.new()
		pitch.kind = run.x
		pitch.first_sample = run.y
		pitch.last_sample = run.z
		pitch.start_distance = result.distances[run.y]
		pitch.length = result.distances[run.z] - result.distances[run.y]
		pitch.start_point = result.points[run.y]
		pitch.end_point = result.points[run.z]
		pitch.start_elevation = pitch.start_point.y
		pitch.end_elevation = pitch.end_point.y
		var slope_sum := 0.0
		var surface_metres := {}
		for i in range(run.y, run.z):
			var horizontal := result.distances[i + 1] - result.distances[i]
			pitch.min_slope = minf(pitch.min_slope, slopes[i])
			pitch.max_slope = maxf(pitch.max_slope, slopes[i])
			slope_sum += slopes[i]
			surface_metres[surfaces[i]] = float(surface_metres.get(surfaces[i], 0.0)) + horizontal
			if exposed[i] == 1:
				pitch.exposed = true
			if surfaces[i] == GameEnums.SurfaceType.ICE and slopes[i] >= GameEnums.SLOPE_THRESHOLDS.slide_min:
				pitch.icy = true
		pitch.mean_slope = slope_sum / maxf(1.0, float(run.z - run.y))
		var best_surface := GameEnums.SurfaceType.SNOW_FIRM
		var best_metres := -1.0
		for surface_key in surface_metres:
			if float(surface_metres[surface_key]) > best_metres:
				best_metres = surface_metres[surface_key]
				best_surface = surface_key
		pitch.surface = best_surface
		if pitch.kind == Kind.RAPPEL:
			var height := pitch.get_height()
			pitch.rappels = maxi(1, int(ceil(height / max_rappel)))
			pitch.longest_rappel = height / float(pitch.rappels)
		pitches.append(pitch)
	return pitches


## Heights of the geometric rope runs between two samples
static func rope_runs(result: Result, geo_kinds: PackedByteArray, first: int, last: int) -> Array[float]:
	var heights: Array[float] = []
	var i := first
	while i < last:
		if geo_kinds[i] != Kind.RAPPEL:
			i += 1
			continue
		var j := i
		while j < last and geo_kinds[j] == Kind.RAPPEL:
			j += 1
		heights.append(absf(result.points[i].y - result.points[j].y))
		i = j
	return heights


## Steepest mean slope over SUSTAINED_WINDOW consecutive voluntary, non-rope steps
static func sustained_slope_of(slopes: PackedFloat32Array, kinds: PackedByteArray) -> float:
	var eligible := PackedFloat32Array()
	var best := 0.0
	for i in range(slopes.size()):
		if kinds[i] == Kind.RAPPEL or kinds[i] == Kind.ADRIFT:
			# A break in the stretch: score what came before
			best = maxf(best, _window_max(eligible))
			eligible.clear()
			continue
		eligible.append(slopes[i])
	return maxf(best, _window_max(eligible))


## The slope that half of the voluntary, non-rope steps stay under
static func median_slope_of(slopes: PackedFloat32Array, kinds: PackedByteArray) -> float:
	var eligible := PackedFloat32Array()
	for i in range(slopes.size()):
		if kinds[i] != Kind.RAPPEL and kinds[i] != Kind.ADRIFT:
			eligible.append(slopes[i])
	if eligible.is_empty():
		return 0.0
	eligible.sort()
	return eligible[eligible.size() / 2]


static func _window_max(values: PackedFloat32Array) -> float:
	if values.is_empty():
		return 0.0
	var window := mini(SUSTAINED_WINDOW, values.size())
	var sum := 0.0
	for i in range(window):
		sum += values[i]
	var best := sum / float(window)
	for i in range(window, values.size()):
		sum += values[i] - values[i - window]
		best = maxf(best, sum / float(window))
	return best


## Metres of firm or packed snow at 25 deg or more (crampon ground)
static func hard_snow_metres(result: Result, slopes: PackedFloat32Array, surfaces: PackedInt32Array, kinds: PackedByteArray) -> float:
	var metres := 0.0
	for i in range(slopes.size()):
		if kinds[i] == Kind.RAPPEL or slopes[i] < GameEnums.SLOPE_THRESHOLDS.walkable_max:
			continue
		var surface := surfaces[i]
		if surface == GameEnums.SurfaceType.SNOW_FIRM or surface == GameEnums.SurfaceType.SNOW_PACKED:
			metres += result.distances[i + 1] - result.distances[i]
	return metres


# =============================================================================
# DESCRIPTION
# =============================================================================

## A guidebook topo line for a pitch: altitudes, length, character, warnings.
## Altitudes are what an altimeter shows; nothing is marked on the mountain.
static func describe_pitch(pitch: Pitch, ascending: bool = false) -> String:
	var range_text := "%d → %d m" % [roundi(pitch.start_elevation), roundi(pitch.end_elevation)]
	var slope_text := "%d–%d°" % [roundi(pitch.min_slope), roundi(pitch.max_slope)]
	if roundi(pitch.min_slope) == roundi(pitch.max_slope):
		slope_text = "%d°" % roundi(pitch.max_slope)
	var surface_name := surface_word(pitch.surface)
	var body := ""
	match pitch.kind:
		Kind.WALK:
			body = "%d m of %s, %s" % [roundi(pitch.length), surface_name, slope_text]
		Kind.STEEP:
			body = "%d m steep %s, %s: a slip here slides" % [roundi(pitch.length), surface_name, slope_text]
		Kind.DOWNCLIMB:
			var verb := "Climb" if ascending else "Downclimb"
			body = "%s %d m facing in, %s %s" % [verb, roundi(pitch.length), surface_name, slope_text]
		Kind.RAPPEL:
			if ascending:
				body = "Cliff band, %d m high: no way up without a fixed line" % roundi(pitch.get_height())
			elif pitch.rappels == 1:
				body = "Cliff band: one abseil of %d m" % roundi(pitch.get_height())
			else:
				body = "Cliff band: %d abseils, %d m in all" % [pitch.rappels, roundi(pitch.get_height())]
		Kind.GLIDE:
			body = "%d m glided or skied, %s" % [roundi(pitch.length), slope_text]
		Kind.ADRIFT:
			body = "%d m out of control" % roundi(pitch.length)
	var notes: Array[String] = []
	if pitch.glacier:
		notes.append("glacier: crevasses")
	if pitch.icy:
		notes.append("ice")
	if pitch.exposed and pitch.kind != Kind.RAPPEL:
		notes.append("exposed")
	var text := "%s · %s" % [range_text, body]
	if not notes.is_empty():
		text += " (%s)" % ", ".join(notes)
	return text


## Plain word for a surface, as a guidebook writes it
static func surface_word(surface: int) -> String:
	match surface:
		GameEnums.SurfaceType.SNOW_FIRM, GameEnums.SurfaceType.SNOW_PACKED:
			return "firm snow"
		GameEnums.SurfaceType.SNOW_SOFT:
			return "soft snow"
		GameEnums.SurfaceType.SNOW_POWDER:
			return "powder"
		GameEnums.SurfaceType.ICE:
			return "ice"
		GameEnums.SurfaceType.ROCK, GameEnums.SurfaceType.ROCK_DRY:
			return "rock"
		GameEnums.SurfaceType.ROCK_WET:
			return "wet rock"
		GameEnums.SurfaceType.SCREE:
			return "scree"
		GameEnums.SurfaceType.MIXED:
			return "mixed ground"
		GameEnums.SurfaceType.GRASS:
			return "grass"
		GameEnums.SurfaceType.MUD:
			return "mud"
	return "ground"


## Game minutes as "1h 25m"
static func format_minutes(minutes: float) -> String:
	var total := roundi(minutes)
	if total >= 60:
		return "%dh %02dm" % [total / 60, total % 60]
	return "%dm" % total
