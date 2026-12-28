class_name TopoMapDisplay
extends Control
## Interactive topo map display for route planning
## Shows terrain, hazards, and allows route drawing
##
## Design Philosophy:
## - Physical map feel (paper texture, fold lines)
## - Clear hazard visualization
## - Intuitive route drawing
## - Information degrades with weather (optional)

# =============================================================================
# SIGNALS
# =============================================================================

signal map_clicked(world_position: Vector2)
signal map_dragged(from_world: Vector2, to_world: Vector2)
signal zoom_changed(zoom_level: float)
signal waypoint_placed(world_position: Vector2)
signal waypoint_removed(index: int)

# =============================================================================
# CONFIGURATION
# =============================================================================

@export_group("Display")
## Base map resolution
@export var map_resolution: Vector2i = Vector2i(1024, 1024)
## Minimum zoom level
@export var min_zoom: float = 0.5
## Maximum zoom level
@export var max_zoom: float = 3.0
## Zoom step per scroll
@export var zoom_step: float = 0.1

@export_group("Colors")
## Summit marker color
@export var summit_color: Color = Color(0.9, 0.3, 0.2, 1.0)
## Base/safety marker color
@export var base_color: Color = Color(0.2, 0.7, 0.3, 1.0)
## Planned route color
@export var route_color: Color = Color(0.2, 0.4, 0.9, 0.8)
## Waypoint color
@export var waypoint_color: Color = Color(0.9, 0.8, 0.2, 1.0)
## Selection highlight color
@export var selection_color: Color = Color(1.0, 1.0, 1.0, 0.3)

@export_group("Overlays")
## Show slope-angle shading (30/35/40/45 deg classes)
@export var show_slope_shading: bool = true
## Show cliff hazards
@export var show_cliff_zones: bool = true
## Show exit zones
@export var show_exit_zones: bool = true
## Show rope-required zones
@export var show_rope_zones: bool = true

# =============================================================================
# STATE
# =============================================================================

## Current zoom level
var zoom: float = 1.0

## Pan offset (in map pixels)
var pan_offset: Vector2 = Vector2.ZERO

## Is currently panning
var is_panning: bool = false

## Pan start position
var pan_start: Vector2 = Vector2.ZERO

## Topo map data
var map_data: TopoMapGenerator.TopoMapData

## Map bounds in world coordinates
var world_bounds_min: Vector2 = Vector2.ZERO
var world_bounds_max: Vector2 = Vector2(1000, 1000)

## Rendered map textures
var base_map_texture: ImageTexture
var slope_overlay_texture: ImageTexture
var hazard_overlay_texture: ImageTexture
var route_overlay_texture: ImageTexture

## Placed waypoints of the leg being edited (world coordinates)
var waypoints: Array[Vector2] = []

## Full route: waypoints for each leg (the active leg's array is `waypoints`)
var full_route: bool = false
var active_leg: GameEnums.RunPhase = GameEnums.RunPhase.DESCENT
var _ascent_waypoints: Array[Vector2] = []
var _descent_waypoints: Array[Vector2] = []

## Guidebook lines pencilled on the map: {"points": PackedVector3Array, "color": Color}
var guide_lines: Array[Dictionary] = []
## Index of the guidebook line being read (drawn bold), -1 = none
var highlighted_guide: int = -1
var guide_overlay_texture: ImageTexture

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

## How fast the pencil moves (pixels a second), and how much LB and RB zoom
const PENCIL_SPEED := 420.0
const PENCIL_ZOOM := 0.25
## What to do, shown on the map meanwhile
const PENCIL_HINT := "Arrows, D-pad or left stick move the pencil  ·  {choose} marks a waypoint  ·  {page} zoom  ·  {back} when done"

## Terrain service reference
var terrain_service: TerrainService

## Topo generator
var topo_generator: TopoMapGenerator


# =============================================================================
# INITIALIZATION
# =============================================================================

func _ready() -> void:
	topo_generator = TopoMapGenerator.new()
	waypoints = _descent_waypoints

	ServiceLocator.get_service_async("TerrainService", func(t):
		terrain_service = t
		# Regenerate whenever new terrain is loaded (e.g. different mountain)
		if not terrain_service.terrain_loaded.is_connected(_on_terrain_loaded):
			terrain_service.terrain_loaded.connect(_on_terrain_loaded)
		_generate_map()
	)

	# Enable input processing
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_exited.connect(put_pencil_down)


func _on_terrain_loaded(_mountain_id: String) -> void:
	# Waypoints and guide lines belong to the previous mountain's map
	_ascent_waypoints.clear()
	_descent_waypoints.clear()
	waypoints = _descent_waypoints if active_leg == GameEnums.RunPhase.DESCENT else _ascent_waypoints
	guide_lines.clear()
	highlighted_guide = -1
	_generate_map()


func _generate_map() -> void:
	if terrain_service == null:
		return

	# Get terrain bounds
	var bounds_min: Vector3 = terrain_service.terrain_bounds_min
	var bounds_max: Vector3 = terrain_service.terrain_bounds_max
	world_bounds_min = Vector2(bounds_min.x, bounds_min.z)
	world_bounds_max = Vector2(bounds_max.x, bounds_max.z)

	# Set summit and base: the terrain's real start plateau and base camp when
	# it provides them, otherwise the top and bottom edges of the map
	summit_position = Vector2(
		(world_bounds_min.x + world_bounds_max.x) / 2,
		world_bounds_min.y  # Top of map
	)
	base_position = Vector2(
		(world_bounds_min.x + world_bounds_max.x) / 2,
		world_bounds_max.y  # Bottom of map
	)
	var start_3d: Vector3 = terrain_service.start_position
	if start_3d != Vector3.ZERO:
		summit_position = Vector2(start_3d.x, start_3d.z)
	var goal_3d: Vector3 = terrain_service.goal_position
	if goal_3d != Vector3.ZERO:
		base_position = Vector2(goal_3d.x, goal_3d.z)
	var camp_3d := HighCamp.place_on(terrain_service)
	camp_position = Vector2(camp_3d.x, camp_3d.z) if camp_3d != Vector3.ZERO else base_position

	# Map data and base image are generated once per terrain load and shared
	# with the physical, pause and replay maps
	map_data = topo_generator.get_terrain_map(terrain_service)
	var base_image := topo_generator.get_terrain_image(terrain_service, map_resolution)
	base_map_texture = ImageTexture.create_from_image(base_image)

	# Generate overlays
	_generate_slope_overlay()
	_generate_hazard_overlay()

	# Initial route overlay (empty)
	_update_guide_overlay()
	_update_route_overlay()

	queue_redraw()


## Slope-angle classes, as avalanche maps print them (lower bound, colour)
const SLOPE_CLASSES := [
	{"min": 30.0, "color": Color(1.0, 0.9, 0.2), "label": "30°"},
	{"min": 35.0, "color": Color(1.0, 0.58, 0.1), "label": "35°"},
	{"min": 40.0, "color": Color(0.92, 0.18, 0.12), "label": "40°"},
	{"min": 45.0, "color": Color(0.58, 0.25, 0.78), "label": "45°+"},
]


func _generate_slope_overlay() -> void:
	if terrain_service == null:
		return

	# One pixel per terrain cell, read straight from the analysed cells; _draw()
	# stretches the texture over the map rect (chunk bounds == terrain bounds)
	var chunks: Dictionary = terrain_service.get_all_chunks()
	if chunks.is_empty():
		slope_overlay_texture = null
		return

	var first: TerrainChunk = chunks.values()[0]
	var cell_size: float = first.cell_size
	var cells_x := maxi(int(round((world_bounds_max.x - world_bounds_min.x) / cell_size)), 1)
	var cells_z := maxi(int(round((world_bounds_max.y - world_bounds_min.y) / cell_size)), 1)

	var image := Image.create(cells_x, cells_z, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))

	for chunk in chunks.values():
		var origin_x := int(round((chunk.world_origin.x - world_bounds_min.x) / cell_size))
		var origin_z := int(round((chunk.world_origin.z - world_bounds_min.y) / cell_size))
		var resolution: int = chunk.resolution
		var cells: Array[Array] = chunk.cells

		for x in range(resolution):
			var px := origin_x + x
			if px < 0 or px >= cells_x:
				continue
			var column: Array = cells[x]
			for z in range(resolution):
				var pz := origin_z + z
				if pz < 0 or pz >= cells_z:
					continue
				var cell: TerrainCell = column[z]
				var color := _get_slope_color(cell.slope_angle)
				if color.a > 0.0:
					image.set_pixel(px, pz, color)

	slope_overlay_texture = ImageTexture.create_from_image(image)


## The slope-angle class colour of a slope (transparent under 30 deg)
func _get_slope_color(slope_angle: float) -> Color:
	var color := Color(0, 0, 0, 0)
	for band in SLOPE_CLASSES:
		if slope_angle >= float(band.min):
			color = Color(band.color, 0.32)
	return color


func _generate_hazard_overlay() -> void:
	var image := Image.create(map_resolution.x, map_resolution.y, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))

	if map_data == null:
		hazard_overlay_texture = ImageTexture.create_from_image(image)
		return

	var scale := Vector2(
		map_resolution.x / (world_bounds_max.x - world_bounds_min.x),
		map_resolution.y / (world_bounds_max.y - world_bounds_min.y)
	)

	# Draw cliff zones
	if show_cliff_zones:
		for zone in map_data.cliff_zones:
			if zone.size() >= 3:
				var center := Vector2.ZERO
				for point in zone:
					center += point
				center /= zone.size()

				var img_pos := _world_to_image(center)
				topo_generator.draw_marker(image, img_pos, topo_generator.cliff_color, 6)

	# Draw exit zones
	if show_exit_zones:
		for exit_pos in map_data.exit_zones:
			var img_pos := _world_to_image(exit_pos)
			topo_generator.draw_marker(image, img_pos, topo_generator.exit_zone_color, 4)

	# Draw rope-required zones
	if show_rope_zones:
		for marker in map_data.hazard_markers:
			if marker.get("type") == "rope_required":
				var pos: Vector2 = marker.get("position", Vector2.ZERO)
				var img_pos := _world_to_image(pos)
				topo_generator.draw_marker(image, img_pos, Color(0.6, 0.3, 0.8, 0.7), 5)

	hazard_overlay_texture = ImageTexture.create_from_image(image)


func _update_route_overlay() -> void:
	var image := Image.create(map_resolution.x, map_resolution.y, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))

	# Full route: the other leg in pencil, faint
	if full_route:
		var other := GameEnums.RunPhase.ASCENT if active_leg == GameEnums.RunPhase.DESCENT else GameEnums.RunPhase.DESCENT
		var other_points := get_planned_route(other)
		var faint := Color(route_color.r, route_color.g, route_color.b, 0.3)
		for i in range(other_points.size() - 1):
			topo_generator.draw_line(image, _world_to_image(other_points[i]), _world_to_image(other_points[i + 1]), faint, 2)

	# Draw route through waypoints
	var route_points := get_planned_route()

	if route_points.size() >= 2:
		for i in range(route_points.size() - 1):
			var p1 := _world_to_image(route_points[i])
			var p2 := _world_to_image(route_points[i + 1])
			topo_generator.draw_line(image, p1, p2, route_color, 3)

	# Draw waypoints (a line copied from the guidebook has many: small dots)
	var marker_size := 8 if waypoints.size() <= 12 else 4
	for i in range(waypoints.size()):
		var img_pos := _world_to_image(waypoints[i])
		_draw_waypoint(image, img_pos, waypoint_color, i + 1, marker_size)

	# Draw summit marker
	var summit_img := _world_to_image(summit_position)
	_draw_endpoint(image, summit_img, summit_color, "S")

	# Draw base marker
	var base_img := _world_to_image(base_position)
	_draw_endpoint(image, base_img, base_color, "B")
	if full_route:
		_draw_endpoint(image, _world_to_image(camp_position), base_color, "C")

	route_overlay_texture = ImageTexture.create_from_image(image)
	queue_redraw()


## Guidebook lines in map ink, dashed; the line being read is solid and bold
func _update_guide_overlay() -> void:
	if guide_lines.is_empty():
		guide_overlay_texture = null
		queue_redraw()
		return
	var image := Image.create(map_resolution.x, map_resolution.y, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for i in range(guide_lines.size()):
		if i == highlighted_guide:
			continue
		var faded: Color = guide_lines[i].get("color", Color.BLACK)
		faded.a = 0.55
		_draw_polyline_image(image, guide_lines[i].get("points", PackedVector3Array()), faded, 2, true)
	if highlighted_guide >= 0 and highlighted_guide < guide_lines.size():
		var bold: Color = guide_lines[highlighted_guide].get("color", Color.BLACK)
		_draw_polyline_image(image, guide_lines[highlighted_guide].get("points", PackedVector3Array()), bold, 4, false)
	guide_overlay_texture = ImageTexture.create_from_image(image)
	queue_redraw()


func _draw_polyline_image(image: Image, points: PackedVector3Array, color: Color, width: int, dashed: bool) -> void:
	var carry := 0.0
	for i in range(points.size() - 1):
		var a := Vector2(_world_to_image(Vector2(points[i].x, points[i].z)))
		var b := Vector2(_world_to_image(Vector2(points[i + 1].x, points[i + 1].z)))
		if not dashed:
			topo_generator.draw_line(image, Vector2i(a), Vector2i(b), color, width)
			continue
		# 9 px dash, 6 px gap, continuing across segments
		var length := a.distance_to(b)
		var t := 0.0
		while t < length:
			var phase := fmod(carry + t, 15.0)
			var run := (9.0 - phase) if phase < 9.0 else (15.0 - phase)
			var end_t := minf(length, t + run)
			if phase < 9.0:
				topo_generator.draw_line(image, Vector2i(a.lerp(b, t / length)), Vector2i(a.lerp(b, end_t / length)), color, width)
			t = end_t + 0.001
		carry = fmod(carry + length, 15.0)


func _draw_waypoint(image: Image, pos: Vector2i, color: Color, _number: int, size: int = 8) -> void:
	# Draw circle
	for dx in range(-size, size + 1):
		for dy in range(-size, size + 1):
			if dx * dx + dy * dy <= size * size:
				var px := pos.x + dx
				var py := pos.y + dy
				if px >= 0 and px < image.get_width() and py >= 0 and py < image.get_height():
					# Border
					if dx * dx + dy * dy >= (size - 2) * (size - 2):
						image.set_pixel(px, py, Color(0, 0, 0, 1))
					else:
						image.set_pixel(px, py, color)


func _draw_endpoint(image: Image, pos: Vector2i, color: Color, label: String) -> void:
	# Draw larger marker for start/end
	var size := 10
	for dx in range(-size, size + 1):
		for dy in range(-size, size + 1):
			if dx * dx + dy * dy <= size * size:
				var px := pos.x + dx
				var py := pos.y + dy
				if px >= 0 and px < image.get_width() and py >= 0 and py < image.get_height():
					if dx * dx + dy * dy >= (size - 2) * (size - 2):
						image.set_pixel(px, py, Color(0, 0, 0, 1))
					else:
						image.set_pixel(px, py, color)


# =============================================================================
# DRAWING
# =============================================================================

func _draw() -> void:
	# Calculate display rect with zoom and pan
	var map_size := Vector2(map_resolution) * zoom
	var display_rect := Rect2(
		(size - map_size) / 2 + pan_offset,
		map_size
	)

	# Draw base map
	if base_map_texture:
		draw_texture_rect(base_map_texture, display_rect, false)

	# Draw slope overlay
	if show_slope_shading and slope_overlay_texture:
		draw_texture_rect(slope_overlay_texture, display_rect, false)

	# Draw hazard overlay
	if hazard_overlay_texture:
		draw_texture_rect(hazard_overlay_texture, display_rect, false)

	# Guidebook lines (under your own pencilled line)
	if guide_overlay_texture:
		draw_texture_rect(guide_overlay_texture, display_rect, false)

	# Draw route overlay
	if route_overlay_texture:
		draw_texture_rect(route_overlay_texture, display_rect, false)

	# Draw cursor position indicator
	if get_global_rect().has_point(get_global_mouse_position()):
		var cursor_screen := _world_to_screen(cursor_world_pos)
		draw_circle(cursor_screen, 5, Color(1, 1, 1, 0.5))

	if is_drawing:
		_draw_pencil()


## The pencil, and what to press; a frame shows that the map is in use
func _draw_pencil() -> void:
	draw_rect(Rect2(Vector2.ZERO, size).grow(-2.0), Color(1, 1, 1, 0.8), false, 2.0)
	var font := get_theme_default_font()
	var hint := ControlsMap.fill(PENCIL_HINT)
	var width := font.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
	var plate := Rect2(Vector2((size.x - width) * 0.5 - 12.0, size.y - 48.0), Vector2(width + 24.0, 32.0))
	draw_rect(plate, Color(0.08, 0.09, 0.12, 0.85))
	draw_string(font, plate.position + Vector2(12.0, 22.0), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.95, 0.94, 0.9))
	for look: Array in [[Color(0, 0, 0, 0.8), 5.0], [Color(1, 1, 1), 2.0]]:
		draw_line(_pencil - Vector2(14, 0), _pencil + Vector2(14, 0), look[0], look[1])
		draw_line(_pencil - Vector2(0, 14), _pencil + Vector2(0, 14), look[0], look[1])


# =============================================================================
# INPUT
# =============================================================================

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		_handle_mouse_button(event)
	elif event is InputEventMouseMotion:
		_handle_mouse_motion(event)
	elif is_drawing and event.is_action_pressed("ui_accept"):
		_add_waypoint(_screen_to_world(_pencil))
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
	var last: Vector2 = waypoints.back() if not waypoints.is_empty() else get_planned_route()[0]
	_pencil = _world_to_screen(last).clamp(Vector2.ZERO, size)
	queue_redraw()


func put_pencil_down() -> void:
	if not is_drawing:
		return
	is_drawing = false
	focus_mode = Control.FOCUS_NONE
	queue_redraw()


func zoom_at_pencil(step: int) -> void:
	_zoom_at(_pencil, step * PENCIL_ZOOM)


func _process(delta: float) -> void:
	if not is_drawing:
		return
	var push := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	if push == Vector2.ZERO:
		return
	# Not off the map; and at the edge of the view it is the map that moves
	var map_size := Vector2(map_resolution) * zoom
	var corner := (size - map_size) / 2 + pan_offset
	var wanted := (_pencil + push * PENCIL_SPEED * delta).clamp(corner, corner + map_size)
	_pencil = wanted.clamp(Vector2.ZERO, size)
	pan_offset -= wanted - _pencil
	cursor_world_pos = _screen_to_world(_pencil)
	queue_redraw()


func _handle_mouse_button(event: InputEventMouseButton) -> void:
	var local_pos := event.position

	if event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			var world_pos := _screen_to_world(local_pos)
			if event.double_click:
				# Double click to place waypoint
				_add_waypoint(world_pos)
			else:
				map_clicked.emit(world_pos)

	elif event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			# Start panning
			is_panning = true
			pan_start = local_pos
		else:
			is_panning = false

	elif event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		# In a browser a trackpad sends many small turns of a wheel, each of
		# which says how small it is (a notch of a real wheel is 3)
		var step := zoom_step * (minf(event.factor * 0.5, 1.0) if OS.has_feature("web") else 1.0)
		_zoom_at(local_pos, step if event.button_index == MOUSE_BUTTON_WHEEL_UP else -step)


func _handle_mouse_motion(event: InputEventMouseMotion) -> void:
	var local_pos := event.position
	cursor_world_pos = _screen_to_world(local_pos)

	if is_panning:
		var delta := local_pos - pan_start
		pan_offset += delta
		pan_start = local_pos
		queue_redraw()


func _zoom_at(screen_pos: Vector2, delta: float) -> void:
	var old_zoom := zoom
	zoom = clampf(zoom + delta, min_zoom, max_zoom)

	if zoom != old_zoom:
		# Adjust pan to zoom toward mouse position
		var center := size / 2 + pan_offset
		var offset := screen_pos - center
		pan_offset -= offset * (zoom / old_zoom - 1.0)

		zoom_changed.emit(zoom)
		queue_redraw()


# =============================================================================
# WAYPOINT MANAGEMENT
# =============================================================================

func _add_waypoint(world_pos: Vector2) -> void:
	waypoints.append(world_pos)
	waypoint_placed.emit(world_pos)
	_update_route_overlay()


func remove_waypoint(index: int) -> void:
	if index >= 0 and index < waypoints.size():
		waypoints.remove_at(index)
		waypoint_removed.emit(index)
		_update_route_overlay()


func clear_waypoints() -> void:
	waypoints.clear()
	_update_route_overlay()


## Clear both legs (a fresh plan)
func clear_all_waypoints() -> void:
	_ascent_waypoints.clear()
	_descent_waypoints.clear()
	_update_route_overlay()


## Full route planning: two legs, one edited at a time
func set_full_route(enabled: bool) -> void:
	full_route = enabled
	if not enabled:
		set_active_leg(GameEnums.RunPhase.DESCENT)
	else:
		_update_route_overlay()


func set_active_leg(leg: GameEnums.RunPhase) -> void:
	active_leg = leg
	waypoints = _ascent_waypoints if leg == GameEnums.RunPhase.ASCENT else _descent_waypoints
	_update_route_overlay()


## Replace a leg's waypoints (copying a guidebook line onto the plan)
func set_waypoints(points: PackedVector3Array, leg: int = -1) -> void:
	var target := _leg_waypoints(leg)
	target.clear()
	for p in points:
		target.append(Vector2(p.x, p.z))
	_update_route_overlay()


## Guidebook lines to pencil on the map (summit to base), and which to bold
func set_guide_lines(lines: Array[Dictionary], highlighted: int = -1) -> void:
	guide_lines = lines
	highlighted_guide = highlighted
	_update_guide_overlay()


func set_highlighted_guide(index: int) -> void:
	highlighted_guide = index
	_update_guide_overlay()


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
# COORDINATE CONVERSION
# =============================================================================

func _world_to_image(world_pos: Vector2) -> Vector2i:
	var normalized := (world_pos - world_bounds_min) / (world_bounds_max - world_bounds_min)
	return Vector2i(
		int(normalized.x * map_resolution.x),
		int(normalized.y * map_resolution.y)
	)


func _image_to_world(image_pos: Vector2i) -> Vector2:
	var normalized := Vector2(image_pos) / Vector2(map_resolution)
	return world_bounds_min + normalized * (world_bounds_max - world_bounds_min)


func _world_to_screen(world_pos: Vector2) -> Vector2:
	var image_pos := Vector2(_world_to_image(world_pos))
	var map_size := Vector2(map_resolution) * zoom
	var display_offset := (size - map_size) / 2 + pan_offset
	return display_offset + image_pos * zoom


func _screen_to_world(screen_pos: Vector2) -> Vector2:
	var map_size := Vector2(map_resolution) * zoom
	var display_offset := (size - map_size) / 2 + pan_offset
	var image_pos := (screen_pos - display_offset) / zoom
	return _image_to_world(Vector2i(image_pos))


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
