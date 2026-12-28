extends SceneTree
## Headless checks for the ground of a whole mountain and for how its detail
## comes and goes: loading in slices gives the mountain that loading in one piece
## gives, and one that is given up leaves the old one standing; what is said
## about a place is the same before and after somebody has been there; a chunk
## that is worked out again, in another order and in small pieces, comes out as
## before; the detail follows the climber within its time and tells nobody that
## the ground has changed; and a mountain whose changes are taken back is the one
## a fresh load gives.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_streaming.gd
##
## A "-s" script is compiled before the autoloads exist, so project classes
## are reached with load() and autoloads through /root (see smoke_goal.gd).

## A mountain with a glacier, and another one
const MOUNTAIN := "long_way_down"
const OTHER := "knife_edge"

const DEM_PATH := "user://test_streaming/"
const DEM_ID := "test_chunk_files"

## Riding speed (metres a second), and a second in frames
const PACE := 25.0
const FRAMES := 60.0

## Stands in for the builder of the ground: keeps book of what it is asked for,
## and takes a while over each chunk. (It says itself what is not as agreed.)
const GROUND := """
extends TerrainGenerator
const PIECES := 40
var log: Array[String] = []
var wrong: Array[String] = []
var made := {}
var left := 0
var rebuilt: Array[Vector2i] = []
var whole: Object = null

func _ready() -> void:
	pass

func rebuild_all() -> void:
	log.append("rebuild_all")

func rebuild_chunk(coords: Vector2i) -> void:
	rebuilt.append(coords)

func start_mountain() -> void:
	log.append("start")
	made.clear()
	left = 40

func mountain_step(budget_us: int) -> bool:
	var until := Time.get_ticks_usec() + budget_us
	while left > 0:
		_work()
		left -= 1
		if Time.get_ticks_usec() >= until:
			break
	return left == 0

func detail_step(coords: Vector2i, budget_us: int) -> bool:
	if budget_us <= 0:
		wrong.append("asked for no time")
	for z in range(-1, 2):
		for x in range(-1, 2):
			var near: Object = whole.chunks.get(coords + Vector2i(x, z))
			if near != null and near.stage < (near.Stage.ALL if x == 0 and z == 0 else near.Stage.SURFACES):
				wrong.append("the ground round %s is not known" % coords)
	var until := Time.get_ticks_usec() + budget_us
	while made.get(coords, 0) < PIECES:
		_work()
		made[coords] = made.get(coords, 0) + 1
		if Time.get_ticks_usec() >= until:
			break
	return has_detail(coords)

func has_detail(coords: Vector2i) -> bool:
	return made.get(coords, 0) == PIECES

func drop_detail(coords: Vector2i) -> void:
	made.erase(coords)

func _work() -> void:
	var sum := 0.0
	for k in range(300):
		sum += sqrt(float(k))
"""

## And for that of what lies and grows on it
const SCATTER := """
extends TerrainScatter
const PIECES := 25
var log: Array[String] = []
var wrong: Array[String] = []
var made := {}
var left := 0
var whole: Object = null

func _ready() -> void:
	pass

func rebuild(_service: TerrainService) -> void:
	log.append("rebuild")

func start_mountain() -> void:
	log.append("start")
	made.clear()
	left = 40

func mountain_step(budget_us: int) -> bool:
	if whole.generator.left > 0:
		wrong.append("begun before the ground was there")
	var until := Time.get_ticks_usec() + budget_us
	while left > 0:
		_work()
		left -= 1
		if Time.get_ticks_usec() >= until:
			break
	return left == 0

func detail_step(coords: Vector2i, budget_us: int) -> bool:
	if budget_us <= 0:
		wrong.append("asked for no time")
	if not whole.generator.has_detail(coords):
		wrong.append("asked for %s before its ground was there" % coords)
	var until := Time.get_ticks_usec() + budget_us
	while made.get(coords, 0) < PIECES:
		_work()
		made[coords] = made.get(coords, 0) + 1
		if Time.get_ticks_usec() >= until:
			break
	return has_detail(coords)

func has_detail(coords: Vector2i) -> bool:
	return made.get(coords, 0) == PIECES

func drop_detail(coords: Vector2i) -> void:
	made.erase(coords)

func _work() -> void:
	var sum := 0.0
	for k in range(300):
		sum += sqrt(float(k))
"""

var _enums: Node
var _locator: Node
var _states: Node
var _main: Node
var _failures: Array[String] = []
var _checks := 0

## How often the ground was said to have changed, and mountains to be there
var _changes := 0
var _loads := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	_states = root.get_node_or_null("/root/GameStateManager")
	if _enums == null or _locator == null or _states == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	_main = (load("res://src/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)
	for _i in range(4):
		await process_frame

	# A script error ends a function early, and what it would have checked goes
	# unsaid: so each says at its very end that it got there
	_expect(await _check_planning(), "a wait on the way to the plan: checked to the end")
	_main._ensure_terrain_loaded(MOUNTAIN)
	var terrain: Object = _locator.get_service("TerrainService")
	_expect(_check_slices(terrain), "loading in slices: checked to the end")
	_expect(_check_undo(terrain), "a new day: checked to the end")
	_expect(_check_printed(terrain), "maps of a new day: checked to the end")

	# From here on with builders that only keep book
	var alone: Object = _with_stand_ins()
	_expect(_check_far_and_near(alone), "far and near: checked to the end")
	_expect(_check_made_again(alone), "made again: checked to the end")
	_expect(_check_edits(alone), "edits far and near: checked to the end")
	_expect(_check_bridge(alone), "a bridge underfoot: checked to the end")
	_expect(_check_ride(alone), "a ride: checked to the end")
	_expect(_check_jump(alone), "a jump: checked to the end")
	_expect(_check_waiting(alone), "before a run: checked to the end")
	_expect(_check_missing_chunk(alone), "a mountain with a gap: checked to the end")
	alone.queue_free()
	await process_frame
	_finish("")


## A terrain service of its own, whose builders are the stand-ins
func _with_stand_ins() -> Object:
	var terrain: Node = load("res://src/systems/terrain/terrain_service.gd").new()
	root.add_child(terrain)
	for part: Array in [["generator", GROUND], ["scatter", SCATTER]]:
		var script := GDScript.new()
		script.source_code = part[1]
		script.reload()
		terrain.get(part[0]).queue_free()
		var builder: Node = script.new()
		builder.set("whole", terrain)
		terrain.set(part[0], builder)
		terrain.add_child(builder)
	terrain.set_process(false)
	terrain.terrain_updated.connect(func() -> void: _changes += 1)
	return terrain


# =============================================================================
# LOADING
# =============================================================================

## On the way to the plan in a browser: the note says how far it is, whoever goes
## back leaves no harm behind, and there is one mountain at the end
func _check_planning() -> bool:
	var states: Dictionary = _enums.GameState
	_main.browser = load("res://src/systems/web/browser_host.gd").new()
	_main.add_child(_main.browser)
	_locator.get_service("MountainDatabase").select_mountain(OTHER, true)
	for state in ["MOUNTAIN_SELECT", "LOADOUT_CONFIG", "PLANNING"]:
		_states.transition_to(states[state])
		await process_frame
	await _until(func() -> bool: return _locator.get_service("TerrainService") != null, 10.0)
	var terrain: Object = _locator.get_service("TerrainService")
	var loads := [0]
	terrain.terrain_loaded.connect(func(_id: String) -> void: loads[0] += 1)
	var said := {}
	for _i in range(6):
		await process_frame
		said[_main.browser._note_label.text] = true
	_expect(terrain.is_loading and _main.browser.is_waiting() and _main.planning_screen == null, "the page goes on while the mountain is read")

	# Gone back in the middle of it: nobody reads on
	_states.transition_to(states["LOADOUT_CONFIG"])
	for _i in range(4):
		await process_frame
	var come: float = terrain.get_load_progress()
	for _i in range(4):
		await process_frame
	_expect(not _main.browser.is_waiting() and _main.planning_screen == null and terrain.get_load_progress() == come, "who goes back meanwhile is not called to the plan")

	# And on again, twice in a hurry
	_states.transition_to(states["PLANNING"])
	await process_frame
	_states.transition_to(states["LOADOUT_CONFIG"])
	_states.transition_to(states["PLANNING"])
	await _until(func() -> bool:
		said[_main.browser._note_label.text] = true
		return _main.planning_screen != null, 90.0)
	_expect(_main.planning_screen != null and _main.planning_screen.visible and not _main.browser.is_waiting(), "who comes back gets it")
	_expect(terrain.is_loaded() and terrain.current_mountain == OTHER and loads[0] == 1, "and the mountain was read once (%d)" % loads[0])
	_expect(said.size() > 4, "the note said how far it was (%d times something else)" % said.size())
	var planning: Node = _main.planning_screen
	_states.transition_to(states["LOADOUT_CONFIG"])
	await process_frame
	_main.browser.queue_free()
	_main.browser = null
	await process_frame
	_expect(planning != null and not planning.visible, "the plan is put away again")
	return true


func _check_slices(terrain: Object) -> bool:
	var loads := [0]
	var count := func(_id: String) -> void: loads[0] += 1
	terrain.terrain_loaded.connect(count)
	terrain.load_terrain(MOUNTAIN)
	var whole := _known(terrain)
	var built := _built(terrain)

	# Another one is begun and given up: this one is there as before
	var serial: int = terrain.load_serial
	var place: Vector3 = terrain.corridor[terrain.corridor.size() / 2]
	terrain.start_loading(OTHER)
	for _i in range(5):
		terrain.step_loading(5.0)
	_expect(terrain.is_loading and not terrain.is_loaded(), "another mountain is being loaded")
	_expect(terrain.has_terrain_at(place) and is_equal_approx(terrain.get_height_at(place), place.y), "until its ground is there one can ask about the old one")
	_expect(terrain.cancel_loading() and terrain.is_loaded() and terrain.current_mountain == MOUNTAIN and terrain.load_serial == serial, "and it stands when the loading is given up")
	_same(_known(terrain), whole, "it is what it was")

	# Begun again, and changed for the first one when its ground was there already
	terrain.start_loading(OTHER)
	while terrain.current_mountain != OTHER:
		terrain.step_loading(20.0)
	_expect(not terrain.cancel_loading() and terrain.is_loading, "with its ground there it is too late to give it up")
	terrain.start_loading(MOUNTAIN)
	_expect(not terrain.cancel_loading() and not terrain.is_loaded(), "and what was half built is never taken for a mountain")
	loads[0] = 0
	var slices := 0
	var longest := 0
	var come := 0.0
	var back := 0
	while true:
		var started := Time.get_ticks_usec()
		var done: bool = terrain.step_loading(3.0)
		longest = maxi(longest, Time.get_ticks_usec() - started)
		slices += 1
		if done or slices > 5000:
			break
		var now: float = terrain.get_load_progress()
		if now < come or now > 1.0:
			back += 1
		come = now
	_expect(slices > 10 and slices < 5000, "a loading in slices takes many of them (%d, the longest %d ms)" % [slices, longest / 1000])
	_expect(back == 0 and come > 0.5, "and says how far it is, always further (to %d %%)" % int(come * 100.0))
	_expect(loads[0] == 1 and terrain.current_mountain == MOUNTAIN and terrain.is_loaded() and terrain.get_load_progress() == 1.0, "the mountain is said to be there once")
	_same(_known(terrain), whole, "loaded in slices it is the same ground")
	_same(_built(terrain), built, "with the same meshes, trees and stones on it")
	terrain.terrain_loaded.disconnect(count)
	return true


# =============================================================================
# CHANGES
# =============================================================================

## An avalanche's slab and debris, and a hole in a crevasse's bridge
func _change(terrain: Object, share: float, defer: bool) -> void:
	var deltas := {}
	var debris := {}
	var beds := {}
	var at: Vector3 = terrain.corridor[int(terrain.corridor.size() * share)]
	var middle: Vector2i = terrain.vertex_key(Vector2(at.x, at.z))
	for z in range(-22, 22):
		for x in range(-9, 10):
			var key := middle + Vector2i(x, z)
			if z < 0:
				# With a steep edge above, and one in the middle
				deltas[key] = -1.4 - 2.0 * float((x + 30) % 3)
				beds[key] = true
			else:
				deltas[key] = 0.05 * (10 - absi(x)) + 0.9 * float((x * 7 + z * 3 + 90) % 3)
				debris[key] = deltas[key]
	terrain.apply_height_deltas(deltas, debris, beds, "Test", defer)


func _open_a_crevasse(terrain: Object) -> bool:
	if terrain.glacier == null:
		return false
	for slot in terrain.glacier.crevasses:
		var centre: Vector2 = slot.points[slot.points.size() / 2]
		if not slot.is_bridged_at(centre) or not terrain.has_terrain_at(Vector3(centre.x, 0.0, centre.y)):
			continue
		terrain.carve_crevasse_section(slot, centre, 12.0)
		slot.probed = true
		return true
	return false


## A new day on a mountain that was changed: as if it had been loaded again
func _check_undo(terrain: Object) -> bool:
	terrain.load_terrain(MOUNTAIN)
	var fresh := _known(terrain)
	var built := _built(terrain)
	var changes: Dictionary = terrain.get_changes()
	var serial: int = terrain.load_serial
	for turn in range(2):
		_change(terrain, 0.4, turn == 1)
		_expect(_open_a_crevasse(terrain), "a snow bridge falls in")
		_change(terrain, 0.45, turn == 1)
		_expect(terrain.modified and _known(terrain).hash() != fresh.hash(), "the mountain is another one")
		_expect(terrain.glacier.crevasses.any(func(slot: Object) -> bool: return slot.probed), "with a mark on the glacier")
		var told := [0]
		var count := func() -> void: told[0] += 1
		terrain.terrain_updated.connect(count)
		var started := Time.get_ticks_msec()
		if turn == 0:
			terrain.undo_changes()
		else:
			terrain.start_undoing()
			_expect(terrain.is_loading, "in slices as well")
			while not terrain.step_loading(20.0):
				_expect(not terrain.cancel_loading() and told[0] == 0, "to the end")
		terrain.terrain_updated.disconnect(count)
		_expect(told[0] == 1 and not terrain.modified and not terrain.has_pending_meshes() and terrain.load_serial == serial, "all of it is taken back in one go (%d ms)" % (Time.get_ticks_msec() - started))
		_same(_known(terrain), fresh, "what is left is the ground a fresh load gives")
		_same(_built(terrain), built, "and what stands and is drawn on it")
		_same(terrain.get_changes(), changes, "nothing of it goes into a save")
	return true


## The guidebook and the printed map are worked out once and kept. A run that was
## picked up again asks for them on ground that has changed: a new day has to
## have its own, those of the fresh mountain
func _check_printed(terrain: Object) -> bool:
	var survey: GDScript = load("res://src/systems/planning/route_survey.gd")
	# (one nobody else has asked for: the plan has its own printed at each loading)
	var maps: Object = load("res://src/systems/terrain/topo_map_generator.gd").new()
	maps.minor_contour_interval = 7.0
	var printed := func() -> Array:
		return [
			hash(survey.survey(terrain).map(func(route: Object) -> PackedVector3Array: return route.line)),
			hash(maps.get_terrain_image(terrain, Vector2i(200, 200)).get_data()),
		]
	terrain.load_terrain(MOUNTAIN)
	var at: Vector3 = terrain.corridor[int(terrain.corridor.size() * 0.4)]
	# (deeper than from one bold contour line to the next: a small map has no others)
	terrain.edit_heights(Vector2(at.x, at.z), 30.0, func(p: Vector2) -> float: return -maps.major_contour_interval - 5.0 if posmod(int(p.x), 4) == 0 else 0.0, "Test")
	var changed: Array = printed.call()
	terrain.undo_changes()
	var after: Array = printed.call()
	terrain.load_terrain(MOUNTAIN)
	var fresh: Array = printed.call()
	_expect(changed[0] != fresh[0] and changed[1] != fresh[1], "deep trenches show in the guidebook and on the map")
	_expect(after == fresh, "and are in neither of them on a new day (%s, %s)" % [after, fresh])
	return true


## The same change to ground nobody has been to and to ground that is known in
## every detail, at once and bit by bit, and put back from a save
func _check_edits(terrain: Object) -> bool:
	var ways := []
	var saves := []
	for way in range(4):
		terrain.load_terrain(MOUNTAIN)
		if way == 1 or way == 3:
			for coords in terrain.chunks:
				terrain.ensure_analysed(coords)
		if way < 3:
			_change(terrain, 0.35, way == 2)
			_open_a_crevasse(terrain)
			_change(terrain, 0.38, way == 2)
			# A second cut into the first
			terrain.edit_heights(Vector2(terrain.corridor[terrain.corridor.size() / 3].x, terrain.corridor[terrain.corridor.size() / 3].z), 7.0, func(_p: Vector2) -> float: return -1.5, "Test", way == 2)
			if way == 2:
				_expect(terrain.has_pending_meshes(), "some of it is left for later")
		else:
			terrain.restore_changes(saves[0])
		var changes: Dictionary = terrain.get_changes()
		if way == 2:
			terrain.flush_pending_meshes()
		ways.append(_known(terrain))
		changes.erase("crevasses")
		saves.append(changes if way > 0 else terrain.get_changes())
	saves[0].erase("crevasses")
	_expect(not (saves[0]["cut"] as Array).is_empty(), "snow that was cut into goes into a save (%d vertices)" % saves[0]["cut"].size())
	_same(ways[1], ways[0], "a change to ground that is known leaves the same as one where nobody has been")
	_same(ways[2], ways[0], "nor does it matter whether it is done at once")
	_same(ways[3], ways[0], "and a mountain put back from a save is that one again")
	for way in range(1, 4):
		var what: Dictionary = saves[way]
		var same: bool = what.keys() == saves[0].keys()
		for key in what:
			same = same and _in_order(what[key]) == _in_order(saves[0][key])
		_expect(same, "way %d writes the same save" % way)

	# Where nobody has been the first reading follows the change
	terrain.load_terrain(MOUNTAIN)
	_change(terrain, 0.4, false)
	var astray := 0
	for key in terrain.get_changed_heights():
		var p: Vector2 = terrain.vertex_position(key)
		var at := Vector3(p.x, 0.0, p.y)
		var sample: Object = load("res://src/systems/terrain/terrain_grid.gd").Sample.new()
		terrain.read_ground(at, sample)
		if sample.surface != terrain.get_surface_at(at) or not is_equal_approx(sample.height, terrain.get_height_at(at)):
			astray += 1
	_expect(astray == 0, "ground that is far away shows what has come down on it (%d astray)" % astray)
	return true


## A bridge gives way under somebody: the ground is another one at once, but how
## far the cliffs are from all that lies round it is not worked out in that frame
func _check_bridge(terrain: Object) -> bool:
	terrain.load_terrain(MOUNTAIN)
	for coords in terrain.chunks:
		terrain.ensure_analysed(coords)
	_expect(_open_a_crevasse(terrain), "a snow bridge falls in")
	var middle: Vector2 = terrain.changed_area.get_center()
	var at := Vector3(middle.x, 0.0, middle.y)
	var known: Array = terrain.chunks.keys().filter(func(coords: Vector2i) -> bool: return terrain.is_analysed(coords))
	var left: int = terrain.chunks.size() - known.size()
	_expect(left >= 4 and not terrain.has_pending_meshes(), "the ground is open at once, and the cliffs round it are left for later (%d chunks)" % left)
	var cell: Object = terrain.get_cell_at(at)
	_expect(cell != null and cell.elevation == terrain.grid.heights[terrain.grid.index_at(at)] and terrain.is_analysed(terrain.chunk_coords_at(at)), "whoever asks is told how it is now")
	for _i in range(400):
		terrain.set_focus(at, Vector3.ZERO)
		terrain._process(1.0 / FRAMES)
	known = terrain.chunks.keys().filter(func(coords: Vector2i) -> bool: return terrain.is_analysed(coords))
	_expect(known.size() == terrain.chunks.size(), "and what was left is done while they are there (%d of %d chunks)" % [known.size(), terrain.chunks.size()])
	return true


# =============================================================================
# FAR AND NEAR
# =============================================================================

func _check_far_and_near(terrain: Object) -> bool:
	terrain.load_terrain(MOUNTAIN)
	_expect(terrain.generator.log == ["start"] and terrain.scatter.log == ["start"], "builders that work in steps are asked in steps (%s, %s)" % [terrain.generator.log, terrain.scatter.log])
	_expect(terrain.has_detail(terrain.chunk_coords_at(terrain.start_position)), "there is detail at the start")
	var known := 0
	for coords in terrain.chunks:
		known += int(terrain.is_analysed(coords))
	_expect(known > 0 and known < terrain.chunks.size() / 2, "only the ground round the start is known in detail (%d of %d chunks)" % [known, terrain.chunks.size()])

	_changes = 0
	var rect: Rect2 = terrain.get_ground_rect()
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var places: Array[Vector3] = [Vector3(rect.position.x, 0.0, rect.position.y), Vector3(rect.end.x - 0.01, 0.0, rect.end.y - 0.01)]
	for _i in range(1500):
		places.append(Vector3(rng.randf_range(rect.position.x, rect.end.x), 0.0, rng.randf_range(rect.position.y, rect.end.y)))
	var first: PackedByteArray = terrain.grid.surfaces.duplicate()
	var before := _answers(terrain, places)
	for coords in terrain.chunks:
		terrain.ensure_analysed(coords)
	var after := _answers(terrain, places)
	var astray := 0
	for k in range(places.size()):
		if before[k] != after[k]:
			astray += 1
	_expect(astray == 0, "height, slope, surface and all else are the same before and after somebody was there (%d of %d places astray)" % [astray, places.size()])

	# (one reading for 8 x 8 m, on ground that changes from one step to the next)
	var same := 0
	for i in range(first.size()):
		same += int(first[i] == terrain.grid.surfaces[i])
	_expect(float(same) / first.size() > 0.6, "a first reading of the surfaces is right in most places (%.1f %%)" % (100.0 * same / first.size()))
	var most := 0.0
	for kind: int in _enums.SurfaceType.values():
		most = maxf(most, absf(float(first.count(kind) - terrain.grid.surfaces.count(kind)) / first.size()))
	_expect(most < 0.03, "and has as much of each kind as there is (%.1f %% of the ground more or less at most)" % (100.0 * most))
	var overview: Object = terrain.overview
	var nodes := 0
	for node in range(overview.size()):
		var i: int = (node / overview.width * 4 + 2) * terrain.grid.width + node % overview.width * 4 + 2
		if overview.surfaces[node] != terrain.grid.surfaces[i] or overview.heights[node] != terrain.grid.heights[i]:
			nodes += 1
	_expect(nodes == 0, "the mountain seen from afar shows what is there (%d of %d nodes do not)" % [nodes, overview.size()])
	_expect(not terrain.has_terrain_at(places[0] - Vector3(1.0, 0.0, 0.0)) and terrain.get_cell_at(places[1] + Vector3(3.0, 0.0, 0.0)) == null, "beyond the edge there is no ground")
	_expect(_changes == 0, "nobody is told that the ground has changed")
	return true


## All that can be asked about some places without a cell, and what the cell says
func _answers(terrain: Object, places: Array[Vector3]) -> Array:
	var sample: Object = load("res://src/systems/terrain/terrain_grid.gd").Sample.new()
	var answers := []
	for at in places:
		var found: bool = terrain.read_ground(at, sample)
		answers.append([
			found, sample.height, sample.gradient, sample.surface, sample.on_glacier,
			terrain.has_terrain_at(at), terrain.get_height_at(at), terrain.get_slope_at(at), terrain.get_slope_direction_at(at),
			terrain.get_normal_at(at), terrain.get_surface_at(at), terrain.get_terrain_zone_at(at),
		])
	# (Now the cells: asking for one makes its whole chunk known)
	for k in range(places.size()):
		var cell: Object = terrain.get_cell_at(places[k])
		var said: Array = answers[k]
		if cell == null or cell.surface_type != said[3] or cell.surface_type != said[10] or cell.terrain_zone != said[11] or absf(cell.slope_angle - said[7]) > 0.001 \
				or not cell.normal.is_equal_approx(said[9]) or cell.is_glacier != said[4] \
				or absf(cell.distance_to_cliff - terrain.get_cliff_distance(places[k])) > 0.001 or cell.is_exit_zone != terrain.is_exit_zone_at(places[k]):
			said.append("the cell says something else")
	return answers


func _check_made_again(terrain: Object) -> bool:
	_changes = 0
	var before := _known(terrain)
	var order: Array = terrain.chunks.keys()
	var rng := RandomNumberGenerator.new()
	rng.seed = 8
	for k in range(order.size() - 1, 0, -1):
		var other := rng.randi_range(0, k)
		var held: Vector2i = order[k]
		order[k] = order[other]
		order[other] = held
	for coords in order:
		terrain.chunks[coords].go_back_to(terrain.chunks[coords].Stage.NOTHING)
	var chunk_script: GDScript = load("res://src/systems/terrain/terrain_chunk.gd")
	var pieces := 0
	for coords in order:
		# One row at a time: the time is always up
		while not chunk_script.work_on(terrain.chunks, coords, terrain.chunks[coords].Stage.ALL, terrain.surface_classifier, 0):
			pieces += 1
	_expect(pieces > order.size() * 50, "the work on a chunk can stop after any row (%d pieces)" % pieces)
	_same(_known(terrain), before, "chunks made again, in another order and in pieces, are what they were")
	_expect(_changes == 0, "which nobody has to hear of")
	return true


# =============================================================================
# THE DETAIL NEAR THE CLIMBER
# =============================================================================

func _check_ride(terrain: Object) -> bool:
	terrain.load_terrain(MOUNTAIN)
	var ready_now := {}
	var signals := [0, 0, 0]
	for coords in terrain.chunks:
		if terrain.has_detail(coords):
			ready_now[coords] = true
	terrain.chunk_ready.connect(func(coords: Vector2i) -> void:
		signals[0] += 1
		signals[2] += int(ready_now.has(coords))
		ready_now[coords] = true)
	terrain.chunk_dropped.connect(func(coords: Vector2i) -> void:
		signals[1] += 1
		signals[2] += int(not ready_now.has(coords))
		ready_now.erase(coords))
	_changes = 0
	var detail: Object = terrain._detail
	var line: PackedVector3Array = terrain.corridor

	# Standing at the top until all is there
	var frames := 0
	while frames < 4000:
		terrain.set_focus(terrain.start_position, Vector3.ZERO)
		terrain._process(1.0 / FRAMES)
		frames += 1
		if detail._next >= detail._queue.size():
			break
	var missing := 0
	for coords in terrain.chunks:
		if terrain.chunks[coords].distance_from_above(terrain.start_position) < 200.0 and not terrain.has_detail(coords):
			missing += 1
	_expect(frames < 4000 and missing == 0, "who waits at the top gets detail all round (%d frames)" % frames)

	# Down the line at riding speed
	var times := PackedInt32Array()
	var bare := 0
	var steps := 0
	var from := 0
	var along := 0.0
	var most := 0
	while from < line.size() - 1:
		var way: Vector3 = line[from + 1] - line[from]
		var length := way.length()
		if along > length:
			along -= length
			from += 1
			continue
		var at: Vector3 = line[from] + way * (along / length)
		terrain.set_focus(at, way / length * PACE)
		terrain._process(1.0 / FRAMES)
		if detail.last_usec > 100:
			times.append(detail.last_usec)
		steps += 1
		along += PACE / FRAMES
		most = maxi(most, detail._begun.size())
		# Everything a rider sees clearly has to be there already
		for ring: Vector3 in [Vector3.ZERO, Vector3(40.0, 0.0, 0.0), Vector3(-40.0, 0.0, 0.0), way / length * 80.0]:
			if terrain.has_terrain_at(at + ring) and not terrain.has_detail(terrain.chunk_coords_at(at + ring)):
				bare += 1
	times.sort()
	var usual := times[times.size() / 2]
	var nearly_all := times[int(times.size() * 0.95)]
	_expect(steps > 500 and bare == 0, "a rider always has it round them (%d of %d looks at bare ground)" % [bare, steps * 4])
	_expect(usual <= detail.BUDGET_USEC * 1.3, "in the time that is meant for it (%d frames with work, half of them under %d us, 95 %% under %d, the longest %d)" % [times.size(), usual, nearly_all, times[times.size() - 1]])
	_expect(most < 110, "and never for much more than what lies round them (%d chunks at most)" % most)
	var other_chunks := 0
	for coords in terrain.chunks:
		if ready_now.has(coords) != terrain.has_detail(coords):
			other_chunks += 1
	_expect(signals[0] > 0 and signals[1] > 0 and signals[2] == 0 and other_chunks == 0, "each chunk is said to be ready and dropped as it is (%d and %d)" % [signals[0], signals[1]])
	_expect(terrain.generator.wrong.is_empty() and terrain.scatter.wrong.is_empty(), "the builders are asked in order (%s)" % [(terrain.generator.wrong + terrain.scatter.wrong).slice(0, 3)])

	# To and fro over a seam: what was made is kept
	var there: Vector3 = terrain.corridor[terrain.corridor.size() - 1]
	for k in range(600):
		terrain.set_focus(there, Vector3.ZERO)
		terrain._process(1.0 / FRAMES)
	var dropped: int = signals[1]
	for k in range(200):
		terrain.set_focus(there + Vector3(20.0, 0.0, 0.0) * float(k / 20 % 2), Vector3.ZERO)
		terrain._process(1.0 / FRAMES)
	_expect(signals[1] == dropped, "a few steps to and fro drop nothing (%d)" % (signals[1] - dropped))
	_expect(_changes == 0, "all this while the ground has not changed for anybody")
	return true


## Somebody is put down elsewhere
func _check_jump(terrain: Object) -> bool:
	terrain.load_terrain(MOUNTAIN)
	_changes = 0
	var there: Vector3 = terrain.goal_position
	_expect(not terrain.has_detail(terrain.chunk_coords_at(there)), "at base camp there is no detail yet")
	terrain.ensure_area(there, 40.0)
	var bare := 0
	for coords in terrain.chunks:
		if terrain.chunks[coords].distance_from_above(there) <= 40.0 and not (terrain.has_detail(coords) and terrain.is_analysed(coords)):
			bare += 1
	_expect(bare == 0, "until it is asked for: then it is there at once")
	terrain.set_focus(terrain.start_position, Vector3.ZERO)
	_expect(terrain.has_detail(terrain.chunk_coords_at(terrain.start_position)), "nor does anyone who jumps stand on bare ground")
	for _i in range(200):
		terrain.set_focus(terrain.start_position, Vector3.ZERO)
		terrain._process(1.0 / FRAMES)
	_expect(not terrain.has_detail(terrain.chunk_coords_at(there)), "and what is left behind goes")
	_expect(_changes == 0, "none of which is a change of the ground")
	return true


## Before a run the start is got ready, not the place where the climber of the
## last run was left; once they are up again it is them that the detail follows
func _check_waiting(terrain: Object) -> bool:
	var climber: Node3D = _main.PlayerScene.instantiate()
	climber.process_mode = Node.PROCESS_MODE_DISABLED
	_main.world.add_child(climber)
	var wait := func(frames: int) -> void:
		terrain._detail._followed_until = 0
		for _i in range(frames):
			terrain._process(1.0 / FRAMES)
	var is_ready := func(place: Vector3) -> bool:
		return terrain.chunks.keys().all(func(coords: Vector2i) -> bool:
			return terrain.chunks[coords].distance_from_above(place) > 150.0 or terrain.has_detail(coords))

	terrain.load_terrain(MOUNTAIN)
	climber.global_position = terrain.goal_position
	_expect(not is_ready.call(terrain.start_position), "just loaded, there is detail only close to the start")
	wait.call(400)
	_expect(is_ready.call(terrain.start_position), "while somebody plans, the ground round the start is got ready")
	load("res://src/systems/high_camp.gd").place_on(terrain)
	wait.call(400)
	_expect(is_ready.call(terrain.start_position), "and stays so when the map asks where the high camp stands")
	climber.process_mode = Node.PROCESS_MODE_INHERIT
	wait.call(400)
	_expect(is_ready.call(terrain.goal_position) and not is_ready.call(terrain.start_position), "a climber who is up has it round them")
	climber.process_mode = Node.PROCESS_MODE_DISABLED
	wait.call(20)
	_expect(is_ready.call(terrain.goal_position), "and keeps it where the run has ended")
	terrain.undo_changes()
	wait.call(400)
	_expect(is_ready.call(terrain.start_position), "until the next day begins at the start")
	_locator.unregister_service("PlayerController")
	climber.queue_free()
	return true


# =============================================================================
# MAP FILES
# =============================================================================

## A mountain of three by two chunks of which one has no file
func _check_missing_chunk(terrain: Object) -> bool:
	var side := 32
	DirAccess.make_dir_recursive_absolute(DEM_PATH + DEM_ID + "/chunks")
	var gone := Vector2i(1, 0)
	for cz in range(2):
		for cx in range(3):
			if Vector2i(cx, cz) == gone:
				continue
			var file := FileAccess.open(DEM_PATH + DEM_ID + "/chunks/chunk_%d_%d.r32" % [cx, cz], FileAccess.WRITE)
			for z in range(side):
				for x in range(side):
					file.store_float(2000.0 - 1.1 * float(cz * 32 + z) + 0.2 * float(cx * 32 + x))
			file.close()
	var manifest := FileAccess.open(DEM_PATH + DEM_ID + "/manifest.json", FileAccess.WRITE)
	manifest.store_string(JSON.stringify({
		"name": "Chunk files",
		"heightmap": {"format": "r32", "resolution": side},
		"chunks": {"enabled": true, "count_x": 3, "count_z": 2, "chunk_size": 64.0, "chunk_resolution": 32},
		"start_positions": [{"x": 20.0, "z": 10.0}],
		"exit_zones": [{"x": 150.0, "z": 110.0, "radius": 12.0}],
	}))
	manifest.close()
	var usual: String = terrain.dem_loader.mountains_data_path
	terrain.dem_loader.mountains_data_path = DEM_PATH
	terrain.load_terrain(DEM_ID)
	terrain.dem_loader.mountains_data_path = usual

	_expect(terrain.is_loaded() and terrain.chunks.size() == 5 and terrain.chunk_count == Vector2i(3, 2), "a mountain with a gap is loaded (%d chunks)" % terrain.chunks.size())
	var inside := Vector3(96.0, 0.0, 30.0)
	_expect(not terrain.has_terrain_at(inside) and terrain.get_cell_at(inside) == null, "in the gap there is no ground")
	_expect(terrain.has_terrain_at(Vector3(96.0, 0.0, 70.0)) and terrain.has_terrain_at(Vector3(63.0, 0.0, 30.0)) and not terrain.has_terrain_at(Vector3(64.5, 0.0, 30.0)), "beside it there is")
	_expect(is_equal_approx(terrain.get_height_at(Vector3(20.0, 0.0, 10.0)), 2000.0 - 5.5 + 2.0) and is_equal_approx(terrain.start_position.y, 1996.5), "as high as the files say (%.2f)" % terrain.start_position.y)
	_expect(is_equal_approx(terrain.goal_radius, 12.0) and is_equal_approx(terrain.goal_position.x, 150.0), "with the camp where they put it")
	for coords in terrain.chunks:
		terrain.ensure_analysed(coords)
	var beside: Object = terrain.get_grid_cell(Vector2i(0, 0), 31, 15)
	_expect(beside != null and beside.slope_angle < 45.0, "no cliff at the edge of the gap (%.0f degrees)" % beside.slope_angle)
	_expect(not terrain.get_cells_in_radius(Vector3(64.0, terrain.get_height_at(Vector3(63.0, 0.0, 40.0)), 40.0), 10.0).is_empty() and terrain.find_nearest_exit_zone(Vector3(96.0, 1965.0, 50.0), 90.0) != null, "one can look round there as well")
	for name in DirAccess.get_files_at(DEM_PATH + DEM_ID + "/chunks"):
		DirAccess.remove_absolute(DEM_PATH + DEM_ID + "/chunks/" + name)
	DirAccess.remove_absolute(DEM_PATH + DEM_ID + "/chunks")
	DirAccess.remove_absolute(DEM_PATH + DEM_ID + "/manifest.json")
	DirAccess.remove_absolute(DEM_PATH + DEM_ID)
	DirAccess.remove_absolute(DEM_PATH)
	return true


# =============================================================================
# HELPERS
# =============================================================================

## Everything that is known about the ground, by name
func _known(terrain: Object) -> Dictionary:
	var known := {}
	for layer in ["heights", "bareness", "rubble", "cover", "debris", "beds", "cut_snow"]:
		known[layer] = hash(_in_order(terrain.grid.get(layer)))
	for coords in terrain.chunks:
		terrain.ensure_analysed(coords)
	known["surfaces"] = hash(terrain.grid.surfaces)
	for layer in ["gradients", "curvatures", "cliff_distances", "nearest_cliffs", "cliffs", "ropes", "exits", "exit_rows"]:
		var all := []
		for coords in _in_order(terrain.chunks.keys()):
			all.append(hash(_in_order(terrain.chunks[coords].get(layer)) if layer in ["cliffs", "ropes"] else terrain.chunks[coords].get(layer)))
		known[layer] = hash(all)
	terrain.overview.measure_cliffs(1 << 62)
	for layer in ["heights", "slopes", "steepest", "gradients", "surfaces", "glacier", "cliff_distance"]:
		known["overview " + layer] = hash(terrain.overview.get(layer))
	known["places"] = hash([terrain.start_position, terrain.goal_position, terrain.corridor, terrain.terrain_bounds_min, terrain.terrain_bounds_max])
	if terrain.glacier != null:
		known["crevasses"] = hash(terrain.glacier.crevasses.map(func(slot: Object) -> Array: return [slot.id, slot.collapsed, slot.probed]))
	return known


## What the real builders have put on it
func _built(terrain: Object) -> Dictionary:
	var built := {}
	var meshes := []
	for coords in _in_order(terrain.generator.chunk_meshes.keys()):
		meshes.append([coords, hash(terrain.generator.chunk_meshes[coords].mesh.surface_get_arrays(0))])
	built["meshes"] = hash(meshes)
	built["things"] = hash(terrain.scatter.objects.map(func(thing: Object) -> Array: return [thing.position, thing.kind if "kind" in thing else 0]))
	return built


## Dictionaries and lists by their keys, however they came about
func _in_order(what: Variant) -> Variant:
	if what is Dictionary:
		var keys: Array = what.keys()
		keys.sort()
		return keys.map(func(key: Variant) -> Array: return [key, what[key]])
	if what is Array or what is PackedInt32Array:
		var sorted: Variant = what.duplicate()
		sorted.sort()
		return sorted
	return what


## Two dictionaries, thing by thing
func _same(found: Dictionary, wanted: Dictionary, what: String) -> void:
	var others := []
	for key in wanted:
		if found.get(key) != wanted[key]:
			others.append(key)
	_expect(found.size() == wanted.size() and others.is_empty(), "%s%s" % [what, "" if others.is_empty() else " (not: %s)" % [others]])


func _until(condition: Callable, seconds: float) -> void:
	var end := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < end and not condition.call():
		await process_frame


func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_streaming] ok: ", what)
	else:
		_failures.append(what)
		print("[test_streaming] FAILED: ", what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	if _failures.is_empty():
		print("[test_streaming] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_streaming] FAIL: %d of %d checks" % [_failures.size(), _checks])
		for failure in _failures:
			print("[test_streaming]   - ", failure)
		quit(1)
