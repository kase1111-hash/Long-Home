class_name SurfaceClassifier
extends RefCounted
## Classifies terrain surface types based on environmental conditions
## Determines snow, ice, rock, and mixed surfaces
##
## Rock shows where the ground is too steep for snow, below the snow line, and
## where the wind keeps it clear however gentle it is (TerrainGrid.bareness);
## loose stones lie below it (TerrainGrid.rubble) on ground they can rest on.
## Where the layout of the mountain wants something else (TerrainGrid.cover), it
## has it: powder in a bowl, ice on a pitch.
##
## There is one set of rules for all of it (read_surfaces): the mountain seen
## from afar, a chunk worked out in detail, and a single vertex.

# =============================================================================
# CONFIGURATION
# =============================================================================

## Snow line elevation (meters) - below this is rock/mixed
var snow_line: float = 2500.0

## Permanent snow line - always snow above this
var permanent_snow_line: float = 3500.0

## Temperature threshold for ice formation (Celsius)
var freeze_threshold: float = 0.0

## Temperature threshold for snow softening
var soft_snow_threshold: float = -5.0

## Minimum slope for scree formation (degrees)
var scree_min_slope: float = 30.0

## Loose stones do not lie on anything steeper than this (degrees): it is rock
var scree_max_slope: float = 42.0

## Ground barer than this shows its rock, and barer than the second is rock
## all over: between them snow lies in its cracks (TerrainGrid.bareness)
var bare_threshold: float = 0.5
var clear_threshold: float = 0.6

## Ground with more loose stones on it than this is scree (TerrainGrid.rubble)
var rubble_threshold: float = 0.5

## Maximum slope for snow accumulation (degrees)
var snow_max_slope: float = 55.0

## Slope above which faces shed snow and show rock even above the snow line (degrees)
var rock_slope_threshold: float = 44.0

## Drainage above which a cell counts as a gully floor (0-1)
var gully_drainage_threshold: float = 0.45

## Gullies within this height above the snow line fill with scree instead of snow (metres)
var scree_band_height: float = 120.0

# =============================================================================
# ENVIRONMENTAL STATE
# =============================================================================

## Current temperature at reference elevation (Celsius)
var base_temperature: float = -10.0

## Temperature lapse rate (degrees per 100m elevation)
var lapse_rate: float = 0.65

## Current sun angle (altitude in degrees)
var sun_altitude: float = 45.0

## Current sun azimuth (compass direction in degrees)
var sun_azimuth: float = 180.0

## Time since last precipitation (hours)
var time_since_precipitation: float = 24.0

## Recent precipitation type (snow, rain, none)
var recent_precipitation: String = "none"

## Is it currently precipitating
var is_precipitating: bool = false


# =============================================================================
# THE GROUND
# =============================================================================

## The mountain it speaks of, and the glacier on it (null when none)
var _grid: TerrainGrid = null
var _glacier: GlacierField = null
## The glacier's own samples lie on the vertices: read them without a call
var _ice_on_vertices: bool = false
## Square -> indices of the crevasses whose slot may lie in it, and the box round
## each slot in vertices
var _slots_in: Dictionary = {}
var _slot_boxes: Array[Rect2i] = []

## A point this close to the edge of a crevasse is in its walls (metres)
const SLOT_MARGIN := 1.2
## Rubble ridges beside a glacier higher than this are bare (metres)
const MORAINE_HEIGHT := 1.2
## Debris thinner than this does not change the surface (metres)
const DEBRIS_MIN := 0.05
## In a slot whose bridge has fallen: from this far below the lip (metres) it is
## the bridge's debris, above it the walls. Bridges fall at least 4 m.
const BRIDGE_DEBRIS_DEPTH := 2.5

## The kinds of snow are the first of the surface types, up to this one
const SNOW_LAST := GameEnums.SurfaceType.SNOW_POWDER
## What the layout of the mountain asks for (ProceduralMountainGenerator.Cover):
## the rules, powder, ice, firm snow
const COVER_SURFACES: Array[int] = [
	GameEnums.SurfaceType.SNOW_FIRM,
	GameEnums.SurfaceType.SNOW_POWDER,
	GameEnums.SurfaceType.ICE,
	GameEnums.SurfaceType.SNOW_FIRM,
]


## Another one with the same limits and the same weather, for the next mountain
func copy() -> SurfaceClassifier:
	var other := SurfaceClassifier.new()
	for property in get_property_list():
		var name: String = property["name"]
		if property["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE and not name.begins_with("_"):
			other.set(name, get(name))
	return other


## The mountain that surfaces are asked of from now on
func set_ground(grid: TerrainGrid, glacier: GlacierField) -> void:
	_grid = grid
	_glacier = glacier
	_slots_in.clear()
	_slot_boxes.clear()
	_ice_on_vertices = false
	if grid == null or glacier == null:
		return
	_ice_on_vertices = (
		glacier.grid_min.is_equal_approx(grid.origin)
		and is_equal_approx(glacier.cell_size, grid.cell_size)
		and glacier.grid_width >= grid.width and glacier.grid_depth >= grid.depth
		and glacier.weights.size() == glacier.grid_width * glacier.grid_depth
		and glacier.moraine.size() == glacier.weights.size()
	)
	for index in range(glacier.crevasses.size()):
		var crevasse := glacier.crevasses[index]
		var box := Rect2(crevasse.points[0], Vector2.ZERO)
		for point in crevasse.points:
			box = box.expand(point)
		box = box.grow(crevasse.width * 0.5 + SLOT_MARGIN)
		var first := Vector2i(((box.position - grid.origin) / grid.cell_size).ceil())
		var last := Vector2i(((box.end - grid.origin) / grid.cell_size).floor())
		var vertices := Rect2i(first, last - first + Vector2i.ONE).intersection(Rect2i(0, 0, grid.width, grid.depth))
		_slot_boxes.append(vertices)
		if not vertices.has_area():
			continue
		var from := vertices.position / grid.chunk_resolution
		var to := (vertices.end - Vector2i.ONE) / grid.chunk_resolution
		for z in range(from.y, to.y + 1):
			for x in range(from.x, to.x + 1):
				var square := Vector2i(x, z)
				if not _slots_in.has(square):
					_slots_in[square] = [] as Array[int]
				_slots_in[square].append(index)


## What lies on the ground at one vertex (GameEnums.SurfaceType)
func surface_at(vertex: int) -> int:
	var into := PackedByteArray([0])
	read_surfaces(vertex, 1, 1, PackedVector2Array([_grid.gradient(vertex)]), PackedFloat32Array([_grid.curvature(vertex)]), 0, into, 0)
	return into[0]


## What lies on count vertices in a row, every stride-th from a vertex on, all in
## one square. Their gradients and curvatures (TerrainGrid) stand in the arrays
## from place at on, one after the other, and the surfaces
## (GameEnums.SurfaceType) go into the array given, from place into_at on. It
## asks nothing but the ground itself, so the answer is the same whenever it is
## given.
func read_surfaces(
	vertex: int, stride: int, count: int,
	gradients: PackedVector2Array, curvatures: PackedFloat32Array, at: int,
	into: PackedByteArray, into_at: int
) -> void:
	_read_rules(vertex, stride, count, gradients, curvatures, at, into, into_at)
	if not _grid.painted.is_empty():
		var i := vertex
		for k in range(count):
			if _grid.painted[i] != 0:
				into[into_at + k] = _grid.painted[i] - 1
			i += stride
	if _glacier != null:
		_lay_ice(vertex, stride, count, gradients, at, into, into_at)
	if not _grid.debris.is_empty() or not _grid.beds.is_empty() or not _grid.cut_snow.is_empty():
		_lay_changes(vertex, stride, count, gradients, at, into, into_at)


## The rules, and what the layout of the mountain wants (TerrainGrid.cover).
## Slopes are compared as metres of rise per metre, squared: the same limits,
## without a tangent for each vertex.
##
## Bare rock and stones that the wind keeps clear come first, on ground of any
## steepness. Below the snow line: rock, scree and wet rock. Above it cliffs are
## iced or mixed, steep faces shed their snow, gullies just above the line fill
## with scree, and all else is snow.
func _read_rules(
	vertex: int, stride: int, count: int,
	gradients: PackedVector2Array, curvatures: PackedFloat32Array, at: int,
	into: PackedByteArray, into_at: int
) -> void:
	var heights := _grid.heights
	var bareness := _grid.bareness
	var rubble := _grid.rubble
	var cover := _grid.cover
	var bare := roundi(bare_threshold * 100.0)
	var clear := roundi(clear_threshold * 100.0)
	var stony := roundi(rubble_threshold * 100.0)
	var scree_from := pow(tan(deg_to_rad(scree_min_slope)), 2.0)
	var scree_to := pow(tan(deg_to_rad(scree_max_slope)), 2.0)
	var steep := pow(tan(deg_to_rad(rock_slope_threshold)), 2.0)
	var cliff := pow(tan(deg_to_rad(snow_max_slope)), 2.0)
	var fresh := recent_precipitation == "snow" and (is_precipitating or time_since_precipitation < 6.0)
	var sunlight := sin(deg_to_rad(sun_altitude)) if sun_altitude >= 0.0 else 0.0
	var lapse := lapse_rate / 100.0
	var line := snow_line
	var i := vertex
	var out := into_at
	for k in range(at, at + count):
		var wanted := cover[i]
		if wanted != 0:
			into[out] = COVER_SURFACES[wanted]
			i += stride
			out += 1
			continue
		var type := GameEnums.SurfaceType.ROCK_DRY
		var height := heights[i]
		var wind := bareness[i]
		var gradient := gradients[k]
		var rise := gradient.length_squared()
		if wind >= bare:
			if wind < clear and height >= line:
				type = GameEnums.SurfaceType.MIXED
		elif rubble[i] >= stony and rise <= scree_to:
			type = GameEnums.SurfaceType.SCREE
		else:
			# How much water gathers (0-1): none on ribs, crags and knolls, which
			# stand out in the wind and are blown dry
			var water := 0.0 if wind > 0 else clampf(curvatures[k] * -10.0, 0.0, 1.0)
			var temperature := base_temperature - (height - line) * lapse
			if height < line:
				if water > 0.6:
					type = GameEnums.SurfaceType.ROCK_WET
				elif rise >= scree_from and rise <= scree_to:
					type = GameEnums.SurfaceType.SCREE
				elif temperature < freeze_threshold and water > 0.3:
					type = GameEnums.SurfaceType.ICE
			elif rise > cliff:
				if temperature < freeze_threshold:
					type = GameEnums.SurfaceType.ICE if water > 0.2 else GameEnums.SurfaceType.MIXED
			elif rise > steep:
				if temperature < freeze_threshold and water > 0.5:
					type = GameEnums.SurfaceType.ICE
			elif water > gully_drainage_threshold and rise >= scree_from and height < line + scree_band_height:
				type = GameEnums.SurfaceType.SCREE
			elif fresh:
				type = GameEnums.SurfaceType.SNOW_POWDER
			else:
				# Ice forms where snow melts and freezes again, in the shade, where
				# water gathers and on what faces north
				var aspect := 0.0
				var length := sqrt(rise)
				if length > 0.001:
					aspect = rad_to_deg(atan2(gradient.x, -gradient.y))
					if aspect < 0.0:
						aspect += 360.0
				var from_sun := absf(aspect - sun_azimuth)
				if from_sun > 180.0:
					from_sun = 360.0 - from_sun
				var sun := clampf(sunlight * (0.5 + 0.5 * length / sqrt(1.0 + rise) * (1.0 - from_sun / 180.0)), 0.0, 1.0)
				var ice := (1.0 - sun) * 0.3 + water * 0.2
				if (temperature > -2.0 or sun > 0.7) and temperature < freeze_threshold:
					ice += 0.4
				if aspect > 315.0 or aspect < 45.0:
					ice += 0.2
				if ice > 0.5:
					type = GameEnums.SurfaceType.ICE
				elif temperature > soft_snow_threshold:
					type = GameEnums.SurfaceType.SNOW_SOFT
				else:
					type = GameEnums.SurfaceType.SNOW_FIRM
		into[out] = type
		i += stride
		out += 1


## Ice where the glacier is bare (below the equilibrium line, in crevasse
## walls, in the icefalls), snow over the ice above it, rubble on the moraines
func _lay_ice(
	vertex: int, stride: int, count: int,
	gradients: PackedVector2Array, at: int,
	into: PackedByteArray, into_at: int
) -> void:
	var x := vertex % _grid.width
	var z := vertex / _grid.width
	var weights := _glacier.weights
	var moraine := _glacier.moraine
	var sample := z * _glacier.grid_width + x
	var slots: Array[int] = []
	for index: int in _slots_in.get(_grid.square_of(vertex), []):
		var box := _slot_boxes[index]
		if z >= box.position.y and z < box.end.y:
			slots.append(index)
	var icefall := pow(tan(deg_to_rad(40.0)), 2.0)
	for k in range(count):
		var weight := 0.0
		var ridge := 0.0
		if _ice_on_vertices:
			weight = weights[sample]
			ridge = moraine[sample]
		else:
			var p := _grid.origin + Vector2(x, z) * _grid.cell_size
			weight = _glacier.weight_at(p)
			ridge = _glacier.moraine_at(p)
		var i := vertex + k * stride
		var out := into_at + k
		if weight >= 0.5:
			var slot := _slot_over(slots, x, z) if not slots.is_empty() else null
			var type := into[out]
			if slot != null:
				# A slot: blue ice walls; a fallen bridge leaves soft debris at the
				# bottom. (By the depth: the slope of a vertex down there takes in
				# the walls beside it)
				var p := _grid.origin + Vector2(x, z) * _grid.cell_size
				var fallen := slot.bridged and slot.lip_height_at(p) - _grid.heights[i] > BRIDGE_DEBRIS_DEPTH
				into[out] = GameEnums.SurfaceType.SNOW_SOFT if fallen else GameEnums.SurfaceType.ICE
			elif _grid.cover[i] != 0:
				pass
			elif _grid.heights[i] < _glacier.ela_elevation or gradients[at + k].length_squared() > icefall:
				into[out] = GameEnums.SurfaceType.ICE
			elif type > SNOW_LAST:
				into[out] = GameEnums.SurfaceType.SNOW_FIRM
		elif ridge > MORAINE_HEIGHT and _grid.cover[i] == 0 and gradients[at + k].length_squared() < 1.0:
			into[out] = GameEnums.SurfaceType.SCREE
		x += stride
		sample += stride


## The open slot a vertex lies over, or null
func _slot_over(slots: Array[int], x: int, z: int) -> GlacierField.Crevasse:
	var p := _grid.origin + Vector2(x, z) * _grid.cell_size
	var over: GlacierField.Crevasse = null
	for index in slots:
		var box := _slot_boxes[index]
		if x < box.position.x or x >= box.end.x:
			continue
		var crevasse := _glacier.crevasses[index]
		if crevasse.contains(p, SLOT_MARGIN):
			if over != null:
				# Two of them cross here
				over = _glacier.crevasse_at(p, SLOT_MARGIN)
				break
			over = crevasse
	return null if over == null or over.is_bridged_at(p) else over


## Avalanche debris sets hard and lumpy, on rock as on snow; a slab's bed is
## the old, firm surface (rock that was blown clear had no slab on it); and
## what was cut out of snow is snow, whatever its steepness: a crown step or
## a debris edge is not rock
func _lay_changes(
	vertex: int, stride: int, count: int,
	gradients: PackedVector2Array, at: int,
	into: PackedByteArray, into_at: int
) -> void:
	for k in range(count):
		var i := vertex + k * stride
		var out := into_at + k
		if float(_grid.debris.get(i, 0.0)) >= DEBRIS_MIN:
			into[out] = GameEnums.SurfaceType.SNOW_PACKED
		elif _grid.beds.has(i) and not is_blown_clear(i, gradients[at + k]):
			into[out] = GameEnums.SurfaceType.SNOW_FIRM
		elif into[out] > SNOW_LAST and into[out] != GameEnums.SurfaceType.ICE and _grid.cut_snow.has(i):
			into[out] = GameEnums.SurfaceType.SNOW_FIRM


## Does the wind keep this ground clear of snow (rock, or loose stones)?
func is_blown_clear(vertex: int, gradient: Vector2) -> bool:
	return (
		_grid.bareness[vertex] >= roundi(bare_threshold * 100.0)
		or (_grid.rubble[vertex] >= roundi(rubble_threshold * 100.0) and gradient.length() <= tan(deg_to_rad(scree_max_slope)))
	)


## Is this ground part of the glacier?
func is_glacier(vertex: int) -> bool:
	if _glacier == null:
		return false
	var x := vertex % _grid.width
	var z := vertex / _grid.width
	if _ice_on_vertices:
		return _glacier.weights[z * _glacier.grid_width + x] >= 0.5
	return _glacier.weight_at(_grid.origin + Vector2(x, z) * _grid.cell_size) >= 0.5


## Set the snow line from the loaded terrain's elevation range: the lowest
## part of the descent (fraction of the range) is bare rock and scree
func configure_for_elevation_range(min_elevation: float, max_elevation: float, rock_fraction: float = 0.2) -> void:
	var range_height := maxf(max_elevation - min_elevation, 1.0)
	snow_line = min_elevation + range_height * clampf(rock_fraction, 0.0, 0.9)
	permanent_snow_line = min_elevation + range_height * 0.85
	scree_band_height = clampf(range_height * 0.2, 30.0, 200.0)


# =============================================================================
# WEATHER
# =============================================================================

## Update environmental state
func update_environment(
	temp: float,
	sun_alt: float,
	sun_az: float,
	precipitating: bool = false,
	precip_type: String = "none"
) -> void:
	base_temperature = temp
	sun_altitude = sun_alt
	sun_azimuth = sun_az

	if precipitating:
		is_precipitating = true
		recent_precipitation = precip_type
		time_since_precipitation = 0.0
	else:
		is_precipitating = false


## Advance time (for precipitation tracking)
func advance_time(hours: float) -> void:
	if not is_precipitating:
		time_since_precipitation += hours


# =============================================================================
# SURFACE PROPERTIES
# =============================================================================

## Get friction coefficient for surface type
func get_friction(surface: GameEnums.SurfaceType) -> float:
	return GameEnums.get_surface_friction(surface)


## Get firmness for surface type (0 = very soft, 1 = rock hard)
func get_firmness(surface: GameEnums.SurfaceType) -> float:
	match surface:
		GameEnums.SurfaceType.SNOW_POWDER:
			return 0.2
		GameEnums.SurfaceType.SNOW_SOFT:
			return 0.4
		GameEnums.SurfaceType.SNOW_FIRM:
			return 0.7
		GameEnums.SurfaceType.ICE:
			return 0.95
		GameEnums.SurfaceType.SCREE:
			return 0.5
		GameEnums.SurfaceType.ROCK_WET:
			return 1.0
		GameEnums.SurfaceType.ROCK_DRY:
			return 1.0
		GameEnums.SurfaceType.MIXED:
			return 0.6
		_:
			return 0.5


## Check if surface allows sliding
func allows_sliding(surface: GameEnums.SurfaceType) -> bool:
	return surface in [
		GameEnums.SurfaceType.SNOW_FIRM,
		GameEnums.SurfaceType.SNOW_SOFT,
		GameEnums.SurfaceType.SNOW_POWDER,
		GameEnums.SurfaceType.SCREE,
		GameEnums.SurfaceType.ICE  # Can slide but very dangerous
	]


## Get crampon effectiveness on surface
func get_crampon_effectiveness(surface: GameEnums.SurfaceType) -> float:
	match surface:
		GameEnums.SurfaceType.ICE:
			return 0.9  # Crampons essential
		GameEnums.SurfaceType.SNOW_FIRM:
			return 0.8
		GameEnums.SurfaceType.SNOW_SOFT:
			return 0.5
		GameEnums.SurfaceType.SNOW_POWDER:
			return 0.3  # Crampons less effective
		GameEnums.SurfaceType.ROCK_DRY:
			return 0.6
		GameEnums.SurfaceType.ROCK_WET:
			return 0.4
		_:
			return 0.5


## Get ice axe arrest effectiveness on surface
func get_arrest_effectiveness(surface: GameEnums.SurfaceType) -> float:
	match surface:
		GameEnums.SurfaceType.SNOW_FIRM:
			return 0.9  # Ideal for arrest
		GameEnums.SurfaceType.SNOW_SOFT:
			return 0.7
		GameEnums.SurfaceType.SNOW_POWDER:
			return 0.4  # Hard to arrest in powder
		GameEnums.SurfaceType.ICE:
			return 0.3  # Very difficult
		GameEnums.SurfaceType.SCREE:
			return 0.2  # Nearly impossible
		GameEnums.SurfaceType.ROCK_WET, GameEnums.SurfaceType.ROCK_DRY:
			return 0.1  # Can't really arrest on rock
		_:
			return 0.5


# =============================================================================
# SURFACE DESCRIPTION
# =============================================================================

## Get human-readable description of surface
func describe_surface(surface: GameEnums.SurfaceType) -> String:
	match surface:
		GameEnums.SurfaceType.SNOW_POWDER:
			return "Fresh powder snow - soft and deep"
		GameEnums.SurfaceType.SNOW_SOFT:
			return "Soft snow - warming and loose"
		GameEnums.SurfaceType.SNOW_FIRM:
			return "Firm consolidated snow - good purchase"
		GameEnums.SurfaceType.ICE:
			return "Ice - slick and unforgiving"
		GameEnums.SurfaceType.ROCK_DRY:
			return "Dry rock - solid footing"
		GameEnums.SurfaceType.ROCK_WET:
			return "Wet rock - slippery"
		GameEnums.SurfaceType.SCREE:
			return "Loose scree - unstable footing"
		GameEnums.SurfaceType.MIXED:
			return "Mixed terrain - variable conditions"
		_:
			return "Unknown surface"


## Get risk warning for surface
func get_surface_warning(surface: GameEnums.SurfaceType) -> String:
	match surface:
		GameEnums.SurfaceType.ICE:
			return "Extreme slip hazard. Crampons essential."
		GameEnums.SurfaceType.ROCK_WET:
			return "Slippery when wet. Take care."
		GameEnums.SurfaceType.SCREE:
			return "Unstable. Watch your footing."
		GameEnums.SurfaceType.SNOW_POWDER:
			return "Deep snow. Exhausting to travel through."
		_:
			return ""
