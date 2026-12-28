extends SceneTree
## The whole game with nothing but a gamepad in hand: every screen is reached,
## used and left again with button presses and the sticks alone.
##
## Run from the project root:
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_controller.gd
## Exit code 0 on PASS, 1 on FAIL (prints "[test_controller] PASS" / "FAIL: ...").
##
## What it covers:
##   - on every screen something has the focus, and the D-pad reaches every
##     button, slider, list and card of it (_reach_all), and nothing behind it
##   - leaving a screen gives the focus back to the button that opened it: the
##     settings, the logbook, the map and body checks, streaming, the replays
##   - "Abandon Run?": the question has the focus (Cancel first) and keeps it,
##     the press that opened it answers nothing, B and Cancel go back to the
##     button behind it, Abandon ends the run; again on the second pause, and
##     the same with the keyboard and the mouse
##   - a press goes to one place only: B on the plan goes back one screen, A
##     twice on Resume does not pause again, B to leave the menu or fold the
##     map does not take the crampons off
##   - Pause put on A, the D-pad or a shoulder button by the player leaves the
##     menus usable
##   - pages turned with LB and RB take the focus along; a control that waits
##     for its new button can be left alone with the stick
##   - a waypoint is drawn on the planning map, both replays are wound with the
##     D-pad, and the right stick scrolls text
##
## Nothing here calls grab_focus() or a handler: _go_to() finds the way to a
## control and presses the D-pad along it, so a control that cannot be reached
## fails the test.
##
## Implementation note: a "-s" script is compiled BEFORE the project autoloads
## are registered, so this file must not name GameStateManager, GameEnums,
## ServiceLocator or any project class_name at compile time (see
## tests/smoke_goal.gd).

const MOUNTAIN := "knife_edge"
const TEST_SUSPEND := "user://suspended_run_test_controller.dat"
const D_PAD := {
	SIDE_LEFT: JOY_BUTTON_DPAD_LEFT, SIDE_RIGHT: JOY_BUTTON_DPAD_RIGHT,
	SIDE_TOP: JOY_BUTTON_DPAD_UP, SIDE_BOTTOM: JOY_BUTTON_DPAD_DOWN,
}

var _state_manager: Node = null
var _enums: Node = null
var _locator: Node = null
var _main: Node = null
var _failures: Array[String] = []
var _checks: int = 0

## Whether the event being sent has reached the window
var _arrived: bool = false


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	if _state_manager == null or _enums == null or _locator == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	# (without a window the root is tiny, and the screens would be laid out in that)
	root.size = Vector2i(1920, 1080)
	root.window_input.connect(func(_event: InputEvent) -> void: _arrived = true)
	_main = (load("res://src/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)
	await _wait(0.3)
	var settings: Node = _locator.get_service("GameSettings") as Node
	settings.persist = false
	settings.reset()
	settings.reset_bindings()
	(_locator.get_service("SaveManager") as Node).suspend_path = TEST_SUSPEND
	(_locator.get_service("MountainDatabase") as Node).select_mountain(MOUNTAIN)

	await _test_main_menu()
	await _test_settings()
	if not await _test_the_way_to_the_mountain():
		_finish("the way to the mountain ends here")
		return
	await _test_pause_menu()
	if not await _test_abandoning():
		_finish("the run could not be abandoned")
		return
	await _test_after_the_run()
	await _test_second_day()
	_finish("")


# =============================================================================
# MENUS
# =============================================================================

func _test_main_menu() -> void:
	var menu: Control = _main.get("main_menu")
	_has_focus(menu.new_descent_button, "the main menu starts on New Descent")
	_reach_all(menu, "main menu")
	await _push_stick(JOY_AXIS_LEFT_Y, 1.0)
	_has_focus(menu.logbook_button, "the left stick moves the focus down")
	await _press(JOY_BUTTON_A)
	var logbook: Control = _main.get("stats_display")
	_expect(logbook != null and logbook.visible and logbook.is_ancestor_of(_focus()), "A opens the logbook, which has the focus (%s)" % _name(_focus()))
	await _press(JOY_BUTTON_B)
	_expect(not logbook.visible, "B closes it")
	_has_focus(menu.logbook_button, "and the focus is back where it was")


func _test_settings() -> void:
	var menu: Control = _main.get("main_menu")
	await _go_to(menu.settings_button)
	await _press(JOY_BUTTON_A)
	var screen: Control = _main.get("settings_screen")
	_expect(screen != null and screen.visible, "the settings open")
	var tabs: TabContainer = screen.get("tabs")
	for page in tabs.get_tab_count():
		_reach_all(screen, "settings, %s" % tabs.get_tab_title(tabs.current_tab))
		await _press(JOY_BUTTON_RIGHT_SHOULDER)
	_expect(tabs.current_tab == 0, "RB goes round the pages")

	# The page is turned while one of its controls has the focus
	var controls: Dictionary = screen.get("_controls")
	await _go_to(controls["volume_ambient"])
	await _press(JOY_BUTTON_RIGHT_SHOULDER)
	_expect(tabs.current_tab == 1 and _focus() != null and tabs.get_current_tab_control().is_ancestor_of(_focus()),
		"turning the page takes the focus along (%s)" % _name(_focus()))

	# A list to pick from: it opens, B closes only the list, A picks
	var picture: OptionButton = controls["picture"]
	var popup := picture.get_popup()
	await _go_to(picture)
	await _press(JOY_BUTTON_A)
	_expect(popup.visible, "A opens the choice of picture")
	await _press(JOY_BUTTON_B)
	_expect(not popup.visible and screen.visible, "B closes the list and not the settings")
	_has_focus(picture, "the focus is on the choice")
	await _press(JOY_BUTTON_A)
	await _press(JOY_BUTTON_DPAD_DOWN)
	await _press(JOY_BUTTON_A)
	_expect(not popup.visible and picture.selected != 0, "down and A pick another (%s)" % picture.text)
	_has_focus(picture, "and the focus stays")

	# Reset ends up with nothing left to reset, and is not a dead end
	await _go_to(screen.get("reset_button"))
	await _press(JOY_BUTTON_A)
	_expect(picture.selected == 0, "Reset puts the picture back")
	await _go_to(screen.get("back_button"))

	# A control waiting for its new button
	await _press(JOY_BUTTON_RIGHT_SHOULDER)
	var probe: Button = screen.find_child("probe_pad", true, false)
	await _go_to(probe)
	var was := probe.text
	await _press(JOY_BUTTON_A)
	_expect(probe.text != was, "A on a gamepad control waits for the new button (%s)" % probe.text)
	await _push_stick(JOY_AXIS_LEFT_Y, 1.0)
	_expect(probe.text == was, "a push of the stick leaves it as it was (%s)" % probe.text)
	_has_focus(probe, "and does not move the focus")
	await _press(JOY_BUTTON_B)
	_expect(not screen.visible, "B closes the settings")
	_has_focus(menu.settings_button, "and the focus is back on Settings")


func _test_the_way_to_the_mountain() -> bool:
	var menu: Control = _main.get("main_menu")
	await _go_to(menu.new_descent_button)
	await _press(JOY_BUTTON_A)
	_state_is("MOUNTAIN_SELECT", "A on New Descent")
	# There and back once, faster than the menu fades: the second time the
	# screen is built anew
	await _press(JOY_BUTTON_B, 0.6)
	_state_is("MAIN_MENU", "B on the mountains")
	await _press(JOY_BUTTON_A)
	_state_is("MOUNTAIN_SELECT", "A on New Descent again")
	var mountains: Control = _main.get("mountain_select_screen")
	_reach_all(mountains, "mountains")
	await _press(JOY_BUTTON_A)
	var details: ScrollContainer = mountains.find_child("DetailScroll", true, false)
	var longer := details.get_v_scroll_bar().max_value - details.get_v_scroll_bar().page
	if longer > 1.0:
		await _push_stick(JOY_AXIS_RIGHT_Y, 1.0, 0.3)
		_expect(details.scroll_vertical > 0, "the right stick scrolls the mountain's details (%d of %d px)" % [details.scroll_vertical, int(longer)])
	var onward: Button = mountains.find_child("ContinueButton", true, false)
	_expect(onward != null and not onward.disabled, "a chosen mountain can be gone on with, on the second visit too")
	await _go_to(onward)
	await _press(JOY_BUTTON_A)
	_state_is("LOADOUT_CONFIG", "A on Select Loadout")
	if not _in_state("LOADOUT_CONFIG"):
		return false

	var pack: Control = _main.get("loadout_config_screen")
	_reach_all(pack, "loadout")
	# The last thing in the list is a long way down it
	var gear: ScrollContainer = pack.find_child("GearScroll", true, false)
	var last: Control = null
	for toggle: Control in (pack.get("gear_toggles") as Dictionary).values():
		if last == null or toggle.global_position.y > last.global_position.y:
			last = toggle
	await _go_to(last)
	_expect(gear.get_global_rect().intersects(last.get_global_rect()) and gear.scroll_vertical > 0,
		"the list of gear follows the focus (scrolled %d px)" % gear.scroll_vertical)
	await _go_to(pack.find_child("StartButton", true, false))
	await _press(JOY_BUTTON_A, 1.0)
	_state_is("PLANNING", "A on the pack's way on")

	var plan: Control = _main.get("planning_screen")
	if plan == null:
		return false
	_has_focus(plan.confirm_button, "the plan starts on the way down the mountain")
	await _press(JOY_BUTTON_B, 0.4)
	_state_is("LOADOUT_CONFIG", "B on the plan goes back one screen, not two")
	await _go_to(pack.find_child("StartButton", true, false))
	await _press(JOY_BUTTON_A, 1.0)
	var pages: TabContainer = plan.find_child("Tabs", true, false)
	for page in pages.get_tab_count():
		_reach_all(plan, "plan, %s" % pages.get_tab_title(pages.current_tab))
		var above: Control = plan.confirm_button.find_valid_focus_neighbor(SIDE_TOP)
		_expect(above != null and pages.is_ancestor_of(above), "and up from the way down the mountain is the plan, not the strip of the map (%s)" % _name(above))
		await _press(JOY_BUTTON_RIGHT_SHOULDER)
	await _go_to(plan.weather_picker)
	for page in pages.get_tab_count():
		await _press(JOY_BUTTON_RIGHT_SHOULDER)
		_expect(_focus() != null and plan.is_ancestor_of(_focus()), "the focus comes along to %s (%s)" % [pages.get_tab_title(pages.current_tab), _name(_focus())])

	# A line of one's own
	var map: Control = plan.map_display
	await _go_to(plan.draw_button)
	await _press(JOY_BUTTON_A)
	_has_focus(map, "A on Draw Route takes the pencil up on the map")
	_expect(map.is_copied() and map.waypoints.size() > 2, "with the normal route still on it (%d waypoints)" % map.waypoints.size())
	var notes: Label = plan.route_info_panel.get_node("RecommendationsLabel")
	var planner: GDScript = load("res://src/ui/planning/route_planner.gd")
	plan.current_analysis.recommendations.append(planner.OTHER_LINE)
	plan._update_route_info()
	_expect(notes.text.contains("the normal route") and not notes.text.contains("alternative"),
		"and nobody advises another line than the easiest (%s)" % notes.text.replace("\n", " / "))
	var zoom: float = map.zoom
	await _press(JOY_BUTTON_RIGHT_SHOULDER)
	_expect(map.zoom > zoom and map.is_copied(), "RB looks closer and marks nothing")
	await _push_stick(JOY_AXIS_LEFT_Y, 1.0, 0.3)
	await _press(JOY_BUTTON_A)
	await _push_stick(JOY_AXIS_LEFT_X, 1.0, 0.3)
	await _press(JOY_BUTTON_A)
	_expect(map.waypoints.size() == 2 and map.waypoints[1].x > map.waypoints[0].x and map.waypoints[0].y > map.summit_position.y,
		"the stick moves it and A marks waypoints of a new line (%s)" % str(map.waypoints))
	await _press(JOY_BUTTON_X)
	_expect(map.waypoints.size() == 1, "X takes the last one back")
	_has_focus(map, "the focus stays on the map meanwhile")
	await _press(JOY_BUTTON_B)
	_state_is("PLANNING", "B puts the pencil down")
	_has_focus(plan.draw_button, "with the focus back on Draw Route")
	await _go_to(plan.clear_button)
	await _press(JOY_BUTTON_A)
	_expect(map.waypoints.is_empty(), "and Clear Route rubs the line out")
	plan.refresh()
	_expect(map.waypoints.is_empty(), "for good")

	await _go_to(plan.confirm_button)
	await _press(JOY_BUTTON_A, 1.5)
	_state_is("DESCENT", "A on Begin Descent")
	return _in_state("DESCENT") and is_instance_valid(_locator.get_service("PlayerController"))


# =============================================================================
# THE PAUSE MENU AND ITS QUESTION
# =============================================================================

func _test_pause_menu() -> void:
	var player: Node = _locator.get_service("PlayerController") as Node
	var physical_map: Node = _main.get("physical_map")
	await _press(JOY_BUTTON_Y, 0.8)
	_expect(physical_map.is_open, "Y pulls the map out")
	await _press(JOY_BUTTON_B, 0.6)
	_expect(not physical_map.is_open and player.gear_action == &"", "B folds it, and leaves the crampons alone (%s)" % player.gear_action)

	await _press(JOY_BUTTON_START)
	_state_is("PAUSED", "Start")
	var menu: Control = _main.get("pause_menu")
	_has_focus(menu.resume_button, "the pause menu starts on Resume")
	_reach_all(menu, "pause menu")
	await _press(JOY_BUTTON_B)
	_expect(_in_state("DESCENT") and player.gear_action == &"", "B goes on with the descent, and leaves the crampons alone (%s)" % player.gear_action)
	await _press(JOY_BUTTON_START)
	await _press(JOY_BUTTON_A, 0.0)
	await _press(JOY_BUTTON_A)
	_state_is("DESCENT", "A on Resume, and once more while the menu fades")

	# Everything that opens from here can be used, and is left to where it was
	await _press(JOY_BUTTON_START)
	for row: Array in [["map_button", "map_check_overlay"], ["self_check_button", "self_check_screen"],
			["settings_button", "settings_screen"], ["streaming_button", "streaming_settings"]]:
		var opener: Button = menu.get(row[0])
		for way_back in [JOY_BUTTON_B, JOY_BUTTON_START]:
			await _go_to(opener)
			_state_manager.current_run.current_time = 13.61
			await _press(JOY_BUTTON_A)
			var screen: Control = _main.get(row[1])
			_expect(screen != null and screen.visible and not menu.visible, "A on %s opens it" % opener.text)
			_reach_all(screen, opener.text)
			if opener == menu.map_button:
				var says: Array = screen.info_content.find_children("*", "Label", true, false).map(func(label: Label) -> String: return label.text)
				_expect("13:36" in says, "the map check says what the time is (13:36 in %s)" % [says])
			await _press(way_back, 0.4)
			_expect(not screen.visible and menu.visible and paused, "%s is left with %s" % [opener.text, "B" if way_back == JOY_BUTTON_B else "Start"])
			_has_focus(opener, "and the focus is back on %s" % opener.text)
			if screen.visible:
				# (so that what follows is not about this)
				screen.emit_signal("close_requested")
				if _in_state("MAP_CHECK"):
					_state_manager.exit_map_check()
				await _wait(0.4)

	# Pause can be put on a button the menus use: in them it goes on doing what
	# it always does there
	var settings: Node = _locator.get_service("GameSettings") as Node
	for button: int in [JOY_BUTTON_A, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_RIGHT_SHOULDER]:
		settings.set_binding("pause", 1, button)
		await _go_to(menu.settings_button)
		await _press(JOY_BUTTON_A)
		var screen: Control = _main.get("settings_screen")
		# (they open on Back, which A would press: up to the last slider first)
		var tabs: TabContainer = screen.get("tabs")
		for page in tabs.get_tab_count():
			if tabs.current_tab != 0:
				await _press(JOY_BUTTON_RIGHT_SHOULDER)
		await _press(JOY_BUTTON_DPAD_UP)
		await _press(button)
		_expect(screen.visible and paused, "with Pause on button %d, that button still works in the settings" % button)
		if screen.visible:
			await _press(JOY_BUTTON_B)
		if not paused:
			await _press(JOY_BUTTON_START)
		settings.reset_bindings()


## Returns whether the run was abandoned
func _test_abandoning() -> bool:
	var menu: Control = _main.get("pause_menu")
	# The second time round the menu is not the same menu fresh from its scene
	for time in ["the first time", "after going on and pausing again"]:
		await _go_to(menu.abandon_button)
		await _press(JOY_BUTTON_A)
		var question: Control = menu.confirm_dialog
		_expect(question.visible and _in_state("PAUSED"), "A on Abandon Run asks first (%s)" % time)
		_has_focus(_button(question, "Cancel"), "the question has the focus, on Cancel (%s)" % time)
		_reach_all(question, "Abandon Run?")
		for side: int in [SIDE_TOP, SIDE_BOTTOM, SIDE_LEFT, SIDE_RIGHT, SIDE_RIGHT, SIDE_BOTTOM, SIDE_TOP]:
			await _press(D_PAD[side])
			_expect(_focus() != null and question.is_ancestor_of(_focus()), "it keeps the focus (%s)" % _name(_focus()))
		for axis: int in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y]:
			for way: float in [-1.0, 1.0]:
				await _push_stick(axis, way)
				_expect(_focus() != null and question.is_ancestor_of(_focus()), "with the stick too (%s)" % _name(_focus()))
		await _press(JOY_BUTTON_B)
		_expect(not question.visible and _in_state("PAUSED"), "B takes the question back, and only that")
		_has_focus(menu.abandon_button, "and the focus is on Abandon Run again")
		await _press(JOY_BUTTON_A)
		await _go_to(_button(question, "Cancel"))
		await _press(JOY_BUTTON_A)
		_expect(not question.visible and _in_state("PAUSED"), "A on Cancel does the same")
		_has_focus(menu.abandon_button, "with the focus where it was")
		# Asked, taken back and asked again faster than anything can fade
		await _press(JOY_BUTTON_A)
		await _press(JOY_BUTTON_B, 0.0)
		await _press(JOY_BUTTON_A, 0.4)
		_expect(question.visible and _focus() != null and question.is_ancestor_of(_focus()), "asked again at once, it is there to be answered")
		await _press(JOY_BUTTON_B)
		if time == "the first time":
			# B twice within one frame, as in a slow moment
			await _press(JOY_BUTTON_A)
			for i in 2:
				_send_button(JOY_BUTTON_B, true)
				_send_button(JOY_BUTTON_B, false)
			await _wait(0.0)
			_expect(_in_state("DESCENT") and _focus() == null, "B twice at once goes on, with no focus left in the menu (%s)" % _name(_focus()))
			await _press(JOY_BUTTON_START)
			await _press(JOY_BUTTON_START)
			_state_is("DESCENT", "Start")
			await _wait(0.3)
			await _press(JOY_BUTTON_START)
			_has_focus(menu.resume_button, "paused again, the menu starts on Resume")

	await _test_question_without_a_gamepad(menu)

	await _go_to(menu.abandon_button)
	await _press(JOY_BUTTON_A)
	await _go_to(_button(menu.confirm_dialog, "Abandon"))
	await _press(JOY_BUTTON_A, 0.6)
	_state_is("RESOLUTION", "A on Abandon")
	var run: Object = _state_manager.current_run
	_expect(run != null and run.is_complete, "the run is over")
	return _in_state("RESOLUTION")


## The keyboard and the mouse answer the same question the same way
func _test_question_without_a_gamepad(menu: Control) -> void:
	var question: Control = menu.confirm_dialog
	await _go_to(menu.abandon_button)
	await _type(KEY_ENTER)
	_has_focus(_button(question, "Cancel"), "Enter asks, with Cancel in focus")
	for key: int in [KEY_RIGHT, KEY_DOWN, KEY_TAB, KEY_TAB, KEY_TAB, KEY_UP, KEY_LEFT]:
		await _type(key)
		_expect(_focus() != null and question.is_ancestor_of(_focus()), "the arrow keys and Tab stay in it (%s)" % _name(_focus()))
	await _type(KEY_ESCAPE)
	_expect(not question.visible and _in_state("PAUSED"), "Esc takes it back, and only that")
	_has_focus(menu.abandon_button, "with the focus on Abandon Run")
	await _click(menu.abandon_button)
	_expect(question.visible, "a click asks")
	await _click(menu.save_quit_button)
	_expect(question.visible and _in_state("PAUSED"), "the buttons behind the question cannot be clicked")
	await _click(_button(question, "Cancel"))
	_expect(not question.visible and _in_state("PAUSED"), "a click on Cancel takes it back")
	_has_focus(menu.abandon_button, "and the focus is there for whoever picks the gamepad up again")


# =============================================================================
# AFTER THE RUN
# =============================================================================

func _test_after_the_run() -> void:
	_has_focus((_main.get("resolution_screen") as Control).continue_button, "the result has Continue in focus")
	await _press(JOY_BUTTON_A, 0.8)
	_state_is("POST_GAME", "A on Continue")
	var summary: Control = _main.get("post_game_screen")
	_reach_all(summary, "summary")

	await _go_to(summary.replay_button)
	await _press(JOY_BUTTON_A)
	var map: Control = _main.get("topo_replay")
	_expect(map != null and map.visible, "the replay on the map opens")
	_reach_all(map, "replay on the map")
	await _go_to(map.timeline_track)
	await _press(JOY_BUTTON_DPAD_RIGHT)
	await _press(JOY_BUTTON_DPAD_RIGHT)
	_expect(is_equal_approx(map.playback_time, map.total_duration * 0.04), "the D-pad winds it on (%.4f of %.4f h)" % [map.playback_time, map.total_duration])
	await _press(JOY_BUTTON_B)
	_expect(not map.visible and _in_state("POST_GAME"), "B closes it")
	_has_focus(summary.replay_button, "and the focus is back on the summary")

	await _go_to(summary.watch_button)
	await _press(JOY_BUTTON_A)
	var replay: Control = _main.get("replay_screen")
	_expect(replay != null and replay.visible, "the replay on the mountain opens")
	if replay != null and replay.visible:
		var replays: Node = _locator.get_service("ReplayPlayer") as Node
		if replays.is_playing():
			await _go_to(replay.play_button)
			await _press(JOY_BUTTON_A)
		_reach_all(replay, "replay")
		await _go_to(replay.timeline)
		for i in 60:
			if is_equal_approx(replays.current_timestamp, replays.get_start()):
				break
			await _press(JOY_BUTTON_DPAD_LEFT)
		await _press(JOY_BUTTON_DPAD_RIGHT)
		var moved: float = replays.current_timestamp - replays.get_start()
		_expect(moved >= minf(2.0, replays.get_seek_end() - replays.get_start()) - 0.01, "a press on the timeline winds it by a stretch worth it (%.2f s)" % moved)
		await _press(JOY_BUTTON_B)
		_has_focus(summary.watch_button, "back from it, the focus is where it was")
	await _go_to(summary.return_button)
	await _press(JOY_BUTTON_A, 0.6)
	_state_is("MAIN_MENU", "A on Return")


## Save and Quit, and Continue
func _test_second_day() -> void:
	var menu: Control = _main.get("main_menu")
	await _press(JOY_BUTTON_A)
	await _go_to((_main.get("mountain_select_screen") as Control).find_child("ContinueButton", true, false))
	await _press(JOY_BUTTON_A)
	await _go_to((_main.get("loadout_config_screen") as Control).find_child("StartButton", true, false))
	await _press(JOY_BUTTON_A, 1.0)
	await _go_to(_main.get("planning_screen").confirm_button)
	await _press(JOY_BUTTON_A, 1.5)
	_state_is("DESCENT", "a second day is reached the same way")
	# (a run is only set aside once the climber stands on the snow, and while none
	# of it moves: on a dangerous day a slope may go by itself, for half a minute)
	_locator.get_service("AvalancheSystem").natural_scale = 0.0
	var until := Time.get_ticks_msec() + 90000
	while not (_main.get_suspend_block_reason() as String).is_empty() and Time.get_ticks_msec() < until:
		await process_frame
	_expect((_main.get_suspend_block_reason() as String).is_empty(), "and nothing is in the way of leaving it (%s)" % _main.get_suspend_block_reason())
	await _press(JOY_BUTTON_START)
	await _go_to((_main.get("pause_menu") as Control).save_quit_button)
	await _press(JOY_BUTTON_A, 0.6)
	_state_is("MAIN_MENU", "A on Save and Quit")
	_has_focus(menu.continue_button, "the main menu has Continue in focus")
	await _press(JOY_BUTTON_A, 0.0)
	await _press(JOY_BUTTON_A, 1.5)
	_state_is("DESCENT", "A on Continue")
	_expect(_focus() == null, "and on the mountain nothing has the focus (%s)" % _name(_focus()))


# =============================================================================
# THE GAMEPAD (AND THE KEYBOARD AND MOUSE)
# =============================================================================

## An event as the input system delivers one: what is down (the Input
## singleton) and the event itself. Without a window Godot 4.2 leaves the
## second half out and later versions do not, so it is pushed only when it did
## not arrive by itself.
func _send(event: InputEvent) -> void:
	_arrived = false
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	if not _arrived:
		root.push_input(event)


## Press a button and let it go, then wait a while (seconds)
func _press(button: int, then: float = 0.05) -> void:
	for down in [true, false]:
		_send_button(button, down)
		await _wait(0.05 if down else then)


func _send_button(button: int, down: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button as JoyButton
	event.pressed = down
	_send(event)


func _type(key: int) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = key as Key
		event.physical_keycode = key as Key
		event.pressed = down
		_send(event)
		await _wait(0.05)


func _click(on: Control) -> void:
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = on.get_global_rect().get_center()
		event.global_position = event.position
		event.pressed = down
		_send(event)
		await _wait(0.05)


## Push a stick over, hold it, and let it go
func _push_stick(axis: int, value: float, hold: float = 0.05) -> void:
	for at: float in [value * 0.6, value, 0.0]:
		var event := InputEventJoypadMotion.new()
		event.axis = axis as JoyAxis
		event.axis_value = at
		_send(event)
		await _wait(hold if at == value else 0.0)


## Take the focus to a control with the D-pad: the shortest way there, pressed
## out step by step
func _go_to(target: Control) -> void:
	var ways := _ways(_focus())
	var there: bool = target != null and ways.has(target)
	if there:
		var way: Array = ways[target]
		for side: int in way:
			await _press(D_PAD[side], 0.0)
	_expect(there and _focus() == target, "the D-pad goes to %s (now on %s)" % [_name(target), _name(_focus())])


## Every control the D-pad gets to from one, with the sides to press for it
func _ways(from: Control) -> Dictionary:
	var found := {}
	if from == null:
		return found
	found[from] = []
	var next: Array[Control] = [from]
	while not next.is_empty():
		var control: Control = next.pop_front()
		for side: int in D_PAD:
			# Left and right are a slider's and the tabs' own
			if side in [SIDE_LEFT, SIDE_RIGHT] and (control is Slider or control is TabBar or control.has_meta("ui_left")):
				continue
			var neighbour := control.find_valid_focus_neighbor(side as Side)
			if neighbour != null and not found.has(neighbour):
				found[neighbour] = (found[control] as Array) + [side]
				next.append(neighbour)
	return found


## Everything on a screen that can be used has a way to it from the focus, and
## nothing outside it has
func _reach_all(screen: Control, what: String) -> void:
	var ways := _ways(_focus())
	var missed: Array[String] = []
	var usable := _usable(screen)
	for control in usable:
		if not ways.has(control):
			missed.append(_name(control))
	_expect(not usable.is_empty() and missed.is_empty(), "%s: the D-pad reaches all %d controls (missed: %s)" % [what, usable.size(), ", ".join(missed)])
	var strays: Array[String] = []
	for control: Control in ways:
		if not screen.is_ancestor_of(control):
			strays.append(_name(control))
	_expect(strays.is_empty(), "%s: and nothing behind it (%s)" % [what, ", ".join(strays)])


func _usable(part: Node) -> Array[Control]:
	var out: Array[Control] = []
	for child in part.get_children(true):
		var control := child as Control
		if child is Window or (control != null and not control.visible):
			continue
		if control != null and control.focus_mode == Control.FOCUS_ALL and not (control is BaseButton and (control as BaseButton).disabled) \
				and not (control is Slider and not (control as Slider).editable) and not control is ScrollBar:
			out.append(control)
		out.append_array(_usable(child))
	return out


# =============================================================================
# HELPERS
# =============================================================================

func _focus() -> Control:
	return root.gui_get_focus_owner()


func _name(control: Control) -> String:
	if control == null:
		return "nothing"
	var text: Variant = control.get("text")
	return str(text) if text is String and not (text as String).is_empty() else ("%s %s" % [control.get_class(), control.name])


func _button(part: Control, text: String) -> Button:
	for button: Button in part.find_children("*", "Button", true, false):
		if button.text == text:
			return button
	return null


func _has_focus(control: Control, what: String) -> void:
	_expect(control != null and _focus() == control, "%s (%s)" % [what, _name(_focus())])


func _in_state(state: String) -> bool:
	return int(_state_manager.current_state) == int(_enums.GameState[state])


func _state_is(state: String, after: String) -> void:
	_expect(_in_state(state), "%s: %s (%s)" % [after, state, _enums.GameState.keys()[_state_manager.current_state]])


func _wait(seconds: float) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	await process_frame
	await process_frame
	while Time.get_ticks_msec() < until:
		await process_frame


func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_controller] ok: %s" % what)
	else:
		print("[test_controller] FAILED: %s" % what)
		_failures.append(what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	if FileAccess.file_exists(TEST_SUSPEND):
		DirAccess.remove_absolute(TEST_SUSPEND)
	if _failures.is_empty():
		print("[test_controller] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_controller] FAIL: %d problem(s): %s" % [_failures.size(), "; ".join(_failures)])
		quit(1)
