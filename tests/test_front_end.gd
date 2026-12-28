extends SceneTree
## Front-end test: the screens around a descent and what they are fed.
##
## Run from the project root:
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_front_end.gd
## Exit code 0 on PASS, 1 on FAIL (prints "[test_front_end] PASS" / "FAIL: ...").
##
## What it covers:
##   - key moments: which recorded decisions and incidents are worth a line in
##     the logbook and on the map replay, and how the line reads (RunMoments)
##   - the lifetime record: achievements survive a save and a load, and the
##     main menu's Logbook builds from the save
##   - settings: each sound level reaches its bus, values are kept in range,
##     a bad settings file cannot put the game in a bad state, they survive a
##     restart, and the settings screen's controls read and write them
##
##   - the controls: every action has a key and a gamepad button; either can
##     be given to another action (the two change places), from the settings
##     service and from the Controls page; bindings survive a restart and a
##     bad file; the menus work without a mouse; on-screen text names the
##     control on the device in the player's hands; and on the mountain the
##     left stick walks, the right stick looks and Start pauses
##   - the day chosen at the hut: the climbs and weather windows are trades
##     (no option is simply better), the planning screen's pickers set the
##     day, the run starts at that hour, in that shape and in that weather,
##     and the day's weather moves on from it a step at a time, worse on a
##     less settled day and on a mountain whose weather turns fast
##   - Save and Quit, and Continue: a run can be set aside only standing and
##     in control; it is written to disk without being recorded as a result;
##     Continue puts back the mountain, the clock, the weather and its day,
##     the body, the pack, what is on the feet, where the climber stood and
##     the day's record so far, and the save is used up; a file this version
##     cannot read is refused; closing the window on a descent keeps it
##   - the run timer: off unless asked for; it shows the run's own clock (so a
##     run set aside and picked up again is timed in one piece) on the HUD and
##     the resolution screen; only a route brought home can be a best, kept
##     per mountain and per way round it
##   - the film crew's drone: it takes off beside the climber and stays with
##     them (walking, moved far away, in a storm), B switches the screen to
##     its camera and back, and a fatal sequence is watched through it, in
##     one take, from a distance, with nothing else on the screen
##
## The test never writes to the settings of whoever runs it: it turns the
## settings service's saving off, and where it tests saving it points the
## service at a file of its own. The same goes for the run it sets aside.
##
## Implementation note: a "-s" script is compiled BEFORE the project autoloads
## are registered, so this file must not name GameStateManager, GameEnums,
## ServiceLocator or any project class_name at compile time (see
## tests/smoke_goal.gd).

const MOUNTAIN := "knife_edge"

var _state_manager: Node = null
var _enums: Node = null
var _locator: Node = null
var _event_bus: Node = null
var _main: Node = null
var _failures: Array[String] = []
var _checks: int = 0

## The run timer's own file and bests, put back when the test ends
var _real_timer_path: String = ""
var _real_timer_bests: Dictionary = {}
var _real_timer_golds: Dictionary = {}


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	_event_bus = root.get_node_or_null("/root/EventBus")
	if _state_manager == null or _enums == null or _locator == null or _event_bus == null:
		_finish("autoloads missing; run with --path <project root>")
		return

	_test_key_moments()

	_main = (load("res://src/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)
	await _wait(5)
	await _test_lifetime_record()
	await _test_settings()
	await _test_controls()
	_test_day_options()
	_test_run_timer_rules()
	_test_records_from_the_old_map()
	if not await _plan_the_day_and_start():
		_finish("could not start a descent")
		return
	await _test_gamepad_on_the_mountain()
	if not await _test_save_and_continue():
		_finish("the run that was set aside did not come back")
		return
	await _test_drone()
	_finish("")


# =============================================================================
# KEY MOMENTS
# =============================================================================

func _test_key_moments() -> void:
	var moments: GDScript = load("res://src/ui/analysis/run_moments.gd") as GDScript
	var kinds: Dictionary = moments.Kind

	_expect(moments.describe("start_slide", {}, false) == "Started sliding", "a slide is a key moment")
	_expect(moments.describe("start_downclimb", {"slope": 41.6}, false) == "Began downclimbing (42°)",
		"a downclimb says how steep it was")
	_expect(moments.describe("obstacle_impact", {"object": "boulder"}, true) == "Hit a boulder"
		and moments.describe("obstacle_impact", {"object": "tree"}, true) == "Hit a tree",
		"a collision says what was hit")
	_expect(moments.describe("micro_slip", {}, true) == "", "the slips that happen all day are not listed")
	_expect(moments.describe("fall", {"severity": "TUMBLE"}, true) == "",
		"the risk system's jolt is not reported as a fall (the climber did not fall)")
	_expect(moments.describe("fall_from_slip", {}, true) == "Slipped and fell", "a real fall is")
	_expect(moments.describe("tension_shot", {}, false) == "" and moments.describe("cut", {}, false) == "",
		"the camera director's own decisions say nothing to the climber")
	_expect(moments.describe("something_new", {}, true) == "Something New",
		"an incident nobody wrote a line for is still listed")
	_expect(moments.describe("something_new", {}, false) == "", "a decision nobody wrote a line for is not")
	_expect(moments.describe("probe", {"hollow": false}, false) == ""
		and moments.describe("probe", {"hollow": true}, false) == "Probed a hidden crevasse",
		"probing is a moment only when it finds something")

	_expect(int(moments.kind_of("terminal_slide", true)) == int(kinds["FATAL"])
		and int(moments.kind_of("start_slide", false)) == int(kinds["SLIDE"])
		and int(moments.kind_of("deploy_rope", false)) == int(kinds["ROPE"])
		and int(moments.kind_of("whumpf", false)) == int(kinds["HAZARD"])
		and int(moments.kind_of("hard_landing", true)) == int(kinds["HURT"])
		and int(moments.kind_of("summit_reached", false)) == int(kinds["DECISION"]),
		"moments are sorted into kinds for the map's colours")

	_expect(moments.elapsed(1.25) == "1:15" and moments.elapsed(0.0) == "0:00" and moments.elapsed(0.999) == "1:00",
		"time into the run reads as hours and minutes")

	# A run's record, out of order and with noise in it
	var run: Object = (load("res://src/core/data/run_context.gd") as GDScript).new()
	var conditions: Object = (load("res://src/core/data/start_conditions.gd") as GDScript).create_moderate()
	conditions.time_of_day = 23.5
	run.start_conditions = conditions
	run.decisions.append({"type": "deploy_rope", "game_time": 0.75, "position": Vector3(3, 0, 0), "details": {}})
	run.decisions.append({"type": "start_slide", "game_time": 0.25, "position": Vector3(1, 0, 0), "details": {}})
	run.decisions.append({"type": "tension_shot", "game_time": 0.3, "position": Vector3.ZERO, "details": "a string"})
	run.incidents.append({"type": "micro_slip", "game_time": 0.1, "position": Vector3.ZERO, "details": {}})
	run.incidents.append({"type": "hard_landing", "game_time": 0.5, "position": Vector3(2, 0, 0), "details": {}})
	var listed: Array = moments.collect(run)
	var order: Array[String] = []
	for moment in listed:
		order.append(str(moment["type"]))
	_expect(order == ["start_slide", "hard_landing", "deploy_rope"],
		"a run's moments come out in the order they happened, without the noise (%s)" % ", ".join(order))
	_expect(listed.size() == 3 and listed[1]["is_incident"] and not listed[0]["is_incident"]
		and listed[2]["position"] == Vector3(3, 0, 0) and listed[1]["text"] == "Hard landing",
		"each with where it happened and its line")
	_expect(moments.clock(run, 0.25) == "23:45" and moments.clock(run, 0.75) == "00:15",
		"the time of day of a moment carries past midnight (%s, %s)" % [moments.clock(run, 0.25), moments.clock(run, 0.75)])
	_expect(moments.collect(null).is_empty(), "no run, no moments")


# =============================================================================
# THE LIFETIME RECORD
# =============================================================================

func _test_lifetime_record() -> void:
	var save: Object = _locator.get_service("SaveManager")
	_expect(is_instance_valid(save), "the save manager is up")
	if not is_instance_valid(save):
		return

	# Achievements used to be forgotten when the game closed
	var tracker_script: GDScript = load("res://src/systems/save/progression_tracker.gd") as GDScript
	var earned: Object = tracker_script.new()
	earned._unlock_achievement("first_descent")
	earned._add_skill_experience("route_reading", 250.0)
	var restored: Object = tracker_script.from_dict(JSON.parse_string(JSON.stringify(earned.to_dict())))
	_expect(restored.get_achievement("first_descent").is_unlocked and not restored.get_achievement("clean_descent").is_unlocked,
		"an achievement survives being written out and read back")
	_expect(restored.get_skill_level("route_reading") == earned.get_skill_level("route_reading")
		and earned.get_skill_level("route_reading") >= 1, "and so does a skill's level (%d)" % restored.get_skill_level("route_reading"))

	_expect(save.save_all(), "saving writes every part of the save")
	var written: Variant = JSON.parse_string(FileAccess.get_file_as_string(save.PROGRESSION_PATH)) \
		if FileAccess.file_exists(save.PROGRESSION_PATH) else null
	_expect(written is Dictionary and (written as Dictionary).has("achievements"),
		"including the achievements (%s)" % save.PROGRESSION_PATH)
	var before: int = save.get_progression().get_achievement_progress()["unlocked"]
	save.load_all()
	_expect(save.get_progression().get_achievement_progress()["unlocked"] == before,
		"and loading brings back as many as were saved (%d)" % before)

	# The main menu's Logbook
	var menu: Node = _main.get("main_menu")
	_expect(menu != null and menu.get("logbook_button") != null, "the main menu has a Logbook button")
	if menu == null or menu.get("logbook_button") == null:
		return
	(menu.get("logbook_button") as Button).pressed.emit()
	await _wait(5)
	var logbook: Control = _main.get("stats_display") as Control
	_expect(logbook != null and logbook.visible, "which opens the lifetime record")
	if logbook == null:
		return
	var found := true
	for panel_name in ["LifetimeStatistics", "RecentRuns", "Achievements"]:
		var panel: Node = logbook.find_child(panel_name, true, false)
		found = found and panel != null and panel.find_child("Content", true, false) != null \
			and panel.find_child("Content", true, false).get_child_count() > 2
	_expect(found, "with statistics, recent runs and achievements filled in")
	var close: Button = logbook.find_child("CloseButton", true, false) as Button
	_expect(close != null, "and a Close button")
	if close != null:
		close.pressed.emit()
	await _wait(2)
	_expect(not logbook.visible, "that closes it")


# =============================================================================
# SETTINGS
# =============================================================================

const TEST_SETTINGS := "user://settings_test_front_end.json"

func _bus_db(bus: String) -> float:
	return AudioServer.get_bus_volume_db(AudioServer.get_bus_index(bus))


func _test_settings() -> void:
	var settings: Node = _locator.get_service("GameSettings") as Node
	_expect(settings != null, "the settings service is up")
	if settings == null:
		return
	# Whatever the person running this has set stays as it is on disk
	settings.persist = false
	settings.reset()
	await _wait(3)

	var defaults: Dictionary = settings.DEFAULTS
	var all_default := true
	for key in defaults.keys():
		all_default = all_default and settings.get_value(key) == defaults[key]
	_expect(all_default and defaults.size() >= 12, "a reset puts all %d settings at their defaults" % defaults.size())
	_expect(is_equal_approx(_bus_db("Master"), 0.0) and is_equal_approx(_bus_db("Ambient"), 0.0)
		and is_equal_approx(_bus_db("Player"), 0.0) and is_equal_approx(_bus_db("UI"), 0.0),
		"at the defaults nothing is turned down")

	# Sound levels reach the buses (half a slider is a quarter of the level)
	settings.set_value("volume_master", 0.5)
	settings.set_value("volume_ambient", 0.5)
	settings.set_value("volume_climber", 0.25)
	settings.set_value("volume_effects", 0.75)
	settings.set_value("volume_interface", 0.0)
	await _wait(3)
	_expect(absf(_bus_db("Master") + 12.04) < 0.1, "Everything at 50%% turns the Master bus down 12 dB (%.1f)" % _bus_db("Master"))
	_expect(absf(_bus_db("Ambient") + 12.04) < 0.1, "wind and weather at 50%% does the same to the Ambient bus (%.1f)" % _bus_db("Ambient"))
	_expect(absf(_bus_db("Player") + 24.08) < 0.1, "the climber at 25%% is 24 dB down (%.1f)" % _bus_db("Player"))
	_expect(absf(_bus_db("Effects") + 5.0) < 0.1, "movement and gear at 75%% is 5 dB down (%.1f)" % _bus_db("Effects"))
	_expect(_bus_db("UI") <= -79.9, "menus at 0%% are off (%.0f dB)" % _bus_db("UI"))
	var audio: Object = _locator.get_service("AudioService")
	audio.set_risk_dampen(1.0)
	await _wait(3)
	_expect(_bus_db("Ambient") < -12.5, "the mix still works on top of the player's level (Ambient %.1f dB on risky ground)" % _bus_db("Ambient"))
	audio.set_risk_dampen(0.0)

	# Display and camera
	settings.set_value("antialiasing", 0)
	settings.set_value("render_scale", 0.75)
	_expect(int(root.msaa_3d) == 0 and is_equal_approx(root.scaling_3d_scale, 0.75),
		"anti-aliasing and the 3D resolution reach the viewport")

	# Kept in range, and the wrong kind of value is refused
	settings.set_value("render_scale", 5.0)
	settings.set_value("mouse_sensitivity", -3.0)
	settings.set_value("antialiasing", 99)
	_expect(is_equal_approx(settings.get_value("render_scale"), 1.0) and is_equal_approx(settings.get_value("mouse_sensitivity"), 0.25)
		and settings.get_value("antialiasing") == 3, "numbers are kept inside their range")
	settings.set_value("invert_y", "yes")
	settings.set_value("camera_sway", "a lot")
	_expect(settings.get_value("invert_y") == false and is_equal_approx(settings.get_value("camera_sway"), 1.0),
		"a value of the wrong kind leaves the setting at its default")
	settings.set_value("no_such_setting", 1)
	_expect(settings.get_value("no_such_setting") == null, "a setting that does not exist is refused")

	# They survive a restart (into a file of the test's own)
	settings.settings_path = TEST_SETTINGS
	settings.persist = true
	settings.set_value("camera_sway", 0.3)
	settings.set_value("invert_y", true)
	_expect(settings.save_settings() and FileAccess.file_exists(TEST_SETTINGS), "settings are written to disk")
	var again: Node = (load("res://src/systems/settings/game_settings.gd") as GDScript).new()
	again.settings_path = TEST_SETTINGS
	again.load_settings()
	_expect(is_equal_approx(again.get_value("camera_sway"), 0.3) and again.get_value("invert_y") == true
		and is_equal_approx(again.get_value("volume_ambient"), 0.5) and again.get_value("antialiasing") == 3,
		"and read back as they were written")

	# A file from another version, or edited by hand
	var junk := FileAccess.open(TEST_SETTINGS, FileAccess.WRITE)
	junk.store_string('{"volume_master": "loud", "render_scale": 0.1, "antialiasing": 2.0, "fullscreen": 1, "bogus": 7}')
	junk.close()
	again.load_settings()
	_expect(is_equal_approx(again.get_value("volume_master"), 1.0) and is_equal_approx(again.get_value("render_scale"), 0.5)
		and again.get_value("antialiasing") == 2 and again.get_value("fullscreen") == true and again.get_value("bogus") == null,
		"a settings file with nonsense in it is read as far as it makes sense")
	junk = FileAccess.open(TEST_SETTINGS, FileAccess.WRITE)
	junk.store_string("not json at all {")
	junk.close()
	again.load_settings()
	_expect(is_equal_approx(again.get_value("volume_master"), 1.0), "and one that is not readable at all gives the defaults")
	again.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_SETTINGS))
	settings.persist = false
	settings.settings_path = settings.SETTINGS_PATH
	settings.reset()

	# The screen
	var menu: Node = _main.get("main_menu")
	(menu.get("settings_button") as Button).pressed.emit()
	await _wait(3)
	var screen: Control = _main.get("settings_screen") as Control
	_expect(screen != null and screen.visible, "the main menu's Settings opens the settings screen")
	if screen == null:
		return
	var controls: Dictionary = screen.get("_controls")
	_expect(controls.size() == defaults.size(), "it has a control for every setting (%d of %d)" % [controls.size(), defaults.size()])
	var reset: Button = screen.get("reset_button")
	_expect(reset.disabled, "with nothing changed there is nothing to reset")
	(controls["volume_ambient"] as HSlider).value = 0.4
	await _wait(2)
	_expect(is_equal_approx(settings.get_value("volume_ambient"), 0.4), "moving a slider changes the setting")
	_expect(not reset.disabled and reset.text == "Reset sound to defaults", "and the page can now be reset (%s)" % reset.text)
	settings.set_value("volume_climber", 0.6)
	_expect(is_equal_approx((controls["volume_climber"] as HSlider).value, 0.6), "a setting changed elsewhere moves its slider")
	reset.pressed.emit()
	await _wait(2)
	_expect(is_equal_approx(settings.get_value("volume_ambient"), 1.0) and is_equal_approx(settings.get_value("volume_climber"), 1.0)
		and is_equal_approx((controls["volume_ambient"] as HSlider).value, 1.0), "Reset puts the page back")
	(controls["invert_y"] as CheckButton).button_pressed = true
	_expect(settings.get_value("invert_y") == true, "switches write their settings too")
	_test_picture_page(screen, settings, controls)
	var bindings_grid: GridContainer = screen.find_child("Bindings", true, false) as GridContainer
	var shown: Array[String] = []
	if bindings_grid != null:
		for entry in bindings_grid.get_children():
			shown.append(str(entry.get("text")))
	_expect("W" in shown and "Space" in shown and "Move forward" in shown and "Start" in shown,
		"the Controls page lists every action with its key and its gamepad button (%d rows)" % (shown.size() / 3 - 1))
	(screen.get("back_button") as Button).pressed.emit()
	await _wait(2)
	_expect(not screen.visible, "Back closes the screen")
	settings.reset()


## The picture on the Display page: a choice of the whole, and its parts, which
## show what is drawn until the player changes one
func _test_picture_page(screen: Control, settings: Node, controls: Dictionary) -> void:
	var quality: Node = _locator.get_service("PictureQuality") as Node
	var choices: Dictionary = quality.Choice
	var note: Label = screen.get("_picture_note")
	var picture := controls["picture"] as OptionButton
	var smoothing := controls["antialiasing"] as OptionButton
	var scale := controls["render_scale"] as HSlider
	(screen.get("tabs") as TabContainer).current_tab = 1
	_expect(picture.selected == choices.AUTOMATIC and picture.get_item_text(picture.selected) == "Automatic"
		and smoothing.selected == 2 and is_equal_approx(scale.value, 1.0), "the picture is automatic, and its parts say what is drawn")
	_expect(note.text.contains("first seconds of a descent"), "before a descent it says when it finds out (%s)" % note.text)
	settings.keep_picture(4, 0)
	quality.step = 4
	quality.apply()
	screen.show_settings()
	_expect(note.text.contains("between Medium and Low") and smoothing.selected == 0 and is_equal_approx(scale.value, 0.75),
		"afterwards it says what it has chosen (%s)" % note.text)
	picture.select(choices.LOW)
	picture.item_selected.emit(choices.LOW)
	_expect(settings.get_value("picture") == choices.LOW and is_equal_approx(root.scaling_3d_scale, 0.5)
		and is_equal_approx(scale.value, 0.5) and scale.get_parent().modulate.a < 1.0, "Low takes effect at once, and its parts follow along")
	_expect(not (screen.get("reset_button") as Button).disabled, "and the page can be reset")
	smoothing.grab_focus()
	smoothing.select(1)
	smoothing.item_selected.emit(1)
	_expect(settings.get_value("antialiasing") == 1 and int(root.msaa_3d) == 1 and is_equal_approx(root.scaling_3d_scale, 0.5)
		and picture.selected == choices.OWN and is_equal_approx(smoothing.get_parent().modulate.a, 1.0),
		"changing a part by hand makes the picture the player's own, and changes that part only")
	_expect(root.gui_get_focus_owner() == smoothing, "and the focus stays where it was")
	(screen.get("reset_button") as Button).pressed.emit()
	_expect(picture.selected == choices.AUTOMATIC and is_equal_approx(root.scaling_3d_scale, 1.0) and (screen.get("reset_button") as Button).disabled,
		"a reset goes back to the automatic picture")
	(screen.get("tabs") as TabContainer).current_tab = 0


# =============================================================================
# CONTROLS
# =============================================================================

## An event sent through the viewport, as the input system delivers one:
## screens, the focused control and unhandled-input handlers all get it.
## (Without a window the Input singleton does not pass events on by itself.)
func _send(event: InputEvent) -> void:
	root.push_input(event)


func _pad_button(button: int, pressed: bool = true) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new()
	event.device = 0
	event.button_index = button
	event.pressed = pressed
	return event


func _stick(axis: int, value: float) -> InputEventJoypadMotion:
	var event := InputEventJoypadMotion.new()
	event.device = 0
	event.axis = axis
	event.axis_value = value
	return event


func _key(physical: int, pressed: bool = true) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = physical
	event.keycode = physical
	event.pressed = pressed
	return event


## Whether an action answers to a key (physical keycode) or a gamepad button
func _answers(action: String, device: int, code: int) -> bool:
	var probe: InputEvent = _key(code) if device == 0 else _pad_button(code)
	return InputMap.event_is_action(probe, action)


func _test_controls() -> void:
	var settings: Object = _locator.get_service("GameSettings")
	var controls: GDScript = load("res://src/systems/settings/controls_map.gd") as GDScript
	_expect(settings != null and controls != null, "the controls are there to be tested")
	if settings == null or controls == null:
		return
	var keyboard: int = controls.Device.KEYBOARD
	var gamepad: int = controls.Device.GAMEPAD
	var was_path: String = settings.settings_path
	var was_persist: bool = settings.persist
	settings.persist = false
	settings.reset_bindings()

	# --- every action has a key and a gamepad button (or the stick) -----------
	var actions: Array = controls.ACTIONS
	var all_bound := true
	for row in actions:
		var action: String = row[0]
		if not InputMap.has_action(action) or not _answers(action, keyboard, int(row[2])):
			all_bound = false
		if int(row[3]) >= 0 and not _answers(action, gamepad, int(row[3])):
			all_bound = false
	_expect(all_bound and actions.size() >= 17, "every action answers to its key and its gamepad button (%d actions)" % actions.size())
	_expect(InputMap.event_is_action(_stick(JOY_AXIS_LEFT_Y, -1.0), "move_forward") and InputMap.event_is_action(_stick(JOY_AXIS_LEFT_X, 1.0), "move_right")
		and InputMap.event_is_action(_stick(JOY_AXIS_RIGHT_X, -1.0), "look_left") and InputMap.event_is_action(_stick(JOY_AXIS_RIGHT_Y, 1.0), "look_down"),
		"the left stick moves and the right stick looks")
	_expect(_answers("pause", keyboard, KEY_ESCAPE) and _answers("pause", gamepad, JOY_BUTTON_START) and not _answers("pause", gamepad, JOY_BUTTON_B),
		"pausing is Esc or Start, and not the button that backs out of menus")

	# --- rebinding -------------------------------------------------------------
	var changed: Array = []
	var on_changed := func() -> void: changed.append(true)
	settings.bindings_changed.connect(on_changed)
	var took: String = settings.set_binding("crampons_toggle", keyboard, KEY_X)
	_expect(took == "" and _answers("crampons_toggle", keyboard, KEY_X) and not _answers("crampons_toggle", keyboard, KEY_F) and changed.size() == 1,
		"an action can be given another key, and the old one lets go")
	_expect(controls.prompt("crampons_toggle") == "X", "and is called by it (%s)" % controls.prompt("crampons_toggle"))
	took = settings.set_binding("rope_deploy", keyboard, KEY_X)
	_expect(took == "crampons_toggle" and _answers("rope_deploy", keyboard, KEY_X) and _answers("crampons_toggle", keyboard, KEY_R)
		and not _answers("crampons_toggle", keyboard, KEY_X), "a key another action had: the two change places")
	took = settings.set_binding("slide_initiate", gamepad, JOY_BUTTON_Y)
	_expect(took == "open_map" and _answers("slide_initiate", gamepad, JOY_BUTTON_Y) and _answers("open_map", gamepad, JOY_BUTTON_A),
		"the same with gamepad buttons")
	_expect(settings.set_binding("no_such_action", keyboard, KEY_Z) == "" and settings.set_binding("probe", gamepad, 99) == ""
		and _answers("probe", gamepad, JOY_BUTTON_DPAD_LEFT), "what is not an action, or not a button, is refused")
	_expect(InputMap.event_is_action(_stick(JOY_AXIS_LEFT_Y, -1.0), "move_forward"), "the stick still moves after rebinding")

	# --- they survive a restart, and a file that is nonsense -------------------
	settings.settings_path = TEST_SETTINGS
	settings.persist = true
	_expect(settings.save_settings(), "the controls are written with the settings")
	settings.reset_bindings()
	_expect(_answers("rope_deploy", keyboard, KEY_R) and settings.bindings_are_default(), "a reset puts every control back")
	settings.load_settings()
	controls.apply(settings.get_bindings())
	_expect(settings.get_binding("rope_deploy", keyboard) == KEY_X and settings.get_binding("slide_initiate", gamepad) == JOY_BUTTON_Y
		and _answers("rope_deploy", keyboard, KEY_X), "and read back on the next launch")
	var file := FileAccess.open(TEST_SETTINGS, FileAccess.WRITE)
	file.store_string(JSON.stringify({"bindings": {"rope_deploy": {"key": "banana", "pad": 400}, "probe": {"key": KEY_V}, "made_up": {"key": 65}, "snow_pit": 7}}))
	file.close()
	settings.load_settings()
	var cleaned: Dictionary = settings.get_bindings()
	_expect(int(cleaned["rope_deploy"]["key"]) == KEY_R and int(cleaned["rope_deploy"]["pad"]) == JOY_BUTTON_X and not cleaned.has("made_up"),
		"a file with nonsense in it keeps the defaults for what it cannot read")
	var keys_used := {}
	var doubled := false
	for action in cleaned:
		var code := int(cleaned[action]["key"])
		if code != KEY_NONE and keys_used.has(code):
			doubled = true
		keys_used[code] = true
	_expect(not doubled and int(cleaned["probe"]["key"]) == KEY_V, "and never leaves one key doing two things (the snow pit gave V up: %s)" % str(cleaned["snow_pit"]))
	if FileAccess.file_exists(TEST_SETTINGS):
		DirAccess.remove_absolute(TEST_SETTINGS)
	settings.persist = false
	settings.reset_bindings()
	controls.apply(settings.get_bindings())

	# --- the device in the player's hands decides what things are called -------
	var devices: Array = []
	var on_device := func(now: int) -> void: devices.append(now)
	settings.device_changed.connect(on_device)
	settings._input(_pad_button(JOY_BUTTON_A))
	_expect(settings.device == gamepad and devices == [gamepad], "pressing a gamepad button makes the gamepad the device in hand")
	var pad_text: String = controls.fill("{slide_initiate} arrest, {move} move, {look} look, {lean} lean, {pause} pause, {move_back} brake")
	_expect(pad_text == "A arrest, Left stick move, Right stick look, LB/RB lean, Start pause, Stick down brake", "text names the gamepad's controls (%s)" % pad_text)
	settings._input(_stick(JOY_AXIS_LEFT_X, 0.1))
	settings._input(_key(KEY_W))
	_expect(settings.device == keyboard and devices == [gamepad, keyboard], "a key takes it back (a resting stick's wobble does not count)")
	var key_text: String = controls.fill("{slide_initiate} arrest, {move} move, {look} look, {lean} lean, {pause} pause, {nothing} stays")
	_expect(key_text == "Space arrest, WASD move, Mouse look, Q/E lean, Esc pause, {nothing} stays", "and the keyboard's (%s)" % key_text)
	_expect(controls.pad_label(JOY_BUTTON_A, controls.pad_style_of("Sony DualSense Wireless Controller")) == "Cross"
		and controls.pad_label(JOY_BUTTON_LEFT_SHOULDER, controls.pad_style_of("Xbox Series Controller")) == "LB", "a PlayStation pad's buttons are called by their own names")
	settings.device_changed.disconnect(on_device)

	# --- the Controls page ------------------------------------------------------
	var menu: Node = _main.get("main_menu")
	(menu.get("settings_button") as Button).pressed.emit()
	await _wait(3)
	var screen: Control = _main.get("settings_screen")
	var tabs: TabContainer = screen.get("tabs")
	tabs.current_tab = 2
	var key_button: Button = screen.find_child("crampons_toggle_key", true, false)
	var pad_button: Button = screen.find_child("crampons_toggle_pad", true, false)
	_expect(key_button != null and pad_button != null and key_button.text == "F" and pad_button.text == "B",
		"the Controls page shows each action's key and button (%s, %s)" % [key_button.text if key_button != null else "", pad_button.text if pad_button != null else ""])
	if key_button != null and pad_button != null:
		var note: Label = screen.find_child("BindingNote", true, false)
		key_button.pressed.emit()
		_expect(key_button.text.begins_with("Press a key") and note.text.contains("Esc cancels"), "pressing one waits for a key (%s)" % key_button.text)
		screen._input(_key(KEY_ESCAPE))
		_expect(key_button.text == "F" and _answers("crampons_toggle", keyboard, KEY_F) and screen.visible, "Esc calls it off, and does not close the screen")
		key_button.pressed.emit()
		screen._input(_key(KEY_T))
		var skis_button: Button = screen.find_child("skis_toggle_key", true, false)
		_expect(key_button.text == "T" and skis_button.text == "F" and _answers("crampons_toggle", keyboard, KEY_T) and _answers("skis_toggle", keyboard, KEY_F),
			"the next key pressed is it, and the action that had it takes the old one (%s)" % note.text)
		pad_button.pressed.emit()
		screen._input(_key(KEY_K))
		_expect(pad_button.text == "B", "a key does not answer a wait for a gamepad button")
		pad_button.pressed.emit()
		screen._input(_pad_button(JOY_BUTTON_RIGHT_STICK))
		_expect(pad_button.text == "R3" and _answers("crampons_toggle", gamepad, JOY_BUTTON_RIGHT_STICK), "a gamepad button is bound the same way (%s)" % pad_button.text)
		var reset: Button = screen.get("reset_button")
		_expect(not reset.disabled and reset.text.contains("controls"), "the page can be put back (%s)" % reset.text)
		reset.pressed.emit()
		await _wait(2)
		_expect(key_button.text == "F" and pad_button.text == "B" and settings.bindings_are_default() and reset.disabled, "and Reset puts every control back")
		var before_tab := tabs.current_tab
		screen._input(_pad_button(JOY_BUTTON_LEFT_SHOULDER))
		_expect(tabs.current_tab == before_tab - 1, "LB turns to the page before")
		tabs.current_tab = before_tab
	(screen.get("back_button") as Button).pressed.emit()
	await _wait(3)

	# --- the menus without a mouse ----------------------------------------------
	var focused: Control = root.gui_get_focus_owner()
	_expect(focused == menu.get("settings_button"), "back from the settings, the focus is where it was (%s)" % (focused.name if focused != null else "nothing"))
	(menu.get("new_descent_button") as Button).grab_focus()
	_send(_pad_button(JOY_BUTTON_A))
	_send(_pad_button(JOY_BUTTON_A, false))
	await _wait(5)
	var states: Dictionary = _enums.GameState
	_expect(int(_state_manager.current_state) == int(states["MOUNTAIN_SELECT"]), "A on the focused button starts a new descent (state %d)" % int(_state_manager.current_state))
	focused = root.gui_get_focus_owner()
	var select_screen: Control = _main.get("mountain_select_screen")
	_expect(focused != null and select_screen != null and select_screen.is_ancestor_of(focused) and focused is PanelContainer,
		"the mountains can be reached without a mouse: a card has the focus (%s)" % (focused.get_class() if focused != null else "nothing"))
	var chosen: Array = []
	var on_chosen := func(id: String) -> void: chosen.append(id)
	select_screen.mountain_selected.connect(on_chosen)
	_send(_pad_button(JOY_BUTTON_A))
	_send(_pad_button(JOY_BUTTON_A, false))
	await _wait(2)
	_expect(chosen.size() == 1, "and A chooses it (%s)" % str(chosen))
	select_screen.mountain_selected.disconnect(on_chosen)
	_send(_pad_button(JOY_BUTTON_B))
	_send(_pad_button(JOY_BUTTON_B, false))
	await _wait(5)
	_expect(int(_state_manager.current_state) == int(states["MAIN_MENU"]), "B goes back to the main menu (state %d)" % int(_state_manager.current_state))
	if int(_state_manager.current_state) != int(states["MAIN_MENU"]):
		_state_manager.transition_to(int(states["MAIN_MENU"]))
		await _wait(5)
	settings._input(_key(KEY_W))
	settings.bindings_changed.disconnect(on_changed)
	settings.settings_path = was_path
	settings.persist = was_persist


# =============================================================================
# ON THE MOUNTAIN
# =============================================================================

## The day's choices as data: each climb and weather window is a trade, and
## the conditions built from them say what the tables say
func _test_day_options() -> void:
	var conditions_script: GDScript = load("res://src/core/data/start_conditions.gd") as GDScript
	var climbs: Array = conditions_script.CLIMBS
	var windows: Array = conditions_script.WEATHER_WINDOWS
	_expect(climbs.size() >= 3 and windows.size() >= 3, "there are climbs and weather windows to choose from (%d, %d)" % [climbs.size(), windows.size()])

	# No climb is simply better: the earlier on top, the more it cost
	var climbs_trade := true
	for i in range(1, climbs.size()):
		var earlier: Dictionary = climbs[i - 1]
		var later: Dictionary = climbs[i]
		if not (float(earlier["time_of_day"]) < float(later["time_of_day"]) \
				and float(earlier["fatigue"]) > float(later["fatigue"]) \
				and float(earlier["hydration"]) < float(later["hydration"])):
			climbs_trade = false
	_expect(climbs_trade, "every hour saved on the climb is paid for in fatigue and water")

	# A harder window is less settled and counts for more
	var windows_trade := true
	for i in range(1, windows.size()):
		var easier: Dictionary = windows[i - 1]
		var harder: Dictionary = windows[i]
		if not (float(easier["stability"]) > float(harder["stability"]) and float(easier["score"]) < float(harder["score"])):
			windows_trade = false
	_expect(windows_trade, "a less settled weather window counts for more in the logbook")
	_expect(is_equal_approx(float(windows[0]["score"]), 1.0), "a settled day is the yardstick (x%.2f)" % float(windows[0]["score"]))

	var day: Object = conditions_script.create_for_day("fast", "front")
	var fast: Dictionary = conditions_script.climb_option("fast")
	var front: Dictionary = conditions_script.weather_option("front")
	_expect(day.climb_id == "fast" and day.weather_id == "front", "a day remembers the climb and the window it was built from")
	_expect(is_equal_approx(day.time_of_day, float(fast["time_of_day"])) and is_equal_approx(day.body_state.fatigue, float(fast["fatigue"])) \
		and is_equal_approx(day.body_state.hydration, float(fast["hydration"])), "the climb sets the hour on top and the state of the body")
	_expect(is_equal_approx(day.daylight_remaining, day.calculate_sunset() - day.time_of_day),
		"daylight left runs from the hour on top to sunset (%.1f h)" % day.daylight_remaining)
	_expect(int(day.weather) == int(front["weather"]) and int(day.wind_strength) == int(front["wind"]) \
		and is_equal_approx(day.weather_stability, float(front["stability"])), "the window sets the sky, the wind and how settled it is")
	_expect(is_equal_approx(day.get_weather_score_factor(), float(front["score"])), "and what the day counts for (x%.2f)" % day.get_weather_score_factor())

	var unknown: Object = conditions_script.create_for_day("no such climb", "no such window")
	_expect(unknown.climb_id == conditions_script.DEFAULT_CLIMB and unknown.weather_id == conditions_script.DEFAULT_WEATHER,
		"an unknown choice falls back to the default day")
	var copy: Object = day.duplicate_conditions()
	_expect(copy.climb_id == "fast" and copy.weather_id == "front", "a copy of the conditions keeps the day")

	# A full route has the climb still to do
	day.apply_route_mode(int(_enums.RouteMode["FULL_ROUTE"]))
	_expect(day.climb_id == "" and is_equal_approx(day.time_of_day, 5.0) and day.body_state.fatigue < 0.1,
		"a full route leaves base camp rested at 05:00 whatever climb was picked")
	_expect(day.weather_id == "front", "and keeps its weather window")

	# Conditions built by hand (tests, tools) are no day in particular
	var plain: Object = conditions_script.create_moderate()
	_expect(plain.climb_id == "" and plain.weather_id == "" and is_equal_approx(plain.get_weather_score_factor(), 1.0),
		"conditions built by hand carry no day and no weather bonus")


const TEST_TIMER_DATA := "user://speedrun_data_test_front_end.json"

## The run timer's rules, on a mountain of the test's own and in a file of
## the test's own (nobody's real bests are touched): only a route brought
## home can be a best, kept per mountain and per way round it
func _test_run_timer_rules() -> void:
	var timer: Node = _locator.get_service("SpeedrunTimer") as Node
	_expect(timer != null, "the run timer service is up")
	if timer == null:
		return
	_expect(timer.format_clock(754.9) == "12:34" and timer.format_clock(3723.0) == "1:02:03" and timer.format_clock(-5.0) == "0:00",
		"times read as a clock (%s, %s)" % [timer.format_clock(754.9), timer.format_clock(3723.0)])

	# From here to the end of the test the timer keeps its bests in a file of
	# the test's own (the descents further down note splits and best segments)
	_real_timer_path = timer.data_path
	_real_timer_bests = timer.personal_bests.duplicate(true)
	_real_timer_golds = timer.gold_splits.duplicate(true)
	timer.data_path = TEST_TIMER_DATA
	timer.personal_bests = {}
	timer.gold_splits = {}
	var peak := "a_peak_of_the_tests_own"
	var outcomes: Dictionary = _enums.ResolutionType
	var conditions_script: GDScript = load("res://src/core/data/start_conditions.gd") as GDScript
	var context_script: GDScript = load("res://src/core/data/run_context.gd") as GDScript
	# halfway: seconds on the clock at the halfway split (0: the run notes none).
	# shape: the ground it began on (0: this one). A full route goes to the
	# summit, unless it turns back.
	var finish := func(seconds: float, outcome: String, full: bool, halfway: float = 0.0, shape: int = 0, turns_back: bool = false) -> void:
		var conditions: Object = conditions_script.create_moderate()
		if full:
			conditions.apply_route_mode(int(_enums.RouteMode["FULL_ROUTE"]))
		var run: Object = context_script.create_new_run(peak, conditions)
		if shape > 0:
			run.ground_shape = shape
		run.summit_reached = full and not turns_back
		timer._on_run_started(run)
		if halfway > 0.0:
			timer.elapsed_time = halfway
			timer.record_split("down_50")
		run.real_time_elapsed = seconds
		timer._on_run_ended(run, int(outcomes[outcome]))

	_expect(timer.get_personal_best(peak, false) < 0.0, "a mountain never come home from has no fastest return")
	finish.call(95.0, "FATALITY", false)
	_expect(timer.get_personal_best(peak, false) < 0.0 and not timer.last_was_best, "dying quickly is not a fast return")
	finish.call(600.0, "CLEAN_RETURN", false)
	_expect(is_equal_approx(timer.get_personal_best(peak, false), 600.0) and timer.last_was_best, "the first route brought home is the fastest so far")
	finish.call(720.0, "INJURED_RETURN", false)
	_expect(is_equal_approx(timer.get_personal_best(peak, false), 600.0) and not timer.last_was_best and is_equal_approx(timer.last_time, 720.0),
		"a slower return leaves it standing")
	finish.call(200.0, "RESCUE", false)
	_expect(is_equal_approx(timer.get_personal_best(peak, false), 600.0), "being carried down is not a return")
	finish.call(540.0, "INJURED_RETURN", false)
	_expect(is_equal_approx(timer.get_personal_best(peak, false), 540.0) and timer.last_was_best, "a faster one, even hurt, replaces it")
	finish.call(1500.0, "CLEAN_RETURN", true)
	_expect(is_equal_approx(timer.get_personal_best(peak, true), 1500.0) and is_equal_approx(timer.get_personal_best(peak, false), 540.0),
		"the full route keeps a best of its own")
	finish.call(60.0, "CLEAN_RETURN", true, 0.0, 0, true)
	_expect(is_equal_approx(timer.get_personal_best(peak, true), 1500.0), "whoever turns back after a minute has not come down it in one")
	finish.call(300.0, "CLEAN_RETURN", false, 0.0, 3)
	_expect(is_equal_approx(timer.get_personal_best(peak, false), 540.0) and not timer.last_was_best, "nor is a run that began on the old map a time for this one")

	# Splits: each is compared with the same split of the best run so far
	_expect(timer.format_delta(-14.2) == "-0:14" and timer.format_delta(65.0) == "+1:05", "a difference reads with its sign (%s, %s)" % [timer.format_delta(-14.2), timer.format_delta(65.0)])
	finish.call(500.0, "CLEAN_RETURN", false, 260.0)
	var first_splits: Array = timer.get_current_splits()
	_expect(first_splits.size() == 1 and first_splits[0].id == "down_50" and first_splits[0].name == "Halfway down" \
		and is_equal_approx(first_splits[0].time, 260.0) and not first_splits[0].has_comparison,
		"the first run to note a split has nothing to compare it with")
	_expect(timer.get_pb_splits(peak, false).size() == 1, "the best run keeps its splits")
	finish.call(520.0, "CLEAN_RETURN", false, 245.0)
	var later_splits: Array = timer.get_current_splits()
	_expect(later_splits.size() == 1 and later_splits[0].has_comparison and is_equal_approx(later_splits[0].comparison, -15.0) and later_splits[0].is_gold,
		"a later run is told how its split compares, and when a stretch was its fastest (%s)" % timer.format_delta(later_splits[0].comparison if later_splits.size() == 1 else 0.0))
	_expect(is_equal_approx(timer.get_personal_best(peak, false), 500.0) and is_equal_approx(float(timer.get_pb_splits(peak, false)[0]["time"]), 260.0),
		"a faster split in a slower run does not change the best run")
	finish.call(510.0, "CLEAN_RETURN", false, 90.0, 3)
	var brought_over: Array = timer.get_current_splits()
	_expect(brought_over.size() == 1 and not brought_over[0].has_comparison and not brought_over[0].is_gold,
		"a run begun on the old map got to its marks another way: nothing is compared, and nothing is its fastest")
	var twice: Object = context_script.create_new_run(peak, conditions_script.create_moderate())
	timer._on_run_started(twice)
	timer.elapsed_time = 100.0
	timer.record_split("down_25")
	timer.elapsed_time = 130.0
	timer.record_split("down_25")
	_expect(timer.get_current_splits().size() == 1 and is_equal_approx(timer.get_current_splits()[0].time, 100.0), "a mark is noted once, the first time it is passed")
	timer._on_run_ended(twice, int(outcomes["FATALITY"]))

	# Kept on disk, in the test's own file; the old layout's entries are not read
	var kept_bests: Dictionary = timer.personal_bests.duplicate(true)
	timer.personal_bests = {"%s:ANY_PERCENT" % peak: {"final_time": 12.0}}
	_expect(timer.get_personal_best(peak, false) < 0.0, "a best filed the old way (any ended run counted) is not believed")
	# Bests on the ground as it was: out of the running, still to be seen
	timer.personal_bests = {"%s|descent|ANY_PERCENT" % peak: {"final_time": 312.0}, "%s|descent|ANY_PERCENT|3" % peak: {"final_time": 290.0}}
	_expect(timer.get_personal_best(peak, false) < 0.0 and is_equal_approx(timer.get_old_best(peak, false), 290.0) and timer.get_old_best(peak, true) < 0.0,
		"a best from the old map is kept as that, and nothing here is measured against it (%.0f s)" % timer.get_old_best(peak, false))
	finish.call(1700.0, "CLEAN_RETURN", false)
	_expect(is_equal_approx(timer.get_personal_best(peak, false), 1700.0) and timer.last_was_best and is_equal_approx(timer.get_old_best(peak, false), 290.0),
		"the first return on the new one is the fastest there, however long it took")
	timer.personal_bests = kept_bests
	timer._save_data()
	timer.personal_bests = {}
	timer._load_data()
	_expect(is_equal_approx(timer.get_personal_best(peak, false), 500.0) and timer.personal_bests.size() == kept_bests.size(), "bests are read back from disk")
	timer.reset_timer()


## What files from before the ground was as it is hold: records are kept as the
## old map's, new ones start afresh, and places are not looked for on ground
## that is not there any more
func _test_records_from_the_old_map() -> void:
	var shape: int = (load("res://src/systems/terrain/terrain_service.gd") as GDScript).get_script_constant_map()["GROUND_SHAPE"]
	var classes: Dictionary = (load("res://src/data/mountain_database.gd") as GDScript).get_script_constant_map()
	var old := {"best_outcome": 0, "attempts": 9, "clean_returns": 4, "best_time": 15.0, "knowledge": 3, "routes": ["normal", "direct"],
		"hazards": [[10.0, 5.0]], "best_score": 210, "best_full_score": 480, "logbook": [{"total": 210, "grade": "AD", "route_name": "The West Rib"}]}
	var progress: Object = classes["MountainProgress"].from_dict(old)
	_expect(progress.best_time < 0.0 and progress.best_score == 0 and progress.best_full_score == 0, "a mountain's bests start afresh on new ground")
	_expect(progress.get_old_map_text() == "15m, 210 pts, full route 480 pts", "the old ones are kept as the old map's (%s)" % progress.get_old_map_text())
	_expect(progress.attempts == 9 and progress.clean_returns == 4 and int(progress.knowledge) == 3 and progress.logbook.size() == 1 and bool(progress.logbook[0]["old_map"]),
		"what the climber has done there stays theirs, the logbook too")
	_expect(progress.discovered_routes.is_empty() and progress.discovered_hazards.is_empty(), "lines and dangers of ground that is gone are not")
	_expect(progress.record_score({"total": 90, "mode": 0}) and progress.best_score == 90, "any score on the new ground beats none")
	_expect(not progress.record_score({"total": 500, "mode": 0, "old_map": true}) and progress.best_score == 90, "but not one of a run that began on the old map")
	progress.update_from_run(int(_enums.ResolutionType["CLEAN_RETURN"]), 0.0)
	_expect(progress.best_time < 0.0 and progress.clean_returns == 5, "whose return counts, and whose time does not")
	var again: Object = classes["MountainProgress"].from_dict(JSON.parse_string(JSON.stringify(progress.to_dict())))
	_expect(again.best_score == 90 and again.get_old_map_text() == progress.get_old_map_text() and not again.logbook[0].is_empty(), "written and read again nothing has changed places")

	var profile: Object = (load("res://src/systems/save/player_profile.gd") as GDScript).from_dict({"best_times": {"knife_edge": 7.5}, "total_runs": 3})
	_expect(profile.best_times.is_empty() and is_equal_approx(profile.old_best_times["knife_edge"], 7.5) and profile.total_runs == 3, "the player's best times go the same way")
	profile = profile.get_script().from_dict(JSON.parse_string(JSON.stringify(profile.to_dict())))
	_expect(is_equal_approx(profile.old_best_times["knife_edge"], 7.5), "and stay there")

	var history_script: GDScript = load("res://src/systems/save/run_history.gd")
	var entry: Object = history_script.get_script_constant_map()["HistoryEntry"].from_dict({"mountain_id": "knife_edge", "outcome": 0, "duration": 300.0})
	_expect(entry.ground_shape == 1, "a run in the history without a word of the ground was on the first")
	var history: Object = history_script.new()
	history.entries.append(entry)
	history.by_mountain["knife_edge"] = [entry]
	_expect(history.get_best_time("knife_edge") < 0.0 and history.get_peak_performance("knife_edge") == null and history.get_attempt_count("knife_edge") == 1,
		"it is still in the history, but no time to beat")

	var memory_script: GDScript = load("res://src/systems/save/route_memory.gd")
	var memory: Object = memory_script.new()
	memory.store_route("knife_edge", PackedVector3Array([Vector3.ZERO, Vector3(0.0, -50.0, 100.0), Vector3(0.0, -90.0, 200.0)]), 0)
	var written: Dictionary = memory.to_dict()
	_expect(int(written["ground_shape"]) == shape and not memory_script.from_dict(written).get_routes_for_mountain("knife_edge").is_empty(), "routes walked here are remembered")
	written.erase("ground_shape")
	_expect(memory_script.from_dict(written).get_routes_for_mountain("knife_edge").is_empty() and memory_script.from_dict(written).get_known_hazards("knife_edge").is_empty(),
		"those of the old map are not taken for them")


## The worst weather (rung of WeatherService.WEATHER_LADDER) in the first
## hours of a generated day, averaged over many days drawn from fixed seeds
func _mean_worst_weather(weather: Node, option: Dictionary, volatility: float, hours: float = 6.0, days: int = 150) -> float:
	var total := 0.0
	for d in range(days):
		seed(4000 + d)
		weather.generate_weather_windows(10.0, int(option["weather"]), int(option["wind"]), float(option["stability"]), volatility, 0.5)
		var worst := 0
		var at := 0.0
		while at <= hours:
			for window in weather.weather_windows:
				if window.is_active(fposmod(10.0 + at, 24.0)):
					worst = maxi(worst, int(weather.weather_rung(window.weather)))
					break
			at += 0.25
		total += worst
	return total / days


## Choose the day on the planning screen the way a player does, confirm the
## plan, and check the mountain is the one that was chosen
func _plan_the_day_and_start() -> bool:
	var states: Dictionary = _enums.GameState
	var conditions_script: GDScript = load("res://src/core/data/start_conditions.gd") as GDScript
	var mountain_db: Object = _locator.get_service("MountainDatabase")
	if is_instance_valid(mountain_db):
		mountain_db.select_mountain(MOUNTAIN)
	_state_manager.transition_to(int(states["MOUNTAIN_SELECT"]))
	await _wait(1)
	_state_manager.transition_to(int(states["LOADOUT_CONFIG"]))
	await _wait(1)
	_state_manager.transition_to(int(states["PLANNING"]))
	await _wait(10)

	var planning: Control = _main.get("planning_screen")
	_expect(planning != null and planning.visible, "the planning screen is up")
	if planning == null:
		return false
	var climb_picker: OptionButton = planning.get("climb_picker")
	var weather_picker: OptionButton = planning.get("weather_picker")
	_expect(climb_picker != null and weather_picker != null, "the plan has a picker for the climb and one for the weather")
	if climb_picker == null or weather_picker == null:
		return false
	_expect(climb_picker.item_count == conditions_script.CLIMBS.size() and weather_picker.item_count == conditions_script.WEATHER_WINDOWS.size(),
		"the pickers list every climb and every window (%d, %d)" % [climb_picker.item_count, weather_picker.item_count])
	_expect(planning.climb_id == conditions_script.DEFAULT_CLIMB and planning.weather_id == conditions_script.DEFAULT_WEATHER,
		"a first visit starts on the default day (%s, %s)" % [planning.climb_id, planning.weather_id])
	_expect(not climb_picker.disabled, "a descent chooses how the climb went")
	var day_label: Label = planning.route_info_panel.get_node_or_null("DayPlanLabel")
	var steady_plan := day_label.text if day_label != null else ""
	_expect(steady_plan.contains("Start 12:00"), "the day plan starts at noon after a steady climb (%s)" % steady_plan.replace("\n", " / "))

	# Pick the slow climb and the settled window, as the pickers do it
	var slow := -1
	for i in range(conditions_script.CLIMBS.size()):
		if conditions_script.CLIMBS[i]["id"] == "slow":
			slow = i
	var changes: Array = []
	planning.day_changed.connect(func(climb: String, window: String) -> void: changes.append([climb, window]))
	climb_picker.select(slow)
	climb_picker.item_selected.emit(slow)
	weather_picker.select(0)
	weather_picker.item_selected.emit(0)
	await _wait(2)
	_expect(planning.climb_id == "slow" and planning.weather_id == "settled", "picking changes the day (%s, %s)" % [planning.climb_id, planning.weather_id])
	_expect(changes.size() == 2 and changes[1] == ["slow", "settled"], "and the screen says so (%s)" % str(changes))
	var slow_plan := day_label.text if day_label != null else ""
	_expect(slow_plan.contains("Start 14:30") and slow_plan != steady_plan, "the day plan follows the climb (%s)" % slow_plan.replace("\n", " / "))
	var climb_note: Label = planning.get("climb_note")
	var weather_note: Label = planning.get("weather_note")
	_expect(climb_note != null and climb_note.text.contains("daylight"), "the climb's line says what it leaves of the day (%s)" % (climb_note.text if climb_note != null else ""))
	_expect(weather_note != null and weather_note.text.contains("Clear") and not weather_note.text.contains("logbook"),
		"a settled window promises no bonus (%s)" % (weather_note.text if weather_note != null else ""))
	planning.set_day("slow", "storm")
	_expect(weather_note != null and weather_note.text.contains("x1.30"), "a storm day says what it counts for (%s)" % (weather_note.text if weather_note != null else ""))
	_expect(weather_picker.selected == conditions_script.WEATHER_WINDOWS.size() - 1, "the picker follows a day set from code")
	planning.set_day("slow", "settled")

	# The day survives leaving the screen and coming back
	_state_manager.transition_to(int(states["LOADOUT_CONFIG"]))
	await _wait(2)
	_state_manager.transition_to(int(states["PLANNING"]))
	await _wait(10)
	_expect(planning.climb_id == "slow" and planning.weather_id == "settled" and climb_picker.selected == slow,
		"the chosen day is still there after a look at the pack")

	# Confirm: the run is that day
	var waited := 0
	while not planning.route_valid and waited < 600:
		await process_frame
		waited += 1
	_expect(planning.route_valid, "the direct line is a plan that can be confirmed")
	planning.confirm_button.pressed.emit()
	await _wait(30)
	if int(_state_manager.current_state) != int(states["DESCENT"]) \
			or not is_instance_valid(_locator.get_service("PlayerController")):
		return false
	var run: Object = _state_manager.current_run
	var chosen_climb: Dictionary = conditions_script.climb_option("slow")
	var chosen_window: Dictionary = conditions_script.weather_option("settled")
	_expect(run.start_conditions.climb_id == "slow" and run.start_conditions.weather_id == "settled", "the run carries the chosen day")
	_expect(is_equal_approx(run.start_conditions.time_of_day, float(chosen_climb["time_of_day"])), "it starts at the hour the climb put you on top")
	_expect(absf(run.body_state.fatigue - float(chosen_climb["fatigue"])) < 0.05 and absf(run.body_state.hydration - float(chosen_climb["hydration"])) < 0.05,
		"in the shape the climb left you (fatigue %.2f, water %.2f)" % [run.body_state.fatigue, run.body_state.hydration])
	_expect(run.start_conditions.avalanche != null, "with today's snowpack")
	var time: Node = _locator.get_service("TimeService") as Node
	_expect(time != null and absf(time.current_time - float(chosen_climb["time_of_day"])) < 0.2, "the clock on the mountain agrees (%.2f)" % (time.current_time if time != null else -1.0))

	# The mountain's weather is the window that was chosen, not a draw
	var weather: Node = _locator.get_service("WeatherService") as Node
	_expect(weather != null, "the weather service is up")
	if weather != null:
		_expect(int(weather.current_weather) == int(chosen_window["weather"]) and not weather.is_transitioning,
			"the descent starts in the weather chosen (%s)" % str(_enums.WeatherState.keys()[weather.current_weather]))
		_expect(int(weather.current_wind_strength) == int(chosen_window["wind"]), "and in its wind (%s)" % str(_enums.WindStrength.keys()[weather.current_wind_strength]))
		var windows: Array = weather.weather_windows
		_expect(windows.size() >= 12 and int(windows[0].weather) == int(chosen_window["weather"]) and int(windows[0].wind_strength) == int(chosen_window["wind"]),
			"the day's first window is that weather (%d windows)" % windows.size())
		var steps_ok := true
		var hours := 0.0
		for i in range(windows.size()):
			hours += fposmod(windows[i].end_time - windows[i].start_time, 24.0)
			if i > 0:
				if absi(int(weather.weather_rung(windows[i].weather)) - int(weather.weather_rung(windows[i - 1].weather))) > 1:
					steps_ok = false
				if absi(int(windows[i].wind_strength) - int(windows[i - 1].wind_strength)) > 1:
					steps_ok = false
		_expect(steps_ok, "weather and wind move a step at a time from window to window")
		_expect(absf(hours - 24.0) < 0.01, "the windows cover the day (%.2f h)" % hours)

		# How settled the day is decides how it goes, and the mountain bends it
		var means: Array[float] = []
		for option in conditions_script.WEATHER_WINDOWS:
			means.append(_mean_worst_weather(weather, option, 0.3))
		var ordered := true
		for i in range(1, means.size()):
			if means[i] <= means[i - 1] + 0.3:
				ordered = false
		_expect(ordered, "a less settled window turns out worse (worst weather in six hours, rungs: %s)" % str(means))
		_expect(means[0] < 1.0, "a settled day mostly stays clear or nearly (%.2f)" % means[0])
		var calm_mountain := _mean_worst_weather(weather, conditions_script.weather_option("changeable"), 0.1)
		var wild_mountain := _mean_worst_weather(weather, conditions_script.weather_option("changeable"), 0.9)
		_expect(wild_mountain > calm_mountain + 0.2, "the same window goes worse on a mountain whose weather turns fast (%.2f > %.2f)" % [wild_mountain, calm_mountain])
		var ladder: Array = weather.WEATHER_LADDER
		_expect(int(weather.step_weather(ladder[0], -1)) == int(ladder[0]) and int(weather.step_weather(ladder[ladder.size() - 1], 1)) == int(ladder[ladder.size() - 1]),
			"the weather cannot get better than clear or worse than a whiteout")
		_expect(int(weather.step_weather(int(_enums.WeatherState["STORM"]), -1)) == int(_enums.WeatherState["SNOW"]), "a storm eases to snowfall")
		# Put the day the run is on back
		seed(4000)
		weather.reset_for_run(int(chosen_window["weather"]))
		weather.generate_weather_windows(run.start_conditions.time_of_day, int(chosen_window["weather"]), int(chosen_window["wind"]), float(chosen_window["stability"]))
		randomize()
	_steady_the_mountain()
	return true


## The test says what happens from here; the mountain's own dice are put away
## (see _steady_the_mountain() in tests/test_audio.gd for why seed() is not
## enough)
func _steady_the_mountain() -> void:
	var player: Node3D = _locator.get_service("PlayerController") as Node3D
	player.posture.micro_slip_probability_scale = 0.0
	var weather: Node = _locator.get_service("WeatherService") as Node
	if weather != null:
		weather.base_change_probability = 0.0
		weather.weather_windows.clear()
	var avalanches: Object = _locator.get_service("AvalancheSystem")
	if is_instance_valid(avalanches):
		avalanches.active = false


# =============================================================================
# A GAMEPAD ON THE MOUNTAIN
# =============================================================================

func _test_gamepad_on_the_mountain() -> void:
	var states: Dictionary = _enums.GameState
	var settings: Object = _locator.get_service("GameSettings")
	var player: Node3D = _locator.get_service("PlayerController") as Node3D
	var hud: Node = _main.get("descent_hud")
	if settings == null or player == null or hud == null:
		_expect(false, "the descent is there for the gamepad checks")
		return

	# Start pauses and Start again goes on
	_send(_pad_button(JOY_BUTTON_START))
	_send(_pad_button(JOY_BUTTON_START, false))
	await _wait(5)
	_expect(int(_state_manager.current_state) == int(states["PAUSED"]), "Start pauses the descent")
	var resume: Button = (_main.get("pause_menu") as Node).get("resume_button")
	_expect(resume != null and root.gui_get_focus_owner() == resume, "the pause menu comes up with Resume in focus")
	_send(_pad_button(JOY_BUTTON_START))
	_send(_pad_button(JOY_BUTTON_START, false))
	await _wait(5)
	_expect(int(_state_manager.current_state) == int(states["DESCENT"]), "and Start again goes on with it")

	# The left stick: how far it is pushed is how hard the climber walks
	Input.action_press("move_forward", 0.5)
	await _seconds(0.3)
	var half: float = player.input_handler.raw_move_input.length()
	var from_half: Vector3 = player.global_position
	await _seconds(2.0)
	var half_way: float = from_half.distance_to(player.global_position)
	Input.action_release("move_forward")
	await _seconds(0.5)
	Input.action_press("move_forward", 1.0)
	await _seconds(0.3)
	var full: float = player.input_handler.raw_move_input.length()
	var from_full: Vector3 = player.global_position
	await _seconds(2.0)
	var full_way: float = from_full.distance_to(player.global_position)
	Input.action_release("move_forward")
	await _seconds(0.5)
	_expect(half > 0.2 and half < 0.6 and full > 0.95, "a stick half pushed is half an input, pushed home a whole one (%.2f, %.2f)" % [half, full])
	_expect(half_way > 0.2 and full_way > half_way * 1.2, "and the climber walks slower for it (%.1f m against %.1f m in two seconds)" % [half_way, full_way])

	# The right stick turns the view, at the speed the player set
	var camera: Node = player.camera_pivot
	settings.set_value("stick_sensitivity", 1.0)
	var yaw_before: float = camera.yaw
	Input.action_press("look_right", 1.0)
	await _seconds(0.5)
	Input.action_release("look_right")
	var turned: float = yaw_before - camera.yaw
	_expect(turned > 0.8 and turned < 1.8, "the right stick turns the view (%.2f rad in half a second)" % turned)
	settings.set_value("stick_sensitivity", 0.5)
	yaw_before = camera.yaw
	Input.action_press("look_right", 1.0)
	await _seconds(0.5)
	Input.action_release("look_right")
	var turned_slow: float = yaw_before - camera.yaw
	_expect(turned_slow > turned * 0.35 and turned_slow < turned * 0.65, "half the stick speed turns it half as fast (%.2f rad)" % turned_slow)
	settings.set_value("stick_sensitivity", 1.0)
	var pitch_before: float = camera.pitch
	Input.action_press("look_down", 1.0)
	await _seconds(0.2)
	Input.action_release("look_down")
	var pitched: float = camera.pitch - pitch_before
	settings.set_value("invert_y", true)
	pitch_before = camera.pitch
	Input.action_press("look_down", 1.0)
	await _seconds(0.2)
	Input.action_release("look_down")
	var pitched_inverted: float = camera.pitch - pitch_before
	settings.set_value("invert_y", false)
	_expect(absf(pitched) > 0.05 and signf(pitched) != signf(pitched_inverted), "invert Y turns the stick's up and down round too (%.2f, %.2f)" % [pitched, pitched_inverted])

	# The hints say what is in the player's hands
	var hints: Label = hud.find_child("Hints", true, false)
	settings._input(_pad_button(JOY_BUTTON_A))
	await _wait(2)
	# (a line too long for the screen is wrapped between hints, with no-break
	# spaces inside each)
	var pad_hints: String = hints.text.replace("\u00a0", " ") if hints != null else ""
	_expect(pad_hints.contains("Left stick move") and pad_hints.contains("Start pause") and pad_hints.contains("A glissade"),
		"with the gamepad in hand the hints name its controls (%s...)" % pad_hints.substr(0, 60))
	_expect(hints != null and hints.autowrap_mode != TextServer.AUTOWRAP_OFF and hints.custom_minimum_size.x <= 1920.0,
		"and the longer line wraps instead of running off the screen")
	settings._input(_key(KEY_W))
	await _wait(2)
	var key_hints: String = hints.text.replace("\u00a0", " ") if hints != null else ""
	_expect(key_hints.contains("WASD move") and key_hints.contains("Esc pause") and key_hints.contains("Space glissade"),
		"and with the keyboard, the keys (%s...)" % key_hints.substr(0, 60))
	settings.set_binding("slide_initiate", 0, KEY_J)
	await _wait(2)
	_expect(hints != null and hints.text.replace("\u00a0", " ").contains("J glissade"), "a key that was rebound is called by its new name at once")
	settings.reset_bindings()
	var shown_before: bool = hud.are_hints_visible()
	_send(_pad_button(JOY_BUTTON_LEFT_STICK))
	_send(_pad_button(JOY_BUTTON_LEFT_STICK, false))
	await _wait(2)
	_expect(hud.are_hints_visible() != shown_before, "pressing the left stick in shows or hides the hints")
	settings._input(_key(KEY_W))


# =============================================================================
# SAVE AND QUIT, CONTINUE
# =============================================================================

const TEST_SUSPEND := "user://suspended_run_test_front_end.dat"

## Set the run aside from the pause menu and pick it up again from the main
## menu. Returns false when the run did not come back (nothing to go on with).
func _test_save_and_continue() -> bool:
	var states: Dictionary = _enums.GameState
	var saves: Node = _locator.get_service("SaveManager") as Node
	var player: Node3D = _locator.get_service("PlayerController") as Node3D
	var weather: Node = _locator.get_service("WeatherService") as Node
	var time: Node = _locator.get_service("TimeService") as Node
	var ropes: Node = _locator.get_service("RopeService") as Node
	var mountain_db: Object = _locator.get_service("MountainDatabase")
	_expect(saves != null, "the save manager is up")
	if saves == null:
		return false
	# A file of the test's own: whoever runs this keeps their own saved run
	var real_path: String = saves.suspend_path
	saves.suspend_path = TEST_SUSPEND
	saves.clear_suspended_run()
	_expect(not saves.has_suspended_run(), "there is no run set aside to begin with")

	# --- a day with some history in it ---------------------------------------
	var run: Object = _state_manager.current_run
	Input.action_press("move_forward")
	await _seconds(4.0)
	Input.action_release("move_forward")
	await _seconds(0.5)
	run.body_state.fatigue = 0.37
	run.body_state.hydration = 0.61
	run.body_state.cold_exposure = 0.12
	var sprain: Resource = (load("res://src/core/data/injury.gd") as GDScript).new(
		int(_enums.InjuryType["SPRAIN"]), 0.3, int(_enums.BodyPart["LEFT_LEG"]), 14.6)
	run.body_state.add_injury(sprain)
	run.gear_state.damage_item(int(_enums.GearType["ROPE"]), 0.25)
	player.set_footwear(int(_enums.Footwear["BOOTS"]))
	_event_bus.record_incident("micro_slip", {"position": player.global_position, "slope": 12.0})
	var weathers: Dictionary = _enums.WeatherState
	var winds: Dictionary = _enums.WindStrength
	seed(77)
	weather.generate_weather_windows(time.current_time, int(weathers["CLOUDY"]), int(winds["MODERATE"]), 0.3, 0.3, 0.5)
	randomize()
	weather.wind_direction = Vector3(0.6, 0.0, -0.8)
	weather.target_wind_direction = weather.wind_direction
	await _seconds(0.5)

	# --- the run timer, for those who ask for it --------------------------------
	var settings: Object = _locator.get_service("GameSettings")
	var timer: Node = _locator.get_service("SpeedrunTimer") as Node
	var hud_now: Node = _main.get("descent_hud")
	var timer_caption: Label = hud_now.find_child("TimerCaption", true, false) if hud_now != null else null
	var timer_value: Label = hud_now.find_child("TimerValue", true, false) if hud_now != null else null
	_expect(settings != null and timer != null and timer_caption != null and timer_value != null, "the HUD has a place for the run timer")
	if timer_caption != null and timer_value != null and settings != null and timer != null:
		hud_now.refresh()
		_expect(not timer_caption.visible and not timer_value.visible, "which stays out of sight unless it is asked for")
		settings.set_value("show_timer", true)
		hud_now.refresh()
		var shown: String = timer_value.text
		_expect(timer_caption.visible and timer_value.visible and shown.begins_with(timer.format_clock(run.real_time_elapsed)),
			"asked for, it shows the time played so far (%s after %.1f s)" % [shown, run.real_time_elapsed])
		_expect(run.real_time_elapsed > 4.0 and absf(timer.get_elapsed_time() - run.real_time_elapsed) < 0.5,
			"and it is the run's own clock (%.1f s, run %.1f s)" % [timer.get_elapsed_time(), run.real_time_elapsed])

		# Splits: marks at shares of the height between the summit and base camp
		var split_caption: Label = hud_now.find_child("SplitCaption", true, false)
		var split_value: Label = hud_now.find_child("SplitValue", true, false)
		var heights: Object = _locator.get_service("TerrainService")
		var top: float = heights.start_position.y
		var bottom: float = heights.goal_position.y
		_expect(timer.get_current_splits().is_empty() and split_caption != null and not split_caption.visible,
			"near the summit no split has been noted and the HUD shows none")
		timer._check_marks(Vector3(0.0, top - 0.3 * (top - bottom), 0.0))
		var noted: Array = timer.get_current_splits()
		_expect(noted.size() == 1 and noted[0].id == "down_25" and absf(noted[0].time - run.real_time_elapsed) < 0.5,
			"a quarter of the way down is noted with the time on the clock")
		timer._check_marks(Vector3(0.0, top - 0.8 * (top - bottom), 0.0))
		timer._check_marks(Vector3(0.0, top - 0.1 * (top - bottom), 0.0))
		noted = timer.get_current_splits()
		_expect(noted.size() == 3 and noted[2].id == "down_75", "the marks are noted in order, once each, whatever comes after (%d)" % noted.size())
		hud_now.refresh()
		_expect(split_caption.visible and split_value != null and split_value.text.begins_with("75%"), "the HUD shows the last split (%s)" % (split_value.text if split_value != null else ""))
		_expect((run.get_meta("timer_splits", []) as Array).size() == 3, "and the run carries its splits")

	# --- when it can and cannot be saved -------------------------------------
	_expect(_main.get_suspend_block_reason() == "", "standing on the mountain, the run can be saved (%s)" % _main.get_suspend_block_reason())
	player.gear_action = &"crampons"
	_expect(_main.get_suspend_block_reason() != "", "not while crampons are going on")
	player.gear_action = &""
	ropes.rope_in_use = true
	_expect(_main.get_suspend_block_reason().contains("rope"), "not with the rope out (%s)" % _main.get_suspend_block_reason())
	ropes.rope_in_use = false
	var movement: Dictionary = _enums.PlayerMovementState
	var was_state: int = player.current_state
	player.current_state = int(movement["SLIDING"])
	_expect(_main.get_suspend_block_reason() != "", "not in a slide")
	player.current_state = was_state

	# --- closing the window on a descent keeps it, if nobody else's is there ----
	_main.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	_expect(saves.has_suspended_run() and int(_state_manager.current_state) == int(states["DESCENT"]),
		"closing the window on a descent writes it for Continue")
	var kept: Dictionary = saves.load_suspended_run()
	_expect(str((kept.get("run", {}) as Dictionary).get("run_id", "")) == run.run_id, "and it is this run")
	var other_run: Dictionary = run.to_save()
	other_run["run_id"] = "a_run_set_aside_earlier"
	saves.save_suspended_run({"run": other_run})
	_expect(not _main.save_run_on_close() and str((saves.load_suspended_run()["run"] as Dictionary).get("run_id", "")) == "a_run_set_aside_earlier",
		"but never in place of a run already set aside")
	saves.clear_suspended_run()
	player.gear_action = &"crampons"
	_expect(not _main.save_run_on_close() and not saves.has_suspended_run(), "and not where Save and Quit would be refused")
	player.gear_action = &""

	# --- what is about to be saved --------------------------------------------
	_state_manager.toggle_pause()
	await _wait(10)
	_expect(int(_state_manager.current_state) == int(states["PAUSED"]), "the descent is paused")
	var pause_menu: Control = _main.get("pause_menu")
	var save_quit: Button = pause_menu.get("save_quit_button") if pause_menu != null else null
	_expect(save_quit != null and save_quit.is_visible_in_tree() and not save_quit.disabled, "the pause menu offers Save and Quit")
	if save_quit == null:
		saves.suspend_path = real_path
		return false
	var profile: Object = saves.get_profile()
	var runs_before: int = profile.total_runs
	var before := {
		"run_id": run.run_id,
		"position": player.global_position,
		"yaw": player.rotation.y,
		"clock": float(time.current_time),
		"elapsed": float(run.game_time_elapsed),
		"distance": float(run.distance_traveled),
		"path": run.path_history.size(),
		"first": run.path_history[0] if run.path_history.size() > 0 else Vector3.ZERO,
		"decisions": run.decisions.size(),
		"incidents": run.incidents.size(),
		"rope": float(run.gear_state.get_item(int(_enums.GearType["ROPE"])).condition_value),
		"items": run.gear_state.items.size(),
		"windows": weather.weather_windows.size(),
		"window_2": int(weather.weather_windows[2].weather),
		"planned": (run.get_meta("planned_route", PackedVector3Array()) as PackedVector3Array).size(),
		"avalanche_seed": int(run.start_conditions.avalanche.seed),
		"avalanche_headline": str(run.start_conditions.avalanche.headline),
		"start_elevation": float(run.start_elevation),
	}
	_expect(before["path"] > 3 and before["distance"] > 2.0, "the day has a record so far (%d samples, %.0f m)" % [before["path"], before["distance"]])

	# --- Save and Quit ----------------------------------------------------------
	var suspended: Array = []
	var on_suspended := func(set_aside: Object) -> void: suspended.append(set_aside)
	_event_bus.run_suspended.connect(on_suspended)
	var ended: Array = []
	var on_ended := func(_finished: Object, _outcome: int) -> void: ended.append(true)
	_event_bus.run_ended.connect(on_ended)
	save_quit.pressed.emit()
	await _wait(20)
	_event_bus.run_suspended.disconnect(on_suspended)
	_expect(int(_state_manager.current_state) == int(states["MAIN_MENU"]), "Save and Quit goes to the main menu")
	_expect(not paused, "and the game is no longer paused")
	_expect(_state_manager.current_run == null and suspended.size() == 1, "the run is set aside, not ended")
	_expect(ended.is_empty() and profile.total_runs == runs_before, "nothing is recorded: it has no outcome yet")
	_expect(FileAccess.file_exists(TEST_SUSPEND) and saves.has_suspended_run(), "the run is on disk")
	var menu: Control = _main.get("main_menu")
	var continue_button: Button = menu.get("continue_button") if menu != null else null
	_expect(menu != null and menu.visible and continue_button != null and continue_button.visible,
		"the main menu offers Continue")
	_expect(continue_button != null and continue_button.text.contains("Knife Edge"), "and says which mountain (%s)" % (continue_button.text if continue_button != null else ""))
	_expect(not player.visible and not (_main.get("world") as Node3D).visible, "the mountain is put away")

	# --- everything the save should put back is knocked out of place -----------
	weather.reset_for_run(int(weathers["CLEAR"]))
	weather.weather_windows.clear()
	weather._set_wind_strength(int(winds["CALM"]))
	time.current_time = 3.0
	mountain_db.select_mountain("north_face", true)

	# --- Continue ----------------------------------------------------------------
	continue_button.pressed.emit()
	await _wait(60)
	_event_bus.run_ended.disconnect(on_ended)
	if int(_state_manager.current_state) != int(states["DESCENT"]) or _state_manager.current_run == null:
		saves.suspend_path = real_path
		return false
	var back: Object = _state_manager.current_run
	_expect(back != run and back.run_id == before["run_id"], "Continue brings the same run back")
	_expect(back.mountain_id == MOUNTAIN and mountain_db.get_selected_mountain().id == MOUNTAIN, "on its mountain")
	var terrain: Object = _locator.get_service("TerrainService")
	_expect(terrain.current_mountain == MOUNTAIN, "with that mountain's terrain loaded")
	var moved: float = player.global_position.distance_to(before["position"])
	_expect(moved < 1.5, "the climber stands where they stood (%.2f m off)" % moved)
	_expect(absf(angle_difference(player.rotation.y, before["yaw"])) < 0.05, "facing the way they faced")
	_expect(player.visible and int(player.footwear) == int(_enums.Footwear["BOOTS"]), "with the same things on their feet")
	_expect(absf(time.current_time - before["clock"]) < 0.1, "the clock is where it was (%.2f, was %.2f)" % [time.current_time, before["clock"]])
	_expect(back.game_time_elapsed >= before["elapsed"] and back.game_time_elapsed < before["elapsed"] + 0.1,
		"the day's elapsed time carries on (%.3f h, was %.3f)" % [back.game_time_elapsed, before["elapsed"]])
	_expect(absf(back.body_state.fatigue - 0.37) < 0.03 and absf(back.body_state.hydration - 0.61) < 0.03 and absf(back.body_state.cold_exposure - 0.12) < 0.03,
		"the body is as it was (fatigue %.2f, water %.2f, cold %.2f)" % [back.body_state.fatigue, back.body_state.hydration, back.body_state.cold_exposure])
	_expect(back.body_state.injuries.size() == 1 and int(back.body_state.injuries[0].type) == int(_enums.InjuryType["SPRAIN"]) \
		and int(back.body_state.injuries[0].location) == int(_enums.BodyPart["LEFT_LEG"]) and absf(back.body_state.injuries[0].severity - 0.3) < 0.001,
		"the sprained leg is still sprained")
	_expect(player.body_state == back.body_state and player.gear_state == back.gear_state, "the climber carries the run's body and pack")
	var rope: Object = back.gear_state.get_item(int(_enums.GearType["ROPE"]))
	_expect(back.gear_state.items.size() == before["items"] and rope != null and absf(rope.condition_value - before["rope"]) < 0.001,
		"the pack is as it was, worn rope and all (%d items, rope %.2f)" % [back.gear_state.items.size(), rope.condition_value if rope != null else -1.0])
	_expect(int(weather.current_weather) == int(weathers["CLOUDY"]) and int(weather.current_wind_strength) == int(winds["MODERATE"]),
		"the weather is the weather that was (%s, %s)" % [weathers.keys()[weather.current_weather], winds.keys()[weather.current_wind_strength]])
	_expect(weather.weather_windows.size() == before["windows"] and int(weather.weather_windows[2].weather) == before["window_2"],
		"and the rest of its day is the same day (%d windows)" % weather.weather_windows.size())
	_expect(weather.wind_direction.distance_to(Vector3(0.6, 0.0, -0.8)) < 0.2, "the wind blows from where it blew")
	_expect(back.path_history.size() >= before["path"] and back.path_history[0].distance_to(before["first"]) < 0.01,
		"the path walked so far is kept (%d samples)" % back.path_history.size())
	_expect(back.path_timestamps.size() == back.path_history.size() and back.path_modes.size() == back.path_history.size(), "with its times and how each stretch was travelled")
	_expect(back.distance_traveled >= before["distance"] and back.distance_traveled < before["distance"] + 5.0,
		"and the distance (%.1f m, was %.1f)" % [back.distance_traveled, before["distance"]])
	_expect(back.decisions.size() == before["decisions"] and back.incidents.size() == before["incidents"],
		"the day's decisions and incidents are the ones made (%d, %d)" % [back.decisions.size(), back.incidents.size()])
	_expect((back.get_meta("planned_route", PackedVector3Array()) as PackedVector3Array).size() == before["planned"] and before["planned"] >= 2, "the planned line is still the plan")
	_expect(back.start_conditions.climb_id == "slow" and back.start_conditions.weather_id == "settled", "the day chosen at the hut is remembered")
	_expect(back.start_conditions.avalanche != null and int(back.start_conditions.avalanche.seed) == before["avalanche_seed"] \
		and str(back.start_conditions.avalanche.headline) == before["avalanche_headline"], "and it is the same day's snowpack")
	_expect(is_equal_approx(back.start_elevation, before["start_elevation"]), "progress is still measured from the summit")
	_expect(not FileAccess.file_exists(TEST_SUSPEND) and not saves.has_suspended_run(), "the save is used up: there is no going back to it")
	if timer != null:
		_expect(back.real_time_elapsed >= run.real_time_elapsed and absf(timer.get_elapsed_time() - back.real_time_elapsed) < 0.5,
			"the run timer goes on from where it was (%.1f s, was %.1f)" % [timer.get_elapsed_time(), run.real_time_elapsed])
		var kept_splits: Array = timer.get_current_splits()
		var before_splits: Array = run.get_meta("timer_splits", [])
		_expect(kept_splits.size() == 3 and before_splits.size() == 3 and is_equal_approx(kept_splits[0].time, float(before_splits[0]["time"])) \
			and kept_splits[2].id == "down_75", "with the splits it had already noted, at the times they were noted")
	var hud: Node = _main.get("descent_hud")
	_expect(hud != null and (_main.get("world") as Node3D).visible, "the mountain and the HUD are back")
	_expect(root.get_viewport().get_camera_3d() == player.camera_pivot.camera, "seen through the climber's own camera")

	# It plays on: the climber can walk, and the record grows
	Input.action_press("move_forward")
	await _seconds(2.0)
	Input.action_release("move_forward")
	_expect(player.global_position.distance_to(before["position"]) > 1.0 and back.path_history.size() > before["path"],
		"the descent carries on from there")

	# --- files that are not a run this version can read ------------------------
	var other := FileAccess.open(TEST_SUSPEND, FileAccess.WRITE)
	other.store_var({"version": 999, "run": back.to_save()}, false)
	other.close()
	_expect(not saves.has_suspended_run() and saves.load_suspended_run().is_empty(), "a save from another version is not read")
	var junk := FileAccess.open(TEST_SUSPEND, FileAccess.WRITE)
	junk.store_string("this is not a saved run at all")
	junk.close()
	_expect(not saves.has_suspended_run(), "nor is a file that is not a save")
	_expect(not saves.save_suspended_run({"nothing": true}) , "and something that is not a run is not written")
	saves.clear_suspended_run()

	# One place for a run set aside: the pause menu says when saving would
	# replace another, and the menu offers nothing it could not continue
	_expect(_main._suspend_replaces_note() == "", "with nothing set aside, saving replaces nothing")
	saves.save_suspended_run({"run": back.to_save()})
	_expect(_main._suspend_replaces_note().contains("Knife Edge"), "with a run set aside, the pause menu says saving replaces it (%s)" % _main._suspend_replaces_note())
	var elsewhere: Dictionary = back.to_save()
	elsewhere["mountain_id"] = "a_mountain_that_is_not_in_this_version"
	saves.save_suspended_run({"run": elsewhere})
	menu.refresh()
	_expect(not continue_button.visible, "a run on a mountain this version does not have is not offered")
	saves.clear_suspended_run()
	_expect(not FileAccess.file_exists(TEST_SUSPEND), "the test's own save file is gone")
	saves.suspend_path = real_path

	# A run with nothing in it comes back empty-handed rather than broken
	var context_script: GDScript = load("res://src/core/data/run_context.gd") as GDScript
	_expect(context_script.from_save({}) == null and context_script.from_save({"mountain_id": MOUNTAIN}) == null, "data that is not a run gives no run")
	var bare: Object = context_script.from_save({"mountain_id": MOUNTAIN, "start_conditions": {}})
	_expect(bare != null and bare.body_state != null and bare.gear_state != null and not bare.is_complete,
		"a run saved with almost nothing still has a body and a pack")

	# Places that are none, or lie outside the world: a line through one would never
	# be measured to its end, and nobody can stand there
	var data: Dictionary = back.to_save()
	for nowhere: Vector3 in [Vector3(NAN, 0.0, 0.0), Vector3(INF, 0.0, 0.0), Vector3(1.0e12, 0.0, 0.0)]:
		var line: PackedVector3Array = back.path_history.duplicate()
		line[line.size() / 2] = nowhere
		data["path_history"] = line
		data["metas"]["planned_route"] = line
		var without: Object = context_script.from_save(data)
		_expect(without != null and without.path_history.is_empty() and without.path_timestamps.is_empty() and without.path_modes.is_empty()
			and without.summit_path_index == -1 and not without.has_meta("planned_route"), "a saved way through %s is left out" % nowhere)
	data["metas"]["planned_route"] = "gone"
	data["metas"]["guide_route"] = "normal"
	var planless: Object = context_script.from_save(data)
	_expect(not planless.has_meta("planned_route") and str(planless.get_meta("guide_route", "")) == "normal", "so is a plan that is no line, and nothing else")
	var stood: Vector3 = player.global_position
	for nowhere: Vector3 in [Vector3(NAN, NAN, NAN), Vector3(stood.x, INF, stood.z), stood + Vector3.UP * 5000.0]:
		_main._place_resumed_player({"position": nowhere, "yaw": NAN}, stood)
		_expect(player.global_position.distance_to(stood) < 1.5 and player.rotation.is_finite(), "whoever was saved at %s stands on the mountain (%s)" % [nowhere, player.global_position])

	# The dice go away again for what follows
	_steady_the_mountain()
	return true


# =============================================================================
# THE FILM CREW'S DRONE
# =============================================================================

func _test_drone() -> void:
	var drones: Node = _locator.get_service("DroneService") as Node
	var player: Node3D = _locator.get_service("PlayerController") as Node3D
	var terrain: Object = _locator.get_service("TerrainService")
	var weather: Node = _locator.get_service("WeatherService") as Node
	_expect(drones != null and drones.drone != null and drones.drone.is_active, "the film crew's drone is in the air for the descent")
	if drones == null or drones.drone == null:
		return
	var drone: Node3D = drones.drone
	var winds: Dictionary = _enums.WindStrength
	weather._set_wind_strength(int(winds["MODERATE"]))
	await _seconds(2.0)

	# It used to be created at the world's origin, kilometres under the
	# summit, and to spend the whole descent flying up toward the climber
	var apart := drone.global_position.distance_to(player.global_position)
	var clear: float = drone.global_position.y - terrain.get_height_at(drone.global_position)
	_expect(apart < 60.0, "it takes off beside the climber (%.0f m away)" % apart)
	_expect(clear > 1.5, "clear of the ground (%.1f m up)" % clear)
	var climber_camera: Camera3D = player.camera_pivot.camera
	_expect(root.get_viewport().get_camera_3d() == climber_camera and not drones.is_drone_view(),
		"the descent starts in the climber's own view")

	Input.action_press("move_forward")
	await _seconds(8.0)
	Input.action_release("move_forward")
	apart = drone.global_position.distance_to(player.global_position)
	_expect(apart < 60.0 and drone.controller.is_following, "it keeps station while the climber walks (%.0f m)" % apart)

	# Moved a long way at once (a new run, a test): flown back, not left behind
	# (short of base camp: arriving there would end the run)
	var away: Vector3 = terrain.goal_position + (terrain.start_position - terrain.goal_position).normalized() * 80.0
	away.y = terrain.get_height_at(away) + 0.3
	_expect(away.distance_to(player.global_position) > 300.0, "there is ground a long way from the summit")
	player.global_position = away
	player.velocity = Vector3.ZERO
	await _seconds(1.5)
	apart = drone.global_position.distance_to(player.global_position)
	_expect(apart < 60.0, "moved across the mountain, the climber has the drone with them again (%.0f m)" % apart)
	var top: Vector3 = terrain.start_position
	top.y = terrain.get_height_at(top) + 0.3
	player.global_position = top
	player.velocity = Vector3.ZERO
	await _seconds(1.5)

	# A storm does not take it away
	weather._set_wind_strength(int(winds["SEVERE"]))
	await _seconds(8.0)
	apart = drone.global_position.distance_to(player.global_position)
	_expect(apart < 80.0, "in a severe wind it is still with the climber (%.0f m, wind %.0f m/s)" % [apart, weather.wind_speed])
	weather._set_wind_strength(int(winds["MODERATE"]))
	_expect(int(_state_manager.current_state) == int(_enums.GameState["DESCENT"]), "the descent is still on")

	# B: the screen shows the drone's camera, and back
	var hud: Node = _main.get("descent_hud")
	var tag: Control = hud.find_child("ViewTag", true, false) as Control if hud != null else null
	await _tap("drone_view")
	await _wait(2)
	_expect(drones.is_drone_view() and root.get_viewport().get_camera_3d() == drones.drone_camera,
		"B puts the drone's camera on the screen")
	_expect(tag != null and tag.visible, "and the HUD says whose camera it is")
	await _tap("drone_view")
	await _wait(2)
	_expect(not drones.is_drone_view() and root.get_viewport().get_camera_3d() == climber_camera and tag != null and not tag.visible,
		"B again gives the climber's own view back")

	# A fatal sequence is watched through the drone, in one take
	var phases: Dictionary = _enums.FatalPhase
	_event_bus.fatal_event_started.emit(int(phases["MOMENT_OF_ERROR"]))
	await _wait(3)
	_expect(drones.fatal_view and root.get_viewport().get_camera_3d() == drones.drone_camera,
		"a fatal event cuts to the drone's camera")
	await _tap("drone_view")
	await _wait(2)
	_expect(root.get_viewport().get_camera_3d() == drones.drone_camera, "which B does not cut away from")
	_expect(not drone.controller.is_following and drone.let_subject_go, "the drone stops keeping station on the climber")
	var run_panel: Control = hud.find_child("RunPanel", true, false) as Control
	_expect(run_panel != null and run_panel.modulate.a < 0.01 and tag.modulate.a < 0.01, "and the screen is cleared of text")
	var before: Vector3 = drone.global_position
	player.global_position += Vector3(0.0, -400.0, 0.0)
	await _seconds(2.0)
	_expect(drone.global_position.distance_to(before) < 40.0,
		"the drone does not follow the climber into the void (moved %.0f m as they dropped 400)" % drone.global_position.distance_to(before))

	# Sent somewhere over the climber, it goes to the side instead
	player.global_position = top
	player.velocity = Vector3.ZERO
	await _wait(2)
	drone.controller.set_target_position(player.global_position + Vector3(1.0, 30.0, 0.0), 0.5)
	var sent: Vector3 = drone.controller.target_position if drone.controller.pending_move.is_empty() else drone.controller.pending_move["position"]
	var aside := Vector2(sent.x - player.global_position.x, sent.z - player.global_position.z).length()
	_expect(aside > 20.0, "and is never sent to hover over them (%.0f m to the side at %.0f m up)" % [aside, sent.y - player.global_position.y])

	# The run ends the way a fatal one does, and the player goes home
	var timer: Node = _locator.get_service("SpeedrunTimer") as Node
	var best_before: float = timer.get_personal_best(MOUNTAIN, false) if timer != null else -1.0
	_event_bus.fatal_event_completed.emit()
	_state_manager.complete_run(int(_enums.ResolutionType["FATALITY"]), "test")
	await _wait(5)
	if timer != null:
		_expect(not timer.last_was_best and is_equal_approx(timer.get_personal_best(MOUNTAIN, false), best_before),
			"a run that ended on the mountain is nobody's fastest return")
	var resolution: Node = _main.get("resolution_screen")
	var played_shown := false
	if resolution != null:
		for label in resolution.stats_container.find_children("*", "Label", true, false):
			if (label as Label).text == "Played:":
				played_shown = true
	_expect(played_shown, "with the timer asked for, the resolution screen says how long was played")
	var splits_shown := 0
	if resolution != null:
		for label in resolution.stats_container.find_children("*", "Label", true, false):
			if (label as Label).text in ["Quarter way down:", "Halfway down:", "Three quarters down:"]:
				splits_shown += 1
	_expect(splits_shown == 3, "and the splits on the way (%d)" % splits_shown)
	var timer_settings: Object = _locator.get_service("GameSettings")
	if timer_settings != null:
		timer_settings.set_value("show_timer", false)
	_state_manager.transition_to(int(_enums.GameState["POST_GAME"]))
	await _wait(5)
	_state_manager.transition_to(int(_enums.GameState["MAIN_MENU"]))
	await _wait(5)
	_expect(int(_state_manager.current_state) == int(_enums.GameState["MAIN_MENU"]), "the run is over and the menu is up")
	_expect(not drones.is_drone_view() and not drones.fatal_view and not drone.let_subject_go,
		"back at the menu, the next run will start in the climber's own view")
	var menu: Control = _main.get("main_menu")
	var saves: Node = _locator.get_service("SaveManager") as Node
	if menu != null and saves != null and not saves.has_suspended_run():
		_expect(not (menu.get("continue_button") as Button).visible, "with no run set aside, the menu offers no Continue")


# =============================================================================
# HELPERS
# =============================================================================

func _seconds(seconds: float) -> void:
	for i in range(int(ceil(seconds * 60.0))):
		await physics_frame


## Press and release an action as an input event, the way a key arrives.
## Pushed into the viewport: without a window (headless) nothing delivers
## Input.parse_input_event() to the scene.
func _tap(action: String) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	root.push_input(event)
	await physics_frame
	await physics_frame
	var release := InputEventAction.new()
	release.action = action
	release.pressed = false
	root.push_input(release)


func _wait(frames: int) -> void:
	for i in range(frames):
		await process_frame


func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_front_end] ok: %s" % what)
	else:
		print("[test_front_end] FAILED: %s" % what)
		_failures.append(what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	# The run timer goes back to the file and the bests of whoever runs this
	var timer: Node = _locator.get_service("SpeedrunTimer") as Node if _locator != null else null
	if timer != null and not _real_timer_path.is_empty():
		timer.data_path = _real_timer_path
		timer.personal_bests = _real_timer_bests
		timer.gold_splits = _real_timer_golds
		if FileAccess.file_exists(TEST_TIMER_DATA):
			DirAccess.remove_absolute(TEST_TIMER_DATA)
	if _failures.is_empty():
		print("[test_front_end] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_front_end] FAIL: %d problem(s): %s" % [_failures.size(), "; ".join(_failures)])
		quit(1)
