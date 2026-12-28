class_name MapSheet
extends Control
## The printed map itself (TopoMapGenerator), whole, in its own measure: a unit is
## a metre, and the corner of the control is the north-west corner of the
## mountain. MapPane moves and scales it.
##
## Areas are textures; lines and dots are drawn as lines, so that they are as thin
## and as sharp on a map held close as on one that shows the whole mountain.

## Metres to a pixel from which on the fine contour lines and the stones are left
## out: they would run together
const COARSE := 6.0
## A stone on the map, and a landmark (metres)
const STONE := 1.4
const LANDMARK := 3.6
const LABEL_SIZE := 11

## Slope-angle classes over the map
var shading: bool = false:
	set(value):
		shading = value
		queue_redraw()

var _map: TopoMapGenerator.TopoMapData = null
var _style: TopoMapGenerator = TopoMapGenerator.new()
var _paper: Texture2D = null
var _hazards: Texture2D = null
var _slopes: Texture2D = null
var _stones: PackedVector2Array = PackedVector2Array()
var _landmarks: PackedVector2Array = PackedVector2Array()
var _crevasses: PackedVector2Array = PackedVector2Array()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR


func show_map(map: TopoMapGenerator.TopoMapData) -> void:
	_map = map
	_paper = ImageTexture.create_from_image(map.paper) if map.paper != null else null
	_hazards = ImageTexture.create_from_image(map.hazards) if map.hazards != null else null
	_slopes = ImageTexture.create_from_image(map.slopes) if map.slopes != null else null
	size = map.extent()
	_stones = _dots(map.boulder_points, STONE)
	_landmarks = _dots(map.landmark_points, LANDMARK)
	_crevasses = PackedVector2Array()
	for line in map.crevasse_lines:
		for i in range(line.size() - 1):
			_crevasses.append(line[i])
			_crevasses.append(line[i + 1])
	queue_redraw()


## How large a metre is on the screen has changed
func set_pixels_per_metre(pixels: float) -> void:
	if not is_equal_approx(scale.x, pixels):
		scale = Vector2.ONE * pixels
		queue_redraw()


## A short stroke for every point
func _dots(points: PackedVector2Array, across: float) -> PackedVector2Array:
	var strokes := PackedVector2Array()
	strokes.resize(points.size() * 2)
	for i in range(points.size()):
		strokes[i * 2] = points[i] - Vector2(across * 0.5, 0.0)
		strokes[i * 2 + 1] = points[i] + Vector2(across * 0.5, 0.0)
	return strokes


func _draw() -> void:
	if _map == null or _paper == null:
		return
	var whole := Rect2(Vector2.ZERO, size)
	draw_texture_rect(_paper, whole, false)
	draw_texture_rect(_hazards, whole, false)
	if shading:
		draw_texture_rect(_slopes, whole, false)
	var pixel := 1.0 / maxf(scale.x, 0.001)
	if pixel < COARSE:
		_ink(_map.minor_lines, _style.minor_contour_color, 1)
	_ink(_map.major_lines, _style.major_contour_color, 2 if pixel < COARSE else 1)
	_ink(_crevasses, _style.crevasse_color, 2)
	if pixel < COARSE:
		_ink(_stones, _style.boulder_color, 2)
		_ink(_landmarks, _style.boulder_color, 4)
		_print_labels(pixel)


## Lines of the mountain (pairs of points, world xz)
func _ink(pairs: PackedVector2Array, color: Color, pixels: float) -> void:
	ink(self, pairs, color, pixels, Transform2D(0.0, -_map.bounds_min), scale.x)


## Lines as many pixels wide on any canvas item, whatever the scale: a line that
## the graphics card draws is always one pixel of the screen, so it is drawn
## beside itself. to_canvas: from the points to the item; held_at: how large a
## unit of the item is on the screen
static func ink(on: CanvasItem, pairs: PackedVector2Array, color: Color, pixels: float, to_canvas: Transform2D, held_at: float = 1.0) -> void:
	if pairs.size() < 2:
		return
	# (a browser page may be drawn finer or coarser than the game is laid out)
	var fine := held_at * maxf(on.get_viewport().get_final_transform().get_scale().x, 0.5)
	var strokes := maxi(roundi(pixels * fine / maxf(held_at, 0.001)), 1)
	for i in range(strokes):
		var aside := (float(i) - float(strokes - 1) * 0.5) / maxf(fine, 0.001)
		on.draw_set_transform_matrix(to_canvas.translated(Vector2(aside, aside)))
		on.draw_multiline(pairs, color)
	on.draw_set_transform_matrix(Transform2D.IDENTITY)


## A way over the mountain (world xz) on any canvas item, so many pixels wide.
## to_canvas: from the mountain to the item (MapPane.to_screen, MapStrip.to_screen)
static func draw_way(on: CanvasItem, way: PackedVector2Array, color: Color, pixels: float, to_canvas: Transform2D) -> void:
	if way.size() < 2:
		return
	on.draw_set_transform_matrix(to_canvas)
	on.draw_polyline(way, color, pixels / maxf(to_canvas.get_scale().x, 0.0001), true)
	on.draw_set_transform_matrix(Transform2D.IDENTITY)


## A line of the world seen from above. known: what is there of it already, for a
## path that grows while one looks at it
static func from_above(line: PackedVector3Array, known: PackedVector2Array = PackedVector2Array()) -> PackedVector2Array:
	var way := known if known.size() <= line.size() else PackedVector2Array()
	for i in range(way.size(), line.size()):
		way.append(Vector2(line[i].x, line[i].z))
	return way


## The heights of the bold lines, upright and as large at every scale
func _print_labels(pixel: float) -> void:
	var font := get_theme_default_font()
	var ink := Color(_style.major_contour_color, 1.0)
	for label in _map.labels:
		draw_set_transform(Vector2(label.x, label.y) - _map.bounds_min, 0.0, Vector2.ONE * pixel)
		var text := "%d" % roundi(label.z)
		draw_string_outline(font, Vector2(-14.0, 4.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_SIZE, 4, Color(_style.paper_color, 0.85))
		draw_string(font, Vector2(-14.0, 4.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_SIZE, ink)
	draw_set_transform(Vector2.ZERO)
