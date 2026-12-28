extends SceneTree
## Headless check that what moves is drawn moving evenly, however many pictures a
## second there are. Physics moves the climber 60 times a second; the pictures
## come when they can, and there may be none, one or three ticks between two:
##   1. walking, glissading and skiing, the camera and the climber move from one
##      picture to the next as far as the time between them says, the climber does
##      not tremble in the view, and a foot on the ground stays where it is
##   2. the view turns with every picture, not with the ticks
##   3. a climber who is put somewhere is drawn there in the same picture
##   4. nothing that is moved with the pictures, or not at all, is drawn between
##      two ticks as well
##   5. through the drone, and in a replay, it is the same
##   6. a camera that comes after something does not swing when the pictures come
##      unevenly
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_even_motion.gd
##
## Add --fixed-fps 45 (50, 75, 144) for pictures at just that rate; without it they
## come as fast as this machine makes them, up to PICTURES a second.
##
## Drawing between two ticks takes Godot 4.4 or newer. With an older one this says
## so, and checks the rest: 3, and that a run is recorded with the right times.
##
## A "-s" script is compiled before the autoloads exist, so autoloads and
## project classes are reached dynamically (see smoke_goal.gd).

const MOUNTAIN := "knife_edge"
## A slope is looked for round a place so many metres down the line: the bowl
const SEARCH_AT := 240
const SEARCH_RADIUS := 60.0
const PICTURES := 77
## Seconds each of them is watched for
const WATCHED := 2.0

## How much the speed may change from one picture to the next, against the speed.
## Drawn where physics has them they make 0.4 at 45 pictures a second and 1 at 144
const EVEN := 0.1
## Where the climber is in the picture, in pixels at 1080 lines: how far off the
## way it was going (root mean square)
const STEADY := 0.2
## Metres a foot that stands flat may go in a second, and its ankle over the sole
const STANDS := 0.02
const ANKLE := 0.105

## Looks at the picture when everything in it has been moved
class Watcher extends Node:
	var look: Callable

	func _init() -> void:
		process_priority = 1000

	func _process(delta: float) -> void:
		look.call(delta)

var _state_manager: Node = null
var _enums: Node = null
var _locator: Node = null
var _failures: Array[String] = []
var _checks := 0

## Does this Godot draw between two ticks?
var _between := false
var _main: Node = null
var _player: Node3D = null
var _pivot: Node3D = null
var _terrain: Object = null
## The picture in which the climber was put somewhere, between two ticks
var _put_in := -1
var _watching := false
var _pictures: Array[Dictionary] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	seed(20261227)
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	if _state_manager == null or _enums == null or _locator == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	Engine.max_fps = PICTURES
	if not await _boot_descent():
		return
	_player = _locator.get_service("PlayerController") as Node3D
	_terrain = _locator.get_service("TerrainService")
	_pivot = _player.get_node_or_null("CameraPivot") as Node3D if _player != null else null
	if _pivot == null or not is_instance_valid(_terrain):
		_finish("no player, camera or terrain")
		return
	var run := _find_run()
	_expect(run != null, "found a long even snow slope")
	if run == null:
		_finish("")
		return
	# A slip shakes the camera and takes a foot along, and an avalanche may come
	# down: not what is looked at
	_pivot.motion_scale = 0.0
	_player.posture.micro_slip_probability_scale = 0.0
	(_locator.get_service("AvalancheSystem") as Node).trigger_scale = 0.0
	var watcher := Watcher.new()
	watcher.look = _look
	root.add_child(watcher)

	_between = _player.has_method("get_global_transform_interpolated")
	if _between:
		_expect(get("physics_interpolation") == true, "things are drawn between two physics ticks")
		_check_who_is_between()
		for what: String in ["walking", "glissading", "skiing"]:
			await _set_off(what, run)
			await _watch(WATCHED)
			_check_even(what)
			if what == "walking":
				_check_feet()
		await _check_turning(run)
		await _check_drone(run)
		_check_coming_after()
	else:
		print("[test_even_motion] Godot %s draws nothing between two physics ticks: things are where physics has them" % Engine.get_version_info()["string"])
	await _check_jumps(run)
	await _check_replay(run)
	_finish("")


# =============================================================================
# CHECKS
# =============================================================================

## Of all that is drawn, and all that looks, only what an avalanche throws is
## moved by the ticks itself (the climber's own node is, and holds the figure)
func _check_who_is_between() -> void:
	var wrong: Array[String] = []
	var seen := 0
	for node in _main.find_children("*", "Node3D", true, false):
		if node is GeometryInstance3D or node is Camera3D:
			seen += 1
			if node.call("is_physics_interpolated"):
				wrong.append(str(_main.get_path_to(node)))
	_expect(seen > 50 and wrong.is_empty(), "nothing else is (%d things to see, wrong: %s)" % [seen, ", ".join(wrong.slice(0, 5))])
	_expect(_player.call("is_physics_interpolated"), "the climber is")
	var drone: Node3D = (_locator.get_service("DroneService") as Node).drone
	_expect(drone != null and drone.call("is_physics_interpolated"), "and so is the drone")


func _check_even(what: String) -> void:
	if not _expect(_pictures.size() > 20, "%s: %d pictures of it" % [what, _pictures.size()]):
		return
	var camera := _unevenness(_places("camera"))
	var hips := _unevenness(_places("hips"))
	_expect(camera < EVEN, "%s, the camera moves evenly (%.3f)" % [what, camera])
	# (someone on foot does sway, and drops into every step)
	_expect(hips < (EVEN * 2.0 if what == "walking" else EVEN), "%s, so does the climber (%.3f)" % [what, hips])
	var trembles := _trembling()
	_expect(trembles < STEADY, "%s, the climber does not tremble in the view (%.2f pixels)" % [what, trembles])


## Flat on the ground, between coming down on the heel and going up on the toes
func _check_feet() -> void:
	var fastest := 0.0
	var off_ground := 0.0
	var steps := 0
	for i in range(1, _pictures.size()):
		var before := _pictures[i - 1]
		var now := _pictures[i]
		for side in 2:
			if not before["flat"][side] or not now["flat"][side]:
				continue
			steps += 1
			fastest = maxf(fastest, (now["feet"][side] as Vector3).distance_to(before["feet"][side]) / float(now["delta"]))
			off_ground = maxf(off_ground, absf(float(now["over_ground"][side])))
	_expect(steps > 10 and fastest < STANDS, "a foot that stands on the ground stays there (%.3f m/s at most, in %d pictures)" % [fastest, steps])
	_expect(off_ground < 0.02, "and on it (%.0f mm off at most)" % (off_ground * 1000.0))


## Look round while skiing, by the same angle for every picture
func _check_turning(run: Object) -> void:
	await _set_off("skiing", run)
	const TURN := 0.02
	_pictures.clear()
	_watching = true
	await _wait(2)
	var from := _pictures.size()
	var gone := 0.0
	while gone < 1.0:
		_pivot.yaw += TURN
		await process_frame
		gone += root.get_process_delta_time()
	_watching = false
	var turned: Array[float] = []
	for i in range(from, _pictures.size()):
		turned.append((_pictures[i - 1]["ahead"] as Vector3).signed_angle_to(_pictures[i]["ahead"], Vector3.UP) * 1000.0)
	if not _expect(turned.size() > 10, "looking round: %d pictures of it" % turned.size()):
		return
	_expect(turned[0] > 0.5, "the view starts to turn in the very next picture (%.1f mrad)" % turned[0])
	# (the smoothing takes a moment to come up to speed)
	var steady := turned.slice(turned.size() / 2)
	_expect(steady.min() > TURN * 500.0 and steady.max() < TURN * 1500.0,
		"and turns with every one (%.1f to %.1f mrad, %.0f asked for)" % [steady.min(), steady.max(), TURN * 1000.0])


func _check_drone(run: Object) -> void:
	var drones: Node = _locator.get_service("DroneService") as Node
	await _set_off("skiing", run)
	# Its view comes round to the climber in the same time, however many pictures
	# that makes
	var eye: Camera3D = drones.drone.drone_camera
	var ends: Array[Vector3] = []
	for pictures: int in [120, 60, 15]:
		eye.look_at_position(_player.global_position + Vector3.UP.cross(_player.global_position - eye.global_position) * 0.4)
		for i in range(pictures):
			eye._update_view(1.0 / float(pictures))
		ends.append(-eye.global_transform.basis.z)
	var asked := rad_to_deg(ends[0].angle_to(_player.global_position - eye.global_position))
	var apart := rad_to_deg(maxf(ends[0].angle_to(ends[1]), ends[0].angle_to(ends[2])))
	_expect(asked < 20.0 and apart < 0.5, "the drone's view turns as fast in few pictures as in many (%.2f degrees apart, %.0f still to go)" % [apart, asked])
	drones.show_drone_view()
	drones.drone.reposition_to_subject()
	await _seconds(1.5)
	await _watch(1.0)
	drones.show_climber_view()
	var camera := _unevenness(_places("camera"))
	_expect(_pictures.size() > 20 and camera < EVEN, "the drone's camera flies evenly (%.3f)" % camera)
	var trembles := _trembling()
	_expect(trembles < STEADY, "and the climber does not tremble in its view (%.2f pixels)" % trembles)


## A camera that comes after something steady stays as far behind it all the time,
## with pictures that come as they like
func _check_coming_after() -> void:
	const RATE := 8.0
	var motion: GDScript = load("res://src/core/drawn_motion.gd") as GDScript
	var speed := Vector3(9.0, -4.0, 2.0)
	var goal := Vector3.ZERO
	var camera := goal - speed / RATE
	var off := 0.0
	for i in range(60):
		var wait: float = [0.022, 0.005, 0.05, 0.012, 0.033, 0.008][i % 6]
		goal += speed * wait
		camera = motion.come_after(camera, goal, speed * wait, RATE, wait)
		off = maxf(off, camera.distance_to(goal - speed / RATE))
	_expect(off < 0.001, "a camera does not swing when the pictures come unevenly (%.3f m at most)" % off)


## Put somewhere else in a tick, and between two of them
func _check_jumps(run: Object) -> void:
	await _set_off("skiing", run)
	await _watch(0.3)
	for in_a_tick: bool in [true, false]:
		if in_a_tick:
			await physics_frame
		else:
			await process_frame
			_put_in = Engine.get_process_frames()
		var there := _player.global_position + Vector3(9.0, 0.0, 7.0)
		there.y = float(_terrain.get_height_at(there)) + 0.05
		_player.global_position = there
		_pivot.snap_behind_player()
		_pictures.clear()
		_watching = true
		await _wait(3)
		_watching = false
		var speed: float = _player.velocity.length()
		var off := 0.0 if _pictures.size() > 1 else INF
		var view := off
		for picture in _pictures:
			off = maxf(off, (picture["hips"] as Vector3).distance_to(there + Vector3.UP * 0.8))
			view = maxf(view, (picture["camera"] as Vector3).distance_to(picture["hips"]))
		_expect(off < 1.0 + speed * 0.15, "put somewhere %s, the climber is drawn there at once (%.2f m off)" % [
			"in a tick" if in_a_tick else "between two", off])
		_expect(view < 9.0, "with the camera behind them (%.1f m)" % view)
		await _seconds(0.5)


## The run just skied, as recorded and as it is shown again
func _check_replay(run: Object) -> void:
	await _set_off("skiing", run)
	await _seconds(2.0)
	var recording: Object = (_locator.get_service("RecordingService") as Node).get_current_recording()
	var frames: Array = range(recording.frame_count()).map(func(i: int) -> Object: return recording.get_frame(i))
	# As it was recorded: speed between two frames against the speed
	var changes := 0.0
	var speeds := 0.0
	var before := Vector3.ZERO
	for i in range(frames.size() - 40, frames.size()):
		var speed: Vector3 = (frames[i].player_position - frames[i - 1].player_position) / (frames[i].timestamp - frames[i - 1].timestamp)
		if before != Vector3.ZERO:
			changes += (speed - before).length_squared() * 0.5
			speeds += speed.length_squared()
		before = speed
	var recorded := sqrt(changes / maxf(speeds, 0.001))
	_expect(recorded < EVEN, "a steady run is recorded as one (%.3f)" % recorded)

	var stage: Node3D = (load("res://src/systems/replay/replay_stage.gd") as GDScript).new()
	_main.world.add_child(stage)
	var replays: Node = _locator.get_service("ReplayPlayer") as Node
	if _expect(stage.begin(recording, _state_manager.current_run) and replays.open(recording, stage), "it can be shown again"):
		replays.seek(frames[frames.size() - 1].timestamp - 1.6)
		replays.play()
		_expect(not _between or not _player.call("is_physics_interpolated"), "with a climber who is moved with the pictures")
		await _seconds(0.4)
		await _watch(0.9)
		var climber := _unevenness(_places("hips"))
		var camera := _unevenness(_places("camera"))
		var trembles := _trembling()
		_expect(_pictures.size() > 15 and climber < EVEN * 1.5 and camera < EVEN * 1.5,
			"and is as even there (climber %.3f, camera %.3f)" % [climber, camera])
		_expect(trembles < STEADY * 2.0, "and does not tremble (%.2f pixels)" % trembles)
		replays.pause()
		stage.end()
	stage.queue_free()
	_expect(not _between or _player.call("is_physics_interpolated"), "and the climber is the game's again")


# =============================================================================
# WATCHING
# =============================================================================

func _watch(seconds: float) -> void:
	_pictures.clear()
	_watching = true
	await _seconds(seconds)
	_watching = false


## Everything in the picture has been moved: this is how it is drawn
func _look(delta: float) -> void:
	if not _watching or delta <= 0.0:
		return
	var body: Node = _player.get_node("AnimationController")
	var skeleton: Skeleton3D = body.model.skeleton
	# The figure is posed in this picture, on a node the engine draws in between
	var figure := _drawn(_player) * _player.global_transform.affine_inverse() * skeleton.global_transform
	var camera := root.get_viewport().get_camera_3d()
	var carrier := camera.get_parent() as Node3D
	var eye := _drawn(carrier) * camera.transform if carrier != null else camera.global_transform
	var hips := figure * skeleton.get_bone_global_pose(skeleton.find_bone("Hips")).origin
	var seen := eye.affine_inverse() * (_drawn(_player).origin + Vector3.UP * (1.0 + (_player.get_node("PlayerMesh") as Node3D).position.y))
	var gait: Object = body._activity
	var walks: bool = "steps" in gait and gait._walking and body.state_blend >= 1.0
	var feet: Array[Vector3] = []
	var flat: Array[bool] = []
	var over_ground: Array[float] = []
	for side in 2:
		var foot := figure * skeleton.get_bone_global_pose(skeleton.find_bone(["LeftFoot", "RightFoot"][side])).origin
		feet.append(foot)
		var phase: float = fposmod(gait.stride + 0.5 * side, 1.0) / gait._duty if walks else 1.0
		flat.append(walks and gait.steps[side].down and phase > 0.2 and phase < 0.6)
		over_ground.append((foot.y - float(_terrain.get_height_at(foot))) * cos(deg_to_rad(float(_terrain.get_slope_at(foot)))) - ANKLE)
	_pictures.append({
		"delta": delta, "camera": eye.origin, "ahead": -eye.basis.z, "hips": hips,
		"in_view": Vector3(seen.x, seen.y, 0.0) / -seen.z * 540.0 / tan(deg_to_rad(camera.fov * 0.5)),
		"feet": feet, "flat": flat, "over_ground": over_ground,
	})


## Where the engine draws a node. (One that was put somewhere in this very picture
## it draws there, but says so only in the next)
func _drawn(node: Node3D) -> Transform3D:
	if _between and node.call("is_physics_interpolated") and Engine.get_process_frames() != _put_in:
		return node.call("get_global_transform_interpolated")
	return node.global_transform


func _places(what: String) -> Array:
	return _pictures.map(func(picture: Dictionary) -> Vector3: return picture[what])


## How much the speed changes from picture to picture, against the speed: 0 for
## steps that are as long as the time they took
func _unevenness(places: Array) -> float:
	var changes := 0.0
	var speeds := 0.0
	for i in range(1, places.size() - 1):
		var before: Vector3 = (places[i] - places[i - 1]) / float(_pictures[i]["delta"])
		var after: Vector3 = (places[i + 1] - places[i]) / float(_pictures[i + 1]["delta"])
		changes += (after - before).length_squared() * 0.5
		speeds += before.length_squared()
	return sqrt(changes / maxf(speeds, 0.000001))


## Pixels the climber is off the way they were going in the picture
func _trembling() -> float:
	var places := _places("in_view")
	var total := 0.0
	for i in range(1, places.size() - 1):
		var before: float = _pictures[i]["delta"]
		var after: float = _pictures[i + 1]["delta"]
		var off: Vector3 = (places[i + 1] - places[i]) / after - (places[i] - places[i - 1]) / before
		total += (off * 0.5 * minf(before, after)).length_squared()
	return sqrt(total / maxi(places.size() - 2, 1))


# =============================================================================
# HELPERS
# =============================================================================

## A long snow slope with nothing in the way
## Looked for all the way down the line, from the first place on
func _find_run() -> Object:
	for along in range(SEARCH_AT, _terrain.corridor.size(), int(SEARCH_RADIUS)):
		var run := _find_run_near(_terrain.corridor[along])
		if run != null:
			return run
	return null


func _find_run_near(place: Vector3) -> Object:
	var snow := [
		int(_enums.SurfaceType["SNOW_FIRM"]), int(_enums.SurfaceType["SNOW_SOFT"]),
		int(_enums.SurfaceType["SNOW_PACKED"]), int(_enums.SurfaceType["SNOW_POWDER"]),
	]
	var cells: Array = _terrain.find_cells(place, SEARCH_RADIUS, func(cell: Object) -> bool:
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


## From the top of the run, down the fall line, until they are well under way
func _set_off(what: String, run: Object) -> void:
	Input.action_release("move_forward")
	var down := Vector3(run.slope_direction.x, 0.0, run.slope_direction.z).normalized()
	var spot: Vector3 = run.position
	spot.y = float(_terrain.get_height_at(spot)) + 0.05
	_player.set_footwear(int(_enums.Footwear["BOOTS"]))
	_player.global_position = spot
	_player.look_at(spot + down, Vector3.UP)
	_player.reset_for_new_run()
	await _seconds(0.7)
	match what:
		"walking":
			Input.action_press("move_forward")
		"glissading":
			_player.start_slide(false, "test")
		"skiing":
			_player.set_footwear(int(_enums.Footwear["SKIS"]))
			# (an edge that catches ends the run: see smoke_ski.gd)
			_player.ski._crash_cooldown = 600.0
			_player.ski.heading = down
	await _seconds(1.0)


func _boot_descent() -> bool:
	var packed: PackedScene = load("res://src/scenes/main.tscn") as PackedScene
	_main = packed.instantiate()
	root.add_child(_main)
	await _wait(3)

	var states: Dictionary = _enums.GameState
	var mountain_db: Object = _locator.get_service("MountainDatabase")
	if is_instance_valid(mountain_db):
		mountain_db.select_mountain(MOUNTAIN)
	for state in ["MOUNTAIN_SELECT", "LOADOUT_CONFIG", "PLANNING"]:
		_state_manager.transition_to(int(states[state]))
		await _wait(1)
	var conditions_script: GDScript = load("res://src/core/data/start_conditions.gd") as GDScript
	var gear_script: GDScript = load("res://src/core/data/gear_state.gd") as GDScript
	var conditions: Resource = conditions_script.create_moderate()
	conditions.mountain_id = MOUNTAIN
	conditions.gear_state = gear_script.create_ski_loadout()
	_state_manager.start_run(MOUNTAIN, conditions)
	_state_manager.transition_to(int(states["DESCENT"]))
	await _wait(30)
	if _state_manager.current_state != int(states["DESCENT"]):
		_finish("could not start a descent on '%s'" % MOUNTAIN)
		return false
	return true


## Seconds of the game, in pictures
func _seconds(seconds: float) -> void:
	var gone := 0.0
	while gone < seconds:
		await process_frame
		gone += root.get_process_delta_time()


func _wait(frames: int) -> void:
	for i in range(frames):
		await process_frame


func _expect(condition: bool, what: String) -> bool:
	_checks += 1
	if condition:
		print("[test_even_motion] ok: %s" % what)
	else:
		print("[test_even_motion] FAILED: %s" % what)
		_failures.append(what)
	return condition


func _finish(fatal: String) -> void:
	Input.action_release("move_forward")
	if fatal != "":
		_failures.append(fatal)
	if _failures.is_empty():
		print("[test_even_motion] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_even_motion] FAIL: %s" % "; ".join(_failures))
		quit(1)
