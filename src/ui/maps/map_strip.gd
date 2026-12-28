class_name MapStrip
extends Control
## The whole mountain in a narrow strip beside a map (MapPane), in its true shape,
## with a frame round the part that is in the window. A click or a drag moves the
## window there. Without a mouse the strip can have the focus (is_steerable): up
## and down then move the window along the mountain.
##
## What else belongs on it (the climber, a line) is drawn by its owner, on the
## signal drawn, with world_to_map().

## The mountain is on it: whoever has something to add draws it now
signal drawn()

const FRAME_COLOR := Color(0.85, 0.2, 0.12)
## Pixels a second that the window moves while up or down is held
const STEER_SPEED := 900.0

var pane: MapPane = null
## Whether it can have the focus
var is_steerable: bool = false:
	set(value):
		is_steerable = value
		focus_mode = Control.FOCUS_ALL if value else Control.FOCUS_NONE
		# Up and down are its own; left and right lead away from it
		focus_neighbor_top = NodePath(".") if value else NodePath()
		focus_neighbor_bottom = focus_neighbor_top

var _picture: Texture2D = null
var _shown: TopoMapGenerator.TopoMapData = null


## The strip of a map
static func beside(map: MapPane) -> MapStrip:
	var strip := MapStrip.new()
	strip.pane = map
	map.view_changed.connect(strip.queue_redraw)
	return strip


func _init() -> void:
	name = "MapStrip"
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	resized.connect(queue_redraw)
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)


## Where the mountain is drawn in the control: as large as fits, in the middle
func get_map_rect() -> Rect2:
	var extent := pane.world_bounds_max - pane.world_bounds_min
	var fitting := minf(size.x / maxf(extent.x, 1.0), size.y / maxf(extent.y, 1.0))
	return Rect2((size - extent * fitting) * 0.5, extent * fitting)


func world_to_map(world: Vector2) -> Vector2:
	var rect := get_map_rect()
	return rect.position + (world - pane.world_bounds_min) * _pixels_per_metre(rect)


func map_to_world(at: Vector2) -> Vector2:
	var rect := get_map_rect()
	return pane.world_bounds_min + (at - rect.position) / maxf(_pixels_per_metre(rect), 0.0001)


## Metres to the strip, for whole lines (CanvasItem.draw_set_transform_matrix)
func to_screen() -> Transform2D:
	return Transform2D(0.0, Vector2.ONE * _pixels_per_metre(get_map_rect()), 0.0, world_to_map(Vector2.ZERO))


func _pixels_per_metre(rect: Rect2) -> float:
	return rect.size.x / maxf(pane.world_bounds_max.x - pane.world_bounds_min.x, 1.0)


func _draw() -> void:
	if pane.map_data == null:
		return
	if _shown != pane.map_data:
		_shown = pane.map_data
		_picture = ImageTexture.create_from_image(pane.picture)
	var rect := get_map_rect()
	draw_texture_rect(_picture, rect, false)
	draw_rect(rect, Color(0.3, 0.27, 0.22), false, 1.0)
	drawn.emit()
	# The part in the window
	var view := pane.get_view().intersection(Rect2(pane.world_bounds_min, pane.world_bounds_max - pane.world_bounds_min))
	var frame := Rect2(world_to_map(view.position), Vector2.ZERO).expand(world_to_map(view.end))
	draw_rect(frame, Color(FRAME_COLOR, 0.1))
	draw_rect(frame, FRAME_COLOR, false, 2.0)
	if has_focus():
		draw_rect(Rect2(Vector2.ZERO, size).grow(-1.0), Color(1, 1, 1, 0.8), false, 2.0)


func _gui_input(event: InputEvent) -> void:
	var held: bool = event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT
	if held or (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		pane.centre_on(map_to_world(event.position))
		accept_event()
	elif event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		pane.scroll(Vector2(0.0, 120.0 if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -120.0))
		accept_event()
	elif has_focus() and (event.is_action("ui_up") or event.is_action("ui_down")):
		# The window moves (_process), not the focus
		accept_event()


func _process(delta: float) -> void:
	if has_focus():
		var push := Input.get_axis("ui_up", "ui_down")
		if push != 0.0:
			pane.scroll(Vector2(0.0, push * STEER_SPEED * delta))
