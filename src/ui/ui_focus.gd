class_name UIFocus
extends RefCounted
## Keyboard and gamepad access to the menus.
##
## Godot moves the focus between buttons, sliders and lists by itself (arrows
## or the D-pad, Enter or A), but only once something has it. A screen hands
## the focus to its main control when it comes up:
##   UIFocus.take(confirm_button)
## screens with pages turn them with LB/RB or Page Up/Page Down:
##   var step := UIFocus.page_step(event)   # -1, 0 or +1
##   UIFocus.turn_page(tabs, step)
## and a question laid over a screen keeps the focus until it is answered:
##   UIFocus.ask(question, cancel_button)
##
## The focus moves only within one screen (a Control under Main's UI layer), so
## it cannot stray to a screen behind. It does have to be handed back to that
## one when the screen in front goes: Godot drops the focus of what is hidden.
##
## Text has nothing to put the focus on: the right stick scrolls it (StickScroll,
## which Main puts beside the screens).

## What take() was last asked to give the focus to
static var _wanted: Control


## Give a control the focus once it is on screen (after this frame, so that a
## screen being shown has been laid out and made visible first)
static func take(control: Control) -> void:
	if control == null or control.focus_mode == Control.FOCUS_NONE:
		return
	_wanted = control
	(func() -> void:
		if is_instance_valid(control) and control == _wanted and control.is_visible_in_tree() and control.is_inside_tree():
			control.grab_focus()).call_deferred()


## Left and right go along a row of buttons, and stop at its ends. (Left to
## itself Godot goes by the distance between them, and may pass one over that
## stands apart from its neighbours.)
static func link_row(row: Array) -> void:
	for i in row.size():
		var button := row[i] as Control
		button.focus_neighbor_left = button.get_path_to(row[maxi(i - 1, 0)])
		button.focus_neighbor_right = button.get_path_to(row[mini(i + 1, row.size() - 1)])


## Put a question over a screen: a Control that covers it, with the answers as
## buttons in one row. The focus goes to the first answer given here (the one
## that changes nothing) and stays among them for as long as they are up.
## Whoever closes the question gives the focus back with take().
static func ask(question: Control, first: Button) -> void:
	var answers := question.find_children("*", "Button", true, false)
	link_row(answers)
	for i in answers.size():
		var answer := answers[i] as Button
		answer.focus_neighbor_top = NodePath(".")
		answer.focus_neighbor_bottom = NodePath(".")
		answer.focus_previous = answer.get_path_to(answers[wrapi(i - 1, 0, answers.size())])
		answer.focus_next = answer.get_path_to(answers[wrapi(i + 1, 0, answers.size())])
	question.visible = true
	take(first)


## A screen is on its way out (it may still be fading): nothing on it answers
## to another press of the button that closed it, and nothing on it gets the
## focus any more that was still to have it after this frame
static func leave(screen: Control) -> void:
	if is_instance_valid(_wanted) and (_wanted == screen or screen.is_ancestor_of(_wanted)):
		_wanted = null
	var focused: Control = screen.get_viewport().gui_get_focus_owner() if screen.is_inside_tree() else null
	if focused != null and (focused == screen or screen.is_ancestor_of(focused)):
		focused.release_focus()


## Whether an input event leaves a screen that was opened from the pause menu:
## Esc or B, and the pause control itself (Start), as on the menu. A player may
## have put Pause on A, the D-pad or a shoulder button: in the menus those keep
## their own meaning.
static func is_back(event: InputEvent) -> bool:
	if event.is_action_pressed("ui_cancel"):
		return true
	return event.is_action_pressed("pause") \
		and not (event.is_action("ui_accept") or is_direction(event) or page_step(event) != 0)


## Whether an input event is one that moves the focus (arrows, D-pad, left stick)
static func is_direction(event: InputEvent) -> bool:
	for action in ["ui_left", "ui_right", "ui_up", "ui_down"]:
		if event.is_action(action):
			return true
	return false


## Whether an input event is the left stick being pushed over
static func is_stick_push(event: InputEvent) -> bool:
	var motion := event as InputEventJoypadMotion
	return motion != null and motion.axis in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y] and absf(motion.axis_value) >= ControlsMap.ACTION_DEADZONE


## Whether an input event asks for the previous (-1) or the next (+1) page:
## the shoulder buttons of a gamepad, or Page Up and Page Down
static func page_step(event: InputEvent) -> int:
	if event is InputEventJoypadButton and (event as InputEventJoypadButton).pressed:
		match (event as InputEventJoypadButton).button_index:
			JOY_BUTTON_LEFT_SHOULDER:
				return -1
			JOY_BUTTON_RIGHT_SHOULDER:
				return 1
	elif event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
		match (event as InputEventKey).keycode:
			KEY_PAGEUP:
				return -1
			KEY_PAGEDOWN:
				return 1
	return 0


## Turn the pages of a tab container. The focus comes along when it was on the
## page that is left: to the first control of the new page, or to the tabs when
## there is nothing on it but text.
static func turn_page(tabs: TabContainer, step: int) -> void:
	var focused := tabs.get_viewport().gui_get_focus_owner()
	var left := tabs.get_current_tab_control()
	tabs.current_tab = wrapi(tabs.current_tab + step, 0, tabs.get_tab_count())
	if focused == null or left.is_ancestor_of(focused):
		var first := first_in(tabs.get_current_tab_control())
		take(first if first != null else tabs.get_tab_bar())


## The first control in a part of a screen that can have the focus (null: none)
static func first_in(part: Node) -> Control:
	for child in part.get_children():
		var control := child as Control
		if control != null and not control.visible or child is BaseButton and (child as BaseButton).disabled:
			continue
		if control != null and control.focus_mode == Control.FOCUS_ALL:
			return control
		var inside := first_in(child)
		if inside != null:
			return inside
	return null


## Draw the frame of a focused button round a control that shows next to nothing
## of its own: a slider only has a slightly brighter handle
static func outline(control: Control) -> void:
	control.draw.connect(func() -> void:
		if control.has_focus():
			control.draw_style_box(control.get_theme_stylebox("focus", "Button"), Rect2(Vector2.ZERO, control.size).grow(4.0)))
	control.focus_entered.connect(control.queue_redraw)
	control.focus_exited.connect(control.queue_redraw)


## Let left and right move a timeline that has the focus: moved is called with
## -1 or +1 for every press of a key or the D-pad and every push of the stick
static func make_steerable(timeline: Control, moved: Callable) -> void:
	timeline.focus_mode = Control.FOCUS_ALL
	outline(timeline)
	timeline.gui_input.connect(func(event: InputEvent) -> void:
		for action in ["ui_left", "ui_right"]:
			if not event.is_action(action):
				continue
			# A stick being pushed over sends many events: the first one counts
			var pushed := event.is_action_pressed(action, true)
			if event is InputEventJoypadMotion:
				var was: bool = timeline.get_meta(action, false)
				timeline.set_meta(action, pushed)
				pushed = pushed and not was
			if pushed:
				moved.call(-1 if action == "ui_left" else 1)
			timeline.accept_event())


## The right stick scrolls whatever is in view and longer than its box
class StickScroll extends Node:
	const SPEED := 900.0

	func _ready() -> void:
		name = "StickScroll"
		process_mode = Node.PROCESS_MODE_ALWAYS

	func _process(delta: float) -> void:
		# (on the mountain the right stick looks around)
		if GameStateManager.current_state == GameEnums.GameState.DESCENT:
			return
		var push := Input.get_axis("look_up", "look_down") * SPEED * delta
		if push == 0.0:
			return
		for scroll: ScrollContainer in get_parent().find_children("*", "ScrollContainer", true, false):
			if scroll.is_visible_in_tree():
				scroll.scroll_vertical += int(signf(push) * ceilf(absf(push)))


## Make a panel that is clicked with the mouse reachable without one: it can
## take the focus, shows that it has it (highlight: called with true/false),
## and Enter or A does what a click does (chosen)
static func make_choosable(panel: Control, chosen: Callable, highlight: Callable = Callable()) -> void:
	panel.focus_mode = Control.FOCUS_ALL
	panel.gui_input.connect(func(event: InputEvent) -> void:
		if event.is_action_pressed("ui_accept"):
			chosen.call()
			panel.accept_event())
	if highlight.is_valid():
		panel.focus_entered.connect(highlight.bind(true))
		panel.focus_exited.connect(highlight.bind(false))
