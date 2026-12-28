extends "res://tests/smoke_ski.gd"
## Headless test that the hard stretches of a mountain can be ridden cleanly with
## the keys a player has, in the running game. The skier is a plain one: looks at
## the guidebook's line a second ahead, turns the skis towards it, and skids off
## some speed, while travelling down the line, whenever they go faster than 8 m/s.
## Such a skier has to come down every couloir and every icy pitch without a fall,
## without hitting anything and without rock under the skis.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/smoke_line.gd [-- --board]
##   -- --mountain=<id> rides another mountain than "The Couloir"
##   -- --whole rides the whole line from the summit to base camp (several minutes)
##   -- --top=<m/s> lets them run faster

## ProceduralMountainGenerator.StretchKind
const COULOIR := 4
const ICY_PITCH := 9
## Slower than this under the brake, they let the skis run again (m/s below top)
const BRAKE_FOR := 2.5
## Out of the stretch, however it came to that (metres from the line)
const LOST := 25.0
const KEYS: Array[String] = ["move_left", "move_right", "move_back", "move_forward"]

var _top := 8.0
var _whole := false
var _mishap := ""


func _init() -> void:
	mountain = "the_couloir"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--mountain="):
			mountain = arg.trim_prefix("--mountain=")
		elif arg.begins_with("--top="):
			_top = arg.trim_prefix("--top=").to_float()
		elif arg == "--whole":
			_whole = true
	super()
	_label = "smoke_line"


func _run() -> void:
	seed(31415)
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	_event_bus = root.get_node_or_null("/root/EventBus")
	_event_bus.incident_recorded.connect(func(kind: String, context: Dictionary) -> void:
		if kind in ["ski_crash", "obstacle_impact"] and _mishap == "":
			_mishap = "%s (%s)" % [kind, context.get("reason", context.get("object", ""))]
	)
	if not await _boot_descent():
		return
	var player: Node3D = _locator.get_service("PlayerController") as Node3D
	var terrain: Object = _locator.get_service("TerrainService")
	var pieces: Array[Vector2i] = []
	if _whole:
		pieces.append(Vector2i(6, terrain.corridor.size() - 25))
	elif terrain.procedural_result != null:
		for stretch in terrain.procedural_result.stretches:
			if stretch.kind in [COULOIR, ICY_PITCH]:
				pieces.append(Vector2i(stretch.from_index, stretch.to_index))
	_expect(not pieces.is_empty(), "%s has hard stretches to ride (%d)" % [mountain, pieces.size()])

	Engine.physics_ticks_per_second = 240
	Engine.time_scale = 4.0
	player.posture.micro_slip_probability_scale = 0.0
	for piece in pieces:
		await _ride_line(player, terrain, piece.x, piece.y)
	_finish("")


## Down the line from one place on it to another, both in metres of the line
func _ride_line(player: Node3D, terrain: Object, from: int, to: int) -> void:
	var line: PackedVector3Array = terrain.corridor
	var at := from
	if not await _set_down_on_skis(player, terrain, line, from):
		_expect(false, "on skis at %d m of the line" % from)
		return
	# Now and then one falls at speed for no reason of the ground's (a roll in
	# SkiPhysics._check_crash). Not here; rock is looked for by itself below
	player.ski._crash_cooldown = 6000.0
	_mishap = ""
	var clock := 0.0
	var widest := 0.0
	var fastest := 0.0
	var braking := false
	var limit := float(to - from) / 1.5
	while at < to and _mishap == "" and clock < limit:
		await physics_frame
		clock += Engine.time_scale / Engine.physics_ticks_per_second
		_let_go()
		var here := _flat(player.global_position)
		while at < line.size() - 2 and here.distance_to(_flat(line[at + 1])) <= here.distance_to(_flat(line[at])) + 0.05:
			at += 1
		var off := here.distance_to(_flat(line[at]))
		var velocity := _flat(player.velocity)
		var speed := velocity.length()
		widest = maxf(widest, off)
		fastest = maxf(fastest, speed)
		if player.current_state != int(_enums.PlayerMovementState["SKIING"]):
			_mishap = _state_name(player.current_state)
		elif player.ski._rock_distance > 0.5:
			_mishap = "rock under the skis"
		elif off > LOST:
			_mishap = "lost the line"
		if _mishap != "":
			break
		var goal := _flat(line[mini(at + int(4.0 + speed), line.size() - 1)])
		var way := (goal - here).normalized()
		var drift := velocity.angle_to(way) if speed > 1.0 else 0.0
		if speed > _top and absf(drift) < 0.35:
			braking = true
		elif speed < _top - BRAKE_FOR or absf(drift) > 0.6:
			braking = false
		if braking:
			Input.action_press("move_back")
			continue
		# Round to the way on, and a little past it against the drift to the side
		var turn := _flat(player.ski.heading).angle_to(way) + clampf(drift, -0.6, 0.6) * (0.6 if speed > 2.0 else 0.0)
		if absf(turn) > 0.05:
			Input.action_press("move_right" if turn > 0.0 else "move_left", clampf(absf(turn) / 0.25, 0.3, 1.0))
		if speed < 3.0 and absf(turn) < 0.4:
			Input.action_press("move_forward")
	_let_go()
	_expect(_mishap == "" and at >= to, "%s %d to %d m ridden cleanly in %.0f s, up to %.1f m/s and %.1f m from the line%s" % [
		mountain, from, to, clock, fastest, widest, "" if at >= to else ": %s at %d m" % [_mishap if _mishap != "" else "too slow", at]])


## On the line, facing down it, and into the bindings
func _set_down_on_skis(player: Node3D, terrain: Object, line: PackedVector3Array, at: int) -> bool:
	_let_go()
	terrain.ensure_area(line[at], 60.0)
	player.global_position = line[at] + Vector3.UP * 0.1
	player.reset_for_new_run()
	player.jumped()
	var on := line[at + 8]
	player.look_at(Vector3(on.x, player.global_position.y, on.z), Vector3.UP)
	await _seconds(0.5)
	if not player.is_on_skis():
		await _tap("skis_toggle")
		await _seconds(player.gear_action_duration + 0.5)
	return player.current_state == int(_enums.PlayerMovementState["SKIING"])


func _let_go() -> void:
	for key in KEYS:
		Input.action_release(key)


func _flat(at: Vector3) -> Vector2:
	return Vector2(at.x, at.z)
