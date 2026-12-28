class_name TopoMapDisplay
extends MapPane
## Interactive topo map display for route planning
## Shows terrain, hazards, and allows route drawing
##
## Design Philosophy:
## - Physical map feel (paper texture, fold lines)
## - Clear hazard visualization
## - Intuitive route drawing
## - Information degrades with weather (optional)
##
## The sheet lies there in its full width and is several windows long. It moves
## with the mouse wheel, by dragging it and by the strip beside it (MapStrip),
## which can also have the focus: then the arrows, the D-pad and the left stick
## move it. With Ctrl the wheel looks closer, as LB and RB do.

# =============================================================================
# SIGNALS
# =============================================================================

signal map_clicked(world_position: Vector2)
signal waypoint_placed(world_position: Vector2)
signal waypoint_removed(index: int)

# =============================================================================
# CONFIGURATION
# =============================================================================

## At zoom 1 the width of the mountain fills the window, unless less of its length
## than this would then be in it (metres)
const VIEW_LENGTH := 480.0
## Zoom for LB or RB
const BUTTON_ZOOM := 1.3

@export_group("Colors")
## Summit marker color
@export var summit_color: Color = Color(0.9, 0.3, 0.2, 1.0)
## Base/safety marker color
@export var base_color: Color = Color(0.2, 0.7, 0.3, 1.0)
## Planned route color
@export var route_color: Color = Color(0.2, 0.4, 0.9, 0.8)
## Waypoint color
@export var waypoint_color: Color = Color(0.9, 0.8, 0.2, 1.0)

# =============================================================================
# STATE
# =============================================================================

## Show slope-angle shading (30/35/40/45 deg classes)
var show_slope_shading: bool = true:
	set(value):
		show_slope_shading = value
		sheet.shading = value

## Placed waypoints of the leg being edited (world coordinates)
var waypoints: Array[Vector2] = []

## Full route: waypoints for each leg (the active leg's array is `waypoints`)
var full_route: bool = false
var active_leg: GameEnums.RunPhase = GameEnums.RunPhase.DESCENT
var _ascent_waypoints: Array[Vector2] = []
var _descent_waypoints: Array[Vector2] = []
## Legs whose waypoints are a whole line out of the guidebook (see copy_line): the
## first mark of the player's own begins a new one
var _copied: Dictionary = {}

## Guidebook lines pencilled on the map: {"points": PackedVector3Array, "color": Color}
var guide_lines: Array[Dictionary] = []
## Index of the guidebook line being read (drawn bold), -1 = none
var highlighted_guide: int = -1
## The same lines from above, and cut into dashes (pairs of points)
var _guide_paths: Array[PackedVector2Array] = []
var _guide_dashes: Array[PackedVector2Array] = []

## Summit position (world)
var summit_position: Vector2 = Vector2.ZERO

## Base/safety position (world)
var base_position: Vector2 = Vector2.ZERO

## High camp, where the way up of a full route begins (HighCamp)
var camp_position: Vector2 = Vector2.ZERO

## Current cursor world position
var cursor_world_pos: Vector2 = Vector2.ZERO

## Drawing without a mouse: the pencil is in hand, and where on the screen it is
var is_drawing: bool = false
var _pencil: Vector2 = Vector2.ZERO

## The strip with the whole mountain, if there is one
var strip: MapStrip = null

## How fast the pencil moves (pixels a second)
const PENCIL_SPEED := 420.0
## Lengths of a dash of a guidebook line, and of the gap after it (metres)
const DASH := 9.0
const GAP := 6.0

## What to do, shown on the map meanwhile: with the pencil in hand, with the
## focus on the strip, and with the mouse over the map
const PENCIL_HINT := "Arrows, D-pad or left stick move the pencil  ·  {choose} marks a waypoint  ·  {erase} takes it back  ·  {page} zoom  ·  {back} when done"
const STRIP_HINT := "Up and down move along the mountain  ·  {page} zoom"
const MOUSE_HINT := "Wheel or drag: move along the mountain  ·  Ctrl + wheel: zoom  ·  double click: waypoint  ·  Backspace: take it back"

## Terrain service reference
var terrain_service: TerrainService


# =============================================================================
# INITIALIZATION
# =============================================================================

func _ready() -> void:
	sheet.shading = show_slope_shading
	waypoints = _descent_waypoints
	fit_length(VIEW_LENGTH)

	ServiceLocator.get_service_async("TerrainService", func(t):
		terrain_service = t
		# Read whenever new terrain is loaded (e.g. different mountain)
		if not terrain_service.terrain_loaded.is_connected(_on_terrain_loaded):
			terrain_service.terrain_loaded.connect(_on_terrain_loaded)
		_read_mountain()
		follow_terrain(terrain_service)
		centre_on(summit_position)
	)

	# Enable input processing
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_entered.connect(queue_redraw)
	mouse_exited.connect(queue_redraw)
	focus_exited.connect(put_pencil_down)


## The strip that belongs to this map
func make_strip() -> MapStrip:
	strip = MapStrip.beside(self)
	strip.is_steerable = true
	strip.drawn.connect(_draw_on_strip)
	strip.focus_entered.connect(queue_redraw)
	strip.focus_exited.connect(queue_redraw)
	return strip


func _on_terrain_loaded(_mountain_id: String) -> void:
	# Waypoints and guide lines belong to the previous mountain's map
	_ascent_waypoints.clear()
	_descent_waypoints.clear()
	_copied.clear()
	waypoints = _descent_waypoints if active_leg == GameEnums.RunPhase.DESCENT else _ascent_waypoints
	set_guide_lines([] as Array[Dictionary], -1)
	_read_mountain()
	fit_length(VIEW_LENGTH)
	centre_on(summit_position)


## Set summit and base: the terrain's real start plateau and base camp when it
## provides them, otherwise the top and bottom edges of the map
func _read_mountain() -> void:
	if terrain_service == null or not terrain_service.is_loaded():
		return
	var low: Vector3 = terrain_service.terrain_bounds_min
	var high: Vector3 = terrain_service.terrain_bounds_max
	world_bounds_min = Vector2(low.x, low.z)
	world_bounds_max = Vector2(high.x, high.z)
	summit_position = Vector2((low.x + high.x) / 2, low.z)
	base_position = Vector2((low.x + high.x) / 2, high.z)
	var start_3d: Vector3 = terrain_service.start_position
	if start_3d != Vector3.ZERO:
		summit_position = Vector2(start_3d.x, start_3d.z)
	var goal_3d: Vector3 = terrain_service.goal_position
	if goal_3d != Vector3.ZERO:
		base_position = Vector2(goal_3d.x, goal_3d.z)
	var camp_3d := HighCamp.place_on(terrain_service)
	camp_position = Vector2(camp_3d.x, camp_3d.z) if camp_3d != Vector3.ZERO else base_position


# =============================================================================
# DRAWING
# =============================================================================

func _draw() -> void:
	super()
	if terrain_service == null:
		return

	# Guidebook lines (under your own pencilled line), dashed; the line being
	# read is solid and bold
	for i in range(_guide_dashes.size()):
		if i != highlighted_guide:
			MapSheet.ink(self, _guide_dashes[i], Color(_guide_color(i), 0.75), 2.0, to_screen())
	if highlighted_guide >= 0 and highlighted_guide < _guide_paths.size():
		MapSheet.draw_way(self, _guide_paths[highlighted_guide], _guide_color(highlighted_guide), 4.0, to_screen())

	# Full route: the other leg in pencil, faint
	if full_route:
		var other := GameEnums.RunPhase.ASCENT if active_leg == GameEnums.RunPhase.DESCENT else GameEnums.RunPhase.DESCENT
		MapSheet.draw_way(self, PackedVector2Array(get_planned_route(other)), Color(route_color, 0.3), 2.0, to_screen())
	MapSheet.draw_way(self, PackedVector2Array(get_planned_route()), route_color, 3.0, to_screen())

	# Waypoints (a line copied from the guidebook has many: small dots)
	var marker_size := 8.0 if waypoints.size() <= 12 else 4.0
	for waypoint in waypoints:
		_draw_spot(self, world_to_map(waypoint), waypoint_color, marker_size)
	_draw_spot(self, world_to_map(summit_position), summit_color, 10.0)
	_draw_spot(self, world_to_map(base_position), base_color, 10.0)
	if full_route:
		_draw_spot(self, world_to_map(camp_position), base_color, 8.0)

	if is_drawing:
		_draw_pencil()
	elif strip != null and strip.has_focus():
		_draw_hint(ControlsMap.fill(STRIP_HINT))
	elif Rect2(Vector2.ZERO, size).has_point(get_local_mouse_position()) and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE:
		draw_circle(world_to_map(cursor_world_pos), 5, Color(1, 1, 1, 0.5))
		_draw_hint(MOUSE_HINT)


func _guide_color(index: int) -> Color:
	return guide_lines[index].get("color", Color.BLACK)


## A disc with a dark rim
static func _draw_spot(on: CanvasItem, at: Vector2, color: Color, radius: float) -> void:
	on.draw_circle(at, radius, Color(0, 0, 0))
	on.draw_circle(at, radius - 1.8, color)


func _draw_on_strip() -> void:
	if map_data == null:
		return
	MapSheet.draw_way(strip, PackedVector2Array(get_planned_route()), Color(route_color, 0.9), 2.0, strip.to_screen())
	_draw_spot(strip, strip.world_to_map(summit_position), summit_color, 5.0)
	_draw_spot(strip, strip.world_to_map(base_position), base_color, 5.0)
	if full_route:
		_draw_spot(strip, strip.world_to_map(camp_position), base_color, 4.0)


## The pencil, and what to press; a frame shows that the map is in use
func _draw_pencil() -> void:
	draw_rect(Rect2(Vector2.ZERO, size).grow(-2.0), Color(1, 1, 1, 0.8), false, 2.0)
	_draw_hint(ControlsMap.fill(PENCIL_HINT))
	for look: Array in [[Color(0, 0, 0, 0.8), 5.0], [Color(1, 1, 1), 2.0]]:
		draw_line(_pencil - Vector2(14, 0), _pencil + Vector2(14, 0), look[0], look[1])
		draw_line(_pencil - Vector2(0, 14), _pencil + Vector2(0, 14), look[0], look[1])


## A line of text on a plate at the lower edge
func _draw_hint(hint: String) -> void:
	var font := get_theme_default_font()
	var width := font.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
	var plate := Rect2(Vector2((size.x - width) * 0.5 - 12.0, size.y - 48.0), Vector2(width + 24.0, 32.0))
	draw_rect(plate, Color(0.08, 0.09, 0.12, 0.85))
	draw_string(font, plate.position + Vector2(12.0, 22.0), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.95, 0.94, 0.9))


# =============================================================================
# INPUT
# =============================================================================

func _gui_input(event: InputEvent) -> void:
	super(event)
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if event.double_click:
			_add_waypoint(map_to_world(event.position))
		else:
			map_clicked.emit(map_to_world(event.position))
	elif event is InputEventMouseMotion:
		cursor_world_pos = map_to_world(event.position)
		queue_redraw()
	elif is_drawing and event.is_action_pressed("ui_accept"):
		_add_waypoint(map_to_world(_pencil))
		accept_event()
	elif is_drawing and UIFocus.is_direction(event):
		# The pencil moves (_process), not the focus
		accept_event()


## Take the pencil up where the line goes on from: the last waypoint, or the
## start. The map has the focus for as long as it is in hand, and only then: it
## is so large that it would be in the way between the buttons beside it.
func take_pencil() -> void:
	is_drawing = true
	focus_mode = Control.FOCUS_ALL
	grab_focus()
	var last: Vector2 = waypoints.back() if not waypoints.is_empty() and not is_copied() else get_planned_route()[0]
	if not Rect2(Vector2.ZERO, size).grow(-40.0).has_point(world_to_map(last)):
		centre_on(last)
	_pencil = world_to_map(last).clamp(Vector2.ZERO, size)
	queue_redraw()


func put_pencil_down() -> void:
	if not is_drawing:
		return
	is_drawing = false
	focus_mode = Control.FOCUS_NONE
	queue_redraw()


## Is the map in the hands of somebody without a mouse (the pencil, the strip)?
func is_in_hand() -> bool:
	return is_drawing or (strip != null and strip.has_focus())


## Look closer (+1) or from further away (-1): at the pencil, or at the middle
func zoom_in_hand(step: int) -> void:
	zoom_at(_pencil if is_drawing else size * 0.5, pow(BUTTON_ZOOM, step))


func _process(delta: float) -> void:
	super(delta)
	if not is_drawing:
		return
	var push := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	if push == Vector2.ZERO:
		return
	# Not off the map; and at the edge of the view it is the map that moves
	var wanted := (_pencil + push * PENCIL_SPEED * delta).clamp(world_to_map(world_bounds_min), world_to_map(world_bounds_max))
	_pencil = wanted.clamp(Vector2.ZERO, size)
	if wanted != _pencil:
		scroll(wanted - _pencil)
	cursor_world_pos = map_to_world(_pencil)
	queue_redraw()


# =============================================================================
# WAYPOINT MANAGEMENT
# =============================================================================

func _add_waypoint(world_pos: Vector2) -> void:
	if is_copied():
		waypoints.clear()
		_copied.erase(active_leg)
	waypoints.append(world_pos)
	waypoint_placed.emit(world_pos)
	_redraw_route()


## Rub out the last mark of a line of one's own
func take_back() -> void:
	if not is_copied():
		remove_waypoint(waypoints.size() - 1)


func remove_waypoint(index: int) -> void:
	if index >= 0 and index < waypoints.size():
		waypoints.remove_at(index)
		waypoint_removed.emit(index)
		_redraw_route()


func clear_waypoints() -> void:
	waypoints.clear()
	_copied.erase(active_leg)
	_redraw_route()


## Clear both legs (a fresh plan)
func clear_all_waypoints() -> void:
	_ascent_waypoints.clear()
	_descent_waypoints.clear()
	_copied.clear()
	_redraw_route()


## Full route planning: two legs, one edited at a time
func set_full_route(enabled: bool) -> void:
	full_route = enabled
	if not enabled:
		set_active_leg(GameEnums.RunPhase.DESCENT)
	else:
		_redraw_route()


func set_active_leg(leg: GameEnums.RunPhase) -> void:
	active_leg = leg
	waypoints = _ascent_waypoints if leg == GameEnums.RunPhase.ASCENT else _descent_waypoints
	_redraw_route()


## Replace a leg's waypoints (copying a guidebook line onto the plan)
func set_waypoints(points: PackedVector3Array, leg: int = -1) -> void:
	var target := _leg_waypoints(leg)
	target.clear()
	_copied.erase(active_leg if leg < 0 else leg)
	for p in points:
		target.append(Vector2(p.x, p.z))
	_redraw_route()


## The same with a whole line from the guidebook: whoever then marks a waypoint
## begins a line of their own
func copy_line(points: PackedVector3Array, leg: int) -> void:
	set_waypoints(points, leg)
	_copied[leg] = true


## Is a leg's plan (default: of the leg being edited) the guidebook's line as it is?
func is_copied(leg: int = -1) -> bool:
	return _copied.has(active_leg if leg < 0 else leg)


## Guidebook lines to pencil on the map (summit to base), and which to bold
func set_guide_lines(lines: Array[Dictionary], highlighted: int = -1) -> void:
	guide_lines = lines
	highlighted_guide = highlighted
	_guide_paths.clear()
	_guide_dashes.clear()
	for line in lines:
		var path := MapSheet.from_above(line.get("points", PackedVector3Array()))
		_guide_paths.append(path)
		_guide_dashes.append(_cut_into_dashes(path))
	queue_redraw()


func set_highlighted_guide(index: int) -> void:
	highlighted_guide = index
	queue_redraw()


## A line as dashes that go on round its corners (pairs of points)
static func _cut_into_dashes(path: PackedVector2Array) -> PackedVector2Array:
	var pairs := PackedVector2Array()
	var phase := 0.0
	for i in range(path.size() - 1):
		var from := path[i]
		var length := from.distance_to(path[i + 1])
		var way := (path[i + 1] - from) / maxf(length, 0.001)
		var done := 0.0
		while done < length:
			var until := minf(done + (DASH - phase if phase < DASH else DASH + GAP - phase), length)
			if phase < DASH:
				pairs.append(from + way * done)
				pairs.append(from + way * until)
			phase = fmod(phase + until - done + 0.0001, DASH + GAP)
			done = until + 0.0001
	return pairs


func _redraw_route() -> void:
	queue_redraw()
	if strip != null:
		strip.queue_redraw()


func _leg_waypoints(leg: int) -> Array[Vector2]:
	if leg < 0:
		return waypoints
	return _ascent_waypoints if leg == GameEnums.RunPhase.ASCENT else _descent_waypoints


## The planned line for a leg (default: the leg being edited). Ascent runs
## high camp to summit, descent summit to base camp.
func get_planned_route(leg: int = -1) -> Array[Vector2]:
	var resolved := active_leg if leg < 0 else leg
	var route: Array[Vector2] = []
	if resolved == GameEnums.RunPhase.ASCENT:
		route.append(camp_position)
		route.append_array(_ascent_waypoints)
		route.append(summit_position)
	else:
		route.append(summit_position)
		route.append_array(_descent_waypoints)
		route.append(base_position)
	return route


func get_planned_route_3d(leg: int = -1) -> PackedVector3Array:
	var route := PackedVector3Array()

	for pos_2d in get_planned_route(leg):
		var height := 0.0
		if terrain_service:
			height = terrain_service.get_height_at(Vector3(pos_2d.x, 0, pos_2d.y))
		route.append(Vector3(pos_2d.x, height, pos_2d.y))

	return route


# =============================================================================
# QUERIES
# =============================================================================

func get_elevation_at(world_pos: Vector2) -> float:
	if terrain_service:
		return terrain_service.get_height_at(Vector3(world_pos.x, 0, world_pos.y))
	return 0.0


func get_slope_at(world_pos: Vector2) -> float:
	if terrain_service:
		return terrain_service.get_slope_at(Vector3(world_pos.x, 0, world_pos.y))
	return 0.0


func get_route_distance() -> float:
	var route := get_planned_route_3d()
	var total := 0.0

	for i in range(route.size() - 1):
		total += route[i].distance_to(route[i + 1])

	return total


func get_route_elevation_change() -> float:
	var route := get_planned_route_3d()
	if route.size() < 2:
		return 0.0

	return route[0].y - route[-1].y
