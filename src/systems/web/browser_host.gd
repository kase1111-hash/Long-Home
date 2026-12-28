class_name BrowserHost
extends CanvasLayer
## What a browser asks of the game that a window on the desktop does not.
## Main adds it in web builds only (tools/web/build.py makes those).
##
##   - The mouse is the browser's to give: it hands it over after a click or
##     a key, and takes it back on Esc without telling the game that Esc was
##     pressed. A click takes it, a line on screen says so, and losing it
##     pauses. So does a click beside the game. In full screen the browser
##     uses the same Esc to leave it, so P pauses as well.
##   - A tab can be closed without a word. A paused descent is also kept by the
##     page, and offered by Continue if the page is opened again.
##   - It lends no fonts, so the symbols Godot's own font lacks come along.
##   - A page shows nothing new while the game is busy, and the sound stops, so
##     a long wait is announced before it begins, and the work done in slices.
##
## The page around the game (tools/web/page) offers window.longHome for this.
## Without it (another page) the game still plays; only the parts that need
## the page are missing.

# =============================================================================
# CONSTANTS
# =============================================================================

## Seconds without the mouse before the line about it comes up: the browser
## takes a moment to hand it over
const PROMPT_DELAY := 0.5
## Some browsers send the Esc that gave the mouse back after all. It has
## already paused the game, and must not start it again (milliseconds)
const ESCAPE_ECHO := 300
## Seconds between two notes to the page on where the climber is
const STATUS_INTERVAL := 2.0
## Seconds the sound takes to fade out before a wait, and in again after it
const FADE_OUT := 0.25
const FADE_IN := 0.6

## Things with a material of their own that are hidden at first join this group,
## to be drawn once by rehearse(). So does what makes such things later on: it
## hands over one of each with get_drawn_later() -> Array[GeometryInstance3D]
const DRAW_AHEAD := &"draw_ahead"

## What is new to see is brought in with one look in a picture. Where that is only
## new in lamplight or to another anti-aliasing, twice as many follow in the next
## picture for as long as one is there in this time (milliseconds), or does not
## take half as long again as one with nothing in it
const QUICK_PICTURE := 200

## Arrows, ticks and circles that Godot's own font does not have
const SYMBOLS_FONT := "res://assets/fonts/symbols.ttf"

const PROMPT_TEXT := "Click to look around with the mouse"
const PANEL_COLOR := Color(0.08, 0.09, 0.12, 0.75)
const TEXT_COLOR := Color(0.92, 0.94, 0.97)

# =============================================================================
# STATE
# =============================================================================

## The run as closing the window would keep it on the desktop, or {} when
## there is none that can be kept (Main._run_to_keep)
var run_to_keep: Callable = Callable()

## Long pieces of work that are due while a descent is set up are only begun then,
## and Main goes on with them a slice at a time (HorizonRange, AvalancheSystem)
static var in_slices: bool = false

## window.longHome (a JavaScriptObject; tests put their own in its place)
var _page: Object = null
## Held here because the page only borrows them
var _on_hidden: JavaScriptObject = null
var _on_shown: JavaScriptObject = null

var _had_mouse: bool = false
var _without_mouse: float = 0.0
var _escape_until: int = 0
var _status_in: float = 0.0
## The player is somewhere else on the page, or in another window
var _away: bool = false
## The page has a copy of the run
var _run_kept: bool = false
## What the page was last told: whether frames belong to a descent being played
var _told_playing: bool = false
## The looks of what was drawn ahead: Godot drops a program again when the last
## material that needs it goes, and an avalanche brings its own
var _kept_looks: Array[Material] = []
## Amounts of anti-aliasing drawn in so far (rehearse)
var _drawn_ahead: Array[int] = []
## The looks that have been drawn, without a lamp and with one, for each amount of
## anti-aliasing (_bring_in)
var _drawn_looks: Dictionary = {}

var _prompt: PanelContainer = null
## A plain ground behind the note, over the world that is being put together
var _cover: ColorRect = null
var _note: PanelContainer = null
var _note_label: Label = null

## How loud the game was before the sound was faded for a wait
var _level_db: float = 0.0
var _fade: Tween = null
## How many physics steps the game may take in a frame while it is played
var _steps_at_once: int = 8

# =============================================================================
# LIFECYCLE
# =============================================================================

func _ready() -> void:
	name = "BrowserHost"
	in_slices = true
	layer = 50
	process_mode = Node.PROCESS_MODE_ALWAYS

	# Before any screen is built: main adds this ahead of the main menu
	var symbols: Array[Font] = [load(SYMBOLS_FONT) as Font]
	(ThemeDB.fallback_font as FontFile).fallbacks = symbols

	_cover = ColorRect.new()
	_cover.visible = false
	_cover.color = RenderingServer.get_default_clear_color()
	_cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cover.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_cover)
	_prompt = _make_panel(PROMPT_TEXT, 24)
	_note = _make_panel("", 30)
	_note_label = _note.get_child(0) as Label
	_note_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	EventBus.game_state_changed.connect(_on_game_state_changed)
	EventBus.run_ended.connect(_on_run_ended)

	if _page == null:
		_page = JavaScriptBridge.get_interface("longHome")
	if _page == null:
		return
	_take_kept_run()
	_on_hidden = JavaScriptBridge.create_callback(_on_page_hidden)
	_on_shown = JavaScriptBridge.create_callback(_on_page_shown)
	_page.listen(_on_hidden, _on_shown)
	# The page has seen how often this screen shows a new picture (milliseconds,
	# or nothing if it could not tell)
	var quality := ServiceLocator.get_service("PictureQuality") as PictureQuality
	if quality == null:
		return
	var pace: Variant = _page.get("pace")
	if pace is float or pace is int:
		quality.screen_pace = float(pace) / 1000.0
	quality.whole_work = func() -> float:
		var work: Variant = _page.get("work")
		return float(work) / 1000.0 if work is float or work is int else 0.0
	quality.applied.connect(_tell_picture)
	_tell_picture()


func _process(delta: float) -> void:
	_watch_mouse(delta)
	_tell_playing()
	_status_in -= delta
	if _status_in <= 0.0:
		_status_in = STATUS_INTERVAL
		_tell_status()


## The browser build tells the window that the game lost the keyboard, but not
## the application, and held keys are let go only for the latter: without this
## a climber who was walking walks on when the player comes back
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_away = true
		get_tree().notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
		_pause()
	elif what == NOTIFICATION_WM_WINDOW_FOCUS_IN:
		_away = false
		get_tree().notification(NOTIFICATION_APPLICATION_FOCUS_IN)


## Pause a descent that is under way (one still being set up is paused when it
## is ready: its screens would come up over the pause menu)
func _pause() -> void:
	if GameStateManager.current_state == GameEnums.GameState.DESCENT and not is_waiting():
		GameStateManager.toggle_pause()


# =============================================================================
# THE MOUSE
# =============================================================================

func _input(event: InputEvent) -> void:
	if is_waiting():
		if event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel") \
				or event.is_action_pressed("open_map"):
			get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and (event as InputEventKey).physical_keycode == KEY_ESCAPE:
		if Time.get_ticks_msec() < _escape_until:
			get_viewport().set_input_as_handled()
		return
	if GameStateManager.current_state != GameEnums.GameState.DESCENT:
		return
	if event is InputEventKey and (event as InputEventKey).physical_keycode == KEY_P \
			and event.is_pressed() and not event.is_echo() and not _is_bound(event):
		get_viewport().set_input_as_handled()
		_pause()
		return
	if _has_mouse():
		return
	var asks := false
	if event is InputEventMouseButton:
		asks = (event as InputEventMouseButton).pressed
	elif event is InputEventKey:
		asks = (event as InputEventKey).pressed and not (event as InputEventKey).echo
	if asks:
		# Refused now and then (too soon after Esc, say): the next one asks again
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


## The player has given this key something to do
func _is_bound(event: InputEvent) -> bool:
	return InputMap.get_actions().any(func(action: StringName) -> bool: return event.is_action(action))


func _has_mouse() -> bool:
	return Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED


func _watch_mouse(delta: float) -> void:
	if GameStateManager.current_state != GameEnums.GameState.DESCENT or is_waiting():
		_had_mouse = false
		_without_mouse = 0.0
		_prompt.visible = false
		return
	if _has_mouse():
		_had_mouse = true
		_without_mouse = 0.0
		_prompt.visible = false
		return
	if _had_mouse:
		# Esc, or another window in front: either way the player has let go
		_had_mouse = false
		_escape_until = Time.get_ticks_msec() + ESCAPE_ECHO
		_pause()
		return
	_without_mouse += delta
	_prompt.visible = _without_mouse >= PROMPT_DELAY and not _on_gamepad()


func _on_gamepad() -> bool:
	var settings := ServiceLocator.get_service("GameSettings") as GameSettings
	return settings != null and settings.device == ControlsMap.Device.GAMEPAD


# =============================================================================
# A TAB OUT OF SIGHT, OR CLOSED
# =============================================================================

## Called by the page the moment it is hidden or closed. There may be no
## frame after this one, so everything happens here and now. The sound is
## mixed without frames, and would drone on.
func _on_page_hidden(_args: Array) -> void:
	AudioServer.set_bus_mute(0, true)
	_pause()


func _on_page_shown(_args: Array) -> void:
	AudioServer.set_bus_mute(0, false)


func _on_game_state_changed(_old_state: GameEnums.GameState, _new_state: GameEnums.GameState) -> void:
	_status_in = 0.0
	# While the run stands still the copy is the run, so it is never an earlier
	# one to go back to after a bad turn
	if GameStateManager.is_paused and GameStateManager.is_run_active():
		if not _run_kept:
			_keep_run()
	else:
		_drop_run()


## Give the page a copy of the run. The game's own files reach the browser's
## storage a frame later at the earliest, and a closing tab has no more frames;
## the page can store text at once.
func _keep_run() -> void:
	if _page == null or not run_to_keep.is_valid():
		return
	var record: Dictionary = run_to_keep.call()
	if record.is_empty():
		return
	record["version"] = SaveManager.SUSPEND_VERSION
	# First without the recording for the replay, which after an hour can be more
	# than a browser has room for, or than a closing tab has time for. The page
	# keeps what it has if the whole of it does not fit.
	var world: Dictionary = record["world"]
	var recording: Dictionary = world["recording"]
	world["recording"] = {}
	_run_kept = bool(_page.keepRun(_to_text(record)))
	world["recording"] = recording
	if _run_kept:
		_page.keepRun(_to_text(record))


func _drop_run() -> void:
	if _run_kept:
		_run_kept = false
		_page.dropRun()


## A run the page kept as the tab was closed on it: put it where the main
## menu looks for a run to continue
func _take_kept_run() -> void:
	var text: Variant = _page.keptRun()
	if not (text is String) or (text as String).is_empty():
		return
	var saves := ServiceLocator.get_service("SaveManager") as SaveManager
	if saves != null and not saves.has_suspended_run():
		var record := _from_text(text as String)
		if int(record.get("version", -1)) != SaveManager.SUSPEND_VERSION or not saves.save_suspended_run(record):
			push_warning("[BrowserHost] The descent the page kept cannot be read")
	_page.dropRun()


## "<size>:<packed bytes as text>"
static func _to_text(record: Dictionary) -> String:
	var bytes := var_to_bytes(record)
	return "%d:%s" % [bytes.size(), Marshalls.raw_to_base64(bytes.compress(FileAccess.COMPRESSION_ZSTD))]


static func _from_text(text: String) -> Dictionary:
	var size := text.get_slice(":", 0).to_int()
	if size <= 0 or text.get_slice_count(":") != 2:
		return {}
	var bytes := Marshalls.base64_to_raw(text.get_slice(":", 1)).decompress(size, FileAccess.COMPRESSION_ZSTD)
	var record: Variant = bytes_to_var(bytes) if bytes.size() == size else null
	return record if record is Dictionary else {}


## On the desktop the log is written on the way back to the menu. A tab can be
## closed on the summary, so here it is written as soon as the run is over.
func _on_run_ended(_run: RunContext, _outcome: GameEnums.ResolutionType) -> void:
	var saves := ServiceLocator.get_service("SaveManager") as SaveManager
	if saves != null:
		saves.save_all.call_deferred()


# =============================================================================
# WAITING
# =============================================================================

## Put a note on screen and see it drawn, before the game goes quiet to work.
## Await it, do the work, then call done().
func announce(text: String) -> void:
	if not is_waiting():
		# (Nobody plays: the climber need not catch up with every long picture,
		# which would make the next one as long again)
		_steps_at_once = Engine.max_physics_steps_per_frame
		Engine.max_physics_steps_per_frame = 1
		# (Nor does the time count that they wait)
		GameStateManager.set_process(false)
		if _fade != null and _fade.is_running():
			_fade.kill()
		else:
			_level_db = AudioServer.get_bus_volume_db(0)
	_note_label.text = text
	_note.visible = true
	_prompt.visible = false
	# One frame to lay it out, one to draw it, one for the browser to show it
	for i in 3:
		await get_tree().process_frame
	await _fade_sound(1.0, 0.0, FADE_OUT).finished


## Say something else in the note that is up (how far the work has come)
func tell(text: String) -> void:
	if is_waiting():
		_note_label.text = text


func done() -> void:
	if not is_waiting():
		return
	_note.visible = false
	Engine.max_physics_steps_per_frame = _steps_at_once
	GameStateManager.set_process(true)
	_fade_sound(0.0, 1.0, FADE_IN)
	if _away:
		_pause()


func is_waiting() -> bool:
	return _note != null and _note.visible


## Draw nothing of the world while a descent is set up piece by piece. The
## rehearsal draws it again, and uncovers it in the end
func hide_world() -> void:
	get_tree().root.disable_3d = true
	_cover.visible = true


## The sound is mixed by the thread that is about to be busy: it would break
## off in the middle, and go on from there afterwards
func _fade_sound(from: float, to: float, seconds: float) -> Tween:
	_fade = create_tween()
	_fade.tween_method(func(gain: float) -> void:
		AudioServer.set_bus_volume_db(0, _level_db + linear_to_db(maxf(gain, 0.0001))), from, to, seconds)
	return _fade


## Draw one flake, drop and puff of everything that can fly, and a bit of all in
## the group DRAW_AHEAD, tiny, in front of the camera while the note still covers
## it. A browser makes the program that draws a thing when it is first seen, and
## that stops the game for a moment: better now than in the first glissade.
## Lamplight takes a program of its own, so everything is drawn both out of the
## reach of any lamp and in the light of one, wherever the run begins: that goes
## for the climber too, who stands in front of the camera by now, and the world
## round them: what they look like is brought in one after the other, or the page
## would stand still for all those programs together.
##
## Some graphics cards build all of it once more for another amount of
## anti-aliasing, so that is drawn too if the picture may change by itself: here,
## and not when the game has just found out that it is slow.
func rehearse(world: Node) -> void:
	var view := get_tree().root
	var camera := view.get_camera_3d()
	if camera == null:
		view.disable_3d = false
		_cover.visible = false
		return
	# (Pieces of a mountain without the rest are nothing to look at)
	_cover.visible = true
	var stand_ins: Array[Node] = []
	for emitter in world.find_children("*", "CPUParticles3D", true, false):
		stand_ins.append(_stand_in_for(emitter as GeometryInstance3D))
	# And for whatever is not out yet but will be, like the rope and an avalanche
	for node in get_tree().get_nodes_in_group(DRAW_AHEAD):
		if node.has_method("get_drawn_later"):
			for one: GeometryInstance3D in node.call("get_drawn_later"):
				stand_ins.append(_stand_in_for(one))
				# (at once, Godot 4.2 would crash when it ends)
				one.queue_free()
		else:
			stand_ins.append(_stand_in_for(node as GeometryInstance3D))
	stand_ins = stand_ins.filter(func(one: Node) -> bool: return one != null)
	var looks: Array[Material] = []
	for one: GeometryInstance3D in stand_ins:
		camera.add_child(one)
		one.position = Vector3(0.0, 0.0, -2.0)
		looks.append(look_of(one))
	_kept_looks = looks
	var near_lamp := OmniLight3D.new()
	near_lamp.omni_range = 12.0
	near_lamp.light_energy = 0.05
	camera.add_child(near_lamp)
	stand_ins.append(near_lamp)
	var lamps := world.find_children("*", "OmniLight3D", true, false).filter(
			func(lamp: OmniLight3D) -> bool: return lamp.visible)
	# (A line on the map takes a program too)
	var line := Node2D.new()
	line.draw.connect(func() -> void: line.draw_line(Vector2.ZERO, Vector2.ONE, Color(1.0, 1.0, 1.0, 0.004)))
	add_child(line)
	stand_ins.append(line)
	# Something without a look of its own comes first: what throws a shadow is drawn
	# into the shadow map by the program of such a thing
	var plain := MeshInstance3D.new()
	plain.mesh = BoxMesh.new()
	(plain.mesh as BoxMesh).size = Vector3.ONE * 0.002
	camera.add_child(plain)
	plain.position = Vector3(0.0, 0.0, -2.0)
	stand_ins.append(plain)
	var things: Array[Node] = [plain]
	things.append_array(world.find_children("*", "GeometryInstance3D", true, false))
	if not world.is_ancestor_of(camera):
		things.append_array(stand_ins)
	var usual := view.msaa_3d
	var is_first := true
	for samples in _samples_to_draw(usual):
		view.msaa_3d = samples as Viewport.MSAA
		for is_lit in [false, true]:
			for lamp in lamps:
				if is_instance_valid(lamp):
					lamp.visible = is_lit
			if is_instance_valid(near_lamp):
				near_lamp.visible = is_lit
			await _bring_in(things, is_lit, is_first)
			is_first = false
	view.msaa_3d = usual
	_cover.visible = false
	for i in 2:
		await get_tree().process_frame
	for one in stand_ins:
		if is_instance_valid(one):
			one.queue_free()
	# (What a picture costs is about to be measured)
	Engine.max_physics_steps_per_frame = _steps_at_once


## Have what looks as nothing has before drawn, one look in a picture, or a few if
## that is quick and not all of it is new. These pictures are covered, so each holds
## nothing but what it is there for: a slow graphics card would take long over the
## whole world every time
func _bring_in(things: Array[Node], is_lit: bool, is_new: bool) -> void:
	var waiting := {}
	var in_sight := []
	# (The pieces of the ground and the rings of trees and rocks come and go by
	# themselves: both are held back as a whole. For the rings something else stands
	# in, the ground has its turn)
	var terrain := ServiceLocator.get_service("TerrainService") as TerrainService
	var ground: Node3D = terrain.generator.mesh_parent if terrain != null and terrain.generator != null else null
	var rings: Node3D = terrain.scatter.rings if terrain != null and terrain.scatter != null else null
	if rings != null:
		rings.visible = false
	var ground_key := []
	for one: Variant in things:
		var thing := one as GeometryInstance3D if is_instance_valid(one) else null
		if thing == null or not thing.is_visible_in_tree():
			continue
		in_sight.append(thing)
		# (What is drawn with the same shader takes the same programs)
		var look: Resource = look_of(thing)
		if look is ShaderMaterial:
			look = (look as ShaderMaterial).shader
		var key := [look.get_instance_id() if look != null else 0, thing is MultiMeshInstance3D, thing.cast_shadow, is_lit, get_tree().root.msaa_3d]
		if _drawn_looks.has(key):
			continue
		if not waiting.has(key):
			waiting[key] = []
		waiting[key].append(thing)
		if thing.get_parent() == ground:
			ground_key = key
	get_tree().root.disable_3d = false
	_let_see(in_sight, false)
	if ground != null:
		ground.visible = false
	# (The sky has programs enough for the first picture)
	var at_once := 0
	var empty_took := 0
	while not waiting.is_empty():
		var turn := waiting.keys().slice(0, at_once)
		for key: Array in turn:
			if key == ground_key and is_instance_valid(ground):
				ground.visible = true
			_let_see(waiting[key], true)
			_drawn_looks[key] = true
		var started := Time.get_ticks_msec()
		await get_tree().process_frame
		var took := Time.get_ticks_msec() - started
		for key: Array in turn:
			_let_see(waiting[key], false)
			if key == ground_key and is_instance_valid(ground):
				ground.visible = false
			waiting.erase(key)
		if turn.is_empty():
			empty_took = took
			at_once = 1
		elif not is_new:
			at_once = at_once * 2 if took < maxi(QUICK_PICTURE, empty_took * 3 / 2) else maxi(at_once / 2, 1)
	for whole: Variant in [ground, rings]:
		if is_instance_valid(whole):
			(whole as Node3D).visible = true
	_let_see(in_sight, true)


## Draw these or not, whatever they say themselves. (Some may be gone by now)
static func _let_see(things: Array, are_drawn: bool) -> void:
	for one: Variant in things:
		var thing := one as GeometryInstance3D if is_instance_valid(one) else null
		if thing != null:
			RenderingServer.instance_set_visible(thing.get_instance(), are_drawn and thing.is_visible_in_tree())


## Something tiny that is drawn by the same program as the given one, or null if
## that has nothing to draw
func _stand_in_for(what: GeometryInstance3D) -> GeometryInstance3D:
	var one: GeometryInstance3D = null
	var emitter := what as CPUParticles3D
	var many := what as MultiMeshInstance3D
	if emitter != null and emitter.mesh != null or many != null:
		var one_mesh := MultiMesh.new()
		one_mesh.transform_format = MultiMesh.TRANSFORM_3D
		# As the emitter's own: colours and custom data make another program
		one_mesh.use_colors = emitter != null
		one_mesh.use_custom_data = emitter != null
		one_mesh.mesh = emitter.mesh if emitter != null else many.multimesh.mesh
		one_mesh.instance_count = 1
		one_mesh.set_instance_transform(0, Transform3D(Basis.from_scale(Vector3.ONE * 0.001), Vector3.ZERO))
		one = MultiMeshInstance3D.new()
		(one as MultiMeshInstance3D).multimesh = one_mesh
	elif emitter == null and what != null and what.material_override != null:
		var box := BoxMesh.new()
		box.size = Vector3.ONE * 0.002
		one = MeshInstance3D.new()
		(one as MeshInstance3D).mesh = box
	if one != null:
		one.material_override = what.material_override
		one.cast_shadow = what.cast_shadow
	return one


## The material a thing is drawn with (its first, if its mesh has several)
static func look_of(thing: GeometryInstance3D) -> Material:
	if thing.material_override != null:
		return thing.material_override
	var many := thing as MultiMeshInstance3D
	var mesh: Mesh = many.multimesh.mesh if many != null else thing.get("mesh")
	return mesh.surface_get_material(0) if mesh != null else null


## The amounts of anti-aliasing to draw in: the one in force last, and before it
## those the picture may come to, once in a visit
func _samples_to_draw(usual: int) -> Array[int]:
	var all: Array[int] = []
	var quality := ServiceLocator.get_service("PictureQuality") as PictureQuality
	if quality != null:
		for samples in quality.samples_ahead():
			if samples != usual and samples not in _drawn_ahead:
				all.append(samples)
	all.append(usual)
	_drawn_ahead.append_array(all)
	return all


# =============================================================================
# THE PAGE
# =============================================================================

## The page measures frames for its test report, but only those of the game itself
func _tell_playing() -> void:
	var playing := GameStateManager.current_state == GameEnums.GameState.DESCENT and not is_waiting()
	if _page != null and playing != _told_playing:
		_told_playing = playing
		_page.playing = playing


## How much is drawn, and since when: the page notes the time
func _tell_picture() -> void:
	_page.picture = (ServiceLocator.get_service("PictureQuality") as PictureQuality).describe()


## Where the climber is, for the test report the page can copy
func _tell_status() -> void:
	if _page == null:
		return
	var text := GameStateManager.get_state_name()
	var run := GameStateManager.current_run
	if run != null:
		text += " on %s" % run.mountain_id
		var player := ServiceLocator.get_service("PlayerController") as PlayerController
		if player != null and player.is_inside_tree():
			var at := player.global_position
			text += ", %s at (%.1f, %.1f, %.1f)" % [
				GameEnums.PlayerMovementState.keys()[player.current_state], at.x, at.y, at.z]
			var camera := get_viewport().get_camera_3d()
			if camera != null:
				text += " facing %d°" % posmod(roundi(-camera.global_rotation_degrees.y), 360)
	# (The mixer stands still if the browser has not let the game make a sound yet)
	_page.status = "%s, %d fps, %d draw calls, sound %s" % [text, Engine.get_frames_per_second(),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"on" if AudioServer.get_time_since_last_mix() < 1.0 else "off"]


# =============================================================================
# DRAWING
# =============================================================================

## A line of text on a dark plate in the middle of the screen
func _make_panel(text: String, font_size: int) -> PanelContainer:
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL_COLOR
	style.set_corner_radius_all(6)
	style.content_margin_left = 20.0
	style.content_margin_right = 20.0
	style.content_margin_top = 12.0
	style.content_margin_bottom = 12.0

	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", TEXT_COLOR)

	var panel := PanelContainer.new()
	panel.visible = false
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override("panel", style)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	panel.add_child(label)
	add_child(panel)
	return panel
