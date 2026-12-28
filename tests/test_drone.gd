extends SceneTree
## Headless check that the film crew's drone gives a calm picture: slow, small and
## heavy movement, like a big stabilised camera drone.
##   1. over a climber who stands still, in still air and in the strongest storm,
##      the view does not tremble and hardly wanders, and the drone stays in its place
##   2. from one shot to another it glides: gentle speed, a view that turns slowly,
##      straight to the new station without going past and back again
##   3. with a skier at 25 m/s it keeps up, keeps them in the frame and mostly in
##      sight, and does not run past them, nor hang over them, when they stop
##   4. late, missed and badly framed moments drift: the view never jumps
##   5. once a fatal event begins it lets the climber go, stops soon, not over their
##      head, and then the view rests
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_drone.gd
##
## Runs at 4x with a seeded RNG. A "-s" script is compiled before the autoloads
## exist, so autoloads and project classes are reached dynamically (see smoke_goal.gd).

const MOUNTAIN := "knife_edge"
const SPEED_UP := 4.0
## Looked for round a place so many metres down the line: the bowl
const SEARCH_AT := 240
const SEARCH_RADIUS := 60.0
## Over somebody who stands still: how far the view may be from the way it is
## slowly going (degrees), and how much of that may be quicker than about 0.4 Hz
const WANDERS := 0.25
const TREMBLES := 0.02
## The same for the drone (m)
const STAYS := 0.25
## A skier's speed (m/s), and how they gather it and stop (m/s²)
const FAST := 25.0
const SETS_OFF := 5.0
const STOPS := 8.0
## Samples a second the pictures are looked at with, and ticks a second
const RATE := 30.0
const TICKS := 60.0
## Seconds after which the drone is at its new station
const THERE := 12.0

## Looks at every picture when everything in it has been moved, and moves the
## climber who is told where to go before the drone looks where they are
class Watcher extends Node:
	var look: Callable
	var move: Callable

	func _init() -> void:
		process_priority = 1000
		process_physics_priority = -1000

	func _process(delta: float) -> void:
		look.call(delta)

	func _physics_process(delta: float) -> void:
		move.call(delta)

var _state_manager: Node = null
var _enums: Node = null
var _locator: Node = null
var _event_bus: Node = null
var _failures: Array[String] = []
var _checks := 0

var _player: Node3D = null
var _terrain: Object = null
var _weather: Node = null
var _drones: Node = null
var _drone: Node3D = null
var _eye: Camera3D = null

var _watching := false
var _pictures: Array[Dictionary] = []
## Where the drone was, tick by tick
var _places: Array[Vector3] = []
var _clock := 0.0
## The skier who is put along the slope: their way, how fast, and for how long
var _way := Vector3.ZERO
var _speed := 0.0
var _speed_wanted := 0.0
var _on_way := 0.0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	seed(20261227)
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	_event_bus = root.get_node_or_null("/root/EventBus")
	if _state_manager == null or _enums == null or _locator == null or _event_bus == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	if not await _boot_descent():
		return
	_player = _locator.get_service("PlayerController") as Node3D
	_terrain = _locator.get_service("TerrainService")
	_weather = _locator.get_service("WeatherService") as Node
	_drones = _locator.get_service("DroneService") as Node
	_drone = _drones.drone if _drones != null else null
	if _player == null or not is_instance_valid(_terrain) or _weather == null or _drone == null or not _drone.is_active:
		_finish("no player, terrain, weather or drone in the air")
		return
	_eye = _drone.drone_camera
	var run := _find_run()
	if not _expect(run != null, "found a long even snow slope"):
		_finish("")
		return
	# The shots are called here, not by the director, and the wind blows as it is told
	(_locator.get_service("CameraDirector") as Node).ai_enabled = false
	(_locator.get_service("IntentSelector") as Node).is_active = false
	(_locator.get_service("ImperfectionEngine") as Node).is_active = false
	(_locator.get_service("AvalancheSystem") as Node).trigger_scale = 0.0
	_weather.set_process(false)
	var watcher := Watcher.new()
	watcher.look = _look
	watcher.move = _move
	root.add_child(watcher)
	Engine.physics_ticks_per_second = int(60 * SPEED_UP)
	Engine.time_scale = SPEED_UP

	await _check_standing(run)
	await _check_shots(run)
	await _check_imperfection()
	_check_looking_ahead(run)
	await _check_skier(run)
	await _check_fatal(run)
	_finish("")


# =============================================================================
# CHECKS
# =============================================================================

func _check_standing(run: Object) -> void:
	for storm: bool in [false, true]:
		var weather := "in the strongest storm" if storm else "in still air"
		_blow(storm)
		_put_climber(run)
		await _seconds(0.5)
		_drones.execute_context_shot()
		_drone.reposition_to_subject()
		await _seconds(14.0)
		await _watch(14.0)
		var view := _evenly(func(picture: Dictionary) -> Vector3: return picture["view"])
		var wanders := _off_the_line(view)
		var trembles := _quicker_than_slow(view)
		_expect(wanders < WANDERS, "%s the view hardly wanders over somebody who stands still (%.2f degrees at most)" % [weather, wanders])
		_expect(trembles < TREMBLES, "and does not tremble (%.3f degrees at most)" % trembles)
		var off := _off_the_line(_places)
		var fastest := _fastest_change(_places, TICKS)
		_expect(off < STAYS and fastest < 0.2, "the drone stays in its place (%.2f m off, %.2f m/s at most)" % [off, fastest])


func _check_shots(run: Object) -> void:
	_blow(false)
	_put_climber(run)
	var shots: Dictionary = _enums.ShotIntent
	_drones.set_shot_intent(int(shots["CONTEXT"]))
	_drone.reposition_to_subject()
	await _seconds(8.0)
	var hardest := 0.0
	var turned := 0.0
	var past := 0.0
	var short := 0.0
	var still := 0.0
	for shot: String in ["COMMITMENT", "RELEASE", "TENSION", "CONTEXT", "CONSEQUENCE"]:
		_drones.set_shot_intent(int(shots[shot]))
		await _watch(THERE)
		var station: Vector3 = _drone.controller.target_position
		var nearest := INF
		for i in range(1, _places.size()):
			var away := _places[i].distance_to(station)
			nearest = minf(nearest, away)
			if nearest < 2.0:
				past = maxf(past, away - nearest)
		for i in range(1, _places.size() - 1):
			hardest = maxf(hardest, (_places[i + 1] - 2.0 * _places[i] + _places[i - 1]).length() * TICKS * TICKS)
		short = maxf(short, _drone.global_position.distance_to(station))
		still = maxf(still, _drone.velocity.length())
		turned = maxf(turned, _fastest_change(_evenly(func(picture: Dictionary) -> Vector3: return picture["view"])))
	_expect(hardest < 6.0, "from shot to shot the drone gathers speed and slows down gently (%.1f m/s² at most)" % hardest)
	_expect(turned < 8.0, "and the view turns slowly (%.1f degrees a second at most)" % turned)
	_expect(short < 1.0 and still < 0.4, "%.0f seconds later it is there and at rest (%.2f m off, %.2f m/s)" % [THERE, short, still])
	_expect(past < 0.3, "and from when it is nearly there it does not swing past (%.2f m)" % past)


## Everything the operator may get wrong, one after the other and all at once
func _check_imperfection() -> void:
	var engine: Object = _locator.get_service("ImperfectionEngine")
	var kinds: Array = engine.ImperfectionType.values()
	var turned := 0.0
	for kind: int in kinds:
		engine.force_imperfection(kind, 0.3)
		await _watch(1.0)
		turned = maxf(turned, _fastest_change(_evenly(func(picture: Dictionary) -> Vector3: return picture["view"])))
	_eye.add_framing_offset(Vector2(0.15, -0.15))
	await _watch(1.0)
	turned = maxf(turned, _fastest_change(_evenly(func(picture: Dictionary) -> Vector3: return picture["view"])))
	_expect(turned > 0.01 and turned < 3.0, "a moment missed, met late or badly framed is a slow drift of the view (%.2f degrees a second at most)" % turned)
	await _watch(5.0)
	_expect(_eye._slow_for <= 0.0 and _eye._framing_for <= 0.0, "and passes")


## Where the drone looks for a clear view of a skier who will be there in a moment:
## where a slope eases off, straight on is below the snow, and they are not
func _check_looking_ahead(run: Object) -> void:
	_blow(false)
	_put_climber(run)
	var at := _player.global_position
	var gone := _flat(run.slope_direction) * 20.0
	gone.y = float(_terrain.get_height_at(at + gone)) - 3.0 - at.y
	var over := at + gone + Vector3(0.0, 23.0, 0.0) - gone.normalized() * 5.0
	_expect(_drone.controller._can_see_subject_from(over, gone), "a slope that eases off ahead does not hide the skier from the drone")


func _check_skier(run: Object) -> void:
	for storm: bool in [false, true]:
		_blow(storm)
		_put_climber(run)
		_drones.execute_context_shot()
		_drone.reposition_to_subject()
		await _seconds(1.0)
		_set_off(run)
		await _seconds(FAST / SETS_OFF)
		await _watch(8.0)
		var out := 0
		var seen := 0
		var furthest := 0.0
		for picture in _pictures:
			out += 0 if picture["framed"] else 1
			seen += 1 if picture["seen"] else 0
			furthest = maxf(furthest, picture["apart"])
		var turns := _fastest_change(_evenly(func(picture: Dictionary) -> Vector3: return picture["view"]))
		var weather := "in a storm" if storm else "in still air"
		_expect(_player.velocity.length() > FAST * 0.8 and _pictures.size() > 30, "%s, a skier at %.0f m/s" % [weather, _player.velocity.length()])
		_expect(out == 0, "is in the frame all the time (out of it in %d of %d pictures)" % [out, _pictures.size()])
		_expect(furthest < 80.0, "with the drone keeping up (%.0f m away at most)" % furthest)
		_expect(seen * 5 > _pictures.size() * 3, "and mostly nothing in between (%d%% of the time)" % (100 * seen / _pictures.size()))
		_expect(turns < 14.0, "the view follows them slowly (%.1f degrees a second at most)" % turns)

		_speed_wanted = 0.0
		await _watch(FAST / STOPS + 6.0)
		out = 0
		var steepest := 0.0
		var nearest := INF
		for picture in _pictures:
			out += 0 if picture["framed"] else 1
			steepest = maxf(steepest, picture["above"])
			nearest = minf(nearest, picture["apart"])
		_expect(out == 0 and nearest > 4.0, "when they stop, the drone does not run into them (%.0f m away at least)" % nearest)
		_expect(steepest < 78.0, "nor hang right over them (%.0f degrees up at most)" % steepest)
		_way = Vector3.ZERO


func _check_fatal(run: Object) -> void:
	# Once with a skier who stops dead against something, once with one who goes on
	for dead: bool in [true, false]:
		_blow(false)
		_put_climber(run)
		_drones._end_fatal_sequence()
		_drones.execute_context_shot()
		_drone.reposition_to_subject()
		await _seconds(1.0)
		_set_off(run)
		await _seconds(FAST / SETS_OFF + 3.0)
		var phases: Dictionary = _enums.FatalPhase
		var from := _drone.global_position
		var speed: float = _drone.velocity.length()
		_event_bus.fatal_event_started.emit(int(phases["MOMENT_OF_ERROR"]))
		_expect(_drone.let_subject_go and speed > FAST * 0.6, "a fatal event begins with the drone at %.0f m/s" % speed)
		if dead:
			_speed = 0.0
			_speed_wanted = 0.0
		await _watch(5.0)
		if dead:
			var steepest := 0.0
			for picture in _pictures:
				steepest = maxf(steepest, picture["above"])
			_expect(steepest < 62.0, "the climber stops dead and the drone does not run on over them (%.0f degrees up at most)" % steepest)
			_way = Vector3.ZERO
			continue
		var gone := 0.0
		for place in _places:
			gone = maxf(gone, place.distance_to(from))
		_expect(gone < 45.0, "the drone lets the climber go: %.0f m further at most" % gone)
	_drones.hold_position()
	_eye.lose_subject()
	await _seconds(4.0)
	await _watch(3.0)
	var turns := _fastest_change(_evenly(func(picture: Dictionary) -> Vector3: return picture["view"]))
	_expect(turns < 0.1 and _drone.velocity.length() < 0.05, "and with nobody left to look at the view rests (%.3f degrees a second)" % turns)


# =============================================================================
# WATCHING
# =============================================================================

func _watch(seconds: float) -> void:
	_pictures.clear()
	_places.clear()
	_clock = 0.0
	_watching = true
	await _seconds(seconds)
	_watching = false


## Everything in the picture has been moved: this is how it is drawn
func _look(delta: float) -> void:
	if not _watching:
		return
	_clock += delta
	var eye := _drawn(_drone) * _eye.transform
	var ahead := -eye.basis.z
	var pitch := asin(clampf(ahead.y, -1.0, 1.0))
	var yaw := atan2(-ahead.x, -ahead.z)
	# How far the picture moves sideways, not how far the compass does
	var across := 0.0
	if not _pictures.is_empty():
		var turned := wrapf(yaw - float(_pictures[-1]["yaw"]), -PI, PI)
		yaw = _pictures[-1]["yaw"] + turned
		across = (_pictures[-1]["view"] as Vector3).y + rad_to_deg(turned) * cos(pitch)
	var lean := asin(clampf(eye.basis.y.dot(ahead.cross(Vector3.UP).normalized()), -1.0, 1.0))
	var climber := _drawn(_player).origin + Vector3.UP
	var there := eye.affine_inverse() * climber
	var edge := tan(deg_to_rad(_eye.fov * 0.5)) * -there.z
	var way := eye.origin - climber
	_pictures.append({
		"t": _clock, "yaw": yaw, "apart": way.length(),
		"above": rad_to_deg(asin(clampf(way.y / maxf(way.length(), 0.01), -1.0, 1.0))),
		"framed": there.z < 0.0 and absf(there.y) < edge and absf(there.x) < edge * 16.0 / 9.0,
		"seen": _drone.controller._can_see_subject_from(eye.origin),
		"view": Vector3(rad_to_deg(pitch), across, rad_to_deg(lean)),
	})


## Where the engine draws a node
func _drawn(node: Node3D) -> Transform3D:
	if node.has_method("get_global_transform_interpolated") and node.call("is_physics_interpolated"):
		return node.call("get_global_transform_interpolated")
	return node.global_transform


## What was seen, at even steps in time: the pictures come as they like
func _evenly(what: Callable) -> Array[Vector3]:
	var steps: Array[Vector3] = []
	var next := 1
	var t := float(_pictures[0]["t"])
	while next < _pictures.size():
		while next < _pictures.size() and float(_pictures[next]["t"]) < t:
			next += 1
		if next >= _pictures.size():
			break
		var a := _pictures[next - 1]
		var b := _pictures[next]
		var share := (t - float(a["t"])) / maxf(float(b["t"]) - float(a["t"]), 0.0001)
		steps.append((what.call(a) as Vector3).lerp(what.call(b), share))
		t += 1.0 / RATE
	return steps


## The furthest from the straight line that fits best: what is left when something
## goes slowly and evenly one way is none
func _off_the_line(steps: Array[Vector3]) -> float:
	var middle := Vector3.ZERO
	for step in steps:
		middle += step / float(steps.size())
	var along := Vector3.ZERO
	var weight := 0.0
	for i in range(steps.size()):
		var x := float(i) - float(steps.size() - 1) * 0.5
		along += (steps[i] - middle) * x
		weight += x * x
	along /= maxf(weight, 0.0001)
	var most := 0.0
	for i in range(steps.size()):
		most = maxf(most, (steps[i] - middle - along * (float(i) - float(steps.size() - 1) * 0.5)).length())
	return most


## The furthest from the average of the second and a half around it
func _quicker_than_slow(steps: Array[Vector3]) -> float:
	var half := int(RATE * 0.75)
	var most := 0.0
	for i in range(half, steps.size() - half):
		var around := Vector3.ZERO
		for j in range(i - half, i + half + 1):
			around += steps[j] / float(2 * half + 1)
		most = maxf(most, (steps[i] - around).length())
	return most


## Per second
func _fastest_change(steps: Array[Vector3], rate: float = RATE) -> float:
	var most := 0.0
	for i in range(1, steps.size()):
		most = maxf(most, (steps[i] - steps[i - 1]).length() * rate)
	return most


# =============================================================================
# HELPERS
# =============================================================================

func _blow(storm: bool) -> void:
	_weather._set_wind_strength(int(_enums.WindStrength["SEVERE" if storm else "CALM"]))
	_weather.wind_speed = _weather._get_base_wind_speed()


func _put_climber(run: Object) -> void:
	_way = Vector3.ZERO
	_player.set_physics_process(true)
	var spot: Vector3 = run.position
	spot.y = float(_terrain.get_height_at(spot)) + 0.05
	_player.global_position = spot
	_player.look_at(spot + _flat(run.slope_direction), Vector3.UP)
	_player.reset_for_new_run()


## From here on the climber is put along the slope: a run as fast as this takes more
## clear snow than there is
func _set_off(run: Object) -> void:
	_player.set_physics_process(false)
	_way = _flat(run.slope_direction)
	_speed = 0.0
	_speed_wanted = FAST
	_on_way = 0.0


## A tick of that: down the slope in long turns. In a storm the wind comes in gusts too
func _move(delta: float) -> void:
	if _watching:
		_places.append(_drone.global_position)
	if int(_weather.current_wind_strength) == int(_enums.WindStrength["SEVERE"]):
		_weather.wind_speed = _weather._get_base_wind_speed() \
			* (1.0 + sin(float(Engine.get_physics_frames()) / 60.0 * 3.0) * float(_weather._get_gust_factor()))
	if _way == Vector3.ZERO:
		return
	_on_way += delta
	_speed = move_toward(_speed, _speed_wanted, (SETS_OFF if _speed_wanted > _speed else STOPS) * delta)
	var at := _player.global_position
	var down := Vector3.ZERO
	for side: Vector3 in [Vector3.RIGHT, Vector3.BACK]:
		down += side * (float(_terrain.get_height_at(at - side * 20.0)) - float(_terrain.get_height_at(at + side * 20.0)))
	if down.length() > 1.0:
		_way = _way.slerp(down.normalized(), clampf(delta * 0.4, 0.0, 1.0)).normalized()
	var next := at + _way.rotated(Vector3.UP, 0.4 * sin(_on_way * TAU / 8.0)) * _speed * 0.95 * delta
	next.y = float(_terrain.get_height_at(next)) + 0.05
	_player.velocity = (next - at) / delta
	_player.global_position = next


func _flat(direction: Vector3) -> Vector3:
	return Vector3(direction.x, 0.0, direction.z).normalized()


## A long snow slope with nothing in the way
func _find_run() -> Object:
	var snow := [
		int(_enums.SurfaceType["SNOW_FIRM"]), int(_enums.SurfaceType["SNOW_SOFT"]),
		int(_enums.SurfaceType["SNOW_PACKED"]), int(_enums.SurfaceType["SNOW_POWDER"]),
	]
	var cells: Array = _terrain.find_cells(_terrain.corridor[SEARCH_AT], SEARCH_RADIUS, func(cell: Object) -> bool:
		return cell.slope_angle >= 24.0 and cell.slope_angle <= 30.0 \
			and int(cell.surface_type) in snow and cell.distance_to_cliff > 20.0)
	for cell in cells:
		var at: Vector3 = cell.position
		var below: Object = cell
		var clear := true
		for _step in range(24):
			at += below.slope_direction * 2.0
			below = _terrain.get_cell_at(at)
			if below == null or below.slope_angle < 14.0 or below.slope_angle > 34.0 \
					or not int(below.surface_type) in snow or _is_something_in_the_way(at):
				clear = false
				break
		if clear:
			return cell
	return null


func _is_something_in_the_way(at: Vector3) -> bool:
	for obj in _terrain.scatter.get_objects_near(at, 10.0):
		if obj.collider_radius > 0.0 and obj.distance_to(Vector2(at.x, at.z)) < obj.collider_radius + 4.0:
			return true
	return false


func _boot_descent() -> bool:
	var packed: PackedScene = load("res://src/scenes/main.tscn") as PackedScene
	root.add_child(packed.instantiate())
	await _wait(3)

	var states: Dictionary = _enums.GameState
	var mountain_db: Object = _locator.get_service("MountainDatabase")
	if is_instance_valid(mountain_db):
		mountain_db.select_mountain(MOUNTAIN)
	for state in ["MOUNTAIN_SELECT", "LOADOUT_CONFIG", "PLANNING"]:
		_state_manager.transition_to(int(states[state]))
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


## Wait this many simulated seconds of physics
func _seconds(seconds: float) -> void:
	var ticks := int(ceil(seconds * Engine.physics_ticks_per_second / Engine.time_scale))
	for i in range(ticks):
		await physics_frame


func _wait(frames: int) -> void:
	for i in range(frames):
		await process_frame


func _expect(condition: bool, what: String) -> bool:
	_checks += 1
	if condition:
		print("[test_drone] ok: %s" % what)
	else:
		print("[test_drone] FAILED: %s" % what)
		_failures.append(what)
	return condition


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = 60
	if _failures.is_empty():
		print("[test_drone] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_drone] FAIL: %s" % "; ".join(_failures))
		quit(1)
