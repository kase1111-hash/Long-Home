class_name RouteSurvey
extends RefCounted
## The guidebook of the mountain that is loaded: the lines it would describe,
## each one measured (RouteMetrics): grade, book time, abseils, a pitch-by-pitch
## topo.
##
##   Normal route  the easiest way off (on procedural terrain, the way the
##                 mountain was built round, which slips through its cliff bands)
##   Face direct   the fall line: short, steep, the steep side of every fork, the
##                 cliff bands abseiled
##   Snow line     stays on snow and off steep ground: long gentle ways, ridden
##   Rib           a quieter line off to one side, over steeper ground
##
## Drawing it takes a second or two (RouteDrawing). go_on() does a little of it,
## RouteSurveyor goes on with it while the game runs, and survey() does all that
## is left in one piece. It is kept until the next mountain, or a new day on this
## one.
##
## All of this lives on paper: the guidebook and the planning map. Nothing is
## drawn or marked on the mountain itself.

# =============================================================================
# CONSTANTS
# =============================================================================

enum Style { NORMAL, DIRECT, SNOW, RIB }

## A line that keeps this close to another one (metres) for this much of its
## length is the same line. (There are few ways through the cliff bands: most
## lines meet there.)
const SAME_WITHIN := 15.0
const SAME_SHARE := 0.65
## Douglas-Peucker tolerance for planning-map waypoints (metres)
const WAYPOINT_TOLERANCE := 3.0
## The rib keeps at least this far off the normal route and the snow line where it
## can (metres), and what each metre nearer costs
const RIB_AVOID_DISTANCE := 120.0
const RIB_AVOID_COST := 0.04
## The snow line shows other slopes than the normal route where there are any
const SNOW_AVOID_DISTANCE := 150.0
const SNOW_AVOID_COST := 0.03
## What each metre away from the straight way down costs the direct line
const DRIFT_COST := 0.02
## A path is near a line within this (metres): slopes are wide, and nobody rides
## down the middle of them
const MATCH_TOLERANCE := 30.0
## Glacier steeper than this is an icefall (degrees); every line pays to cross it
const ICEFALL_SLOPE := 30.0
const ICEFALL_COST := 3.0
## Whoever has walked less than this share of a line has not followed it
const SHARE_WALKED := 0.5

const STYLE_IDS := {
	Style.NORMAL: "normal",
	Style.DIRECT: "direct",
	Style.SNOW: "snow",
	Style.RIB: "rib",
}

## Map ink per style (muted, printed-map colours)
const STYLE_COLORS := {
	Style.NORMAL: Color(0.12, 0.45, 0.32, 0.95),
	Style.DIRECT: Color(0.62, 0.14, 0.12, 0.95),
	Style.SNOW: Color(0.12, 0.3, 0.62, 0.95),
	Style.RIB: Color(0.42, 0.2, 0.52, 0.95),
}

const FEATURE_WORDS: Array[String] = [
	"Raven", "Grey", "Hidden", "Lantern", "Widow's", "Pilgrim's", "Shepherd's",
	"Iron", "Glass", "Long", "Quiet", "Broken", "Hermit's", "Cold", "Silver", "Ash"
]

const COMPASS_8: Array[String] = [
	"North", "North-East", "East", "South-East", "South", "South-West", "West", "North-West"
]


# =============================================================================
# DATA
# =============================================================================

## One line in the guidebook
class GuideRoute:
	var id: String = ""
	var style: int = Style.NORMAL
	var name: String = ""
	## In the printed guide (false = notes from the hut book, learnt on the mountain)
	var published: bool = true
	## Summit to base camp, ground height
	var line: PackedVector3Array = PackedVector3Array()
	## Intermediate points for the planning map (endpoints excluded)
	var waypoints: PackedVector3Array = PackedVector3Array()
	## Measured going down
	var metrics: RouteMetrics.Result = null
	## Measured going up (filled on demand by get_ascent_metrics)
	var ascent_metrics: RouteMetrics.Result = null
	var description: String = ""
	var color: Color = Color.BLACK

	## The part of it a full route climbs: from the high camp to the summit
	func get_ascent_line() -> PackedVector3Array:
		return HighCamp.climb_along(line, HighCamp.place_on(ServiceLocator.get_service("TerrainService") as TerrainService))

	func get_ascent_metrics(terrain: TerrainService) -> RouteMetrics.Result:
		if ascent_metrics == null and terrain != null:
			ascent_metrics = RouteMetrics.measure(get_ascent_line(), terrain)
		return ascent_metrics

	## Can this line be climbed on foot (no abseil pitch in the way)?
	func is_ascent_possible(terrain: TerrainService) -> bool:
		var up := get_ascent_metrics(terrain)
		return up != null and not up.ascent_blocked


## The guidebook, as far as it is drawn
static var _drawing: RouteDrawing = null


# =============================================================================
# PUBLIC API
# =============================================================================

## The guidebook for the loaded terrain. What is still to be drawn of it is drawn
## now, in one piece: for tests and tools. While somebody is looking, ask is_drawn()
## and let a RouteSurveyor draw it.
static func survey(terrain: TerrainService) -> Array[GuideRoute]:
	while not go_on(terrain, RouteDrawing.NEVER):
		pass
	return lines(terrain)


## Draw on until this time (Time.get_ticks_usec). True when the guidebook is there
## (also when there is no mountain to draw).
static func go_on(terrain: TerrainService, until_usec: int) -> bool:
	if terrain == null or not terrain.is_loaded():
		return true
	if _drawing == null or not _drawing.fits(terrain):
		_drawing = RouteDrawing.new()
		_drawing.begin(terrain)
		if Time.get_ticks_usec() >= until_usec:
			return false
	var was_done := _drawing.is_done()
	if not _drawing.step(until_usec):
		return false
	if not was_done:
		print("[RouteSurvey] %d lines on %s, drawn in %d ms: %s" % [
			_drawing.routes.size(), terrain.current_mountain, _drawing.usec / 1000,
			", ".join(_drawing.routes.map(func(r: GuideRoute) -> String: return "%s %s %s" % [r.name, r.metrics.grade, RouteMetrics.format_minutes(r.metrics.minutes)]))
		])
	return true


## Is the guidebook for the loaded terrain there?
static func is_drawn(terrain: TerrainService) -> bool:
	return _drawing != null and _drawing.fits(terrain) and _drawing.is_done()


## How far it has come (0-1)
static func get_progress(terrain: TerrainService) -> float:
	return _drawing.get_progress() if _drawing != null and _drawing.fits(terrain) else 0.0


## The lines that are drawn (all of them once is_drawn() says so)
static func lines(terrain: TerrainService) -> Array[GuideRoute]:
	var routes: Array[GuideRoute] = []
	if _drawing != null and _drawing.fits(terrain):
		routes.assign(_drawing.routes)
	return routes


## The normal route as waypoints for a plan, known before the book is drawn (none
## on a mountain that was not built round a line)
static func normal_waypoints(terrain: TerrainService) -> PackedVector3Array:
	if terrain == null or terrain.corridor.size() < 3:
		return PackedVector3Array()
	var line := PackedVector3Array([terrain.start_position])
	line.append_array(RouteDrawing.along_corridor(terrain.corridor))
	line.append(terrain.goal_position)
	return simplify(line, WAYPOINT_TOLERANCE)


## Forget the guidebook (tests)
static func clear_cache() -> void:
	_drawing = null


## The guidebook line a climb follows best, or null. (The climb of a full route
## is only the part of a line above the high camp; see match_route)
static func match_climb(path: PackedVector3Array, routes: Array[GuideRoute]) -> GuideRoute:
	var climbs: Array[GuideRoute] = []
	var whole: Array[GuideRoute] = []
	for route in routes:
		var climb := GuideRoute.new()
		climb.line = route.get_ascent_line()
		if _length_xz(path) >= 0.5 * _length_xz(climb.line):
			climbs.append(climb)
			whole.append(route)
	var matched := match_route(path, climbs)
	return whole[climbs.find(matched)] if matched != null else null


## The guidebook line this travelled path follows best, or null (fraction of
## the path within tolerance must reach min_share). Where lines run together it is
## the first in the book: the normal route before its variants
static func match_route(path: PackedVector3Array, routes: Array[GuideRoute], tolerance: float = MATCH_TOLERANCE, min_share: float = 0.7) -> GuideRoute:
	var best: GuideRoute = null
	var best_share := 0.0
	var path_length := _length_xz(path)
	for route in routes:
		# A few metres near both ends is not the line: most of it must be walked
		if route.metrics != null and path_length < SHARE_WALKED * route.metrics.length:
			continue
		var share := share_near(path, route.line, tolerance)
		if share >= min_share and share > best_share:
			best_share = share
			best = route
	return best


## Is this the line that another one takes, but for a detour here and there?
static func is_same_line(line: PackedVector3Array, other: PackedVector3Array) -> bool:
	return share_near(line, other, SAME_WITHIN) >= SAME_SHARE


## Can this path follow a line of the mountain's guidebook at all? (It may not be
## drawn yet: a path that is too short for any line need not wait for it.)
static func may_follow_a_line(path: PackedVector3Array, terrain: TerrainService) -> bool:
	if terrain == null or path.size() < 2:
		return false
	# (No line is shorter than the straight way from the summit to base camp)
	var straight := Vector2(terrain.goal_position.x - terrain.start_position.x, terrain.goal_position.z - terrain.start_position.z)
	return _length_xz(path) >= SHARE_WALKED * straight.length()


## Fraction of the path (by length, sampled every few metres) within
## tolerance of the line (XZ)
static func share_near(path: PackedVector3Array, line: PackedVector3Array, tolerance: float) -> float:
	if path.is_empty() or line.size() < 2:
		return 0.0
	# The points of the line by squares as wide as the tolerance: what is near a
	# place lies in its square or in one of the eight round it
	var squares := {}
	for p in densified(line, 4.0):
		var square := Vector2i((p / tolerance).floor())
		if squares.has(square):
			(squares[square] as Array).append(p)
		else:
			squares[square] = [p]
	var samples := densified(path, 5.0) if path.size() >= 2 else PackedVector2Array([Vector2(path[0].x, path[0].z)])
	var near := 0
	var counted := 0
	for i in range(0, samples.size(), maxi(1, samples.size() / 300)):
		counted += 1
		if _is_near(samples[i], squares, tolerance):
			near += 1
	return float(near) / float(maxi(counted, 1))


static func _is_near(p: Vector2, squares: Dictionary, tolerance: float) -> bool:
	var home := Vector2i((p / tolerance).floor())
	for z in range(home.y - 1, home.y + 2):
		for x in range(home.x - 1, home.x + 2):
			for q: Vector2 in squares.get(Vector2i(x, z), []):
				if p.distance_squared_to(q) <= tolerance * tolerance:
					return true
	return false


# =============================================================================
# WHAT THE GROUND COSTS EACH LINE
# =============================================================================

## Per-metre cost of a place for a style (1 = easy ground). slope: degrees there;
## worst: the steepest of the ground round it, which is what bars the way
static func node_cost(style: int, slope: float, worst: float, cliff_distance: float, on_snow: bool, on_glacier: bool) -> float:
	var cost := 1.0
	var rope: bool = worst >= GameEnums.SLOPE_THRESHOLDS.rappel_min
	# Crevassed ice: the safe lines skirt it, the ski line takes it with care.
	# An icefall (the glacier steepening over a rock step: seracs overhead, a
	# maze of open slots) is what every guidebook line goes round
	if on_glacier:
		match style:
			Style.NORMAL:
				cost += 1.5
			Style.RIB:
				cost += 1.0
			Style.DIRECT:
				cost += 0.4
			Style.SNOW:
				cost += 0.2
		if slope > ICEFALL_SLOPE:
			cost += ICEFALL_COST
	match style:
		Style.NORMAL:
			if slope > 18.0:
				cost += (slope - 18.0) * 0.08
			if worst > 28.0:
				cost += (worst - 28.0) * 0.6
			if worst > 35.0:
				cost += 15.0
			if rope:
				cost += 80.0
			if cliff_distance < 15.0:
				cost += (15.0 - cliff_distance) * 0.25
			if not on_snow:
				cost += 0.2
		Style.DIRECT:
			# Straight down, and rather over steep ground than round it
			if slope < 24.0:
				cost += 1.0
			if worst > 42.0:
				cost += 0.8
			if rope:
				cost += 4.0
			if cliff_distance < 6.0:
				cost += 0.3
		Style.SNOW:
			# Snow that runs by itself without running away, well clear of the cliffs
			if not on_snow:
				cost += 5.0
			if slope < 12.0:
				cost += 0.8
			if slope > 32.0:
				cost += (slope - 32.0) * 0.4
			if worst > 42.0:
				cost += 12.0
			if rope:
				cost += 100.0
			if cliff_distance < 25.0:
				cost += (25.0 - cliff_distance) * 0.2
		Style.RIB:
			if slope > 25.0:
				cost += (slope - 25.0) * 0.12
			if worst > 40.0:
				cost += 6.0
			if rope:
				cost += 60.0
			if cliff_distance < 10.0:
				cost += (10.0 - cliff_distance) * 0.2
	return cost


## Cost for climbing back uphill on the way down, per metre of rise
static func uphill_cost(style: int) -> float:
	return 3.0 if style == Style.DIRECT else 6.0


## Cost per metre where the ground between two places is steeper than 35 degrees,
## and than 50
static func steep_step_cost(style: int) -> float:
	match style:
		Style.DIRECT:
			return 0.0
		Style.SNOW:
			return 12.0
	return 15.0


static func rope_step_cost(style: int) -> float:
	match style:
		Style.DIRECT:
			return 4.0
		Style.RIB:
			return 60.0
		Style.SNOW:
			return 100.0
	return 80.0


# =============================================================================
# INTO THE BOOK
# =============================================================================

## Douglas-Peucker in XZ; returns the kept interior points (endpoints dropped,
## they are the summit and base camp on the planning map)
static func simplify(line: PackedVector3Array, tolerance: float) -> PackedVector3Array:
	var keep := PackedByteArray()
	keep.resize(line.size())
	if line.size() < 3:
		return PackedVector3Array()
	keep[0] = 1
	keep[line.size() - 1] = 1
	var stack: Array[Vector2i] = [Vector2i(0, line.size() - 1)]
	while not stack.is_empty():
		var span: Vector2i = stack.pop_back()
		var a := Vector2(line[span.x].x, line[span.x].z)
		var b := Vector2(line[span.y].x, line[span.y].z)
		var worst := -1.0
		var worst_index := -1
		for i in range(span.x + 1, span.y):
			var p := Vector2(line[i].x, line[i].z)
			var d := segment_distance(p, a, b)
			if d > worst:
				worst = d
				worst_index = i
		if worst > tolerance and worst_index > 0:
			keep[worst_index] = 1
			stack.append(Vector2i(span.x, worst_index))
			stack.append(Vector2i(worst_index, span.y))
	var points := PackedVector3Array()
	for i in range(1, line.size() - 1):
		if keep[i] == 1:
			points.append(line[i])
	return points


static func route_name(route: GuideRoute, seed_value: int, face: String, normal: GuideRoute) -> String:
	var style := route.style
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value + style * 7919
	var word := FEATURE_WORDS[rng.randi_range(0, FEATURE_WORDS.size() - 1)]
	match style:
		Style.NORMAL:
			return "Normal Route"
		Style.DIRECT:
			return "%s Face Direct" % face
		Style.SNOW:
			if route.metrics != null and route.metrics.sustained_slope >= 36.0:
				return "%s Couloir" % word
			return "%s Snowfield" % word
		Style.RIB:
			var side := _side_name(route.line, normal.line if normal != null else PackedVector3Array())
			return "%s %s" % [side, "Spur" if rng.randf() < 0.4 else "Rib"]
	return "Unnamed line"


static func describe(route: GuideRoute) -> String:
	var m := route.metrics
	var lead := ""
	match route.style:
		Style.NORMAL:
			lead = "The way most parties come down. It finds the easiest ground on the mountain"
			if m.rappels == 0:
				lead += " and slips through the cliff bands on snow ramps. Long, but never hard."
			else:
				lead += ", though the rope still comes out."
		Style.DIRECT:
			if m.rappels > 0:
				lead = "Straight down the fall line: the shortest way, and a committing one. The cliff bands are abseiled, not avoided, and once the rope is pulled there is no way back up."
			else:
				lead = "Straight down the fall line: steeper than the normal route, and shorter."
		Style.SNOW:
			lead = "Keeps to snow the whole way: the ski and glissade line. Fast when the snow is good; know where it runs out before you commit."
		Style.RIB:
			lead = "A quieter line off to one side of the face, over steeper ground and well away from the normal route."
	var facts: Array[String] = []
	if m.rappels > 0:
		facts.append("%d abseil%s (longest %d m): %d m rope minimum" % [m.rappels, "" if m.rappels == 1 else "s", roundi(m.longest_rappel), roundi(m.min_rope_length)])
	if m.crampons_advised:
		facts.append("crampons")
	if m.exposure > 0.15:
		facts.append("exposed")
	if m.glacier_metres > 30.0:
		facts.append("crosses the glacier (probe ahead)")
	if m.snow_fraction > 0.85 and m.rappels == 0 and m.max_slope < 45.0:
		facts.append("skiable")
	if not facts.is_empty():
		var joined := ", ".join(facts)
		lead += " " + joined.substr(0, 1).to_upper() + joined.substr(1) + "."
	return lead


## Which side of the normal route a line keeps to, as a compass word
static func _side_name(line: PackedVector3Array, normal: PackedVector3Array) -> String:
	if line.size() < 2 or normal.size() < 2:
		return "East"
	var along := Vector2(line[line.size() - 1].x - line[0].x, line[line.size() - 1].z - line[0].z).normalized()
	var offset := Vector2.ZERO
	var samples := 0
	var dense := densified(normal, 8.0)
	for i in range(0, line.size(), maxi(1, line.size() / 40)):
		var p := Vector2(line[i].x, line[i].z)
		var nearest := _nearest_point(p, dense)
		offset += p - nearest
		samples += 1
	offset /= float(maxi(samples, 1))
	# Remove the along-face part: what is left points to the side
	offset -= along * offset.dot(along)
	if offset.length() < 0.01:
		offset = Vector2(-along.y, along.x)
	return compass(offset)


## 8-point compass word for a horizontal direction (-Z is north, +X east)
static func compass(direction: Vector2) -> String:
	var bearing := fposmod(rad_to_deg(atan2(direction.x, -direction.y)), 360.0)
	var index := int(round(bearing / 45.0)) % 8
	return COMPASS_8[index]


# =============================================================================
# GEOMETRY HELPERS
# =============================================================================

## Corners cut, iterations times over (Chaikin)
static func rounded(points: PackedVector2Array, iterations: int) -> PackedVector2Array:
	var current := points
	for _k in range(iterations):
		if current.size() < 3:
			return current
		var next := PackedVector2Array()
		next.append(current[0])
		for i in range(current.size() - 1):
			var a := current[i]
			var b := current[i + 1]
			next.append(a.lerp(b, 0.25))
			next.append(a.lerp(b, 0.75))
		next.append(current[current.size() - 1])
		current = next
	return current


## Points along a line (XZ) no further apart than spacing
static func densified(line: PackedVector3Array, spacing: float) -> PackedVector2Array:
	var dense := PackedVector2Array()
	for i in range(line.size() - 1):
		var a := Vector2(line[i].x, line[i].z)
		var b := Vector2(line[i + 1].x, line[i + 1].z)
		var steps := maxi(1, int(ceil(a.distance_to(b) / spacing)))
		for k in range(steps):
			dense.append(a.lerp(b, float(k) / float(steps)))
	if not line.is_empty():
		dense.append(Vector2(line[line.size() - 1].x, line[line.size() - 1].z))
	return dense


static func _length_xz(line: PackedVector3Array) -> float:
	var length := 0.0
	for i in range(1, line.size()):
		length += Vector2(line[i].x - line[i - 1].x, line[i].z - line[i - 1].z).length()
	return length


static func _nearest_point(p: Vector2, points: PackedVector2Array) -> Vector2:
	var best := INF
	var best_point := p
	for q in points:
		var d := p.distance_squared_to(q)
		if d < best:
			best = d
			best_point = q
	return best_point


static func segment_distance(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var length_sq := ab.length_squared()
	if length_sq < 0.000001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / length_sq, 0.0, 1.0)
	return p.distance_to(a + ab * t)
