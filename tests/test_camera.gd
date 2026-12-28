extends SceneTree
## Headless check of the climber's camera over steep ground:
##   1. seated behind the climber at hundreds of places on 20-50 deg slopes,
##      looking down them, at every distance the game uses: the camera has
##      ground clearance, and no corner of its near plane is under the
##      snow (which shows the void below the terrain)
##   2. the same on the move, tick by tick, downclimbing and sliding
##   3. on and beside walls of 55 deg and more, looking any way: the camera is
##      out of the rock and not put on top of it, it still looks where the
##      player does, and where the wall takes the room behind one shoulder it
##      looks over the other
##   4. looking all the way round there: it stays out of the rock, does not go
##      through the climber, and the view does not swing
##   5. looking all the way round with a boulder or a sérac in touch: the camera
##      is not in it nor behind it, the climber can be seen
##   6. with the climber deep under an avalanche's debris: the camera is over the
##      snow all the same
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_camera.gd
##
## A "-s" script is compiled before the autoloads exist, so autoloads and
## project classes are reached dynamically (see smoke_goal.gd).

const MOUNTAIN := "knife_edge"
const SEARCH_RADIUS := 400.0
const PLACES := 600
## What the camera is asked for (PlayerCamera.GROUND_CLEARANCE is 0.35)
const MIN_CLEARANCE := 0.34
## Downclimbing, walking, sliding, skiing fast (metres behind the climber)
const DISTANCES := [4.0, 5.0, 6.5, 8.0]
const PITCHES := [-14.0, -18.0]
const NEAR_ASPECT := 16.0 / 9.0
## Looking round beside a wall: places, and ticks for the full circle
const TURNS := 40
const TURN_TICKS := 180
## Beside a block: how many of them, and ways to look
const BLOCKS := 30
const LOOKS := 24
## Climbers under the snow, and how far their feet are (3 m is the deepest burial)
const BURIED := 80
const FEET_UNDER := 2.1

var _state_manager: Node = null
var _enums: Node = null
var _locator: Node = null
var _failures: Array[String] = []
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	seed(20261226)
	_rng.seed = 20261226
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	if _state_manager == null or _enums == null or _locator == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	if not await _boot_descent():
		return
	var player: Node3D = _locator.get_service("PlayerController") as Node3D
	var terrain: Object = _locator.get_service("TerrainService")
	var pivot: Node3D = player.get_node_or_null("CameraPivot") as Node3D if player != null else null
	if pivot == null or not is_instance_valid(terrain):
		_finish("no player, camera or terrain")
		return

	# Nothing moves while the camera is seated here and there
	player.set_physics_process(false)
	pivot.set_physics_process(false)
	pivot.set_process(false)
	_check_slopes(player, pivot, terrain)
	_check_walls(player, pivot, terrain)
	_check_turning(player, pivot, terrain)
	_check_blocks(player, pivot, terrain)
	_check_buried(player, pivot, terrain)
	pivot.set_physics_process(true)
	pivot.set_process(true)
	player.set_physics_process(true)

	await _check_moving(player, pivot, terrain)
	_finish("")


# =============================================================================
# CHECKS
# =============================================================================

func _check_slopes(player: Node3D, pivot: Node3D, terrain: Object) -> void:
	var cells: Array = terrain.find_cells(player.global_position, SEARCH_RADIUS, func(cell: Object) -> bool:
		return cell.slope_angle >= 20.0 and cell.slope_angle <= 50.0 and cell.distance_to_cliff > 8.0)
	_expect(cells.size() > PLACES, "enough places on 20-50 deg slopes (%d)" % cells.size())
	if cells.is_empty():
		return
	var lowest := INF
	var lowest_corner := INF
	var usual_shoulder := true
	for i in range(PLACES):
		var cell: Object = cells[_rng.randi() % cells.size()]
		_seat(player, pivot, terrain, cell, 0.0, DISTANCES[i % DISTANCES.size()], PITCHES[(i / DISTANCES.size()) % PITCHES.size()])
		lowest = minf(lowest, _clearance(pivot.global_position, terrain))
		lowest_corner = minf(lowest_corner, _near_plane_clearance(pivot, terrain))
		if pivot.shoulder_side != 1.0 and _is_in_the_open(terrain, cell.position):
			usual_shoulder = false
	_expect(lowest >= MIN_CLEARANCE, "looking down a slope, the camera is off the ground (%.2f m at least)" % lowest)
	_expect(lowest_corner > 0.0, "its near plane is out of the snow (%.2f m at least)" % lowest_corner)
	_expect(usual_shoulder, "and in the open it stays over the same shoulder")


func _check_walls(player: Node3D, pivot: Node3D, terrain: Object) -> void:
	var cells: Array = terrain.find_cells(player.global_position, SEARCH_RADIUS, func(cell: Object) -> bool:
		return cell.slope_angle >= 55.0)
	_expect(not cells.is_empty(), "found walls of 55 deg and more (%d places)" % cells.size())
	if cells.is_empty():
		return
	var head: float = pivot.shoulder_offset.y
	var highest := -INF
	var lowest := INF
	var lowest_corner := INF
	var turned := 0.0
	var other_shoulder := 0
	for i in range(PLACES):
		var cell: Object = cells[_rng.randi() % cells.size()]
		var distance: float = DISTANCES[i % DISTANCES.size()]
		_seat(player, pivot, terrain, cell, _rng.randf_range(-PI, PI), distance, PITCHES[0])
		# Where it would be in open air, over the climber's feet
		var asked: float = head + distance * sin(deg_to_rad(-PITCHES[0]))
		highest = maxf(highest, pivot.global_position.y - player.global_position.y - asked)
		lowest = minf(lowest, _clearance(pivot.global_position, terrain))
		lowest_corner = minf(lowest_corner, _near_plane_clearance(pivot, terrain))
		var looked := Basis.from_euler(Vector3(pivot.pitch, pivot.yaw, 0.0)).z
		turned = maxf(turned, rad_to_deg(looked.angle_to(pivot.global_transform.basis.z)))
		if pivot.shoulder_side < 0.0:
			other_shoulder += 1
	_expect(lowest >= MIN_CLEARANCE, "beside a wall, the camera is not inside the mountain (%.2f m at least)" % lowest)
	_expect(lowest_corner > 0.0, "nor is its near plane (%.2f m out at least)" % lowest_corner)
	_expect(highest < 1.0, "nor is it on top (%.2f m over where it was asked to be at most)" % highest)
	_expect(turned < 30.0, "it looks where the player does (%.0f degrees off at most)" % turned)
	_expect(other_shoulder > 0 and other_shoulder < PLACES / 2,
		"now and then over the other shoulder (%d of %d places)" % [other_shoulder, PLACES])


func _check_turning(player: Node3D, pivot: Node3D, terrain: Object) -> void:
	var cells: Array = terrain.find_cells(player.global_position, SEARCH_RADIUS, func(cell: Object) -> bool:
		return cell.slope_angle >= 55.0)
	if cells.is_empty():
		return
	var lowest_corner := INF
	var swing := 0.0
	var inside := 0
	for i in range(TURNS):
		_seat(player, pivot, terrain, cells[_rng.randi() % cells.size()], _rng.randf_range(-PI, PI), pivot.default_distance, PITCHES[0])
		pivot._update_camera_position(1.0 / 60.0)
		for _t in range(TURN_TICKS):
			var before: Vector3 = pivot.global_transform.basis.z
			pivot.yaw += TAU / TURN_TICKS
			pivot._update_camera_position(1.0 / 60.0)
			lowest_corner = minf(lowest_corner, _near_plane_clearance(pivot, terrain))
			swing = maxf(swing, rad_to_deg(before.angle_to(pivot.global_transform.basis.z)))
			if _in_the_climber(player, pivot.global_position):
				inside += 1
	_expect(lowest_corner > 0.0, "looking round there, its near plane stays out of the rock (%.2f m at least)" % lowest_corner)
	_expect(swing < 30.0, "the view does not swing (%.0f degrees in a tick at most, 2 of them asked for)" % swing)
	_expect(inside <= TURNS * TURN_TICKS / 200,
		"and it goes round the climber, not through them (in them %d of %d ticks)" % [inside, TURNS * TURN_TICKS])


func _check_blocks(player: Node3D, pivot: Node3D, terrain: Object) -> void:
	var space := player.get_world_3d().direct_space_state
	var looked := 0
	var blocks := 0
	var inside := 0
	var hidden := PackedStringArray()
	for block in terrain.scatter.objects:
		if not block.hides_climber() or block.collider_radius < 1.2 or blocks >= BLOCKS:
			continue
		# Up against it, on ground one can stand on
		var out := Vector3(1.0, 0.0, 0.0).rotated(Vector3.UP, _rng.randf_range(-PI, PI))
		player.global_position = block.position + out * (block.collider_radius + 3.0)
		player.global_position.y = terrain.get_height_at(block.position + out * block.collider_radius) + 0.7
		player.move_and_collide(-out * 4.0)
		player.global_position.y = terrain.get_height_at(player.global_position) + 0.1
		if terrain.get_slope_at(player.global_position) > 30.0 or block.position.distance_to(player.global_position) > block.size:
			continue
		blocks += 1
		for look in range(LOOKS):
			player.global_rotation = Vector3(0.0, TAU * look / LOOKS, 0.0)
			pivot.pitch = deg_to_rad(PITCHES[0])
			pivot.snap_behind_player()
			looked += 1
			var point := PhysicsPointQueryParameters3D.new()
			point.position = pivot.global_position
			point.collision_mask = 1
			inside += 0 if space.intersect_point(point).is_empty() else 1
			# The helmet or a shoulder
			var seen := false
			for place: Vector3 in [Vector3(0.0, 1.75, 0.0), Vector3(-0.22, 1.45, 0.0), Vector3(0.22, 1.45, 0.0)]:
				var sight := PhysicsRayQueryParameters3D.create(player.global_transform * place, pivot.global_position, 1)
				seen = seen or space.intersect_ray(sight).is_empty()
			if not seen:
				hidden.append("%s, looking %d degrees" % [player.global_position.round(), 360 * look / LOOKS])
	_expect(blocks >= 10 and inside == 0, "with a block in touch the camera is not in it (in one %d of %d times, %d blocks)" % [inside, looked, blocks])
	_expect(hidden.is_empty(), "nor behind it: the climber can be seen%s" % (
		"" if hidden.is_empty() else " (%d times not, first at %s)" % [hidden.size(), hidden[0]]))


func _check_buried(player: Node3D, pivot: Node3D, terrain: Object) -> void:
	var cells: Array = terrain.find_cells(player.global_position, SEARCH_RADIUS, func(cell: Object) -> bool:
		return cell.slope_angle > 18.0 and cell.slope_angle < 32.0 and cell.distance_to_cliff > 40.0)
	_expect(not cells.is_empty(), "found slopes that debris comes to rest on (%d places)" % cells.size())
	if cells.is_empty():
		return
	var lowest := INF
	for i in range(BURIED):
		var cell: Object = cells[_rng.randi() % cells.size()]
		_seat(player, pivot, terrain, cell, TAU * i / BURIED, DISTANCES[0], [-18.0, -40.0, 0.0, 15.0][i % 4])
		player.global_position.y -= FEET_UNDER
		pivot.snap_behind_player()
		for k in range(60):
			pivot._follow(1.0 / 60.0)
		lowest = minf(lowest, _clearance(pivot.global_position, terrain))
	_expect(lowest > 0.1, "over a climber deep under the debris the camera is out of the snow (%.2f m at least)" % lowest)


func _check_moving(player: Node3D, pivot: Node3D, terrain: Object) -> void:
	var snow := [
		int(_enums.SurfaceType["SNOW_FIRM"]), int(_enums.SurfaceType["SNOW_SOFT"]),
		int(_enums.SurfaceType["SNOW_PACKED"]), int(_enums.SurfaceType["SNOW_POWDER"]),
	]
	var cells: Array = terrain.find_cells(player.global_position, SEARCH_RADIUS, func(cell: Object) -> bool:
		return cell.slope_angle >= 36.0 and cell.slope_angle <= 42.0 \
			and int(cell.surface_type) in snow and cell.distance_to_cliff > 20.0)
	_expect(not cells.is_empty(), "found a 36-42 deg snow slope (%d places)" % cells.size())
	if cells.is_empty():
		return
	var states: Dictionary = _enums.PlayerMovementState
	for state_name in ["DOWNCLIMBING", "SLIDING"]:
		_seat(player, pivot, terrain, cells[0], 0.0, pivot.default_distance, PITCHES[0])
		player.velocity = Vector3.ZERO
		await _ticks(30)
		if state_name == "SLIDING":
			player.start_slide(true, "test")
		Input.action_press("move_forward")
		var lowest := INF
		var lowest_corner := INF
		var seen := false
		var start: Vector3 = player.global_position
		for i in range(150):
			await physics_frame
			seen = seen or player.current_state == int(states[state_name])
			lowest = minf(lowest, _clearance(pivot.global_position, terrain))
			lowest_corner = minf(lowest_corner, _near_plane_clearance(pivot, terrain))
		Input.action_release("move_forward")
		_expect(seen and lowest >= MIN_CLEARANCE and lowest_corner > 0.0,
			"%s down %.1f m of slope, it stays that way (camera %.2f m, near plane %.2f m at least)" % [
				state_name if seen else "not " + state_name, player.global_position.distance_to(start), lowest, lowest_corner])


# =============================================================================
# HELPERS
# =============================================================================

## Stand the climber on a cell, turned [param turn] away from the fall line,
## with the camera settled behind them
func _seat(player: Node3D, pivot: Node3D, terrain: Object, cell: Object, turn: float, distance: float, pitch: float) -> void:
	var spot: Vector3 = cell.position
	spot.y = terrain.get_height_at(spot)
	var down: Vector3 = cell.slope_direction
	player.global_position = spot
	player.global_rotation = Vector3(0.0, atan2(-down.x, -down.z) + turn, 0.0)
	var usual: float = pivot.default_distance
	pivot.default_distance = distance
	pivot.pitch = deg_to_rad(pitch)
	pivot.snap_behind_player()
	pivot.default_distance = usual


## No wall and no block that would hide the climber a few steps off?
func _is_in_the_open(terrain: Object, at: Vector3) -> bool:
	for x in range(-3, 4):
		for z in range(-3, 4):
			if terrain.get_slope_at(at + Vector3(x, 0.0, z) * 2.0) >= 55.0:
				return false
	for obj in terrain.scatter.get_objects_near(at, 10.0):
		if obj.hides_climber() and obj.distance_to(Vector2(at.x, at.z)) < obj.collider_radius + 3.0:
			return false
	return true


func _clearance(point: Vector3, terrain: Object) -> float:
	return point.y - float(terrain.get_height_at(point))


## In the climber standing there, or the pack on their back
func _in_the_climber(player: Node3D, point: Vector3) -> bool:
	var at := player.global_transform.affine_inverse() * point
	if at.y < 0.0 or at.y > 1.85:
		return false
	return Vector2(at.x, at.z).length() < 0.24 \
		or (absf(at.x) < 0.2 and at.z > 0.0 and at.z < 0.45 and at.y > 0.8 and at.y < 1.65)


## Height over the ground of the lowest corner of what the camera sees first
func _near_plane_clearance(pivot: Node3D, terrain: Object) -> float:
	var camera: Camera3D = pivot.camera
	var up := camera.near * tan(deg_to_rad(camera.fov * 0.5))
	var across := up * NEAR_ASPECT
	var lowest := INF
	for x in [-across, 0.0, across]:
		for y in [-up, up]:
			lowest = minf(lowest, _clearance(camera.global_transform * Vector3(x, y, -camera.near), terrain))
	return lowest


func _boot_descent() -> bool:
	var packed: PackedScene = load("res://src/scenes/main.tscn") as PackedScene
	var main_scene: Node = packed.instantiate()
	root.add_child(main_scene)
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


func _ticks(count: int) -> void:
	for i in range(count):
		await physics_frame


func _wait(frames: int) -> void:
	for i in range(frames):
		await process_frame


func _expect(condition: bool, what: String) -> void:
	if condition:
		print("[test_camera] ok: %s" % what)
	else:
		print("[test_camera] FAILED: %s" % what)
		_failures.append(what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	if _failures.is_empty():
		print("[test_camera] PASS")
		quit(0)
	else:
		print("[test_camera] FAIL: %s" % "; ".join(_failures))
		quit(1)
