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
## Lengths of frames in 240ths of a second: 60 a second, 144, 240, and uneven ones
const FRAMES := [[4.0], [1.0], [5.0, 3.0, 9.0, 4.0, 2.0, 6.0]]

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

	_check_colours()
	_check_tables()
	_check_wardrobe()
	_check_shadow_figure()
	_check_changes()
	_check_poses()
	_check_things_in_hand()
	_check_feet()
	_check_turns()
	_check_edge()
	_check_ground_gone()
	_check_random()
	_check_pause()
	_check_recording()
	_check_condition()
	_check_map()
	_check_drop()
	_check_burial()
	_check_buried_head()
	_check_into_the_debris()
	_check_crampons()
	_check_skis()
	_check_poling()
	_check_stepping_uphill()
	_check_roll_over()
	_check_anchor()
	_check_rope_from_afar()
	_check_stuck_rope()
	_check_turning_to_climb()
	_check_climbing_steps()
	_check_top_of_a_face()
	var missing: Array = _model.get("missing")
	_expect(missing.is_empty(), "the model has everything the animations ask for (missing: %s)" % [missing])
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


## With the Compatibility renderer a coarser figure throws the shadow: as large,
## on the same bones, and far fewer triangles
func _check_shadow_figure() -> void:
	_stand_on(0.0)
	_player.set("gear_state", _gear_script.call("create_heavy_loadout"))
	_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO)
	var figure: Mesh = (_model.get("_figure") as MeshInstance3D).mesh
	var bulk: Array = _model.call("_bulk_of", _model.get("_figure_parts"))
	var shadow: Mesh = _model.call("_shadow_of", bulk)
	var arrays := shadow.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var triangles := (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	var of_figure := (figure.surface_get_arrays(0)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	_expect(triangles > 1000 and triangles * 4 < of_figure, "the figure that throws the shadow is much simpler (%d triangles for %d)" % [triangles, of_figure])
	var shorter := figure.get_aabb().size - shadow.get_aabb().size
	_expect(shorter[shorter.abs().max_axis_index()] < 0.12 and figure.get_aabb().grow(0.01).encloses(shadow.get_aabb()), "and as large (%s smaller)" % shorter)
	var each := bones.size() / vertices.size()
	var loose := 0
	for i in range(vertices.size()):
		var held := 0.0
		for k in range(i * each, (i + 1) * each):
			held += weights[k]
		if absf(held - 1.0) > 0.01:
			loose += 1
	_expect(each >= 4 and loose == 0, "all of it hangs on bones (%d vertices do not)" % loose)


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


## The things that are only out at times: the map, and the pole to probe with
func _check_things_in_hand() -> void:
	_stand_on(5.0)
	_player.set("gear_state", _gear_script.call("create_heavy_loadout"))
	for flag: int in {1: &"map", 2: &"probe"}:
		var thing: StringName = {1: &"map", 2: &"probe"}[flag]
		_sense.call("reset")
		for i in 90:
			_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO, TICK, flag)
		_expect(_in_hand().has(thing), "the %s is in the hands when it is used" % thing)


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


## A replay shows the climber as they were then, not as they ended up
func _check_condition() -> void:
	_stand_on(10.0)
	var ended_up: Object = _player.get("body_state")
	ended_up.set("fatigue", 0.9)
	ended_up.set("cold_exposure", 0.8)
	_sense.call("reset")
	_sense.set("recorded_condition", 0)
	_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO)
	_expect(_sense.get("fatigue") == 0.0 and _sense.get("shiver") == 0.0, "a replay does not take the climber's state from the end of the run")
	_sense.set("fatigue", 0.6)
	_sense.set("limp", -0.5)
	_sense.set("shiver", 0.25)
	_sense.set("numb_hands", 1.0)
	var condition: int = _sense.call("condition_to_record")
	var service: GDScript = load("res://src/systems/replay/recording_service.gd")
	var classes := service.get_script_constant_map()
	var frame: Object = (classes["RecordedFrame"] as GDScript).new()
	frame.set("condition", condition)
	var again: Object = (classes["RecordedFrame"] as GDScript).call("from_dict", frame.call("to_dict"))
	var recording: Object = (classes["RecordingData"] as GDScript).new()
	(recording.get("frames") as Array).append(frame)
	var restored: Object = (classes["RecordingData"] as GDScript).call("from_save", recording.call("to_save"))
	_expect(again.get("condition") == condition and (restored.get("frames") as Array)[0].get("condition") == condition,
		"a recording keeps how the climber was")
	_sense.call("reset")
	_sense.set("recorded_condition", condition)
	_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO)
	_expect(absf(_sense.get("fatigue") - 0.6) < 0.01 and absf(_sense.get("limp") + 0.5) < 0.01 and absf(_sense.get("shiver") - 0.25) < 0.01 \
		and absf(_sense.get("numb_hands") - 1.0) < 0.01, "and that is how the replay shows them")
	_sense.set("recorded_condition", 0)


## A map left open when a run ends is not in the hands in the next one
func _check_map() -> void:
	var events := root.get_node("EventBus")
	var map: Node = (load("res://src/ui/hud/physical_map.gd") as GDScript).new()
	root.add_child(map)
	map.set("is_open", true)
	events.emit_signal("map_opened")
	_expect(_sense.get("map_open") == true, "the climber knows when the map is open")
	root.remove_child(map)
	map.free()
	_expect(_sense.get("map_open") == false, "and that it is gone with the end of the run")
	_stand_on(5.0)
	var gear: Resource = _gear_script.call("create_light_loadout")
	gear.call("remove_item", _enums["GearType"]["TOPO_MAP"])
	_player.set("gear_state", gear)
	for i in 30:
		_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO, TICK, 1)
	_expect(not _in_hand().has(&"map"), "nobody reads a map they do not have")


## Dropped easing out of a pose, the soles do not go through the snow
func _check_drop() -> void:
	_stand_on(0.0)
	_player.set("gear_state", _gear_script.call("create_standard_loadout"))
	var ground := _level_ground()
	_player.set("terrain_service", ground)
	_player.global_position = Vector3(0.0, 0.36, 0.0)
	_sense.call("reset")
	for i in 60:
		_step(_activity("PULL_ROPE"), 0.5, Vector3.ZERO)
	var deepest := 0.0
	for i in 60:
		_step(_activity("ON_FOOT"), 0.0, Vector3(0.0, -3.0 if _player.global_position.y > 0.05 else 0.0, 0.0))
		for side in 2:
			var sole: Transform3D = _player.global_transform * (_rig.call("sole", side) as Transform3D)
			deepest = minf(deepest, sole.origin.y)
	_expect(deepest > -0.06, "let down from a rope, the climber does not sink into the snow (%.2f m at most)" % -deepest)

	# Not a puppet for once: what the climber's own state is taken for
	_player.process_mode = Node.PROCESS_MODE_INHERIT
	_player.set("is_grounded", false)
	_player.set("air_time", 0.2)
	_player.set("velocity", Vector3(0.0, -2.0, 0.0))
	_player.set("current_state", (_enums["PlayerMovementState"] as Dictionary)["STANDING"])
	var seen: Array[int] = []
	for height: float in [0.3, 2.0, 0.3]:
		_player.global_position.y = height
		if height == 0.3 and seen.is_empty():
			_sense.call("reset")
		_sense.call("update", TICK)
		seen.append(_sense.get("activity"))
	_expect(seen[0] == _activity("ON_FOOT") and seen[1] == _activity("FALL") and seen[2] == _activity("FALL"),
		"a step down is no fall, off a ledge it is one until the ground (%s)" % [seen])
	_player.process_mode = Node.PROCESS_MODE_DISABLED
	_player.set("is_grounded", true)
	_player.set("air_time", 0.0)
	_player.set("terrain_service", null)
	ground.free()


## Level ground at 0 for the game's own code to ask about
func _level_ground() -> Node:
	var script := GDScript.new()
	script.source_code = "extends TerrainService\nfunc get_height_at(_at: Vector3) -> float:\n\treturn 0.0\nfunc has_terrain_at(_at: Vector3) -> bool:\n\treturn true\n"
	script.reload()
	return script.new()


## Under the snow the climber is buried, not carried along any more
func _check_burial() -> void:
	var services := root.get_node("ServiceLocator")
	var avalanches: Node = (load("res://src/systems/avalanche/avalanche_system.gd") as GDScript).new()
	services.call("register_service", "AvalancheSystem", avalanches)
	_stand_on(10.0)
	_player.process_mode = Node.PROCESS_MODE_INHERIT
	_player.set("current_state", (_enums["PlayerMovementState"] as Dictionary)["CAUGHT"])
	avalanches.set("buried", true)
	avalanches.set("burial_depth", 0.6)
	_sense.call("update", TICK)
	_expect(_sense.get("activity") == _activity("BURIED") and is_equal_approx(_sense.get("amount"), 0.6), "a buried climber is seen to be buried")
	avalanches.set("buried", false)
	_sense.call("update", TICK)
	_expect(_sense.get("activity") == _activity("BURIED"), "and still is when the air has run out")
	_player.set("current_state", (_enums["PlayerMovementState"] as Dictionary)["STANDING"])
	_player.process_mode = Node.PROCESS_MODE_DISABLED
	services.call("unregister_service", "AvalancheSystem")
	avalanches.free()


# =============================================================================
# EACH MOVEMENT'S OWN
# =============================================================================

## Turning, turning back and stopping, at any moment of a stride: the feet step
## there one after the other, and the climber stays up on them
func _check_turns() -> void:
	_player.set("gear_state", _gear_script.call("create_standard_loadout"))
	for turn: float in [90.0, -90.0, 180.0]:
		var worst := _change_course(1.7, turn)
		var name_of_it := "turning back" if turn == 180.0 else "turning %s" % ("left" if turn > 0.0 else "right")
		_expect(worst.foot < 0.5, "%s: no foot flies (%.2f m in a frame at most)" % [name_of_it, worst.foot])
		_expect(worst.knee < 0.45, "%s: nor a knee (%.2f m)" % [name_of_it, worst.knee])
		_expect(worst.hips > 0.62, "%s: and no splits (the hips are %.2f m up at least)" % [name_of_it, worst.hips])
	var stopping := _change_course(0.0, 0.0)
	_expect(stopping.foot < 0.3, "stopping: no foot flies (%.2f m in a frame at most)" % stopping.foot)
	_expect(stopping.body < 0.12, "stopping: nor the climber (%.2f m)" % stopping.body)
	_check_setting_off_again()
	_check_no_skating()


## A tap on the key: the foot still in the air from the stop goes on from where
## it is
func _check_setting_off_again() -> void:
	var worst := 0.0
	for pause in range(16, 48, 4):
		_stand_on(0.0)
		var velocity := Vector3.ZERO
		var before: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
		for i in 60 + pause + 40:
			var walks := i < 60 or i >= 60 + pause
			velocity = velocity.move_toward(Vector3.FORWARD * 1.7 if walks else Vector3.ZERO, (15.0 if walks else 20.0) * TICK)
			_step(_activity("ON_FOOT"), 0.0, velocity)
			for side in 2:
				var now: Vector3 = _player.global_transform * _sole(side)
				if i >= 60 + pause:
					worst = maxf(worst, now.distance_to(before[side]))
				before[side] = now
	_expect(worst < 0.2, "setting off again: no foot is thrown ahead (%.2f m in a frame at most)" % worst)


## Round a corner no boot stops in the air past the other leg, to be carried along
## over the snow until its turn comes
func _check_no_skating() -> void:
	var longest := 0.0
	for delta: float in [1.0 / 30.0, 1.0 / 60.0]:
		for turn: float in [60.0, 90.0, 180.0]:
			for moment in 12:
				_stand_on(0.0)
				var velocity := Vector3.ZERO
				var progress: Array[float] = [0.0, 0.0]
				var carried: Array[float] = [0.0, 0.0]
				var walked := 0.0
				while walked < 2.0 + moment * 0.08:
					var yaw := deg_to_rad(turn) if walked >= 1.0 + moment * 0.08 else 0.0
					velocity = velocity.move_toward(Vector3(-sin(yaw), 0.0, -cos(yaw)) * 1.7, 15.0 * delta)
					_player.rotation.y = move_toward(_player.rotation.y, yaw, 5.0 * delta)
					_step(_activity("ON_FOOT"), 0.0, velocity, delta)
					walked += delta
					for side in 2:
						var step: Object = (_animation.get("_activity") as Object).get("steps")[side]
						var now: float = step.get("progress")
						var waits: bool = not step.get("down") and now > 0.55 and absf(now - progress[side]) < 0.0005
						carried[side] = carried[side] + delta if waits else 0.0
						longest = maxf(longest, carried[side])
						progress[side] = now
	_expect(longest < 0.1, "round a corner no boot is carried along over the snow (%.2f s at most)" % longest)


## Walk straight on, then at `speed` that many degrees to the left of it, once for
## each of 13 moments of a stride. The worst there was, in metres: how far an
## ankle and a knee went in a frame, how far the hips left the climber's own
## movement in one, and how low they came.
func _change_course(speed: float, turn: float) -> Dictionary:
	var delta := 1.0 / 30.0
	var worst := {"foot": 0.0, "knee": 0.0, "body": 0.0, "hips": INF}
	for moment in 13:
		_stand_on(0.0)
		var velocity := Vector3.ZERO
		var before: Array[Vector3] = []
		for i in 60 + moment * 2:
			# As the controller does it: 15 m/s2 on the way, 20 to a stop, 5 rad/s round
			var changed := i >= 30 + moment * 2
			var yaw := deg_to_rad(turn) if changed else 0.0
			var wanted := Vector3(-sin(yaw), 0.0, -cos(yaw)) * (speed if changed else 1.7)
			velocity = velocity.move_toward(wanted, (15.0 if wanted != Vector3.ZERO else 20.0) * delta)
			_player.rotation.y = move_toward(_player.rotation.y, yaw, 5.0 * delta)
			_step(_activity("ON_FOOT"), 0.0, velocity, delta)
			var now: Array[Vector3] = []
			for bone: StringName in [&"LeftFoot", &"RightFoot", &"LeftLowerLeg", &"RightLowerLeg", &"Hips"]:
				now.append(_player.global_transform * (_rig.call("joint", bone) as Vector3))
			if i > 20:
				worst.foot = maxf(worst.foot, maxf(now[0].distance_to(before[0]), now[1].distance_to(before[1])))
				worst.knee = maxf(worst.knee, maxf(now[2].distance_to(before[2]), now[3].distance_to(before[3])))
				worst.body = maxf(worst.body, now[4].distance_to(before[4] + velocity * delta))
				worst.hips = minf(worst.hips, now[4].y)
			before = now
	return worst


## Over an edge, from 15 degrees onto 60, straight and aslant: the boot that is
## still up there comes along before the leg folds into the body
func _check_edge() -> void:
	var source := GDScript.new()
	source.source_code = "extends \"res://src/systems/terrain/terrain_service.gd\"\n" \
			+ "var edge := Vector3.BACK\n" \
			+ "func has_terrain_at(_at: Vector3) -> bool: return true\n" \
			+ "func get_height_at(at: Vector3) -> float: return 0.268 * at.z + 1.464 * minf(at.dot(edge) + 2.0 * edge.z, 0.0)\n"
	source.reload()
	var terrain: Node = source.new()
	_player.set("gear_state", _gear_script.call("create_standard_loadout"))
	var delta := 1.0 / 30.0
	for aslant: float in [0.0, 60.0]:
		terrain.set("edge", Vector3.BACK.rotated(Vector3.UP, deg_to_rad(aslant)))
		var knee_hop := 0.0
		var foot_up := -INF
		for moment in 8:
			_stand_on(15.0)
			_player.set("terrain_service", terrain)
			_player.global_position.z = moment * 0.16
			var before: Array[Vector3] = []
			while _player.global_position.z > -2.75:
				_player.global_position.y = terrain.call("get_height_at", _player.global_position - Vector3(0.0, 0.0, 1.5 * delta))
				_step(_activity("ON_FOOT"), 0.0, Vector3(0.0, 0.0, -1.5), delta)
				var now: Array[Vector3] = []
				for bone: StringName in [&"LeftFoot", &"RightFoot", &"LeftLowerLeg", &"RightLowerLeg", &"Hips"]:
					now.append(_player.global_transform * (_rig.call("joint", bone) as Vector3))
				if _player.global_position.z < -1.5:
					knee_hop = maxf(knee_hop, maxf(now[2].distance_to(before[2]), now[3].distance_to(before[3])))
					foot_up = maxf(foot_up, maxf(now[0].y, now[1].y) - now[4].y)
				before = now
		var name_of_it := "over an edge" if aslant == 0.0 else "over an edge aslant"
		_expect(knee_hop < 0.45, "%s: no knee flies (%.2f m in a frame at most)" % [name_of_it, knee_hop])
		_expect(foot_up < -0.1, "%s: no foot stays up beside the hips (%.2f m under them at least)" % [name_of_it, -foot_up])
	_player.set("terrain_service", null)
	terrain.free()


## A replay runs on the mountain as the run left it. Where a snow bridge has gone
## since, the climber still walks over it; a fall into the slot is one
func _check_ground_gone() -> void:
	var source := GDScript.new()
	source.source_code = "extends TerrainService\n" \
			+ "func has_terrain_at(_at: Vector3) -> bool: return true\n" \
			+ "func get_height_at(at: Vector3) -> float: return -5.0 * smoothstep(0.0, 1.3, -at.z)\n"
	source.reload()
	var terrain: Node = source.new()
	_stand_on(0.0)
	_player.set("gear_state", _gear_script.call("create_standard_loadout"))
	_player.set("terrain_service", terrain)
	_player.global_position = Vector3(0.0, 0.0, 1.5)
	_sense.call("reset")
	var lowest := INF
	var foot := INF
	for i in 180:
		_step(_activity("ON_FOOT"), 0.0, Vector3(0.0, 0.0, -1.2))
		if _player.global_position.z < -1.0:
			lowest = minf(lowest, (_rig.call("joint", &"Hips") as Vector3).y)
			foot = minf(foot, minf((_rig.call("sole", 0) as Transform3D).origin.y, (_rig.call("sole", 1) as Transform3D).origin.y))
	_expect(lowest > 0.7 and foot > -0.15, "over a bridge that has gone since, a replay shows them walking (hips %.2f, soles %.2f m at the lowest)" % [lowest, foot])
	_step(_activity("FALL"), 0.1, Vector3(0.0, -2.0, 0.0))
	_expect((_sense.get("height") as float) > 4.0, "and falling into the slot that is there (%.1f m to the bottom)" % (_sense.get("height") as float))
	_player.set("terrain_service", null)
	terrain.free()


## The faces point at the colours there are: after a build with a name more or
## less, a table or an imported model from before it colours the wrong things
func _check_colours() -> void:
	var palette: GDScript = load("res://src/entities/player/climber/climber_palette.gd")
	var count := (palette.get_script_constant_map()["SLOTS"] as Dictionary).size()
	var astray: Array[String] = []
	for shelf: String in ["parts", "props"]:
		var meshes: Dictionary = _model.get(shelf)
		for part: StringName in meshes:
			var points: PackedVector2Array = (meshes[part] as Mesh).surface_get_arrays(0)[Mesh.ARRAY_TEX_UV]
			for point in points:
				# (each at the middle of its texel)
				var texel := point.x * count - 0.5
				if absf(texel - roundf(texel)) > 0.01 or roundi(texel) < 0 or roundi(texel) >= count:
					astray.append(part)
					break
	_expect(astray.is_empty(), "the model was built with the %d colours of the table (%d parts were not: %s)" \
			% [count, astray.size(), astray.slice(0, 3)])


## A new kind of axe or clothes has to be in every table that goes by the kind
func _check_tables() -> void:
	var outfit: Dictionary = (load("res://src/entities/player/climber/climber_outfit.gd") as GDScript).get_script_constant_map()
	var props: Dictionary = (load("res://src/entities/player/climber/climber_props.gd") as GDScript).get_script_constant_map()
	var gaps: Array[String] = []
	for axe: Array in outfit["AXES"]:
		if not (props["AXE_LENGTHS"] as Dictionary).has(axe[1]):
			gaps.append("AXE_LENGTHS: %s" % axe[1])
	for clothes: Array in outfit["CLOTHES"]:
		for table: String in ["COLOURS", "WATCH_COVERED_BY"]:
			if not (outfit[table] as Dictionary).has(clothes[1]):
				gaps.append("%s: %s" % [table, clothes[1]])
	_expect(gaps.is_empty(), "every axe and set of clothes is in the outfit's tables (missing: %s)" % [gaps])


## Crampons go onto the boots one by one, and nowhere else in between: what is
## neither on a boot nor in the snow nor in the hand is on the pack
func _check_crampons() -> void:
	_player.set("gear_state", _gear_script.call("create_standard_loadout"))
	for on in [true, false]:
		_stand_on(10.0, "BOOTS" if on else "CRAMPONS")
		_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO)
		var lost := 0
		var back := 0
		var changes := 0
		var before := -1
		for i in 201:
			_step(_activity("GEAR"), i / 200.0, Vector3.ZERO, 7.0 / 200.0)
			var worn := 2 if _is_worn(&"crampons") else int(_is_worn(&"left_crampon")) + int(_is_worn(&"right_crampon"))
			var laid := int(_is_shown(&"gear_crampon_left")) + int(_is_shown(&"gear_crampon_right"))
			var pair := 2 if _is_shown(&"pack_crampons") or _in_hand().has(&"crampons_stowed") else 0
			lost += int(worn + laid + pair != 2)
			var stage := worn if on else 2 - worn
			changes += int(stage != before)
			back += int(stage < before)
			before = stage
		_expect(lost == 0, "there is one pair of crampons all through putting them %s (%d moments with more or less)" % ["on" if on else "off", lost])
		_expect(before == 2 and back == 0 and changes == 3, "one boot after the other is done (%d changes, %d back)" % [changes, back])
		_expect(_is_shown(&"pack_crampons") != on, "crampons that are %s" % ["on are not on the pack" if on else "off are on the pack"])


func _is_worn(key: StringName) -> bool:
	var worn: Dictionary = _model.get("_extras")
	return worn.has(key) and (worn[key] as Node3D).visible


func _is_shown(key: StringName) -> bool:
	var shown: Dictionary = _model.get("_shown_props")
	return shown.has(key) and (shown[key] as Node3D).visible


## Skis: the hands hold poles, not the axe, also when the climber goes down on
## them; and a binding torn out leaves the ski boots on
func _check_skis() -> void:
	var gear: Resource = _gear_script.call("create_ski_loadout")
	_player.set("gear_state", gear)
	_stand_on(15.0, "SKIS")
	for activity: String in ["SKI", "CRASHED", "LIE"]:
		for i in 60:
			_step(_activity(activity), 0.5, Vector3.ZERO)
		_expect(_in_hand() == [&"pole", &"pole"], "%s on skis: both hands had poles (%s)" % [activity, _in_hand()])
		_expect(_is_shown(&"pack_axe"), "%s on skis: the axe stays on the pack" % activity)
	gear.call("damage_item", _enums["GearType"]["SKIS"], 5.0)
	_player.set("footwear", (_enums["Footwear"] as Dictionary)["BOOTS"])
	_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO)
	_expect(not _is_shown(&"left_ski") and not _is_shown(&"pack_ski_left"), "broken skis are gone")
	_expect((_model.get("_figure_parts") as Array).has(&"boots_ski"), "the ski boots stay on")


## Poling along the flat over uneven snow, up to speed and at any other, through
## turns, with the key tapped and where the slope gets too steep for it: the arms
## swing as arms do, at any frame rate. The same for the foot beside the board.
func _check_poling() -> void:
	for footwear: String in ["SKIS", "SNOWBOARD"]:
		for ride: String in ["held", "tapped", "turning", "rolling"]:
			var worst := {"hand": 0.0, "arm": 0.0, "spell": INF}
			for frames: Array in FRAMES:
				var one := _ride(ride, footwear, 0.0, frames)
				worst.hand = maxf(worst.hand, one.hand)
				worst.arm = maxf(worst.arm, one.arm)
				worst.spell = minf(worst.spell, one.spell)
			var name_of_it := "%s, W %s" % [footwear.to_lower(), ride]
			_expect(worst.hand < 9.0, "%s: no hand flies about (%.1f m/s against the body at most)" % [name_of_it, worst.hand])
			_expect(worst.arm < 0.9, "%s: no arm turns over (%.2f rad in a frame at most)" % [name_of_it, worst.arm])
			_expect(worst.spell > 0.45, "%s: what is begun goes on for a while (%.2f s at least)" % [name_of_it, worst.spell])
	# Physics lets the climber hop a little on the spot, for a tick: the feet stay on
	# the snow, and the hands with them
	var hands := 0.0
	for frames: Array in FRAMES:
		hands = maxf(hands, _ride("hopping", "SKIS", 0.0, frames).hand)
	_expect(hands < 4.5, "skis, hopping on the spot: the hands do not answer it (%.1f m/s against the body at most)" % hands)


## Straight up, slowly, on any slope there is to go up
func _check_stepping_uphill() -> void:
	for footwear: String in ["SKIS", "SNOWBOARD"]:
		for slope: float in [12.0, 25.0, 40.0]:
			var worst := {"hand": 0.0, "arm": 0.0, "clear": INF}
			for frames: Array in FRAMES:
				var one := _ride("uphill", footwear, slope, frames)
				worst.hand = maxf(worst.hand, one.hand)
				worst.arm = maxf(worst.arm, one.arm)
				worst.clear = minf(worst.clear, one.clear)
			var name_of_it := "%s, %d degrees up" % [footwear.to_lower(), slope]
			_expect(worst.hand < 3.0, "%s: the hands go with the steps (%.1f m/s against the body at most)" % [name_of_it, worst.hand])
			_expect(worst.arm < 0.5, "%s: no arm turns over (%.2f rad in a frame at most)" % [name_of_it, worst.arm])
			if footwear == "SKIS":
				_expect(worst.clear > 0.08, "%s: the poles go past the legs (%.0f mm from the middle of one at least)" % [name_of_it, worst.clear * 1000.0])


## Ten seconds on uneven snow, in frames of these lengths (in 240ths of a second).
## The worst there was: how fast a hand went against the body (m/s), how far an
## upper arm or forearm turned in a frame (radians), how soon poling was ended when
## it had begun, or begun again (s), and how near the shaft of a pole came to the
## middle of a leg (m).
func _ride(ride: String, footwear: String, slope: float, frames: Array) -> Dictionary:
	var source := GDScript.new()
	source.source_code = "extends \"res://src/systems/terrain/terrain_service.gd\"\n" \
			+ "var fall := 0.0\n" \
			+ "var rolls := 0.0\n" \
			+ "func has_terrain_at(_at: Vector3) -> bool: return true\n" \
			+ "func get_height_at(at: Vector3) -> float:\n" \
			+ "\treturn fall * at.z + 0.05 * sin(0.9 * at.z) + 0.02 * sin(2.9 * at.z + 1.7 * at.x) + rolls * sin(0.6 * at.z)\n"
	source.reload()
	var terrain: Node = source.new()
	terrain.set("fall", tan(deg_to_rad(slope)))
	terrain.set("rolls", 0.4 if ride == "rolling" else 0.0)
	_player.set("gear_state", _gear_script.call("create_ski_loadout"))
	_stand_on(slope, footwear)
	_player.set("terrain_service", terrain)
	var activity := _activity("SKI" if footwear == "SKIS" else "BOARD")
	var fastest := 4.0 if footwear == "SKIS" else 1.5
	var held: int = _sense_script.get_script_constant_map()["TUCKED"]
	var skeleton: Skeleton3D = _model.get("skeleton")
	var bones: Array[int] = []
	for bone: StringName in [&"LeftUpperArm", &"RightUpperArm", &"LeftLowerArm", &"RightLowerArm"]:
		bones.append(skeleton.find_bone(bone))
	var worst := {"hand": 0.0, "arm": 0.0, "spell": INF, "clear": INF}
	var hands: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	var arms: Array[Quaternion] = []
	arms.resize(bones.size())
	var poled := false
	var since := -INF
	var yaw := PI if ride == "uphill" else 0.0
	var clock := 0.0
	var frame := 0
	while clock < 10.0:
		var delta: float = frames[frame % frames.size()] / 240.0
		frame += 1
		clock += delta
		var speed := minf(clock * 1.6, fastest) + (0.35 * sin(2.3 * clock) if clock > 3.0 else 0.0)
		var flags := held
		var hop := 0.0
		match ride:
			"tapped":
				speed = 0.25 + 0.25 * sin(5.0 * clock)
				flags = held if fmod(clock, 0.6) < 0.3 else 0
			"turning":
				yaw = 0.7 * sin(1.3 * clock)
			"uphill":
				speed = 0.3 + 0.1 * sin(2.3 * clock)
			"hopping":
				speed = 0.05
				hop = 0.05 * maxf(1.0 - absf(fmod(clock, 0.7) - 0.1) * 60.0, 0.0)
		var velocity := Vector3.FORWARD.rotated(Vector3.UP, yaw) * maxf(speed, 0.0)
		_player.rotation.y = yaw
		_player.global_position.y = terrain.call("get_height_at", _player.global_position + velocity * delta) + hop
		_step(activity, 0.0, velocity, delta, flags)
		var poles: bool = (_animation.get("_activity") as Object).get("_poling") > 0.5
		if poles != poled:
			worst.spell = minf(worst.spell, clock - since)
			since = clock
		poled = poles
		var hips: Vector3 = _rig.call("joint", &"Hips")
		if clock > 1.0:
			for side in 2:
				var fist: Transform3D = _rig.call("fist", side)
				worst.hand = maxf(worst.hand, (fist.origin - hips).distance_to(hands[side]) / delta)
				worst.clear = minf(worst.clear, _from_the_legs(fist.origin, fist.origin + fist.basis.z * 1.2))
			for i in bones.size():
				var now := skeleton.get_bone_global_pose(bones[i]).basis.get_rotation_quaternion()
				worst.arm = maxf(worst.arm, now.angle_to(arms[i]))
		for side in 2:
			hands[side] = (_rig.call("fist", side) as Transform3D).origin - hips
		for i in bones.size():
			arms[i] = skeleton.get_bone_global_pose(bones[i]).basis.get_rotation_quaternion()
	_player.set("terrain_service", null)
	terrain.free()
	return worst


## How near this shaft is to the middle of a thigh or shin (m)
func _from_the_legs(from: Vector3, to: Vector3) -> float:
	var nearest := INF
	for side: String in ["Left", "Right"]:
		var joints: Array[Vector3] = []
		for bone: String in ["UpperLeg", "LowerLeg", "Foot"]:
			joints.append(_rig.call("joint", StringName(side + bone)))
		for i in 2:
			var pair := Geometry3D.get_closest_points_between_segments(from, to, joints[i], joints[i + 1])
			nearest = minf(nearest, pair[0].distance_to(pair[1]))
	return nearest


## Rolling onto the axe and lying on it, no foot is anywhere else all at once
func _check_roll_over() -> void:
	_player.set("gear_state", _gear_script.call("create_standard_loadout"))
	for from: String in ["GLISSADE", "TUMBLE"]:
		var farthest := 0.0
		for trial in 12:
			_stand_on(34.0, "CRAMPONS" if trial % 2 == 0 else "BOOTS")
			var slope := deg_to_rad(34.0)
			var velocity := Vector3(0.0, -sin(slope), -cos(slope)) * (5.0 + trial % 4)
			for i in 60 + 8 * trial:
				_step(_activity(from), 1.0 if from == "TUMBLE" else 0.2, velocity)
			var last: Array[Vector3] = [_sole(0), _sole(1)]
			for i in 66:
				var over := i < 36
				_step(_activity("ROLL_OVER" if over else "ARREST"), i / 36.0 if over else 6.0, velocity)
				for side in 2:
					var now := _sole(side)
					# (the first moments still belong to what went before)
					if i > 10:
						farthest = maxf(farthest, now.distance_to(last[side]))
					last[side] = now
		_expect(farthest < 0.17, "rolling over from a %s, no foot jumps (%.2f m in a frame)" % [from.to_lower(), farthest])


## Where a sole is, from where the climber is
func _sole(side: int) -> Vector3:
	return _model.transform * (_rig.call("sole", side) as Transform3D).origin


## Up to the chest in the debris the head is out of it, deeper it is not
func _check_buried_head() -> void:
	_player.set("gear_state", _gear_script.call("create_standard_loadout"))
	for depth: float in [0.3, 0.6]:
		_stand_on(0.0, "BOOTS")
		for i in 90:
			_step(_activity("BURIED"), depth, Vector3.ZERO)
		var head: Vector3 = _model.transform * (_rig.call("joint", &"Head") as Vector3)
		# The climber's node is 0.9 m over the soles then
		var over := head.y - (depth - 0.9)
		_expect((over > 0.0) == (depth < 0.5), "%.1f m deep the head is %.2f m over the snow" % [depth, over])


## Under the snow the climber's node stands higher than anywhere else (0.9 m over
## the soles): nothing of that is seen when they are buried or come out again
func _check_into_the_debris() -> void:
	_player.set("gear_state", _gear_script.call("create_standard_loadout"))
	_player.set("terrain_service", _level_ground())
	for depth: float in [0.3, 0.6]:
		_stand_on(0.0, "BOOTS")
		var farthest := 0.0
		var stride := 0.0
		var last := 0.0
		var soles := [Vector3.ZERO, Vector3.ZERO]
		var before := ""
		for i in 240:
			var now := "CARRIED" if i < 60 else ("BURIED" if i < 150 else "ON_FOOT")
			_player.global_position.y = {"CARRIED": 0.35 - depth * 0.5, "BURIED": 0.9 - depth, "ON_FOOT": 0.1}[now]
			_step(_activity(now), depth if now != "ON_FOOT" else 0.0, Vector3.ZERO)
			var head: float = _player.global_position.y + (_model.transform * (_rig.call("joint", &"Head") as Vector3)).y
			if now != before and i > 0:
				farthest = maxf(farthest, absf(head - last))
			for side in 2:
				var at: Vector3 = _player.global_transform * _sole(side)
				if i > 0:
					stride = maxf(stride, at.distance_to(soles[side]))
				soles[side] = at
			last = head
			before = now
		_expect(farthest < 0.05, "%.1f m deep, the head goes in and out of the snow without a jump (%.2f m)" % [depth, farthest])
		_expect(stride < 0.15, "and so do the boots (%.2f m in a frame at most)" % stride)
	(_player.get("terrain_service") as Node).free()
	_player.set("terrain_service", null)


# =============================================================================
# ROPE WORK
# =============================================================================

## Whether the rope, the sling or the peg is to be seen
func _is_drawn(rope_name: String) -> bool:
	return (_model.get_node(rope_name) as Node3D).visible


## Work at an anchor, its amount going from one value to another in some
## seconds. Returns the furthest a fist went in one frame, seen from the body (m).
func _build(from: float, to: float, seconds: float) -> float:
	var furthest := 0.0
	var frames := roundi(seconds / TICK)
	for i in frames:
		var before: Array[Vector3] = [_rig.call("fist", 0).origin, _rig.call("fist", 1).origin]
		_step(_activity("ANCHOR"), lerpf(from, to, float(i) / frames), Vector3.ZERO)
		for side in 2:
			furthest = maxf(furthest, before[side].distance_to(_rig.call("fist", side).origin))
	return furthest


func _begin_anchor() -> void:
	_stand_on(20.0)
	_player.set("gear_state", _gear_script.call("create_standard_loadout"))
	for i in 10:
		_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO)


## What is built is what is there, the hands do not leap from one job to the
## next, and the rope goes down the slope
func _check_anchor() -> void:
	var made: float = _sense_script.get_script_constant_map()["ANCHOR_MADE"]
	var tested: float = _sense_script.get_script_constant_map()["ANCHOR_TESTED"]
	_begin_anchor()
	var furthest := _build(0.0, made, 20.0)
	_expect(_is_drawn("Peg") and _is_drawn("Sling"), "an anchor that is made can be seen")
	furthest = maxf(furthest, _build(made, tested, 3.0))
	furthest = maxf(furthest, _build(tested, 0.99, 8.0))
	var rope: MeshInstance3D = _model.get_node("Rope")
	var lies: AABB = rope.global_transform * rope.mesh.get_aabb()
	_expect(rope.visible and lies.position.z < -4.0 and lies.end.z < 1.5,
		"the thrown rope lies down the slope, not up it (%.1f m down, %.1f m up)" % [-lies.position.z, lies.end.z])
	_expect(furthest < 0.2, "and the hands went there without a leap (%.2f m in a frame at most)" % furthest)

	# Given up when it was hardly begun
	_begin_anchor()
	_build(0.0, 0.04, 1.5)
	var seen := false
	for i in 50:
		_build(-1.0 + i / 50.0, -0.98 + i / 50.0, 0.1)
		seen = seen or _is_drawn("Peg") or _is_drawn("Sling")
	_expect(not seen, "an anchor given up at once was never there")

	# It did not hold
	_begin_anchor()
	_build(0.0, made, 12.0)
	_build(made, tested, 3.0)
	var highest := 0.0
	var leap := 0.0
	for i in 40:
		leap = maxf(leap, _build(i * 0.004, i * 0.004 + 0.004, 0.1))
		highest = maxf(highest, _rig.call("joint", &"Hips").y)
	_expect(highest > 0.85 and leap < 0.2, "after one that did not hold the climber gets up for the next (hips at %.2f m, %.2f m in a frame at most)"
			% [highest, leap])


## A replay is wound from far off to an anchor being built: the rope on the snow is
## drawn as thick as it is from where the camera is now
func _check_rope_from_afar() -> void:
	var made: float = _sense_script.get_script_constant_map()["ANCHOR_MADE"]
	_begin_anchor()
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	camera.global_position = _player.global_position + Vector3(0.0, 40.0, 300.0)
	_build(0.0, made * 0.5, 8.0)
	var heap: MeshInstance3D = _model.get_node("RopeHeap")
	var from_afar := heap.mesh.get_aabb().size.y
	camera.global_position = _player.global_position + Vector3(0.0, 3.0, 6.0)
	_build(made * 0.5, made * 0.5, 0.1)
	var from_near := heap.mesh.get_aabb().size.y
	_expect(heap.visible and from_near < 0.2 and from_afar > from_near * 2.0,
		"the heap of rope is as thick as it is seen (%.2f m high from afar, %.2f m from near)" % [from_afar, from_near])
	camera.free()


## A rope that sticks is not seen to come down
func _check_stuck_rope() -> void:
	var jammed: int = _sense_script.get_script_constant_map()["JAMMED"]
	for sticks in [false, true]:
		_stand_on(5.0)
		_player.set("gear_state", _gear_script.call("create_standard_loadout"))
		var coiled := false
		var hung := true
		for i in 600:
			_step(_activity("PULL_ROPE"), i / 600.0, Vector3.ZERO, TICK, jammed if sticks else 0)
			coiled = coiled or &"rope_hank" in _in_hand()
			var rope: MeshInstance3D = _model.get_node("Rope")
			hung = hung and rope.visible and (rope.global_transform * rope.mesh.get_aabb()).end.y > 4.0
		_expect(coiled != sticks and hung == sticks, "a rope that %s" % ("sticks stays up there to the end" if sticks else "comes down is coiled"))
		# Out of the hands and onto the pack, not in both
		var twice := 0
		for i in 60:
			_step(_activity("ON_FOOT"), 0.0, Vector3.ZERO)
			twice += int(&"rope_hank" in _in_hand() and _is_shown(&"pack_rope"))
		_expect(twice == 0 and _is_shown(&"pack_rope"), "and is on the pack once the hands are empty (there twice for %d frames)" % twice)


## Turning from a walk to a face, the axe goes from hand to hand without a jump
func _check_turning_to_climb() -> void:
	for turn: float in [90.0, 180.0]:
		var slope := 38.0 if turn < 135.0 else 50.0
		var down := Vector3(0.0, -tan(deg_to_rad(slope)), -1.0)
		_stand_on(slope)
		_player.set("gear_state", _gear_script.call("create_standard_loadout"))
		var worst := 0.0
		var before := [Vector3.INF, Vector3.INF]
		for i in 210:
			if i < 60:
				_step(_activity("ON_FOOT"), 0.0, down * 1.2)
			else:
				_player.rotation.y = move_toward(_player.rotation.y, deg_to_rad(turn), 2.5 * TICK)
				_step(_activity("CLIMB"), 0.0, down * 0.3)
			for side in 2:
				var hand: Vector3 = _rig.call("joint", [&"LeftHand", &"RightHand"][side])
				if i > 60:
					worst = maxf(worst, hand.distance_to(before[side]))
				before[side] = hand
		_expect(worst < 0.13, "turning %d degrees to climb, no hand jumps (moved %.3f m in a frame at most)" % [turn, worst])


## Up the ice GearAudioManager is what is heard: no steps on the snow above
func _check_climbing_steps() -> void:
	var planted := [0]
	var count := func(_foot: StringName, _surface: int) -> void: planted[0] += 1
	_animation.connect("footstep_triggered", count)
	_stand_on(5.0)
	for i in 600:
		_step(_activity("CREVASSE"), i / 600.0 * 0.8, Vector3(0.0, 0.25, 0.0))
	_expect(planted[0] == 0, "no footsteps are heard on a crevasse's wall (%d)" % planted[0])
	_stand_on(50.0)
	_player.rotation.y = PI
	for i in 600:
		_step(_activity("CLIMB"), 0.0, Vector3(0.0, -tan(deg_to_rad(50.0)), -1.0) * 0.25)
	_expect(planted[0] >= 4, "but on a face they are (%d in 10 s)" % planted[0])
	_animation.disconnect("footstep_triggered", count)


## On top of a face, where the ground in front is nearly level, the climber
## stands up instead of holding on to it
func _check_top_of_a_face() -> void:
	var script := GDScript.new()
	script.source_code = "extends \"res://src/systems/terrain/terrain_service.gd\"\n" \
		+ "func has_terrain_at(_at: Vector3) -> bool:\n\treturn true\n" \
		+ "func get_height_at(at: Vector3) -> float:\n\treturn at.z * (0.1 if at.z > 0.0 else 1.6)\n"
	script.reload()
	var edge: Node = script.new()
	_stand_on(52.0)
	_player.set("gear_state", _gear_script.call("create_standard_loadout"))
	_player.rotation.y = PI
	_player.set("terrain_service", edge)
	var over := {}
	for from_edge: float in [0.1, -1.5]:
		_player.global_position = Vector3(0.0, float(edge.call("get_height_at", Vector3(0.0, 0.0, from_edge))), from_edge)
		_sense.call("reset")
		for i in 180:
			_step(_activity("CLIMB"), 0.0, Vector3.ZERO)
		var hips: Vector3 = _rig.call("joint", &"Hips")
		var soles := 0.0
		for side in 2:
			soles += (_rig.call("sole", side) as Transform3D).origin.y * 0.5
		over[from_edge] = hips.y - soles
	_player.set("terrain_service", null)
	edge.free()
	_expect(over[0.1] > 0.75, "on top of a face the climber stands (hips %.2f m over the soles)" % over[0.1])
	_expect(over[-1.5] > 0.6, "and hangs on below it (%.2f m)" % over[-1.5])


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
