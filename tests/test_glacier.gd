extends SceneTree
## Headless checks for glaciers and crevasses: where the generator puts them,
## that the normal route crosses the ice safely while hardly a straight way does,
## glacier surfaces, open slots cut deep and bridges left walkable, maps, routes and scatter; then, in a live descent:
## probing finds a hidden crevasse, the collapse hazard behaves, a bridge
## gives way and the climber falls in, climbs out with axe and crampons, and
## without them is trapped until rescued.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_glacier.gd
##
## A "-s" script is compiled before the autoloads exist, so project classes
## are reached with load() and autoloads through /root (see smoke_goal.gd).

const ICE := 4
const SCREE := 8

const WITHOUT_ICE: Array[String] = ["knife_edge"]
const WITH_ICE: Array[String] = ["north_face", "the_couloir", "storm_peak", "long_way_down"]
## The mountain that is loaded, for the live part
const LIVE := "north_face"

var _enums: Node
var _locator: Node
var _state_manager: Node
var _main: Node
var _failures: Array[String] = []
var _checks := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	if _enums == null or _locator == null or _state_manager == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	_main = (load("res://src/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)
	for _i in range(4):
		await process_frame

	# Where the ice lies and how it is cut, on every mountain that has any
	var generator_script: GDScript = load("res://src/systems/terrain/procedural_mountain_generator.gd")
	var database: Object = _locator.get_service("MountainDatabase")
	for id: String in WITHOUT_ICE + WITH_ICE:
		var mountain: Object = database.get_mountain(id)
		var result: Object = generator_script.new().generate(id, mountain, mountain.chunks, 64.0, 32)
		if id in WITHOUT_ICE:
			_expect(result.glacier == null, "the beginner's mountain has no glacier")
		else:
			_check_generation(result, id)
			_check_slalom(result, id)
		await process_frame

	_main._ensure_terrain_loaded(LIVE)
	await process_frame
	var terrain: Object = _locator.get_service("TerrainService")
	var first_point: Vector2 = terrain.glacier.crevasses[0].points[0]
	var count: int = terrain.glacier.crevasses.size()
	_main._ensure_terrain_loaded("knife_edge")
	await process_frame
	_expect(terrain.glacier == null, "and none when it is loaded")
	_main._ensure_terrain_loaded(LIVE)
	await process_frame
	_expect(terrain.glacier.crevasses.size() == count and terrain.glacier.crevasses[0].points[0].distance_to(first_point) < 0.001,
		"the same mountain grows the same glacier")
	_check_surfaces(terrain, LIVE)
	_check_integration(terrain)
	await _check_live(terrain)
	_finish("")


# =============================================================================
# GENERATION
# =============================================================================

func _check_generation(result: Object, id: String) -> void:
	var glacier: Object = result.glacier
	_expect(glacier != null, "%s has a glacier" % id)
	if glacier == null:
		return
	_expect(glacier.crevasses.size() > 5 and glacier.count_open() > 0 and glacier.count_bridged() > 0,
		"%s: open and hidden crevasses (%d open, %d bridged)" % [id, glacier.count_open(), glacier.count_bridged()])
	var kinds := {}
	for c in glacier.crevasses:
		kinds[c.kind] = true
	_expect(kinds.size() == 3, "%s: transverse, marginal and a bergschrund" % id)
	_expect(glacier.ela_elevation < glacier.head_elevation and glacier.ela_elevation > glacier.snout_elevation,
		"%s: the equilibrium line lies between head and snout" % id)

	# The normal route goes over the ice, and nothing opens under it
	var corridor: PackedVector2Array = result.corridor
	var nearest := {false: INF, true: INF}
	for c in glacier.crevasses:
		for i in range(0, corridor.size(), 2):
			nearest[c.bridged] = minf(nearest[c.bridged], c.distance_to(corridor[i]) - c.width * 0.5)
	_expect(nearest[false] >= 5.0, "%s: no open crevasse within 5 m of the normal route (%.1f m)" % [id, nearest[false]])
	_expect(nearest[true] >= 3.0, "%s: and no hidden one within 3 m (%.1f m)" % [id, nearest[true]])
	var on_ice := 0
	for p in corridor:
		if glacier.weight_at(p) >= 0.5:
			on_ice += 1
	_expect(on_ice > 100, "%s: the normal route crosses the glacier (%d m)" % [id, on_ice])

	# Open slots are cut deep; bridges have only a sag
	var open_ok := true
	var bridge_ok := true
	for c in glacier.crevasses:
		var mid: Vector2 = c.points[1] if c.points.size() > 2 else c.points[0].lerp(c.points[1], 0.5)
		var ground := _height(result, mid)
		# The surface the slot cuts: midway between its two lips
		var along: Vector2 = c.direction_at(mid)
		var across := Vector2(-along.y, along.x) * (maxf(c.width * 0.5, 1.1) + 2.5)
		var above := _height(result, mid + across)
		var below := _height(result, mid - across)
		var surface := 0.5 * (above + below)
		if not c.bridged and c.width >= 1.5:
			if surface - ground < 3.0:
				open_ok = false
				print("[test_glacier] shallow open crevasse %d: surface %.1f ground %.1f" % [c.id, surface, ground])
		elif c.bridged:
			if absf(above - below) > across.length() * 1.4:
				continue  # In an icefall: steep ice either way
			if surface - ground > 1.5:
				bridge_ok = false
				print("[test_glacier] bridge %d not walkable: surface %.1f ground %.1f" % [c.id, surface, ground])
	_expect(open_ok, "%s: open crevasses are cut deep below their lips" % id)
	_expect(bridge_ok, "%s: snow bridges are walkable, with only a sag" % id)


## The rows of crevasses that shut the way: where one ends on the left the next
## ends on the right, and who goes straight on comes onto weak bridges
func _check_slalom(result: Object, id: String) -> void:
	var glacier: Object = result.glacier
	var corridor: PackedVector2Array = result.corridor
	var first := -1
	var last := 0
	for i in range(corridor.size()):
		if glacier.weight_at(corridor[i]) >= 0.5:
			first = i if first < 0 else first
			last = i
	# Straight down the ice from every place at its head to its foot
	var ways := 0
	var stopped := 0
	var weak := 0
	for off in range(-24, 25, 4):
		var a := corridor[first] + Vector2(float(off), 0.0)
		var b := corridor[last] + Vector2(float(off), 0.0)
		ways += 1
		var met := false
		var bridged := false
		for step in range(int(a.distance_to(b))):
			var p := a.lerp(b, float(step) / a.distance_to(b))
			var c: Object = glacier.crevasse_at(p, 0.0)
			if c != null:
				met = true
				bridged = bridged or (c.bridged and c.bridge_strength < 0.45)
		stopped += int(met)
		weak += int(bridged)
	_expect(stopped >= ways * 3 / 4, "%s: hardly a straight way down the ice misses all the crevasses (%d of %d meet one)" % [id, stopped, ways])
	_expect(weak >= 1, "%s: and some lead over weak bridges (%d)" % [id, weak])


## Bare ice below the equilibrium line, snow above, rubble moraines (but for the
## snow that the layout lays on the ice)
func _check_surfaces(terrain: Object, id: String) -> void:
	var result: Object = terrain.procedural_result
	var glacier: Object = terrain.glacier
	var below := 0
	var below_ice := 0
	var above := 0
	var above_snow := 0
	var scree := 0
	for i in range(result.heights.size()):
		if glacier.weights[i] < 0.5 and glacier.moraine[i] <= 1.2:
			continue
		var flat: Vector2 = result.world_min + Vector2(i % result.grid_width, i / result.grid_width) * result.cell_size
		var cell: Object = terrain.get_cell_at(Vector3(flat.x, 0.0, flat.y))
		if cell.is_glacier:
			if glacier.crevasse_at(flat, 1.2) != null or result.cover[i] != 0:
				continue
			if cell.elevation < glacier.ela_elevation:
				below += 1
				if cell.surface_type == ICE:
					below_ice += 1
			elif cell.slope_angle <= 40.0:
				above += 1
				if cell.surface_type <= 3:
					above_snow += 1
		elif glacier.moraine_at(flat) > 1.2 and cell.surface_type == SCREE:
			scree += 1
	_expect(below > 0 and float(below_ice) / float(below) > 0.9, "%s: the glacier is bare ice below the equilibrium line (%d of %d)" % [id, below_ice, below])
	_expect(above > 0 and float(above_snow) / float(above) > 0.9, "%s: snow-covered above it (%d of %d)" % [id, above_snow, above])
	_expect(scree > 50, "%s: the moraines are rubble (%d cells)" % [id, scree])
	var roped := 0
	for c in glacier.crevasses:
		var mid: Vector2 = c.points[1] if c.points.size() > 2 else c.points[0].lerp(c.points[1], 0.5)
		var cell: Object = terrain.get_cell_at(Vector3(mid.x, 0, mid.y))
		var aside: Vector2 = mid + Vector2(-c.direction_at(mid).y, c.direction_at(mid).x) * (maxf(c.width * 0.5, 1.1) + 2.5)
		var side_cell: Object = terrain.get_cell_at(Vector3(aside.x, 0, aside.y))
		if c.bridged and side_cell != null and side_cell.slope_angle <= 35.0 and cell != null and cell.requires_rope:
			roped += 1
	_expect(roped == 0, "%s: no bridge needs a rope to be walked over (%d)" % [id, roped])


## Height of the ground at a point of a layout
func _height(result: Object, p: Vector2) -> float:
	var at: Vector2 = (p - result.world_min) / result.cell_size
	var x := clampi(int(at.x), 0, result.grid_width - 2)
	var z := clampi(int(at.y), 0, result.grid_depth - 2)
	var i: int = z * result.grid_width + x
	var f := Vector2(at.x - x, at.y - z)
	return lerpf(lerpf(result.heights[i], result.heights[i + 1], f.x), lerpf(result.heights[i + result.grid_width], result.heights[i + result.grid_width + 1], f.x), f.y)


func _check_integration(terrain: Object) -> void:
	var glacier: Object = terrain.glacier
	# Nothing grows or lies on the ice; what stands on it are its own towers
	var on_ice := 0
	for obj in terrain.scatter.objects:
		var cell: Object = terrain.get_cell_at(obj.position)
		if cell != null and cell.is_glacier and obj.get_kind_name() != "serac":
			on_ice += 1
	_expect(on_ice == 0, "no trees or boulders on the ice, only séracs (%d)" % on_ice)

	# The map prints the glacier and the open crevasses, not the hidden ones
	var generator: Object = (load("res://src/systems/terrain/topo_map_generator.gd") as GDScript).new()
	var map: Object = generator.get_terrain_map(terrain)
	_expect(map.glacier_points.size() > 100, "the map tints the glacier (%d samples)" % map.glacier_points.size())
	_expect(map.crevasse_lines.size() == glacier.count_open(), "the map shows the open crevasses only (%d)" % map.crevasse_lines.size())

	# A line down the glacier knows it
	var line := PackedVector3Array()
	for p in glacier.centreline:
		line.append(Vector3(p.x, 0, p.y))
	var metrics: Object = (load("res://src/systems/planning/route_metrics.gd") as GDScript).measure(line, terrain)
	_expect(metrics.glacier_metres > 100.0, "a line down the glacier measures its glacier metres (%d m)" % roundi(metrics.glacier_metres))
	var flagged := false
	for pitch in metrics.pitches:
		if pitch.glacier:
			flagged = true
	_expect(flagged, "the topo marks its glacier pitches")
	var grade: GDScript = load("res://src/systems/planning/alpine_grade.gd")
	_expect(grade.grade_value(28.0, 0.0, 0, 0.0, 0.0, 200.0) > grade.grade_value(28.0, 0.0, 0, 0.0, 0.0, 0.0),
		"glacier travel raises the grade")


# =============================================================================
# LIVE
# =============================================================================

func _check_live(terrain: Object) -> void:
	var states: Dictionary = _enums.GameState
	var db: Object = _locator.get_service("MountainDatabase")
	db.select_mountain(LIVE, true)
	_state_manager.transition_to(int(states["MOUNTAIN_SELECT"]))
	await process_frame
	_state_manager.transition_to(int(states["LOADOUT_CONFIG"]))
	await process_frame
	_state_manager.transition_to(int(states["PLANNING"]))
	await process_frame
	var conditions: Resource = (load("res://src/core/data/start_conditions.gd") as GDScript).create_moderate()
	conditions.mountain_id = LIVE
	var run: Object = _state_manager.start_run(LIVE, conditions)
	_state_manager.transition_to(int(states["DESCENT"]))
	for _i in range(30):
		await process_frame
	var player: CharacterBody3D = _locator.get_service("PlayerController") as CharacterBody3D
	var system: Object = _locator.get_service("CrevasseSystem")
	_expect(system != null, "the crevasse system runs in a descent")
	var glacier: Object = terrain.glacier
	Engine.time_scale = 4.0

	var bridge = _gentle_crevasse(terrain, true)
	_expect(bridge != null, "a hidden crevasse on gentle ice to work with")
	if bridge == null:
		Engine.time_scale = 1.0
		return
	var mid: Vector2 = bridge.points[1] if bridge.points.size() > 2 else bridge.points[0].lerp(bridge.points[1], 0.5)
	var along: Vector2 = bridge.direction_at(mid)
	var across := Vector2(-along.y, along.x)

	# --- Probing: hollow ahead, firm behind
	var stand: Vector2 = mid + across * (bridge.width * 0.5 + 1.2)
	player.global_position = Vector3(stand.x, terrain.get_height_at(Vector3(stand.x, 0, stand.y)) + 0.3, stand.y)
	player.velocity = Vector3.ZERO
	for _f in range(10):
		await physics_frame
	player.rotation.y = atan2(across.x, across.y)  # face -across: toward the crevasse (model faces -Z)
	var found: bool = system.probe_ahead(glacier)
	_expect(found and bridge.probed, "probing finds the hidden crevasse ahead")
	var marks := _probe_marks(terrain)
	_expect(marks.size() == 1, "the shaft leaves a hole in the snow")
	var mark_at: Vector3 = marks[0].global_position if not marks.is_empty() else Vector3.ZERO
	player.rotation.y = atan2(-across.x, -across.y)
	_expect(not system.probe_ahead(glacier), "probing the other way finds firm snow")

	# --- The hazard: thin bridges go, thick ones hold, skis spread the load
	var saved_strength: float = bridge.bridge_strength
	bridge.bridge_strength = 0.2
	var thin: float = system.collapse_hazard(bridge)
	bridge.bridge_strength = 0.9
	var thick: float = system.collapse_hazard(bridge)
	var saved_footwear: int = player.footwear
	player.footwear = _enums.Footwear["SKIS"]
	var on_skis: float = system.collapse_hazard(bridge)
	player.footwear = saved_footwear
	bridge.bridge_strength = saved_strength
	_expect(thin > 0.5 and thick < 0.06, "a thin bridge goes in a second or two, a thick one holds (%.2f/s, %.3f/s)" % [thin, thick])
	_expect(on_skis < thick * 0.5, "skis spread the load (%.3f/s)" % on_skis)

	# --- A bridge gives way: the climber falls in for real
	bridge.bridge_strength = 0.0
	bridge.depth = 4.5
	var before: float = terrain.get_height_at(Vector3(mid.x, 0, mid.y))
	player.global_position = Vector3(mid.x, before + 0.3, mid.y)
	player.velocity = Vector3.ZERO
	var fell := false
	for _f in range(240):
		await physics_frame
		if not run.get_incidents_by_type("crevasse_fall").is_empty():
			fell = true
		if system.in_crevasse != null:
			break
	_expect(fell, "the bridge gives way under a walker")
	var after: float = terrain.get_height_at(Vector3(mid.x, 0, mid.y))
	_expect(before - after > 3.0, "the slot is carved open (%.1f m deeper)" % (before - after))
	_expect(system.in_crevasse == bridge, "the climber is down in the crevasse (%.1f m below the lip)" % (bridge.lip_height_at(mid) - player.global_position.y))
	var cell: Object = terrain.get_cell_at(Vector3(mid.x, 0, mid.y))
	_expect(cell != null and cell.surface_type != ICE, "the bottom is the fallen bridge's soft debris")
	_expect(mark_at.y - terrain.get_height_at(mark_at) > 0.3, "the snow that was probed is gone (%.1f m)" % (mark_at.y - terrain.get_height_at(mark_at)))
	_expect(_probe_marks(terrain).is_empty(), "and the probe hole with it: none is left over the slot")
	_expect((system.to_save()["probe_holes"] as PackedVector2Array).is_empty(), "nor in the save")

	# --- Climbing out with axe and crampons
	if system.in_crevasse == bridge and player.current_state != _enums.PlayerMovementState["INCAPACITATED"]:
		player.footwear = _enums.Footwear["CRAMPONS"]
		var bottom: Vector3 = player.global_position
		for side: float in [1.0, -1.0]:
			player.global_position = bottom
			player.velocity = Vector3.ZERO
			await _check_climb_out(terrain, system, player, bridge, across * side)
		player.global_position = bottom
		player.velocity = Vector3.ZERO
		await _check_debris_on_the_lip(terrain, system, player, bridge, across)
		_expect(not run.get_decisions_by_type("crevasse_climbed_out").is_empty(), "the climb out is in the run's history")

	await _check_falls(terrain, system, player)
	await _check_skating(system, player)
	await _check_debris_in_the_slot(terrain, system, player)
	await _check_steep_side(terrain, system, player)
	await _check_held(system, player)
	await _check_another_mountain(terrain, system, player)
	_check_marks_on_changed_ground(terrain, system)

	# --- Without axe and crampons: trapped until rescued
	var open = _gentle_crevasse(terrain, false)
	_expect(open != null, "an open crevasse to fall into")
	if open != null and GameStateManager_active():
		player.gear_state.remove_item(_enums.GearType["ICE_AXE"])
		player.gear_state.remove_item(_enums.GearType["CRAMPONS"])
		player.footwear = _enums.Footwear["BOOTS"]
		system.trapped_rescue_time = 1.5
		var omid: Vector2 = open.points[1] if open.points.size() > 2 else open.points[0].lerp(open.points[1], 0.5)
		player.global_position = Vector3(omid.x, terrain.get_height_at(Vector3(omid.x, 0, omid.y)) + 0.3, omid.y)
		player.velocity = Vector3.ZERO
		for _f in range(360):
			await physics_frame
			if run.is_complete:
				break
		_expect(run.is_complete and run.outcome == _enums.ResolutionType["RESCUE"] and run.end_cause.contains("crevasse"),
			"with nothing to climb with, the climber waits for a rescue (%s)" % run.end_cause)
	Engine.time_scale = 1.0


## Probe holes where the ground changes as an avalanche changes it: a slab
## slides off with the snow, debris comes to rest on it, or it only settles
func _check_marks_on_changed_ground(terrain: Object, system: Object) -> void:
	var line: PackedVector2Array = terrain.glacier.centreline
	var at: Vector2 = line[line.size() / 2]
	for case in [[-0.5, false, "a slab takes the probe hole in it along"], [0.15, false, "debris buries the probe hole under it"],
			[-0.15, true, "a probe hole stays on snow that only settles"]]:
		system._leave_probe_hole(at)
		var delta: float = case[0]
		terrain.edit_heights(at, 5.0, func(_p: Vector2) -> float: return delta)
		var marks := _probe_marks(terrain)
		var saved: PackedVector2Array = system.to_save()["probe_holes"]
		var kept: bool = case[1]
		_expect(marks.size() == int(kept) and saved.size() == int(kept), "%s (%d left, %d in the save)" % [case[2], marks.size(), saved.size()])
		if kept and not marks.is_empty():
			var gap: float = marks[0].global_position.y - terrain.get_height_at(marks[0].global_position)
			_expect(gap > 0.0 and gap < 0.03, "and lies on it (%.2f m above)" % gap)

	# An avalanche's ground is worked out over several frames: a save in between
	system._leave_probe_hole(at)
	var key: Vector2i = terrain.vertex_key(at)
	var slab := {}
	for z in range(-3, 4):
		for x in range(-3, 4):
			slab[key + Vector2i(x, z)] = -0.5
	terrain.apply_height_deltas(slab, {}, {}, "Test slab", true)
	_expect(terrain.has_pending_meshes() and (system.to_save()["probe_holes"] as PackedVector2Array).is_empty(), "a save made while the slab's ground is still worked out has no hole from it")
	terrain.flush_pending_meshes()
	_expect(_probe_marks(terrain).is_empty(), "and none is to be seen")


## The probe holes to be seen on the mountain (told by their mesh: Godot
## renames a second "ProbeHole" beside the first)
func _probe_marks(terrain: Object) -> Array[Node3D]:
	var marks: Array[Node3D] = []
	for node in terrain.get_children():
		if node is MeshInstance3D and node.mesh is CylinderMesh and not node.is_queued_for_deletion():
			marks.append(node)
	return marks


## Up the wall on that side, over the rounded edge and on to where one can stand
## and walk away
func _check_climb_out(terrain: Object, system: Object, player: CharacterBody3D, slot: Object, side: Vector2) -> void:
	var camera := Camera3D.new()
	root.add_child(camera)
	var above := player.global_position + Vector3.UP * 10.0
	camera.look_at_from_position(above, above + Vector3(side.x, 0.0, side.y))
	camera.make_current()
	system.start_climb(slot, Vector2(player.global_position.x, player.global_position.z), side)
	var fastest := 0.0
	var deepest := 0.0
	var last: Vector3 = player.global_position
	Input.action_press("move_forward")
	for _f in range(1500):
		await physics_frame
		if not system.climbing:
			break
		fastest = maxf(fastest, player.global_position.distance_to(last) * Engine.physics_ticks_per_second / Engine.time_scale)
		deepest = maxf(deepest, terrain.get_height_at(player.global_position) - player.global_position.y)
		last = player.global_position
	Input.action_release("move_forward")
	var out := Vector2(player.global_position.x, player.global_position.z)
	_expect(not system.climbing and slot.distance_to(out) > slot.width * 0.5,
		"axe and crampons: the climber climbs out over the lip (%.1f m from the slot)" % slot.distance_to(out))
	# (the ice falls away from the lower lip)
	_expect(player.global_position.y > slot.lip_height_at(out) - 1.0 - 0.45 * slot.distance_to(out), "and stands on the surface again")
	_expect(fastest < 0.8, "at the pace of climbing all the way (%.2f m/s at most)" % fastest)
	_expect(deepest < 0.3, "over the snow, not through it (%.2f m under it at most)" % deepest)
	var faces_in := 0
	for _f in range(60):
		await physics_frame
		if player.current_state == _enums.PlayerMovementState["DOWNCLIMBING"]:
			faces_in += 1
	var stood := Vector2(player.global_position.x, player.global_position.z)
	_expect(faces_in == 0 and stood.distance_to(out) < 0.3,
		"they stay where they were set down (%d frames on a face, %.1f m gone)" % [faces_in, stood.distance_to(out)])
	Input.action_press("move_forward")
	for _f in range(60):
		await physics_frame
	Input.action_release("move_forward")
	var gone := Vector2(player.global_position.x, player.global_position.z) - stood
	_expect(gone.dot(side) > 0.5 and system.in_crevasse == null, "and walk away from the slot (%.1f m)" % gone.dot(side))
	camera.free()


## Stand on the bridge there and have it give way (not so deep that the fall
## leaves them unable to climb)
func _fall_in(terrain: Object, system: Object, player: CharacterBody3D, slot: Object, at: Vector2) -> void:
	slot.depth = minf(slot.depth, 4.5)
	slot.bridge_strength = 5.0
	player.global_position = Vector3(at.x, terrain.get_height_at(Vector3(at.x, 0, at.y)) + 0.05, at.y)
	player.velocity = Vector3.ZERO
	player.footwear = _enums.Footwear["CRAMPONS"]
	player.change_state(_enums.PlayerMovementState["STANDING"])
	for _f in range(3):
		await physics_frame
	system.collapse_bridge(slot, at)


## Push against the wall on that side, as a player does. True when the climb starts
func _push(system: Object, player: CharacterBody3D, side: Vector2) -> bool:
	var camera := Camera3D.new()
	root.add_child(camera)
	var above := player.global_position + Vector3.UP * 10.0
	camera.look_at_from_position(above, above + Vector3(side.x, 0.0, side.y))
	camera.make_current()
	Input.action_press("move_forward")
	for _f in range(15):
		await physics_frame
		if system.climbing:
			break
	Input.action_release("move_forward")
	camera.free()
	return system.climbing


## However steep the ground reads down there, the climber falls all the way, lies
## where they land, and climbs when they push against a wall
func _check_falls(terrain: Object, system: Object, player: CharacterBody3D) -> void:
	var falls := 0
	var hung := 0
	var on_ice := 0
	var restless := 0
	var refused := 0
	for slot in terrain.glacier.crevasses:
		if falls == 6:
			break
		var at: Vector2 = slot.points[0].lerp(slot.points[1], 0.5)
		if not slot.is_bridged_at(at) or slot.width < 1.4:
			continue
		falls += 1
		await _fall_in(terrain, system, player, slot, at)
		# (two seconds: it takes one)
		for _f in range(roundi(2.0 * Engine.physics_ticks_per_second / Engine.time_scale)):
			await physics_frame
		if player.get_height_above_terrain() > 1.3:
			hung += 1
		if player.current_cell == null or player.current_cell.surface_type == ICE:
			on_ice += 1
		for _f in range(60):
			await physics_frame
			if player.current_state in [_enums.PlayerMovementState["FALLING"], _enums.PlayerMovementState["SLIDING"]]:
				restless += 1
				break
		var along: Vector2 = slot.direction_at(at)
		var side := Vector2(-along.y, along.x)
		if not await _push(system, player, side) and not await _push(system, player, -side):
			refused += 1
		system._release_climb()
	_expect(falls == 6 and hung == 0, "a climber whose bridge gives way falls to the bottom (%d of %d hang in the air)" % [hung, falls])
	_expect(on_ice == 0, "onto what is left of the bridge, not onto ice (%d on ice)" % on_ice)
	_expect(restless == 0, "and lies where they land (%d go on sliding and falling)" % restless)
	_expect(refused == 0, "pushing against a wall starts the climb (%d times it does not)" % refused)

	# (too slow a landing to do anything but be felt)
	var blows: Array[float] = []
	var listen := func(blow: float) -> void: blows.append(blow)
	player.landed.connect(listen)
	for surface in [int(_enums.SurfaceType["SNOW_SOFT"]), ICE]:
		player.current_cell.surface_type = surface
		player._on_landed(Vector3.DOWN * 4.0)
	player.landed.disconnect(listen)
	_expect(system.is_in_crevasse() and blows.size() == 2 and blows[0] > 0.5 and is_equal_approx(blows[0], blows[1]),
		"the snow of the bridge breaks the fall close to the wall too (%s of 4 m/s)" % str(blows))

	# Crampons go on only once the skis are off
	var words: Array[String] = []
	var hear := func(message: String, _seconds: float) -> void: words.append(message)
	var bus := root.get_node("EventBus")
	bus.diegetic_message.connect(hear)
	player.footwear = _enums.Footwear["SKIS"]
	player.change_state(_enums.PlayerMovementState["SKIING"])
	system._told_trapped = false
	for _f in range(3):
		await physics_frame
	bus.diegetic_message.disconnect(hear)
	player.footwear = _enums.Footwear["CRAMPONS"]
	player.change_state(_enums.PlayerMovementState["STANDING"])
	var controls: GDScript = load("res://src/systems/settings/controls_map.gd")
	var off: String = "(%s)" % controls.prompt("skis_toggle")
	_expect(words.any(func(message: String) -> bool: return message.contains(off)),
		"whoever fell in on skis is told how to get them off (%s)" % str(words))


## A spent climber's points skate: they are back at the bottom in a moment, unhurt
func _check_skating(system: Object, player: CharacterBody3D) -> void:
	var slot: Object = system.in_crevasse
	_expect(slot != null, "a climber at the bottom of a crevasse")
	if slot == null:
		return
	var flat := Vector2(player.global_position.x, player.global_position.z)
	var along: Vector2 = slot.direction_at(flat)
	var floor_height: float = player.global_position.y
	system.start_climb(slot, flat, Vector2(-along.y, along.x))
	var bones: GDScript = load("res://src/core/data/injury.gd")
	player.body_state.injuries.clear()
	player.body_state.add_injury(bones.new(_enums.InjuryType["FRACTURE"], 0.9, _enums.BodyPart["LEFT_LEG"], 0.0))
	Input.action_press("move_forward")
	for _f in range(120):
		await physics_frame
	var crawl: float = (player.global_position.y - floor_height) * Engine.physics_ticks_per_second / Engine.time_scale / 120.0
	_expect(crawl > 0.08, "a broken leg makes the climb out slow, not endless (%.2f m/s)" % crawl)
	player.body_state.injuries.clear()
	for _f in range(1500):
		await physics_frame
		if system.climb_progress > 0.6:
			break
	Input.action_release("move_forward")
	var up: float = player.global_position.y - floor_height
	system._slip_back()
	var frames := 0
	var model: Node3D = player.get_node("AnimationController").model
	var behind := 0.0
	while system.climbing and frames < 300:
		await physics_frame
		await process_frame
		frames += 1
		var hips: Vector3 = model.global_transform * model.rig.joint(&"Hips")
		behind = maxf(behind, hips.y - player.global_position.y)
	for _f in range(10):
		await physics_frame
	var down: float = player.global_position.y - floor_height
	var seconds := frames * Engine.time_scale / Engine.physics_ticks_per_second
	_expect(up > 1.5 and absf(down) < 0.8 and seconds < 4.0 and player.is_grounded and player.body_state.injuries.is_empty(),
		"a climber whose points skate is back at the bottom (from %.1f m up to %.1f m, in %.1f s)" % [up, down, seconds])
	_expect(behind > 0.5 and behind < 1.5, "and their body with them (hips %.1f m over where they are at most)" % behind)


## An avalanche fills the slot under a climber on the wall. Points that skate then
## bring them down on top of the debris, and they can start again from there
func _check_debris_in_the_slot(terrain: Object, system: Object, player: CharacterBody3D) -> void:
	var slot: Object = system.in_crevasse
	if slot == null:
		_expect(false, "a climber at the bottom of a crevasse, for the debris")
		return
	var flat := Vector2(player.global_position.x, player.global_position.z)
	var along: Vector2 = slot.direction_at(flat)
	var side := Vector2(-along.y, along.x)
	system.start_climb(slot, flat, side)
	Input.action_press("move_forward")
	for _f in range(1500):
		await physics_frame
		if system.climb_progress > 0.6:
			break
	Input.action_release("move_forward")
	terrain.edit_heights(flat, 4.0, func(_at: Vector2) -> float: return 1.2)
	system._slip_back()
	for _f in range(300):
		await physics_frame
		if not system.climbing:
			break
	var lowest := INF
	for _f in range(30):
		await physics_frame
		lowest = minf(lowest, player.global_position.y - terrain.get_height_at(player.global_position))
	_expect(not system.climbing and lowest > -0.1, "debris in the slot: they come down on top of it (%.2f m over it at least)" % lowest)
	_expect(await _push(system, player, side) or await _push(system, player, -side), "and can climb again from there")
	system._release_climb()


## Someone else has hold of the climber (an avalanche): no climbing out of its grip
func _check_held(system: Object, player: CharacterBody3D) -> void:
	_expect(system.in_crevasse != null, "a climber in a crevasse, for an avalanche to catch")
	var along: Vector2 = system.in_crevasse.direction_at(Vector2(player.global_position.x, player.global_position.z)) if system.in_crevasse != null else Vector2.UP
	var side := Vector2(-along.y, along.x)
	player.held_by = self
	_expect(not await _push(system, player, side) and not await _push(system, player, -side) and player.held_by == self,
		"held by an avalanche, a climber does not climb the wall")
	player.held_by = null


## The next mountain has no glacier: nobody is in a crevasse there
func _check_another_mountain(terrain: Object, system: Object, player: CharacterBody3D) -> void:
	_expect(player.is_in_crevasse(), "a climber in a crevasse, to be put on another mountain")
	var glacier: Object = terrain.glacier
	terrain.glacier = null
	for _f in range(2):
		await physics_frame
	_expect(not player.is_in_crevasse(), "on a mountain without a glacier they are not in it any more")
	terrain.glacier = glacier


## Where only one wall leads to a place that can be held, the climber is told
func _check_steep_side(terrain: Object, system: Object, player: CharacterBody3D) -> void:
	for slot in terrain.glacier.crevasses:
		for i in range(slot.points.size() - 1):
			var at: Vector2 = slot.points[i].lerp(slot.points[i + 1], 0.5)
			var along: Vector2 = slot.direction_at(at)
			for side: Vector2 in [Vector2(-along.y, along.x), Vector2(along.y, -along.x)]:
				if not system._leads_onto_a_face(slot, at, side) or system._leads_onto_a_face(slot, at, -side):
					continue
				if slot.is_bridged_at(at):
					await _fall_in(terrain, system, player, slot, at)
				else:
					player.global_position = Vector3(at.x, terrain.get_height_at(Vector3(at.x, 0, at.y)) + 0.1, at.y)
					player.velocity = Vector3.ZERO
				for _f in range(60):
					await physics_frame
				# (the slot is open now, and its edge may lie differently)
				if system.in_crevasse != slot or not system._leads_onto_a_face(slot, at, side) or system._leads_onto_a_face(slot, at, -side):
					continue
				var steep: bool = await _push(system, player, side)
				var other: bool = await _push(system, player, -side)
				system._release_climb()
				_expect(not steep and other, "where one wall leads onto a face, the climber takes the other")
				return
	_expect(false, "a crevasse with a face above one wall only")


## An avalanche leaves its debris on the lip while the climber is on the wall:
## they come out on top of it
func _check_debris_on_the_lip(terrain: Object, system: Object, player: CharacterBody3D, slot: Object, side: Vector2) -> void:
	system.start_climb(slot, Vector2(player.global_position.x, player.global_position.z), side)
	var footing: Vector3 = system._way[-1]
	terrain.edit_heights(Vector2(footing.x, footing.z), 3.0, func(_at: Vector2) -> float: return 2.0)
	Input.action_press("move_forward")
	for _f in range(1500):
		await physics_frame
		if not system.climbing:
			break
	Input.action_release("move_forward")
	var lowest := INF
	for _f in range(60):
		await physics_frame
		lowest = minf(lowest, player.global_position.y - terrain.get_height_at(player.global_position))
	_expect(not system.climbing and lowest > -0.1, "debris on the lip: they come out on top of it (%.2f m over the snow at least)" % lowest)


func GameStateManager_active() -> bool:
	return _state_manager.is_run_active()


## A crevasse (bridged or open) whose surroundings are gentle enough to stand on
func _gentle_crevasse(terrain: Object, bridged: bool):
	var glacier: Object = terrain.glacier
	for c in glacier.crevasses:
		if c.bridged != bridged or c.width < 1.4 or c.length() < 8.0:
			continue
		var mid: Vector2 = c.points[1] if c.points.size() > 2 else c.points[0].lerp(c.points[1], 0.5)
		var along: Vector2 = c.direction_at(mid)
		var across := Vector2(-along.y, along.x)
		var ok := true
		for side in [-1.0, 1.0]:
			var p: Vector2 = mid + across * side * (c.width * 0.5 + 2.5)
			var cell: Object = terrain.get_cell_at(Vector3(p.x, 0, p.y))
			if cell == null or cell.slope_angle > 26.0 or not cell.is_glacier:
				ok = false
			elif glacier.crevasse_at(p, 0.5) != null:
				ok = false
		if ok:
			return c
	return null


# =============================================================================
# HARNESS
# =============================================================================

func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_glacier] ok: %s" % what)
	else:
		print("[test_glacier] FAILED: %s" % what)
		_failures.append(what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	Engine.time_scale = 1.0
	if _failures.is_empty():
		print("[test_glacier] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_glacier] FAIL: %d of %d: %s" % [_failures.size(), _checks, "; ".join(_failures)])
		quit(1)
