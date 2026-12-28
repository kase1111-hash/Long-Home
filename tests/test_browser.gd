extends SceneTree
## What the browser build adds to the game (BrowserHost), without a browser.
##
## BrowserHost is only there in web builds. This puts one into the running
## game, with a stand-in for the page around it, and plays through what a
## browser does to a game: the mouse taken away, a click beside the game, a
## tab hidden, closed and opened again, a screen that must be drawn before a
## long wait, a run picked up again behind it. That the browser really behaves
## like this is not tested here.
##
## Run from the project root:
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_browser.gd
## Exits 0 on PASS and 1 on FAIL (prints "[test_browser] PASS" / "FAIL: ...").
##
## It uses a save file of its own (user://suspended_run_test_browser.dat).
##
## Implementation note: a "-s" script is compiled BEFORE the project autoloads
## are registered, so this file must not name GameStateManager, GameEnums,
## ServiceLocator or any project class_name at compile time (see
## tests/smoke_goal.gd).

const TEST_SUSPEND := "user://suspended_run_test_browser.dat"


## The page's side (window.longHome in tools/web/page/index.html)
class Page extends RefCounted:
	var kept: String = ""
	var room: int = 5_000_000
	var status: String = ""
	var listening: bool = false
	var playing: bool = false
	var picture: String = ""
	var pace: float = 1000.0 / 144.0
	var work: float = 12.0

	func listen(_hidden: Variant, _shown: Variant) -> void:
		listening = true

	func keepRun(text: String) -> bool:
		if text.length() > room:
			return false
		kept = text
		return true

	func keptRun() -> String:
		return kept

	func dropRun() -> void:
		kept = ""


var _state_manager: Node = null
var _states: Dictionary = {}
var _locator: Node = null
var _main: Node = null
var _failures: Array[String] = []
var _checks: int = 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	var enums := root.get_node_or_null("/root/GameEnums")
	if _state_manager == null or _locator == null or enums == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	_states = enums.GameState

	_main = (load("res://src/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)
	await _wait(10)
	_locator.get_service("GameSettings").persist = false
	var saves: Node = _locator.get_service("SaveManager") as Node
	saves.suspend_path = TEST_SUSPEND
	saves.clear_suspended_run()

	var page := Page.new()
	var host: Node = _add_host(page)
	_expect(page.listening, "the page is asked to say when it is hidden")
	var quality: Node = _locator.get_service("PictureQuality")
	_expect(is_equal_approx(quality.screen_pace, 1.0 / 144.0), "the page says how often the screen shows a picture")
	_expect(is_equal_approx(quality.whole_work.call(), 0.012), "and how long the last frame kept it busy")
	_expect(page.picture.begins_with("Automatic, step 1 of 7"), "and is told how much is drawn (%s)" % page.picture)
	var lacking := _symbols_without_glyph("res://src", ThemeDB.fallback_font.get_rids())
	_expect(lacking.is_empty(), "every symbol in the game's texts has a glyph (%s)" % lacking)

	# A descent, by way of the note about the wait
	_locator.get_service("MountainDatabase").select_mountain("knife_edge", true)
	_state_manager.transition_to(_states["MOUNTAIN_SELECT"])
	await _wait(2)
	_state_manager.transition_to(_states["LOADOUT_CONFIG"])
	await _wait(2)
	var loud := AudioServer.get_bus_volume_db(0)
	_state_manager.transition_to(_states["PLANNING"])
	await _wait(1)
	_expect(host.is_waiting() and _main.get("planning_screen") == null, "the wait is announced before the mountain is read")
	await _until(func() -> bool: return _main.get("planning_screen") != null, 30.0)
	_expect(not host.is_waiting() and _main.planning_screen.visible, "and the note goes when the plan is there")
	await _until(func() -> bool: return _main.planning_screen.route_valid, 30.0)

	# Back to the pack, and to a plan that is there already
	_state_manager.transition_to(_states["LOADOUT_CONFIG"])
	await _seconds(1.0)
	loud -= 20.0
	AudioServer.set_bus_volume_db(0, loud)
	_state_manager.transition_to(_states["PLANNING"])
	await _seconds(1.0)
	_expect(is_equal_approx(AudioServer.get_bus_volume_db(0), loud), "the player's volume is left alone when nothing is announced")
	await _until(func() -> bool: return _main.planning_screen.route_valid, 30.0)
	_main.planning_screen.confirm_button.pressed.emit()
	await _wait(1)
	_press(KEY_ESCAPE)
	_press(KEY_M)
	_expect(host.is_waiting() and _state() == "DESCENT", "Esc and the map do nothing during the wait")
	_expect(not page.playing, "nor do frames count for the page's measurements")
	await _until(func() -> bool: return root.disable_3d or not host.is_waiting(), 10.0)
	_expect(root.disable_3d and Engine.max_physics_steps_per_frame == 1, "nothing of the world is drawn while it is set up, and no picture has to catch up with the last one")
	_expect(host._cover.is_visible_in_tree() and host._cover.get_index() < host._note.get_index() and host._cover.get_global_rect() == root.get_visible_rect(),
		"behind the note is a plain ground")
	root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	await _until(func() -> bool: return _main.player != null and not host.is_waiting(), 40.0)
	_expect(_state() == "PAUSED" and _main.player != null, "a player who went away during the wait finds the descent paused")
	_expect(not root.disable_3d and not host._cover.visible and Engine.max_physics_steps_per_frame == 8, "with the world to see, and the game keeping its pace again")
	_expect(_state_manager.current_run.real_time_elapsed == 0.0, "the run's clock has not begun to run (%.2f s)" % _state_manager.current_run.real_time_elapsed)
	var avalanches: Node = _locator.get_service("AvalancheSystem")
	_expect(not avalanches.active or avalanches._first_left == 0, "the last day's avalanches that can be seen from the start lie there")
	_expect(not (_locator.get_service("EnvironmentService") as Node).get_visuals().horizon.is_building(), "and the land all round is there")
	root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_state_manager.toggle_pause()
	await _wait(2)
	await _until(func() -> bool: return _main.player.is_grounded, 10.0)
	_expect(_state() == "DESCENT" and _main.player.is_grounded, "and starts it")
	await _seconds(1.0)
	_expect(is_equal_approx(AudioServer.get_bus_volume_db(0), loud), "the sound is as loud as before the wait")
	_expect(_state() == "DESCENT" and host._prompt.visible, "without the mouse the game goes on, and says how to give it")
	_expect(page.playing and _state_manager.current_run.real_time_elapsed > 0.5, "and the page is told that it is being played, and the clock runs")
	_expect(quality._on, "and from here on its frames count for the automatic picture")
	_locator.get_service("GameSettings").set_value("picture", quality.Choice.LOW)
	_expect(page.picture.begins_with("Low: anti-aliasing off"), "a change of picture is passed on (%s)" % page.picture)
	_locator.get_service("GameSettings").set_value("picture", quality.Choice.AUTOMATIC)

	# The rehearsal behind the note: once out of all lamplight, and the lamps back
	var lamps := (_main.get("world") as Node).find_children("*", "OmniLight3D", true, false).filter(func(one: OmniLight3D) -> bool: return one.visible)
	var usual := root.msaa_3d
	quality.watch_anyway = true
	host._drawn_looks.clear()
	var over: Array[bool] = [false]
	var rehearse := func() -> void:
		await host.rehearse(_main.get("world"))
		over[0] = true
	rehearse.call()
	quality.watch_anyway = false
	var ground: Node3D = _locator.get_service("TerrainService").generator.mesh_parent
	var rings: Node3D = _locator.get_service("TerrainService").scatter.rings
	_expect(host._drawn_looks.is_empty() and not ground.visible and not rings.visible, "nothing new is drawn in the first picture but the sky")
	_expect(not lamps.is_empty() and lamps.all(func(one: OmniLight3D) -> bool: return not one.visible), "the rehearsal draws without the lamps (%d)" % lamps.size())
	var ahead: Array = _locator.get_service("AvalancheSystem").get_drawn_later()
	var missing := ahead.filter(func(one: GeometryInstance3D) -> bool: return not _is_drawn_ahead(root.get_camera_3d(), one))
	_expect(ahead.size() == 4 and missing.is_empty(), "with what an avalanche will show, before the first one comes (%d of %d missing)" % [missing.size(), ahead.size()])
	var programs := {}
	var not_ahead := 0
	for draw_set in _locator.get_service("TerrainService").scatter.rings.draw_sets:
		for ring in draw_set.rings:
			programs[[ring.material.shader, ring.shadow]] = true
	for program: Array in programs:
		if not root.get_camera_3d().get_children().any(func(child: Node) -> bool:
				return child is MultiMeshInstance3D and child.material_override is ShaderMaterial and child.material_override.shader == program[0] and child.cast_shadow == program[1]):
			not_ahead += 1
	_expect(programs.size() >= 4 and not_ahead == 0, "and what stands and lies further down, trees, rock and their shadows (%d of %d missing)" % [not_ahead, programs.size()])
	var drawn_in: Array[int] = []
	var brought: Array[int] = [0]
	var in_pieces := 0
	for i in 600:
		if over[0]:
			break
		in_pieces += int(not host._cover.visible and not (ground.visible and rings.visible))
		if root.msaa_3d not in drawn_in:
			drawn_in.append(root.msaa_3d)
		await _wait(1)
		if host._drawn_looks.size() > brought[-1]:
			brought.append(host._drawn_looks.size())
	_expect(ground.visible and rings.visible and not host._cover.visible, "and the whole world is to be seen when that is over")
	_expect(in_pieces == 0, "but not before: nobody sees it in pieces (%d pictures)" % in_pieces)
	var most_at_once := 0
	for i in range(1, brought.size()):
		most_at_once = maxi(most_at_once, brought[i] - brought[i - 1])
	_expect(over[0] and brought[1] == 1 and brought[-1] > 60 and most_at_once <= 32, "the looks of the world are brought in one by one, and more in a picture only as long as that is quick (%d, at most %d at once)" % [brought[-1], most_at_once])
	_expect(lamps.all(func(one: OmniLight3D) -> bool: return one.visible), "and lights them again")
	_expect(ahead.all(func(one: GeometryInstance3D) -> bool:
		return host._kept_looks.any(func(look: Material) -> bool: return _is_same_look(look, host.look_of(one)))),
		"the looks stay when what was drawn ahead is gone, or their programs would go too")
	for one: Node in ahead:
		one.queue_free()
	_expect(drawn_in == [1, 0, 2] and root.msaa_3d == usual, "it draws in every anti-aliasing the picture may come to, and goes back (%s)" % str(drawn_in))

	# Nothing may happen by chance from here on
	_main.player.posture.micro_slip_probability_scale = 0.0
	await _until(func() -> bool: return _main.get_suspend_block_reason().is_empty(), 10.0)

	# Esc: the browser takes the mouse back, and may or may not pass the key on
	host._had_mouse = true
	await _wait(2)
	_expect(_state() == "PAUSED" and paused and not page.playing, "losing the mouse pauses")
	_press(KEY_ESCAPE)
	await _wait(2)
	_expect(_state() == "PAUSED", "and the same Esc does not start it again")
	_expect(not page.kept.is_empty(), "the page has a copy of the run while it is paused")
	_expect(not saves.has_suspended_run(), "the place for Save and Quit stays free")

	# The tab is closed here, and the page opened again later
	var at: Vector3 = _main.player.global_position
	var copy := page.kept
	var later := Page.new()
	later.kept = copy
	var second: Node = _add_host(later)
	var record: Dictionary = saves.load_suspended_run()
	_expect(not record.is_empty() and str(record["run"].get("run_id", "")) == str(_state_manager.current_run.run_id)
		and (record["world"]["player"]["position"] as Vector3).is_equal_approx(at),
		"opened again, the main menu has that run to continue")
	_expect(later.kept.is_empty(), "and the page's copy is used up")
	var before := FileAccess.get_file_as_bytes(TEST_SUSPEND)
	var other: Dictionary = second._from_text(copy)
	other["run"]["run_id"] = "another"
	later.kept = second._to_text(other)
	second._take_kept_run()
	_expect(FileAccess.get_file_as_bytes(TEST_SUSPEND) == before, "a run already set aside is not replaced")
	saves.clear_suspended_run()
	for junk in ["nonsense", "12:bm90IGEgcnVu", "0:", ":", "-4:AAAA"]:
		later.kept = junk
		second._take_kept_run()
		if saves.has_suspended_run() or not later.kept.is_empty():
			_expect(false, "a copy that cannot be read is dropped (%s)" % junk)
	second.queue_free()
	# (It is the page of the first one again that knows how busy a frame was)
	_locator.get_service("PictureQuality").whole_work = func() -> float: return page.work / 1000.0

	# Back in the first tab
	_main.browser = host
	await _seconds(0.4)
	_press(KEY_ESCAPE)
	await _wait(2)
	_expect(_state() == "DESCENT" and page.kept.is_empty(), "going on uses the copy up: there is no going back to it")

	# Walking, and a click beside the game: the browser build tells the
	# window that the focus went, and nothing else
	Input.parse_input_event(_key(KEY_W, true))
	Input.flush_buffered_events()
	await _wait(3)
	root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	await _wait(2)
	_expect(_state() == "PAUSED", "a click beside the game pauses")
	root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_state_manager.toggle_pause()
	await _wait(3)
	# (In 4.2 the window lets them go by itself; the browser build is not made with it)
	if int(Engine.get_version_info()["hex"]) >= 0x040700:
		_expect(not Input.is_action_pressed("move_forward"), "keys held then are not held afterwards")
	Input.parse_input_event(_key(KEY_W, false))
	Input.flush_buffered_events()
	await _wait(2)

	# Another tab in front
	await _until(func() -> bool: return _main.get_suspend_block_reason().is_empty(), 10.0)
	host._on_page_hidden([])
	_expect(_state() == "PAUSED" and not page.kept.is_empty() and AudioServer.is_bus_mute(0),
		"a hidden tab is paused, kept and silent at once")
	host._on_page_shown([])
	_expect(not AudioServer.is_bus_mute(0) and _state() == "PAUSED", "and is heard again, still paused, when it is back")

	# Little room in the browser's storage, then none
	var whole := page.kept.length()
	_state_manager.toggle_pause()
	page.room = whole - 1
	_state_manager.toggle_pause()
	var cut: Dictionary = host._from_text(page.kept)
	_expect(not cut.is_empty() and (cut["world"]["recording"] as Dictionary).is_empty() and cut["world"].has("player"),
		"without room for the recording the run is kept without it")
	_state_manager.toggle_pause()
	page.room = 0
	_state_manager.toggle_pause()
	_state_manager.toggle_pause()
	await _wait(2)
	_expect(_state() == "DESCENT" and page.kept.is_empty(), "a page that cannot keep the run does no harm")
	page.room = 5_000_000

	# Paused again while the menu is still fading out
	_state_manager.toggle_pause()
	await _wait(2)
	_main.pause_menu._on_resume_pressed()
	await _seconds(0.05)
	root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	await _seconds(0.6)
	_expect(_state() == "PAUSED" and _main.pause_menu.visible, "pausing right after going on brings the menu up to stay")
	root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_state_manager.toggle_pause()
	await _wait(2)

	# The key that pauses without leaving full screen
	_press(KEY_P)
	await _wait(2)
	_expect(_state() == "PAUSED", "P pauses")
	_state_manager.toggle_pause()
	await _wait(2)

	# The run is over: nothing left to continue. (Not by complete_run, which
	# would file it in the real logbook of whoever runs this)
	_state_manager.toggle_pause()
	await _wait(1)
	_state_manager.transition_to(_states["RESOLUTION"])
	await _wait(3)
	_expect(page.kept.is_empty() and not saves.has_suspended_run(), "a run that is over is not kept")
	_expect(page.status.begins_with("RESOLUTION on knife_edge"), "the page knows where the player is (%s)" % page.status)

	# What it is filed in is written at once: a tab can be closed on the summary
	var written: Array[bool] = []
	saves.save_completed.connect(func(success: bool) -> void: written.append(success))
	_expect(root.get_node("/root/EventBus").run_ended.is_connected(host._on_run_ended), "the end of a run is heard")
	host._on_run_ended(_state_manager.current_run, 0)
	await _wait(2)
	_expect(written == [true], "and the logbook written")

	# The next descent, after a climber who froze: they are still there while
	# the wait is announced
	# (colder than cold, or they thaw a little in the first moment of it)
	_state_manager.current_run = null
	_main.player.body_state.cold_exposure = 2.0
	for state in ["POST_GAME", "MAIN_MENU", "MOUNTAIN_SELECT", "LOADOUT_CONFIG", "PLANNING"]:
		_state_manager.transition_to(_states[state])
		await _wait(2)
	await _until(func() -> bool: return _main.planning_screen.route_valid, 30.0)
	var fatal: Array[int] = []
	_locator.get_service("FatalEventManager").fatal_detected.connect(func(trigger: int) -> void: fatal.append(trigger))
	_main.planning_screen.confirm_button.pressed.emit()
	await _wait(1)
	await _until(func() -> bool: return not host.is_waiting(), 40.0)
	await _seconds(0.5)
	_expect(_state() == "DESCENT" and fatal.is_empty(),
		"a climber who froze does not take the next one along")

	# Set aside, and picked up again when there is another mountain: its own is made
	# ready behind the note, and nothing of the day goes on meanwhile
	_main.player.posture.micro_slip_probability_scale = 0.0
	await _until(func() -> bool: return _main.get_suspend_block_reason().is_empty(), 10.0)
	_state_manager.toggle_pause()
	await _wait(2)
	_main._on_save_and_quit()
	await _wait(5)
	var left: Dictionary = saves.load_suspended_run()
	_main._ensure_terrain_loaded("the_couloir")
	var snow: Node = _locator.get_service("AvalancheSystem")
	var played: Array[float] = []
	root.get_node("/root/EventBus").descent_ready.connect(func() -> void:
		played.append(_state_manager.current_run.real_time_elapsed), CONNECT_ONE_SHOT)
	_main._on_continue_pressed()
	var ticks := 0
	var slid := 0
	var end := Time.get_ticks_msec() + 60000
	while played.is_empty() and Time.get_ticks_msec() < end:
		await physics_frame
		ticks += 1
		if snow.active and played.is_empty():
			slid += 1
	_expect(ticks > 20 and not played.is_empty(), "a run on another mountain is picked up behind the note (%d ticks)" % ticks)
	_expect(not played.is_empty() and absf(played[0] - float(left["run"]["real_time_elapsed"])) < 0.05,
		"and its clock stands until the climber is there (%s, was %.2f s)" % [played, float(left["run"]["real_time_elapsed"])])
	_expect(slid == 0, "nor does the snow of the day before go on sliding (%d ticks)" % slid)
	saves.clear_suspended_run()
	_finish("")


## The characters of the texts in a folder's scripts and scenes that no font
## of the game can draw. A browser lends none of its own.
func _symbols_without_glyph(folder: String, fonts: Array[RID]) -> String:
	var lacking := ""
	for sub in DirAccess.get_directories_at(folder):
		lacking += _symbols_without_glyph(folder.path_join(sub), fonts)
	var text := RegEx.create_from_string("\"(?:[^\"\\\\]|\\\\.)*\"")
	for file in DirAccess.get_files_at(folder):
		if not (file.ends_with(".gd") or file.ends_with(".tscn")):
			continue
		for line in FileAccess.get_file_as_string(folder.path_join(file)).split("\n"):
			if line.strip_edges().begins_with("#"):
				continue
			for found in text.search_all(line):
				for symbol in found.get_string():
					var code := symbol.unicode_at(0)
					if code > 0x7E and not lacking.contains(symbol) and not fonts.any(func(rid: RID) -> bool:
							return TextServerManager.get_primary_interface().font_has_char(rid, code)):
						lacking += symbol
	return lacking


func _add_host(page: Page) -> Node:
	var host: Node = (load("res://src/systems/web/browser_host.gd") as GDScript).new()
	host._page = page
	host.run_to_keep = _main._run_to_keep
	_main.browser = host
	_main.add_child(host)
	return host


func _state() -> String:
	return _state_manager.get_state_name()


## Press and let go of a key (without a window, 4.2 does not hand on what goes
## through Input.parse_input_event)
func _press(key: Key) -> void:
	root.push_input(_key(key, true))
	root.push_input(_key(key, false))


func _key(key: Key, down: bool) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.keycode = key
	event.pressed = down
	return event


## Whether something of the same look stands in front of the camera
func _is_drawn_ahead(camera: Camera3D, thing: GeometryInstance3D) -> bool:
	return camera.get_children().any(func(child: Node) -> bool:
		return child is GeometryInstance3D and _look_of(child) == _look_of(thing))


func _is_same_look(a: Material, b: Material) -> bool:
	return a is StandardMaterial3D and b is StandardMaterial3D and a.shading_mode == b.shading_mode \
		and a.billboard_mode == b.billboard_mode and a.albedo_color == b.albedo_color


## What a browser makes a program of its own for
func _look_of(thing: GeometryInstance3D) -> Array:
	var many := thing as MultiMeshInstance3D
	var material := load("res://src/systems/web/browser_host.gd").look_of(thing) as StandardMaterial3D
	if material == null:
		return [thing]
	var is_cloud := thing is CPUParticles3D or many != null and many.multimesh.use_colors
	return [is_cloud, is_cloud or many != null, material.shading_mode, material.cull_mode, material.transparency,
		material.billboard_mode, material.albedo_color]


func _wait(frames: int) -> void:
	for i in range(frames):
		await process_frame


func _seconds(seconds: float) -> void:
	await create_timer(seconds).timeout


func _until(condition: Callable, seconds: float) -> void:
	var end := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not condition.call() and Time.get_ticks_msec() < end:
		await process_frame


func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_browser] ok: %s" % what)
	else:
		_failures.append(what)
		print("[test_browser] FAILED: %s" % what)


func _finish(fatal: String) -> void:
	if not fatal.is_empty():
		_failures.append(fatal)
	if _failures.is_empty():
		print("[test_browser] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_browser] FAIL: %d problem(s): %s" % [_failures.size(), "; ".join(_failures)])
		quit(1)
