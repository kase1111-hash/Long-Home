class_name MapPane
extends Control
## A window on the printed map of the mountain (MapSheet), and the one place that
## knows where on the screen a place on the mountain lies: world_to_map() and
## map_to_world(). The mountain keeps its true shape in it, however long it is;
## what does not fit is looked at by moving the window: with the mouse wheel, by
## dragging the sheet, or from outside with centre_on() and scroll(). With Ctrl
## the wheel looks closer.
##
## The map is printed while the game goes on. Until it is there, the pane says so.
##
## Whoever draws on the map does it in _draw() of a control that extends this, or
## of one that covers it, with these two functions or with to_screen().

## Another part of the mountain, or another scale, or another map
signal view_changed()

## Largest zoom. (The smallest shows the whole mountain.)
const MOST_ZOOM := 4.0
## Zoom for a notch of the wheel, and the pixels it moves the sheet by
const WHEEL_ZOOM := 1.12
const WHEEL_PIXELS := 120.0

## Pixels to a metre
var pixels_per_metre: float = 1.0
## What lies in the middle of the window (world xz)
var middle: Vector2 = Vector2.ZERO
## What is printed on it (null until it is there)
var map_data: TopoMapGenerator.TopoMapData = null
## The whole of it in one picture, for the strip beside it
var picture: Image = null
var sheet: MapSheet = null
## The bounds of the mountain (world xz)
var world_bounds_min: Vector2 = Vector2.ZERO
var world_bounds_max: Vector2 = Vector2(1000, 1000)

## How close the map is held (1: as fit_length() has it)
var zoom: float:
	get:
		return pixels_per_metre / resting_scale()

## Is the sheet being dragged, and from where
var is_panning: bool = false
var pan_start: Vector2 = Vector2.ZERO

## So many metres of the length are to be seen (fit_length()), and whether the map
## is held as close as that and not closer or further away
var _fitted_length: float = 1.0
var _at_rest: bool = true
var _printer: TopoMapGenerator = TopoMapGenerator.new()
var _terrain: TerrainService = null
var _shown_serial: int = -1


func _init() -> void:
	clip_contents = true
	sheet = MapSheet.new()
	sheet.name = "Sheet"
	sheet.show_behind_parent = true
	sheet.visible = false
	add_child(sheet)
	resized.connect(_fit)


## Show the map of this mountain, and of every one that is loaded after it
func follow_terrain(terrain: TerrainService) -> void:
	_terrain = terrain
	if not terrain.terrain_loaded.is_connected(_on_new_mountain):
		terrain.terrain_loaded.connect(_on_new_mountain)
		terrain.terrain_updated.connect(_on_new_day)
	refresh_map()


func _on_new_mountain(_mountain_id: String) -> void:
	refresh_map()


func _on_new_day() -> void:
	if _terrain.fresh_serial != _shown_serial:
		refresh_map()


## Show the map as soon as it is printed
func refresh_map() -> void:
	if _terrain == null or not _terrain.is_loaded():
		return
	var low := _terrain.terrain_bounds_min
	var high := _terrain.terrain_bounds_max
	world_bounds_min = Vector2(low.x, low.z)
	world_bounds_max = Vector2(high.x, high.z)
	map_data = null
	sheet.visible = false
	_shown_serial = _terrain.fresh_serial
	set_process(true)
	if _printer.is_printed(_terrain):
		_take_map()
	_place_sheet()


func _process(_delta: float) -> void:
	if map_data == null and _terrain != null and is_visible_in_tree():
		if _printer.is_printed(_terrain):
			_take_map()
			_place_sheet()
		queue_redraw()


func _take_map() -> void:
	map_data = _printer.get_terrain_map(_terrain)
	picture = _printer.get_terrain_image(_terrain, map_data.sample_count)
	sheet.show_map(map_data)
	sheet.visible = true


# =============================================================================
# INPUT
# =============================================================================

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		_turn_wheel(event)
	elif event is InputEventMouseMotion and is_panning:
		scroll(pan_start - event.position)
		pan_start = event.position
	elif event is InputEventMagnifyGesture:
		zoom_at(event.position, event.factor)
	elif event is InputEventPanGesture:
		scroll(event.delta * WHEEL_PIXELS * 0.25)


## A button of the mouse on the map: the wheel, or the start or end of a drag
func _turn_wheel(event: InputEventMouseButton) -> void:
	# In a browser a trackpad sends many small turns of a wheel, each of which
	# says how small it is (a notch of a real wheel is 3)
	var notch := minf(event.factor / 3.0, 1.0) if OS.has_feature("web") else 1.0
	match event.button_index:
		MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT:
			is_panning = event.pressed
			pan_start = event.position
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			var way := notch if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -notch
			if event.is_command_or_control_pressed():
				zoom_at(event.position, pow(WHEEL_ZOOM, -way))
			else:
				scroll(Vector2(way, 0.0) * WHEEL_PIXELS if event.shift_pressed else Vector2(0.0, way) * WHEEL_PIXELS)
		MOUSE_BUTTON_WHEEL_LEFT:
			scroll(Vector2(-notch * WHEEL_PIXELS, 0.0))
		MOUSE_BUTTON_WHEEL_RIGHT:
			scroll(Vector2(notch * WHEEL_PIXELS, 0.0))


# =============================================================================
# WHERE THINGS ARE
# =============================================================================

func world_to_map(world: Vector2) -> Vector2:
	return (world - middle) * pixels_per_metre + size * 0.5


func map_to_world(at: Vector2) -> Vector2:
	return (at - size * 0.5) / maxf(pixels_per_metre, 0.0001) + middle


## The same as a transform, for drawing whole lines in metres
## (CanvasItem.draw_set_transform_matrix; a pixel is 1 / pixels_per_metre wide)
func to_screen() -> Transform2D:
	return Transform2D(0.0, Vector2.ONE * pixels_per_metre, 0.0, world_to_map(Vector2.ZERO))


## The part of the mountain that is to be seen (world xz)
func get_view() -> Rect2:
	var corner := map_to_world(Vector2.ZERO)
	return Rect2(corner, map_to_world(size) - corner)


## Pixels to a metre when the whole sheet is to be seen, or its whole width
func scale_of_whole() -> float:
	var extent := world_bounds_max - world_bounds_min
	return minf(size.x / maxf(extent.x, 1.0), size.y / maxf(extent.y, 1.0))


func scale_of_width() -> float:
	return size.x / maxf(world_bounds_max.x - world_bounds_min.x, 1.0)


# =============================================================================
# MOVING THE WINDOW
# =============================================================================

## Put a place in the middle, as far as the sheet goes: the window does not look
## over an edge while there is map on the other side
func centre_on(world: Vector2) -> void:
	middle = world
	_place_sheet()


## Move on by so many pixels
func scroll(pixels: Vector2) -> void:
	centre_on(middle + pixels / maxf(pixels_per_metre, 0.0001))


## Hold the map as close as it goes with the whole width and at least this much of
## the length in the window (metres), now and whenever the window changes its size
func fit_length(metres: float) -> void:
	_fitted_length = maxf(metres, 1.0)
	_at_rest = true
	_fit()


## Pixels to a metre at zoom 1
func resting_scale() -> float:
	return maxf(minf(scale_of_width(), size.y / _fitted_length), 0.001)


func _fit() -> void:
	if _at_rest:
		pixels_per_metre = resting_scale()
	_place_sheet()


## Look so many times closer, or from further away; what lies at this point of the
## window stays there
func zoom_at(at: Vector2, times: float) -> void:
	var resting := resting_scale()
	var wanted := clampf(pixels_per_metre * times, minf(scale_of_whole(), resting), resting * MOST_ZOOM)
	if is_equal_approx(wanted, pixels_per_metre):
		return
	var held := map_to_world(at)
	_at_rest = false
	pixels_per_metre = wanted
	centre_on(held - (at - size * 0.5) / pixels_per_metre)


func _place_sheet() -> void:
	var seen := size / maxf(pixels_per_metre, 0.0001)
	for axis in 2:
		var low := world_bounds_min[axis] + seen[axis] * 0.5
		var high := world_bounds_max[axis] - seen[axis] * 0.5
		middle[axis] = clampf(middle[axis], low, high) if low < high else (world_bounds_min[axis] + world_bounds_max[axis]) * 0.5
	sheet.set_pixels_per_metre(pixels_per_metre)
	sheet.position = world_to_map(world_bounds_min)
	queue_redraw()
	view_changed.emit()


# =============================================================================
# DRAWING
# =============================================================================

func _draw() -> void:
	draw_waiting()


## While there is no map yet: the blank sheet, and what is going on
func draw_waiting() -> void:
	if map_data != null or _terrain == null:
		return
	draw_rect(Rect2(world_to_map(world_bounds_min), (world_bounds_max - world_bounds_min) * pixels_per_metre), _printer.paper_color)
	var font := get_theme_default_font()
	var text := "The map is being printed … %d %%" % roundi(_printer.get_progress(_terrain) * 100.0)
	draw_string(font, Vector2(0.0, size.y * 0.45), text, HORIZONTAL_ALIGNMENT_CENTER, size.x, 18, _printer.major_contour_color)
