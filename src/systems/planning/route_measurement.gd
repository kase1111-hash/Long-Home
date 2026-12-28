class_name RouteMeasurement
extends RefCounted
## Measures one line for RouteMetrics, a little at a time: begin(), then step()
## until it says done; result is then complete. RouteMetrics.measure() does the
## same in one piece.
##
## It asks the terrain for what lies under the line (TerrainService.read_ground)
## and the overview for the rest (how near a cliff is, what lies above), so it
## works anywhere on the mountain, wherever the climber is.

## Samples between two looks at the clock
const AT_ONCE := 16
## Walking up the fall line to see what hangs above: so many steps of so many
## metres, for every so many samples of the line
const LOOK_UP_STEPS := 20
const LOOK_UP_STEP := 6.0
const LOOK_UP_EVERY := 4
## So many of those steps on open steep snow are a slope that can come down
const LOOK_UP_STEEP := 4

var result: RouteMetrics.Result = RouteMetrics.Result.new()

var _terrain: TerrainService = null
var _overview: TerrainOverview = null
var _forest: ForestMap = null
var _line: PackedVector3Array = PackedVector3Array()
var _input_modes: PackedByteArray = PackedByteArray()
var _max_rappel: float = 30.0
var _has_crampons: bool = true
var _weight_modifier: float = 0.95
var _rappels_made: int = -1

## What is still to be done, and how far the first of it has come
var _steps: Array[Callable] = []
var _at: int = 0

## Resampling: metres behind _line[_at], and where the next sample is due
var _travelled: float = 0.0
var _next_sample: float = 0.0

## Per step of the resampled line
var _modes: PackedByteArray = PackedByteArray()
var _geo_kinds: PackedByteArray = PackedByteArray()
var _kinds: PackedByteArray = PackedByteArray()
var _slopes: PackedFloat32Array = PackedFloat32Array()
var _gradients: PackedVector2Array = PackedVector2Array()
var _surfaces: PackedInt32Array = PackedInt32Array()
var _exposed: PackedByteArray = PackedByteArray()
var _on_glacier: PackedByteArray = PackedByteArray()
var _seconds: PackedFloat32Array = PackedFloat32Array()
var _snow_metres: float = 0.0
## Open slopes where slabs start
var _open := RouteMetrics.Tally.new()


## options: see RouteMetrics.measure
func begin(line: PackedVector3Array, terrain: TerrainService, options: Dictionary = {}) -> void:
	_steps.clear()
	_at = 0
	if line.size() < 2 or terrain == null or not terrain.is_loaded():
		return
	_terrain = terrain
	_overview = terrain.overview
	_line = line
	var rope_length: float = options.get("rope_length", RouteMetrics.DEFAULT_ROPE_LENGTH)
	if rope_length <= 0.0:
		rope_length = RouteMetrics.DEFAULT_ROPE_LENGTH
	_max_rappel = rope_length * 0.5
	_has_crampons = options.get("has_crampons", true)
	_weight_modifier = options.get("weight_modifier", 0.95)
	var modes: PackedByteArray = options.get("modes", PackedByteArray())
	_input_modes = modes if modes.size() == line.size() else PackedByteArray()
	_rappels_made = options.get("rappels_made", -1)
	_steps = [_resample, _read_steps, _sum_up, _read_avalanche_terrain, _rate_avalanche_terrain]


## Go on until this time (Time.get_ticks_usec). True when the line is measured.
func step(until_usec: int) -> bool:
	while not _steps.is_empty():
		if not _steps[0].call(until_usec):
			return false
		_steps.pop_front()
		_at = 0
		if Time.get_ticks_usec() >= until_usec:
			break
	return _steps.is_empty()


# =============================================================================
# ALONG THE LINE
# =============================================================================

## Points every SAMPLE_STEP horizontal metres, on the ground, each with the
## travel mode of the segment it lies on
func _resample(until: int) -> bool:
	var grid := _terrain.grid
	var points := result.points
	var distances := result.distances
	var last := _line.size() - 1
	while _at < last:
		var a := _line[_at]
		var b := _line[_at + 1]
		var length := Vector2(b.x - a.x, b.z - a.z).length()
		if length >= 0.0001:
			while _next_sample <= _travelled + length:
				var p := a.lerp(b, (_next_sample - _travelled) / length)
				p.y = grid.height_at(p)
				points.append(p)
				distances.append(_next_sample)
				if not _input_modes.is_empty():
					_modes.append(_input_modes[_at])
				_next_sample += RouteMetrics.SAMPLE_STEP
			_travelled += length
		_at += 1
		if _at % AT_ONCE == 0 and Time.get_ticks_usec() >= until:
			result.points = points
			result.distances = distances
			return false
	# Always end exactly on the last point
	if distances.is_empty() or _travelled - distances[distances.size() - 1] > 0.25:
		var end := _line[last]
		end.y = grid.height_at(end)
		points.append(end)
		distances.append(_travelled)
		if not _input_modes.is_empty():
			_modes.append(_input_modes[last])
	result.points = points
	result.distances = distances

	var n := points.size()
	if n < 2:
		_steps = [_nothing_left]
		return true
	result.start_elevation = points[0].y
	result.end_elevation = points[n - 1].y
	result.ascending = result.end_elevation > result.start_elevation
	_geo_kinds.resize(n - 1)
	_kinds.resize(n - 1)
	_slopes.resize(n - 1)
	_gradients.resize(n - 1)
	_surfaces.resize(n - 1)
	_exposed.resize(n - 1)
	_on_glacier.resize(n - 1)
	_seconds.resize(n - 1)
	return true


func _nothing_left(_until: int) -> bool:
	return true


## What each step of it is: its slope and surface, its kind, whether a drop is
## close, and how long the book gives it
func _read_steps(until: int) -> bool:
	var ground := TerrainGrid.Sample.new()
	var points := result.points
	var steps := points.size() - 1
	var steep_from := tan(deg_to_rad(GameEnums.SLOPE_THRESHOLDS.slide_min))
	var climb_from := tan(deg_to_rad(GameEnums.SLOPE_THRESHOLDS.downclimb_min))
	var rope_from := tan(deg_to_rad(GameEnums.SLOPE_THRESHOLDS.rappel_min))
	var exposed_from := tan(deg_to_rad(GameEnums.SLOPE_THRESHOLDS.walkable_max))
	var boots := GameEnums.Footwear.BOOTS
	var crampons := GameEnums.Footwear.CRAMPONS
	while _at < steps:
		var i := _at
		var a := points[i]
		var b := points[i + 1]
		var mid := (a + b) * 0.5
		var gradient := Vector2.ZERO
		var surface := GameEnums.SurfaceType.SNOW_FIRM
		var glacier := false
		var cliff_distance := TerrainOverview.FAR
		if _terrain.read_ground(mid, ground):
			gradient = ground.gradient
			surface = ground.surface as GameEnums.SurfaceType
			glacier = ground.on_glacier
			cliff_distance = _overview.cliff_distance[_overview.node_at(mid)]
		var rise := gradient.length()
		var slope := rad_to_deg(atan(rise))
		_on_glacier[i] = 1 if glacier else 0
		_slopes[i] = slope
		_gradients[i] = gradient
		_surfaces[i] = surface

		var geo := RouteMetrics.Kind.WALK
		if rise >= rope_from:
			geo = RouteMetrics.Kind.RAPPEL
		elif rise >= climb_from:
			geo = RouteMetrics.Kind.DOWNCLIMB
		elif rise >= steep_from:
			# Where a slip turns into a slide
			geo = RouteMetrics.Kind.STEEP
		_geo_kinds[i] = geo

		var kind := geo
		if not _modes.is_empty():
			match int(_modes[i]):
				RouteMetrics.MODE_ADRIFT:
					kind = RouteMetrics.Kind.ADRIFT
				RouteMetrics.MODE_ROPE:
					kind = RouteMetrics.Kind.RAPPEL
				RouteMetrics.MODE_GLIDE:
					kind = RouteMetrics.Kind.GLIDE
				_:
					# On foot over rope ground (a short step taken without
					# the rope) counts as downclimbing it
					if geo == RouteMetrics.Kind.RAPPEL:
						kind = RouteMetrics.Kind.DOWNCLIMB
		_kinds[i] = kind

		var horizontal := Vector2(b.x - a.x, b.z - a.z).length()
		var dy := b.y - a.y
		var surface_distance := sqrt(horizontal * horizontal + dy * dy)
		result.surface_length += surface_distance
		if dy < 0.0:
			result.height_loss -= dy
		else:
			result.height_gain += dy
		if TractionModel.is_snow(surface):
			_snow_metres += horizontal
		_exposed[i] = 1 if (
			cliff_distance < RouteMetrics.EXPOSURE_CLIFF_DISTANCE
			and rise >= exposed_from
			and kind != RouteMetrics.Kind.RAPPEL) else 0

		# Book time: foot travel over the ground (rope pitches are timed per abseil)
		var seconds := 0.0
		if geo != RouteMetrics.Kind.RAPPEL and horizontal > 0.0001:
			var along := 0.0
			if rise > 0.001:
				along = -((b.x - a.x) * gradient.x + (b.z - a.z) * gradient.y) / (horizontal * rise)
			var speed := 0.0
			if geo == RouteMetrics.Kind.DOWNCLIMB:
				var climb := TractionModel.downclimb_speed(slope, surface, boots)
				if _has_crampons:
					climb = maxf(climb, TractionModel.downclimb_speed(slope, surface, crampons))
				speed = climb * RouteMetrics.CLIMB_PULSE_MEAN
				if dy > 0.0 and along < -0.3:
					speed *= 0.6  # Climbing up
				elif absf(along) < 0.5:
					speed *= 0.8  # Across the face
			else:
				var pace := TractionModel.walk_surface_speed(surface, boots)
				if _has_crampons:
					pace = maxf(pace, TractionModel.walk_surface_speed(surface, crampons))
				var cross := rise * sqrt(maxf(0.0, 1.0 - along * along))
				speed = RouteMetrics.BASE_WALK_SPEED * pace * TractionModel.tobler_factor(dy / horizontal, cross, surface) * _weight_modifier
			speed *= RouteMetrics.PACE
			if glacier:
				speed *= RouteMetrics.GLACIER_PACE
			seconds = surface_distance / maxf(speed, 0.05)
		_seconds[i] = seconds
		_at += 1
		if _at % AT_ONCE == 0 and Time.get_ticks_usec() >= until:
			return _at >= steps
	return true


# =============================================================================
# THE WHOLE OF IT
# =============================================================================

func _sum_up(_until: int) -> bool:
	var n := result.points.size()
	var steps := n - 1
	result.length = result.distances[n - 1]
	result.snow_fraction = _snow_metres / maxf(result.length, 0.001)
	result.step_kinds = _kinds
	result.pitches = RouteMetrics.build_pitches(result, _kinds, _slopes, _surfaces, _exposed, _max_rappel)
	_time_pitches()

	for kind: int in RouteMetrics.Kind.values():
		result.metres_by_kind[kind] = 0.0
	var counted_rappels := 0
	for pitch in result.pitches:
		result.metres_by_kind[pitch.kind] = float(result.metres_by_kind.get(pitch.kind, 0.0)) + pitch.length
		if pitch.kind == RouteMetrics.Kind.RAPPEL:
			counted_rappels += pitch.rappels
			result.rappel_height += pitch.get_height()
			result.longest_rappel = maxf(result.longest_rappel, pitch.longest_rappel)

	# Stretches of one character: how long they are in all, and the longest one
	var voluntary := 0.0
	var adrift_drop := 0.0
	var steep := RouteMetrics.Tally.new()
	var ice := RouteMetrics.Tally.new()
	var glacier := RouteMetrics.Tally.new()
	for i in range(steps):
		var horizontal := result.distances[i + 1] - result.distances[i]
		var slope := _slopes[i]
		var kind := _kinds[i]
		result.max_slope = maxf(result.max_slope, slope)
		if kind == RouteMetrics.Kind.ADRIFT:
			# Signed height covered out of control, in the line's direction
			var dy := result.points[i + 1].y - result.points[i].y
			adrift_drop += dy if result.ascending else -dy
			steep.go_on(false, horizontal)
			ice.go_on(false, horizontal)
			glacier.go_on(false, horizontal)
			continue
		voluntary += horizontal
		steep.go_on(kind == RouteMetrics.Kind.DOWNCLIMB
			or (kind == RouteMetrics.Kind.GLIDE and slope >= GameEnums.SLOPE_THRESHOLDS.downclimb_min), horizontal)
		ice.go_on(_surfaces[i] == GameEnums.SurfaceType.ICE
			and slope >= GameEnums.SLOPE_THRESHOLDS.slide_min
			and kind != RouteMetrics.Kind.RAPPEL, horizontal)
		glacier.go_on(_on_glacier[i] == 1, horizontal)
		if _exposed[i] == 1:
			result.exposed_metres += horizontal
	result.steep_metres = steep.metres
	result.longest_steep = steep.longest
	result.ice_metres = ice.metres
	result.longest_ice = ice.longest
	result.glacier_metres = glacier.metres
	result.longest_glacier = glacier.longest
	result.exposure = result.exposed_metres / maxf(voluntary, 1.0)
	result.controlled_vertical = maxf(0.0, result.get_vertical() - adrift_drop)
	result.sustained_slope = RouteMetrics.sustained_slope_of(_slopes, _kinds)
	result.median_slope = RouteMetrics.median_slope_of(_slopes, _kinds)

	result.rappels = counted_rappels if _rappels_made < 0 else _rappels_made
	result.rope_required = counted_rappels > 0
	if result.longest_rappel > 0.0:
		result.min_rope_length = maxf(30.0, ceilf(result.longest_rappel * 2.0 / 10.0) * 10.0)
	result.crampons_advised = result.ice_metres > 5.0 or RouteMetrics.hard_snow_metres(result, _slopes, _surfaces, _kinds) > 20.0

	result.grade_value = AlpineGrade.grade_value(
		result.sustained_slope, result.longest_steep, result.rappels, result.exposure, result.longest_ice,
		result.longest_glacier)
	result.grade = AlpineGrade.grade_name(result.grade_value)
	result.commitment = AlpineGrade.commitment(result.minutes)
	return true


## Book time of every pitch: what its steps take, and its rope pitches by the
## abseil, from the ground (also where a travelled line went another way)
func _time_pitches() -> void:
	var total := 0.0
	for pitch in result.pitches:
		var seconds := 0.0
		for i in range(pitch.first_sample, pitch.last_sample):
			seconds += _seconds[i]
			if _on_glacier[i] == 1:
				pitch.glacier = true
		for height in RouteMetrics.rope_runs(result, _geo_kinds, pitch.first_sample, pitch.last_sample):
			if height < RouteMetrics.MIN_RAPPEL_HEIGHT:
				# A short step: climbed, at downclimbing pace
				seconds += height / (0.3 * RouteMetrics.PACE)
				continue
			var count := int(ceil(height / _max_rappel))
			seconds += height / RouteMetrics.RAPPEL_SPEED
			seconds += float(count) * (RouteMetrics.RAPPEL_ANCHOR_SEARCH + RouteMetrics.RAPPEL_SETUP + RouteMetrics.RAPPEL_PULL)
			if result.ascending and height >= RouteMetrics.MIN_BLOCKING_HEIGHT:
				result.ascent_blocked = true
		pitch.minutes = seconds * GameEnums.TIME_SCALE / 60.0
		total += seconds
	result.minutes = total * GameEnums.TIME_SCALE / 60.0


# =============================================================================
# AVALANCHE TERRAIN
# =============================================================================

## Metres on open snow slopes where slabs start, and metres below such slopes
func _read_avalanche_terrain(until: int) -> bool:
	if _forest == null:
		_forest = ForestMap.of(_terrain)
	var steps := _slopes.size()
	while _at < steps:
		var i := _at
		var horizontal := result.distances[i + 1] - result.distances[i]
		var mid := (result.points[i] + result.points[i + 1]) * 0.5
		var slope := _slopes[i]
		if (slope >= RouteMetrics.AVALANCHE_MIN_SLOPE and slope <= RouteMetrics.AVALANCHE_MAX_SLOPE
				and TractionModel.is_snow(_surfaces[i] as GameEnums.SurfaceType) and not _forest.is_dense(mid)):
			_open.go_on(true, horizontal)
			result.avalanche_max_slope = maxf(result.avalanche_max_slope, slope)
			result.avalanche_aspect_metres[AvalancheConditions.aspect_of(-_gradients[i])] += horizontal
		else:
			_open.go_on(false, horizontal)
			if i % LOOK_UP_EVERY == 0 and _lies_below_a_slope(mid):
				result.runout_metres += minf(horizontal * float(LOOK_UP_EVERY), result.length - result.distances[i])
		_at += 1
		if _at % AT_ONCE == 0 and Time.get_ticks_usec() >= until:
			return _at >= steps
	return true


## Is a point in the path of an avalanche slope above it? Walk up the fall
## line: 24 m or more of open steep snow within 120 m means yes
func _lies_below_a_slope(p: Vector3) -> bool:
	var ground := _terrain.get_ground_rect()
	var at := Vector2(p.x, p.z)
	var steep := 0
	for _k in range(LOOK_UP_STEPS):
		var node := _overview.node_at(Vector3(at.x, 0.0, at.y))
		var gradient := _overview.gradients[node]
		var rise := gradient.length()
		if rise < 0.001:
			return false
		var slope := _overview.slopes[node]
		if (slope >= RouteMetrics.AVALANCHE_MIN_SLOPE and slope <= RouteMetrics.AVALANCHE_MAX_SLOPE + 10.0
				and TractionModel.is_snow(_overview.surfaces[node] as GameEnums.SurfaceType)):
			steep += 1
			if steep >= LOOK_UP_STEEP:
				return true
		at += gradient / rise * LOOK_UP_STEP
		if not ground.has_point(at):
			return false
	return false


func _rate_avalanche_terrain(_until: int) -> bool:
	result.avalanche_metres = _open.metres
	result.longest_avalanche_slope = _open.longest
	result.ates = RouteMetrics.ates_class(result)
	return true
