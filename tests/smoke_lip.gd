extends "res://tests/smoke_ski.gd"
## Headless test for the lips in the bowls (or with the splitboard: --board),
## ridden in the running game on "The Knife Edge":
##   1. every lip throws a rider who comes to it at 11 to 16 m/s into the air for
##      0.5 to 1.1 seconds, who then comes down on skis and rides on
##   2. slowly over its edge one keeps to the snow
##   3. who slides over it, skis still on, keeps to the snow as well
##   4. a hop where there is no lip is judged by the ground it comes down on: on a
##      slope one rides or slides away from it, on the level it is as hard as one falls
##   5. a bank that rises in front of a rider or a slider turns the speed they
##      have and adds none: nobody is thrown up higher than that speed carries
##   6. nothing else lets go of the skis on the line and beside it: no drift, no
##      roll of snow
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/smoke_lip.gd [-- --board]

## ProceduralMountainGenerator.StretchKind
const RUN := 1
const BOWL := 3
const RUN_UP := 22.0
const AIR := Vector2(0.5, 1.1)


func _run() -> void:
	seed(31415)
	_label = "smoke_lip"
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	_event_bus = root.get_node_or_null("/root/EventBus")
	_event_bus.incident_recorded.connect(func(kind: String, context: Dictionary) -> void:
		if kind == "ski_crash":
			_crashes += 1
			print("[%s] a crash: %s" % [_label, str(context)])
	)
	if not await _boot_descent():
		return
	var player: Node3D = _locator.get_service("PlayerController") as Node3D
	var terrain: Object = _locator.get_service("TerrainService")
	var lips: Array[Vector2] = []
	if terrain.procedural_result != null:
		for stretch in terrain.procedural_result.stretches:
			if stretch.kind == BOWL:
				for lip in stretch.lips:
					lips.append(lip)
	if lips.is_empty():
		_finish("no lips on this mountain")
		return
	# Which way is down: along the mountain, from the summit to base camp
	var down := Vector3(0.0, 0.0, signf(terrain.goal_position.z - terrain.start_position.z))

	Engine.physics_ticks_per_second = 240
	Engine.time_scale = 4.0
	player.posture.micro_slip_probability_scale = 0.0
	_place(player, terrain, lips[0] - Vector2(down.x, down.z) * 40.0)
	await _seconds(0.5)
	await _tap("skis_toggle")
	await _seconds(player.gear_action_duration + 0.5)
	_expect(player.is_on_skis(), "on skis")

	# Now and then one falls at speed for no reason of the ground's (a roll in
	# SkiPhysics._check_crash). Not here; a hard landing still throws one
	player.ski._crash_cooldown = 600.0

	for lip in lips:
		for speed: float in [4.0, 8.0, 12.0]:
			var ride := await _ride(player, terrain, lip, down, speed, RUN_UP)
			print("[%s] lip at (%.0f, %.0f), %.1f m/s at its edge: %.2f s in the air, %.1f m high, comes down at %.1f m/s, then %s" % [
				_label, lip.x, lip.y, ride["speed"], ride["air"], ride["high"], ride["blow"], _state_name(player.current_state)])
			_expect(ride["air"] >= AIR.x and ride["air"] <= AIR.y, "a lip throws one into the air (%.2f s at %.1f m/s)" % [ride["air"], ride["speed"]])
			_expect(ride["crashes"] == 0 and _state_name(player.current_state) == "SKIING", "and one comes down on one's skis")
	var slow := await _ride(player, terrain, lips[0], down, 2.5, 4.0)
	_expect(slow["speed"] < 6.0 and slow["air"] < 0.35, "slowly over its edge one keeps to the snow (%.2f s at %.1f m/s)" % [slow["air"], slow["speed"]])
	for lip in lips:
		var slide := await _slide(player, terrain, lip, down, 10.0)
		_expect(slide["air"] < 0.35 and slide["state"] == "SLIDING", "who slides over it keeps to the snow (%.2f s in the air, then %s)" % [slide["air"], slide["state"]])
	await _check_hop(player, terrain)
	await _check_banks(player, terrain)
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = 60
	_check_open_snow(player, terrain, lips)
	_finish("")


func _place(player: Node3D, terrain: Object, at: Vector2) -> void:
	var spot := Vector3(at.x, 0.0, at.y)
	spot.y = terrain.get_height_at(spot) + 0.1
	player.global_position = spot
	player.jumped()


## Straight down over a lip. speed: how fast one sets out, run_up metres above it
func _ride(player: Node3D, terrain: Object, lip: Vector2, down: Vector3, speed: float, run_up: float) -> Dictionary:
	var from := lip - Vector2(down.x, down.z) * run_up
	_place(player, terrain, from)
	var ahead: float = terrain.get_height_at(player.global_position + down * 3.0)
	var along := (Vector3(0.0, ahead - terrain.get_height_at(player.global_position), 0.0) + down * 3.0).normalized()
	player.velocity = along * speed
	player.look_at(player.global_position + down, Vector3.UP)
	player.change_state(_enums.PlayerMovementState["SKIING"])
	player.ski.heading = down
	player.set_stability(1.0)
	var before := _crashes
	var air := 0
	var out := {"speed": 0.0, "air": 0.0, "high": 0.0, "blow": 0.0, "crashes": 0}
	var landed := func(blow: float) -> void: out["blow"] = maxf(out["blow"], blow)
	player.landed.connect(landed)
	for _i in range(900):
		await physics_frame
		var past: float = (Vector2(player.global_position.x, player.global_position.z) - lip).dot(Vector2(down.x, down.z))
		if past < -0.5:
			out["speed"] = player.velocity.length()
			air = 0
		elif not player.is_on_floor():
			air += 1
			out["air"] = maxf(out["air"], float(air) / 60.0)
			out["high"] = maxf(out["high"], player.get_height_above_terrain())
		else:
			air = 0
		if past > 34.0:
			break
	player.landed.disconnect(landed)
	out["crashes"] = _crashes - before
	return out


## Down over a lip on one's back, skis still on
func _slide(player: Node3D, terrain: Object, lip: Vector2, down: Vector3, speed: float) -> Dictionary:
	_place(player, terrain, lip - Vector2(down.x, down.z) * 12.0)
	var ahead: float = terrain.get_height_at(player.global_position + down * 3.0)
	player.velocity = (Vector3(0.0, ahead - terrain.get_height_at(player.global_position), 0.0) + down * 3.0).normalized() * speed
	player.current_cell = terrain.get_cell_at(player.global_position)
	player.set_stability(0.5)
	player.start_slide(true, "test")
	var out := {"air": 0.0, "state": ""}
	for _i in range(100):
		await physics_frame
		out["air"] = maxf(out["air"], player.air_time)
		out["state"] = _state_name(player.current_state)
		if out["state"] != "SLIDING":
			break
	return out


## Hops at 12 m/s that no lip gave: a metre above the snow of a run, and higher up
## over the most level ground at the summit
func _check_hop(player: Node3D, terrain: Object) -> void:
	var line: PackedVector2Array = terrain.procedural_result.corridor
	var level := 2
	for i in range(2, 30):
		if terrain.get_slope_at(_on_map(line[i])) < terrain.get_slope_at(_on_map(line[level])):
			level = i
	for stretch in terrain.procedural_result.stretches:
		if stretch.kind != RUN:
			continue
		var i: int = (stretch.from_index + stretch.to_index) / 2 - 12
		var crashes := _crashes
		var blow := await _hop(player, terrain, line[i], (line[i + 6] - line[i]).normalized(), 1.0)
		_expect(blow > 1.5 and blow < 4.5 and _crashes == crashes,
			"a hop on a slope where there is no lip is no blow (%.1f m/s across %.0f degrees)" % [blow, terrain.get_slope_at(_on_map(line[i]))])
		blow = await _hop(player, terrain, line[i], (line[i + 6] - line[i]).normalized(), 1.0, true)
		_expect(blow > 1.5 and blow < 4.5, "nor is it for who slides (%.1f m/s)" % blow)
		break
	var hard := await _hop(player, terrain, line[level], (line[level + 6] - line[level]).normalized(), 2.5)
	_expect(hard > 5.0, "on the level it comes down as hard as one falls (%.1f m/s on %.0f degrees)" % [hard, terrain.get_slope_at(_on_map(line[level]))])


## At 9 m/s against banks beside the line, on skis and on one's back
func _check_banks(player: Node3D, terrain: Object) -> void:
	var banks := _find_banks(terrain)
	_expect(banks.size() >= 4, "banks to ride against (%d)" % banks.size())
	var most := {"SKIING": 0.0, "SLIDING": 0.0}
	for bank in banks:
		for state: String in most:
			player.change_state(_enums.PlayerMovementState["SKIING"])
			_place(player, terrain, Vector2(bank.x, bank.y))
			var way := _on_map(Vector2.from_angle(bank.z))
			player.velocity = way * 9.0
			player.look_at(player.global_position + way, Vector3.UP)
			player.ski.heading = way
			player.set_stability(1.0)
			if state == "SLIDING":
				player.current_cell = terrain.get_cell_at(player.global_position)
				player.start_slide(true, "test")
			var height := player.global_position.y
			for _i in range(75):
				await physics_frame
				# (what a body has of speed and height, as the height it would take one to)
				var carries: float = player.global_position.y - height + player.velocity.length_squared() / 19.62
				most[state] = maxf(most[state], carries - 81.0 / 19.62)
	for state: String in most:
		_expect(most[state] < 1.0, "a bank throws nobody higher than their speed carries (%s, %.1f m too high)" % [state, most[state]])


## Where snow that is nearly level for 8 metres rises 4 to 7.5 m in the next 5.
## x, y: place on the map; z: which way to go
func _find_banks(terrain: Object) -> Array[Vector3]:
	var found: Array[Vector3] = []
	var line: PackedVector2Array = terrain.procedural_result.corridor
	for i in range(30, line.size() - 30, 6):
		var along := (line[i + 4] - line[i - 4]).normalized()
		for off in range(-45, 46, 6):
			var from := line[i] + along.orthogonal() * float(off)
			for turn in range(12):
				var way := Vector2.from_angle(TAU / 12.0 * float(turn))
				var level: float = terrain.get_height_at(_on_map(from))
				var fall: float = level - terrain.get_height_at(_on_map(from + way * 8.0))
				var rise: float = terrain.get_height_at(_on_map(from + way * 14.0)) - terrain.get_height_at(_on_map(from + way * 9.0))
				var half: float = level - terrain.get_height_at(_on_map(from + way * 4.0))
				if fall > -0.3 and fall < 2.0 and absf(half - fall * 0.5) < 0.5 and rise > 4.2 and rise < 7.5:
					found.append(Vector3(from.x, from.y, way.angle()))
					break
			if not found.is_empty() and Vector2(found[-1].x, found[-1].y) == from:
				break
		if found.size() == 6:
			break
	return found


func _on_map(at: Vector2) -> Vector3:
	return Vector3(at.x, 0.0, at.y)


## From height metres above the snow, going with the slope: how hard one comes down
func _hop(player: Node3D, terrain: Object, at: Vector2, way: Vector2, height: float, slides := false) -> float:
	# (first out of the slide before, and off the ground)
	player.change_state(_enums.PlayerMovementState["SKIING"])
	for _i in range(3):
		_place(player, terrain, at)
		player.velocity = Vector3.ZERO
		player.global_position.y += height
		await physics_frame
	_place(player, terrain, at)
	var ahead := _on_map(way) * 6.0
	ahead.y = terrain.get_height_at(player.global_position + ahead) - terrain.get_height_at(player.global_position)
	player.velocity = ahead.normalized() * 12.0
	player.global_position.y += height
	player.look_at(player.global_position + _on_map(way), Vector3.UP)
	player.ski.heading = _on_map(way)
	player.set_stability(1.0)
	if slides:
		player.current_cell = terrain.get_cell_at(player.global_position)
		player.start_slide(true, "test")
	var blow := [0.0]
	var landed := func(impact: float) -> void: blow[0] = maxf(blow[0], impact)
	player.landed.connect(landed)
	for _i in range(72):
		await physics_frame
	player.landed.disconnect(landed)
	return blow[0]


## Nothing but a lip is taken for one: not where the line goes and beside it, and
## farther out only the edge of a crag here and there
func _check_open_snow(player: Node3D, terrain: Object, lips: Array[Vector2]) -> void:
	var tried := Vector2i.ZERO
	var let_go := Vector2i.ZERO
	var corridor: PackedVector2Array = terrain.procedural_result.corridor
	for i in range(20, corridor.size() - 20, 2):
		var along := (corridor[i + 4] - corridor[i - 4]).normalized()
		for off in range(-24, 25, 3):
			var at := corridor[i] + along.orthogonal() * float(off)
			var near := false
			for lip in lips:
				near = near or lip.distance_to(at) < 20.0
			if near:
				continue
			player.global_position = Vector3(at.x, 0.0, at.y)
			player.velocity = Vector3(along.x, 0.0, along.y) * 12.0
			player.current_cell = terrain.get_cell_at(player.global_position)
			if player.current_cell == null or player.current_cell.slope_angle > 40.0:
				continue
			var lets_go: bool = player.is_at_a_lip()
			if absi(off) <= 9:
				tried.x += 1
				let_go.x += int(lets_go)
			else:
				tried.y += 1
				let_go.y += int(lets_go)
	_expect(tried.x > 2000 and let_go.x == 0, "nothing else lets go of the skis on the line (%d of %d places)" % [let_go.x, tried.x])
	_expect(tried.y > 2000 and float(let_go.y) < float(tried.y) * 0.01, "and only a crag's edge now and then beside it (%d of %d places)" % [let_go.y, tried.y])
