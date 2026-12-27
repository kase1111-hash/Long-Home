extends SceneTree
## Headless checks for what stands and lies on the mountains (TerrainScatter,
## ScatterRings, ScatterMeshes). On all five: every quarter of the view from every
## 10 m of the route holds trees or boulders, small things lie loosely near the
## line, trees grow as high as the climate lets them, the route stays clear and
## no line of colliders fences a slope off, nothing floats, trees, boulders and séracs keep to their ground, every
## object is drawn exactly once wherever the camera is, with few nodes, big
## blocks stop the climber where they are seen, and the
## same mountain grows the same objects. On one of them: authored meshes, rope
## anchors, the map, and that everything comes down with ground that is lowered
## later; then, in a live descent, that walking into a boulder is
## blocked harmlessly and sliding into a tree hurts, that a big block does not
## come between the climber and the camera, and that incidents announced on the
## EventBus reach the run.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_scatter.gd
##
## A "-s" script is compiled before the autoloads exist, so project classes
## are reached with load() and autoloads through /root (see smoke_goal.gd).

const CONIFER := 0
const SNAG := 1
const SHRUB := 2
const BOULDER := 3
const ROCK := 4
const LOG := 5
const TUFT := 6
const SERAC := 7

## The coldest first; the last one stays loaded for the live checks
const MOUNTAINS: Array[String] = ["long_way_down", "storm_peak", "the_couloir", "north_face", "knife_edge"]

## Two colliders closer than this do not let the climber (0.6 m wide) through,
## and a chain of such colliders may not be longer than the fence (metres)
const PASSAGE := 1.1
const LONGEST_FENCE := 20.0

## What each quarter of the view (ahead, behind, left, right) is to hold between
## 5 and 45 m from the route, looked at every VIEW_STEP: things, trees or things
## with a collider, and things bigger than BIG (metres)
const VIEW_STEP := 10.0
const VIEW_FROM := 5.0
const VIEW_TO := 45.0
const VIEW_THINGS := 10
const VIEW_STANDING := 3
const BIG := 1.8
## A quarter is let off when less than this share of its ground is neither
## glacier nor ice, nor a wall too steep for anything to lie on, nor off the map
const OPEN_GROUND := 0.4

## Blocks from this size on (metres) stop the climber where they are seen. Bodies
## in the shape of their meshes are on a layer of their own
const BIG_BLOCK := 2.5
const LOOKS_LAYER := 1 << 9

## Where the highest trees stand (share of the height of the mountain)
const TREELINES := {"knife_edge": 0.93, "north_face": 0.75, "the_couloir": 0.68, "storm_peak": 0.58, "long_way_down": 0.5}

var _enums: Node
var _locator: Node
var _state_manager: Node
var _main: Node
var _scatter_script: GDScript
var _meshes: GDScript
var _picture_quality: GDScript
var _failures: Array[String] = []
var _checks := 0
## Trees per mountain (id -> conifers)
var _wooded: Dictionary = {}


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	if _enums == null or _locator == null or _state_manager == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	_scatter_script = load("res://src/systems/terrain/terrain_scatter.gd")
	_meshes = load("res://src/systems/terrain/scatter_meshes.gd")
	_picture_quality = load("res://src/systems/settings/picture_quality.gd")

	_check_meshes()

	_main = (load("res://src/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)
	for _i in range(4):
		await process_frame

	var terrain: Object = null
	for id in MOUNTAINS:
		_main._ensure_terrain_loaded(id)
		await process_frame
		terrain = _locator.get_service("TerrainService")
		_check_company(terrain, id)
		_check_view(terrain, id)
		_check_litter(terrain, id)
		_check_treeline(terrain, id)
		_check_clearances(terrain, id)
		_check_no_fences(terrain, id)
		_check_open_slopes(terrain, id)
		_check_ground(terrain, id)
		_check_seracs(terrain, id)
		_check_drawing(terrain, id)
		await _check_outlines(terrain, id)
	_expect(_wooded["long_way_down"] * 3 < _wooded["knife_edge"] and _wooded["storm_peak"] < _wooded["north_face"],
		"the colder the mountain, the fewer its trees (%s)" % str(_wooded))
	_check_colliders(terrain)
	_check_determinism(terrain)
	_check_override(terrain)
	_check_anchors(terrain)
	_check_queries(terrain)
	_check_map(terrain)
	_check_lowered_ground(terrain)
	await _check_collisions(terrain)
	_finish("")


# =============================================================================
# MESHES
# =============================================================================

func _check_meshes() -> void:
	for style in range(3):
		var tree: ArrayMesh = _meshes.build_conifer(11 + style, style, 0.6)
		var box: AABB = tree.get_aabb()
		_expect(tree.get_surface_count() == 1 and absf(box.size.y - 1.0) < 0.12 and box.position.y > -0.15,
			"conifer style %d is one unit tall, base at the ground (%.2f, %.2f)" % [style, box.size.y, box.position.y])
		_expect(box.size.x < 0.75 and box.size.z < 0.75, "conifer style %d is a slim tree (%.2f wide)" % [style, box.size.x])
	var boulder: ArrayMesh = _meshes.build_boulder(5, 1, 0.5)
	var rock_box: AABB = boulder.get_aabb()
	_expect(rock_box.size.x > 0.6 and rock_box.size.x < 1.3 and rock_box.size.y < rock_box.size.x,
		"a boulder is about a unit across and lower than wide (%.2f x %.2f)" % [rock_box.size.x, rock_box.size.y])
	_expect(rock_box.position.y < 0.0, "a boulder sits into the ground")
	var snag: ArrayMesh = _meshes.build_snag(3)
	_expect(absf(snag.get_aabb().size.y - 1.0) < 0.15, "a snag is one unit tall")
	var fit: Transform3D = _meshes.fit_to_unit(AABB(Vector3(-2, -1, -2), Vector3(4, 8, 4)))
	var top: Vector3 = fit * Vector3(0, 7, 0)
	var bottom: Vector3 = fit * Vector3(0, -1, 0)
	_expect(absf(top.y - 1.0) < 0.001 and absf(bottom.y) < 0.001, "an authored mesh of any size is fitted base-down, one unit tall")
	var lying: Transform3D = _meshes.fit_to_unit(AABB(Vector3(-5, -1, -1), Vector3(10, 2, 2)), true)
	_expect(lying.basis.x.is_equal_approx(Vector3(0.1, 0, 0)) and absf((lying * Vector3(0, -1, 0)).y) < 0.001, "or, when it is measured across, one unit long")


# =============================================================================
# ON EVERY MOUNTAIN
# =============================================================================

func _flat(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)


## At every tenth of the way there is something near, more a little further off,
## and in all there is a good deal of everything the climate allows
func _check_company(terrain: Object, id: String) -> void:
	var scatter: Object = terrain.scatter
	var corridor: PackedVector3Array = terrain.corridor
	var lonely := PackedStringArray()
	var fewest_near := 999
	var fewest_around := 999
	for tenth in range(11):
		var here := corridor[roundi(float(tenth) / 10.0 * float(corridor.size() - 1))]
		var near := 0
		var around := 0
		for obj in scatter.get_objects_near(here, 40.0):
			if obj.kind == TUFT or obj.kind == ROCK or obj.size < 0.7:
				continue
			around += 1
			if obj.distance_to(_flat(here)) <= 15.0:
				near += 1
		# The summit and base camp themselves are kept free
		if tenth == 0 or tenth == 10:
			near = maxi(near, 1)
		fewest_near = mini(fewest_near, near)
		fewest_around = mini(fewest_around, around)
		if near < 1 or around < 5:
			lonely.append("%d %%" % (tenth * 10))
	_expect(lonely.is_empty(), "%s: trees or boulders within 15 m (at least %d) and 40 m (at least %d) all the way down%s" % [
		id, fewest_near, fewest_around, "" if lonely.is_empty() else ", not at " + ", ".join(lonely)])

	var counts: Dictionary = scatter.count_by_kind()
	_wooded[id] = counts[CONIFER]
	_expect(counts[BOULDER] > 900 and counts[ROCK] > 1500, "%s: boulders and stones lie about (%d, %d)" % [id, counts[BOULDER], counts[ROCK]])
	_expect(counts[SHRUB] > 40 and counts[SNAG] > 15 and counts[CONIFER] > 200,
		"%s: there are trees, with krummholz and snags (%d, %d, %d)" % [id, counts[CONIFER], counts[SHRUB], counts[SNAG]])

	# Boulders on every part of the mountain, not only at its foot
	var bmin: Vector3 = terrain.terrain_bounds_min
	var span: float = terrain.terrain_bounds_max.y - bmin.y
	var by_height := PackedInt32Array([0, 0, 0, 0, 0])
	var landmarks := 0
	var houses := 0
	for obj in scatter.objects:
		if obj.kind == BOULDER:
			by_height[clampi(int((obj.position.y - bmin.y) / span * 5.0), 0, 4)] += 1
			if obj.size >= 3.0:
				landmarks += 1
			if obj.size >= 5.8:
				houses += 1
	var fewest := 9999
	for count in by_height:
		fewest = mini(fewest, count)
	_expect(fewest >= 60, "%s: boulders lie on every fifth of its height (%s)" % [id, str(by_height)])
	_expect(landmarks >= 45 and houses >= 4 and houses <= 12, "%s: some of them are as big as a hut (%d), a few as big as a house (%d)" % [id, landmarks, houses])


## What the climber has round them: at every VIEW_STEP of the route each quarter
## of the view holds enough, near enough, and most of it is not behind a rise
func _check_view(terrain: Object, id: String) -> void:
	var corridor: PackedVector3Array = terrain.corridor
	var walked := VIEW_STEP
	var asked := 0
	var let_off := 0
	var bare := 0
	var fewest := [999, 999, 999]
	var looks_empty := 0
	var bare_sides := 0
	for k in range(1, corridor.size() - 1):
		walked += _flat(corridor[k]).distance_to(_flat(corridor[k - 1]))
		if walked < VIEW_STEP:
			continue
		walked = 0.0
		var here := _flat(corridor[k])
		var down := (_flat(corridor[mini(k + 4, corridor.size() - 1)]) - _flat(corridor[maxi(k - 4, 0)])).normalized()
		var things := [0, 0, 0, 0]
		var standing := [0, 0, 0, 0]
		var big := [0, 0, 0, 0]
		var seen := [0, 0, 0, 0]
		var near := [0, 0, 0, 0]
		for obj in terrain.scatter.get_objects_near(corridor[k], VIEW_TO):
			var way := _flat(obj.position) - here
			if way.length() < VIEW_FROM:
				continue
			var quarter := _quarter_of(down, way)
			things[quarter] += 1
			if obj.collider_radius > 0.0 or obj.is_tree():
				standing[quarter] += 1
				if way.length() < 20.0:
					near[quarter] += 1
			if obj.size > BIG and obj.kind != LOG:
				big[quarter] += 1
			if _is_in_sight(terrain, corridor[k], obj):
				seen[quarter] += 1
		var open := _open_ground(terrain, here, down)
		for quarter in range(4):
			if open[quarter] < OPEN_GROUND:
				let_off += 1
				continue
			asked += 1
			fewest = [mini(fewest[0], things[quarter]), mini(fewest[1], standing[quarter]), mini(fewest[2], big[quarter])]
			if things[quarter] < VIEW_THINGS or standing[quarter] < VIEW_STANDING or big[quarter] < 1:
				bare += 1
				print("[test_scatter] %s: bare quarter %d at %s (%d things, %d standing, %d big, %.0f %% open ground)" % [
					id, quarter, str(corridor[k].round()), things[quarter], standing[quarter], big[quarter], open[quarter] * 100.0])
			if seen[quarter] < 6:
				looks_empty += 1
			if near[quarter] < 1:
				bare_sides += 1
	_expect(asked >= 150 and let_off * 6 < asked, "%s: the view is looked at in %d quarters, %d more are glacier or walls" % [id, asked, let_off])
	_expect(bare * 100 <= asked, "%s: each quarter of the view holds things (%d at least), trees or boulders (%d) and something big (%d); %d of %d do not" % [
		id, fewest[0], fewest[1], fewest[2], bare, asked])
	_expect(looks_empty * 20 <= asked, "%s: and the climber sees them, not a rise that hides them (%d of %d quarters show less than six)" % [id, looks_empty, asked])
	_expect(bare_sides * 10 <= asked, "%s: a tree or a boulder stands within 20 m on every side (not in %d of %d quarters)" % [id, bare_sides, asked])


## 0 ahead, 1 behind, 2 and 3 to either side of someone walking down
func _quarter_of(down: Vector2, way: Vector2) -> int:
	var ahead := down.dot(way)
	var aside := down.orthogonal().dot(way)
	if absf(ahead) >= absf(aside):
		return 0 if ahead > 0.0 else 1
	return 2 if aside > 0.0 else 3


## Share of each quarter's ground on which things can lie
func _open_ground(terrain: Object, here: Vector2, down: Vector2) -> Array[float]:
	var ice: int = _enums.SurfaceType["ICE"]
	var open: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var all: Array[float] = [0.0, 0.0, 0.0, 0.0]
	for ray in range(48):
		var way := Vector2.from_angle(TAU * (float(ray) + 0.5) / 48.0)
		var quarter := _quarter_of(down, way)
		for ring in range(7):
			# Further out a sample stands for more ground
			var away := 8.0 + 6.0 * float(ring)
			var p := here + way * away
			var cell: Object = terrain.get_cell_at(Vector3(p.x, 0.0, p.y))
			all[quarter] += away
			if cell != null and not cell.is_glacier and cell.surface_type != ice and cell.slope_angle <= _scatter_script.MAX_BOULDER_SLOPE:
				open[quarter] += away
	for quarter in range(4):
		open[quarter] /= all[quarter]
	return open


## Does the ground leave the line free from the camera over the climber's
## shoulder to the upper part of an object?
func _is_in_sight(terrain: Object, from: Vector3, obj: Object) -> bool:
	var eye := from + Vector3(0.0, 2.4, 0.0)
	var top: Vector3 = obj.position + Vector3(0.0, 0.7 * obj.size * terrain.scatter.rings.height_of(obj.kind, obj.variant), 0.0)
	var steps := maxi(int(_flat(top - eye).length() / 3.0), 1)
	for step in range(1, steps):
		var p := eye.lerp(top, float(step) / float(steps))
		if terrain.get_height_at(p) > p.y:
			return false
	return true


## Beside the line lie stones, tufts, shrubs and knee-high blocks, none of them
## with a collider: in loose groups with bare stretches between, not in a row,
## but on neither hand is the climber's own ground empty for long, as far as it
## holds a stone at all
func _check_litter(terrain: Object, id: String) -> void:
	var corridor: PackedVector3Array = terrain.corridor
	const STRETCH := 5.0
	const AT_THE_FEET := 5.0
	const LONGEST_GAP := 16.0
	var metres := 0.0
	var known := {}
	# How far each of them lies from the line, next to which point of it, and on
	# which hand
	var nearest := {}
	# Things on each hand of each stretch
	var stretches := {}
	for k in range(1, corridor.size()):
		var a := _flat(corridor[k - 1])
		var b := _flat(corridor[k])
		for hand in range(2):
			var key := Vector2i(int(metres / STRETCH), hand)
			if not stretches.has(key):
				stretches[key] = 0
		for obj in terrain.scatter.get_objects_near(corridor[k], 9.0):
			if obj.collider_radius > 0.0:
				continue
			var p := _flat(obj.position)
			var away := p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b))
			var hand := 0 if (b - a).cross(p - a) > 0.0 else 1
			if not nearest.has(obj) or away < nearest[obj][0]:
				nearest[obj] = [away, k, hand]
			if away <= 8.0 and not known.has(obj):
				known[obj] = true
				stretches[Vector2i(int(metres / STRETCH), hand)] += 1
		metres += a.distance_to(b)
	var at_the_feet := [{}, {}]
	for obj in nearest:
		if nearest[obj][0] <= AT_THE_FEET:
			at_the_feet[nearest[obj][2]][nearest[obj][1]] = true
	var longest := 0.0
	var bare := [0.0, 0.0]
	var gone := 0.0
	for k in range(1, corridor.size()):
		var onward := _flat(corridor[k]) - _flat(corridor[k - 1])
		gone += onward.length()
		# (The summit and base camp are kept free)
		if gone < 15.0 or gone > metres - 20.0:
			continue
		for hand in range(2):
			var aside := onward.orthogonal().normalized() * (-1.0 if hand == 0 else 1.0)
			if at_the_feet[hand].has(k):
				bare[hand] = 0.0
			elif _holds_a_stone(terrain, corridor[k], aside):
				bare[hand] += onward.length()
				longest = maxf(longest, bare[hand])
	var mean := float(known.size()) / float(stretches.size())
	var spread := 0.0
	var empty := 0
	for key in stretches:
		spread += pow(float(stretches[key]) - mean, 2.0)
		if stretches[key] == 0:
			empty += 1
	var unevenness := sqrt(spread / float(stretches.size())) / maxf(mean, 0.01)
	_expect(mean >= 5.5, "%s: stones, tufts and shrubs lie within 8 m of the line (%.1f on each hand every %.0f m)" % [id, mean, STRETCH])
	_expect(unevenness > 0.6 and empty * 30 >= stretches.size(), "%s: here a heap and there nothing, no row of cairns (unevenness %.2f, %d of %d stretches empty)" % [
		id, unevenness, empty, stretches.size()])
	_expect(longest <= LONGEST_GAP, "%s: and never long without something within %.0f m, on either hand (%.0f m at most)" % [id, AT_THE_FEET, longest])


## Is there ground beside a point of the line, within reach of the climber's feet,
## that stones lie on (no ice, no wall)?
func _holds_a_stone(terrain: Object, there: Vector3, aside: Vector2) -> bool:
	for metres: float in [2.6, 3.4, 4.2]:
		var p := there + Vector3(aside.x, 0.0, aside.y) * metres
		var cell: Object = terrain.get_chunk_at(p).get_cell_at_world(p)
		if not cell.is_glacier and cell.surface_type != _enums.SurfaceType["ICE"] and cell.slope_angle <= _scatter_script.MAX_ROCK_SLOPE:
			return true
	return false


## Forest, then single trees and krummholz, then dwarf shrubs, each a little
## higher than the last, and all as high as the climate allows
func _check_treeline(terrain: Object, id: String) -> void:
	var bmin: Vector3 = terrain.terrain_bounds_min
	var span: float = terrain.terrain_bounds_max.y - bmin.y
	var line: float = TREELINES[id]
	var highest_tree := 0.0
	var highest_shrub := 0.0
	var band := 0
	for obj in terrain.scatter.objects:
		var at: float = (obj.position.y - bmin.y) / span
		if obj.kind == SHRUB:
			highest_shrub = maxf(highest_shrub, at)
		elif obj.kind == CONIFER or obj.kind == SNAG:
			highest_tree = maxf(highest_tree, at)
			if at > line - 0.23 and at <= line - 0.13:
				band += 1
	_expect(absf(terrain.scatter.treeline_fraction - line) < 0.005 and highest_tree > line - 0.05 and highest_tree <= line + 0.01,
		"%s: the last trees stand at about %.0f %% of its height (highest %.0f %%)" % [id, line * 100.0, highest_tree * 100.0])
	_expect(highest_shrub > line + 0.02 and highest_shrub <= line + _scatter_script.SHRUB_BELT + 0.01,
		"%s: dwarf shrubs grow a little higher (%.0f %%)" % [id, highest_shrub * 100.0])
	var wooded := {"knife_edge": 300, "north_face": 300, "the_couloir": 300, "storm_peak": 300, "long_way_down": 80}
	_expect(band >= wooded[id], "%s: and forest reaches to %.0f %% (%d trees in the tenth below)" % [id, (line - 0.13) * 100.0, band])
	# Below that, trees per place looked at on gentle and on steep snow
	var places := [0, 0]
	var trees := [0, 0]
	for obj in terrain.scatter.objects:
		if obj.kind == CONIFER:
			var ground := _avalanche_ground(terrain, obj.position, bmin.y + span * (line - 0.13))
			if ground >= 0:
				trees[ground] += 1
	for z in range(4, 156):
		for x in range(4, 156):
			var ground := _avalanche_ground(terrain, bmin + Vector3(float(x) * 4.0, 0.0, float(z) * 4.0), bmin.y + span * (line - 0.13))
			if ground >= 0:
				places[ground] += 1
	var gentle := float(trees[0]) / float(maxi(places[0], 1))
	var steep := float(trees[1]) / float(maxi(places[1], 1))
	_expect(places[1] > 100 and steep < 0.4 * gentle, "%s: avalanches keep the steep snow clear of trees (%.2f on 16 m2, %.2f where it is gentle)" % [id, steep, gentle])


## Snow in the forest: 0 gentle, 1 steep enough for avalanches, -1 anything else
func _avalanche_ground(terrain: Object, at: Vector3, forest_edge: float) -> int:
	var cell: Object = terrain.get_chunk_at(at).get_cell_at_world(at)
	if cell.elevation > forest_edge or cell.surface_type > _enums.SurfaceType["SNOW_POWDER"] or cell.is_glacier or cell.distance_to_cliff < 5.0:
		return -1
	if cell.slope_angle < 24.0:
		return 0
	return 1 if cell.slope_angle > 31.0 and cell.slope_angle < 38.0 else -1


## Metres from an object's collider (or its middle, without one) to a point
func _edge_distance(obj: Object, p: Vector2) -> float:
	return obj.distance_to(p) - (obj.collider_radius if obj.collider_radius > 0.0 else 0.0)


func _check_clearances(terrain: Object, id: String) -> void:
	var scatter: Object = terrain.scatter
	var corridor: PackedVector3Array = terrain.corridor
	var needed: float = _scatter_script.CORRIDOR_CLEARANCE
	var solid := INF
	var small := INF
	# The line itself, between its points too
	for i in range(corridor.size() - 1):
		var a := _flat(corridor[i])
		var b := _flat(corridor[i + 1])
		for obj in scatter.get_objects_near(corridor[i], 9.0):
			var gap: float = _edge_distance(obj, Geometry2D.get_closest_point_to_segment(_flat(obj.position), a, b))
			if obj.kind == LOG:
				# It lies across: from any part of it to any part of the line
				var half: Vector2 = _flat(obj.basis.x) * obj.size * 0.5
				var ends := Geometry2D.get_closest_points_between_segments(_flat(obj.position) - half, _flat(obj.position) + half, a, b)
				gap = ends[0].distance_to(ends[1]) - obj.collider_radius
			if obj.collider_radius > 0.0:
				solid = minf(solid, gap)
			else:
				small = minf(small, gap)
	_expect(needed >= 3.0 and solid >= needed - 0.05, "%s: no collider within %.1f m of the route's line (nearest %.2f m)" % [id, needed, solid])
	_expect(small >= _scatter_script.SMALL_CLEARANCE and small < 3.0,
		"%s: small things come close to the line but not onto it (nearest %.2f m)" % [id, small])

	var summit := _flat(terrain.start_position)
	var base := _flat(terrain.goal_position)
	var intruders := 0
	for obj in scatter.get_objects_near(terrain.start_position, 20.0):
		var keep: float = _scatter_script.SUMMIT_CLEARANCE if obj.collider_radius > 0.0 else _scatter_script.SUMMIT_SMALL_CLEARANCE
		if _edge_distance(obj, summit) < keep - 0.01:
			intruders += 1
	for obj in scatter.get_objects_near(terrain.goal_position, 30.0):
		var keep: float = _scatter_script.BASE_CAMP_CLEARANCE if obj.collider_radius > 0.0 else _scatter_script.BASE_CAMP_SMALL_CLEARANCE
		if _edge_distance(obj, base) < keep - 0.01:
			intruders += 1
	_expect(intruders == 0, "%s: the summit plateau and base camp are kept free (%d intruders)" % [id, intruders])


## Join all colliders too close together to pass between: no such chain may be
## as long as a fence. And trees never stand that close to anything
func _check_no_fences(terrain: Object, id: String) -> void:
	var solid: Array = []
	var grid := {}
	for obj in terrain.scatter.objects:
		if obj.collider_radius <= 0.0:
			continue
		var key := Vector2i((_flat(obj.position) / 8.0).floor())
		if not grid.has(key):
			grid[key] = PackedInt32Array()
		grid[key].append(solid.size())
		solid.append(obj)
	var chain := PackedInt32Array()
	chain.resize(solid.size())
	for i in range(solid.size()):
		chain[i] = i
	var tight := 0
	for key in grid:
		for dz in range(0, 2):
			for dx in range(-1, 2):
				if dz == 0 and dx < 0:
					continue
				var beside: PackedInt32Array = grid.get(key + Vector2i(dx, dz), PackedInt32Array())
				for i in grid[key]:
					var a: Object = solid[i]
					for j in beside:
						if j == i:
							continue
						var b: Object = solid[j]
						var gap: float = minf(a.distance_to(_flat(b.position)), b.distance_to(_flat(a.position))) - a.collider_radius - b.collider_radius
						# The splinters of a block may touch, trees may not
						if gap < PASSAGE and (a.kind <= SNAG or b.kind <= SNAG) and a.kind != LOG and b.kind != LOG:
							tight += 1
						if gap < PASSAGE:
							var ra: int = i
							while chain[ra] != ra:
								ra = chain[ra]
							var rb: int = j
							while chain[rb] != rb:
								rb = chain[rb]
							chain[ra] = rb
	var extent := {}
	for i in range(solid.size()):
		var r: int = i
		while chain[r] != r:
			r = chain[r]
		var p := _flat(solid[i].position)
		var reach: float = solid[i].size * 0.5 if solid[i].kind == LOG else solid[i].collider_radius
		var box := Rect2(p - Vector2.ONE * reach, Vector2.ONE * reach * 2.0)
		extent[r] = (extent[r] as Rect2).merge(box) if extent.has(r) else box
	var longest := 0.0
	for r in extent:
		longest = maxf(longest, (extent[r] as Rect2).size.length())
	_expect(tight == 0, "%s: one can pass on either side of every tree (%d too close to something)" % [id, tight])
	_expect(longest <= LONGEST_FENCE, "%s: one can walk between %d colliders everywhere (longest chain %.1f m)" % [id, solid.size(), longest])


## Slides and ski runs: above the forest one gets 40 m down the fall line of steep
## snow (or to its end) from most places without meeting a collider, and the
## forest too has its open lanes
func _check_open_slopes(terrain: Object, id: String) -> void:
	var bmin: Vector3 = terrain.terrain_bounds_min
	var forest_edge: float = bmin.y + (terrain.terrain_bounds_max.y - bmin.y) * (terrain.scatter.treeline_fraction - _scatter_script.FOREST_EDGE_DROP)
	# The widest collider there is
	var widest := 0.0
	for obj in terrain.scatter.objects:
		if obj.kind != LOG:
			widest = maxf(widest, obj.collider_radius)
	var runs := [0, 0]
	var clear := [0, 0]
	for gz in range(4, 60):
		for gx in range(4, 60):
			var p := Vector3(bmin.x + float(gx) * 10.0, 0.0, bmin.z + float(gz) * 10.0)
			var cell: Object = terrain.get_cell_at(p)
			if cell == null or cell.slope_angle < 28.0 or cell.slope_angle > 38.0 or cell.is_glacier or cell.surface_type > _enums.SurfaceType["SNOW_POWDER"]:
				continue
			# The forest's edge is ragged: a stand that climbs higher is forest too
			var zone := 1 if cell.elevation > forest_edge and terrain.scatter.count_trees_near(p, 15.0, 2.0) < 6 else 0
			runs[zone] += 1
			var open := true
			for step in range(8):
				# Where the snow ends the slide is over anyway
				var here: Object = terrain.get_cell_at(p)
				if here == null or here.surface_type > _enums.SurfaceType["SNOW_POWDER"]:
					break
				for obj in terrain.scatter.get_objects_near(p, maxf(widest + 1.0, 5.0)):
					if obj.collider_radius > 0.0 and _edge_distance(obj, _flat(p)) < 1.0:
						open = false
						break
				if not open:
					break
				p += here.slope_direction.normalized() * 5.0
			if open:
				clear[zone] += 1
	var above := float(clear[1]) / float(maxi(runs[1], 1))
	var below := float(clear[0]) / float(maxi(runs[0], 1))
	_expect(above >= 0.65 and runs[1] >= 40, "%s: steep snow above the forest stays open for a slide (%.0f %% of %d runs of 40 m)" % [id, above * 100.0, runs[1]])
	_expect(below >= 0.45, "%s: and there are lanes through the forest (%.0f %% of %d)" % [id, below * 100.0, runs[0]])


## Everything rests on the ground, on ground that suits it
func _check_ground(terrain: Object, id: String) -> void:
	var bmin: Vector3 = terrain.terrain_bounds_min
	var span: float = terrain.terrain_bounds_max.y - bmin.y
	var ice: int = _enums.SurfaceType["ICE"]
	var floating := 0
	var buried := 0
	var worst := 0.0
	var misplaced := 0
	var above_treeline := 0
	for obj in terrain.scatter.objects:
		# The bottom of a trunk, the outline of a stone, both ends of a log
		var around: float = 0.35 * obj.size
		match obj.kind:
			CONIFER, SNAG:
				around = 0.03 * obj.size
			SHRUB:
				around = 0.3 * obj.size
			LOG:
				around = 0.48 * obj.size
		var air := -INF
		var corners: Array[Vector3] = [obj.basis.x * around, -obj.basis.x * around]
		if obj.kind != LOG:
			corners.append_array([obj.basis.z * around, -obj.basis.z * around])
		for corner in corners:
			var foot: Vector3 = obj.position + corner
			air = maxf(air, foot.y - terrain.get_height_at(foot))
		if air > 0.05 + (0.04 * obj.size if obj.kind != LOG else 0.3):
			floating += 1
			if floating <= 3:
				print("[test_scatter] floating: kind %d size %.2f, %.2f m of air at %s (slope %.0f)" % [
					obj.kind, obj.size, air, str(obj.position), terrain.get_cell_at(obj.position).slope_angle])
		worst = maxf(worst, air)
		var tall: float = obj.collider_radius * 2.0 if obj.kind == LOG else obj.size * terrain.scatter.rings.height_of(obj.kind, obj.variant)
		if obj.position.y + tall < terrain.get_height_at(obj.position) + 0.1 * tall:
			buried += 1
		# Asked of the chunk: the service answers with the last cell for any point
		# within half a metre of the last one, and stones lie closer than that
		var cell: Object = terrain.get_chunk_at(obj.position).get_cell_at_world(obj.position)
		var steepest := 0.0
		match obj.kind:
			CONIFER, SNAG, SHRUB, LOG:
				steepest = _scatter_script.MAX_TREE_SLOPE
				var line: float = terrain.scatter.treeline_fraction + (_scatter_script.SHRUB_BELT if obj.kind == SHRUB else 0.0)
				if (obj.position.y - bmin.y) / span > line + 0.01:
					above_treeline += 1
			SERAC:
				steepest = _scatter_script.MAX_SERAC_SLOPE
			ROCK:
				steepest = _scatter_script.MAX_ROCK_SLOPE
			_:
				steepest = _scatter_script.MAX_BOULDER_SLOPE
		if cell.slope_angle > steepest + 0.01 or cell.requires_rope and obj.kind != ROCK or cell.is_glacier != (obj.kind == SERAC) or obj.kind != SERAC and cell.surface_type == ice:
			misplaced += 1
			if misplaced <= 3:
				print("[test_scatter] misplaced: kind %d slope %.1f surface %d glacier %s at %s" % [obj.kind, cell.slope_angle, cell.surface_type, str(cell.is_glacier), str(obj.position)])
	_expect(floating == 0, "%s: nothing floats (%d of %d; most air under an edge %.2f m)" % [id, floating, terrain.scatter.objects.size(), worst])
	_expect(buried == 0, "%s: everything sticks out of the ground (%d buried)" % [id, buried])
	_expect(misplaced == 0, "%s: nothing on ground too steep for it, on ice, or on the glacier but its séracs (%d)" % [id, misplaced])
	_expect(above_treeline == 0, "%s: no tree above the treeline at %.0f %% (%d)" % [id, terrain.scatter.treeline_fraction * 100.0, above_treeline])


func _check_seracs(terrain: Object, id: String) -> void:
	var needed: float = _scatter_script.SERAC_CREVASSE_CLEARANCE
	var glacier: Object = terrain.glacier
	var seracs: Array = terrain.scatter.objects.filter(func(obj: Object) -> bool: return obj.kind == SERAC)
	if not seracs.is_empty() and id == "north_face":
		_check_serac_rules(terrain, seracs[0])
	if glacier == null:
		_expect(seracs.is_empty(), "%s: no glacier, no séracs" % id)
		return
	var nearest := INF
	var tightest := INF
	for obj in seracs:
		var p := _flat(obj.position)
		for crevasse in glacier.crevasses:
			nearest = minf(nearest, crevasse.distance_to(p) - crevasse.width * 0.5 - obj.collider_radius)
		for other in seracs:
			if other != obj:
				tightest = minf(tightest, p.distance_to(_flat(other.position)) - obj.collider_radius - other.collider_radius)
	_expect(seracs.size() >= 12, "%s: séracs stand in the icefalls (%d)" % [id, seracs.size()])
	_expect(nearest >= needed, "%s: none within %.0f m of a crevasse or snow bridge (nearest %.1f m)" % [id, needed, nearest])
	_expect(tightest >= _scatter_script.SERAC_GAP - 0.05, "%s: the icefall can be threaded (tightest gap %.1f m)" % [id, tightest])


## Wherever the camera is, near plus far is everything, once; and the full
## meshes are the ones round the camera
func _check_drawing(terrain: Object, id: String) -> void:
	var scatter: Object = terrain.scatter
	var rings: Object = scatter.rings
	var corridor: PackedVector3Array = terrain.corridor
	var shadow: int = rings.Look["SHADOW"]
	var in_sets := 0
	for draw_set in rings.draw_sets:
		in_sets += draw_set.tiles.size()
	_expect(in_sets == scatter.objects.size(), "%s: every object is in a mesh's set (%d)" % [id, in_sets])
	var nodes: int = rings.get_child_count()
	_expect(nodes <= 72 and scatter.get_child_count() == 3, "%s: few nodes draw it all (%d)" % [id, nodes])

	var wrong := 0
	var most_drawn := 0
	for along in [0.0, 0.33, 0.66, 1.0]:
		var eye := corridor[roundi(along * float(corridor.size() - 1))] + Vector3(0.0, 3.0, 0.0)
		rings.focus_on(eye)
		var drawn := 0
		for draw_set in rings.draw_sets:
			var times := PackedByteArray()
			times.resize(draw_set.tiles.size())
			times.fill(0)
			for ring in draw_set.rings:
				var count := 0
				for c in range(0, ring.cuts.size(), 2):
					for n in range(ring.cuts[c], ring.cuts[c + 1]):
						count += 1
						if ring.look != shadow:
							times[n] += 1
						var at := Vector2(ring.transforms[n * 12 + 3], ring.transforms[n * 12 + 11])
						var away := at.distance_to(_flat(eye))
						# A tile is drawn as a whole: its corners are 6 m from its middle
						if away < ring.inner - 6.0 or away > ring.outer + 6.0:
							wrong += 1
				if count != ring.instance.multimesh.instance_count or ring.instance.visible != (count > 0):
					wrong += 1
				if count > 0:
					drawn += 1 if ring.instance.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON else 2
			var last: Object = draw_set.rings[draw_set.rings.size() - 1]
			var out_to: float = INF
			for ring in draw_set.rings:
				if ring.look != shadow:
					out_to = ring.outer
			for n in range(times.size()):
				var at := Vector2(last.transforms[n * 12 + 3], last.transforms[n * 12 + 11])
				var visible_to: float = minf(out_to, rings._reach["small_boulders"]) if draw_set.tiles[n] >= rings.SMALL_TILES else out_to
				if times[n] > 1 or times[n] == 0 and at.distance_to(_flat(eye)) < visible_to - 6.0:
					wrong += 1
		most_drawn = maxi(most_drawn, drawn)
	_expect(wrong == 0, "%s: near and far rings together draw every object once out to where it can be seen, from any place (%d wrong)" % [id, wrong])
	# (Everything else in a frame takes about as many again)
	_expect(most_drawn <= 100, "%s: that is at most %d draw calls, shadows included" % [id, most_drawn])


## Rock and ice stop the climber where they are seen to: walking up to a big block
## from every side, one meets its collider where one would meet its mesh
func _check_outlines(terrain: Object, id: String) -> void:
	var scatter: Object = terrain.scatter
	var looks := {}
	for obj in scatter.objects:
		if obj.kind != BOULDER and obj.kind != SERAC or obj.size < BIG_BLOCK:
			continue
		var shape := ConcavePolygonShape3D.new()
		var mesh: Mesh = scatter.rings._mesh_for(obj.kind, obj.variant, scatter.rings.Look.NEAR)["mesh"]
		shape.set_faces(Transform3D(obj.basis * obj.size, Vector3.ZERO) * mesh.get_faces())
		var look := StaticBody3D.new()
		look.collision_layer = LOOKS_LAYER
		look.collision_mask = 0
		look.position = obj.position
		look.shape_owner_add_shape(look.create_shape_owner(look), shape)
		root.add_child(look)
		looks[obj] = look
	await physics_frame
	await physics_frame
	var approaches := 0
	var wrong := 0
	var worst := 0.0
	for obj in looks:
		for n in range(12):
			var way := Vector3.RIGHT.rotated(Vector3.UP, TAU * float(n) / 12.0)
			var apart := absf(_stopped_at(terrain, obj, way, null) - _stopped_at(terrain, obj, way, looks[obj]))
			approaches += 1
			worst = maxf(worst, apart)
			if apart > 0.5:
				wrong += 1
	for obj in looks:
		looks[obj].queue_free()
	# (into the crack of a split one the climber fits a little further or less far)
	_expect(looks.size() >= 50 and wrong * 200 <= approaches, "%s: %d big blocks stop the climber where their rock is seen (not in %d of %d approaches, %.1f m apart at most)" % [
		id, looks.size(), wrong, approaches, worst])


## How far from the middle of an object (metres) a climber who walks up to it over
## the ground from one side is stopped: by its collider, or by the body look
func _stopped_at(terrain: Object, obj: Object, way: Vector3, look: StaticBody3D) -> float:
	var climber := CapsuleShape3D.new()
	climber.radius = 0.3
	climber.height = 1.8
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = climber
	query.collision_mask = LOOKS_LAYER if look != null else int(_scatter_script.OBSTACLE_LAYER)
	var space := root.get_world_3d().direct_space_state
	var out: float = obj.size * 1.1 + 1.0
	while out > 0.0:
		var feet: Vector3 = obj.position + way * out
		query.transform.origin = Vector3(feet.x, terrain.get_height_at(feet) + 1.0, feet.z)
		for hit in space.intersect_shape(query, 64):
			var body: StaticBody3D = hit["collider"]
			if body == look or look == null and body.shape_owner_get_owner(body.shape_find_owner(hit["shape"])) == obj:
				return out
		out -= 0.1
	return 0.0


# =============================================================================
# ON ONE MOUNTAIN
# =============================================================================

func _check_colliders(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var with_collider := 0
	var soft := 0
	for obj in scatter.objects:
		if obj.collider_radius > 0.0:
			with_collider += 1
		elif obj.kind == CONIFER or obj.kind == SNAG or obj.kind == LOG or obj.kind == SERAC or obj.kind == BOULDER and obj.size >= _scatter_script.MIN_COLLIDER_BOULDER:
			soft += 1
	var body: StaticBody3D = scatter.find_child("ScatterColliders", false, false)
	var blocks: StaticBody3D = scatter.find_child("ScatterBlocks", false, false)
	_expect(body.collision_layer == _scatter_script.OBSTACLE_LAYER and blocks.collision_layer == _scatter_script.OBSTACLE_LAYER | 1
		and body.is_in_group("scatter_obstacle") and blocks.is_in_group("scatter_obstacle"),
		"colliders are on the obstacle layer, those of the blocks on the terrain's too")
	_expect(soft == 0 and scatter.get_collider_count() == with_collider
		and body.get_shape_owners().size() + blocks.get_shape_owners().size() == with_collider,
		"trunks, logs and big boulders have colliders (%d)" % with_collider)
	var astray := 0
	var mixed_up := 0
	for owned_by: StaticBody3D in [body, blocks]:
		for id in owned_by.get_shape_owners():
			var obj: Object = owned_by.shape_owner_get_owner(id)
			var middle: Vector3 = owned_by.shape_owner_get_transform(id).origin
			if obj == null or middle.distance_to(obj.position) > obj.collider_height * 0.5 + 0.01:
				astray += 1
			elif (owned_by == blocks) != ((obj.kind == BOULDER or obj.kind == SERAC) and obj.collider_height >= _scatter_script.SIGHT_BLOCK_HEIGHT):
				mixed_up += 1
	_expect(astray == 0, "each stands where its object does and knows it (%d astray)" % astray)
	_expect(mixed_up == 0 and blocks.get_shape_owners().size() > 50,
		"no tree, log or low boulder is among the blocks that hide the climber (%d of %d)" % [mixed_up, blocks.get_shape_owners().size()])
	var player_scene: PackedScene = load("res://src/entities/player/player.tscn")
	var probe: CharacterBody3D = player_scene.instantiate()
	_expect(probe.collision_mask & _scatter_script.OBSTACLE_LAYER != 0 and probe.collision_mask & 1 != 0,
		"the climber collides with terrain and obstacles (mask %d)" % probe.collision_mask)
	probe.free()


## One number for everything placed, to the centimetre: two engines on the same
## mountain print the same one
func _digest(scatter: Object) -> int:
	var all := PackedFloat32Array()
	for obj in scatter.objects:
		all.append_array([obj.kind, obj.variant, obj.size, obj.position.x, snappedf(obj.position.y, 0.01), obj.position.z, obj.basis.x.x, obj.collider_radius])
	return hash(all.to_byte_array())


func _check_determinism(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var before := _digest(scatter)
	scatter.rebuild(terrain)
	_expect(_digest(scatter) == before, "the same mountain grows the same objects (%d)" % before)
	# Mountains loaded from survey data may have no normal route
	var corridor: PackedVector3Array = terrain.corridor
	terrain.corridor = PackedVector3Array()
	scatter.rebuild(terrain)
	var without: int = scatter.objects.size() if scatter.built_serial == terrain.load_serial else 0
	terrain.corridor = corridor
	scatter.rebuild(terrain)
	_expect(without > 5000 and _digest(scatter) == before, "a mountain without a normal route is wooded and strewn as well (%d objects)" % without)


func _check_override(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var directory := "user://scatter_override_test"
	DirAccess.make_dir_recursive_absolute(directory)
	var box := BoxMesh.new()
	box.size = Vector3(2.0, 4.0, 2.0)
	ResourceSaver.save(box, directory + "/boulder.tres")
	var saved_directory: String = scatter.override_directory
	var before := _digest(scatter)
	scatter.override_directory = directory
	scatter.rebuild(terrain)
	var swapped := true
	var meshes: Node = scatter.find_child("ScatterMeshes", false, false)
	for child in meshes.get_children():
		var instance := child as MultiMeshInstance3D
		if not instance.name.begins_with("boulder"):
			continue
		if not (instance.multimesh.mesh is BoxMesh):
			swapped = false
	_expect(swapped, "a mesh in the override folder replaces every boulder variant, near and far")
	_expect(_digest(scatter) == before, "and lies where the boulder lay")
	ResourceSaver.save(PrismMesh.new(), directory + "/boulder_far.tres")
	scatter.rebuild(terrain)
	var by_distance := true
	for child in scatter.find_child("ScatterMeshes", false, false).get_children():
		var instance := child as MultiMeshInstance3D
		if instance.name.begins_with("boulder"):
			by_distance = by_distance and (instance.multimesh.mesh is PrismMesh) == instance.name.ends_with("_far")
	_expect(by_distance, "an authored far mesh is drawn far off only")
	DirAccess.remove_absolute(directory + "/boulder.tres")
	DirAccess.remove_absolute(directory + "/boulder_far.tres")
	# A tree authored for the distance only, in centimetres, and its shadow
	box.size = Vector3(200.0, 700.0, 200.0)
	ResourceSaver.save(box, directory + "/conifer_far.tres")
	scatter.rebuild(terrain)
	var oversized := _wrongly_sized(scatter, CONIFER)
	DirAccess.remove_absolute(directory + "/conifer_far.tres")
	_expect(oversized.is_empty(), "a tree with an authored far mesh is as tall near by, far off and in its shadow (%d are not: %s)" % [oversized.size(), ", ".join(oversized)])
	# Longer than high and higher than wide, so that no two sides can be mistaken
	box.size = Vector3(60.0, 20.0, 10.0)
	for kind: int in _scatter_script.KIND_NAMES:
		ResourceSaver.save(box, "%s/%s.tres" % [directory, _scatter_script.KIND_NAMES[kind]])
	scatter.rebuild(terrain)
	var misfits := PackedStringArray()
	for kind: int in _scatter_script.KIND_NAMES:
		misfits.append_array(_wrongly_sized(scatter, kind))
		DirAccess.remove_absolute("%s/%s.tres" % [directory, _scatter_script.KIND_NAMES[kind]])
	_expect(misfits.is_empty(), "authored meshes of any kind are as tall, as wide or as long as what they stand for (%d are not: %s)" % [misfits.size(), ", ".join(misfits)])
	scatter.override_directory = saved_directory
	scatter.rebuild(terrain)


## Rings that draw a kind at another size than its objects have: height for what
## stands upright, the longer side for what is measured across
func _wrongly_sized(scatter: Object, kind: int) -> PackedStringArray:
	var wrong := PackedStringArray()
	for draw_set in scatter.rings.draw_sets:
		if draw_set.kind != kind:
			continue
		var obj: Object = scatter.objects[draw_set.members[0]]
		for ring in draw_set.rings:
			# The first one it places: a matrix row by row
			var mesh: AABB = ring.instance.multimesh.mesh.get_aabb()
			var sides := Vector3.ZERO
			for side in range(3):
				sides[side] = Vector3(ring.transforms[side], ring.transforms[side + 4], ring.transforms[side + 8]).length() * mesh.size[side]
			var times: float = (maxf(sides.x, sides.z) if kind in [BOULDER, ROCK, LOG, TUFT] else sides.y) / obj.size
			if times < 0.9 or times > 1.05:
				wrong.append("%s %.1f times" % [ring.instance.name, times])
	return wrong


# =============================================================================
# ANCHORS, QUERIES AND MAP
# =============================================================================

func _check_anchors(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var detector: Node = (load("res://src/systems/rope/anchor_detector.gd") as GDScript).new()
	detector.terrain_service = terrain
	var tree = null
	for obj in scatter.objects:
		if obj.kind == CONIFER and obj.size > 7.0:
			var cell: Object = terrain.get_cell_at(obj.position)
			if cell != null and cell.surface_type != _enums.SurfaceType["ICE"]:
				tree = obj
				break
	_expect(tree != null, "there is a big tree to sling")
	if tree != null:
		var stand: Vector3 = tree.position + Vector3(1.5, 0.0, 0.0)
		var anchor: Object = detector.find_anchor(stand, false)
		var tree_type: int = (load("res://src/systems/rope/anchor_point.gd") as GDScript).AnchorType["TREE"]
		_expect(anchor != null and anchor.anchor_type == tree_type, "a sound tree within reach is the anchor of choice")
	var slung := 0
	var wrong := 0
	for obj in scatter.objects:
		if obj.kind != BOULDER and obj.kind != LOG and obj.kind != SHRUB:
			continue
		var takes_sling: bool = obj.kind == BOULDER and obj.size >= 1.2 and obj.size <= detector.MAX_SLING_BOULDER
		if slung >= 40 and takes_sling:
			continue
		var found := false
		for anchor in detector.scatter_anchors(obj.position, 0.05):
			found = found or _flat(anchor.position).distance_to(_flat(obj.position)) < 0.05
		if found != takes_sling:
			wrong += 1
		if found:
			slung += 1
	_expect(slung > 0 and wrong == 0, "a big boulder takes a sling, a log, a shrub, a stone and a block as big as a hut do not (%d wrong)" % wrong)
	detector.free()


## Called on the mountains that have a glacier (see _check_seracs)
func _check_serac_rules(terrain: Object, serac: Object) -> void:
	var detector: Node = (load("res://src/systems/rope/anchor_detector.gd") as GDScript).new()
	detector.terrain_service = terrain
	var held := false
	for anchor in detector.scatter_anchors(serac.position, 0.5):
		held = held or _flat(anchor.position).distance_to(_flat(serac.position)) < 0.05
	_expect(not held, "a sérac is no anchor")
	detector.free()


## What the other systems ask, and the words they use
func _check_queries(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var tree = null
	for obj in scatter.objects:
		if obj.kind == CONIFER and obj.size > 8.0:
			tree = obj
			break
	var branches: Vector3 = tree.position + Vector3(tree.footprint * 0.7, tree.size * 0.1, 0.0)
	_expect(scatter.is_in_branches(branches, 0.0) and not scatter.is_in_branches(tree.position + Vector3(0.0, tree.size + 8.0, 0.0), 0.75),
		"a tree hides what is in its branches, not what is above it")
	var by_hand := 0
	for obj in scatter.get_objects_near(tree.position, 5.0):
		if obj.is_tree() and obj.size >= 2.0:
			by_hand += 1
	_expect(by_hand >= 1 and scatter.count_trees_near(tree.position, 5.0, 2.0) == by_hand, "trees are counted by size (%d)" % by_hand)
	var wrong := 0
	for obj in scatter.objects.slice(0, 200):
		if not (obj in scatter.get_objects_near(obj.position, 0.5)):
			wrong += 1
	_expect(wrong == 0, "every object is found where it stands")
	for obj in scatter.objects:
		if obj.kind == LOG:
			var end: Vector2 = _flat(obj.position + obj.basis.x * obj.size * 0.5)
			var beyond: Vector2 = _flat(obj.position + obj.basis.x * (obj.size * 0.5 + 2.0))
			_expect(obj.distance_to(end) < 0.05 and absf(obj.distance_to(beyond) - end.distance_to(beyond)) < 0.05, "the way to a log is the way to the nearest part of it")
			break
	_expect(_scatter_script.noun_for("serac") == "block of ice" and _scatter_script.noun_for("log") == "log"
		and _scatter_script.noun_for("snag") == "tree" and _scatter_script.noun_for("boulder") == "boulder",
		"each kind has its word for the climber")
	var sounds: GDScript = load("res://src/systems/audio/player_audio_manager.gd")
	_expect(sounds.obstacle_sound_for("conifer") == "impact_tree" and sounds.obstacle_sound_for("serac") == "impact_ice"
		and sounds.obstacle_sound_for("boulder") == "impact_rock", "and its sound")


func _check_map(terrain: Object) -> void:
	var generator: Object = (load("res://src/systems/terrain/topo_map_generator.gd") as GDScript).new()
	var map: Object = generator.get_terrain_map(terrain)
	var counts: Dictionary = terrain.scatter.count_by_kind()
	_expect(map.tree_points.size() == counts[CONIFER] + counts[SNAG], "the map prints the woodland (%d trees)" % map.tree_points.size())
	_expect(map.boulder_points.size() > 0, "the map stipples the big boulders (%d)" % map.boulder_points.size())
	_expect(map.landmark_points.size() >= 20 and map.landmark_points.size() * 2 < map.boulder_points.size(),
		"and gives the landmark blocks among them a bigger dot (%d)" % map.landmark_points.size())
	var image: Image = generator.get_terrain_image(terrain, Vector2i(640, 640))
	var tree_point: Vector2 = map.tree_points[0]
	var px := Vector2i(int((tree_point.x - map.bounds_min.x) / (map.bounds_max.x - map.bounds_min.x) * 640.0),
		int((tree_point.y - map.bounds_min.y) / (map.bounds_max.y - map.bounds_min.y) * 640.0))
	var colour := image.get_pixelv(px.clamp(Vector2i.ZERO, Vector2i(639, 639)))
	_expect(colour.g > colour.r and colour.g > colour.b, "woodland is printed green (%s)" % str(colour))


## An avalanche takes the snow away under what stands on it: everything comes
## down with the ground, with its collider and as it is drawn, and debris on top
## lifts nothing. What stands elsewhere stays, and a mountain put back as it was
## left has everything where it was
func _check_lowered_ground(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	# Where most stands on open slope
	var middle := Vector3.ZERO
	var most := 0
	for k in range(20, terrain.corridor.size() - 30, 10):
		var crowd: int = scatter.get_objects_near(terrain.corridor[k], 9.0).size()
		if crowd > most:
			most = crowd
			middle = terrain.corridor[k]
	var before := PackedFloat32Array()
	for obj in scatter.objects:
		before.append(obj.position.y)
	# A slab with a sharp edge, thicker on one side
	var slab := func(p: Vector2) -> float: return -0.8 - 0.04 * (p.x - middle.x)
	terrain.edit_heights(_flat(middle), 12.0, slab)
	var hanging := 0
	var worst := 0.0
	var moved := 0
	for index in range(scatter.objects.size()):
		var obj: Object = scatter.objects[index]
		if obj.position.y < before[index] - 0.02:
			moved += 1
		if _flat(obj.position).distance_to(_flat(middle)) > 14.0 + obj.footprint:
			if obj.position.y != before[index]:
				hanging += 1
		else:
			var air: float = obj.position.y - terrain.get_height_at(obj.position)
			worst = maxf(worst, air)
			if air > 0.05:
				hanging += 1
	_expect(most >= 15 and moved >= most and hanging == 0, "where the ground goes down what stands on it comes down too, and nothing else (%d things, %d wrong, %.2f m of air)" % [
		moved, hanging, worst])
	_expect(_astray_from_objects(scatter) == 0, "with their colliders, and drawn there (%d astray)" % _astray_from_objects(scatter))
	var lowered := _digest(scatter)
	var left_as: Dictionary = terrain.get_changes()
	terrain.edit_heights(_flat(middle), 10.0, func(_p: Vector2) -> float: return 2.0)
	var risen := 0
	for index in range(scatter.objects.size()):
		if scatter.objects[index].position.y > before[index] + 0.001:
			risen += 1
	_expect(risen == 0, "debris buries things and lifts none (%d risen)" % risen)
	_check_lowering_in_view(scatter, middle)
	terrain.load_terrain(terrain.current_mountain)
	var fresh := true
	for index in range(scatter.objects.size()):
		fresh = fresh and scatter.objects[index].position.y == before[index]
	terrain.restore_changes(left_as)
	_expect(fresh and _digest(scatter) == lowered and _astray_from_objects(scatter) == 0, "a fresh mountain is whole, and one put back as it was left has everything where it was")
	terrain.load_terrain(terrain.current_mountain)


## A big slab comes down square by square, one a frame, while the camera moves on
func _check_lowering_in_view(scatter: Object, middle: Vector3) -> void:
	var rings: Object = scatter.rings
	var moved := {}
	for obj in scatter.get_objects_near(middle, 9.0):
		moved[scatter.objects.find(obj)] = 0.0
	# To a place from which nothing near is in reach any more
	rings.focus_on(middle + Vector3.UP * 3.0)
	rings.lower(moved)
	rings.focus_on(middle + Vector3.UP * 180.0)
	_expect(_astray_from_objects(scatter) == 0, "from high above nothing is left of the rings round the last place")
	var camera := Camera3D.new()
	root.add_child(camera)
	var last := root.get_camera_3d()
	camera.make_current()
	camera.global_position = middle + Vector3.UP * 3.0
	rings.focus_on(camera.global_position)
	var behind := 0.0
	for _f in range(40):
		camera.global_position.x += 0.4
		rings.lower(moved)
		rings._process(0.0)
		behind = maxf(behind, camera.global_position.distance_to(rings._focus))
	_expect(behind < 2.0 * rings.RING_FOLLOW, "the rings follow the camera while the ground comes down (%.1f m behind)" % behind)
	if last != null:
		last.make_current()
	camera.queue_free()


## Colliders and drawn instances that are not at the height of their object
func _astray_from_objects(scatter: Object) -> int:
	# (What has come down is drawn there within the next few frames)
	for _f in range(scatter.rings.RING_FRAMES):
		scatter.rings._process(0.0)
	var astray := 0
	for body in [scatter.find_child("ScatterColliders", false, false), scatter.find_child("ScatterBlocks", false, false)]:
		for id in body.get_shape_owners():
			var obj: Object = body.shape_owner_get_owner(id)
			# Those in the shape of a mesh stand where it does, the others round their middle
			var middle: float = 0.0 if obj.is_shaped() else obj.collider_height * 0.5
			if absf(body.shape_owner_get_transform(id).origin.y - obj.position.y - middle) > 0.005:
				astray += 1
	for draw_set in scatter.rings.draw_sets:
		for ring in draw_set.rings:
			for n in range(draw_set.members.size()):
				if absf(ring.transforms[n * 12 + 7] - scatter.objects[draw_set.members[n]].position.y) > 0.005:
					astray += 1
			# And the engine has been handed what lies in the ring
			var drawn := 0
			for c in range(0, ring.cuts.size(), 2):
				drawn += maxi(ring.cuts[c + 1] - ring.cuts[c], 0)
			if ring.instance.multimesh.instance_count != drawn:
				astray += 1
	return astray


# =============================================================================
# COLLISIONS IN A LIVE DESCENT
# =============================================================================

func _check_collisions(terrain: Object) -> void:
	var states: Dictionary = _enums.GameState
	var db: Object = _locator.get_service("MountainDatabase")
	db.select_mountain("knife_edge", true)
	_state_manager.transition_to(int(states["MOUNTAIN_SELECT"]))
	await process_frame
	_state_manager.transition_to(int(states["LOADOUT_CONFIG"]))
	await process_frame
	_state_manager.transition_to(int(states["PLANNING"]))
	await process_frame
	var conditions: Resource = (load("res://src/core/data/start_conditions.gd") as GDScript).create_moderate()
	conditions.mountain_id = "knife_edge"
	var run: Object = _state_manager.start_run("knife_edge", conditions)
	_state_manager.transition_to(int(states["DESCENT"]))
	for _i in range(30):
		await process_frame
	var player: CharacterBody3D = _locator.get_service("PlayerController") as CharacterBody3D

	# Incidents announced on the EventBus reach the run's history
	var before: int = run.incidents.size()
	root.get_node("/root/EventBus").record_incident("micro_slip", {"test": true})
	_expect(run.incidents.size() == before + 1, "incidents announced by systems are kept in the run")
	root.get_node("/root/EventBus").record_decision("context_shot", {})
	root.get_node("/root/EventBus").record_decision("deploy_rope", {})
	_expect(run.get_decisions_by_type("deploy_rope").size() == 1 and run.get_decisions_by_type("context_shot").is_empty(),
		"climber decisions are kept, camera bookkeeping is not")

	var scatter: Object = terrain.scatter
	var flat_boulder = _find_on_gentle_ground(terrain, BOULDER, 1.6)
	if flat_boulder != null:
		var direction := Vector3(1, 0, 0)
		var start: Vector3 = flat_boulder.position - direction * (flat_boulder.collider_radius + 2.5)
		start.y = terrain.get_height_at(start) + 0.3
		player.global_position = start
		player.velocity = Vector3.ZERO
		await physics_frame
		var impacts_before: int = run.get_incidents_by_type("obstacle_impact").size()
		for _f in range(90):
			player.velocity.x = direction.x * 2.4
			player.velocity.z = direction.z * 2.4
			await physics_frame
		var gap := Vector2(player.global_position.x - flat_boulder.position.x, player.global_position.z - flat_boulder.position.z).length()
		_expect(gap > flat_boulder.collider_radius * 0.8, "walking into a boulder, the climber is stopped at it (%.2f m from its centre, radius %.2f)" % [gap, flat_boulder.collider_radius])
		_expect(run.get_incidents_by_type("obstacle_impact").size() == impacts_before, "bumping a boulder at walking pace does not hurt")

	await _check_camera(terrain, player)
	await _check_rings_follow(terrain, player)

	var tree = _find_on_gentle_ground(terrain, CONIFER, 6.0)
	_expect(tree != null, "a tree on gentle ground to slide into")
	if tree != null:
		var direction2 := Vector3(0, 0, 1)
		var start2: Vector3 = tree.position - direction2 * (tree.collider_radius + 3.0)
		start2.y = terrain.get_height_at(start2) + 0.2
		player.global_position = start2
		player.velocity = Vector3.ZERO
		await physics_frame
		player.start_slide(true, "test")
		var injuries_before: int = run.body_state.injuries.size()
		for _f in range(40):
			if run.get_incidents_by_type("obstacle_impact").size() > 0:
				break
			player.velocity.x = direction2.x * 9.0
			player.velocity.z = direction2.z * 9.0
			await physics_frame
		var hits: Array = run.get_incidents_by_type("obstacle_impact")
		_expect(not hits.is_empty(), "sliding into a tree at 9 m/s is a collision")
		if not hits.is_empty():
			var detail: Dictionary = hits[hits.size() - 1].get("details", {})
			_expect(str(detail.get("object", "")) == "conifer", "the collision knows it was a tree (%s)" % str(detail.get("object", "")))
		_expect(run.body_state.injuries.size() > injuries_before, "and it hurts (%d injuries)" % run.body_state.injuries.size())
		var speed := Vector2(player.velocity.x, player.velocity.z).length()
		_expect(speed < 4.0, "the tree stops the slide (%.1f m/s)" % speed)


## Just below a block as high as a house door the climber looks on down the
## slope: the camera stays on their side of it
func _check_camera(terrain: Object, player: CharacterBody3D) -> void:
	var pivot: Node3D = player.get_node("CameraPivot")
	# Trunks and low boulders beside the block may stand in between: the climber
	# is seen past them
	var others: StaticBody3D = terrain.scatter.find_child("ScatterColliders", false, false)
	var looked := 0
	var behind := PackedStringArray()
	for block in terrain.scatter.objects:
		if block.kind != BOULDER or block.collider_height < 2.0 or terrain.get_slope_at(block.position) > 26.0:
			continue
		var downhill: Vector3 = terrain.get_cell_at(block.position).slope_direction
		downhill = Vector3(downhill.x, 0.0, downhill.z).normalized()
		player.global_position = block.position + downhill * (_stopped_at(terrain, block, downhill, null) + 0.2)
		player.global_position.y = terrain.get_height_at(player.global_position) + 0.1
		player.velocity = Vector3.ZERO
		player.rotation.y = atan2(-downhill.x, -downhill.z)
		pivot.snap_behind_player()
		for _f in range(20):
			await physics_frame
		# It sways by a few millimetres with the climber's breath: touching the
		# block's edge by that much is not being in it
		var camera := pivot.global_position.move_toward(player.global_position + Vector3(0.0, 1.45, 0.0), 0.02)
		var across := Basis(Vector3.UP, player.rotation.y).x * 0.22
		if not _is_seen(player, camera, [Vector3(0.0, 1.75, 0.0), Vector3(0.0, 1.45, 0.0) + across, Vector3(0.0, 1.45, 0.0) - across], others):
			behind.append(str(block.position.round()))
		looked += 1
		if looked >= 30:
			break
	# (it looks over a shoulder: past the end of a narrow one it can see that and no more)
	_expect(looked >= 20 and behind.size() * 10 <= looked, "with a block at the climber's back the camera is not in it, nor behind it (%d blocks%s)" % [
		looked, "" if behind.is_empty() else ", wrong at " + ", ".join(behind)])


## Has the camera a free view of the climber's helmet or a shoulder (places: from
## the feet up)? Looked at from both ends: a ray that starts in a block goes
## through it. A corner may still cover a part of them
func _is_seen(player: CharacterBody3D, camera: Vector3, places: Array[Vector3], besides: StaticBody3D) -> bool:
	var space := player.get_world_3d().direct_space_state
	for place in places:
		var there := player.global_position + place
		var sight := PhysicsRayQueryParameters3D.create(there, camera, _scatter_script.OBSTACLE_LAYER, [besides.get_rid()])
		var back := PhysicsRayQueryParameters3D.create(camera, there, _scatter_script.OBSTACLE_LAYER, [besides.get_rid()])
		if space.intersect_ray(sight).is_empty() and space.intersect_ray(back).is_empty():
			return true
	return false


## A few steps on, less than what makes everything be drawn afresh at once, the
## rings lie round the camera again within a moment
func _check_rings_follow(terrain: Object, player: CharacterBody3D) -> void:
	var rings: Object = terrain.scatter.rings
	var camera := player.get_viewport().get_camera_3d()
	var on_route: Vector3 = terrain.corridor[terrain.corridor.size() / 2]
	var farthest := 0.0
	var walked := 0.0
	var stale := 0
	var untold := 0
	for step in range(5):
		player.global_position = on_route + Vector3(9.0 * step, 0.0, 0.0)
		player.global_position.y = terrain.get_height_at(player.global_position) + 0.1
		player.velocity = Vector3.ZERO
		var from := camera.global_position
		player.get_node("CameraPivot").snap_behind_player()
		for _f in range(12):
			await physics_frame
			await process_frame
		if step == 0:
			continue
		walked = maxf(walked, camera.global_position.distance_to(from))
		farthest = maxf(farthest, camera.global_position.distance_to(rings._focus))
		var told: Vector4 = rings._foliage_material.get_shader_parameter("climber")
		if told.w < 0.5 or Vector3(told.x, told.y, told.z).distance_to(player.global_position) > 2.0:
			untold += 1
		var drawn: Array[PackedInt32Array] = []
		for draw_set in rings.draw_sets:
			for ring in draw_set.rings:
				drawn.append(ring.cuts.duplicate())
		rings._set_focus(rings._focus, rings._wide_focus)
		for draw_set in rings.draw_sets:
			rings._fill_rings(draw_set)
			for ring in draw_set.rings:
				if ring.cuts != drawn.pop_front():
					stale += 1
	_expect(walked < rings.RING_JUMP and farthest < 6.0 and stale == 0,
		"the rings follow the camera (%.1f m from its place at most, %d not up to date)" % [farthest, stale])
	_expect(untold == 0, "and the trees between it and the climber are told to make way (%d times not)" % untold)
	_check_picture_detail(rings)


## Fewer details, fewer things drawn, and all of them back again afterwards
func _check_picture_detail(rings: Object) -> void:
	var levels: Dictionary = _picture_quality.Detail
	_expect(rings.is_in_group(_picture_quality.GROUP), "the rings hear how much the picture may cost")
	var before: int = _picture_quality.detail
	var nodes: int = rings.get_child_count()
	var drawn: Array[float] = []
	for level in [levels.HIGH, levels.MEDIUM, levels.LOW, levels.HIGH]:
		rings.set_picture_detail(level)
		rings.focus_on(rings._focus)
		var triangles := 0.0
		for draw_set in rings.draw_sets:
			for ring in draw_set.rings:
				var mesh: Mesh = ring.instance.multimesh.mesh
				for surface in range(mesh.get_surface_count()):
					var corners: int = mesh.surface_get_array_index_len(surface)
					if corners == 0:
						corners = mesh.surface_get_array_len(surface)
					triangles += ring.instance.multimesh.instance_count * corners / 3000.0
		drawn.append(triangles)
	rings.set_picture_detail(before)
	_expect(drawn[1] < drawn[0] * 0.85 and drawn[2] < drawn[1] * 0.85, "with less detail there is less to draw (%.0f k triangles, %.0f k, %.0f k)" % [drawn[0], drawn[1], drawn[2]])
	_expect(drawn[3] == drawn[0] and rings.get_child_count() == nodes, "and with all of it again as much as before")


func _find_on_gentle_ground(terrain: Object, kind: int, min_size: float):
	for obj in terrain.scatter.objects:
		if obj.kind != kind or obj.size < min_size or obj.collider_radius <= 0.0:
			continue
		var cell: Object = terrain.get_cell_at(obj.position)
		if cell == null or cell.slope_angle > 14.0:
			continue
		# Nothing else in the way of the run-up
		var crowded := false
		for other in terrain.scatter.get_objects_near(obj.position, obj.collider_radius + 5.0):
			if other != obj and other.collider_radius > 0.0:
				crowded = true
				break
		if not crowded:
			return obj
	return null


# =============================================================================
# HARNESS
# =============================================================================

func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_scatter] ok: %s" % what)
	else:
		print("[test_scatter] FAILED: %s" % what)
		_failures.append(what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	if _failures.is_empty():
		print("[test_scatter] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_scatter] FAIL: %d of %d: %s" % [_failures.size(), _checks, "; ".join(_failures)])
		quit(1)
