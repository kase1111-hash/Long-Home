class_name PictureQuality
extends Node
## How much the game may ask of the graphics card.
##
## Whatever can be drawn at several costs joins GROUP and has a method
## set_picture_detail(level: int), which is called when the level changes. What is
## built later reads PictureQuality.detail when it is made.
##
## The player chooses under Settings > Display (the setting "picture"): Low,
## Medium, High, their own mixture, or Automatic, which finds a step of the
## ladder STEPS that this computer can keep up with.
##
## How Automatic finds it: in a descent it looks at the waits between frames, a
## good half second at a time. Too many late ones, and it goes a step down, two if
## it is bad. Then it looks again. It does not go up while the descent lasts: that
## frames come on time does not say how much time was left over, so going up is a
## guess, and a wrong guess is one more stutter. The guess is made at the start of
## a descent, one step at a time, after several descents that ran well. Therefore
## the picture cannot swing back and forth.
##
## It leaves the picture alone when drawing less would not help: when the game's
## own work takes up most of the frame. And it puts the picture back when it has
## come down to the lowest step for nothing, because the screen or the browser
## shows no more frames than that; then it does not try again until the next visit.
##
## Kept in the settings file (GameSettings.keep_picture), so the next descent and
## the next visit begin with the step that was found.
##
## Nothing is watched without a window, with --fixed-fps, or when
## GameSettings.persist is off: tests, tools and screenshots get the top step and
## stay on it. A test that wants to see it work sets watch_anyway and hands in a
## clock (tests/test_picture_quality.gd). Registered as the "PictureQuality" service.

## The picture is drawn as chosen from now on
signal applied()

# =============================================================================
# THE LADDER
# =============================================================================

## LOW is for a graphics card that shares the processor's memory, HIGH is all of it
enum Detail { LOW, MEDIUM, HIGH }

## The setting "picture"
enum Choice { AUTOMATIC, LOW, MEDIUM, HIGH, OWN }

## What is known to hold the frames up
enum Limit { NOTHING, GRAPHICS, GAME, ELSEWHERE }

## Nodes with a set_picture_detail(level) of their own
const GROUP := &"picture_detail"

## From all of it to very little. First goes what costs much and shows least. The
## parts are settings of the same names (GameSettings.PICTURE_PARTS)
const STEPS: Array[Dictionary] = [
	{"antialiasing": Viewport.MSAA_4X, "render_scale": 1.0, "picture_detail": Detail.HIGH},
	{"antialiasing": Viewport.MSAA_2X, "render_scale": 1.0, "picture_detail": Detail.HIGH},
	{"antialiasing": Viewport.MSAA_2X, "render_scale": 1.0, "picture_detail": Detail.MEDIUM},
	{"antialiasing": Viewport.MSAA_2X, "render_scale": 0.85, "picture_detail": Detail.MEDIUM},
	{"antialiasing": Viewport.MSAA_DISABLED, "render_scale": 0.75, "picture_detail": Detail.MEDIUM},
	{"antialiasing": Viewport.MSAA_DISABLED, "render_scale": 0.65, "picture_detail": Detail.LOW},
	{"antialiasing": Viewport.MSAA_DISABLED, "render_scale": 0.5, "picture_detail": Detail.LOW},
]
## Where on it High, Medium and Low are
const STEP_OF := {Choice.HIGH: 0, Choice.MEDIUM: 3, Choice.LOW: 6}

## The Compatibility renderer draws a full picture straight onto the screen and a
## smaller one by way of a copy, and needs other shaders for that. A browser makes
## them when they are first used, which takes seconds: the first step to a lower
## resolution would stop the game in the middle of play. Therefore every step goes
## by way of the copy (_share_shaders).
##
## On that way the brightness is bent once, in the finished picture, and not in the
## light of the sky and of the sun, each for itself, before they are added. With
## the filmic curve of EnvironmentVisuals sunlit snow would come out a fifth darker,
## and grey. Drawn straight, at this exposure, the mountain looks as it does without
## the copy (compared at noon, in a storm and at dusk: about 5 of 255 apart)
const EXPOSURE := 0.78

# =============================================================================
# WATCHING
# =============================================================================

## Nobody needs more frames a second than this; a slower screen gets all it shows
const AIM := 1.0 / 60.0
## No screen is slower than this, whatever was measured
const SLOWEST_SCREEN := 1.0 / 24.0

## Seconds and frames that do not count: the first ones of a descent, after a
## pause, and after a change of step, which are slow for reasons of their own
const SKIP_TIME := 0.4
const SKIP_FRAMES := 2
## Seconds and frames in one look
const LOOK_TIME := 0.6
const LOOK_FRAMES := 4
## The longest of so many waits do not count (at least one): a single long wait
## is not the picture's doing
const ODD_ONES := 20

## The usual wait may be this many times the aim before frames count as late
const LATE := 1.08
## Every other frame waiting this many times the aim is bad
const BAD := 1.6
## How much looks have to say before it goes down: a late look says one thing, a
## good one takes one back, and so does one that was the processor's doing. While
## it is still finding its step a bad one says two
const SURE_WHILE_FINDING := 2
const SURE := 5
## Good looks after which the step is found
const FOUND_AFTER := 3

## The game's own work takes this much of the frame: drawing less does not help
const OWN_WORK := 0.7
## In a browser one thread also hands the picture over, about as long again as the
## scripts and the physics take. If all of it (whole_work) fills that much of the
## frame, and those two alone this much, it is the processor. If they take less,
## the thread was held up while handing over, and that is the graphics card's doing
const OWN_SCRIPTS := 0.35
## The lowest step is no help if frames still take this much of what they did, in
## each of so many looks. One look that shows it helped settles it for good: the
## computer may have other things to do now and then, and a picture that goes back
## to all of it on a slow graphics card is the worst there is
const NO_HELP := 0.9
const NO_HELP_LOOKS := 3

## Descents without a late look before the next step up is tried
const REST := 5
## The same where the step above was passed over and never looked at, and after one
## step more, which has to run well for a whole descent before the next is tried
const REST_PASSED_OVER := 1
## A descent watched for less than this (seconds) says nothing
const LONG_ENOUGH := 120.0
## The start of a descent stays covered this long at most while a step is found
const COVER_TIME := 3.0

## The level in force (Detail)
static var detail: int = Detail.HIGH

var settings: GameSettings = null

## Where on the ladder Automatic is
var step: int = 0
## Seconds from one picture of this screen to the next; 0 when it is not known
var screen_pace: float = 0.0
## What holds frames up in this descent (Limit)
var limit: int = Limit.NOTHING
## Said with the last change of step, for the test report
var reason: String = ""
## A test has its own time (microseconds), and wants its frames watched without
## a window
var clock: Callable = Time.get_ticks_usec
var watch_anyway: bool = false
## Seconds the last frame kept the page's one thread busy, with handing the picture
## over and not only with the game's own work (BrowserHost sets this)
var whole_work: Callable = Callable()

## A descent is on, and it is still finding its step
var _on: bool = false
var _finding: bool = false
## This descent is on one step more than what is known to do
var _trying: bool = false
## Drawing less was tried down to the lowest step and did not help
var _given_up: bool = false

var _waits: PackedFloat64Array = []
var _works: PackedFloat64Array = []
var _wholes: PackedFloat64Array = []
var _span: float = 0.0
var _skip_time: float = 0.0
var _skip_frames: int = 0
var _doubt: int = 0
var _good_looks: int = 0
var _busy_looks: int = 0

## The step it was on before it began to go down, and how long a frame took there
var _came_from: int = -1
var _wait_there: float = 0.0
var _no_help: int = 0
## It was too slow at some time in this descent; seconds watched in it
var _was_late: bool = false
var _watched: float = 0.0

## The clock: when this frame began, and whether its work is still going on
var _frame_began: int = 0
var _frame_open: bool = false
var _work: float = 0.0
var _in_front: bool = true
## With --fixed-fps every frame claims the same length, whatever it took. (The
## command line does not tell: Godot keeps that option to itself)
var _same_delta: float = -1.0
var _same_claimed: float = 0.0
var _same_took: float = 0.0
var _same_since: int = 0

# =============================================================================
# LIFECYCLE
# =============================================================================

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Last of all nodes, when the game's own work is done
	process_priority = 1 << 20
	ServiceLocator.register_service("PictureQuality", self)
	settings = ServiceLocator.get_service("GameSettings") as GameSettings
	EventBus.game_state_changed.connect(_on_game_state_changed)
	get_tree().physics_frame.connect(_on_frame_begins)
	get_tree().process_frame.connect(_on_frame_begins)
	RenderingServer.frame_pre_draw.connect(_on_work_done)
	ServiceLocator.service_registered.connect(_share_shaders)
	if settings != null:
		step = maxi(settings.picture_step, 0)
	apply()


func _exit_tree() -> void:
	RenderingServer.frame_pre_draw.disconnect(_on_work_done)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_in_front = false
		NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_WM_WINDOW_FOCUS_IN:
			_in_front = true


## Put the picture that is chosen into force
func apply() -> void:
	if settings == null:
		return
	var picture := in_force()
	var view := get_tree().root
	view.msaa_3d = int(picture["antialiasing"]) as Viewport.MSAA
	view.scaling_3d_scale = float(picture["render_scale"])
	if detail != int(picture["picture_detail"]):
		detail = int(picture["picture_detail"])
		get_tree().call_group(GROUP, "set_picture_detail", detail)
	# Nothing is known about this computer yet
	_finding = _finding or (_on and _is_automatic() and settings.picture_step < 0)
	_look_afresh()
	applied.emit()


## No step of the ladder needs a shader the others do not (EXPOSURE)
func _share_shaders(service_name: String) -> void:
	if service_name != "EnvironmentService" or not can_scale() \
			or EnvironmentVisuals.detect_rendering_method() != "gl_compatibility":
		return
	var environment := (ServiceLocator.get_service(service_name) as EnvironmentService).visuals.environment
	# An adjustment that changes nothing, but is made in the copy
	environment.adjustment_enabled = true
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.tonemap_exposure = EXPOSURE


## The amounts of anti-aliasing (Viewport.MSAA) the next descent may come to by itself
func samples_ahead() -> Array[int]:
	var all: Array[int] = []
	if settings == null or not _is_automatic() or not is_watching():
		return all
	var from := step - 1 if step > 0 and settings.picture_rest <= 0 else step
	for i in range(from, STEPS.size()):
		var samples: int = STEPS[i]["antialiasing"]
		if samples not in all:
			all.append(samples)
	return all


## The parts of the picture as it is drawn now
func in_force() -> Dictionary:
	var choice := int(settings.get_value("picture"))
	if choice == Choice.OWN:
		var own := {}
		for part in GameSettings.PICTURE_PARTS:
			own[part] = settings.get_value(part)
		return own
	return STEPS[int(STEP_OF.get(choice, step))]


## What was found is forgotten (GameSettings.reset): the next descent begins at
## the top and looks again
func forget() -> void:
	step = 0
	limit = Limit.NOTHING
	reason = ""
	_given_up = false
	apply()


## Whether this renderer can draw the mountain at a lower resolution. (The
## Compatibility renderer of Godot 4.2 ignores the setting; that of the newer
## Godot the browser build is made with does not)
static func can_scale() -> bool:
	return EnvironmentVisuals.detect_rendering_method() != "gl_compatibility" \
		or int(Engine.get_version_info()["hex"]) >= 0x040300


# =============================================================================
# A DESCENT
# =============================================================================

## A descent is ready to be played: watch it from here on
func begin() -> void:
	_on = true
	_finding = false
	_trying = false
	_was_late = false
	_watched = 0.0
	_came_from = -1
	_busy_looks = 0
	if not _given_up:
		limit = Limit.NOTHING
	_read_screen()
	if settings == null or not _is_automatic():
		_look_afresh()
	elif settings.picture_step < 0 or not is_watching():
		# (Not watched, it is for no player's eyes, and the same on every computer)
		step = 0
		apply()
	elif settings.picture_step > 0 and settings.picture_rest <= 0 and not _given_up:
		_finding = true
		_trying = true
		_take_step(settings.picture_step - 1, REST_PASSED_OVER, "one step more is tried, because the last descents ran well")
	else:
		step = settings.picture_step
		apply()


## Go to a step and remember it
func _take_step(to: int, rest: int, why: String = "") -> void:
	step = to
	reason = why
	settings.keep_picture(step, rest)
	apply()
	if not why.is_empty():
		print("[PictureQuality] %s" % describe())


## Wait until the picture is right, or until the player has waited long enough.
## (Main keeps the start of a descent covered meanwhile)
func found() -> void:
	var until := int(clock.call()) + int(COVER_TIME * 1000000.0)
	while _on and _finding and _good_looks == 0 and is_watching() and int(clock.call()) < until:
		await get_tree().process_frame


func _end() -> void:
	_on = false
	if settings != null and _is_automatic() and is_watching() and not _was_late \
			and _watched >= LONG_ENOUGH and settings.picture_rest > 0:
		settings.keep_picture(step, settings.picture_rest - 1)


func _on_game_state_changed(_old_state: GameEnums.GameState, new_state: GameEnums.GameState) -> void:
	if _on and new_state != GameEnums.GameState.DESCENT and new_state != GameEnums.GameState.PAUSED \
			and new_state != GameEnums.GameState.MAP_CHECK:
		_end()


## Whether frames may change the picture at all
func is_watching() -> bool:
	return watch_anyway or (settings != null and settings.persist
		and DisplayServer.get_name() != "headless" and not _is_fixed())


func _is_automatic() -> bool:
	return int(settings.get_value("picture")) == Choice.AUTOMATIC


## Whether the frame that is going on belongs to a descent the player is looking at
func _counts() -> bool:
	return _on and _in_front and not get_tree().paused \
		and GameStateManager.current_state == GameEnums.GameState.DESCENT


# =============================================================================
# THE CLOCK
# =============================================================================

## A frame begins with its physics ticks, if it has any. From one such moment to
## the next is how long a frame takes
func _on_frame_begins() -> void:
	if _frame_open:
		return
	_frame_open = true
	var now: int = clock.call()
	var wait := (now - _frame_began) / 1000000.0
	_frame_began = now
	_same_took += wait
	if _counts():
		count_frame(wait, _work, maxf(_work, float(whole_work.call())) if whole_work.is_valid() else _work)
	else:
		_look_afresh()


func _process(delta: float) -> void:
	_on_work_done()
	if delta != _same_delta:
		_same_delta = delta
		_same_since = 0
		_same_claimed = 0.0
		_same_took = 0.0
	_same_since += 1
	_same_claimed += delta


## The scripts and the physics are through, and drawing begins. Performance's
## TIME_PROCESS will not do here: it takes in the drawing, and with it the wait
## for the graphics card, and is the worst frame of a whole second
func _on_work_done() -> void:
	_work = (int(clock.call()) - _frame_began) / 1000000.0
	_frame_open = false


func _is_fixed() -> bool:
	return _same_since > 30 and absf(_same_took - _same_claimed) > 0.1 * _same_took


func _read_screen() -> void:
	if DisplayServer.get_name() == "headless" or OS.has_feature("web"):
		return
	var rate := DisplayServer.screen_get_refresh_rate(DisplayServer.window_get_current_screen())
	screen_pace = 1.0 / rate if is_finite(rate) and rate > 0.0 else 0.0


## How long a frame should take
func aim() -> float:
	return clampf(screen_pace, AIM, SLOWEST_SCREEN)


# =============================================================================
# LOOKING
# =============================================================================

## One frame of a descent: the seconds since the one before, how many of them the
## game's own work took, and the same with handing the picture over
func count_frame(wait: float, work: float, whole: float) -> void:
	if settings == null or not is_watching() or not _is_automatic():
		return
	_watched += minf(wait, 1.0)
	if _skip_frames > 0 or _skip_time > 0.0:
		_skip_frames -= 1
		_skip_time -= wait
		return
	_waits.append(wait)
	_works.append(work)
	_wholes.append(whole)
	_span += wait
	if _waits.size() < LOOK_FRAMES or _span < LOOK_TIME:
		return
	_look()
	_waits.clear()
	_works.clear()
	_wholes.clear()
	_span = 0.0


func _look_afresh() -> void:
	_waits.clear()
	_works.clear()
	_wholes.clear()
	_span = 0.0
	_skip_time = SKIP_TIME
	_skip_frames = SKIP_FRAMES
	_doubt = 0
	_good_looks = 0


func _look() -> void:
	_waits.sort()
	_works.sort()
	_wholes.sort()
	var wait := _usual(_waits)
	var work := _usual(_works)
	var whole := _usual(_wholes)
	if wait <= aim() * LATE:
		_doubt = maxi(_doubt - 1, 0)
		_busy_looks = maxi(_busy_looks - 1, 0)
		_good_looks += 1
		if _good_looks >= FOUND_AFTER:
			_settle()
		return
	_good_looks = 0
	if _given_up:
		return
	if work >= wait * OWN_WORK or (whole >= wait * OWN_WORK and work >= wait * OWN_SCRIPTS):
		_doubt = maxi(_doubt - 1, 0)
		_busy_looks += 1
		if _busy_looks >= SURE:
			limit = Limit.GAME
			_settle()
		return
	limit = Limit.GRAPHICS
	if step == STEPS.size() - 1:
		_judge_lowest(wait, whole)
		return
	var is_bad := _waits[(_waits.size() - 1) / 2] >= aim() * BAD
	_doubt += 2 if _finding and is_bad else 1
	if _doubt >= (SURE_WHILE_FINDING if _finding else SURE):
		# (After a try, back to the step that is known to do, however bad this one is)
		_go_down(2 if is_bad and not _trying else 1, wait, whole)


## This is the step, until a place comes that is slower to draw
func _settle() -> void:
	_finding = false
	_came_from = -1
	if settings.picture_step < 0:
		settings.keep_picture(step, 0)


## The mean without the longest few
static func _usual(sorted: PackedFloat64Array) -> float:
	var count := sorted.size() - maxi(1, sorted.size() / ODD_ONES)
	var sum := 0.0
	for i in count:
		sum += sorted[i]
	return sum / count


func _go_down(by: int, wait: float, work: float) -> void:
	var to := mini(step + by, STEPS.size() - 1)
	var rest := REST if to == step + 1 else REST_PASSED_OVER
	_finding = true
	_trying = false
	_was_late = true
	_no_help = 0
	if _came_from < 0:
		_came_from = step
		_wait_there = wait
	_take_step(to, rest, _took(wait, work))


## Frames are late at the lowest step. There is nothing below it, so the question
## is only whether it was any use to come here
func _judge_lowest(wait: float, work: float) -> void:
	_was_late = true
	if _came_from < 0:
		return
	if wait < _wait_there * NO_HELP:
		_settle()
		return
	_no_help += 1
	if _no_help < NO_HELP_LOOKS:
		return
	_given_up = true
	limit = Limit.ELSEWHERE
	var back := _came_from
	_settle()
	_take_step(back, settings.picture_rest, "drawing less did not help: " + _took(wait, work))


func _took(wait: float, work: float) -> String:
	return "a frame took %.0f ms, the game's own work %.0f of them" % [wait * 1000.0, work * 1000.0]


# =============================================================================
# IN WORDS
# =============================================================================

## For the test report: the setting, the step, what it comes to and why
func describe() -> String:
	if settings == null:
		return ""
	var choice := int(settings.get_value("picture"))
	var text: String = (Choice.find_key(choice) as String).capitalize()
	if choice == Choice.AUTOMATIC:
		text += ", step %d of %d" % [step + 1, STEPS.size()]
	var picture := in_force()
	text += ": anti-aliasing %s, 3D at %d%%, detail %s" % [["off", "2x", "4x", "8x"][int(picture["antialiasing"])],
		roundi(float(picture["render_scale"]) * 100.0), (Detail.find_key(int(picture["picture_detail"])) as String).to_lower()]
	if choice == Choice.AUTOMATIC and not reason.is_empty():
		text += " (%s)" % reason
	return text


## For the player: what Automatic has chosen
func explain() -> String:
	if settings == null or settings.picture_step < 0:
		return "Automatic tries out what this computer can show smoothly, in the first seconds of a descent."
	var text := "Chosen for this computer: "
	if step <= STEP_OF[Choice.HIGH]:
		text += "High. Everything is drawn."
	elif step < STEP_OF[Choice.MEDIUM]:
		text += "between High and Medium."
	elif step == STEP_OF[Choice.MEDIUM]:
		text += "Medium."
	elif step < STEP_OF[Choice.LOW]:
		text += "between Medium and Low."
	else:
		text += "Low."
	if limit == Limit.GAME or limit == Limit.ELSEWHERE:
		text += " Not every frame came in time, but drawing less would not have helped."
	return text
