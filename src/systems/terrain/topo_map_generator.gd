class_name TopoMapGenerator
extends RefCounted
## Prints the topographic map of a mountain: contour lines, woodland, ice, rock
## and the slope-angle classes, for every display that shows one (the plan, the
## map in the hands, the map check and the replay).
##
## One map is printed per mountain and day and shared by all of them. It is made
## a little at a time (go_on(), which RouteSurveyor calls while the game runs);
## get_terrain_map() finishes it in one piece for whoever cannot wait.
##
## What is an area on the map (woodland, a glacier, the steep) is an image with a
## pixel for every 4 m; what is a line or a dot is kept as points in the world and
## drawn by MapSheet, as sharp as the screen is at any size. The mountain keeps
## its true shape: a pixel is as long as it is wide.

# =============================================================================
# CONFIGURATION
# =============================================================================

## Between two contour lines, and between two bold ones (metres). On a slope of
## 35 degrees that is a line every 36 m, on a mountain of 1350 m eleven bold ones.
var minor_contour_interval: float = 25.0
var major_contour_interval: float = 125.0

## Metres between two samples of the ground, and so of a pixel of the images
const STEP := 4.0

## Boulders at least this big (metres) are printed as landmarks
const LANDMARK_SIZE := 4.2

var paper_color: Color = Color(0.95, 0.93, 0.88)
var major_contour_color: Color = Color(0.4, 0.3, 0.2, 0.9)
var minor_contour_color: Color = Color(0.5, 0.4, 0.3, 0.55)

## Cliffs, ground that wants a rope, and flat places to come to rest
var cliff_color: Color = Color(0.72, 0.17, 0.15, 0.62)
var rope_color: Color = Color(0.72, 0.3, 0.2, 0.26)
var exit_zone_color: Color = Color(0.2, 0.7, 0.3, 0.24)

## Woodland (pale green, printed under the contours) and boulders (dark stipple)
var woodland_color: Color = Color(0.7, 0.82, 0.58)
var boulder_color: Color = Color(0.36, 0.31, 0.26)

## Glacier (pale blue, under the contours) and its open crevasses (blue strokes)
var glacier_color: Color = Color(0.8, 0.88, 0.96)
var crevasse_color: Color = Color(0.25, 0.45, 0.72)

## Slope-angle classes, as avalanche maps print them (lower bound, colour)
const SLOPE_CLASSES := [
	{"min": 30.0, "color": Color(1.0, 0.9, 0.2), "label": "30°"},
	{"min": 35.0, "color": Color(1.0, 0.58, 0.1), "label": "35°"},
	{"min": 40.0, "color": Color(0.92, 0.18, 0.12), "label": "40°"},
	{"min": 45.0, "color": Color(0.58, 0.25, 0.78), "label": "45°+"},
]
const SLOPE_SHADE := 0.32
## A slope is measured over so many squares: 12 m, about what a slab needs
const SLOPE_SPAN := 3.0

## How good a flat place has to be to get a tint (TerrainCell.exit_zone_quality)
const GOOD_EXIT := 0.5

const NEVER := 1 << 62

# =============================================================================
# THE MAP
# =============================================================================

class TopoMapData:
	extends RefCounted
	## World xz of the corners of the sheet
	var bounds_min: Vector2 = Vector2.ZERO
	var bounds_max: Vector2 = Vector2.ZERO
	var elevation_range: Vector2 = Vector2.ZERO  # min, max
	## Samples of the ground (x, z): the size of the images
	var sample_count: Vector2i = Vector2i.ZERO

	## Contour lines (world xz), as pairs of points
	var minor_lines: PackedVector2Array = PackedVector2Array()
	var major_lines: PackedVector2Array = PackedVector2Array()
	## Where bold lines are numbered: world x and z, and the elevation
	var labels: PackedVector3Array = PackedVector3Array()

	## Trees and big boulders from TerrainScatter (world xz)
	var tree_points: PackedVector2Array = PackedVector2Array()
	var boulder_points: PackedVector2Array = PackedVector2Array()
	## Those of them that are landmarks: blocks one can steer by
	var landmark_points: PackedVector2Array = PackedVector2Array()
	## Glacier coverage samples and open crevasse lines (world xz)
	var glacier_points: PackedVector2Array = PackedVector2Array()
	var crevasse_lines: Array[PackedVector2Array] = []

	## The areas: paper, ice and woodland; cliffs, rope and rests (with alpha);
	## slope-angle classes (with alpha)
	var paper: Image = null
	var hazards: Image = null
	var slopes: Image = null

	func extent() -> Vector2:
		return bounds_max - bounds_min


# =============================================================================
# SHARED MAP
# =============================================================================

## The map of the mountain and the day it was made for, printed or being printed
static var _key: String = ""
static var _printing: Printing = null

## The whole map in one picture, by size
static var _pictures: Dictionary = {}


## Go on with the map of the loaded mountain until this time
## (Time.get_ticks_usec). True when it is printed.
func go_on(terrain_service: TerrainService, until_usec: int) -> bool:
	var key := _key_of(terrain_service)
	if _printing == null or _key != key:
		_printing = Printing.new()
		_printing.begin(self, terrain_service)
		_pictures.clear()
		_key = key
	return _printing.step(until_usec)


## Is the map of the mountain, as it lies there today, printed?
func is_printed(terrain_service: TerrainService) -> bool:
	return _printing != null and _printing.is_done() and _key == _key_of(terrain_service)


## How much of it is (0-1)
func get_progress(terrain_service: TerrainService) -> float:
	return _printing.get_progress() if _printing != null and _key == _key_of(terrain_service) else 0.0


## The map of the loaded mountain; what is still missing is printed now
func get_terrain_map(terrain_service: TerrainService) -> TopoMapData:
	go_on(terrain_service, NEVER)
	return _printing.map


## The whole map in one picture of this many pixels
func get_terrain_image(terrain_service: TerrainService, resolution: Vector2i) -> Image:
	var map := get_terrain_map(terrain_service)
	if not _pictures.has(resolution):
		_pictures[resolution] = render_to_image(map, resolution)
	return _pictures[resolution]


## (A new day on the mountain is a new map: what an avalanche had changed on the
## one before is gone)
func _key_of(terrain_service: TerrainService) -> String:
	return "%d:%s#%d/%.2f/%.2f" % [
		terrain_service.get_instance_id(), terrain_service.current_mountain, terrain_service.fresh_serial,
		minor_contour_interval, major_contour_interval,
	]


# =============================================================================
# PRINTING
# =============================================================================

## One map in the making: begin(), then step() until it says done
class Printing:
	extends RefCounted
	var map: TopoMapData = TopoMapData.new()

	var _style: TopoMapGenerator = null
	var _terrain: TerrainService = null
	var _steps: Array[Callable] = []
	var _step_count: int = 1

	## The ground as it was when this began, a sample for every STEP metres
	var _heights: PackedFloat32Array = PackedFloat32Array()
	var _stride: int = 2
	var _across: int = 0
	var _origin: Vector2 = Vector2.ZERO
	var _width: int = 0
	var _depth: int = 0
	## How many rows are traced, and how many looked at for rock
	var _row: int = 0
	var _rock_row: int = 0

	## A pixel each, as the images hold them: red in the lowest byte
	var _paper: PackedInt32Array = PackedInt32Array()
	var _hazards: PackedInt32Array = PackedInt32Array()
	var _slopes: PackedInt32Array = PackedInt32Array()

	## The whole map in one picture, and how many points of its lines are on it
	var _picture: Image = null
	var _drawn: int = 0

	func begin(style: TopoMapGenerator, terrain: TerrainService) -> void:
		_style = style
		_terrain = terrain
		var grid := terrain.grid
		if grid == null:
			return
		var low := terrain.terrain_bounds_min
		var high := terrain.terrain_bounds_max
		map.bounds_min = Vector2(low.x, low.z)
		map.bounds_max = Vector2(high.x, high.z)
		map.elevation_range = Vector2(low.y, high.y)
		_heights = grid.heights.duplicate()
		_stride = maxi(roundi(STEP / grid.cell_size), 1)
		_across = grid.width
		_origin = grid.origin
		_width = grid.width / _stride
		_depth = grid.depth / _stride
		map.sample_count = Vector2i(_width, _depth)
		_steps = [_lay_paper, _print_ice, _print_woods, _trace, _print_rocks, _print_boulders, _print_landmarks, _print_crevasses, _finish, _take_picture]
		_step_count = _steps.size()

	func is_done() -> bool:
		return _steps.is_empty()

	func get_progress() -> float:
		# (Tracing the lines is nearly all of it)
		return float(_row) / float(maxi(_depth, 1)) if not is_done() else 1.0

	func step(until_usec: int) -> bool:
		while not _steps.is_empty():
			if _steps[0].call(until_usec):
				_steps.pop_front()
			if Time.get_ticks_usec() >= until_usec:
				break
		return _steps.is_empty()

	func _lay_paper(_until: int) -> bool:
		_paper.resize(_width * _depth)
		_paper.fill(_style.paper_color.to_abgr32())
		_hazards.resize(_width * _depth)
		_slopes.resize(_width * _depth)
		return true

	## The glacier: a node of the overview covers 2 x 2 pixels
	func _print_ice(_until: int) -> bool:
		var overview := _terrain.overview
		if _terrain.glacier == null or overview == null:
			return true
		var colour := _style.glacier_color.to_abgr32()
		var each := roundi(overview.step / STEP)
		var node := overview.glacier.find(1)
		while node >= 0:
			var at := overview.position_of(node)
			map.glacier_points.append(Vector2(at.x, at.z))
			_fill(_paper, (node % overview.width) * each, (node / overview.width) * each, each, colour)
			node = overview.glacier.find(1, node + 1)
		return true

	## Each tree colours the 4 m it stands in
	func _print_woods(_until: int) -> bool:
		map.tree_points = ForestMap.of(_terrain).trees
		var colour := _style.woodland_color.to_abgr32()
		for tree in map.tree_points:
			var x := int((tree.x - _origin.x) / STEP)
			var z := int((tree.y - _origin.y) / STEP)
			if x >= 0 and z >= 0 and x < _width and z < _depth:
				_paper[z * _width + x] = colour
		return true

	func _fill(pixels: PackedInt32Array, x: int, z: int, each: int, colour: int) -> void:
		for row in range(z, mini(z + each, _depth)):
			for column in range(x, mini(x + each, _width)):
				pixels[row * _width + column] = colour

	## Contour lines (marching squares) from the corners of every 4 m, and the
	## slope class of the ground there, row by row
	func _trace(until: int) -> bool:
		var interval := _style.minor_contour_interval
		var bold_every := maxi(roundi(_style.major_contour_interval / interval), 1)
		var squared_rises := PackedFloat32Array()
		var shades := PackedInt32Array()
		for band: Dictionary in SLOPE_CLASSES:
			squared_rises.append(pow(tan(deg_to_rad(float(band["min"]))), 2.0) * pow(2.0 * SLOPE_SPAN * STEP, 2.0))
			shades.append(Color(band["color"], SLOPE_SHADE).to_abgr32())
		var gentle := squared_rises[0]
		var minor := map.minor_lines
		var major := map.major_lines
		var numbered := [_width / 6, _width / 2, _width * 5 / 6]
		while _row < _depth:
			var z := _row
			var here := z * _stride * _across
			var below := mini(z + 1, _depth - 1) * _stride * _across
			var out := z * _width
			var above := maxi(z - 1, 0) * _stride * _across
			var beyond := mini(z + 2, _depth - 1) * _stride * _across
			var last := 0
			var north := _origin.y + float(z) * STEP
			var h00 := _heights[here]
			var h01 := _heights[below]
			var b00 := floori(h00 / interval)
			var b01 := floori(h01 / interval)
			for x in range(_width):
				var next := mini(x + 1, _width - 1) * _stride
				var h10 := _heights[here + next]
				var h11 := _heights[below + next]
				# Slope of the ground round this square
				var at := x * _stride
				var further := mini(x + 2, _width - 1) * _stride
				var east := _heights[here + further] + _heights[below + further] - _heights[here + last] - _heights[below + last]
				var south := _heights[beyond + at] + _heights[beyond + next] - _heights[above + at] - _heights[above + next]
				last = at
				var squared := east * east + south * south
				if squared >= gentle:
					var band := 3
					while squared < squared_rises[band]:
						band -= 1
					_slopes[out + x] = shades[band]
				# Levels that run through it
				var b10 := floori(h10 / interval)
				var b11 := floori(h11 / interval)
				if b00 != b10 or b00 != b01 or b00 != b11:
					var lowest := mini(mini(b00, b10), mini(b01, b11)) + 1
					var highest := maxi(maxi(b00, b10), maxi(b01, b11))
					var west := _origin.x + float(x) * STEP
					for level in range(lowest, highest + 1):
						if level % bold_every == 0:
							_cross(major, west, north, h00, h10, h01, h11, float(level) * interval)
							if x in numbered:
								_number(west, north, float(level) * interval)
						else:
							_cross(minor, west, north, h00, h10, h01, h11, float(level) * interval)
				h00 = h10
				h01 = h11
				b00 = b10
				b01 = b11
			_row += 1
			if Time.get_ticks_usec() >= until:
				break
		return _row >= _depth

	## The way a level takes through a square, as pairs of points
	func _cross(lines: PackedVector2Array, west: float, north: float, h00: float, h10: float, h01: float, h11: float, level: float) -> void:
		var corners := int(h00 >= level) | int(h10 >= level) << 1 | int(h11 >= level) << 2 | int(h01 >= level) << 3
		if corners == 0 or corners == 15:
			return
		# Where it crosses the sides (those it does not cross are not used)
		var on_west := Vector2(west, north + STEP * _share(h00, h01, level))
		var on_east := Vector2(west + STEP, north + STEP * _share(h10, h11, level))
		var on_north := Vector2(west + STEP * _share(h00, h10, level), north)
		var on_south := Vector2(west + STEP * _share(h01, h11, level), north + STEP)
		match corners:
			1, 14:
				lines.append(on_west)
				lines.append(on_north)
			2, 13:
				lines.append(on_north)
				lines.append(on_east)
			3, 12:
				lines.append(on_west)
				lines.append(on_east)
			4, 11:
				lines.append(on_east)
				lines.append(on_south)
			6, 9:
				lines.append(on_north)
				lines.append(on_south)
			7, 8:
				lines.append(on_west)
				lines.append(on_south)
			5:  # A saddle, and the other one
				lines.append(on_west)
				lines.append(on_north)
				lines.append(on_east)
				lines.append(on_south)
			10:
				lines.append(on_west)
				lines.append(on_south)
				lines.append(on_north)
				lines.append(on_east)

	func _share(from: float, to: float, level: float) -> float:
		return clampf((level - from) / (to - from), 0.0, 1.0) if absf(to - from) > 0.001 else 0.5

	## A number on a bold line, unless there is one close by
	func _number(west: float, north: float, elevation: float) -> void:
		for i in range(maxi(map.labels.size() - 6, 0), map.labels.size()):
			if absf(map.labels[i].x - west) < 40.0 and north - map.labels[i].y < 40.0:
				return
		map.labels.append(Vector3(west, north, elevation))

	## Cliffs, what wants a rope, and flat places away from both. A node is a cliff
	## if one metre of it is, so that none is left out. (The walls of the crevasses
	## are not: _print_crevasses has those the survey saw)
	func _print_rocks(until: int) -> bool:
		var overview := _terrain.overview
		if overview == null:
			return true
		var each := roundi(overview.step / STEP)
		var across := overview.width
		var cliff := _style.cliff_color.to_abgr32()
		var roped := _style.rope_color.to_abgr32()
		var rest := _style.exit_zone_color.to_abgr32()
		var steepest := overview.steepest
		var slopes := overview.slopes
		var distances := overview.cliff_distance
		var ice := overview.glacier
		var slide: float = GameEnums.SLOPE_THRESHOLDS.slide_min
		var rope: float = GameEnums.SLOPE_THRESHOLDS.rappel_min
		while _rock_row < overview.depth:
			for node in range(_rock_row * across, (_rock_row + 1) * across):
				var colour := 0
				if steepest[node] >= TerrainOverview.CLIFF:
					colour = cliff
				elif slopes[node] >= rope:
					colour = roped
				elif steepest[node] < slide \
						and (1.0 - slopes[node] / slide) * clampf(distances[node] / TerrainChunk.CLIFF_REACH, 0.0, 1.0) > GOOD_EXIT:
					# (as TerrainChunk rates a place to come to rest)
					colour = rest
				if colour != 0 and (ice[node] == 0 or colour == rest):
					_fill(_hazards, (node % across) * each, _rock_row * each, each, colour)
			_rock_row += 1
			if Time.get_ticks_usec() >= until:
				break
		return _rock_row >= overview.depth

	func _print_boulders(_until: int) -> bool:
		if _terrain.scatter != null:
			map.boulder_points = _terrain.scatter.get_boulder_points()
		return true

	func _print_landmarks(_until: int) -> bool:
		if _terrain.scatter != null:
			map.landmark_points = _terrain.scatter.get_boulder_points(LANDMARK_SIZE)
		return true

	## The crevasses the survey saw open (bridged ones hide)
	func _print_crevasses(_until: int) -> bool:
		if _terrain.glacier != null:
			for crevasse in _terrain.glacier.crevasses:
				if not crevasse.bridged:
					map.crevasse_lines.append(crevasse.points)
		return true

	func _finish(_until: int) -> bool:
		map.paper = _image_of(_paper)
		map.hazards = _image_of(_hazards)
		map.slopes = _image_of(_slopes)
		_heights = PackedFloat32Array()
		_terrain = null
		return true

	## The strip beside the maps shows the whole mountain at the size of the images
	func _take_picture(until: int) -> bool:
		if _picture == null:
			_picture = _style.lay_out(map, map.sample_count)
			_drawn = 0
		_drawn = _style.print_lines(_picture, map, _drawn, until)
		if _drawn < map.major_lines.size():
			return false
		TopoMapGenerator._pictures[map.sample_count] = _picture
		_style = null
		return true

	func _image_of(pixels: PackedInt32Array) -> Image:
		return Image.create_from_data(_width, _depth, false, Image.FORMAT_RGBA8, pixels.to_byte_array())


# =============================================================================
# PICTURES
# =============================================================================

## The whole map in one picture, for where the mountain is as wide as a finger:
## the areas, the bold contour lines and the landmarks
func render_to_image(map: TopoMapData, resolution: Vector2i) -> Image:
	var image := lay_out(map, resolution)
	print_lines(image, map, 0, NEVER)
	return image


## That picture without the contour lines
func lay_out(map: TopoMapData, resolution: Vector2i) -> Image:
	var image := Image.create(resolution.x, resolution.y, false, Image.FORMAT_RGBA8)
	image.fill(paper_color)
	var extent := map.extent()
	if map.paper == null or extent.x <= 0.0 or extent.y <= 0.0:
		return image
	for layer: Image in [map.paper, map.hazards]:
		var fitted := layer
		if layer.get_size() != resolution:
			fitted = layer.duplicate() as Image
			fitted.resize(resolution.x, resolution.y, Image.INTERPOLATE_NEAREST)
		image.blend_rect(fitted, Rect2i(Vector2i.ZERO, resolution), Vector2i.ZERO)
	var scale := Vector2(resolution) / extent
	for line in map.crevasse_lines:
		for i in range(line.size() - 1):
			draw_line(image, _world_to_image(line[i], map.bounds_min, scale), _world_to_image(line[i + 1], map.bounds_min, scale), crevasse_color)
	return image


## The bold contour lines of a picture, from this point of them on and until this
## time. How far it has come (map.major_lines.size(): done)
func print_lines(image: Image, map: TopoMapData, from: int, until_usec: int) -> int:
	var pairs := map.major_lines
	var scale := Vector2(image.get_size()) / map.extent()
	var ink := paper_color.lerp(Color(major_contour_color, 1.0), 0.8)
	var i := from
	while i < pairs.size() - 1:
		draw_line(image, _world_to_image(pairs[i], map.bounds_min, scale), _world_to_image(pairs[i + 1], map.bounds_min, scale), ink)
		i += 2
		if i % 256 == 0 and Time.get_ticks_usec() >= until_usec:
			return i
	return pairs.size()


func _world_to_image(world_pos: Vector2, bounds_min: Vector2, scale: Vector2) -> Vector2i:
	return Vector2i(
		int((world_pos.x - bounds_min.x) * scale.x),
		int((world_pos.y - bounds_min.y) * scale.y)
	)


## Draw a line one pixel wide (Bresenham, clipped to the image)
func draw_line(image: Image, p1: Vector2i, p2: Vector2i, color: Color) -> void:
	var across := image.get_width()
	var down := image.get_height()
	var dx := absi(p2.x - p1.x)
	var dy := absi(p2.y - p1.y)
	var sx := 1 if p1.x < p2.x else -1
	var sy := 1 if p1.y < p2.y else -1
	var err := dx - dy
	var x := p1.x
	var y := p1.y
	while true:
		if x >= 0 and x < across and y >= 0 and y < down:
			image.set_pixel(x, y, color)
		if x == p2.x and y == p2.y:
			break
		var e2 := 2 * err
		if e2 > -dy:
			err -= dy
			x += sx
		if e2 < dx:
			err += dx
			y += sy
