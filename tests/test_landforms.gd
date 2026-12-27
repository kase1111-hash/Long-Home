extends SceneTree
## Headless checks for the ribs, crags, gullies and knolls on the mountains:
## that the same mountain always gets the same ones; that the normal route, the
## summit plateau, base camp and the glacier are exactly as they are without
## them (the generator can leave them out); that every mountain has rock on both
## sides of the route all the way down, none of it cliff near the route, with
## open slopes between; that the surfaces say what the ground is; and that
## avalanches and saved runs treat bare rock as rock and the snow on it as snow.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_landforms.gd
##
## A "-s" script is compiled before the autoloads exist, so project classes
## are reached with load() and autoloads through /root (see smoke_goal.gd).

const MOUNTAINS: Array[String] = ["knife_edge", "north_face", "the_couloir", "storm_peak", "long_way_down"]

## ProceduralMountainGenerator.LandformKind
const RIB := 0
const CRAG := 1
const GULLY := 2
const KNOLL := 3

## The ground either side of the route's centre line that must not change
## (metres), and how far out rock still counts as beside the route
const UNTOUCHED := 8.0
const BESIDE := 45.0
## Ground a rib or crag has raised by this much belongs to it (metres), and so
## do the stones below it
const RAISED := 0.3
## One sample alone may stand this much over all those around it (metres), and
## the rounding of a height
const TOOTH := 0.5
const ROUNDING := 0.01

var _enums: Node
var _locator: Node
var _main: Node
var _generator_script: GDScript
var _surfaces: Dictionary
var _failures: Array[String] = []
var _checks := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	if _enums == null or _locator == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	_surfaces = _enums.SurfaceType
	_generator_script = load("res://src/systems/terrain/procedural_mountain_generator.gd")
	_main = (load("res://src/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)
	for _i in range(4):
		await process_frame

	for id in MOUNTAINS:
		var with: Object = _generate(id, true)
		var without: Object = _generate(id, false)
		_check_same_again(id, with)
		var distances := _route_distances(with)
		_check_untouched(id, with, without, distances)
		_check_layout(id, with, without, distances)
		_check_shapes(id, with, without)
		_check_open_ground(id, with, without)
		_main._ensure_terrain_loaded(id)
		await process_frame
		_check_surfaces(id, _locator.get_service("TerrainService"), with)
		_check_edges(id, _locator.get_service("TerrainService"), with, without)
		_check_lines(id, _locator.get_service("TerrainService"))
		if id == "north_face":
			_check_edits(_locator.get_service("TerrainService"))
	_finish("")


func _generate(id: String, landforms: bool) -> Object:
	var generator: Object = _generator_script.new()
	generator.with_landforms = landforms
	var mountain: Object = _locator.get_service("MountainDatabase").get_mountain(id)
	return generator.generate(id, mountain, 10, 64.0, 32)


# =============================================================================
# THE GENERATOR
# =============================================================================

func _check_same_again(id: String, first: Object) -> void:
	var second: Object = _generate(id, true)
	var same: bool = first.heights == second.heights and first.bareness == second.bareness and first.rubble == second.rubble
	_expect(same and first.landforms.size() == second.landforms.size(), "%s: the same mountain twice has the same ground (%d landforms)" % [id, first.landforms.size()])
	var listed := true
	for i in range(mini(first.landforms.size(), second.landforms.size())):
		var a: Object = first.landforms[i]
		var b: Object = second.landforms[i]
		if a.kind != b.kind or a.center != b.center or a.along != b.along or a.height != b.height \
				or a.half_length != b.half_length or a.half_width != b.half_width:
			listed = false
	_expect(listed, "%s: and lists the same landforms" % id)


## Metres from every sample to the route's centre line (up to 60)
func _route_distances(result: Object) -> PackedFloat32Array:
	var grid: int = result.grid_size
	var out := PackedFloat32Array()
	out.resize(grid * grid)
	out.fill(1000.0)
	var reach := int(60.0 / result.cell_size)
	for point: Vector2 in result.corridor:
		var cx := roundi((point.x - result.world_min.x) / result.cell_size)
		var cz := roundi((point.y - result.world_min.y) / result.cell_size)
		for z in range(maxi(0, cz - reach), mini(grid, cz + reach + 1)):
			var dz: float = result.world_min.y + z * result.cell_size - point.y
			for x in range(maxi(0, cx - reach), mini(grid, cx + reach + 1)):
				var dx: float = result.world_min.x + x * result.cell_size - point.x
				var d := sqrt(dx * dx + dz * dz)
				if d < out[z * grid + x]:
					out[z * grid + x] = d
	return out


func _slope(heights: PackedFloat32Array, grid: int, cell: float, i: int) -> float:
	var gx := (heights[i + 1] - heights[i - 1]) / (2.0 * cell)
	var gz := (heights[i + grid] - heights[i - grid]) / (2.0 * cell)
	return rad_to_deg(atan(sqrt(gx * gx + gz * gz)))


## What must be there exactly as it is without landforms
func _check_untouched(id: String, with: Object, without: Object, distances: PackedFloat32Array) -> void:
	_expect(with.corridor == without.corridor and with.start_xz == without.start_xz and with.goal_xz == without.goal_xz,
		"%s: the route runs where it did" % id)
	var grid: int = with.grid_size
	var highest := -INF
	var lowest := INF
	var highest_before := -INF
	var lowest_before := INF
	var route := 0.0
	var route_slope := 0.0
	var strewn := 0
	var plateaus := 0.0
	var ice := 0.0
	for z in range(1, grid - 1):
		for x in range(1, grid - 1):
			var i := z * grid + x
			highest = maxf(highest, with.heights[i])
			lowest = minf(lowest, with.heights[i])
			highest_before = maxf(highest_before, without.heights[i])
			lowest_before = minf(lowest_before, without.heights[i])
			var change := absf(with.heights[i] - without.heights[i])
			if distances[i] <= UNTOUCHED:
				route = maxf(route, change)
				route_slope = maxf(route_slope, absf(_slope(with.heights, grid, with.cell_size, i) - _slope(without.heights, grid, with.cell_size, i)))
				if with.bareness[i] > 0.0 or with.rubble[i] > 0.0:
					strewn += 1
			var p: Vector2 = with.world_min + Vector2(x, z) * with.cell_size
			if p.distance_to(with.start_xz) < 20.0 or p.distance_to(with.goal_xz) < 26.0:
				plateaus = maxf(plateaus, change)
			if with.glacier != null and (with.glacier.weights[i] > 0.0 or with.glacier.moraine[i] > 0.4):
				ice = maxf(ice, change)
	_expect(route < 0.01, "%s: no height within %d m of the route's centre line has changed (%.4f m at most)" % [id, int(UNTOUCHED), route])
	_expect(route_slope < 0.1, "%s: nor any slope (%.3f deg at most)" % [id, route_slope])
	_expect(strewn == 0, "%s: no rock or stones on it (%d samples)" % [id, strewn])
	_expect(plateaus < 0.01, "%s: the summit and base camp are as level as they were (%.4f m)" % [id, plateaus])
	_expect(absf(highest - highest_before) < 0.01 and absf(lowest - lowest_before) < 0.01,
		"%s: the summit is still the highest point and the foot of the mountain the lowest (%.2f to %.2f m, were %.2f to %.2f)" % [id, lowest, highest, lowest_before, highest_before])
	if with.glacier == null:
		return
	_expect(ice < 0.01, "%s: the ice, its crevasses and its moraines have not moved (%.4f m)" % [id, ice])
	var lips: bool = with.glacier.crevasses.size() == without.glacier.crevasses.size()
	for k in range(mini(with.glacier.crevasses.size(), without.glacier.crevasses.size())):
		if with.glacier.crevasses[k].lip_heights != without.glacier.crevasses[k].lip_heights:
			lips = false
	_expect(lips and with.glacier.ela_elevation == without.glacier.ela_elevation, "%s: nor the crevasses' lips" % id)


## What is on the list, where it stands, and how steep it is near the route
func _check_layout(id: String, with: Object, without: Object, distances: PackedFloat32Array) -> void:
	var counts := {RIB: 0, CRAG: 0, GULLY: 0, KNOLL: 0}
	var sound := true
	for form in with.landforms:
		counts[form.kind] += 1
		var length: float = 2.0 * form.half_length
		var width: float = 2.0 * form.half_width
		var fits := absf(form.along.length() - 1.0) < 0.001
		match form.kind:
			RIB:
				fits = fits and length >= 36.0 and length <= 140.0 and width >= 8.0 and width <= 18.0 and form.height >= 3.0 and form.height <= 10.0
			CRAG:
				fits = fits and minf(length, width) >= 8.0 and maxf(length, width) <= 25.0 and form.height >= 3.0 and form.height <= 10.0
			GULLY:
				fits = fits and form.height <= -2.0 and form.height >= -4.0
			KNOLL:
				fits = fits and form.height >= 0.5 and form.height <= 2.5
		if not fits:
			sound = false
			print("[test_landforms] %s: kind %d, %.1f x %.1f m, %.1f high" % [id, form.kind, length, width, form.height])
	_expect(sound, "%s: every landform is of a size its kind can have" % id)
	_expect(counts[RIB] >= 15 and counts[CRAG] >= 15 and counts[GULLY] >= 5 and counts[KNOLL] >= 30,
		"%s: ribs, crags, gullies and knolls (%d, %d, %d, %d)" % [id, counts[RIB], counts[CRAG], counts[GULLY], counts[KNOLL]])

	# The tallest rock beside each quarter of the route, on either side
	var tallest := PackedFloat32Array()
	tallest.resize(8)
	tallest.fill(0.0)
	var corridor: PackedVector2Array = with.corridor
	for form in with.landforms:
		if form.kind != RIB and form.kind != CRAG:
			continue
		var ends: float = maxf(form.half_length - form.half_width, 0.0)
		for step in range(-2, 3):
			var p: Vector2 = form.center + form.along * ends * 0.5 * float(step)
			var at := _nearest(corridor, p)
			if p.distance_to(corridor[at]) > BESIDE:
				continue
			var ahead := corridor[mini(at + 1, corridor.size() - 1)] - corridor[maxi(at - 1, 0)]
			var side := 0 if ahead.cross(p - corridor[at]) > 0.0 else 1
			var quarter := mini(3, 4 * at / corridor.size())
			tallest[side * 4 + quarter] = maxf(tallest[side * 4 + quarter], _raised_near(with, without, p, 6.0))
	var least := INF
	for value in tallest:
		least = minf(least, value)
	_expect(least >= 1.8, "%s: rock beside every quarter of the route, on both sides (it stands %.1f m high where it is lowest)" % [id, least])

	# Steepness beside the route, where something was built
	var grid: int = with.grid_size
	var built := 0
	var cliffs := 0
	for i in range(grid, grid * (grid - 1)):
		var x := i % grid
		if x == 0 or x == grid - 1 or distances[i] > BESIDE or absf(with.heights[i] - without.heights[i]) < 0.05:
			continue
		# (what was a cliff before is one still)
		if _slope(without.heights, grid, with.cell_size, i) > 62.0:
			continue
		built += 1
		if _slope(with.heights, grid, with.cell_size, i) >= _enums.SLOPE_THRESHOLDS.cliff_min:
			cliffs += 1
	_expect(built > 500 and cliffs == 0,
		"%s: what stands within %d m of the route is no cliff (%d of %d samples)" % [id, int(BESIDE), cliffs, built])


## The ground is as the list says: raised where a rib, a crag or a knoll
## stands and cut where a gully runs, down the mountain and not across it, and
## without needles one sample wide
func _check_shapes(id: String, with: Object, without: Object) -> void:
	var grid: int = with.grid_size
	var there := {RIB: 0, CRAG: 0, GULLY: 0, KNOLL: 0}
	var counts := {RIB: 0, CRAG: 0, GULLY: 0, KNOLL: 0}
	var strewn := {RIB: 0, CRAG: 0}
	var down := 0
	var across := 0
	for form in with.landforms:
		counts[form.kind] += 1
		var changed := 0.0
		var reach: float = minf(form.half_length, form.half_width)
		var at: Vector2 = (form.center - with.world_min) / with.cell_size
		for z in range(maxi(0, int(at.y - reach / 2.0)), mini(grid, int(at.y + reach / 2.0) + 2)):
			for x in range(maxi(0, int(at.x - reach / 2.0)), mini(grid, int(at.x + reach / 2.0) + 2)):
				var change: float = with.heights[z * grid + x] - without.heights[z * grid + x]
				changed = minf(changed, change) if form.kind == GULLY else maxf(changed, change)
		if absf(changed) > absf(form.height) * 0.35:
			there[form.kind] += 1
		if strewn.has(form.kind) and _stones_around(with, form) >= 5:
			strewn[form.kind] += 1
		if form.kind == RIB or form.kind == GULLY:
			var ahead: Vector2 = form.along * 18.0
			var aside := Vector2(-ahead.y, ahead.x)
			var fall := _height_near(without, form.center - ahead) - _height_near(without, form.center + ahead)
			if fall > absf(_height_near(without, form.center - aside) - _height_near(without, form.center + aside)):
				down += 1
			else:
				across += 1
	for kind in there:
		_expect(there[kind] >= 0.8 * counts[kind], "%s: %d of %d %s are to be found in the ground" % [id, there[kind], counts[kind], ["ribs", "crags", "gullies", "knolls"][kind]])
	_expect(strewn[RIB] > 0.7 * counts[RIB] and strewn[CRAG] > 0.7 * counts[CRAG],
		"%s: stones lie below most ribs and crags (%d of %d, %d of %d)" % [id, strewn[RIB], counts[RIB], strewn[CRAG], counts[CRAG]])
	_expect(down > 9 * across, "%s: ribs and gullies run down the mountain (%d of %d)" % [id, down, down + across])

	var needles := 0
	for z in range(1, grid - 1):
		for x in range(1, grid - 1):
			var i := z * grid + x
			if absf(with.heights[i] - without.heights[i]) < RAISED:
				continue
			var around := -INF
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					if dx != 0 or dz != 0:
						around = maxf(around, with.heights[i + dz * grid + dx])
			if with.heights[i] > around + TOOTH + ROUNDING:
				needles += 1
	_expect(needles == 0, "%s: none of them ends in a needle (%d samples)" % [id, needles])


## Samples covered with loose stones within a rib's or a crag's own reach
func _stones_around(result: Object, form: Object) -> int:
	var grid: int = result.grid_size
	var reach: float = form.half_length + form.half_width
	var at: Vector2 = (form.center - result.world_min) / result.cell_size
	var cells := int(ceil(reach / result.cell_size))
	var stones := 0
	for z in range(maxi(0, int(at.y) - cells), mini(grid, int(at.y) + cells + 1)):
		for x in range(maxi(0, int(at.x) - cells), mini(grid, int(at.x) + cells + 1)):
			var out: Vector2 = result.world_min + Vector2(x, z) * result.cell_size - form.center
			if absf(out.cross(form.along)) < form.half_width * 1.5 and out.dot(form.along) > -form.half_length \
					and out.dot(form.along) < form.half_length * 2.0 and result.rubble[z * grid + x] > 0.5:
				stones += 1
	return stones


## Height of the sample nearest a point
func _height_near(result: Object, p: Vector2) -> float:
	var grid: int = result.grid_size
	var at: Vector2 = (p - result.world_min) / result.cell_size
	return result.heights[clampi(roundi(at.y), 0, grid - 1) * grid + clampi(roundi(at.x), 0, grid - 1)]


func _nearest(points: PackedVector2Array, p: Vector2) -> int:
	var best := 0
	for i in range(points.size()):
		if points[i].distance_squared_to(p) < points[best].distance_squared_to(p):
			best = i
	return best


## The most the ground has risen within radius of a point
func _raised_near(with: Object, without: Object, p: Vector2, radius: float) -> float:
	var most := 0.0
	var grid: int = with.grid_size
	var at: Vector2 = (p - with.world_min) / with.cell_size
	var reach := int(ceil(radius / with.cell_size))
	for z in range(maxi(0, int(at.y) - reach), mini(grid, int(at.y) + reach + 1)):
		for x in range(maxi(0, int(at.x) - reach), mini(grid, int(at.x) + reach + 1)):
			most = maxf(most, with.heights[z * grid + x] - without.heights[z * grid + x])
	return most


## Rock takes up its share of the ground and no more; between it the slopes are
## wide, and as many of them as before are of the steepness that slides
func _check_open_ground(id: String, with: Object, without: Object) -> void:
	var grid: int = with.grid_size
	var rock := PackedByteArray()
	rock.resize(grid * grid)
	rock.fill(0)
	for form in with.landforms:
		if form.kind != RIB and form.kind != CRAG:
			continue
		var reach: float = form.half_length + form.half_width
		var at: Vector2 = (form.center - with.world_min) / with.cell_size
		var cells := int(ceil(reach / with.cell_size))
		for z in range(maxi(0, int(at.y) - cells), mini(grid, int(at.y) + cells + 1)):
			for x in range(maxi(0, int(at.x) - cells), mini(grid, int(at.x) + cells + 1)):
				var i := z * grid + x
				var out: Vector2 = with.world_min + Vector2(x, z) * with.cell_size - form.center
				if absf(out.dot(form.along)) < form.half_length + 1.0 and absf(out.cross(form.along)) < form.half_width * 1.5 \
						and with.heights[i] - without.heights[i] > RAISED:
					rock[i] = 1
	for i in range(rock.size()):
		if with.rubble[i] > 0.5 or with.bareness[i] > 0.5:
			rock[i] = 1
	var nearest: PackedInt32Array = (load("res://src/systems/terrain/cliff_distance_field.gd") as GDScript).compute_nearest(grid, grid, rock)
	var ground := 0
	var taken := 0
	var wide := 0
	var slides := 0
	var slid := 0
	for z in range(1, grid - 1):
		for x in range(1, grid - 1):
			var i := z * grid + x
			if with.glacier != null and with.glacier.weights[i] >= 0.5:
				continue
			ground += 1
			if rock[i] == 1:
				taken += 1
			elif Vector2(x, z).distance_to(Vector2(nearest[i] % grid, nearest[i] / grid)) * with.cell_size > 14.0:
				wide += 1
			var before := _slope(without.heights, grid, with.cell_size, i)
			if before >= _enums.SLOPE_THRESHOLDS.slide_min and before < _enums.SLOPE_THRESHOLDS.downclimb_min:
				slid += 1
			if rock[i] == 0:
				var now := _slope(with.heights, grid, with.cell_size, i)
				if now >= _enums.SLOPE_THRESHOLDS.slide_min and now < _enums.SLOPE_THRESHOLDS.downclimb_min:
					slides += 1
	var share := float(taken) / float(ground)
	_expect(share > 0.1 and share < 0.2, "%s: ribs and crags stand on %.0f%% of the ground off the glacier" % [id, share * 100.0])
	_expect(float(wide) / float(ground) > 0.3, "%s: %.0f%% of it is open slope, 14 m or more from any of them" % [id, 100.0 * float(wide) / float(ground)])
	_expect(float(slides) > 0.8 * float(slid), "%s: the open slopes still slide (%d samples of 30 to 35 deg, %d on the bare face)" % [id, slides, slid])


# =============================================================================
# THE LOADED MOUNTAIN
# =============================================================================

func _is_snow(surface: int) -> bool:
	return surface in [_surfaces["SNOW_FIRM"], _surfaces["SNOW_SOFT"], _surfaces["SNOW_PACKED"], _surfaces["SNOW_POWDER"]]


func _check_surfaces(id: String, terrain: Object, result: Object) -> void:
	_expect(terrain.landforms.size() == result.landforms.size(), "%s: the terrain service hands out the landforms (%d)" % [id, terrain.landforms.size()])
	var classifier: Object = terrain.surface_classifier
	var rock_kinds: Array = [_surfaces["ROCK_DRY"], _surfaces["MIXED"]]
	var cells := 0
	var snow := 0
	var steep_snow := 0
	var steep_scree := 0
	var bare := 0
	var bare_wrong := 0
	var bare_gentle := 0
	var rubble := 0
	var rubble_wrong := 0
	for chunk in terrain.chunks.values():
		for column in chunk.cells:
			for cell in column:
				cells += 1
				var is_snow := _is_snow(cell.surface_type)
				if is_snow:
					snow += 1
				if is_snow and cell.slope_angle > classifier.rock_slope_threshold + 0.01:
					steep_snow += 1
				if cell.is_glacier:
					continue
				if cell.surface_type == _surfaces["SCREE"] and cell.slope_angle > 45.0:
					steep_scree += 1
				if cell.bareness >= classifier.bare_threshold:
					bare += 1
					if cell.slope_angle < classifier.rock_slope_threshold:
						bare_gentle += 1
					if not cell.surface_type in rock_kinds:
						bare_wrong += 1
				elif cell.rubble >= classifier.rubble_threshold and cell.slope_angle <= classifier.scree_max_slope:
					rubble += 1
					if cell.surface_type != _surfaces["SCREE"]:
						rubble_wrong += 1
	var share := float(snow) / float(cells)
	_expect(share > 0.62 and share < 0.73, "%s: snow covers %.1f%% of the ground" % [id, share * 100.0])
	_expect(steep_snow == 0, "%s: no snow on ground steeper than it holds (%d cells)" % [id, steep_snow])
	_expect(steep_scree == 0, "%s: no loose stones on a face (%d cells)" % [id, steep_scree])
	_expect(bare > 1500 and bare_wrong == 0, "%s: what the wind keeps clear is rock (%d cells, %d are not)" % [id, bare, bare_wrong])
	_expect(bare_gentle > 700, "%s: and not only where it is steep (%d cells)" % [id, bare_gentle])
	_expect(rubble > 1000 and rubble_wrong == 0, "%s: stones lie below it (%d cells, %d are not scree)" % [id, rubble, rubble_wrong])

	var route_rock := 0
	for i in range(0, terrain.corridor.size(), 4):
		var cell: Object = terrain.get_cell_at(terrain.corridor[i])
		if cell != null and (cell.bareness > 0.0 or cell.rubble > 0.0):
			route_rock += 1
	_expect(route_rock == 0, "%s: the route itself has none of it" % id)


## No water gathers on the edges and tops of what stands out, so there is no
## ice there (a few of these samples belong to a rough face behind the rock)
func _check_edges(id: String, terrain: Object, with: Object, without: Object) -> void:
	var grid: int = with.grid_size
	var edges := {RIB: 0, CRAG: 0, KNOLL: 0}
	var iced := {RIB: 0, CRAG: 0, KNOLL: 0}
	for form in with.landforms:
		if form.kind == GULLY:
			continue
		var least := 0.4 if form.kind == KNOLL else 1.0
		var reach: float = form.half_length * 0.8
		for t in range(-int(reach / 2.0), int(reach / 2.0) + 1):
			for u in range(-int(form.half_width / 2.0), int(form.half_width / 2.0) + 1):
				var p: Vector2 = form.center + form.along * 2.0 * float(t) + Vector2(-form.along.y, form.along.x) * 2.0 * float(u)
				var at: Vector2 = (p - with.world_min) / with.cell_size
				var i := clampi(roundi(at.y), 0, grid - 1) * grid + clampi(roundi(at.x), 0, grid - 1)
				var cell: Object = terrain.get_cell_at(Vector3(p.x, 0.0, p.y))
				if cell == null or cell.is_glacier or cell.drainage < 0.6 or with.heights[i] - without.heights[i] < least:
					continue
				edges[form.kind] += 1
				if cell.surface_type == _surfaces["ICE"]:
					iced[form.kind] += 1
	var dry := true
	for kind in edges:
		if edges[kind] < 100 or iced[kind] > 0.05 * edges[kind]:
			dry = false
	_expect(dry, "%s: no ice on the edges of ribs, crags and knolls, where no water gathers (%s of %s places)" % [id, str(iced.values()), str(edges.values())])


## The guidebook still has its lines: rock beside the straight way down must
## not push the direct route onto the normal one
func _check_lines(id: String, terrain: Object) -> void:
	var routes: Array = (load("res://src/systems/planning/route_survey.gd") as GDScript).survey(terrain)
	var styles: Array = routes.map(func(route: Object) -> String: return route.id)
	_expect(styles.has("normal") and styles.has("direct") and styles.has("rib"), "%s: the normal route, a direct one and a rib are surveyed (%s)" % [id, ", ".join(styles)])
	var sound := true
	for route in routes:
		if route.metrics.minutes < 40.0 or route.metrics.minutes > 240.0 or route.metrics.rappels > 4:
			sound = false
			print("[test_landforms] %s: %s, %s, %.0f min, %d rappels" % [id, route.name, route.metrics.grade, route.metrics.minutes, route.metrics.rappels])
	_expect(sound, "%s: every line goes down in a day's work" % id)


# =============================================================================
# SNOW THAT MOVES, WEATHER, AND A RUN SET ASIDE
# =============================================================================

func _check_edits(terrain: Object) -> void:
	# A rib with snow beside it, away from the glacier
	var classifier: Object = terrain.surface_classifier
	var spot := Vector2.ZERO
	var most := 0
	for form in terrain.landforms:
		if form.kind != RIB or terrain.glacier.weight_at(form.center) > 0.0:
			continue
		var bare := 0
		var snow := 0
		for cell in terrain.get_cells_in_radius(Vector3(form.center.x, terrain.get_height_at(Vector3(form.center.x, 0.0, form.center.y)), form.center.y), 14.0):
			if cell.bareness >= classifier.bare_threshold:
				bare += 1
			elif _is_snow(cell.surface_type):
				snow += 1
		if mini(bare, snow) > most:
			most = mini(bare, snow)
			spot = form.center
	_expect(most >= 15, "a rib with bare rock and snow on it (%d cells of each at least)" % most)

	# Debris on one half of the circle; a slab slides off the other, leaving a crown
	var before := _surfaces_around(terrain, spot)
	var service := terrain
	var mark := func(cell: Object, delta: float) -> void:
		if delta > 0.0:
			cell.debris_depth += delta
		else:
			cell.avalanche_bed = true
	var changed: int = terrain.edit_heights(spot, 12.0, func(p: Vector2) -> float: return 1.5 if p.x > spot.x else -1.8, mark, "Test avalanche")
	_expect(changed > 60, "an avalanche ran over it (%d vertices)" % changed)
	var after := _surfaces_around(service, spot)
	_check_after_avalanche(terrain, spot, before, "after the avalanche")

	# The weather changes: every surface is worked out again
	terrain.update_surface_conditions(classifier.base_temperature, classifier.sun_altitude, classifier.sun_azimuth)
	_check_after_avalanche(terrain, spot, before, "and when the surfaces are worked out again")
	_expect(_surfaces_around(terrain, spot) == after, "which changes nothing about them in the same weather")

	# Set aside and picked up on the fresh mountain
	var changes: Dictionary = terrain.get_changes()
	var ground: float = terrain.get_height_at(Vector3(spot.x + 4.0, 0.0, spot.y))
	terrain.load_terrain("north_face")
	var fresh: float = terrain.get_height_at(Vector3(spot.x + 4.0, 0.0, spot.y))
	_expect(terrain.is_same_ground(changes) and terrain.restore_changes(changes) == changed, "a run picked up again finds all of it")
	_expect(absf(terrain.get_height_at(Vector3(spot.x + 4.0, 0.0, spot.y)) - ground) < 0.001 and absf(ground - fresh) > 1.0, "at the height it lay")
	_expect(_surfaces_around(terrain, spot) == after, "with the same snow and the same rock")

	# A run from before the mountain had its present shape
	terrain.load_terrain("north_face")
	var old := changes.duplicate()
	old.erase("shape")
	_expect(not terrain.is_same_ground(old) and terrain.restore_changes(old) == 0 and not terrain.modified,
		"changes made on ground of another shape are left out")
	_expect(absf(terrain.get_height_at(Vector3(spot.x + 4.0, 0.0, spot.y)) - fresh) < 0.001, "and the ground stays as it is")

	# Its climber stood wherever they stood: on or beside every rib and crag
	# there is, or in the air over a gully
	var limit: float = _enums.SLOPE_THRESHOLDS.slide_min
	var steep := 0
	var lost := 0
	var far := 0.0
	for form in terrain.landforms:
		for side: float in [-0.6, 0.0, 0.6]:
			var p: Vector2 = form.center + Vector2(-form.along.y, form.along.x) * form.half_width * side
			var stood := Vector3(p.x, terrain.get_height_at(Vector3(p.x, 0.0, p.y)) - 3.0, p.y)
			if terrain.get_slope_at(stood) >= limit:
				steep += 1
			var footing: Vector3 = terrain.find_footing(stood)
			far = maxf(far, Vector2(footing.x - p.x, footing.z - p.y).length())
			if absf(footing.y - terrain.get_height_at(footing)) > 0.01 or terrain.get_slope_at(footing) >= limit:
				lost += 1
	_expect(steep > 100 and lost == 0 and far <= 40.0,
		"a climber who stood where there is a rib or a gully now gets a footing on the ground (%d places too steep, %d without one, %.0f m away at most)" % [steep, lost, far])

	# On the glacier the ground is as it was: whoever stood there stays, and
	# nobody is sent to the bottom of a crevasse
	var moved := 0
	var sunk := 0
	var beside := 0
	for crevasse in terrain.glacier.crevasses:
		for point: Vector2 in crevasse.points:
			for off: Vector2 in [Vector2(5.0, 0.0), Vector2(-5.0, 0.0), Vector2(0.0, 5.0), Vector2(0.0, -5.0)]:
				var p: Vector2 = point + off
				var feet := Vector3(p.x, terrain.get_height_at(Vector3(p.x, 0.0, p.y)) + 0.1, p.y)
				if terrain.get_slope_at(feet) < limit or terrain.glacier.crevasse_at(p, 1.2) != null:
					continue
				beside += 1
				if terrain.find_footing(feet).distance_to(feet) > 0.2:
					moved += 1
				var footing: Vector3 = terrain.find_footing(feet + Vector3.DOWN * 5.0)
				if terrain.get_slope_at(footing) < limit and terrain.glacier.crevasse_at(Vector2(footing.x, footing.z), 1.2) != null:
					sunk += 1
	_expect(beside > 10 and moved == 0, "one who stood on ground that has not changed stays there, steep or not (%d places, %d moved)" % [beside, moved])
	_expect(sunk == 0, "and none is stood in a crevasse (%d)" % sunk)


func _surfaces_around(terrain: Object, spot: Vector2) -> Dictionary:
	var out := {}
	var middle: Vector2i = terrain.vertex_key(spot)
	for dz in range(-10, 11):
		for dx in range(-10, 11):
			var p: Vector2 = terrain.vertex_position(middle + Vector2i(dx, dz))
			out[Vector2i(dx, dz)] = int(terrain.get_cell_at(Vector3(p.x, 0.0, p.y)).surface_type)
	return out


func _check_after_avalanche(terrain: Object, spot: Vector2, before: Dictionary, when: String) -> void:
	var middle: Vector2i = terrain.vertex_key(spot)
	var debris := 0
	var debris_wrong := 0
	var rock := 0
	var rock_wrong := 0
	var snow := 0
	var snow_wrong := 0
	var steep := 0
	for key: Vector2i in before:
		var p: Vector2 = terrain.vertex_position(middle + key)
		var cell: Object = terrain.get_cell_at(Vector3(p.x, 0.0, p.y))
		if cell.debris_depth >= 0.05:
			debris += 1
			if cell.surface_type != _surfaces["SNOW_PACKED"]:
				debris_wrong += 1
		elif cell.bareness >= terrain.surface_classifier.bare_threshold:
			rock += 1
			if _is_snow(cell.surface_type):
				rock_wrong += 1
		elif _is_snow(before[key]):
			snow += 1
			if cell.slope_angle > terrain.surface_classifier.rock_slope_threshold:
				steep += 1
			if not _is_snow(cell.surface_type) and cell.surface_type != _surfaces["ICE"]:
				snow_wrong += 1
	_expect(debris > 20 and debris_wrong == 0, "%s debris is snow, on rock too (%d cells, %d are not)" % [when, debris, debris_wrong])
	_expect(rock > 10 and rock_wrong == 0, "%s bare rock is rock (%d cells, %d are not)" % [when, rock, rock_wrong])
	_expect(snow > 20 and steep > 0 and snow_wrong == 0, "%s snow is snow, at the crown as well (%d cells, %d of them steep, %d are not)" % [when, snow, steep, snow_wrong])


# =============================================================================
# HARNESS
# =============================================================================

func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_landforms] ok: %s" % what)
	else:
		print("[test_landforms] FAILED: %s" % what)
		_failures.append(what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	if _failures.is_empty():
		print("[test_landforms] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_landforms] FAIL: %d of %d: %s" % [_failures.size(), _checks, "; ".join(_failures)])
		quit(1)
