extends SceneTree
## How the game finds a picture this computer can keep up with (PictureQuality),
## and the settings for it.
##
## Plays computers that are not there: each has a graphics card, a processor and
## a screen, and answers every step of the ladder with the frames it would show.
## Time is the test's own, so minutes of play take no time and every run is the
## same. What a real browser does with a real card is not tested here.
##
## Run from the project root:
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_picture_quality.gd
## Exits 0 on PASS and 1 on FAIL (prints "[test_picture_quality] PASS" / "FAIL: ...").
##
## Implementation note: a "-s" script is compiled BEFORE the project autoloads
## are registered, so this file must not name GameStateManager, GameEnums,
## ServiceLocator or any project class_name at compile time (see
## tests/smoke_goal.gd).

const TEST_SETTINGS := "user://settings_test_picture_quality.json"

## What a step costs a graphics card, against the top one
const COST := [1.0, 0.86, 0.72, 0.58, 0.42, 0.33, 0.22]
## The same for a card that anti-aliasing costs dear
const COST_SMOOTHING := [1.0, 0.8, 0.75, 0.62, 0.3, 0.25, 0.18]


## A computer: what the top step costs its graphics card (seconds a frame), what
## the game's own work costs its processor, and how often its screen shows a picture
class Computer extends RefCounted:
	var card: float
	var processor: float
	var pace: float
	var costs: Array = COST
	## A browser: seconds the thread needs to hand a picture over, and whether it
	## also waits there until the card is done
	var handing: float = 0.0
	var is_held_up: bool = false
	## When the last picture was drawn and shown, and when the one before was shown
	var _done: float = 0.0
	var _shown: float = 0.0
	var _earlier: float = 0.0

	func _init(card_ms: float, processor_ms: float = 5.0, hertz: float = 60.0) -> void:
		card = card_ms / 1000.0
		processor = processor_ms / 1000.0
		pace = 1.0 / hertz

	## Seconds until the next frame begins. One picture may wait for the screen while
	## the next is drawn, and the screen takes them only at its own pace
	func next(step: int) -> float:
		_done = maxf(_done, _earlier) + maxf(card * costs[step], processor + handing)
		_earlier = _shown
		_shown = maxf(ceilf(_done / pace - 0.001) * pace, _shown + pace)
		return _shown - _earlier

	## Seconds the thread was busy in a frame that took so long
	func busy(wait: float) -> float:
		return wait * 0.95 if is_held_up else processor + handing


class Drawn extends Node:
	var levels: Array[int] = []

	func set_picture_detail(level: int) -> void:
		levels.append(level)


var _state_manager: Node = null
var _event_bus: Node = null
var _locator: Node = null
var _states: Dictionary = {}
var _settings: Node = null
var _quality: Node = null

var _now: int = 1_000_000
## The steps gone through since the descent began, and the time of the last change
var _path: Array[int] = []
var _changed_at: float = 0.0
var _played: float = 0.0
var _busy: float = 0.0

var _failures: Array[String] = []
var _checks: int = 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	_event_bus = root.get_node_or_null("/root/EventBus")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	var enums := root.get_node_or_null("/root/GameEnums")
	if _state_manager == null or _event_bus == null or _locator == null or enums == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	_states = enums.GameState
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_SETTINGS))
	_test_choices()
	_test_shaders()
	_test_unwatched()
	_test_computers()
	_test_pauses()
	_test_going_up()
	_test_file()
	await _test_cover()
	_leave()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_SETTINGS))
	_finish("")


# =============================================================================
# THE SETTING
# =============================================================================

func _test_choices() -> void:
	_new_visit(true)
	var steps: Array = _quality.STEPS
	var choices: Dictionary = _quality.Choice
	_expect(steps.size() == COST.size() and _settings.get_value("picture") == choices.AUTOMATIC, "a new player has the automatic picture")
	_expect(_drawn() == [2, 1.0, 2] and _quality.step == 0, "which begins with all of it (%s)" % str(_drawn()))
	var cheaper := true
	for i in range(1, steps.size()):
		var is_less := false
		for part in steps[i]:
			cheaper = cheaper and float(steps[i][part]) <= float(steps[i - 1][part])
			is_less = is_less or float(steps[i][part]) < float(steps[i - 1][part])
		cheaper = cheaper and is_less
	_expect(cheaper, "every step of the ladder asks for less than the one above it, in nothing for more")

	var thing := Drawn.new()
	thing.add_to_group(_quality.GROUP)
	root.add_child(thing)
	_settings.set_value("picture", choices.LOW)
	_expect(_drawn() == [0, 0.5, 0] and thing.levels == [0], "Low is the lowest step, and what is drawn hears of it")
	_settings.set_value("picture", choices.MEDIUM)
	_expect(_drawn()[2] == 1 and thing.levels == [0, 1], "Medium is in between")
	_settings.set_value("picture", choices.HIGH)
	_expect(_drawn() == [2, 1.0, 2] and thing.levels == [0, 1, 2], "High is all of it")

	_settings.set_value("picture", choices.MEDIUM)
	var medium := _drawn()
	_settings.set_value("picture", choices.OWN)
	_expect(_drawn() == medium, "an own picture begins as the one that is there")
	_settings.set_value("picture", choices.LOW)
	_settings.set_value("antialiasing", 1)
	_expect(_settings.get_value("picture") == choices.OWN and _drawn() == [1, 0.5, 0], "changing one part makes it the player's own and leaves the others")
	_settings.set_value("picture", choices.LOW)
	_settings.set_value("antialiasing", 1)
	_expect(_settings.get_value("picture") == choices.OWN and _drawn() == [1, 0.5, 0], "also when that part was the same the last time")
	_settings.set_value("picture", choices.HIGH)
	_expect(_drawn() == [2, 1.0, 2], "another choice puts the own one aside")
	_settings.reset()
	_expect(_settings.get_value("picture") == choices.AUTOMATIC and _drawn() == [2, 1.0, 2], "a reset goes back to the automatic picture")

	# Nothing changes by itself in a picture the player chose
	for choice in [choices.LOW, choices.MEDIUM, choices.HIGH, choices.OWN]:
		_settings.set_value("picture", choice)
		var chosen := _drawn()
		_descend(Computer.new(80.0), 20.0)
		_expect(_drawn() == chosen and _settings.picture_step == -1, "%s stays as it is on a slow computer" % choices.find_key(choice))
	thing.free()


## A step to a lower resolution takes no shaders of its own, and no light
func _test_shaders() -> void:
	_new_visit(true)
	var service: Node = (load("res://src/systems/environment/environment_service.gd") as GDScript).new()
	root.add_child(service)
	var environment: Environment = service.visuals.environment
	var ways := []
	for choice in [_quality.Choice.HIGH, _quality.Choice.LOW]:
		_settings.set_value("picture", choice)
		ways.append([environment.adjustment_enabled, environment.tonemap_mode, environment.tonemap_exposure])
	_expect(ways[0] == ways[1] and ways[0][0] == _quality.can_scale(), "the picture is finished in the same way at every resolution (%s)" % str(ways[0]))
	_settings.set_value("picture", _quality.Choice.AUTOMATIC)
	var ahead: Array = [_quality.samples_ahead()]
	_quality.step = 5
	_settings.picture_rest = 5
	ahead.append(_quality.samples_ahead())
	_settings.set_value("picture", _quality.Choice.HIGH)
	ahead.append(_quality.samples_ahead())
	_expect(ahead == [[2, 1, 0], [0], []], "every amount of anti-aliasing it may come to is known beforehand (%s)" % str(ahead))
	_expect(environment.adjustment_brightness == 1.0 and environment.adjustment_contrast == 1.0 and environment.adjustment_saturation == 1.0,
		"and the adjustment that sees to it changes nothing")
	_locator.unregister_service("EnvironmentService")
	service.free()


func _test_unwatched() -> void:
	_new_visit(true)
	_quality.watch_anyway = false
	_descend(Computer.new(200.0), 20.0)
	_expect(_path.is_empty() and _settings.picture_step == -1, "without a window nothing switches by itself")
	_settings.keep_picture(5, 0)
	_descend(Computer.new(5.0), 20.0)
	_expect(_drawn() == [2, 1.0, 2] and _settings.picture_step == 5, "and the picture does not depend on what was found on this computer")
	# With --fixed-fps every frame claims the same length
	_expect(not _quality._is_fixed(), "real frames are not taken for fixed ones")
	for i in 40:
		_now += 90_000
		_quality._on_frame_begins()
		_quality._process(1.0 / 60.0)
	_expect(_quality._is_fixed(), "frames that claim a sixtieth of a second and take five times that are fixed")


# =============================================================================
# COMPUTERS
# =============================================================================

func _test_computers() -> void:
	_new_visit(true)
	_descend(Computer.new(9.0), 60.0)
	_expect(_path.is_empty() and _settings.picture_step == 0, "a fast computer: all of it, and that is remembered")

	_new_visit(true)
	_descend(Computer.new(50.0), 60.0)
	_expect(_quality.step == 5 and _changed_at < 5.0 and _path.size() <= 3,
		"20 frames a second: down to where it keeps up, in %.1f s (%s)" % [_changed_at, str(_path)])
	_expect(_settings.picture_step == 5 and _quality.limit == _quality.Limit.GRAPHICS, "which is remembered")

	_new_visit(true)
	_descend(Computer.new(22.0), 60.0)
	_expect(_quality.step == 2 and _changed_at < 5.0, "45 frames a second: a little less is enough, in %.1f s (%s)" % [_changed_at, str(_path)])

	_new_visit(true)
	_descend(Computer.new(1000.0), 120.0, false)
	_expect(_quality.step == 6 and _path == [2, 4, 6], "one frame a second: to the lowest step, and it stays there (%s)" % str(_path))

	# Other programs want the same computer now and then
	_play(Computer.new(6000.0), 120.0)
	_expect(_path == [2, 4, 6], "and is still there when the computer has other things to do")
	for i in 10:
		_descend(Computer.new(1000.0), 200.0)
	_expect(_path.is_empty() and _settings.picture_step == 6, "nor is more tried in descents that were slow at the lowest step")
	_new_visit(true)
	var slow := Computer.new(200.0)
	_descend(slow, 1.0, false)
	while _quality.step < 6 and _played < 20.0:
		_play(slow, 0.1)
	_play(Computer.new(1200.0), 2.0)
	_play(slow, 60.0)
	_expect(_path == [2, 4, 6], "one busy moment on arrival does not make it think that it helps nothing (%s)" % str(_path))

	_new_visit(true)
	_descend(Computer.new(33.0, 31.0), 60.0)
	_expect(_path.is_empty() and _quality.limit == _quality.Limit.GAME, "a slow processor: the picture is left alone")
	_expect(str(_quality.explain()).contains("would not have helped"), "and the settings say why (%s)" % _quality.explain())
	_new_visit(true)
	_descend(Computer.new(60.0, 25.0), 60.0)
	_expect(_quality.step > 0 and _quality.step < 6 and _quality.limit == _quality.Limit.GAME,
		"slow in both: down only as far as it helps (%s)" % str(_path))
	_test_threads()

	# Screens
	_new_visit(true)
	_descend(Computer.new(9.0, 5.0, 144.0), 60.0)
	_expect(_path.is_empty(), "144 Hz: every second picture is enough")
	_new_visit(true)
	_descend(Computer.new(20.0, 5.0, 144.0), 60.0)
	_expect(_quality.step > 0 and _quality.step <= 3, "but fewer than 60 a second are not (%s)" % str(_path))
	_new_visit(true)
	_quality.screen_pace = 1.0 / 30.0
	_descend(Computer.new(20.0, 5.0, 30.0), 60.0)
	_expect(_path.is_empty(), "30 Hz: every picture the screen shows is enough")
	_new_visit(true)
	_descend(Computer.new(20.0, 5.0, 30.0), 60.0)
	_expect(_quality.step == 0 and _changed_at < 10.0 and _quality.limit == _quality.Limit.ELSEWHERE,
		"30 Hz and nobody said so: tried once, and all of it back in %.1f s (%s)" % [_changed_at, str(_path)])
	_descend(Computer.new(20.0, 5.0, 30.0), 60.0)
	_expect(_path.is_empty(), "and not tried again")


## In a browser one thread also hands the picture over, and may be held up at that
## by the graphics card
func _test_threads() -> void:
	_new_visit(true)
	var slow := Computer.new(5.0, 12.0)
	slow.handing = 0.012
	_descend(slow, 60.0)
	_expect(_path.is_empty() and _quality.limit == _quality.Limit.GAME, "a processor slow at handing the picture over: the picture is left alone")
	_descend(Computer.new(50.0), 60.0)
	_expect(_quality.step == 5, "but a place that is too much for the graphics card is still seen (%s)" % str(_path))

	_new_visit(true)
	var held_up := Computer.new(50.0)
	held_up.is_held_up = true
	_descend(held_up, 60.0)
	_expect(_quality.step == 5 and _changed_at < 5.0 and _quality.limit == _quality.Limit.GRAPHICS,
		"a thread that only waits for the graphics card: down to where that keeps up, in %.1f s (%s)" % [_changed_at, str(_path)])


# =============================================================================
# FRAMES THAT DO NOT COUNT
# =============================================================================

func _test_pauses() -> void:
	# Slow only for a moment
	_new_visit(true)
	var good := Computer.new(9.0)
	_descend(good, 10.0, false)
	for i in 5:
		_play(Computer.new(60.0), 1.0)
		_play(good, 5.0)
		_frame(1.5, 0.005)
		_play(good, 5.0)
	_expect(_path.is_empty(), "a slow second now and then, and one long wait, change nothing")
	_play(Computer.new(40.0), 8.0)
	_expect(_quality.step > 0, "a place that stays slow does (%s)" % str(_path))

	_new_visit(true)
	_frames_from_loading()
	_expect(_path.is_empty(), "nor do the first moments after loading")

	# Another tab in front, a pause, another screen of the game
	for what in ["away", "paused", "map"]:
		_new_visit(true)
		_descend(good, 5.0, false)
		match what:
			"away":
				_quality.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
			"paused":
				paused = true
			"map":
				_state_manager.current_state = _states["MAP_CHECK"]
		_play(Computer.new(1000.0), 30.0)
		_quality.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
		paused = false
		_state_manager.current_state = _states["DESCENT"]
		_frame(600.0, 0.005)
		_play(good, 5.0)
		_expect(_path.is_empty(), "frames do not count while the game is %s" % what)
	_state_manager.current_state = _states["PLANNING"]


func _frames_from_loading() -> void:
	_descend(Computer.new(9.0), 0.0, false)
	for i in 3:
		_frame(0.35, 0.01)
	_play(Computer.new(9.0), 5.0)


# =============================================================================
# GOING UP AGAIN
# =============================================================================

func _test_going_up() -> void:
	# Something else kept the computer busy on the first day
	_new_visit(true)
	_descend(Computer.new(50.0), 300.0)
	var low: int = _quality.step
	var days := 0
	var swings := 0
	var most := 0
	while _quality.step > 0 and days < 60:
		_descend(Computer.new(9.0), 600.0)
		days += 1
		most = maxi(most, _path.size())
		swings += 1 if _path.any(func(step: int) -> bool: return step > low) else 0
		low = _quality.step
	_expect(_quality.step == 0 and most <= 1 and swings == 0,
		"a computer that got faster: a step more at a time, one a descent at most, all of it after %d descents" % days)

	# One that is just fast enough for step 5, over many descents and visits
	_new_visit(true)
	_descend(Computer.new(48.0), 300.0)
	var found: int = _quality.step
	var tries := 0
	var late_changes := 0
	for day in 30:
		if day % 7 == 6:
			_new_visit()
		_descend(Computer.new(48.0), 600.0)
		tries += 1 if not _path.is_empty() else 0
		late_changes += 1 if _changed_at > 5.0 else 0
		if _quality.step != found:
			_expect(false, "it finds the same step every time (%d, not %d)" % [_quality.step, found])
			break
	_expect(tries > 0 and tries <= 6 and late_changes == 0,
		"one more is tried in %d of 30 descents, at the start, and taken back at once" % tries)

	# One for which a single step makes all the difference
	_new_visit(true)
	var steep := Computer.new(50.0)
	steep.costs = COST_SMOOTHING
	_descend(steep, 300.0)
	found = _quality.step
	tries = 0
	var least: int = found
	for day in 30:
		_descend(steep, 600.0)
		tries += 1 if not _path.is_empty() else 0
		least = maxi(least, _quality.step)
	_expect(found == 4 and least == found and tries <= 6, "nor does it land below the step that is known to do (%d, then %d at the lowest, %d tries)" % [found, least, tries])

	# A try that was cut short proves nothing, however often
	_new_visit(true)
	_descend(Computer.new(50.0), 300.0)
	found = _quality.step
	_settings.picture_rest = 0
	for day in 4:
		_new_visit()
		_descend(Computer.new(50.0), 0.5)
	_expect(_quality.step == found - 1, "four descents broken off at once are not four steps up (%d, then %d)" % [found, _quality.step])

	# Chosen on the way, with a computer that is too slow for High
	_new_visit(true)
	_settings.set_value("picture", _quality.Choice.HIGH)
	_descend(Computer.new(50.0), 20.0, false)
	var from := _played
	_settings.set_value("picture", _quality.Choice.AUTOMATIC)
	_play(Computer.new(50.0), 20.0)
	_expect(_quality.step == 5 and _changed_at - from < 5.0, "chosen in the middle of a descent it finds its step just as quickly (%.1f s)" % (_changed_at - from))

	# A descent that was over in a minute says nothing
	_new_visit(true)
	_descend(Computer.new(50.0), 300.0)
	var rest: int = _settings.picture_rest
	for day in 10:
		_descend(Computer.new(50.0), 60.0)
	_expect(rest > 0 and _settings.picture_rest == rest and _path.is_empty(), "short descents do not count")


# =============================================================================
# THE FILE
# =============================================================================

func _test_file() -> void:
	_new_visit(true)
	_write('{"antialiasing": 0, "render_scale": 0.7, "volume_master": 0.5}')
	_new_visit()
	_expect(_settings.get_value("picture") == _quality.Choice.AUTOMATIC and _drawn() == [2, 1.0, 2]
		and is_equal_approx(_settings.get_value("volume_master"), 0.5), "a settings file from before this setting: automatic")

	_descend(Computer.new(50.0), 60.0)
	var was: int = _quality.step
	_new_visit()
	_expect(was == 5 and _quality.step == 5 and _drawn() == [0, 0.65, 0], "the next visit begins with the step that was found")
	_descend(Computer.new(50.0), 60.0)
	_expect(_path.is_empty(), "and has nothing to look for")
	_settings.set_value("picture", _quality.Choice.HIGH)
	_settings.set_value("picture", _quality.Choice.AUTOMATIC)
	_expect(_quality.step == 5, "Automatic remembers what it found when the player comes back to it")
	_settings.reset()
	_expect(_quality.step == 0 and _settings.picture_step == -1, "a reset forgets it")

	for junk in ['"low"', '{"step": "x", "rest": []}', '{"step": 900, "rest": -4}', '{"step": -7}', '[3]']:
		_write('{"picture": 0, "picture_found": %s}' % junk)
		_new_visit()
		_expect(_quality.step >= 0 and _quality.step < COST.size() and _settings.picture_rest >= 0 and _settings.picture_rest <= 5,
			"nonsense in the file does no harm (%s: step %d)" % [junk, _quality.step])


func _write(text: String) -> void:
	var file := FileAccess.open(TEST_SETTINGS, FileAccess.WRITE)
	file.store_string(text)
	file.close()


# =============================================================================
# THE COVERED START
# =============================================================================

func _test_cover() -> void:
	# Main waits for found() before it uncovers the start of a descent
	for one in [["a fast", 9.0, 0.5, 1.2], ["a slow", 30.0, 1.0, 3.2], ["a hopeless", 1000.0, 1.0, 5.0]]:
		_new_visit(true)
		var computer := Computer.new(one[1])
		_descend(computer, 0.0, false)
		var uncovered := [false]
		var wait := func() -> void:
			await _quality.found()
			uncovered[0] = true
		wait.call()
		while not uncovered[0] and _played < 20.0:
			_play(computer, 0.05)
			await process_frame
		_expect(_played > float(one[2]) and _played < float(one[3]), "%s computer uncovers the start after %.1f s" % [one[0], _played])
	# The next one starts with what is known
	_new_visit(true)
	_descend(Computer.new(9.0), 60.0)
	_descend(Computer.new(9.0), 0.0, false)
	var at_once := [false]
	var ask := func() -> void:
		await _quality.found()
		at_once[0] = true
	ask.call()
	_expect(at_once[0], "a step that is known needs no waiting")
	_state_manager.current_state = _states["PLANNING"]


# =============================================================================
# HELPERS
# =============================================================================

## The game is started (afresh: by somebody who never played it)
func _new_visit(afresh: bool = false) -> void:
	_leave()
	if afresh:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_SETTINGS))
	_settings = (load("res://src/systems/settings/game_settings.gd") as GDScript).new()
	_settings.settings_path = TEST_SETTINGS
	root.add_child(_settings)
	_quality = (load("res://src/systems/settings/picture_quality.gd") as GDScript).new()
	_quality.watch_anyway = true
	_quality.clock = func() -> int: return _now
	_quality.whole_work = func() -> float: return _busy
	root.add_child(_quality)


func _leave() -> void:
	for service in ["PictureQuality", "GameSettings"]:
		_locator.unregister_service(service)
	for node in [_quality, _settings]:
		if node != null:
			node.free()
	_quality = null
	_settings = null


## Play a descent for some seconds, and end it
func _descend(computer: Computer, seconds: float, to_the_end: bool = true) -> void:
	_state_manager.current_state = _states["DESCENT"]
	_path.clear()
	_played = 0.0
	_changed_at = 0.0
	var before: int = _quality.step
	_quality.begin()
	if _quality.step != before:
		_path.append(_quality.step)
	_play(computer, seconds)
	if to_the_end:
		_state_manager.current_state = _states["RESOLUTION"]
		_event_bus.game_state_changed.emit(_states["DESCENT"], _states["RESOLUTION"])


func _play(computer: Computer, seconds: float) -> void:
	var until := _played + seconds
	while _played < until:
		var wait := computer.next(_quality.step)
		_frame(wait, computer.processor, computer.busy(wait))


## One frame, with the wait after it
func _frame(wait: float, work: float, busy: float = 0.0) -> void:
	var before: int = _quality.step
	_quality._on_frame_begins()
	_busy = busy
	if _quality.step != before:
		_path.append(_quality.step)
		_changed_at = _played
	_now += int(work * 1000000.0)
	_quality._on_work_done()
	_now += int((wait - work) * 1000000.0)
	_played += wait


## What the viewport and the things in the group are told
func _drawn() -> Array:
	return [int(root.msaa_3d), snappedf(root.scaling_3d_scale, 0.01), int(_quality.in_force()["picture_detail"])]


func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_picture_quality] ok: %s" % what)
	else:
		_failures.append(what)
		print("[test_picture_quality] FAILED: %s" % what)


func _finish(fatal: String) -> void:
	if not fatal.is_empty():
		_failures.append(fatal)
	if _failures.is_empty():
		print("[test_picture_quality] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_picture_quality] FAIL: %d problem(s): %s" % [_failures.size(), "; ".join(_failures)])
		quit(1)
