extends SceneTree
## Checks the climber's body (src/entities/player/climber): that every piece of
## gear there is has something to show, that dressing follows the gear, that every
## activity strikes poses a body can be in, that the feet stay where they are put
## and that a recording keeps what a replay needs to show the same again.
##
##   godot --headless --path . --import      (once: the model has to be imported)
##   godot --headless --path . -s res://tests/test_climber.gd
##
## The climber stands on a slope of its own here, without a mountain: moved by
## hand like in a replay (tests/climber_studio.gd draws the same).

const TICK := 1.0 / 60.0

var _failures := 0
var _enums: Dictionary
var _gear_script: GDScript
var _sense_script: GDScript
var _pose_script: GDScript
var _player: Node3D
var _animation: Node
var _sense: Object
var _model: Node3D
var _rig: Object


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_enums = (load("res://src/core/enums.gd") as GDScript).get_script_constant_map()
	_gear_script = load("res://src/core/data/gear_state.gd")
	_sense_script = load("res://src/entities/player/climber/climber_sense.gd")
	_pose_script = load("res://src/entities/player/climber/climber_pose.gd")
	_player = (load("res://src/entities/player/player.tscn") as PackedScene).instantiate()
	root.add_child(_player)
	await process_frame
	_animation = _player.get_node("AnimationController")
	_model = _animation.get("model")
	_expect(_model != null, "the climber's model loads")
	if _model == null:
		_finish()
		return
	_sense = _animation.get("sense")
	_rig = _model.get("rig")
	# A puppet: nothing moves it but this test
	_player.process_mode = Node.PROCESS_MODE_DISABLED
	_animation.process_mode = Node.PROCESS_MODE_DISABLED

	_check_wardrobe()
	_check_changes()
	_check_poses()
	_check_feet()
	_check_random()
	_check_pause()
	_check_recording()
	_finish()


# =============================================================================
# THE STAGE
# =============================================================================

func _stand_on(slope_degrees: float, footwear: String = "CRAMPONS") -> void:
	var slope := deg_to_rad(slope_degrees)
	var cell: Object = (load("res://src/systems/terrain/terrain_cell.gd") as GDScript).new()
	cell.set("slope_angle", slope_degrees)
	cell.set("slope_direction", Vector3.FORWARD if slope_degrees > 0.5 else Vector3.ZERO)
	cell.set("normal", Vector3(0.0, cos(slope), -sin(slope)))
	cell.set("surface_type", (_enums["SurfaceType"] as Dictionary)["SNOW_FIRM"])
	_player.set("current_cell", cell)
	_player.set("footwear", (_enums["Footwear"] as Dictionary)[footwear])
	_player.set("body_state", (load("res://src/core/data/body_state.gd") as GDScript).new())
	_player.global_position = Vector3.ZERO
	_player.rotation = Vector3.ZERO
	_sense.call("reset")


func _activity(activity_name: String) -> int:
	return (_sense_script.get_script_constant_map()["Activity"] as Dictionary)[activity_name]


## One frame of the climber doing something, moving like this (world, m/s)
func _step(activity: int, amount: float, velocity: Vector3, delta := TICK, flags := 0) -> void:
	_player.global_position += velocity * delta
	_player.set("smooth_velocity", velocity)
	_player.set("velocity", velocity)
	_sense.set("recorded", Vector3i(activity | flags << 8, roundi(amount * 1000.0), 0))
	_sense.set("has_record", true)
	_animation.call("_process", delta)


# =============================================================================
# GEAR
# =============================================================================

## Every loadout, and every kind of every piece of gear, has its parts
func _check_wardrobe() -> void:
	var database: Object = (load("res://src/data/gear_database.gd") as GDScript).new()
	var presets := ["create_standard_loadout", "create_light_loadout", "create_ski_loadout", "create_heavy_loadout"]
	_stand_on(0.0)
	var dressed := {}
	for preset: String in presets:
		_player.set("gear_state", _gear_script.call(preset))
		for footwear: String in ["BOOTS", "CRAMPONS"]:
			_player.set("footwear", (_enums["Footwear"] as Dictionary)[footwear])
			_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO)
		dressed[preset] = (_model.get("_figure_parts") as Array).duplicate()
	_expect(dressed.values().all(func(worn: Array) -> bool: return dressed.values().count(worn) == 1),
		"every loadout looks different from the others")

	# Each kind of a thing by its weight, over the lightest and heaviest pack
	var kinds := 0
	var items: Dictionary = _database_items(database)
	for type: int in items:
		for weight: float in items[type]:
			var gear: Resource = _gear_script.call("create_heavy_loadout")
			gear.call("add_item", _item(type, weight))
			_player.set("gear_state", gear)
			_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO)
			kinds += 1
	_expect(kinds >= 25, "went through the kinds of gear there are (%d)" % kinds)
	# On skis and on a board, with and without everything
	for board in [false, true]:
		var gear: Resource = _gear_script.call("create_ski_loadout")
		if board:
			gear.call("remove_item", _enums["GearType"]["SKIS"])
			gear.call("add_item", _item(_enums["GearType"]["SNOWBOARD"], 3.5))
		_player.set("gear_state", gear)
		_player.set("footwear", (_enums["Footwear"] as Dictionary)["SNOWBOARD" if board else "SKIS"])
		_step(_activity("BOARD" if board else "SKI"), 0.0, Vector3(0.0, 0.0, -4.0))
	_player.set("gear_state", _gear_script.new())
	_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO)
	_player.set("gear_state", null)
	_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO)
	var missing: Array = _model.get("missing")
	_expect(missing.is_empty(), "the model has everything the gear asks for (missing: %s)" % [missing])


func _item(type: int, weight: float) -> Object:
	return (_gear_script.get_script_constant_map()["GearItem"] as GDScript).new(type, 1.0, weight)


## Gear type -> the weights it comes in
func _database_items(database: Object) -> Dictionary:
	database.call("_load_gear_data")
	var weights := {}
	var items: Dictionary = database.get("items")
	for type: int in items:
		var found: Array = [items[type].get("base_weight")]
		for variant: Dictionary in items[type].get("variants"):
			found.append(variant["weight"])
		weights[type] = found
	(database as Node).free()
	return weights


## What is lost or used is no longer there to be seen
func _check_changes() -> void:
	_stand_on(0.0)
	var gear: Resource = _gear_script.call("create_heavy_loadout")
	var types: Dictionary = _enums["GearType"]
	_player.set("gear_state", gear)
	_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO)
	var outfit: Object = _animation.get("outfit")
	_expect((outfit.get("stowed") as Dictionary).has(&"rope"), "the rope hangs on the pack")
	gear.call("remove_item", types["ROPE"])
	_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO)
	_expect(not (outfit.get("stowed") as Dictionary).has(&"rope"), "a rope left behind is gone from the pack")
	_expect(_in_hand().has(&"axe"), "the axe is in the hand on foot")
	gear.call("damage_item", types["ICE_AXE"], 1.0)
	_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO)
	_expect(not _in_hand().has(&"axe"), "a broken axe is not")
	_step(_activity("CARRIED"), 1.0, Vector3(0.0, 0.0, -8.0), TICK, 4)
	for i in 60:
		_step(_activity("CARRIED"), 1.0, Vector3(0.0, 0.0, -8.0), TICK, 4)
	_expect((_model.get("_extras") as Dictionary).has(&"airbag") \
		and ((_model.get("_extras") as Dictionary)[&"airbag"] as Node3D).visible, "the airbag stands over the pack once pulled")


func _in_hand() -> Array:
	var shown: Object = _animation.get("_shown")
	return (shown.get("hands") as Array).map(func(hand: Object) -> StringName: return hand.get("holds"))


# =============================================================================
# POSES
# =============================================================================

## Every activity on every slope it can happen on: numbers that are numbers, a
## body in one piece, and near the ground it is on
func _check_poses() -> void:
	var activities: Dictionary = _sense_script.get_script_constant_map()["Activity"]
	var worst := {}
	var broken: Array[String] = []
	for activity_name: String in activities:
		for slope: float in [0.0, 20.0, 38.0, 55.0]:
			for amount: float in [0.0, 0.5, 1.0]:
				_stand_on(slope, "SKIS" if activity_name in ["SKI", "CRASHED"] else "SNOWBOARD" if activity_name == "BOARD" else "CRAMPONS")
				_player.set("gear_state", _gear_script.call("create_ski_loadout" if activity_name in ["SKI", "BOARD", "CRASHED"] else "create_heavy_loadout"))
				var down := Vector3(0.0, -sin(deg_to_rad(slope)), -cos(deg_to_rad(slope)))
				var speed := 6.0 if activity_name in ["GLISSADE", "TUMBLE", "SKI", "BOARD", "ROLL_OVER", "CARRIED"] else \
						0.4 if activity_name in ["CLIMB", "RAPPEL"] else 1.0 if activity_name == "ON_FOOT" else 0.0
				for i in 90:
					# Now and then a long frame, as on a slow machine
					_step(activities[activity_name], amount, down * speed, 0.13 if i % 30 == 29 else TICK)
					var wrong := _what_is_wrong()
					if wrong != "" and not worst.has(activity_name):
						worst[activity_name] = true
						broken.append("%s at %d degrees, amount %.1f, frame %d: %s" % [activity_name, slope, amount, i, wrong])
	for line in broken:
		print("[test_climber]   %s" % line)
	_expect(broken.is_empty(), "every activity makes poses a body can be in, on any slope")


func _what_is_wrong() -> String:
	var shown: Object = _animation.get("_shown")
	var figure: Transform3D = shown.get("figure")
	if not figure.is_finite():
		return "the figure is nowhere"
	var points := {}
	for bone: StringName in [&"Hips", &"Head", &"LeftHand", &"RightHand", &"LeftFoot", &"RightFoot", &"LeftLowerLeg", &"RightLowerLeg"]:
		var at: Vector3 = _rig.call("joint", bone)
		if not at.is_finite():
			return "%s is nowhere" % bone
		points[bone] = at
	if (points[&"Hips"] as Vector3).distance_to(points[&"Head"]) > 0.75:
		return "the neck is too long"
	for side: String in ["Left", "Right"]:
		var reach := (points[StringName(side + "Hand")] as Vector3).distance_to(points[&"Hips"])
		if reach > 1.25:
			return "the %s hand is %.2f m from the hips" % [side.to_lower(), reach]
		var leg := (points[StringName(side + "Foot")] as Vector3).distance_to(points[&"Hips"])
		if leg > 0.95:
			return "the %s foot is %.2f m from the hips" % [side.to_lower(), leg]
	var middle: Vector3 = figure * (points[&"Hips"] as Vector3)
	if middle.length() > 2.2:
		return "the hips are %.1f m from where the climber is" % middle.length()
	return ""


## Walking, a foot that is down stays put, on the ground
func _check_feet() -> void:
	for slope: float in [0.0, 15.0, 30.0]:
		for uphill: bool in [false, true]:
			_stand_on(slope, "BOOTS")
			_player.set("gear_state", _gear_script.call("create_standard_loadout"))
			var angle := deg_to_rad(slope)
			var way := Vector3(0.0, -sin(angle), -cos(angle)) * (-1.0 if uphill else 1.0)
			_player.rotation.y = PI if uphill else 0.0
			var gait: Object = (_animation.get("_activities") as Dictionary)[_activity("ON_FOOT")]
			var steps: Array = gait.get("steps")
			var planted := [0]
			var count := func(_foot: StringName, _surface: int) -> void: planted[0] += 1
			_animation.connect("footstep_triggered", count)
			var slid := 0.0
			var off_ground := 0.0
			var before := [Vector3.INF, Vector3.INF]
			for i in 300:
				_step(_activity("ON_FOOT"), 0.0, way * 1.3)
				for side in 2:
					var down: bool = steps[side].get("down")
					var sole: Transform3D = _rig.call("sole", side)
					var at: Vector3 = _player.global_transform * sole.origin
					if down and i > 60:
						# (the heel rises and the ball stays, so look at the ball)
						var ball: Vector3 = _player.global_transform * (sole * Vector3(0.0, 0.0, -0.135))
						if before[side] != Vector3.INF:
							slid = maxf(slid, ball.distance_to(before[side]))
						before[side] = ball
						off_ground = maxf(off_ground, absf(ball.y - _ground(ball, slope)))
					else:
						before[side] = Vector3.INF
			_animation.disconnect("footstep_triggered", count)
			var name_of_it := "%s %d degrees" % ["up" if uphill else "down", slope]
			_expect(slid < 0.03, "%s: a foot that is down stays put (moved %.3f m in a frame at most)" % [name_of_it, slid])
			_expect(off_ground < 0.07, "%s: and it is on the ground (%.3f m off at most)" % [name_of_it, off_ground])
			_expect(planted[0] >= 6 and planted[0] <= 24, "%s: %d steps in 5 s" % [name_of_it, planted[0]])


func _ground(at: Vector3, slope: float) -> float:
	return at.z * tan(deg_to_rad(slope))


# =============================================================================
# KEEPING OUT OF THE GAME'S WAY
# =============================================================================

## The game's random numbers are not the animation's to draw
func _check_random() -> void:
	seed(4711)
	var expected := randf()
	seed(4711)
	var activities: Dictionary = _sense_script.get_script_constant_map()["Activity"]
	for activity_name: String in activities:
		_stand_on(25.0)
		for i in 20:
			_step(activities[activity_name], 0.3, Vector3(0.0, -0.5, -1.0))
	_expect(randf() == expected, "the animation draws none of the game's random numbers")


## A replay standing still: the body does too
func _check_pause() -> void:
	_player.set("gear_state", _gear_script.call("create_standard_loadout"))
	_stand_on(10.0)
	for i in 50:
		_step(_activity("ON_FOOT"), 0.0, Vector3(0.0, 0.0, -1.2))
	var hand: Vector3 = _rig.call("joint", &"RightHand")
	var foot: Vector3 = _rig.call("joint", &"LeftFoot")
	_animation.set("time_scale", 0.0)
	for i in 30:
		_animation.call("_process", TICK)
	_animation.set("time_scale", 1.0)
	_expect(hand.distance_to(_rig.call("joint", &"RightHand")) < 0.002 and foot.distance_to(_rig.call("joint", &"LeftFoot")) < 0.002,
		"with the replay paused the climber stands still")


## What a recording keeps comes back as it was, from a save too
func _check_recording() -> void:
	var service: GDScript = load("res://src/systems/replay/recording_service.gd")
	var classes := service.get_script_constant_map()
	var frame: Object = (classes["RecordedFrame"] as GDScript).new()
	var body := Vector3i(_activity("RAPPEL") | 16 << 8, 1250, 0x2F)
	frame.set("body", body)
	frame.set("timestamp", 3.0)
	var again: Object = (classes["RecordedFrame"] as GDScript).call("from_dict", frame.call("to_dict"))
	_expect(again.get("body") == body, "a recorded frame keeps what the body was doing")
	var recording: Object = (classes["RecordingData"] as GDScript).new()
	(recording.get("frames") as Array).append(frame)
	var restored: Object = (classes["RecordingData"] as GDScript).call("from_save", recording.call("to_save"))
	_expect(restored != null and (restored.get("frames") as Array)[0].get("body") == body, "and so does a suspended run's recording")
	var old: Dictionary = recording.call("to_save")
	old.erase("bodies")
	restored = (classes["RecordingData"] as GDScript).call("from_save", old)
	_expect(restored != null and (restored.get("frames") as Array)[0].get("body") == Vector3i.ZERO, "one from before it was kept still loads")

	_stand_on(50.0)
	_player.set("gear_state", _gear_script.call("create_heavy_loadout"))
	_step(_activity("RAPPEL"), 1.25, Vector3(0.0, -1.0, 0.0), TICK, 16)
	var record: Vector3i = _sense.call("to_record")
	_expect(record.x == body.x and record.y == body.y and record.z != 0, "what is recorded is what was shown (%s)" % record)


# =============================================================================
# RESULT
# =============================================================================

func _expect(ok: bool, what: String) -> void:
	if ok:
		print("[test_climber] ok: %s" % what)
	else:
		_failures += 1
		print("[test_climber] FAIL: %s" % what)


func _finish() -> void:
	print("[test_climber] %s" % ("PASS" if _failures == 0 else "FAIL (%d)" % _failures))
	quit(0 if _failures == 0 else 1)
