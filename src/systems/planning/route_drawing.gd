class_name RouteDrawing
extends RefCounted
## Finds and measures the lines of the guidebook on the mountain that is loaded,
## a little at a time: begin(), then step() until it says done. RouteSurvey hands
## the lines out, RouteSurveyor goes on with them while the game runs.
##
## The lines are looked for on the TerrainOverview, one node for every 8 m. What
## bars the way there is the steepest vertex of a node, so that no cliff can
## hide between two of them. Only the nodes on the way that the mountain was
## built round (TerrainService.corridor) and on the steep side of a fork are
## taken at their word: those are known to go.
##
## The search is A* with a queue of buckets: what the lines cost is given to
## BUCKET, which no reader of a map can tell from exact.

const NEVER := 1 << 62

## Nodes taken from the queue, or rated, between two looks at the clock
const AT_ONCE := 24
## Costs that differ by less than this are the same (metres of easy ground)
const BUCKET := 4.0
## The corridor is taken over with a point for so many metres
const LINE_STEP := 4.0

## Finished lines, the ones most parties take first
var routes: Array[RouteSurvey.GuideRoute] = []
## Time it has taken so far (microseconds)
var usec: int = 0

var _terrain: TerrainService = null
## What it was drawn for: the mountain as it was loaded, the day on it, and whether
## nothing had changed there until the last line was drawn
var _load_serial: int = -1
var _fresh_serial: int = -1
var _on_fresh_ground: bool = true
var _overview: TerrainOverview = null
var _summit: Vector3 = Vector3.ZERO
var _base: Vector3 = Vector3.ZERO
var _seed: int = 0
var _face: String = ""

## Copies of what the overview had when this began: an avalanche in the middle of
## it does not bend a line
var _heights: PackedFloat32Array = PackedFloat32Array()
var _slopes: PackedFloat32Array = PackedFloat32Array()
var _steepest: PackedFloat32Array = PackedFloat32Array()
var _cliffs: PackedFloat32Array = PackedFloat32Array()
var _surfaces: PackedByteArray = PackedByteArray()
var _glacier: PackedByteArray = PackedByteArray()
var _width: int = 0
var _depth: int = 0

## What is still to be done, first things first, each called with a time until
## which it may go on and saying whether it is done; how many there were; and how
## far the first has come
var _steps: Array[Callable] = []
var _step_count: int = 1
var _at: int = 0

## The line that is being worked on, and the normal route
var _style: int = 0
var _line: PackedVector3Array = PackedVector3Array()
var _measurement: RouteMeasurement = null
var _normal: RouteSurvey.GuideRoute = null
var _normal_line: PackedVector3Array = PackedVector3Array()

## Nodes that are known to go for the line that is being looked for, and the
## point of that way in each of them
var _known: Dictionary = {}
## Metres from every node to the lines to keep away from, and to the last of them
var _away: PackedFloat32Array = PackedFloat32Array()
var _field: PackedFloat32Array = PackedFloat32Array()

## The search: what a metre costs in every node (below zero: no way), what the way
## there costs in all, where it comes from, whether that is final; and the queue:
## the last entry of each bucket, and of each entry its node and the one before it
var _cost: PackedFloat32Array = PackedFloat32Array()
var _so_far: PackedFloat32Array = PackedFloat32Array()
var _from: PackedInt32Array = PackedInt32Array()
var _final: PackedByteArray = PackedByteArray()
var _buckets: PackedInt32Array = PackedInt32Array()
var _entry_nodes: PackedInt32Array = PackedInt32Array()
var _entry_before: PackedInt32Array = PackedInt32Array()
var _bucket: int = 0
var _goal: int = 0


func begin(terrain: TerrainService) -> void:
	_steps.clear()
	_terrain = terrain
	_load_serial = terrain.load_serial
	_fresh_serial = terrain.fresh_serial
	_on_fresh_ground = true
	_overview = terrain.overview
	_summit = terrain.start_position
	_base = terrain.goal_position
	if _summit == Vector3.ZERO or _base == Vector3.ZERO:
		return
	_summit.y = terrain.get_height_at(_summit)
	_base.y = terrain.get_height_at(_base)
	_heights = _overview.heights.duplicate()
	_slopes = _overview.slopes.duplicate()
	_steepest = _overview.steepest.duplicate()
	_cliffs = _overview.cliff_distance.duplicate()
	_surfaces = _overview.surfaces.duplicate()
	_glacier = _overview.glacier.duplicate()
	_width = _overview.width
	_depth = _overview.depth
	_seed = hash(terrain.current_mountain)
	_face = RouteSurvey.compass(Vector2(_base.x - _summit.x, _base.z - _summit.z))

	# Normal route: the way the mountain was built round, else the safest search
	if terrain.corridor.size() >= 2:
		_steps = [_take_corridor]
	else:
		_steps = [_rate.bind(RouteSurvey.Style.NORMAL), _search, _draw_line]
	_steps.append_array([_measure, _compare, _keep])
	_steps.append_array([_rate.bind(RouteSurvey.Style.DIRECT), _search, _draw_line, _measure, _compare, _keep])
	_steps.append_array([_begin_distances.bind(true), _spread_south, _spread_north, _keep_away])
	_steps.append_array([_rate.bind(RouteSurvey.Style.SNOW), _search, _draw_line, _measure, _compare, _keep])
	_steps.append_array([_begin_distances.bind(false), _spread_south, _spread_north, _keep_away])
	_steps.append_array([_rate.bind(RouteSurvey.Style.RIB), _search, _draw_line, _measure, _compare, _keep])
	_step_count = _steps.size()


## Go on until this time (Time.get_ticks_usec). True when the guidebook is drawn.
func step(until_usec: int) -> bool:
	var started := Time.get_ticks_usec()
	if not _steps.is_empty() and _terrain.modified:
		_on_fresh_ground = false
	while not _steps.is_empty():
		if _steps[0].call(until_usec):
			_steps.pop_front()
			_at = 0
		if Time.get_ticks_usec() >= until_usec:
			break
	usec += Time.get_ticks_usec() - started
	return _steps.is_empty()


func is_done() -> bool:
	return _steps.is_empty()


## Is this the guidebook of the mountain that stands there now? A new day takes
## back what has changed on it: a book from before anything did is still right.
func fits(terrain: TerrainService) -> bool:
	return (terrain != null and terrain == _terrain and terrain.is_loaded() and terrain.load_serial == _load_serial
		and (terrain.fresh_serial == _fresh_serial or _on_fresh_ground))


## How far it has come (0-1)
func get_progress() -> float:
	return 1.0 - float(_steps.size()) / float(_step_count)


# =============================================================================
# WHAT THE GROUND COSTS
# =============================================================================

## Rate every node for a style: what a metre costs there. The arguments: until
## when, and the style, which is bound.
func _rate(until: int, style: int) -> bool:
	if _at == 0:
		_style = style
		_line = PackedVector3Array()
		_cost.resize(_width * _depth)
		_note_known_ways()
	var axis_from := Vector2(_summit.x, _summit.z)
	var axis_to := Vector2(_base.x, _base.z)
	while _at < _depth:
		var row := _at * _width
		for x in range(_width):
			var node := row + x
			var worst := _steepest[node]
			if _known.has(node):
				worst = minf(worst, _slopes[node])
			var cost := RouteSurvey.node_cost(
				_style, _slopes[node], worst, _cliffs[node],
				TractionModel.is_snow(_surfaces[node] as GameEnums.SurfaceType), _glacier[node] == 1)
			match _style:
				RouteSurvey.Style.DIRECT:
					# The fall line: drifting from the straight way down costs
					var at := _overview.first + Vector2(x, _at) * _overview.step
					cost += RouteSurvey.segment_distance(at, axis_from, axis_to) * RouteSurvey.DRIFT_COST
				RouteSurvey.Style.SNOW:
					cost += maxf(0.0, RouteSurvey.SNOW_AVOID_DISTANCE - _away[node]) * RouteSurvey.SNOW_AVOID_COST
				RouteSurvey.Style.RIB:
					cost += maxf(0.0, RouteSurvey.RIB_AVOID_DISTANCE - _away[node]) * RouteSurvey.RIB_AVOID_COST
			_cost[node] = cost
		_at += 1
		if Time.get_ticks_usec() >= until:
			return _at >= _depth
	return true


## The nodes that the corridor goes through, or for the direct line the steep
## side of a fork, are known to go
func _note_known_ways() -> void:
	_known.clear()
	if _style == RouteSurvey.Style.DIRECT:
		if _terrain.procedural_result == null:
			return
		for stretch in _terrain.procedural_result.stretches:
			for p in stretch.direct_line:
				_note_known(p)
		return
	for p in _terrain.corridor:
		_note_known(Vector2(p.x, p.z))


## (of the points in one node the one nearest its middle counts)
func _note_known(p: Vector2) -> void:
	var node := _overview.node_at(Vector3(p.x, 0.0, p.y))
	var middle := _place_of(node)
	if not _known.has(node) or middle.distance_squared_to(p) < middle.distance_squared_to(_known[node]):
		_known[node] = p


func _place_of(node: int) -> Vector2:
	return _overview.first + Vector2(node % _width, node / _width) * _overview.step


# =============================================================================
# THE CHEAPEST WAY DOWN
# =============================================================================

func _search(until: int) -> bool:
	var step := _overview.step
	if _at == 0:
		_begin_search()
		_at = 1
	var goal_x := _goal % _width
	var goal_z := _goal / _width
	var diagonal := step * sqrt(2.0)
	var uphill := RouteSurvey.uphill_cost(_style)
	# A step in the rock between two nodes shows as their difference in height
	var steep := tan(deg_to_rad(35.0))
	var rope := tan(deg_to_rad(50.0))
	var steep_extra := RouteSurvey.steep_step_cost(_style)
	var rope_extra := RouteSurvey.rope_step_cost(_style)
	var before: PackedInt32Array = [-1, 1, -_width, _width, -_width - 1, -_width + 1, _width - 1, _width + 1]
	var taken := 0
	while _bucket < _buckets.size():
		var entry := _buckets[_bucket]
		if entry < 0:
			_bucket += 1
			continue
		_buckets[_bucket] = _entry_before[entry]
		var node := _entry_nodes[entry]
		if _final[node] == 1:
			continue
		if node == _goal:
			break
		_final[node] = 1
		var height := _heights[node]
		var spent := _so_far[node]
		for k in range(8):
			var next := node + before[k]
			var each := _cost[next]
			if each < 0.0 or _final[next] == 1:
				continue
			var length := step if k < 4 else diagonal
			var climb := _heights[next] - height
			var grade := absf(climb) / length
			if grade > steep:
				each += rope_extra if grade > rope else steep_extra
			var cost := spent + length * each
			if climb > 0.0:
				cost += climb * uphill
			if cost < _so_far[next]:
				_so_far[next] = cost
				_from[next] = node
				# Never less than the straight way on: so no node comes too late
				var left := Vector2(next % _width - goal_x, next / _width - goal_z).length() * step
				_put_in(next, cost + left)
		taken += 1
		if taken % AT_ONCE == 0 and Time.get_ticks_usec() >= until:
			return false
	_buckets.clear()
	_entry_nodes.clear()
	_entry_before.clear()
	return true


func _begin_search() -> void:
	var count := _width * _depth
	_so_far.resize(count)
	_so_far.fill(INF)
	_from.resize(count)
	_from.fill(-1)
	_final.resize(count)
	_final.fill(0)
	_buckets.clear()
	_entry_nodes.clear()
	_entry_before.clear()
	_bucket = 0
	# (The outermost nodes are the edge of the map: nobody goes there, and so no
	# step has to be tested for leaving it)
	for x in range(_width):
		_cost[x] = -1.0
		_cost[count - 1 - x] = -1.0
	for z in range(_depth):
		_cost[z * _width] = -1.0
		_cost[z * _width + _width - 1] = -1.0
	var start := _inner_node(_summit)
	_goal = _inner_node(_base)
	_cost[start] = maxf(_cost[start], 1.0)
	_cost[_goal] = maxf(_cost[_goal], 1.0)
	_so_far[start] = 0.0
	_put_in(start, _place_of(start).distance_to(_place_of(_goal)))


## The node of a place, inside the edge
func _inner_node(p: Vector3) -> int:
	var node := _overview.node_at(p)
	return clampi(node / _width, 1, _depth - 2) * _width + clampi(node % _width, 1, _width - 2)


func _put_in(node: int, cost: float) -> void:
	var bucket := int(cost / BUCKET)
	if bucket >= _buckets.size():
		var from := _buckets.size()
		_buckets.resize(bucket + 512)
		for i in range(from, _buckets.size()):
			_buckets[i] = -1
	# (Rounding can put it a hair behind the one being emptied)
	bucket = maxi(bucket, _bucket)
	_entry_nodes.append(node)
	_entry_before.append(_buckets[bucket])
	_buckets[bucket] = _entry_nodes.size() - 1


## The way that was found, as a line on the ground: from node to node, and where
## it takes a way that is known to go, on that
func _draw_line(_until: int) -> bool:
	if _from[_goal] < 0:
		return true
	var flat := PackedVector2Array()
	var node := _goal
	while node >= 0:
		flat.append(_known[node] if _known.has(node) else _place_of(node))
		node = _from[node]
	flat.reverse()
	flat[0] = Vector2(_summit.x, _summit.z)
	flat[flat.size() - 1] = Vector2(_base.x, _base.z)
	var points := PackedVector3Array()
	for p in RouteSurvey.rounded(flat, 2):
		points.append(_on_ground(Vector3(p.x, 0.0, p.y)))
	_line = points
	return true


func _on_ground(p: Vector3) -> Vector3:
	p.y = _terrain.get_height_at(p)
	return p


# =============================================================================
# HOW FAR FROM THE OTHER LINES
# =============================================================================

## Metres from every node to the normal route or to the last line, in two passes
## (chamfer distances)
func _begin_distances(_until: int, to_normal: bool) -> bool:
	_field.resize(_width * _depth)
	_field.fill(1.0e6)
	for p in RouteSurvey.densified(_normal_line if to_normal else _line, _overview.step * 0.5):
		_field[_overview.node_at(Vector3(p.x, 0.0, p.y))] = 0.0
	return true


func _spread_south(until: int) -> bool:
	var side := _overview.step
	var corner := side * sqrt(2.0)
	while _at < _depth:
		var row := _at * _width
		for node in range(row, row + _width):
			var away := _field[node]
			if node > row:
				away = minf(away, _field[node - 1] + side)
			if _at > 0:
				away = minf(away, _field[node - _width] + side)
				if node > row:
					away = minf(away, _field[node - _width - 1] + corner)
				if node < row + _width - 1:
					away = minf(away, _field[node - _width + 1] + corner)
			_field[node] = away
		_at += 1
		if Time.get_ticks_usec() >= until:
			return _at >= _depth
	return true


func _spread_north(until: int) -> bool:
	var side := _overview.step
	var corner := side * sqrt(2.0)
	while _at < _depth:
		var row := (_depth - 1 - _at) * _width
		for node in range(row + _width - 1, row - 1, -1):
			var away := _field[node]
			if node < row + _width - 1:
				away = minf(away, _field[node + 1] + side)
			if _at > 0:
				away = minf(away, _field[node + _width] + side)
				if node < row + _width - 1:
					away = minf(away, _field[node + _width + 1] + corner)
				if node > row:
					away = minf(away, _field[node + _width - 1] + corner)
			_field[node] = away
		_at += 1
		if Time.get_ticks_usec() >= until:
			return _at >= _depth
	return true


## What comes next keeps away from this line as well
func _keep_away(_until: int) -> bool:
	if _away.is_empty():
		_away = _field.duplicate()
		return true
	for node in range(_away.size()):
		if _field[node] < _away[node]:
			_away[node] = _field[node]
	return true


# =============================================================================
# INTO THE BOOK
# =============================================================================

## The normal route on a mountain that was built round one
func _take_corridor(_until: int) -> bool:
	_style = RouteSurvey.Style.NORMAL
	_line = PackedVector3Array([_summit])
	for point in along_corridor(_terrain.corridor):
		_line.append(_on_ground(point))
	_line.append(_base)
	return true


## The points of a corridor that the normal route goes by, without its ends
static func along_corridor(corridor: PackedVector3Array) -> PackedVector3Array:
	var points := PackedVector3Array()
	var walked := 0.0
	for i in range(1, corridor.size() - 1):
		walked += Vector2(corridor[i].x - corridor[i - 1].x, corridor[i].z - corridor[i - 1].z).length()
		if walked >= LINE_STEP:
			points.append(corridor[i])
			walked = 0.0
	return points


func _measure(until: int) -> bool:
	if _line.size() < 2:
		return true
	if _measurement == null:
		_measurement = RouteMeasurement.new()
		_measurement.begin(_line, _terrain)
	return _measurement.step(until)


## A line that is in the book already is left out
func _compare(_until: int) -> bool:
	if _style == RouteSurvey.Style.NORMAL:
		_normal_line = _line
	for kept in routes:
		if RouteSurvey.is_same_line(_line, kept.line):
			_measurement = null
			break
	return true


## Name and describe it
func _keep(_until: int) -> bool:
	if _measurement == null:
		return true
	var metrics := _measurement.result
	_measurement = null
	var route := RouteSurvey.GuideRoute.new()
	route.style = _style
	route.id = RouteSurvey.STYLE_IDS[_style]
	route.line = _line
	route.color = RouteSurvey.STYLE_COLORS[_style]
	route.published = _style == RouteSurvey.Style.NORMAL or _style == RouteSurvey.Style.DIRECT
	route.metrics = metrics
	route.waypoints = RouteSurvey.simplify(_line, RouteSurvey.WAYPOINT_TOLERANCE)
	route.name = RouteSurvey.route_name(route, _seed, _face, _normal)
	route.description = RouteSurvey.describe(route)
	if _style == RouteSurvey.Style.NORMAL:
		_normal = route
	routes.append(route)
	return true
