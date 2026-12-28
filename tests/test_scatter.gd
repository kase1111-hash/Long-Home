extends SceneTree
## Headless checks for what stands and lies on the mountains (TerrainScatter with
## ScatterGround, ScatterForest, ScatterLayout and ScatterChunk, ScatterRings,
## ScatterMeshes). On all five, along the whole route: every quarter of the view
## holds trees or boulders, small things lie loosely near the line, trees grow as
## high as the climate lets them, the route stays clear and no line of colliders
## fences a slope off, nothing floats, trees, boulders and séracs keep to their
## ground and their colliders to their own chunk, and wherever the camera is every
## object is drawn exactly once, with few nodes. On one of them: a chunk holds the
## same things whenever and in whatever order it is made, a little at a time; the
## gates, lips and forks of a stretch; authored meshes, rope anchors, the map, and
## that everything comes down with ground that is lowered later, near the climber
## or far off; then, in a live descent, that walking into a boulder is blocked
## harmlessly and sliding into a tree hurts, that a big block does not come between
## the climber and the camera, and that incidents announced on the EventBus reach
## the run.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_scatter.gd
##
## and with -- --mountain=<id> at the end all of it on that one alone.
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

## What is made round the route for the checks: the chunks whose middle lies so
## close to it (metres)
const LOOKED_AT := 110.0
const CHUNK := 64.0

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
const TREELINES := {"knife_edge": 0.58, "north_face": 0.51, "the_couloir": 0.45, "storm_peak": 0.39, "long_way_down": 0.33}

var _enums: Node
var _locator: Node
var _state_manager: Node
var _main: Node
var _scatter_script: GDScript
var _meshes: GDScript
var _picture_quality: GDScript
var _failures: Array[String] = []
var _checks := 0
## Everything on the chunks that have been made, and of these chunks (Vector2i,
## counted from the north-western one)
var _things: Array = []
var _made: Dictionary = {}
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
	var mountains := MOUNTAINS.duplicate()
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--mountain="):
			mountains = [argument.get_slice("=", 1)] as Array[String]

	_check_meshes()

	_main = (load("res://src/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)
	for _i in range(4):
		await process_frame

	var terrain: Object = null
	for id in mountains:
		_main._ensure_terrain_loaded(id)
		await process_frame
		terrain = _locator.get_service("TerrainService")
		_make_all(terrain)
		_check_company(terrain, id)
		_check_view(terrain, id)
		_check_litter(terrain, id)
		_check_treeline(terrain, id)
		_check_clearances(terrain, id)
		_check_edges(terrain, id)
		_check_gates(terrain, id)
		_check_no_fences(terrain, id)
		_check_open_slopes(terrain, id)
		_check_ground(terrain, id)
		_check_seracs(terrain, id)
		_check_drawing(terrain, id)
		await _check_outlines(terrain, id)
	if mountains.size() > 1:
		_expect(_wooded["long_way_down"] * 1.5 < _wooded["knife_edge"] and _wooded["storm_peak"] < _wooded["north_face"],
			"the colder the mountain, the less of it is wooded (%s trees to a chunk)" % str(_wooded))
	_check_colliders(terrain)
	_check_determinism(terrain)
	_check_any_order(terrain)
	_check_budget(terrain)
	_check_stretches(terrain)
	_check_override(terrain)
	_check_anchors(terrain)
	_check_queries(terrain)
	_check_map(terrain)
	_check_lowered_ground(terrain)
	_check_edit_cost(terrain)
	await _check_collisions(terrain, mountains.back())
	_finish("")


## Make all that stands and lies on the chunks along the route
func _make_all(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	_made.clear()
	_things.clear()
	for z in range(scatter.ground.grid.squares.y):
		for x in range(scatter.ground.grid.squares.x):
			var square := Vector2i(x, z)
			var middle: Vector2 = scatter.ground.square_rect(square).get_center()
			for k in range(0, terrain.corridor.size(), 8):
				if _flat(terrain.corridor[k]).distance_to(middle) < LOOKED_AT:
					_made[square] = true
					break
	for square: Vector2i in _made:
		_make(terrain, square)
	_gather(terrain)


func _make(terrain: Object, square: Vector2i) -> void:
	while not terrain.scatter.detail_step(square + terrain.first_chunk, 1000000):
		pass


func _gather(terrain: Object) -> void:
	_things.clear()
	for square: Vector2i in _made:
		_things.append_array(terrain.scatter._chunks[square].objects)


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
		# On a glacier nothing lies but ice
		var down := (_flat(corridor[mini(roundi(float(tenth) / 10.0 * float(corridor.size() - 1)) + 4, corridor.size() - 1)]) - _flat(here)).normalized()
		if not _is_usual(terrain, here) or _open_ground(terrain, _flat(here), down if down != Vector2.ZERO else Vector2.DOWN).min() < OPEN_GROUND:
			continue
		fewest_near = mini(fewest_near, near)
		fewest_around = mini(fewest_around, around)
		if near < 1 or around < 5:
			lonely.append("%d %%" % (tenth * 10))
	_expect(lonely.is_empty(), "%s: trees or boulders within 15 m (at least %d) and 40 m (at least %d) all the way down%s" % [
		id, fewest_near, fewest_around, "" if lonely.is_empty() else ", not at " + ", ".join(lonely)])

	var counts := {}
	for kind: int in _scatter_script.KIND_NAMES:
		counts[kind] = 0
	for obj in _things:
		counts[obj.kind] += 1
	var chunks := float(_made.size())
	print("[test_scatter] %s: %d chunks along the route, on each %s" % [id, _made.size(),
		", ".join(counts.keys().map(func(kind: int) -> String: return "%.1f %ss" % [counts[kind] / chunks, _scatter_script.KIND_NAMES[kind]]))])
	_expect(counts[BOULDER] > 15.0 * chunks and counts[ROCK] > 20.0 * chunks, "%s: boulders and stones lie about (%.0f, %.0f on a chunk)" % [
		id, counts[BOULDER] / chunks, counts[ROCK] / chunks])
	_expect(counts[SHRUB] > 40 and counts[SNAG] > 15 and counts[CONIFER] > 200,
		"%s: there are trees, with krummholz and snags (%d, %d, %d)" % [id, counts[CONIFER], counts[SHRUB], counts[SNAG]])

	# Boulders on every part of the mountain, not only at its foot
	var bmin: Vector3 = terrain.terrain_bounds_min
	var span: float = terrain.terrain_bounds_max.y - bmin.y
	var by_height := PackedInt32Array([0, 0, 0, 0, 0])
	var landmarks := 0
	var houses := 0
	for obj in _things:
		if obj.kind == BOULDER:
			by_height[clampi(int((obj.position.y - bmin.y) / span * 5.0), 0, 4)] += 1
			if obj.size >= 3.0:
				landmarks += 1
			if obj.size >= 5.8:
				houses += 1
	var fewest := 9999
	for count in by_height:
		fewest = mini(fewest, count)
	var hundreds: float = scatter.ground.route_length() / 100.0
	_expect(fewest >= 60, "%s: boulders lie on every fifth of its height (%s)" % [id, str(by_height)])
	_expect(landmarks >= 3.0 * hundreds and houses >= 0.3 * hundreds and houses <= 1.6 * hundreds,
		"%s: some of them are as big as a hut (%d), a few as big as a house (%d on %.0f m)" % [id, landmarks, houses, hundreds * 100.0])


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
		var is_usual := _is_usual(terrain, corridor[k])
		var open := _open_ground(terrain, here, down)
		for quarter in range(4):
			if open[quarter] < OPEN_GROUND:
				let_off += 1
				continue
			asked += 1
			fewest = [mini(fewest[0], things[quarter]), mini(fewest[1], standing[quarter]), mini(fewest[2], big[quarter])]
			# (A bowl is to be open: a few things lie there, but nothing in the way)
			if things[quarter] < (VIEW_THINGS if is_usual else VIEW_THINGS / 3) or is_usual and (standing[quarter] < VIEW_STANDING or big[quarter] < 1):
				bare += 1
				print("[test_scatter] %s: bare quarter %d at %s (%d things, %d standing, %d big, %.0f %% open ground)" % [
					id, quarter, str(corridor[k].round()), things[quarter], standing[quarter], big[quarter], open[quarter] * 100.0])
			if seen[quarter] < 6:
				looks_empty += 1
			if near[quarter] < 1 and is_usual:
				bare_sides += 1
	_expect(asked >= 150 and let_off * 3 < asked, "%s: the view is looked at in %d quarters, %d more are glacier or walls" % [id, asked, let_off])
	_expect(bare * 100 <= asked, "%s: each quarter of the view holds things (%d at least), trees or boulders (%d) and something big (%d); %d of %d do not" % [
		id, fewest[0], fewest[1], fewest[2], bare, asked])
	_expect(looks_empty * 15 <= asked, "%s: and the climber sees them, not a rise that hides them (%d of %d quarters show less than six)" % [id, looks_empty, asked])
	_expect(bare_sides * 10 <= asked, "%s: a tree or a boulder stands within 20 m on every side (not in %d of %d quarters)" % [id, bare_sides, asked])


## Is it a part of the route where as much stands as anywhere? (On some stretches
## things are to be few, and beside these it is half and half)
func _is_usual(terrain: Object, there: Vector3) -> bool:
	for metres in range(-40, 41, 20):
		if terrain.scatter.ground.density_at(terrain.scatter.ground.node_of(Vector2(there.x, there.z + float(metres)))) < 0.75:
			return false
	return true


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
	const LONGEST_GAP := 20.0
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
		if not _is_usual(terrain, corridor[k]):
			metres += a.distance_to(b)
			continue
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
		if gone < 15.0 or gone > metres - 20.0 or not _is_usual(terrain, corridor[k]):
			bare = [0.0, 0.0]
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
		var cell: Object = terrain.get_cell_at(p)
		if not cell.is_glacier and cell.surface_type != _enums.SurfaceType["ICE"] and cell.slope_angle <= _scatter_script.MAX_ROCK_SLOPE:
			return true
	return false


## Forest, then single trees and krummholz, then dwarf shrubs, each a little
## higher than the last, and all as high as the climate allows
func _check_treeline(terrain: Object, id: String) -> void:
	var bmin: Vector3 = terrain.terrain_bounds_min
	var span: float = terrain.terrain_bounds_max.y - bmin.y
	var line: float = TREELINES[id]
	var scatter: Object = terrain.scatter
	var forest_edge: float = line - scatter.ground.FOREST_EDGE_DROP / span
	var highest_tree := 0.0
	var highest_shrub := 0.0
	var band := 0
	for obj in _things:
		var at: float = (obj.position.y - bmin.y) / span
		if obj.kind == SHRUB:
			highest_shrub = maxf(highest_shrub, at)
		elif obj.kind == CONIFER or obj.kind == SNAG:
			highest_tree = maxf(highest_tree, at)
			if at > forest_edge - 0.1 and at <= forest_edge:
				band += 1
	_expect(absf(terrain.scatter.treeline_fraction - line) < 0.005 and highest_tree > line - 0.05 and highest_tree <= line + 0.01,
		"%s: the last trees stand at about %.0f %% of its height (highest %.0f %%)" % [id, line * 100.0, highest_tree * 100.0])
	var above: float = (highest_shrub - line) * span
	_expect(above > 8.0 and above <= scatter.ground.SHRUB_BELT + 1.0, "%s: dwarf shrubs grow a little higher (%.0f m)" % [id, above])
	_expect(band >= 60, "%s: and forest reaches to %.0f %% (%d trees in the tenth below)" % [id, forest_edge * 100.0, band])
	_wooded[id] = snappedf(float(scatter.count_by_kind()[CONIFER]) / float(scatter.ground.grid.squares.x * scatter.ground.grid.squares.y), 0.1)
	# Below that, trees per place looked at on gentle and on steep snow
	var places := [0, 0]
	var trees := [0, 0]
	for obj in _things:
		if obj.kind == CONIFER:
			var ground := _avalanche_ground(terrain, obj.position, bmin.y + span * forest_edge)
			if ground >= 0:
				trees[ground] += 1
	for square: Vector2i in _made:
		var corner: Vector2 = scatter.ground.square_rect(square).position
		for n in range(256):
			var ground := _avalanche_ground(terrain, Vector3(corner.x + 2.0 + float(n % 16) * 4.0, 0.0, corner.y + 2.0 + float(n / 16) * 4.0), bmin.y + span * forest_edge)
			if ground >= 0:
				places[ground] += 1
	var gentle := float(trees[0]) / float(maxi(places[0], 1))
	var steep := float(trees[1]) / float(maxi(places[1], 1))
	_expect(places[1] > 100 and steep < 0.4 * gentle, "%s: avalanches keep the steep snow clear of trees (%.2f on 16 m2, %.2f where it is gentle)" % [id, steep, gentle])


## Snow in the forest: 0 gentle, 1 steep enough for avalanches, -1 anything else
func _avalanche_ground(terrain: Object, at: Vector3, forest_edge: float) -> int:
	var cell: Object = terrain.get_cell_at(at)
	if cell.elevation > forest_edge or cell.surface_type > _enums.SurfaceType["SNOW_POWDER"] or cell.is_glacier or cell.distance_to_cliff < 5.0:
		return -1
	if cell.slope_angle < 24.0:
		return 0
	return 1 if cell.slope_angle > 31.0 and cell.slope_angle < 38.0 else -1


## Metres from an object's collider (or its middle, without one) to a point
func _edge_distance(obj: Object, p: Vector2) -> float:
	return obj.distance_to(p) - (obj.collider_radius if obj.collider_radius > 0.0 else 0.0)


## The outermost points of a collider, seen from above (for a log its two ends, for
## a cylinder four points round it)
func _corners_of(scatter: Object, obj: Object) -> PackedVector2Array:
	var r: float = obj.collider_radius
	var points := PackedVector3Array([Vector3(r, 0, 0), Vector3(-r, 0, 0), Vector3(0, 0, r), Vector3(0, 0, -r)])
	var corners := PackedVector2Array()
	for shape: Shape3D in scatter.shapes_of(obj):
		if shape is ConvexPolygonShape3D:
			points = Transform3D(obj.basis, Vector3.ZERO) * shape.points
		elif shape is BoxShape3D:
			points = Transform3D(obj.basis, Vector3.ZERO) * PackedVector3Array([shape.size * 0.5, -shape.size * 0.5])
		for point in points:
			corners.append(_flat(obj.position + point))
	return corners


func _check_clearances(terrain: Object, id: String) -> void:
	var scatter: Object = terrain.scatter
	var corridor: PackedVector3Array = terrain.corridor
	var needed: float = _scatter_script.CORRIDOR_CLEARANCE
	var solid := INF
	var small := INF
	var corners := {}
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
			elif obj.is_shaped() and gap < needed + obj.size:
				# (one in the shape of its mesh reaches further on some sides)
				if not corners.has(obj):
					corners[obj] = _corners_of(scatter, obj)
				for corner: Vector2 in corners[obj]:
					gap = minf(gap, corner.distance_to(Geometry2D.get_closest_point_to_segment(corner, a, b)))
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

	var place: Vector3 = load("res://src/systems/high_camp.gd").place_on(terrain)
	var in_camp := 0
	for obj in scatter.get_objects_near(place, 20.0):
		var keep: float = _scatter_script.HIGH_CAMP_CLEARANCE if obj.collider_radius > 0.0 else _scatter_script.HIGH_CAMP_SMALL_CLEARANCE
		if _edge_distance(obj, _flat(place)) < keep - 0.01:
			in_camp += 1
	_expect(in_camp == 0, "%s: nothing stands in the high camp (%d things)" % [id, in_camp])


## Every collider a chunk adds lies wholly inside it, half a gap from its edge, so
## that none is too close to one next door that is made later. A trunk or a big
## block may stand right at the edge: all chunks know about it
func _check_edges(terrain: Object, id: String) -> void:
	var scatter: Object = terrain.scatter
	var nearest := INF
	var pieces := {}
	var by_edge: Array = []
	for square: Vector2i in _made:
		var area: Rect2 = scatter.ground.square_rect(square)
		var chunk: Object = scatter._chunks[square]
		for n in range(chunk.objects.size()):
			var obj: Object = chunk.objects[n]
			if obj.collider_radius <= 0.0:
				continue
			if not area.grow(-6.0 - obj.collider_radius).has_point(_flat(obj.position)):
				by_edge.append([obj, square])
			if n < chunk.known:
				continue
			pieces[obj] = true
			for at in _corners_of(scatter, obj):
				var inside := minf(minf(at.x - area.position.x, area.end.x - at.x), minf(at.y - area.position.y, area.end.y - at.y))
				nearest = minf(nearest, inside)
	_expect(nearest >= _scatter_script.CHUNK_EDGE - 0.05, "%s: the colliders a chunk adds keep %.2f m from its edge (%.2f m at least)" % [id, _scatter_script.CHUNK_EDGE, nearest])
	# (by columns: only what is close along x is compared)
	by_edge.sort_custom(func(a: Array, b: Array) -> bool: return a[0].position.x < b[0].position.x)
	var tightest := INF
	for i in range(by_edge.size()):
		var a: Object = by_edge[i][0]
		for j in range(i + 1, by_edge.size()):
			var b: Object = by_edge[j][0]
			if b.position.x - a.position.x > 12.0:
				break
			# (The splinters of a big block may touch it)
			if by_edge[i][1] != by_edge[j][1] and a.kind != LOG and b.kind != LOG and not (a.kind == BOULDER and b.kind == BOULDER and pieces.has(a) != pieces.has(b)):
				tightest = minf(tightest, _flat(a.position).distance_to(_flat(b.position)) - a.collider_radius - b.collider_radius)
	_expect(tightest >= _scatter_script.WALK_GAP - 0.01, "%s: across the edges too there is room to walk between two of them (%.2f m at least)" % [id, tightest])


## Join all colliders too close together to pass between: no such chain may be
## as long as a fence. And trees never stand that close to anything
func _check_no_fences(terrain: Object, id: String) -> void:
	var solid: Array = []
	var grid := {}
	for obj in _things:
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
	var forest_edge: float = bmin.y + (terrain.terrain_bounds_max.y - bmin.y) * terrain.scatter.treeline_fraction - terrain.scatter.ground.FOREST_EDGE_DROP
	# The widest collider there is
	var widest := 0.0
	for obj in _things:
		if obj.kind != LOG:
			widest = maxf(widest, obj.collider_radius)
	var runs := [0, 0]
	var clear := [0, 0]
	for square: Vector2i in _made:
		var corner: Vector2 = terrain.scatter.ground.square_rect(square).position
		for n in range(36):
			var p := Vector3(corner.x + 5.0 + float(n % 6) * 10.7, 0.0, corner.y + 5.0 + float(n / 6) * 10.7)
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
				if here == null or here.surface_type > _enums.SurfaceType["SNOW_POWDER"] or not _made.has(terrain.scatter.ground.square_of(_flat(p))):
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
	for obj in _things:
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
		var cell: Object = terrain.get_cell_at(obj.position)
		var steepest := 0.0
		match obj.kind:
			CONIFER, SNAG, SHRUB, LOG:
				steepest = _scatter_script.MAX_TREE_SLOPE
				var line: float = terrain.scatter.treeline_fraction * span + (terrain.scatter.ground.SHRUB_BELT if obj.kind == SHRUB else 0.0)
				if obj.position.y - bmin.y > line + 6.0:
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
	_expect(floating == 0, "%s: nothing floats (%d of %d; most air under an edge %.2f m)" % [id, floating, _things.size(), worst])
	_expect(buried == 0, "%s: everything sticks out of the ground (%d buried)" % [id, buried])
	_expect(misplaced == 0, "%s: nothing on ground too steep for it, on ice, or on the glacier but its séracs (%d)" % [id, misplaced])
	_expect(above_treeline == 0, "%s: no tree above the treeline at %.0f %% (%d)" % [id, terrain.scatter.treeline_fraction * 100.0, above_treeline])


func _check_seracs(terrain: Object, id: String) -> void:
	var needed: float = _scatter_script.SERAC_CREVASSE_CLEARANCE
	var glacier: Object = terrain.glacier
	var seracs: Array = _things.filter(func(obj: Object) -> bool: return obj.kind == SERAC)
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
	# (Some glaciers have hardly an icefall: so many may be asked for of all of it)
	var steep_ice := 0
	for node in range(terrain.scatter.ground.node_ice.size()):
		var steep: float = terrain.scatter.ground.node_slopes[node]
		if terrain.scatter.ground.node_ice[node] == 1 and steep >= _scatter_script.SERAC_MIN_SLOPE and steep <= _scatter_script.MAX_SERAC_SLOPE:
			steep_ice += 1
	var towers: int = terrain.scatter.count_by_kind()[SERAC]
	_expect(towers > 0 and towers * 5 >= mini(steep_ice, 60), "%s: séracs stand in the icefalls (%d on %d squares of steep ice)" % [id, towers, steep_ice])
	_expect(nearest >= needed, "%s: none within %.0f m of a crevasse or snow bridge (nearest %.1f m)" % [id, needed, nearest])
	_expect(tightest >= _scatter_script.SERAC_GAP - 0.05, "%s: the icefall can be threaded (tightest gap %.1f m)" % [id, tightest])


## Wherever the camera is, everything known is drawn once by one of its rings, out
## to where it is gone, and the full meshes are the ones round the camera. What the
## shader leaves out is reckoned here as it does it (scatter_foliage.gdshader)
func _check_drawing(terrain: Object, id: String) -> void:
	var scatter: Object = terrain.scatter
	var rings: Object = scatter.rings
	var corridor: PackedVector3Array = terrain.corridor
	var looks: Dictionary = rings.Look
	# Where everything stands that is drawn: trees and blocks of the whole mountain,
	# the rest where the chunks have been made (with 1). By its place: size, tree
	var known := {}
	var seen_afar := {}
	for tree in range(scatter.forest.size()):
		known[scatter.forest.places[tree]] = [scatter.forest.kind_of(tree), scatter.forest.sizes[tree], true]
	for chunk: Object in scatter._chunks.values():
		if not chunk.is_done():
			continue
		for obj in chunk.objects:
			known[obj.position] = [obj.kind, obj.size, obj.is_tree()]
	for blocks: Array in scatter.layout.blocks.values():
		for block: Object in blocks:
			if rings.is_drawn_afar(block):
				known[block.position] = [block.kind, block.size, true]
				seen_afar[block.position] = true
	var nodes: int = rings.get_child_count()
	var bands := ceili(float(scatter.ground.grid.squares.y) / float(rings.BAND))
	_expect(nodes <= 80 + 3 * bands and scatter.get_child_count() <= 1 + 2 * _made.size(), "%s: few nodes draw it all (%d)" % [id, nodes])

	var twice := 0
	var missing := 0
	var unknown := 0
	var strangers := PackedStringArray()
	var unready := 0
	var no_shadow := 0
	var most_drawn := 0
	var sudden := 0
	var too_small := 0
	var beyond := 0
	for along in [0.0, 0.33, 0.66, 1.0]:
		var focus := corridor[roundi(along * float(corridor.size() - 1))] + Vector3(0.0, 3.0, 0.0)
		rings.focus_on(focus)
		# (The camera goes on for some metres before the rings follow)
		for eye: Vector3 in [focus, focus + Vector3(4.5, 2.0, -6.0)]:
			var times := {}
			var shaded := {}
			var drawn := 0
			for draw_set in rings.draw_sets:
				for ring in draw_set.rings:
					var buffer := _drawn(rings, draw_set, ring)
					if buffer.size() != ring.instance.multimesh.instance_count * 12 or ring.instance.visible != (buffer.size() > 0):
						unready += 1
					if buffer.size() > 0:
						drawn += 1 if ring.instance.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON else 2
					var from: float = ring.material.get_shader_parameter("drawn_from")
					var to: float = ring.material.get_shader_parameter("drawn_to")
					var gone_at: float = ring.material.get_shader_parameter("gone_at")
					var gone_per_metre: float = ring.material.get_shader_parameter("gone_per_metre")
					for n in range(0, buffer.size(), 12):
						var at := Vector3(buffer[n + 3], buffer[n + 7], buffer[n + 11])
						var away := eye.distance_to(at)
						var size := Vector3(buffer[n + 1], buffer[n + 5], buffer[n + 9]).length()
						# (a tile is 23 m across)
						if draw_set.kind == BOULDER and ring.hold == rings.Hold["ROUND"] and size < rings.SMALL_BLOCK \
								and Vector2(at.x - focus.x, at.z - focus.z).length() > rings.SMALL_BLOCK * gone_per_metre + rings._slack_of(ring) + 23.0:
							too_small += 1
						if ring.look == looks["NEAR"] and ring.hold == rings.Hold["ROUND"] and focus.distance_to(at) > ring.outer + rings._slack_of(ring) + 0.01:
							beyond += 1
						if away < from or away >= to or away >= minf(gone_at, gone_per_metre * size):
							continue
						# (which of them end with the ring, so that they shrink away before it does)
						if draw_set.kind == BOULDER:
							var narrower := Vector3(buffer[n], buffer[n + 4], buffer[n + 8]).length() < 0.999 * size
							sudden += int(narrower == seen_afar.has(at))
						if ring.look == looks["SHADOW"]:
							shaded[at] = true
						else:
							times[at] = int(times.get(at, 0)) + 1
							if not known.has(at) and strangers.size() < 5:
								strangers.append("%s %s in the %s ring at %s" % [_scatter_script.KIND_NAMES[draw_set.kind], draw_set.variant, rings.LOOK_NAMES[ring.look], at])
			for at: Vector3 in times:
				if times[at] > 1:
					twice += 1
				if not known.has(at):
					unknown += 1
			for at: Vector3 in known:
				var away := eye.distance_to(at)
				var to := _seen_to(rings, known[at][0], known[at][1], known[at][2])
				if away < to - 0.01 and not times.has(at):
					missing += 1
				if known[at][0] == CONIFER and away < rings._reach["shade"] - 0.01 and not shaded.has(at):
					no_shadow += 1
			most_drawn = maxi(most_drawn, drawn)
	_expect(twice == 0 and missing == 0 and unknown == 0 and unready == 0,
		"%s: the rings draw each of %d things once, out to where it can be seen, from any place (%d twice, %d not, %d that do not stand there%s, %d rings stale)" % [
		id, known.size(), twice, missing, unknown, "".join(strangers), unready])
	_expect(sudden == 0, "%s: blocks that nothing stands for in the distance are marked for it (%d not)" % [id, sudden])
	_expect(too_small == 0, "%s: and a small one is not handed over where it is long gone (%d are)" % [id, too_small])
	_expect(beyond == 0, "%s: nor does a full mesh wait for the camera further off than it goes before the rings follow (%d)" % [id, beyond])
	_expect(no_shadow == 0, "%s: and the shadow of every tree near by (not of %d)" % [id, no_shadow])
	# (Everything else in a frame takes about as many again)
	_expect(most_drawn <= 100 + 3 * bands, "%s: that is at most %d draw calls, shadows included" % [id, most_drawn])


## What a ring hands to the engine. (Without a picture 4.2 does not keep it: then
## what it would hand over now)
func _drawn(rings: Object, draw_set: Object, ring: Object) -> PackedFloat32Array:
	var buffer: PackedFloat32Array = ring.instance.multimesh.buffer if ring.instance.multimesh.instance_count > 0 else PackedFloat32Array()
	return buffer if not buffer.is_empty() else rings._gather(draw_set, ring)


## How far off a thing can be seen (metres)
func _seen_to(rings: Object, kind: int, size: float, everywhere: bool) -> float:
	var reach: Dictionary = rings._reach
	match kind:
		CONIFER, SERAC:
			return minf(reach["gone"], rings.GONE_PER_METRE * size)
		BOULDER:
			var small: float = reach["boulders_small"] * size
			if small < reach["boulders_distant"]:
				return small
			return minf(reach["gone"], rings.GONE_PER_METRE * size) if everywhere else float(reach["boulders_distant"])
		SNAG:
			return reach["snags"]
		SHRUB:
			return reach["shrubs"]
		LOG:
			return reach["logs"]
		ROCK:
			return reach["rocks"]
	return reach["tufts"]


## Rock and ice stop the climber where they are seen to: walking up to a big block
## from every side, one meets its collider where one would meet its mesh
func _check_outlines(terrain: Object, id: String) -> void:
	var scatter: Object = terrain.scatter
	var looks := {}
	for obj in _things:
		if obj.kind != BOULDER and obj.kind != SERAC or obj.size < BIG_BLOCK:
			continue
		var shape := ConcavePolygonShape3D.new()
		var mesh: Mesh = scatter.rings._mesh_for(obj.kind, obj.variant, scatter.rings.Look.NEAR)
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
	for obj in _things:
		if obj.collider_radius > 0.0:
			with_collider += 1
		elif obj.kind == CONIFER or obj.kind == SNAG or obj.kind == LOG or obj.kind == SERAC or obj.kind == BOULDER and obj.size >= _scatter_script.MIN_COLLIDER_BOULDER:
			soft += 1
	var counted := 0
	var built := 0
	var blocks := 0
	var astray := 0
	var mixed_up := 0
	var wrong_layer := 0
	for square: Vector2i in _made:
		var chunk: Object = scatter._chunks[square]
		counted += chunk.collider_count
		for body: StaticBody3D in _bodies_of(scatter, square):
			var is_blocks: bool = String(body.name).begins_with("ScatterBlocks")
			if body.collision_layer != _scatter_script.OBSTACLE_LAYER | (1 if is_blocks else 0) or not body.is_in_group("scatter_obstacle"):
				wrong_layer += 1
			for id in body.get_shape_owners():
				var obj: Object = body.shape_owner_get_owner(id)
				var middle: Vector3 = body.shape_owner_get_transform(id).origin
				built += 1
				blocks += 1 if is_blocks else 0
				if obj == null or middle.distance_to(obj.position) > obj.collider_height * 0.5 + 0.01 or not chunk.objects.has(obj):
					astray += 1
				elif is_blocks != ((obj.kind == BOULDER or obj.kind == SERAC) and obj.collider_height >= _scatter_script.SIGHT_BLOCK_HEIGHT):
					mixed_up += 1
	_expect(wrong_layer == 0, "colliders are on the obstacle layer, those of the blocks on the terrain's too")
	_expect(soft == 0 and counted == with_collider and built == with_collider, "trunks, logs and big boulders have colliders (%d of %d)" % [built, with_collider])
	_expect(astray == 0, "each stands where its object does and knows it (%d astray)" % astray)
	_expect(mixed_up == 0 and blocks > 50, "no tree, log or low boulder is among the blocks that hide the climber (%d of %d)" % [mixed_up, blocks])
	var player_scene: PackedScene = load("res://src/entities/player/player.tscn")
	var probe: CharacterBody3D = player_scene.instantiate()
	_expect(probe.collision_mask & _scatter_script.OBSTACLE_LAYER != 0 and probe.collision_mask & 1 != 0,
		"the climber collides with terrain and obstacles (mask %d)" % probe.collision_mask)
	probe.free()


## The bodies of a chunk's colliders
func _bodies_of(scatter: Object, square: Vector2i) -> Array:
	return scatter.get_children().filter(func(child: Node) -> bool: return String(child.name).ends_with("_%d_%d" % [square.x, square.y]) and child is StaticBody3D)


## One number for things as they stand, to the centimetre: two engines on the same
## mountain print the same one
func _digest(things: Array) -> int:
	var all := PackedFloat32Array()
	for obj in things:
		all.append_array([obj.kind, obj.variant, obj.size, obj.position.x, snappedf(obj.position.y, 0.01), obj.position.z, obj.basis.x.x, obj.collider_radius])
	return hash(all.to_byte_array())


func _digest_now(terrain: Object) -> int:
	_gather(terrain)
	return _digest(_things)


func _check_determinism(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var before := _digest_now(terrain)
	scatter.rebuild(terrain)
	_expect(_digest_now(terrain) == before, "the same mountain grows the same objects (%d)" % before)
	# Mountains loaded from survey data may have no normal route
	var corridor: PackedVector3Array = terrain.corridor
	terrain.corridor = PackedVector3Array()
	scatter.rebuild(terrain)
	var without: int = scatter.objects.size() if scatter.built_serial == terrain.load_serial else 0
	terrain.corridor = corridor
	scatter.rebuild(terrain)
	_expect(without > 5000 and _digest_now(terrain) == before, "a mountain without a normal route is wooded and strewn as well (%d objects)" % without)


## A chunk holds the same things whether its neighbours have been made before it,
## after it, at the same time or not at all; nothing of it is left once it is
## dropped, and what it had comes back
func _check_any_order(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var middle: Vector2i = scatter.ground.square_of(_flat(terrain.corridor[terrain.corridor.size() * 6 / 10]))
	var squares: Array[Vector2i] = []
	for dz in range(-2, 3):
		for dx in range(-1, 2):
			if _made.has(middle + Vector2i(dx, dz)):
				squares.append(middle + Vector2i(dx, dz))
	var before := squares.map(func(square: Vector2i) -> int: return _digest(scatter._chunks[square].objects))
	var trees_before: int = _digest(scatter.get_objects_near(terrain.corridor[terrain.corridor.size() * 6 / 10], 20.0).filter(func(obj: Object) -> bool: return obj.kind == CONIFER or obj.kind == SNAG))
	for square in squares:
		scatter.drop_detail(square + terrain.first_chunk)
	var left := 0
	for square in squares:
		left += _bodies_of(scatter, square).size() + (1 if scatter._chunks.has(square) or scatter.has_detail(square + terrain.first_chunk) else 0)
		for draw_set in scatter.rings.draw_sets:
			left += 1 if draw_set.near.has(square) else 0
	_expect(left == 0 and squares.size() >= 9, "of %d chunks that are dropped nothing is left (%d)" % [squares.size(), left])
	_expect(_digest(scatter.get_objects_near(terrain.corridor[terrain.corridor.size() * 6 / 10], 20.0).filter(func(obj: Object) -> bool: return obj.kind == CONIFER or obj.kind == SNAG)) == trees_before,
		"but its trees are still known, each as it was")
	# From the last to the first, and a step of each in turn
	var changed := 0
	for turn in range(3):
		if turn == 0:
			for n in range(squares.size() - 1, -1, -1):
				_make(terrain, squares[n])
		elif turn == 1:
			var is_done := false
			while not is_done:
				is_done = true
				for square in squares:
					is_done = scatter.detail_step(square + terrain.first_chunk, 0) and is_done
		else:
			# Each all alone
			for n in range(squares.size()):
				_make(terrain, squares[n])
				changed += 1 if _digest(scatter._chunks[squares[n]].objects) != before[n] else 0
				scatter.drop_detail(squares[n] + terrain.first_chunk)
			break
		for n in range(squares.size()):
			changed += 1 if _digest(scatter._chunks[squares[n]].objects) != before[n] else 0
			scatter.drop_detail(squares[n] + terrain.first_chunk)
	_expect(changed == 0, "a chunk holds the same things in whatever order they are made (%d of %d differ)" % [changed, squares.size() * 3])
	# Two of them are not alike, though
	var alike := {}
	for digest: int in before:
		alike[digest] = true
	_expect(alike.size() == squares.size(), "and no two are alike")
	# Out of the world while it is still being made
	scatter.detail_step(squares[0] + terrain.first_chunk, 0)
	scatter.drop_detail(squares[0] + terrain.first_chunk)
	for square in squares:
		_make(terrain, square)
	_gather(terrain)


## Whoever hands out a little time gets it back: a chunk and a mountain are made
## in small steps. Each step is taken several times and the shortest counts, for
## the machine may have been busy with something else
func _check_budget(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var longest := 0
	var steps := 0
	var whole := 0
	var chunks := 0
	for k in range(100, terrain.corridor.size() - 60, 300):
		var coords: Vector2i = terrain.chunk_coords_at(terrain.corridor[k])
		var times := PackedInt32Array()
		for turn in range(4):
			scatter.drop_detail(coords)
			var n := 0
			var is_done := false
			while not is_done:
				var started := Time.get_ticks_usec()
				is_done = scatter.detail_step(coords, 0)
				var taken := Time.get_ticks_usec() - started
				if turn == 0:
					times.append(taken)
				else:
					times[n] = mini(times[n], taken)
				n += 1
		chunks += 1
		steps += times.size()
		for taken in times:
			longest = maxi(longest, taken)
			whole += taken
	_expect(steps > 100 * chunks and longest < 4000, "a chunk is made in small steps (%d for each, the longest %.1f ms, %.1f ms in all)" % [
		steps / chunks, longest / 1000.0, whole / 1000.0 / chunks])

	var had: Array = scatter._chunks.keys()
	var stages := PackedInt32Array()
	for turn in range(3):
		scatter.start_mountain()
		var n := 0
		var is_done := false
		while not is_done:
			var started := Time.get_ticks_usec()
			is_done = scatter.mountain_step(0)
			var taken := Time.get_ticks_usec() - started
			if turn == 0:
				stages.append(taken)
			else:
				stages[n] = mini(stages[n], taken)
			n += 1
	longest = 0
	whole = 0
	for taken in stages:
		longest = maxi(longest, taken)
		whole += taken
	_expect(stages.size() > 300 and longest < 60000 and scatter.built_serial == terrain.load_serial,
		"so is a mountain (%d steps, the longest %.1f ms, %.0f ms in all)" % [stages.size(), longest / 1000.0, whole / 1000.0])
	for square: Vector2i in had:
		_make(terrain, square)
	_gather(terrain)


## A stretch of the route may ask for gates, lips, a way straight down beside the
## line, and for more or fewer things than elsewhere. The mountain is told so here
func _check_stretches(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var result: Object = terrain.procedural_result
	var stretches_before: Array = result.stretches
	var corridor: PackedVector3Array = terrain.corridor
	var stretch_class: GDScript = (load("res://src/systems/terrain/procedural_mountain_generator.gd") as GDScript).get_script_constant_map()["Stretch"]
	var down := signf(terrain.goal_position.z - terrain.start_position.z)
	var made: Array = stretches_before.duplicate()
	made.clear()
	var gates: Array = []
	# Two gates of trees and two of boulders where a slope is open and smooth to
	# either side
	for of_trees: bool in [false, true]:
		var wanted := 2
		var k := corridor.size() - 80 if of_trees else 60
		while k >= 60 and k <= corridor.size() - 80 and wanted > 0:
			var across := _across(corridor, k)
			if _is_open_across(terrain, _flat(corridor[k]), across, of_trees) and made.all(func(other: Object) -> bool: return other.to_index < k - 30 or other.from_index > k + 30):
				var stretch: Object = stretch_class.new()
				stretch.from_index = k - 25
				stretch.to_index = k + 25
				stretch.gate_half_width = 4.0 if wanted == 1 else 5.0
				stretch.gates_of_trees = of_trees
				stretch.scatter_density = 1.4
				stretch.gates = PackedVector2Array([_flat(corridor[k])])
				made.append(stretch)
				gates.append([_flat(corridor[k]), across, stretch])
				wanted -= 1
			k += -5 if of_trees else 5
	# A lip, and a straight way down 22 m beside the line
	var fork: Object = stretch_class.new()
	for from in range(corridor.size() * 35 / 100, corridor.size() - 300, 50):
		fork.from_index = from
		fork.to_index = from + 90
		fork.direct_line = PackedVector2Array()
		for j in range(from, from + 90, 6):
			fork.direct_line.append(_flat(corridor[j]) + _across(corridor, j) * 22.0)
		if _intruders_on(terrain, fork.direct_line) > 2:
			break
	fork.lips = PackedVector2Array([_flat(corridor[corridor.size() * 80 / 100])])
	fork.scatter_density = 1.8
	made.append(fork)
	# And one that is to be nearly bare
	var bowl: Object = stretch_class.new()
	bowl.from_index = corridor.size() * 48 / 100
	bowl.to_index = corridor.size() * 62 / 100
	bowl.scatter_density = 0.25
	made.append(bowl)

	var on_line := [_intruders_on(terrain, fork.direct_line), 0]
	var on_lip := [_intruders_below(terrain, fork.lips[0], down), 0]
	var in_bowl := [_things_beside(terrain, bowl), 0]
	result.stretches = made
	scatter.rebuild(terrain)
	_gather(terrain)
	on_line[1] = _intruders_on(terrain, fork.direct_line)
	on_lip[1] = _intruders_below(terrain, fork.lips[0], down)
	in_bowl[1] = _things_beside(terrain, bowl)
	_expect(on_line[1] == 0 and on_line[0] > 0, "no collider stands within %.1f m of the straight way down a fork (%d do where there is none)" % [_scatter_script.CORRIDOR_CLEARANCE, on_line[0]])
	_expect(on_lip[1] == 0 and on_lip[0] > 0, "none on the run up to a lip or where one lands (%d do where there is none)" % on_lip[0])
	_expect(in_bowl[1] * 3 < in_bowl[0] * 2, "a stretch that is to be bare holds far less (%d, else %d)" % [in_bowl[1], in_bowl[0]])
	_expect(gates.size() >= 3 or stretches_before.any(func(one: Object) -> bool: return one.gates.size() >= 6), "there is room for gates (%d)" % gates.size())
	for gate: Array in gates:
		_check_gate(terrain, gate[0], gate[1], gate[2])
	_check_clearances(terrain, "with stretches")
	_check_edges(terrain, "with stretches")
	result.stretches = stretches_before
	scatter.rebuild(terrain)
	_gather(terrain)


func _across(corridor: PackedVector3Array, k: int) -> Vector2:
	return (_flat(corridor[mini(k + 4, corridor.size() - 1)]) - _flat(corridor[maxi(k - 4, 0)])).normalized().orthogonal()


## Ground to either side of a place on which boulders, or trees too, can stand
func _is_open_across(terrain: Object, middle: Vector2, across: Vector2, for_trees: bool) -> bool:
	for metres in range(-40, 41, 4):
		for on: float in [-6.0, 0.0, 6.0]:
			var p := middle + across * float(metres) + across.orthogonal() * on
			var cell: Object = terrain.get_cell_at(Vector3(p.x, 0.0, p.y))
			if cell == null or cell.slope_angle > 30.0 or cell.is_glacier or cell.surface_type == _enums.SurfaceType["ICE"] or cell.distance_to_cliff < 9.0 or for_trees and cell.elevation > terrain.scatter.ground.treeline - 5.0:
				return false
	return true


## Colliders within the clearance of a line
func _intruders_on(terrain: Object, line: PackedVector2Array) -> int:
	var found := {}
	for j in range(line.size() - 1):
		var middle := (line[j] + line[j + 1]) * 0.5
		for obj in terrain.scatter.get_objects_near(Vector3(middle.x, 0.0, middle.y), 16.0):
			if obj.collider_radius > 0.0 and _edge_distance(obj, Geometry2D.get_closest_point_to_segment(_flat(obj.position), line[j], line[j + 1])) < _scatter_script.CORRIDOR_CLEARANCE - 0.05:
				found[obj] = true
	return found.size()


## Colliders where a rider comes to a lip, flies and lands
func _intruders_below(terrain: Object, lip: Vector2, down: float) -> int:
	var found := 0
	for obj in _things:
		var out := _flat(obj.position) - lip
		if obj.collider_radius > 0.0 and absf(out.x) < 12.0 + obj.collider_radius and out.y * down > -40.0 and out.y * down < 55.0:
			found += 1
	return found


## Things within 40 m of a stretch, away from its ends
func _things_beside(terrain: Object, stretch: Object) -> int:
	var found := {}
	for k in range(stretch.from_index + 40, stretch.to_index - 40, 10):
		for obj in terrain.scatter.get_objects_near(terrain.corridor[k], 40.0):
			found[_flat(obj.position)] = true
	return found.size()


## The gates the mountain itself has
func _check_gates(terrain: Object, id: String) -> void:
	var gates := 0
	for stretch in terrain.procedural_result.stretches:
		for gate: Vector2 in stretch.gates:
			var nearest := 0
			for k in range(stretch.from_index, stretch.to_index + 1):
				if _flat(terrain.corridor[k]).distance_to(gate) < _flat(terrain.corridor[nearest]).distance_to(gate):
					nearest = k
			gates += 1
			_check_gate(terrain, gate, _across(terrain.corridor, nearest), stretch)
	if gates > 0:
		print("[test_scatter] %s: that were its %d gates" % [id, gates])


## The gate is as wide as it was asked for, posts stand close on either side, and
## within reach there is no other way through that a skier would take
func _check_gate(terrain: Object, middle: Vector2, across: Vector2, stretch: Object) -> void:
	const REACH := 34.0
	var along := across.orthogonal()
	var half: float = stretch.gate_half_width
	var posts := [INF, INF]
	var spans: Array[Vector2] = []
	var kinds := {}
	for obj in terrain.scatter.get_objects_near(Vector3(middle.x, 0.0, middle.y), 50.0):
		if obj.collider_radius <= 0.0:
			continue
		var out: float = (_flat(obj.position) - middle).dot(across)
		if absf((_flat(obj.position) - middle).dot(along)) > 9.0 or absf(out) > REACH + 6.0:
			continue
		spans.append(Vector2(out - obj.collider_radius, out + obj.collider_radius))
		if absf(out) < half + 3.0:
			kinds[obj.kind] = true
		if absf((_flat(obj.position) - middle).dot(along)) < terrain.scatter.ground.GATE_DEPTH - 0.1:
			var side := 0 if out < 0.0 else 1
			posts[side] = minf(posts[side], absf(out) - obj.collider_radius)
			if absf(out) < half + 4.0:
				for corner in _corners_of(terrain.scatter, obj):
					if absf((corner - middle).dot(along)) < terrain.scatter.ground.GATE_DEPTH:
						posts[side] = minf(posts[side], absf((corner - middle).dot(across)))
	# (Where nothing can stand the slope itself bars the way: rock, ice or a step)
	for metres in range(-int(REACH), int(REACH) + 1):
		var is_open := false
		for on: float in [-3.0, 0.0, 3.0]:
			var p := middle + across * float(metres) + along * on
			var cell: Object = terrain.get_cell_at(Vector3(p.x, 0.0, p.y))
			is_open = is_open or cell != null and cell.slope_angle <= 36.0 and cell.surface_type != _enums.SurfaceType["ICE"] and not cell.is_glacier and cell.distance_to_cliff > 5.0
		if not is_open:
			spans.append(Vector2(float(metres) - 0.5, float(metres) + 0.5))
	spans.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	# The widest gap in the row beside the gate, seen straight down the slope
	var widest := 0.0
	var reached := -REACH
	for span in spans:
		if span.x > reached:
			var from := maxf(reached, -REACH)
			var to := minf(span.x, REACH)
			if to > from and not (from < 0.0 and to > 0.0):
				widest = maxf(widest, to - from)
		reached = maxf(reached, span.y)
	widest = maxf(widest, REACH - reached)
	_expect(minf(posts[0], posts[1]) >= half and maxf(posts[0], posts[1]) <= half + 1.2, "a gate of %s is as wide as it is to be (%.1f and %.1f m to either side, %.1f asked)" % [
		"trees" if stretch.gates_of_trees else "boulders", posts[0], posts[1], half])
	_expect(kinds.has(CONIFER if stretch.gates_of_trees else BOULDER), "of what it is to be made of")
	_expect(widest <= 0.75 * 2.0 * half and widest < 6.0, "and there is no such gap beside it (%.1f m at most)" % widest)


func _check_override(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var directory := "user://scatter_override_test"
	DirAccess.make_dir_recursive_absolute(directory)
	var box := BoxMesh.new()
	box.size = Vector3(2.0, 4.0, 2.0)
	ResourceSaver.save(box, directory + "/boulder.tres")
	var saved_directory: String = scatter.override_directory
	var before := _digest_now(terrain)
	scatter.override_directory = directory
	scatter.rebuild(terrain)
	# (brought to the width of a boulder: one across, and twice as high)
	var swapped := true
	for draw_set in scatter.rings.draw_sets:
		for ring in draw_set.rings:
			if draw_set.kind == BOULDER and ring.look != scatter.rings.Look["DISTANT"] and ring.mesh.get_aabb().size.distance_to(Vector3(1.0, 2.0, 1.0)) > 0.01:
				swapped = false
	_expect(swapped, "a mesh in the override folder replaces every boulder variant, near and far")
	_expect(_digest_now(terrain) == before, "and lies where the boulder lay")
	ResourceSaver.save(PrismMesh.new(), directory + "/boulder_far.tres")
	scatter.rebuild(terrain)
	var by_distance := true
	for draw_set in scatter.rings.draw_sets:
		for ring in draw_set.rings:
			if draw_set.kind == BOULDER and ring.look != scatter.rings.Look["DISTANT"]:
				by_distance = by_distance and ring.mesh.get_aabb().size.distance_to(Vector3(1.0, 1.0, 1.0) if ring.look == scatter.rings.Look["FAR"] else Vector3(1.0, 2.0, 1.0)) < 0.01
	_expect(by_distance, "an authored far mesh is drawn far off only")
	_check_authored_rings(terrain)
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
	_gather(terrain)


## An authored mesh has a shader of its own, which leaves nothing out: its rings
## are made of whole tiles, each of them in one ring
func _check_authored_rings(terrain: Object) -> void:
	var rings: Object = terrain.scatter.rings
	var eye: Vector3 = terrain.corridor[terrain.corridor.size() / 2]
	rings.focus_on(eye)
	var wrong := 0
	var seen := 0
	for draw_set in rings.draw_sets:
		if draw_set.kind != BOULDER:
			continue
		var times := {}
		for ring in draw_set.rings:
			if ring.look == rings.Look["DISTANT"]:
				continue
			var buffer := _drawn(rings, draw_set, ring)
			for n in range(0, buffer.size(), 12):
				var at := Vector3(buffer[n + 3], buffer[n + 7], buffer[n + 11])
				times[at] = int(times.get(at, 0)) + 1
				seen += 1
				var away := _flat(at).distance_to(_flat(eye))
				# (half a tile's diagonal to either side)
				if away < ring.inner - 11.5 or away > ring.outer + 11.5:
					wrong += 1
		for at: Vector3 in times:
			wrong += 1 if times[at] > 1 else 0
	_expect(wrong == 0 and seen > 100, "and authored meshes are drawn once each too (%d of %d are not)" % [wrong, seen])


## Rings that draw a kind at another size than its objects have: height for what
## stands upright, the longer side for what is measured across
func _wrongly_sized(scatter: Object, kind: int) -> PackedStringArray:
	var wrong := PackedStringArray()
	var sizes := {}
	for obj in scatter.objects:
		sizes[_flat(obj.position)] = obj.size
	for draw_set in scatter.rings.draw_sets:
		if draw_set.kind != kind:
			continue
		# The first one of them: a matrix row by row
		var parts: Dictionary = draw_set.known if not draw_set.known.is_empty() else draw_set.near
		if parts.is_empty():
			continue
		var transforms: PackedFloat32Array = parts.values()[0].transforms
		var size: float = sizes[Vector2(transforms[3], transforms[11])]
		for ring in draw_set.rings:
			var mesh: AABB = ring.instance.multimesh.mesh.get_aabb()
			var sides := Vector3.ZERO
			for side in range(3):
				sides[side] = Vector3(transforms[side], transforms[side + 4], transforms[side + 8]).length() * mesh.size[side]
			var times: float = (maxf(sides.x, sides.z) if kind in [BOULDER, ROCK, LOG, TUFT] else sides.y) / size
			# (in the distance it is one of our own blocks, a corner of which may stand out)
			if times < 0.9 or times > (1.05 if ring.look != scatter.rings.Look["DISTANT"] or kind != BOULDER else 1.4):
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
	for obj in _things:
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
	var is_boulder: int = (load("res://src/systems/rope/anchor_point.gd") as GDScript).AnchorType["BOULDER"]
	for obj in _things:
		if obj.kind != BOULDER and obj.kind != LOG and obj.kind != SHRUB:
			continue
		var takes_sling: bool = obj.kind == BOULDER and obj.size >= 1.2 and obj.size <= detector.MAX_SLING_BOULDER
		if slung >= 40 and takes_sling:
			continue
		var found := false
		for anchor in detector.scatter_anchors(obj.position, 0.05):
			# (a shrub may grow round the foot of a tree that takes one)
			found = found or anchor.anchor_type == is_boulder and _flat(anchor.position).distance_to(_flat(obj.position)) < 0.05
		if found != takes_sling:
			wrong += 1
			print("[test_scatter] %s of %.2f m at %s, %s" % [_scatter_script.KIND_NAMES[obj.kind], obj.size, obj.position, "slung" if found else "not slung"])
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
	for obj in _things:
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
	for obj in _things.slice(0, 400):
		if not (obj in scatter.get_objects_near(obj.position, 0.5)):
			wrong += 1
	_expect(wrong == 0, "every object is found where it stands")
	_check_far_queries(terrain)
	for obj in _things:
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


## Trees and big blocks are known where nobody has been yet
func _check_far_queries(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var square: Vector2i = scatter.ground.square_of(_flat(terrain.corridor[terrain.corridor.size() * 3 / 4]))
	var middle: Vector2 = scatter.ground.square_rect(square).get_center()
	var there := Vector3(middle.x, 0.0, middle.y)
	var trees_in := func(points: PackedVector2Array) -> int:
		var count := 0
		for p in points:
			if p.distance_to(middle) <= 25.0:
				count += 1
		return count
	var before := [scatter.count_trees_near(there, 25.0, 2.0), trees_in.call(scatter.get_tree_points(2.0)), scatter.get_boulder_points(2.6).size()]
	var tree = null
	for obj in scatter.get_objects_near(there, 25.0):
		if obj.kind == CONIFER and obj.size > 5.0:
			tree = obj
	scatter.drop_detail(square + terrain.first_chunk)
	var after := [scatter.count_trees_near(there, 25.0, 2.0), trees_in.call(scatter.get_tree_points(2.0)), scatter.get_boulder_points(2.6).size()]
	_expect(before == after and tree != null and before[0] > 0, "trees and big blocks are known anywhere, near the climber or not (%s, %s)" % [str(before), str(after)])
	if tree != null:
		_expect(scatter.is_in_branches(tree.position + Vector3(tree.footprint * 0.5, tree.size * 0.1, 0.0), 0.0), "and so are their branches")
		var found := false
		for obj in scatter.get_objects_near(tree.position, 0.5):
			found = found or obj.kind == CONIFER and obj.position == tree.position and obj.size == tree.size and obj.variant == tree.variant
		_expect(found, "a tree is the same one with and without its collider")
	_make(terrain, square)
	_gather(terrain)


func _check_map(terrain: Object) -> void:
	var generator: Object = (load("res://src/systems/terrain/topo_map_generator.gd") as GDScript).new()
	var map: Object = generator.get_terrain_map(terrain)
	var counts: Dictionary = terrain.scatter.count_by_kind()
	_expect(map.tree_points.size() == counts[CONIFER] + counts[SNAG], "the map prints the woodland (%d trees)" % map.tree_points.size())
	_expect(map.boulder_points.size() > 0, "the map stipples the big boulders (%d)" % map.boulder_points.size())
	_expect(map.landmark_points.size() >= 20 and map.landmark_points.size() * 2 < map.boulder_points.size(),
		"and gives the landmark blocks among them a bigger dot (%d)" % map.landmark_points.size())
	# (Pixel for pixel: a smaller picture leaves out rows, and single trees with them.
	# Contour lines, blocks and rock are printed over some of the wood)
	var image: Image = generator.get_terrain_image(terrain, map.sample_count)
	var scale: Vector2 = Vector2(map.sample_count) / (map.bounds_max - map.bounds_min)
	var green := 0
	for tree: Vector2 in map.tree_points:
		var colour := image.get_pixelv(Vector2i((tree - map.bounds_min) * scale).clamp(Vector2i.ZERO, map.sample_count - Vector2i.ONE))
		green += int(colour.g > colour.r and colour.g > colour.b)
	_expect(green > 0.75 * map.tree_points.size(), "woodland is printed green (%d of %d trees)" % [green, map.tree_points.size()])


## An avalanche takes the snow away under what stands on it: everything comes
## down with the ground, with its collider and as it is drawn, and debris on top
## lifts nothing. What stands elsewhere stays. The same happens where the climber
## is not: what is made there later stands as low. And a mountain put back as it
## was left has everything where it was
func _check_lowered_ground(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	# Where most stands on open slope, trees among it
	var middle := Vector3.ZERO
	var most := 0
	for k in range(20, terrain.corridor.size() - 30, 10):
		var crowd: Array = scatter.get_objects_near(terrain.corridor[k], 12.0)
		if crowd.size() > most and crowd.any(func(obj: Object) -> bool: return obj.kind == CONIFER):
			most = crowd.size()
			middle = terrain.corridor[k]
	_gather(terrain)
	var whole := _digest(_things)
	var before := PackedFloat32Array()
	for obj in _things:
		before.append(obj.position.y)
	# A slab with a sharp edge, thicker on one side
	var slab := func(p: Vector2) -> float: return -0.8 - 0.04 * (p.x - middle.x)
	terrain.edit_heights(_flat(middle), 14.0, slab)
	var hanging := 0
	var worst := 0.0
	var moved := 0
	for index in range(_things.size()):
		var obj: Object = _things[index]
		if obj.position.y < before[index] - 0.02:
			moved += 1
		if _flat(obj.position).distance_to(_flat(middle)) > 16.0 + obj.footprint:
			if obj.position.y != before[index]:
				hanging += 1
		else:
			var air: float = obj.position.y - terrain.get_height_at(obj.position)
			worst = maxf(worst, air)
			if air > 0.05:
				hanging += 1
	_expect(most >= 15 and moved >= most and hanging == 0, "where the ground goes down what stands on it comes down too, and nothing else (%d things, %d wrong, %.2f m of air)" % [
		moved, hanging, worst])
	var astray := _astray_from_objects(terrain, middle)
	_expect(astray == 0, "with their colliders, and drawn there (%d astray)" % astray)
	var lowered := _digest(_things)
	var left_as: Dictionary = terrain.get_changes()

	# The same slab where nothing has been made yet
	terrain.undo_changes()
	_expect(_digest(_things) == whole and _astray_from_objects(terrain, middle) == 0, "a fresh mountain is whole")
	var round_it: Array = _made.keys().filter(func(square: Vector2i) -> bool: return scatter.ground.square_rect(square).grow(30.0).has_point(_flat(middle)))
	for square: Vector2i in round_it:
		scatter.drop_detail(square + terrain.first_chunk)
	terrain.edit_heights(_flat(middle), 14.0, slab)
	var floating := 0
	for tree in scatter.forest.near(_flat(middle), 14.0):
		if scatter.forest.places[tree].y > terrain.get_height_at(scatter.forest.places[tree]) + 0.05:
			floating += 1
	_expect(floating == 0 and _astray_from_objects(terrain, middle) == 0, "trees come down where the climber is not, and are drawn there (%d do not)" % floating)
	for square: Vector2i in round_it:
		_make(terrain, square)
	_expect(_digest_now(terrain) == lowered, "and what is made there later lies as low")

	terrain.edit_heights(_flat(middle), 10.0, func(_p: Vector2) -> float: return 2.0)
	var risen := 0
	for index in range(_things.size()):
		if _things[index].position.y > before[index] + 0.001:
			risen += 1
	_expect(risen == 0, "debris buries things and lifts none (%d risen)" % risen)
	_check_lowering_in_view(terrain, middle)
	terrain.undo_changes()
	terrain.restore_changes(left_as)
	_expect(_digest_now(terrain) == lowered and _astray_from_objects(terrain, middle) == 0, "a mountain put back as it was left has everything where it was")
	terrain.undo_changes()
	_expect(_digest_now(terrain) == whole, "and is whole again after that")
	_check_begun_ground(terrain)
	_expect(_digest_now(terrain) == whole, "nor does the ground under a chunk that is being made leave anything behind")


## An avalanche's ground is worked out over many frames, a square of it in each.
## Bringing down what stands there must not cost more than the ground itself does,
## in the thickest forest beside the route either. (Measured against the ground,
## the check means the same on a slow machine)
func _check_edit_cost(terrain: Object) -> void:
	const TURNS := 5
	var scatter: Object = terrain.scatter
	var middle: Vector3 = terrain.corridor[100]
	for k in range(100, terrain.corridor.size() - 100, 10):
		if scatter.count_trees_near(terrain.corridor[k], 40.0, 2.0) > scatter.count_trees_near(middle, 40.0, 2.0):
			middle = terrain.corridor[k]
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			_make(terrain, scatter.ground.square_of(_flat(middle)) + Vector2i(dx, dz))
	var key: Vector2i = terrain.vertex_key(_flat(middle))
	var deltas := {}
	for z in range(-40, 40):
		for x in range(-15, 15):
			deltas[key + Vector2i(x, z)] = -1.1 - 0.4 * sin(x * 0.7)
	var heard := PackedInt32Array([0])
	var timed := func() -> void:
		var started := Time.get_ticks_usec()
		scatter._on_terrain_updated()
		heard[0] = Time.get_ticks_usec() - started
	terrain.terrain_updated.disconnect(scatter._on_terrain_updated)
	terrain.terrain_updated.connect(timed)
	var here := PackedInt32Array()
	var elsewhere := PackedInt32Array()
	for turn in range(TURNS):
		terrain.apply_height_deltas(deltas, {}, {}, "Edit under trees", true)
		var n := 0
		while not terrain._pending_edits.is_empty():
			heard[0] = -1
			var started := Time.get_ticks_usec()
			terrain._finish_an_edit()
			var taken := Time.get_ticks_usec() - started
			if heard[0] < 0:
				continue
			if turn == 0:
				here.append(heard[0])
				elsewhere.append(taken - heard[0])
			else:
				here[n] = mini(here[n], heard[0])
				elsewhere[n] = mini(elsewhere[n], taken - heard[0])
			n += 1
		terrain.undo_changes()
	terrain.terrain_updated.disconnect(timed)
	terrain.terrain_updated.connect(scatter._on_terrain_updated)
	var ours := 0
	var ground := 0
	var longest := 0
	for n in range(here.size()):
		ours += here[n]
		ground += elsewhere[n]
		longest = maxi(longest, here[n])
	_expect(here.size() >= 12 and ours < 1.6 * ground, "what stands on ground that goes down costs little more than the ground (%d squares, %.1f ms beside %.1f ms, the longest %.1f ms)" % [
		here.size(), ours / 1000.0, ground / 1000.0, longest / 1000.0])


## A big block goes down with the ground whether the detail of its chunk is not
## there, has only just been begun or is half made
func _check_begun_ground(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var square := Vector2i(-1, -1)
	for with_blocks: Vector2i in scatter.layout.blocks:
		if _made.has(with_blocks) and not scatter.layout.blocks[with_blocks].is_empty():
			square = with_blocks
			break
	_expect(square.x >= 0, "a big block on the ground looked at")
	if square.x < 0:
		return
	var block: Object = scatter.layout.blocks[square][0]
	var before: float = block.position.y
	var left_behind := PackedInt32Array()
	for steps in range(8):
		scatter.drop_detail(square + terrain.first_chunk)
		for _step in range(steps):
			scatter.detail_step(square + terrain.first_chunk, 0)
		terrain.edit_heights(_flat(block.position), block.size + 4.0, func(_p: Vector2) -> float: return -1.0)
		if absf(block.position.y - before + 1.0) > 0.01:
			left_behind.append(steps)
		terrain.undo_changes()
		if block.position.y != before:
			left_behind.append(steps)
	_make(terrain, square)
	_expect(left_behind.is_empty(), "a big block comes down while its chunk is being made, and goes back (not after %s steps)" % [left_behind])


## A big slab comes down square by square, one a frame, while the camera moves on
func _check_lowering_in_view(terrain: Object, middle: Vector3) -> void:
	var rings: Object = terrain.scatter.rings
	var camera := Camera3D.new()
	root.add_child(camera)
	var last := root.get_camera_3d()
	camera.make_current()
	camera.global_position = middle + Vector3.UP * 3.0
	rings.focus_on(camera.global_position)
	var behind := 0.0
	for _f in range(40):
		camera.global_position.x += 0.4
		terrain.edit_heights(_flat(middle), 10.0, func(_p: Vector2) -> float: return -0.05)
		rings._process(0.0)
		behind = maxf(behind, camera.global_position.distance_to(rings._focuses[0]))
	_expect(behind <= rings.FOLLOW[0] + rings.LAG[0], "the rings follow the camera while the ground comes down (%.1f m behind)" % behind)
	if last != null:
		last.make_current()
	camera.queue_free()


## Colliders and drawn instances within 40 m of a place that are not at the
## height of their object, and rings that have not been told
func _astray_from_objects(terrain: Object, middle: Vector3) -> int:
	var scatter: Object = terrain.scatter
	var rings: Object = scatter.rings
	rings.focus_on(middle + Vector3.UP * 3.0)
	var astray := 0
	var heights := {}
	for obj in scatter.get_objects_near(middle, 40.0):
		heights[_flat(obj.position)] = obj.position.y
	for square: Vector2i in _made:
		if not scatter._chunks.has(square) or not scatter.ground.square_rect(square).grow(40.0).has_point(_flat(middle)):
			continue
		for body: StaticBody3D in _bodies_of(scatter, square):
			for id in body.get_shape_owners():
				var obj: Object = body.shape_owner_get_owner(id)
				# Those in the shape of a mesh stand where it does, the others round their middle
				var half: float = 0.0 if obj.is_shaped() else obj.collider_height * 0.5
				if absf(body.shape_owner_get_transform(id).origin.y - obj.position.y - half) > 0.005:
					astray += 1
	var drawn := 0
	for draw_set in rings.draw_sets:
		for ring in draw_set.rings:
			var buffer := _drawn(rings, draw_set, ring)
			if ring.is_waiting or buffer.size() != ring.instance.multimesh.instance_count * 12:
				astray += 1
			for n in range(0, buffer.size(), 12):
				var place := Vector2(buffer[n + 3], buffer[n + 11])
				if heights.has(place):
					drawn += 1
					if absf(heights[place] - buffer[n + 7]) > 0.005:
						astray += 1
						print("[test_scatter] %s drawn %.2f m too high in the %s ring at %s" % [_scatter_script.KIND_NAMES[draw_set.kind], buffer[n + 7] - heights[place], rings.LOOK_NAMES[ring.look], place])
	return astray if drawn > 20 else 9999


# =============================================================================
# COLLISIONS IN A LIVE DESCENT
# =============================================================================

func _check_collisions(terrain: Object, id: String) -> void:
	var states: Dictionary = _enums.GameState
	var db: Object = _locator.get_service("MountainDatabase")
	db.select_mountain(id, true)
	_state_manager.transition_to(int(states["MOUNTAIN_SELECT"]))
	await process_frame
	_state_manager.transition_to(int(states["LOADOUT_CONFIG"]))
	await process_frame
	_state_manager.transition_to(int(states["PLANNING"]))
	await process_frame
	var conditions: Resource = (load("res://src/core/data/start_conditions.gd") as GDScript).create_moderate()
	conditions.mountain_id = id
	var run: Object = _state_manager.start_run(id, conditions)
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
	if tree == null:
		# (they stay small on a cold mountain)
		tree = _find_on_gentle_ground(terrain, CONIFER, 3.5)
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
	var others: Array[RID] = []
	for body in terrain.scatter.get_children():
		if String(body.name).begins_with("ScatterColliders"):
			others.append(body.get_rid())
	var looked := 0
	var behind := PackedStringArray()
	for block in _things:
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
func _is_seen(player: CharacterBody3D, camera: Vector3, places: Array[Vector3], besides: Array[RID]) -> bool:
	var space := player.get_world_3d().direct_space_state
	for place in places:
		var there := player.global_position + place
		var sight := PhysicsRayQueryParameters3D.create(there, camera, _scatter_script.OBSTACLE_LAYER, besides)
		var back := PhysicsRayQueryParameters3D.create(camera, there, _scatter_script.OBSTACLE_LAYER, besides)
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
		for _f in range(60):
			await physics_frame
			await process_frame
			if _f >= 12 and rings.draw_sets.all(func(one: Object) -> bool: return one.rings.all(func(ring: Object) -> bool: return not ring.is_waiting)):
				break
		if step == 0:
			continue
		walked = maxf(walked, camera.global_position.distance_to(from))
		farthest = maxf(farthest, camera.global_position.distance_to(rings._focuses[0]))
		var told: Vector4 = rings._materials[Vector2i(CONIFER, rings.Look["NEAR"])].get_shader_parameter("climber")
		if told.w < 0.5 or Vector3(told.x, told.y, told.z).distance_to(player.global_position) > 2.0:
			untold += 1
		# The shader measures from where the camera is (or was, a frame ago), and every
		# ring has what lies round there
		var measured: Vector3 = rings._materials[Vector2i(CONIFER, rings.Look["FAR"])].get_shader_parameter("view_from")
		if measured.distance_to(camera.global_position) > 0.5:
			untold += 1
		for draw_set in rings.draw_sets:
			for ring in draw_set.rings:
				if ring.is_waiting or ring.instance.multimesh.instance_count * 12 != rings._gather(draw_set, ring).size():
					stale += 1
	_expect(walked < rings.WIDE and farthest <= rings.FOLLOW[0] + 0.1 and stale == 0,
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
		var triangles := 0.0
		for draw_set in rings.draw_sets:
			for ring in draw_set.rings:
				# (the forest too far off for the engine to draw)
				var ends: float = ring.instance.visibility_range_end
				if ends > 0.0 and rings._eye.distance_to(ring.instance.custom_aabb.get_center()) > ends:
					continue
				var mesh: Mesh = ring.instance.multimesh.mesh
				for surface in range(mesh.get_surface_count()):
					var corners: int = mesh.surface_get_array_index_len(surface)
					if corners == 0:
						corners = mesh.surface_get_array_len(surface)
					triangles += ring.instance.multimesh.instance_count * corners / 3000.0
		drawn.append(triangles)
	rings.set_picture_detail(before)
	_expect(drawn[1] < drawn[0] * 0.92 and drawn[2] < drawn[0] * 0.75, "with less detail there is less to draw (%.0f k triangles, %.0f k, %.0f k)" % [drawn[0], drawn[1], drawn[2]])
	_expect(drawn[3] == drawn[0] and rings.get_child_count() == nodes, "and with all of it again as much as before")


func _find_on_gentle_ground(terrain: Object, kind: int, min_size: float):
	for obj in _things:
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
