extends SceneTree
## Headless check that runs set aside on ground of another shape are carried on
## with, on the ground there is now: as far down it as they were, with the body,
## the pack, the clock and the weather they had, and without the places that are
## no longer there.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_old_runs.gd
##
## The saves in tests/old_runs were written by the game as it was before the long
## mountains (TerrainService.GROUND_SHAPE 3, commit f9d2632), each by playing a
## run there to the place its name says and pressing Save and Quit; they are kept
## compressed (Zstandard):
##   descent.dat  The North Face, 45 % of the way down
##   up.dat       The Knife Edge, full route, half the way up from base camp
##   down.dat     The Knife Edge, full route, 30 % of the way down from the summit
## Others are made of these by leaving things out, as older files do.
##
## A "-s" script is compiled before the autoloads exist (see smoke_goal.gd).

const OLD_RUNS := "res://tests/old_runs/%s.dat"
const TEST_SUSPEND := "user://suspended_run_test_old_runs.dat"
const TEST_TIMER := "user://speedrun_test_old_runs.json"

var _state_manager: Node
var _enums: Node
var _locator: Node
var _main: Node
var _saves: Node
var _said: Array[String] = []
var _failures: Array[String] = []
var _checks := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	if _state_manager == null or _enums == null or _locator == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	_main = (load("res://src/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)
	await _wait(10)
	_locator.get_service("GameSettings").persist = false
	_locator.get_service("SpeedrunTimer").data_path = TEST_TIMER
	_locator.get_service("SpeedrunTimer").personal_bests = {}
	_saves = _locator.get_service("SaveManager") as Node
	_saves.suspend_path = TEST_SUSPEND
	root.get_node("/root/EventBus").diegetic_message.connect(func(text: String, _seconds: float) -> void: _said.append(text))

	await _check_a_descent()
	await _check_on_the_way_up()
	await _check_after_the_summit()
	await _check_files_with_things_missing()
	_finish("")


# =============================================================================
# THE RUNS
# =============================================================================

func _check_a_descent() -> void:
	var old := _load_old("descent")
	if old.is_empty() or not await _continue(old, "a descent"):
		return
	var run: Object = _state_manager.current_run
	var terrain: Object = _locator.get_service("TerrainService")
	_check_place(old, "a descent", false)
	_check_kept(old, "a descent")
	_check_left_behind(old, "a descent")
	var hud: Node = _main.get("descent_hud")
	hud.refresh()
	_expect(absi(int(hud._descended_text(run)) - roundi(_old_share(old) * 100.0)) <= 4, "the HUD says as much (%s, was %.0f %%)" % [hud._descended_text(run), _old_share(old) * 100.0])

	# Set aside once more: this time it is where it was left, and nothing is said
	var stood: Vector3 = await _walk_a_little()
	var samples: int = run.path_history.size()
	_said.clear()
	await _save_and_quit()
	var again: Dictionary = _saves.load_suspended_run()
	_expect(int(again["run"]["ground_shape"]) == 3 and int(again["world"]["mountain"]["terrain"]["shape"]) == terrain.GROUND_SHAPE,
		"set aside again it is on this ground, and still says where it began")
	((_main.get("main_menu") as Node).get("continue_button") as Button).pressed.emit()
	await _wait(80)
	run = _state_manager.current_run
	var player: Node3D = _locator.get_service("PlayerController") as Node3D
	_expect(run != null and player.global_position.distance_to(stood) < 1.5 and run.path_history.size() >= samples,
		"picked up again it stands where it was left, with the path since")
	_expect(not _said.has(_line()), "and is not brought over twice")

	# Home: a run like any other but for the records
	var database: Object = _locator.get_service("MountainDatabase")
	var progress: Object = database.get_progress("north_face")
	var bests := [progress.best_time, progress.best_score]
	var from: float = player.global_position.y
	player.global_position = terrain.find_footing(terrain.corridor[-40]) + Vector3.UP
	await _wait(40)
	player.global_position = terrain.goal_position + Vector3.UP
	await _wait(40)
	_expect(int(_state_manager.current_state) == int(_enums.GameState["RESOLUTION"]) and run.is_complete, "it comes home")
	_expect(_locator.get_service("SpeedrunTimer").personal_bests.is_empty(), "its time is no best time for this ground")
	_expect([progress.best_time, progress.best_score] == bests and bool(progress.logbook[0].get("old_map", false)),
		"nor in the mountain's records: the logbook files it with the old map")
	var history: Object = _saves.get_history()
	_expect(history.entries[0].ground_shape == 3 and absf(history.entries[0].descent_meters - (from - terrain.goal_position.y)) < 80.0,
		"and the history has what was come down here (%.0f m)" % history.entries[0].descent_meters)
	_state_manager.transition_to(int(_enums.GameState["POST_GAME"]))
	await _wait(10)
	((_main.get("post_game_screen") as Node).get("watch_button") as Button).pressed.emit()
	await _wait(10)
	var replays: Node = _locator.get_service("ReplayPlayer") as Node
	replays.pause()
	replays.seek(replays.get_start())
	await _wait(3)
	_expect((_main.get("replay_screen") as Control).visible and absf(player.global_position.y - from) < 30.0,
		"the replay begins where the run was put (%.0f m off in height)" % absf(player.global_position.y - from))
	((_main.get("replay_screen") as Node).get("close_button") as Button).pressed.emit()
	await _wait(5)
	await _to_the_menu()


func _check_on_the_way_up() -> void:
	var old := _load_old("up")
	if old.is_empty() or not await _continue(old, "a climb"):
		return
	var run: Object = _state_manager.current_run
	var player: Node3D = _locator.get_service("PlayerController") as Node3D
	_check_place(old, "a climb", true)
	_check_kept(old, "a climb")
	_check_left_behind(old, "a climb")
	_expect(run.is_full_route() and int(run.phase) == int(_enums.RunPhase["ASCENT"]) and not run.summit_reached, "it is still on the way up")
	_expect(_main.get("high_camp") != null and _main.high_camp.position.distance_to(run.high_camp) < 0.1, "from the high camp, which stands there")
	await _wait(30)
	_expect(int(_state_manager.current_state) == int(_enums.GameState["DESCENT"]), "being put there is no turning back")
	player.global_position = _locator.get_service("TerrainService").start_position + Vector3.UP
	await _wait(20)
	_expect(run.summit_reached, "and the summit is still to be reached")
	await _to_the_menu()


func _check_after_the_summit() -> void:
	var old := _load_old("down")
	if old.is_empty() or not await _continue(old, "a way home"):
		return
	var run: Object = _state_manager.current_run
	var player: Node3D = _locator.get_service("PlayerController") as Node3D
	_check_place(old, "a way home", false)
	_check_kept(old, "a way home")
	_check_left_behind(old, "a way home")
	_expect(run.is_full_route() and int(run.phase) == int(_enums.RunPhase["DESCENT"]) and run.summit_reached, "the summit stays climbed")
	await _walk_a_little()
	player.global_position = _locator.get_service("TerrainService").goal_position + Vector3.UP
	await _wait(40)
	_expect(int(_state_manager.current_state) == int(_enums.GameState["RESOLUTION"]) and run.route_score != null, "it comes home and is scored (%s)" % (run.route_score.get_title() if run.route_score != null else "not"))
	await _to_the_menu()


## Files that lack what later versions wrote, or have something else there
func _check_files_with_things_missing() -> void:
	var cases := {
		"no word of the ground": func(old: Dictionary) -> void: old["world"]["mountain"].erase("terrain"),
		"nothing of the mountain": func(old: Dictionary) -> void: old["world"].erase("mountain"),
		"nothing of the world": func(old: Dictionary) -> void: old.erase("world"),
		"no recording, no climber": func(old: Dictionary) -> void:
			old["world"].erase("recording")
			old["world"].erase("player"),
		"no heights": func(old: Dictionary) -> void:
			old["run"].erase("start_elevation")
			old["run"].erase("target_elevation"),
		"no path, decisions or plan": func(old: Dictionary) -> void:
			for key: String in ["path_history", "path_timestamps", "path_modes", "decisions", "incidents", "metas"]:
				old["run"].erase(key),
		"nonsense in the places": func(old: Dictionary) -> void:
			old["world"]["mountain"]["terrain"] = "gone"
			old["world"]["player"]["position"] = Vector3(1.0e6, -50.0, 1.0e6)
			old["world"]["recording"] = 7
			old["run"]["current_elevation"] = -9.0e9,
	}
	for what: String in cases:
		var old := _load_old("down")
		if old.is_empty():
			return
		(cases[what] as Callable).call(old)
		if not await _continue(old, what):
			continue
		var run: Object = _state_manager.current_run
		var player: Node3D = _locator.get_service("PlayerController") as Node3D
		var terrain: Object = _locator.get_service("TerrainService")
		var ground: float = terrain.get_height_at(player.global_position)
		_expect(terrain.has_terrain_at(player.global_position) and absf(player.global_position.y - ground) < 2.5, "%s: the climber stands on the mountain" % what)
		_expect(_flat(player.global_position, terrain.goal_position) > terrain.goal_radius and run.get_descent_progress() < 0.99, "%s: with some of the way to go" % what)
		await _seconds(0.5)
		_expect(int(_state_manager.current_state) == int(_enums.GameState["DESCENT"]), "%s: and the day goes on" % what)
		await _to_the_menu()


# =============================================================================
# WHAT IS EXPECTED OF ALL
# =============================================================================

## Share of the height between top and bottom that was behind them
func _old_share(old: Dictionary) -> float:
	var run: Dictionary = old["run"]
	return (float(run["start_elevation"]) - float(run["current_elevation"])) / (float(run["start_elevation"]) - float(run["target_elevation"]))


func _check_place(old: Dictionary, what: String, climbing: bool) -> void:
	var run: Object = _state_manager.current_run
	var terrain: Object = _locator.get_service("TerrainService")
	var player: Node3D = _locator.get_service("PlayerController") as Node3D
	var here: Vector3 = player.global_position
	var top: float = terrain.start_position.y
	var was := _old_share(old)
	var now: float = (top - here.y) / (top - terrain.goal_position.y)
	if climbing:
		# (of the climb: from base camp then, from the high camp now)
		var summit: float = _locator.get_service("MountainDatabase").get_mountain(run.mountain_id).summit_elevation
		was = (float(old["run"]["current_elevation"]) - float(old["run"]["target_elevation"])) / (summit - float(old["run"]["target_elevation"]))
		now = (here.y - run.high_camp.y) / (top - run.high_camp.y)
	_expect(was > 0.2 and was < 0.8 and absf(now - was) < 0.05, "%s: as far along as it was (%.0f %%, was %.0f %%)" % [what, now * 100.0, was * 100.0])
	var beside := INF
	var next := 0
	for i in range(terrain.corridor.size()):
		if _flat(terrain.corridor[i], here) < beside:
			beside = _flat(terrain.corridor[i], here)
			next = i
	_expect(beside < 41.0, "%s: on the line, or a few steps from it (%.0f m)" % [what, beside])
	_expect(absf(here.y - terrain.get_height_at(here)) < 1.5 and terrain.get_slope_at(here) < 36.0, "%s: on ground to stand on (%.0f degrees)" % [what, terrain.get_slope_at(here)])
	var ahead: Vector3 = terrain.corridor[clampi(next + (-15 if climbing else 15), 0, terrain.corridor.size() - 1)] - here
	var facing: Vector3 = -player.global_transform.basis.z
	_expect(Vector2(facing.x, facing.z).normalized().dot(Vector2(ahead.x, ahead.z).normalized()) > 0.5, "%s: facing the way they go" % what)
	var from: float = run.high_camp.y if climbing else top
	_expect(absf(run.start_elevation - from) < 1.0 and absf(run.target_elevation - terrain.goal_position.y) < 0.1, "%s: measured by the heights of this ground" % what)


func _check_kept(old: Dictionary, what: String) -> void:
	var run: Object = _state_manager.current_run
	var saved: Dictionary = old["run"]
	_expect(run.run_id == saved["run_id"], "%s: it is that run" % what)
	var body: Dictionary = saved["body_state"]
	_expect(absf(run.body_state.fatigue - float(body["fatigue"])) < 0.05 and absf(run.body_state.hydration - float(body["hydration"])) < 0.05
		and absf(run.body_state.cold_exposure - float(body["cold_exposure"])) < 0.06 and run.body_state.injuries.size() == 1,
		"%s: the body is as it was (%.2f, %.2f, %.2f)" % [what, run.body_state.fatigue, run.body_state.hydration, run.body_state.cold_exposure])
	var crampons: Object = run.gear_state.get_item(int(_enums.GearType["CRAMPONS"]))
	_expect(crampons != null and absf(crampons.condition_value - 0.65) < 0.02 and int((_locator.get_service("PlayerController") as Node).footwear) == int(_enums.Footwear["BOOTS"]),
		"%s: so are the pack and the boots" % what)
	var time: Node = _locator.get_service("TimeService") as Node
	_expect(absf(time.current_time - float(saved["current_time"])) < 0.2 and run.game_time_elapsed >= float(saved["game_time_elapsed"]) and run.distance_traveled >= float(saved["distance_traveled"]),
		"%s: the clock and the day so far go on (%.2f, was %.2f)" % [what, time.current_time, float(saved["current_time"])])
	var weather: Node = _locator.get_service("WeatherService") as Node
	var sky: Dictionary = old["world"]["environment"]["weather"]
	_expect(weather.weather_windows.size() == (sky["windows"] as Array).size(), "%s: under the same day's weather (%d windows)" % [what, weather.weather_windows.size()])


func _check_left_behind(old: Dictionary, what: String) -> void:
	var run: Object = _state_manager.current_run
	var terrain: Object = _locator.get_service("TerrainService")
	_expect((old["run"]["path_history"] as PackedVector3Array).size() > 20 and run.path_history.size() < 10, "%s: the path begins anew (%d samples, were %d)" % [
		what, run.path_history.size(), (old["run"]["path_history"] as PackedVector3Array).size()])
	_expect((old["run"]["metas"] as Dictionary).has("planned_route") and not run.has_meta("planned_route") and not run.has_meta("planned_ascent") and not run.has_meta("guide_route"),
		"%s: the plan is gone" % what)
	_expect(not terrain.modified and (terrain.get_changes()["heights"] as Dictionary).is_empty(), "%s: the ground is as new" % what)
	var avalanches: Object = _locator.get_service("AvalancheSystem")
	_expect(not (old["world"]["mountain"]["avalanches"]["settled"] as Array).is_empty() and avalanches._settled.is_empty(), "%s: nothing has slid on it" % what)
	var recording: Object = _locator.get_service("RecordingService").get_current_recording()
	var summit: Vector3 = terrain.start_position
	_expect(recording.run_id == run.run_id and recording.frame_count() > 0 and recording.frame_count() < 200 and recording.position_at(0).distance_to(summit) > 40.0,
		"%s: the recording begins here (%d frames)" % [what, recording.frame_count()])
	_expect(_said.count(_line()) == 1, "%s: and one line says so" % what)


# =============================================================================
# HELPERS
# =============================================================================

func _line() -> String:
	return (load("res://src/systems/save/old_ground.gd") as GDScript).get_script_constant_map()["SAYS"]


func _load_old(which: String) -> Dictionary:
	var file := FileAccess.open_compressed(OLD_RUNS % which, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if not _expect(file != null, "there is an old save to try (%s)" % which):
		return {}
	var old: Dictionary = file.get_var(false)
	file.close()
	return old


## The menu, with this run set aside, and Continue
func _continue(old: Dictionary, what: String) -> bool:
	var file := FileAccess.open(TEST_SUSPEND, FileAccess.WRITE)
	file.store_var(old, false)
	file.close()
	_said.clear()
	var menu: Control = _main.get("main_menu")
	menu.refresh()
	var button: Button = menu.get("continue_button")
	if not _expect(button.visible, "%s: the menu offers to go on with it" % what):
		return false
	button.pressed.emit()
	await _wait(80)
	return _expect(int(_state_manager.current_state) == int(_enums.GameState["DESCENT"]) and _state_manager.current_run != null
		and _locator.get_service("PlayerController") != null, "%s: it goes on" % what)


func _walk_a_little() -> Vector3:
	var player: Node3D = _locator.get_service("PlayerController") as Node3D
	player.posture.micro_slip_probability_scale = 0.0
	Input.action_press("move_forward")
	await _seconds(4.0)
	Input.action_release("move_forward")
	await _seconds(1.0)
	return player.global_position


func _save_and_quit() -> void:
	# (nobody is set aside in mid-air or while they get up)
	for i in range(40):
		if String(_main.get_suspend_block_reason()).is_empty():
			break
		await _seconds(0.25)
	_state_manager.toggle_pause()
	await _wait(10)
	((_main.get("pause_menu") as Node).get("save_quit_button") as Button).pressed.emit()
	await _wait(20)


## Back to the main menu, the run forgotten
func _to_the_menu() -> void:
	if int(_state_manager.current_state) == int(_enums.GameState["DESCENT"]):
		await _save_and_quit()
	else:
		if int(_state_manager.current_state) == int(_enums.GameState["RESOLUTION"]):
			_state_manager.transition_to(int(_enums.GameState["POST_GAME"]))
			await _wait(10)
		_state_manager.transition_to(int(_enums.GameState["MAIN_MENU"]))
		await _wait(10)
	_saves.clear_suspended_run()
	_expect(int(_state_manager.current_state) == int(_enums.GameState["MAIN_MENU"]), "back at the menu")


func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _seconds(seconds: float) -> void:
	for i in range(int(ceil(seconds * 60.0))):
		await physics_frame


func _wait(frames: int) -> void:
	for i in range(frames):
		await process_frame


func _expect(ok: bool, what: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(what)
	print("[test_old_runs] %s: %s" % ["ok" if ok else "FAILED", what])
	return ok


func _finish(problem: String) -> void:
	if _saves != null:
		_saves.clear_suspended_run()
	if FileAccess.file_exists(TEST_TIMER):
		DirAccess.remove_absolute(TEST_TIMER)
	if not problem.is_empty():
		_failures.append(problem)
	if _failures.is_empty():
		print("[test_old_runs] PASS (%d checks)" % _checks)
	else:
		print("[test_old_runs] FAIL: %d problem(s): %s" % [_failures.size(), "; ".join(_failures)])
	quit(0 if _failures.is_empty() else 1)
