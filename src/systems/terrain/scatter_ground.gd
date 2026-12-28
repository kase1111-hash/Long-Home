class_name ScatterGround
extends RefCounted
## The mountain as TerrainScatter sees it: what grows and lies where, which
## places are kept free, and how one thing is set down.
##
## It speaks of the ground as it was when the mountain was made. Slabs that have
## slid off since, debris and dug holes are left out, and so is the weather: the
## same things stand in the same places on a mountain that was left and is taken
## up again, whichever part of it is looked at first. (TerrainScatter lowers
## things with the ground afterwards.) It reads only what is known about the
## whole mountain, and answers anywhere on it.
##
## Forest, boulder fields and the distance to the route are kept for the nodes of
## TerrainOverview, one for every 8 m; everything that has to fit asks the
## vertices themselves.

# =============================================================================
# CONSTANTS
# =============================================================================

const Kind := TerrainScatter.Kind

## Metres down from the treeline to the forest's upper edge, give or take the
## raggedness, and from that edge to where the storms no longer bend the trees;
## dwarf shrubs and mats of krummholz grow so much higher than the last trees
const FOREST_EDGE_DROP := 75.0
const FOREST_EDGE_RAGGED := 45.0
const STORM_BELT := 14.0
const SHRUB_BELT := 32.0

## So far from the route's line the ground knows which part of it is nearest
## (metres), and from the first of these distances on the way things stand on a
## stretch gives way to how they stand anywhere
const ROUTE_REACH := 80.0
const DENSITY_FADE := Vector2(45.0, 75.0)
## Points of the line are about a metre apart: every so many of them is entered
const ROUTE_STEP := 6
## Beside a fork's direct line only what is close counts
const FORK_REACH := 16.0
## (Half the diagonal of a node's square)
const NODE_REACH := 5.7

## Round the edge of a lip nothing with a collider stands: so far to either side
## of it, on the way up to it and below, where a rider comes down (metres)
const LIP_ASIDE := 13.0
const LIP_ABOVE := 44.0
const LIP_BELOW := 60.0
## And none in a gate, so far above and below the row
const GATE_DEPTH := 5.0

## A cliff begins at this slope (TerrainOverview.CLIFF), as metres per metre
const CLIFF_RISE := 2.747

const UNKNOWN := 255

## (for what need not lie inside its chunk)
const ANYWHERE := Rect2(-1.0e6, -1.0e6, 2.0e6, 2.0e6)


## A strip that is kept free of colliders: half its width across its axis, and
## how far it reaches along it before and behind its middle (metres)
class Strip:
	var middle: Vector2 = Vector2.ZERO
	var along: Vector2 = Vector2.DOWN
	var aside: float = 0.0
	var before: float = 0.0
	var behind: float = 0.0

	func touches(p: Vector2, radius: float) -> bool:
		var out := p - middle
		var on := out.dot(along)
		return on > -before - radius and on < behind + radius and absf(out.dot(along.orthogonal())) < aside + radius


# =============================================================================
# STATE
# =============================================================================

var grid: TerrainGrid = null
var glacier: GlacierField = null
var rings: ScatterRings = null

## How mild the climate is (0 cold giant, 1 mild peak), and where the last trees
## stand (world height)
var warmth: float = 0.5
var treeline: float = 0.0

## World xz of the north-western vertex, and metres between two
var origin: Vector2 = Vector2.ZERO
var cell: float = 2.0
var width: int = 0
var depth: int = 0

## The nodes: how many, metres between them, and for each the height, slope
## (degrees), whether it is glacier, the metres to the nearest cliff, how deep in
## a stand of forest and how deep in a boulder field it lies (128 = middling)
var nodes: Vector2i = Vector2i.ZERO
var node_step: float = 8.0
var node_heights: PackedFloat32Array = PackedFloat32Array()
var node_slopes: PackedFloat32Array = PackedFloat32Array()
var node_ice: PackedByteArray = PackedByteArray()
var node_cliffs: PackedFloat32Array = PackedFloat32Array()
var stands: PackedByteArray = PackedByteArray()
var fields: PackedByteArray = PackedByteArray()

## The route: its points, how far down it each of them lies (metres), and for
## each node the nearest of them (+ 1, 0 = none) and how far off that is
var route: PackedVector2Array = PackedVector2Array()
var route_metres: PackedFloat32Array = PackedFloat32Array()
var node_route: PackedInt32Array = PackedInt32Array()
var node_away: PackedFloat32Array = PackedFloat32Array()
## How densely things stand beside each point of it
var route_density: PackedFloat32Array = PackedFloat32Array()

var _heights: PackedFloat32Array = PackedFloat32Array()
var _reader: SurfaceClassifier = null
## Surfaces that somebody has asked for
var _surfaces: PackedByteArray = PackedByteArray()
var _seed: int = 0
var _summit: Vector2 = Vector2.INF
var _camp: Vector2 = Vector2.INF
var _high_camp: Vector2 = Vector2.INF
## The direct ways down the forks, one after the other; where each begins; and
## the first and the last point close to a node (for the nodes that have any)
var _forks: PackedVector2Array = PackedVector2Array()
var _fork_starts: PackedInt32Array = PackedInt32Array()
var _node_fork: Dictionary = {}
var _strips: Array[Strip] = []
## Nodes with a strip close by -> the strips
var _node_strips: Dictionary = {}
var _next_point: int = 0


# =============================================================================
# READING A MOUNTAIN
# =============================================================================

## Take over the ground as it is now. The arrays are shared until somebody
## changes the ground: then the changes go into a copy, and these stay.
func read(service: TerrainService, seed_value: int, climate: float, treeline_height: float) -> void:
	_seed = seed_value
	warmth = climate
	treeline = treeline_height
	glacier = service.glacier
	var ground := service.grid
	grid = TerrainGrid.new()
	for property: String in ["origin", "cell_size", "chunk_resolution", "width", "depth", "squares", "lowest", "highest"]:
		grid.set(property, ground.get(property))
	for layer: String in ["heights", "bareness", "rubble", "cover", "painted", "_missing"]:
		grid.set(layer, ground.get(layer).duplicate())
	origin = grid.origin
	cell = grid.cell_size
	width = grid.width
	depth = grid.depth
	_heights = grid.heights
	_surfaces.resize(width * depth)
	_surfaces.fill(UNKNOWN)
	# The snow line of this mountain, and the weather of no day in particular
	_reader = service.surface_classifier.copy()
	var usual := SurfaceClassifier.new()
	for property: String in ["base_temperature", "sun_altitude", "sun_azimuth", "time_since_precipitation", "recent_precipitation", "is_precipitating"]:
		_reader.set(property, usual.get(property))
	_reader.set_ground(grid, glacier)

	var overview := service.overview
	nodes = Vector2i(overview.width, overview.depth)
	node_step = overview.step
	node_heights = overview.heights.duplicate()
	node_slopes = overview.slopes.duplicate()
	node_ice = overview.glacier.duplicate()
	node_cliffs = overview.cliff_distance.duplicate()

	_summit = _place_of(service.start_position)
	_camp = _place_of(service.goal_position)
	_read_route(service)


func keep_the_high_camp_free(camp: Vector3) -> void:
	_high_camp = _place_of(camp)


static func _place_of(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z) if p != Vector3.ZERO else Vector2.INF


## The stands of forest, and the fields of boulders with the forest's edge: one
## byte per node of smooth noise (128 = 0), worked out by the engine in one go
func grow_stands() -> void:
	stands = _noise(_seed, 1.0 / 62.0, 3)


func grow_fields() -> void:
	fields = _noise(_seed + 31, 1.0 / 45.0, 2)


func _noise(seed_value: int, frequency: float, octaves: int) -> PackedByteArray:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = octaves
	noise.frequency = frequency * node_step
	return noise.get_image(nodes.x, nodes.y, false, false, false).get_data()


func _read_route(service: TerrainService) -> void:
	var walked := 0.0
	for point in service.corridor:
		var at := Vector2(point.x, point.z)
		if not route.is_empty():
			walked += at.distance_to(route[route.size() - 1])
		route.append(at)
		route_metres.append(walked)
	route_density.resize(route.size())
	route_density.fill(1.0)
	node_route.resize(nodes.x * nodes.y)
	node_away.resize(nodes.x * nodes.y)
	node_away.fill(INF)
	if service.procedural_result == null or route.size() < 2:
		return
	var down := Vector2(0.0, signf(service.goal_position.z - service.start_position.z))
	for stretch in service.procedural_result.stretches:
		for k in range(maxi(stretch.from_index, 0), mini(stretch.to_index, route.size() - 1) + 1):
			route_density[k] = stretch.scatter_density
		for lip in stretch.lips:
			_keep_free(lip, down, LIP_ASIDE, LIP_ABOVE, LIP_BELOW)
		if not stretch.gates.is_empty():
			for gate in stretch.gates:
				_keep_free(gate, way_at(gate, stretch), stretch.gate_half_width, GATE_DEPTH, GATE_DEPTH)
		if stretch.direct_line.size() > 1:
			_fork_starts.append(_forks.size())
			_forks.append_array(stretch.direct_line)


## Which way the route runs where it is nearest to a place on a stretch
func way_at(p: Vector2, stretch: ProceduralMountainGenerator.Stretch) -> Vector2:
	var nearest := maxi(stretch.from_index, 0)
	for k in range(nearest, mini(stretch.to_index, route.size() - 1) + 1):
		if route[k].distance_squared_to(p) < route[nearest].distance_squared_to(p):
			nearest = k
	return (route[mini(nearest + 4, route.size() - 1)] - route[maxi(nearest - 4, 0)]).normalized()


func _keep_free(middle: Vector2, along: Vector2, aside: float, before: float, behind: float) -> void:
	var strip := Strip.new()
	strip.middle = middle
	strip.along = along
	strip.aside = aside
	strip.before = before
	strip.behind = behind
	_strips.append(strip)
	var corner := along.orthogonal().abs() * aside + along.abs() * maxf(before, behind)
	# (as far off as the widest thing reaches)
	var area := _nodes_within(Rect2(middle - corner, corner * 2.0).grow(NODE_REACH + 6.0))
	for z in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var node := z * nodes.x + x
			if not _node_strips.has(node):
				_node_strips[node] = [] as Array[Strip]
			_node_strips[node].append(strip)


func _nodes_within(area: Rect2) -> Rect2i:
	var from := Vector2i(((area.position - origin) / node_step).floor())
	var to := Vector2i(((area.end - origin) / node_step).ceil())
	return Rect2i(from, to - from).intersection(Rect2i(Vector2i.ZERO, nodes))


## Enter the route and the forks' direct lines in the nodes round them, until
## this time (Time.get_ticks_usec). True when all of it is there.
func measure_route(until: int) -> bool:
	while _next_point < route.size():
		_enter(route[_next_point], _next_point, ROUTE_REACH, false)
		_next_point = _next_point + ROUTE_STEP if _next_point == route.size() - 1 else mini(_next_point + ROUTE_STEP, route.size() - 1)
		if Time.get_ticks_usec() >= until:
			return false
	for k in range(_forks.size()):
		_enter(_forks[k], k, FORK_REACH, true)
	return true


func _enter(p: Vector2, number: int, reach: float, is_fork: bool) -> void:
	var at := (p - origin) / node_step - Vector2.ONE * 0.5
	var across := reach / node_step
	var limit := across * across
	for z in range(maxi(ceili(at.y - across), 0), mini(floori(at.y + across), nodes.y - 1) + 1):
		var dz := float(z) - at.y
		var row := z * nodes.x
		for x in range(maxi(ceili(at.x - across), 0), mini(floori(at.x + across), nodes.x - 1) + 1):
			var dx := float(x) - at.x
			var d := dx * dx + dz * dz
			if d > limit:
				continue
			if is_fork:
				var known: Vector2i = _node_fork.get(row + x, Vector2i(number, number))
				_node_fork[row + x] = Vector2i(mini(known.x, number), maxi(known.y, number))
				continue
			d = sqrt(d) * node_step
			if d < node_away[row + x]:
				node_away[row + x] = d
				node_route[row + x] = number + 1


# =============================================================================
# WHERE
# =============================================================================

func node_of(p: Vector2) -> int:
	var x := clampi(int((p.x - origin.x) / node_step), 0, nodes.x - 1)
	var z := clampi(int((p.y - origin.y) / node_step), 0, nodes.y - 1)
	return z * nodes.x + x


## The vertex that speaks for a point (TerrainGrid.index_at), -1 off the mountain
func vertex_of(p: Vector2) -> int:
	return grid.index_at(Vector3(p.x, 0.0, p.y))


## The square of a chunk (counted from the north-western one) on the ground
func square_rect(square: Vector2i) -> Rect2:
	var side := cell * float(grid.chunk_resolution)
	return Rect2(origin + Vector2(square) * side, Vector2(side, side))


func square_of(p: Vector2) -> Vector2i:
	return Vector2i(((p - origin) / (cell * float(grid.chunk_resolution))).floor())


## What lies on a vertex (GameEnums.SurfaceType)
func surface_of(i: int) -> int:
	var known := _surfaces[i]
	if known == UNKNOWN:
		known = _reader.surface_at(i)
		_surfaces[i] = known
	return known


## Find out what lies on count vertices in a row, every other one from i on, in
## one square
func read_surfaces(i: int, count: int) -> void:
	var gradients := PackedVector2Array()
	var bends := PackedFloat32Array()
	var found := PackedByteArray()
	gradients.resize(count)
	bends.resize(count)
	found.resize(count)
	for k in range(count):
		gradients[k] = grid.gradient(i + k * 2)
		bends[k] = grid.curvature(i + k * 2)
	_reader.read_surfaces(i, 2, count, gradients, bends, 0, found, 0)
	for k in range(count):
		_surfaces[i + k * 2] = found[k]


static func is_snow(surface: int) -> bool:
	return surface <= SurfaceClassifier.SNOW_LAST


func heights_at(i: int) -> float:
	return _heights[i]


func snow_line() -> float:
	return _reader.snow_line


func is_on_ice(i: int) -> bool:
	return _reader.is_glacier(i)


func slope_of(i: int) -> float:
	return rad_to_deg(atan(grid.gradient(i).length()))


## Is a cliff nearer than this to a vertex (a few metres)?
func is_cliff_near(p: Vector2, i: int, away: float) -> bool:
	# (measured from node to node: 0 all over a node with a cliff in it)
	if node_cliffs[node_of(p)] > away + 2.0 * NODE_REACH:
		return false
	var reach := int(away / cell)
	var x := i % width
	var z := i / width
	for dz in range(-reach, reach + 1):
		for dx in range(-reach, reach + 1):
			var there := Vector2i(x + dx, z + dz)
			if there.x < 0 or there.y < 0 or there.x >= width or there.y >= depth or Vector2(dx, dz).length() * cell > away:
				continue
			if grid.gradient(there.y * width + there.x).length_squared() >= CLIFF_RISE * CLIFF_RISE:
				return true
	return false


## How near the foot of a cliff a node lies: 1 right under it, 0 out of reach of
## its rockfall, and 0 above it
func talus_at(node: int, reach: float) -> float:
	var away := node_cliffs[node]
	if away >= reach:
		return 0.0
	var x := clampi(node % nodes.x, 1, nodes.x - 2)
	var z := clampi(node / nodes.x, 1, nodes.y - 2)
	node = z * nodes.x + x
	var from_cliff := Vector2(node_cliffs[node + 1] - node_cliffs[node - 1], node_cliffs[node + nodes.x] - node_cliffs[node - nodes.x])
	var uphill := Vector2(node_heights[node + 1] - node_heights[node - 1], node_heights[node + nodes.x] - node_heights[node - nodes.x])
	if from_cliff.normalized().dot(uphill.normalized()) > -0.3:
		return 0.0
	return 1.0 - away / reach


## How deep in a stand of forest a node lies: 0 in a clearing, 1 among trees. A
## mild mountain has bigger stands
func stand_at(node: int) -> float:
	var edge := lerpf(130.0, 110.0, warmth)
	return smoothstep(edge - 7.0, edge + 9.0, float(stands[node]))


## The forest's ragged upper edge at a node (world height)
func forest_edge_at(node: int) -> float:
	return treeline - FOREST_EDGE_DROP + FOREST_EDGE_RAGGED * clampf((float(fields[node]) - 128.0) / 64.0, -1.0, 1.0)


## How densely trees and stones stand at a node beside the route (1 = as
## anywhere): a bowl is open, gates are not
func density_at(node: int) -> float:
	var near := node_route[node]
	if near == 0:
		return 1.0
	return lerpf(route_density[near - 1], 1.0, smoothstep(DENSITY_FADE.x, DENSITY_FADE.y, node_away[node]))


## Height and slope of the ground on the triangle under a point: metres up, then
## metres of rise per metre along x and along z
func ground_at(p: Vector2) -> Vector3:
	var fx := (p.x - origin.x) / cell
	var fz := (p.y - origin.y) / cell
	var x := clampi(int(fx), 0, width - 2)
	var z := clampi(int(fz), 0, depth - 2)
	fx -= float(x)
	fz -= float(z)
	var i := z * width + x
	if fx + fz <= 1.0:
		var h := _heights[i]
		var ax := _heights[i + 1] - h
		var az := _heights[i + width] - h
		return Vector3(h + ax * fx + az * fz, ax / cell, az / cell)
	var h11 := _heights[i + width + 1]
	var bx := h11 - _heights[i + width]
	var bz := h11 - _heights[i + 1]
	return Vector3(h11 - bx * (1.0 - fx) - bz * (1.0 - fz), bx / cell, bz / cell)


## How far the ground has gone down since under a point, on the same triangle
## (metres, 0 or less). now: the heights of all vertices as they are now
func lowered_at(p: Vector2, now: PackedFloat32Array) -> float:
	var fx := (p.x - origin.x) / cell
	var fz := (p.y - origin.y) / cell
	var x := clampi(int(fx), 0, width - 2)
	var z := clampi(int(fz), 0, depth - 2)
	fx -= float(x)
	fz -= float(z)
	var i := z * width + x
	var ax := now[i + 1] - _heights[i + 1]
	var az := now[i + width] - _heights[i + width]
	if fx + fz <= 1.0:
		var near := now[i] - _heights[i]
		return minf(near + (ax - near) * fx + (az - near) * fz, 0.0)
	i += width + 1
	var far := now[i] - _heights[i]
	return minf(far + (az - far) * (1.0 - fx) + (ax - far) * (1.0 - fz), 0.0)


## How long the route is (metres; 0 = none)
func route_length() -> float:
	return route_metres[route_metres.size() - 1] if route.size() > 1 else 0.0


## The place so many metres down the route: its x axis points along the way down,
## its y axis across it
func route_place(metres: float) -> Transform2D:
	var last := route.size() - 1
	var k := clampi(route_metres.bsearch(metres), 1, last)
	var share := clampf(inverse_lerp(route_metres[k - 1], route_metres[k], metres), 0.0, 1.0)
	# The way it takes over a few metres, not from one point to the next
	var along := (route[mini(k + 3, last)] - route[maxi(k - 4, 0)]).normalized()
	return Transform2D(along, along.orthogonal(), route[k - 1].lerp(route[k], share))


## Metres from a point to the lines that are kept free, the route and the direct
## ways down its forks (INF where they are further off than need)
func line_distance(p: Vector2, need: float) -> float:
	return p.distance_to(nearest_on_lines(p, need))


## The point of these lines that is nearest (Vector2.INF: none within need)
func nearest_on_lines(p: Vector2, need: float) -> Vector2:
	var node := node_of(p)
	var nearest := Vector2.INF
	var best := INF
	if node_away[node] < need + NODE_REACH + float(ROUTE_STEP):
		var k := node_route[node] - 1
		var reach := ROUTE_STEP + int(NODE_REACH) + 5
		for j in range(maxi(k - reach, 0), mini(k + reach, route.size() - 1)):
			var on := Geometry2D.get_closest_point_to_segment(p, route[j], route[j + 1])
			var away := p.distance_squared_to(on)
			if away < best:
				best = away
				nearest = on
	if not _node_fork.is_empty() and _node_fork.has(node):
		var part: Vector2i = _node_fork[node]
		for j in range(maxi(part.x - 1, 0), mini(part.y + 1, _forks.size() - 1)):
			if not _fork_starts.has(j + 1):
				var on := Geometry2D.get_closest_point_to_segment(p, _forks[j], _forks[j + 1])
				var away := p.distance_squared_to(on)
				if away < best:
					best = away
					nearest = on
	return nearest


## Clear of the lines, the lips, the gates, the summit, both camps and the edge of
## the world?
func is_clear(p: Vector2, kind: int, collider_radius: float, footprint: float) -> bool:
	var margin := footprint + 3.0
	var at := p - origin
	if at.x < margin or at.y < margin or at.x > float(width) * cell - margin or at.y > float(depth) * cell - margin:
		return false
	var solid := collider_radius > 0.0
	if _summit != Vector2.INF:
		var keep := TerrainScatter.SUMMIT_CLEARANCE + collider_radius if solid else TerrainScatter.SUMMIT_SMALL_CLEARANCE + footprint
		if p.distance_squared_to(_summit) < keep * keep:
			return false
	if _camp != Vector2.INF:
		var keep := TerrainScatter.BASE_CAMP_CLEARANCE + collider_radius if solid else TerrainScatter.BASE_CAMP_SMALL_CLEARANCE + footprint
		if kind == Kind.CONIFER or kind == Kind.SNAG or kind == Kind.LOG:
			keep = TerrainScatter.BASE_CAMP_TREE_CLEARANCE + collider_radius
		if p.distance_squared_to(_camp) < keep * keep:
			return false
	if _high_camp != Vector2.INF:
		var keep := (TerrainScatter.HIGH_CAMP_CLEARANCE if solid else TerrainScatter.HIGH_CAMP_SMALL_CLEARANCE) + footprint
		if p.distance_squared_to(_high_camp) < keep * keep:
			return false
	if solid and not _node_strips.is_empty():
		for strip: Strip in _node_strips.get(node_of(p), []):
			if strip.touches(p, collider_radius):
				return false
	var keep_route := TerrainScatter.SMALL_CLEARANCE + footprint
	if solid:
		keep_route = TerrainScatter.CORRIDOR_CLEARANCE + collider_radius
		if kind == Kind.CONIFER:
			keep_route = maxf(keep_route, TerrainScatter.BRANCH_CLEARANCE + footprint)
	return line_distance(p, keep_route) >= keep_route


## May this kind stand on a vertex at all?
func suits(p: Vector2, i: int, kind: int, size: float) -> bool:
	var steep := slope_of(i)
	if kind == Kind.SERAC:
		return steep >= TerrainScatter.STRAY_SERAC_SLOPE - 3.0 and steep <= TerrainScatter.MAX_SERAC_SLOPE and _reader.is_glacier(i)
	if steep > TerrainScatter.MAX_ROCK_SLOPE or _reader.is_glacier(i):
		return false
	var surface := surface_of(i)
	if surface == GameEnums.SurfaceType.ICE:
		return false
	match kind:
		Kind.BOULDER:
			return steep <= (TerrainScatter.MAX_BOULDER_SLOPE if size < 2.6 else TerrainScatter.MAX_LANDMARK_SLOPE) and not is_cliff_near(p, i, maxf(2.0, size * 0.6))
		Kind.ROCK:
			return steep <= (TerrainScatter.MAX_BOULDER_SLOPE if is_snow(surface) else TerrainScatter.MAX_ROCK_SLOPE)
		Kind.TUFT:
			return steep <= TerrainScatter.MAX_BOULDER_SLOPE
	if steep > TerrainScatter.MAX_TREE_SLOPE or is_cliff_near(p, i, 4.0):
		return false
	return _heights[i] <= treeline + (SHRUB_BELT if kind == Kind.SHRUB else 0.0)


# =============================================================================
# ONE THING
# =============================================================================

## Set one thing on the ground if it may stand there: right ground, clear of all
## that is kept free, room among the others, and its collider inside the square
## of its own chunk with half a gap to spare: then nobody has to ask the chunk
## next door. (What is known to all chunks may lie ANYWHERE.) heap: whose pieces
## may touch one another (0 = none). It is entered in the last of the rooms.
## Null when refused.
func make(kind: int, p: Vector2, size: float, rng: RandomNumberGenerator, rooms: Array[ScatterRoom], square: Rect2, heap: int = 0) -> TerrainScatter.ScatterObject:
	if not square.has_point(p):
		return null
	var i := vertex_of(p)
	if i < 0 or not suits(p, i, kind, size):
		return null
	var on_snow := is_snow(surface_of(i))
	var variant := pick_variant(kind, size, on_snow, false, rng)
	var footprint := size * rings.half_width(kind, variant)
	var collider_radius := 0.0
	var gap := TerrainScatter.WALK_GAP
	match kind:
		Kind.BOULDER:
			if size >= TerrainScatter.MIN_COLLIDER_BOULDER:
				collider_radius = snappedf(footprint * 0.8, 0.05)
		Kind.SERAC:
			collider_radius = snappedf(footprint * 0.85, 0.05)
			gap = TerrainScatter.SERAC_GAP
	if collider_radius <= 0.0:
		gap = 0.25 * size
	else:
		if not square.grow(-collider_radius - TerrainScatter.CHUNK_EDGE).has_point(p):
			return null
	if not is_clear(p, kind, collider_radius, footprint):
		return null
	for room in rooms:
		if not room.has_room(p, collider_radius, gap, heap):
			return null

	var ground := ground_at(p)
	var gradient := Vector2(ground.y, ground.z)
	var yaw := rng.randf_range(0.0, TAU)
	if kind == Kind.SHRUB and variant == TerrainScatter.MAT_SHRUB:
		yaw = TerrainScatter.LEE.angle() + rng.randf_range(-0.35, 0.35)
	var height := size * rings.height_of(kind, variant)
	var tilt := 0.0
	var sink := 0.0
	match kind:
		Kind.SHRUB:
			tilt = 0.7
			sink = size * 0.12
		Kind.TUFT:
			tilt = 1.0
			sink = 0.02
		Kind.ROCK:
			tilt = 1.0
			sink = height * (rng.randf_range(0.1, 0.35) if on_snow else 0.1)
		Kind.BOULDER:
			tilt = 0.85
			sink = height * (rng.randf_range(0.1, 0.4) if on_snow else rng.randf_range(0.05, 0.18))
		Kind.SERAC:
			tilt = 0.35
			sink = size * 0.08
	if size > 1.1:
		gradient = grid.gradient(i)
	var basis := settled(gradient, tilt, yaw)
	if kind == Kind.BOULDER or kind == Kind.ROCK:
		basis = basis * Basis(Vector3.RIGHT, rng.randf_range(-0.12, 0.12))
	if collider_radius > 0.0 and size >= TerrainScatter.SHAPED_FROM:
		# (a collider with the shape of its mesh reaches as far as that does)
		var to_line := nearest_on_lines(p, TerrainScatter.CORRIDOR_CLEARANCE + size) - p
		var free := to_line.length() - TerrainScatter.CORRIDOR_CLEARANCE
		to_line = to_line.normalized() if free < size else Vector2.ZERO
		var strips: Array = _node_strips.get(node_of(p), [])
		for solid in rings.solids_of(kind, variant):
			var area := (Transform3D(basis * (size + 0.05), Vector3.ZERO) * solid)
			for corner in area:
				var out := Vector2(corner.x, corner.z)
				if out.dot(to_line) > free or not square.grow(-TerrainScatter.CHUNK_EDGE).has_point(p + out):
					return null
				for strip: Strip in strips:
					if strip.touches(p + out, 0.0):
						return null
	var hollow := hollow_under(p, basis, ground.x, footprint * 0.8)
	# A big one can bridge a dip its outermost edge does not reach
	if size > 1.1:
		hollow = maxf(hollow, hollow_under(p, basis, ground.x, footprint * 0.55))
	# A big block stands firm, or it looks about to fall
	if hollow > height * (0.45 if size < 2.6 else 0.22):
		return null

	var obj := TerrainScatter.ScatterObject.new()
	obj.kind = kind
	obj.variant = variant
	obj.size = size
	obj.footprint = footprint
	obj.basis = basis
	obj.position = Vector3(p.x, ground.x - sink - hollow, p.y)
	obj.placed_height = obj.position.y
	if collider_radius > 0.0:
		obj.collider_radius = collider_radius
		obj.collider_height = snappedf(height * 0.85, 0.1)
		rooms[-1].add(p, collider_radius, TerrainScatter.SERAC_GAP if kind == Kind.SERAC else 0.0, heap)
	return obj


## A trunk lying in the forest: both ends on the ground, no hump or hollow under
## its middle
func make_log(p: Vector2, rng: RandomNumberGenerator, rooms: Array[ScatterRoom], square: Rect2) -> TerrainScatter.ScatterObject:
	var length := rng.randf_range(3.5, 8.0)
	var half := Vector2.from_angle(rng.randf() * TAU) * length * 0.5
	var radius := snappedf(clampf(0.045 * length, 0.15, 0.35), 0.05)
	var inside := square.grow(-radius - TerrainScatter.CHUNK_EDGE)
	var i := vertex_of(p)
	if i < 0 or not inside.has_point(p - half) or not inside.has_point(p + half) or not suits(p, i, Kind.LOG, length):
		return null
	if not is_clear(p, Kind.LOG, length * 0.5 + radius, length * 0.5):
		return null
	var pieces := ceili(length)
	for n in range(pieces + 1):
		for room in rooms:
			if not room.has_room(p + half * (2.0 * float(n) / float(pieces) - 1.0), radius, 0.3):
				return null
	var from := ground_at(p - half).x
	var to := ground_at(p + half).x
	var middle := ground_at(p).x
	var hump := middle - (from + to) * 0.5
	if hump > radius * 0.8 or hump < -0.3:
		return null
	var along := Vector3(half.x * 2.0, to - from, half.y * 2.0).normalized()
	var across := along.cross(Vector3.UP).normalized()
	var obj := TerrainScatter.ScatterObject.new()
	obj.kind = Kind.LOG
	obj.variant = rng.randi_range(0, int(TerrainScatter.VARIANTS[Kind.LOG]) - 1)
	obj.size = length
	obj.footprint = length * 0.5
	obj.basis = Basis(along, across.cross(along), across)
	obj.position = Vector3(p.x, minf(middle, (from + to) * 0.5) - 0.06, p.y)
	obj.placed_height = obj.position.y
	obj.collider_radius = radius
	obj.collider_height = radius * 2.0
	for n in range(pieces + 1):
		rooms[-1].add(p + half * (2.0 * float(n) / float(pieces) - 1.0), radius + 0.05)
	return obj


## Which mesh: a boulder or a stone for this ground, a tree for this place
## (stormy: at the forest's upper edge and beyond)
func pick_variant(kind: int, size: float, on_snow: bool, stormy: bool, rng: RandomNumberGenerator) -> int:
	var count := int(TerrainScatter.VARIANTS[kind])
	match kind:
		Kind.BOULDER, Kind.ROCK:
			var bare := int(TerrainScatter.BARE_VARIANTS[kind])
			var picked := rng.randi_range(bare, count - 1) if on_snow else rng.randi_range(0, bare - 1)
			# As big as a house a slab or a wedge is a white board
			if kind == Kind.BOULDER and size >= TerrainScatter.FLAT_BOULDER and ScatterRings.BOULDER_STYLES[picked] in [ScatterMeshes.Boulder.SLAB, ScatterMeshes.Boulder.WEDGE]:
				return bare if on_snow else 0
			return picked
		Kind.CONIFER:
			var trees: Array[int] = TerrainScatter.FOREST_TREES
			if stormy:
				trees = TerrainScatter.STORM_TREES
			elif size < 3.6:
				trees = TerrainScatter.YOUNG_TREES
			return trees[rng.randi_range(0, trees.size() - 1)]
	return rng.randi_range(0, count - 1)


## Upright, or leaning with the ground (tilt 0-1), turned by yaw. gradient: rise
## per metre along x and z
static func settled(gradient: Vector2, tilt: float, yaw: float) -> Basis:
	if tilt <= 0.0:
		return Basis(Vector3.UP, -yaw)
	var up := Vector3(-gradient.x * tilt, 1.0, -gradient.y * tilt).normalized()
	var side := Vector3(cos(yaw), 0.0, sin(yaw))
	var right := (side - up * side.dot(up)).normalized()
	return Basis(right, up, right.cross(up))


## How far the ground falls away under the edge of a footprint that rests at
## height on it (metres; 0 = it touches all round)
func hollow_under(p: Vector2, basis: Basis, height: float, radius: float) -> float:
	var hollow := 0.0
	for direction: Vector3 in [basis.x, -basis.x, basis.z, -basis.z]:
		var out := direction * radius
		hollow = maxf(hollow, height + out.y - ground_at(p + Vector2(out.x, out.z)).x)
	return hollow
