extends SceneTree
## Photographs every map of the game, for looking at: the plan (as it opens, with a
## guidebook line, closer, and as a whole), the map in the hands, the map check of
## the pause menu and the replay on the map.
##
## Needs a display (xvfb works, headless does not):
##   mkdir -p /tmp/maps && xvfb-run -a -s "-screen 0 1280x1024x24" \
##     godot --path . --rendering-driver opengl3 --audio-driver Dummy \
##     -s res://tests/map_studio.gd -- --mountain=long_way_down --out=/tmp/maps
##
## (A "-s" script is compiled before the autoloads are there: they are reached as
## nodes, and the game's classes with load().)

const SETTLE := 12

var _out: String = "/tmp"
var _mountain: String = "long_way_down"
var _main: Node = null
var _states: Dictionary = {}
var _manager: Node = null


func _init() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			_out = arg.trim_prefix("--out=")
		elif arg.begins_with("--mountain="):
			_mountain = arg.trim_prefix("--mountain=")
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(_out)
	_manager = root.get_node("GameStateManager")
	_states = root.get_node("GameEnums").GameState
	var locator: Node = root.get_node("ServiceLocator")
	_main = (load("res://src/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)
	await _wait(SETTLE)
	var settings: Node = locator.get_service("GameSettings")
	settings.persist = false
	locator.get_service("MountainDatabase").select_mountain(_mountain, true)

	for state: String in ["MOUNTAIN_SELECT", "LOADOUT_CONFIG", "PLANNING"]:
		_manager.transition_to(int(_states[state]))
		await _wait(SETTLE)
	var plan: Control = null
	while plan == null:
		await process_frame
		plan = _main.get("planning_screen")
	await _wait(2)
	_shot("plan_printing")
	var terrain: Node = locator.get_service("TerrainService")
	var survey: GDScript = load("res://src/systems/planning/route_survey.gd")
	while not survey.is_drawn(terrain):
		await process_frame
	await _wait(SETTLE)
	_shot("plan")
	var map: Control = plan.map_display
	plan._on_guide_pressed(1)
	(plan.find_child("Tabs", true, false) as TabContainer).current_tab = 1
	map.strip.grab_focus()
	map.centre_on(Vector2(terrain.corridor[terrain.corridor.size() / 2].x, terrain.corridor[terrain.corridor.size() / 2].z))
	await _wait(SETTLE)
	_shot("plan_middle")
	map.zoom_at(map.size * 0.5, 2.2)
	await _wait(SETTLE)
	_shot("plan_close")
	map.zoom_at(map.size * 0.5, 0.01)
	map.show_slope_shading = false
	await _wait(SETTLE)
	_shot("plan_whole")
	map.show_slope_shading = true
	plan._on_follow_pressed()

	plan.confirm_button.pressed.emit()
	root.disable_3d = true
	while int(_manager.current_state) != int(_states["DESCENT"]):
		await process_frame
	await _wait(SETTLE)
	var player: CharacterBody3D = locator.get_service("PlayerController")
	var run: Object = _manager.current_run
	# Some of the way down
	var corridor: PackedVector3Array = terrain.corridor
	for i in range(0, int(corridor.size() * 0.45), 3):
		run.path_history.append(corridor[i] + Vector3(sin(i * 0.03) * 14.0, 0.0, 0.0))
		run.path_timestamps.append(float(i) * 0.001)
		run.path_modes.append(0 if i % 900 < 500 else 3)
	var at: Vector3 = corridor[int(corridor.size() * 0.45)]
	at.y = terrain.get_height_at(at) + 0.6
	player.global_position = at
	run.position = at
	await _wait(SETTLE)
	var in_hands: Control = _main.get("physical_map")
	in_hands.open_map()
	await _wait(45)
	_shot("in_the_hands")
	in_hands.close_map()
	await _wait(30)

	_manager.transition_to(int(_states["PAUSED"]))
	await _wait(SETTLE)
	_main.get("pause_menu").map_button.pressed.emit()
	await _wait(SETTLE * 2)
	_shot("map_check")
	_main.get("map_check_overlay").close_button.pressed.emit()
	await _wait(SETTLE)

	var replay: Control = (load("res://src/ui/analysis/topo_replay_visualization.gd") as GDScript).new()
	replay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_main.get("ui").add_child(replay)
	replay.show_visualization(run)
	await _wait(60)
	_shot("replay_drawing")
	replay._on_play_pressed()
	replay._seek(replay.total_duration * 0.6)
	await _wait(SETTLE)
	_shot("replay")
	quit()


## (The mountain behind the maps is drawn only for the picture: drawn by the
## processor, a frame of it takes seconds)
func _wait(frames: int) -> void:
	root.disable_3d = true
	for _i in range(frames):
		await process_frame
	root.disable_3d = false
	await process_frame
	await process_frame


func _shot(name: String) -> void:
	var image: Image = root.get_viewport().get_texture().get_image()
	var path := _out.path_join("%s_%s.png" % [_mountain, name])
	if image == null or image.save_png(path) != OK:
		push_error("[map_studio] no picture of %s" % name)
	else:
		print("[map_studio] %s" % path)
