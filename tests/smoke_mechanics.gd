extends SceneTree
## Headless smoke test for the foot mechanics, played through the real game:
##   1. downclimbing a steep snow face: the climber turns to the slope, clings
##      to it and moves down it slowly, one placement at a time
##   2. crampons: F takes them off (a timed job, slower on a steep face), the
##      footing loses grip, F puts them back on
##   3. landings: a 1 m hop is nothing, a 3 m drop is a hard landing, a 6 m
##      drop breaks something
##   4. the edge of the map: walking out or thrown at it, the climber is slowed
##      down, told, and stays on the ground; set down close to it they are left
##      in peace, fallen down the steepest places there they come to rest, and
##      a rope takes them no further
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/smoke_mechanics.gd
##
## Runs at 4x (240 physics ticks/s, time_scale 4). The RNG is seeded so slips
## are repeatable. A "-s" script is compiled before the autoloads exist, so
## autoloads and project classes are reached dynamically (see smoke_goal.gd).

const MOUNTAIN := "knife_edge"
const SPEED_UP := 4.0
const SEARCH_RADIUS := 260.0
const DOWNCLIMB_SECONDS := 20.0
## How long a fall down the face at the edge may last: it can go on as a slide along
## the edge, down to level ground
const FALL_SECONDS := 60.0
## How fast the climber is thrown at the edge of the map (m/s)
const EDGE_THROW := 18.0

var _state_manager: Node = null
var _enums: Node = null
var _locator: Node = null
var _event_bus: Node = null
var _failures: Array[String] = []
var _states_seen: Dictionary = {}
var _incidents: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	seed(20261003)
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	_event_bus = root.get_node_or_null("/root/EventBus")
	if _state_manager == null or _enums == null or _locator == null or _event_bus == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	_event_bus.player_movement_changed.connect(func(_old: int, new_state: int) -> void:
		var names: Array = _enums.PlayerMovementState.keys()
		_states_seen[names[new_state]] = true
	)
	_event_bus.incident_recorded.connect(func(kind: String, _context: Dictionary) -> void:
		_incidents.append(kind)
	)

	if not await _boot_descent():
		return
	var player: Node3D = _locator.get_service("PlayerController") as Node3D
	var terrain: Object = _locator.get_service("TerrainService")
	if player == null or not is_instance_valid(terrain):
		_finish("no player or terrain")
		return

	Engine.physics_ticks_per_second = int(60 * SPEED_UP)
	Engine.time_scale = SPEED_UP

	await _check_downclimb(player, terrain)
	await _check_crampons(player)
	await _check_landings(player, terrain)
	await _check_edge(player, terrain)
	await _check_edge_rest(player, terrain)

	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = 60
	print("[smoke_mechanics] movement states seen: %s" % str(_states_seen.keys()))
	_finish("")


# =============================================================================
# DOWNCLIMBING
# =============================================================================

func _check_downclimb(player: Node3D, terrain: Object) -> void:
	var snow := [
		int(_enums.SurfaceType["SNOW_FIRM"]), int(_enums.SurfaceType["SNOW_SOFT"]),
		int(_enums.SurfaceType["SNOW_PACKED"]), int(_enums.SurfaceType["SNOW_POWDER"]),
	]
	var cells: Array = terrain.find_cells(player.global_position, SEARCH_RADIUS,
		func(cell: Object) -> bool:
			return cell.slope_angle >= 38.0 and cell.slope_angle <= 44.0 \
				and int(cell.surface_type) in snow and cell.distance_to_cliff > 15.0)
	# Prefer a spot with steep snow continuing below it, and no rock in it
	var best: Object = null
	for cell in cells:
		var goes_on := true
		var aside: Vector3 = Vector3.UP.cross(cell.slope_direction)
		for step in range(1, 6):
			for off: float in [-3.0, 0.0, 3.0]:
				var below: Object = terrain.get_cell_at(cell.position + cell.slope_direction * 2.0 * float(step) + aside * off)
				goes_on = goes_on and below != null and below.slope_angle >= 34.0 and below.slope_angle <= 46.0 and int(below.surface_type) in snow
		if goes_on:
			best = cell
			break
	_expect(best != null, "found a 38-44 deg snow face to downclimb (%d candidates)" % cells.size())
	if best == null:
		return

	var spot: Vector3 = best.position
	spot.y = terrain.get_height_at(spot) + 0.4
	player.global_position = spot
	player.velocity = Vector3.ZERO
	print("[smoke_mechanics] downclimb spot %s: slope %.1f deg, %s" % [
		spot, best.slope_angle, _enums.SurfaceType.keys()[best.surface_type]])
	await _physics_seconds(1.0)
	var downclimbing: int = _enums.PlayerMovementState["DOWNCLIMBING"]
	_expect(player.current_state == downclimbing,
		"standing on %.0f deg snow turns into downclimbing (state %s)" % [best.slope_angle, _state_name(player.current_state)])
	var footwear_names: Array = _enums.Footwear.keys()
	print("[smoke_mechanics] footwear %s, grip margin %.2f" % [footwear_names[player.footwear], player.grip_margin])

	# Hold forward with the camera looking down the fall line
	var pivot: Node = player.get_node_or_null("CameraPivot")
	var start_y: float = player.global_position.y
	var path := 0.0
	var last: Vector3 = player.global_position
	var elapsed := 0.0
	var min_contact := INF
	var max_contact := -INF
	var turned := 0.0
	var last_yaw: float = player.rotation.y
	Input.action_press("move_forward")
	while elapsed < DOWNCLIMB_SECONDS:
		await physics_frame
		elapsed += 1.0 / 60.0
		var cell: Object = terrain.get_cell_at(player.global_position)
		if cell != null and pivot != null and cell.slope_direction.length_squared() > 0.01:
			var down: Vector3 = cell.slope_direction
			pivot.yaw = atan2(-down.x, -down.z)
		path += player.global_position.distance_to(last)
		last = player.global_position
		turned += absf(wrapf(player.rotation.y - last_yaw, -PI, PI))
		last_yaw = player.rotation.y
		if player.current_state == downclimbing:
			var contact: float = player.get_height_above_terrain()
			min_contact = minf(min_contact, contact)
			max_contact = maxf(max_contact, contact)
		if player.current_state != downclimbing and elapsed > 1.0:
			break
	Input.action_release("move_forward")

	var dropped: float = start_y - player.global_position.y
	var pace: float = path / maxf(elapsed, 0.01)
	print("[smoke_mechanics] downclimbed %.1f m down (%.1f m of face) in %.1f s: %.2f m/s, contact %.2f..%.2f m, state %s" % [
		dropped, path, elapsed, pace, min_contact, max_contact, _state_name(player.current_state)])
	_expect(dropped > 2.0, "downclimbing makes progress down the face (%.1f m)" % dropped)
	_expect(pace > 0.1 and pace < 0.75, "downclimbing is slow and deliberate (%.2f m/s)" % pace)
	_expect(max_contact < 0.9 and min_contact > -0.5, "the climber stays on the face, neither floating nor sinking")
	_expect(turned < TAU, "straight down the face, the climber does not keep turning about (%.0f degrees in all)" % rad_to_deg(turned))
	_expect(not _states_seen.has("FALLING"), "a 40 deg snow face with crampons and axe does not throw the climber off")


# =============================================================================
# CRAMPONS
# =============================================================================

func _check_crampons(player: Node3D) -> void:
	var crampons: int = _enums.Footwear["CRAMPONS"]
	var boots: int = _enums.Footwear["BOOTS"]
	if player.footwear != crampons:
		_expect(false, "climber starts the descent with crampons on")
		return
	var with_points: float = player.grip_margin

	_tap("crampons_toggle")
	await physics_frame
	_expect(player.gear_action == &"crampons", "F starts taking the crampons off")
	var duration: float = player.gear_action_duration
	await _physics_seconds(duration + 0.5)
	_expect(player.footwear == boots, "crampons come off after %.1f s" % duration)
	await _physics_seconds(0.5)
	var in_boots: float = player.grip_margin
	print("[smoke_mechanics] grip margin with crampons %.2f, in boots %.2f" % [with_points, in_boots])
	_expect(in_boots < with_points - 0.15, "boots grip a steep snow face far worse than crampons")

	_tap("crampons_toggle")
	await physics_frame
	var on_time: float = player.gear_action_duration
	_expect(on_time > duration, "strapping crampons on takes longer than taking them off (%.1f s)" % on_time)
	await _physics_seconds(on_time + 0.5)
	_expect(player.footwear == crampons, "crampons back on")


# =============================================================================
# LANDINGS
# =============================================================================

func _check_landings(player: Node3D, terrain: Object) -> void:
	var start: Vector3 = terrain.start_position
	var falling: int = _enums.PlayerMovementState["FALLING"]
	var standing: int = _enums.PlayerMovementState["STANDING"]

	await _drop(player, terrain, start, 1.0)
	_expect(not _incidents.has("hard_landing") and not _incidents.has("fall_injury"), "a 1 m hop is nothing")

	_states_seen.erase("FALLING")
	await _drop(player, terrain, start, 3.0)
	_expect(_states_seen.has("FALLING"), "a 3 m drop is a fall")
	_expect(_incidents.has("hard_landing") or _incidents.has("fall_injury"), "a 3 m drop is a hard landing")
	_expect(player.current_state == standing, "back on your feet after the 3 m drop (state %s)" % _state_name(player.current_state))

	var injuries_before: int = player.body_state.injuries.size() if player.body_state else 0
	await _drop(player, terrain, start, 6.0)
	var injuries_after: int = player.body_state.injuries.size() if player.body_state else 0
	_expect(injuries_after > injuries_before, "a 6 m drop onto the summit plateau hurts (%d -> %d injuries)" % [injuries_before, injuries_after])
	_expect(player.current_state != falling, "the fall ends on landing (state %s)" % _state_name(player.current_state))


func _drop(player: Node3D, terrain: Object, at: Vector3, height: float) -> void:
	var spot := at
	spot.y = terrain.get_height_at(spot) + height
	player.global_position = spot
	player.velocity = Vector3.ZERO
	await _physics_seconds(maxf(sqrt(2.0 * height / 9.8) + 1.5, 2.0))


# =============================================================================
# THE EDGE OF THE MAP
# =============================================================================

func _check_edge(player: Node3D, terrain: Object) -> void:
	var low: Vector3 = terrain.terrain_bounds_min
	var high: Vector3 = terrain.terrain_bounds_max
	var middle: Vector3 = (low + high) * 0.5
	var said: Array[String] = []
	var listen := func(message: String, _duration: float) -> void: said.append(message)
	_event_bus.diegetic_message.connect(listen)
	var pivot: Node = player.get_node_or_null("CameraPivot")
	# This is about where the body goes. A throw into the rocks at the edge can kill,
	# and the run would be over
	var deadly: Object = _locator.get_service("FatalityDetector")
	deadly.fatal_single_injury = INF
	deadly.fatal_injury_total = INF

	for out: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
		var side: String = {Vector3.LEFT: "west", Vector3.RIGHT: "east", Vector3.FORWARD: "north", Vector3.BACK: "south"}[out]
		var along := Vector3(out.z, 0.0, -out.x)
		var half := absf(out.x) * (high.x - low.x) * 0.5 + absf(out.z) * (high.z - low.z) * 0.5
		# The gentlest ground 7 m from the edge, with nothing standing by
		var from := Vector3.INF
		var gentlest := 40.0
		for step in range(-55, 56):
			var at := middle + out * (half - 7.0) + along * float(step) * 5.0
			var slope: float = maxf(terrain.get_slope_at(at), terrain.get_slope_at(at + out * 4.0))
			if slope < gentlest and terrain.scatter.get_objects_near(at, 9.0).is_empty():
				gentlest = slope
				from = at
		if not from.is_finite():
			_expect(false, "%s: found a place at the edge" % side)
			continue

		# On foot, straight out
		# (sound again: hard landings leave a limp)
		player.body_state.injuries.clear()
		said.clear()
		player._last_message = ""
		player.global_position = Vector3(from.x, terrain.get_height_at(from) + 0.3, from.z)
		player.velocity = Vector3.ZERO
		pivot.yaw = atan2(-out.x, -out.z)
		await _physics_seconds(0.5)
		Input.action_press("move_forward")
		# (uphill this takes a while)
		for _second in range(20):
			await _physics_seconds(1.0)
			if said.any(func(message: String) -> bool: return message.contains("Turn back")):
				break
		await _physics_seconds(4.0)
		Input.action_release("move_forward")
		var left: float = half - (player.global_position - middle).dot(out)
		_expect(left > 1.0 and terrain.has_terrain_at(player.global_position) and player.get_height_above_terrain() < 1.5,
			"%s: walking out, the climber stays on the ground (%.1f m from the edge, slope %.0f deg)" % [side, left, gentlest])
		_expect(left > 6.0 or said.any(func(message: String) -> bool: return message.contains("Turn back")),
			"%s: and is told to turn back %s" % [side, str(said)])

		# Thrown at it
		var inside := from - out * 25.0
		player.global_position = Vector3(inside.x, terrain.get_height_at(inside) + 3.0, inside.z)
		player.velocity = out * EDGE_THROW + Vector3.UP * 3.0
		var nearest := INF
		for _tick in range(int(6.0 * Engine.physics_ticks_per_second / Engine.time_scale)):
			await physics_frame
			nearest = minf(nearest, half - (player.global_position - middle).dot(out))
			if player.current_state == int(_enums.PlayerMovementState["INCAPACITATED"]):
				player.body_state.injuries.clear()
				player.change_state(_enums.PlayerMovementState["STANDING"])
		_expect(nearest > 1.0 and terrain.has_terrain_at(player.global_position) and player.global_position.y > terrain.get_height_at(player.global_position) - 0.5,
			"%s: thrown at it at %.0f m/s, the climber stays on the mountain (%.1f m from the edge at the nearest)" % [side, EDGE_THROW, nearest])
		_expect(_state_manager.current_state == int(_enums.GameState["DESCENT"]), "%s: and the descent goes on" % side)
	_event_bus.diegetic_message.disconnect(listen)


## Whoever an avalanche leaves on the very edge is not pushed back up the slope,
## and where the ground falls away over the edge a fall ends in holding on: not
## out in the air, not under the ground, and not in one tumble after another
func _check_edge_rest(player: Node3D, terrain: Object) -> void:
	var low: Vector3 = terrain.terrain_bounds_min
	var high: Vector3 = terrain.terrain_bounds_max
	var middle: Vector3 = (low + high) * 0.5
	# How steeply the ground falls outwards 3.5 m from the edge: [degrees, place, outwards]
	var places: Array[Array] = []
	for out: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
		var along := Vector3(out.z, 0.0, -out.x)
		var half := absf(out.x) * (high.x - low.x) * 0.5 + absf(out.z) * (high.z - low.z) * 0.5
		for step in range(-150, 151):
			var at := middle + out * (half - 3.5) + along * float(step) * 2.0
			var fall: float = terrain.get_height_at(at - out * 1.5) - terrain.get_height_at(at + out * 1.5)
			places.append([rad_to_deg(atan(fall / 3.0)), at, out])
	places.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var states: Dictionary = _enums.PlayerMovementState

	# Where the ground at the edge is as good as level
	var level: Array = places.filter(func(place: Array) -> bool:
		return absf(place[0]) < 12.0 and terrain.get_slope_at(place[1]) < 15.0 and terrain.scatter.get_objects_near(place[1], 6.0).is_empty()).front()
	var spot: Vector3 = level[1] + level[2] * 2.5
	player.body_state.injuries.clear()
	player.global_position = Vector3(spot.x, terrain.get_height_at(spot) + 0.1, spot.z)
	player.velocity = Vector3.ZERO
	player.change_state(states["STANDING"])
	await _physics_seconds(4.0)
	var moved := Vector2(player.global_position.x - spot.x, player.global_position.z - spot.z).length()
	_expect(moved < 0.3, "set down 1 m from the edge the climber stands still (moved %.1f m)" % moved)

	for place: Array in places.slice(0, 3):
		var at: Vector3 = place[1]
		var out: Vector3 = place[2]
		player.body_state.injuries.clear()
		player.global_position = Vector3(at.x, terrain.get_height_at(at) + 0.5, at.z)
		player.change_state(states["STANDING"])
		await physics_frame
		player.trigger_fall()
		var nearest := INF
		var rested := 0.0
		var tick := Engine.time_scale / Engine.physics_ticks_per_second
		var half := absf(out.x) * (high.x - low.x) * 0.5 + absf(out.z) * (high.z - low.z) * 0.5
		var seconds := 0.0
		while rested <= 5.0 and seconds < FALL_SECONDS:
			await physics_frame
			seconds += tick
			nearest = minf(nearest, half - (player.global_position - middle).dot(out))
			rested = rested + tick if player.current_state in [states["DOWNCLIMBING"], states["STANDING"]] else 0.0
		_expect(rested > 5.0 and nearest > 2.5 and player.get_height_above_terrain() > -0.5,
			"a fall down %.0f deg at the edge ends in holding on (for %.0f s after %.0f s, %.1f m from the edge at the nearest)" % [place[0], rested, seconds - rested, nearest])

	# The rope takes nobody over the edge either, where the face falls straight
	# towards it (along the edge one climbs down past it)
	var straight: Array = places.filter(func(place: Array) -> bool:
		var out: Vector3 = place[2]
		return [0.0, 1.5, 3.0].all(func(back: float) -> bool:
			return terrain.get_cell_at(place[1] - out * back).slope_direction.dot(out) > 0.9)).front()
	var out: Vector3 = straight[2]
	var half := absf(out.x) * (high.x - low.x) * 0.5 + absf(out.z) * (high.z - low.z) * 0.5
	var top: Vector3 = straight[1] - out * 3.0
	player.global_position = Vector3(top.x, terrain.get_height_at(top), top.z)
	player.velocity = Vector3.ZERO
	player.change_state(states["ROPING"])
	var rope: Object = (load("res://src/systems/rope/rope.gd") as GDScript).new()
	rope.deploy(30.0)
	var rappel: Object = _locator.get_service("RappelController")
	rappel.jam_per_metre = 0.0
	rappel.jam_per_metre_rock = 0.0
	rappel.anchor_failure_scale = 0.0
	rappel.begin_rappel(rope, (load("res://src/systems/rope/anchor_point.gd") as GDScript).create_fixed(player.global_position))
	player.get_node("CameraPivot").yaw = atan2(-out.x, -out.z)
	Input.action_press("move_forward")
	await _physics_seconds(12.0)
	Input.action_release("move_forward")
	var left: float = half - (player.global_position - middle).dot(out)
	_expect(rappel.is_rappelling and left > 2.0 and left < 5.0, "going down over it on a rope, the climber hangs %.1f m from the edge" % left)
	_locator.get_service("RopeService").stop_rope_work()


# =============================================================================
# HARNESS
# =============================================================================

func _boot_descent() -> bool:
	var packed: PackedScene = load("res://src/scenes/main.tscn") as PackedScene
	var main_scene: Node = packed.instantiate()
	root.add_child(main_scene)
	await _wait(3)

	var states: Dictionary = _enums.GameState
	var mountain_db: Object = _locator.get_service("MountainDatabase")
	if is_instance_valid(mountain_db):
		mountain_db.select_mountain(MOUNTAIN)
	_state_manager.transition_to(int(states["MOUNTAIN_SELECT"]))
	await _wait(1)
	_state_manager.transition_to(int(states["LOADOUT_CONFIG"]))
	await _wait(1)
	_state_manager.transition_to(int(states["PLANNING"]))
	await _wait(1)
	var conditions_script: GDScript = load("res://src/core/data/start_conditions.gd") as GDScript
	var conditions: Resource = conditions_script.create_moderate()
	conditions.mountain_id = MOUNTAIN
	_state_manager.start_run(MOUNTAIN, conditions)
	_state_manager.transition_to(int(states["DESCENT"]))
	await _wait(30)
	if _state_manager.current_state != int(states["DESCENT"]):
		_finish("could not start a descent on '%s'" % MOUNTAIN)
		return false
	return true


func _tap(action: String) -> void:
	Input.action_press(action)
	await physics_frame
	await physics_frame
	Input.action_release(action)


## Wait this many simulated seconds of physics
func _physics_seconds(seconds: float) -> void:
	var ticks := int(ceil(seconds * Engine.physics_ticks_per_second / Engine.time_scale))
	for i in range(ticks):
		await physics_frame


func _wait(frames: int) -> void:
	for i in range(frames):
		await process_frame


func _state_name(state: int) -> String:
	var names: Array = _enums.PlayerMovementState.keys()
	return names[state]


func _expect(condition: bool, what: String) -> void:
	if condition:
		print("[smoke_mechanics] ok: %s" % what)
	else:
		print("[smoke_mechanics] FAILED: %s" % what)
		_failures.append(what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = 60
	if _failures.is_empty():
		print("[smoke_mechanics] PASS")
		quit(0)
	else:
		print("[smoke_mechanics] FAIL: %s" % "; ".join(_failures))
		quit(1)
