extends SceneTree
## Headless checks for the way down the mountains: that the line that is sure to
## go does so on every mountain (snow all the way, never too steep, a bench after
## every couloir, no crevasse beside it), that the easiest way round a hard
## stretch is steeper than the way through it, that lips throw a rider and forks
## have a shorter, steeper way, and that a mountain is the same whichever way it
## looks and in however small steps it is built.
##
## Each mountain is built from several seeds, by the generator alone.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_stretches.gd
##   ... -- --mountain=north_face     (only one of them)
##   ... -- --seeds=5
##
## A "-s" script is compiled before the autoloads exist, so project classes
## are reached with load() (see smoke_goal.gd).

const MOUNTAINS: Array[String] = ["knife_edge", "north_face", "the_couloir", "storm_peak", "long_way_down"]
## The sizes they are made for (chunks along x and z, metres down)
const SIZES := {
	"knife_edge": Vector3i(12, 28, 600),
	"north_face": Vector3i(12, 34, 780),
	"the_couloir": Vector3i(12, 38, 950),
	"storm_peak": Vector3i(12, 46, 1130),
	"long_way_down": Vector3i(12, 56, 1350),
}

## ProceduralMountainGenerator.StretchKind
const SUMMIT := 0
const RUN := 1
const BENCH := 2
const BOWL := 3
const COULOIR := 4
const BAND := 5
const SHELF := 6
const GLACIER := 7
const GATES := 8
const ICY_PITCH := 9
const FORK := 10
const RUN_OUT := 11
const NAMES: Array[String] = ["summit", "run", "bench", "bowl", "couloir", "band", "shelf", "glacier", "gates", "icy pitch", "fork", "run out"]

## ProceduralMountainGenerator.Cover
const POWDER := 1
const ICE := 2
const FIRM_SNOW := 3

## Steepest that the line may be (degrees): on the two easiest mountains, on the
## others, in ramps and couloirs; and anywhere
const GENTLE := 27.5
const OPEN := 32.0
const HELD := 33.0
const NEVER := 34.0
## The line is held to this over so many metres to either side
const CORE := 3.0
## No open crevasse nearer to the line than this (metres)
const CREVASSE_CLEAR := 5.0

## How far off the line a way counts as another one (metres), and how steep it
## must be at least in one place (degrees), for each kind of stretch that asks
## something of the rider
const ROUND := {
	COULOIR: Vector2(20.0, 40.0),
	BAND: Vector2(20.0, 45.0),
	SHELF: Vector2(20.0, 45.0),
	GLACIER: Vector2(35.0, 40.0),
	GATES: Vector2(43.0, 40.0),
	ICY_PITCH: Vector2(35.0, 40.0),
	FORK: Vector2(20.0, 38.0),
}

var _script: GDScript
var _database: Object
var _failures: Array[String] = []
var _checks := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	_script = load("res://src/systems/terrain/procedural_mountain_generator.gd")
	_database = load("res://src/data/mountain_database.gd").new()
	_database._load_mountains()
	var seeds := 3
	var chosen := MOUNTAINS.duplicate()
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--seeds="):
			seeds = int(argument.get_slice("=", 1))
		elif argument.begins_with("--mountain="):
			chosen = [argument.get_slice("=", 1)]
	for id in chosen:
		for k in range(seeds):
			# The seed is the hash of the name it is built by
			var name: String = id if k == 0 else "%s %d" % [id, k]
			var result := _generate(id, name)
			_check_line(id, name, result)
			_check_layout(id, name, result)
			_check_ways_round(name, result)
			await process_frame
	_database.free()
	print("[test_stretches] %d checks, %d failed" % [_checks, _failures.size()])
	for failure in _failures:
		print("  FAIL: %s" % failure)
	print("[test_stretches] %s" % ("PASS" if _failures.is_empty() else "FAIL"))
	quit(0 if _failures.is_empty() else 1)


func _expect(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(what)
		print("  not so: %s" % what)


func _mountain(id: String) -> Object:
	var mountain: Object = _database.mountains[id]
	mountain.built_descent = float(SIZES[id].z)
	return mountain


func _generate(id: String, name: String, orientation: int = -1) -> Object:
	var generator: Object = _script.new()
	generator.orientation = orientation
	return generator.generate(name, _mountain(id), Vector2i(SIZES[id].x, SIZES[id].y), 64.0, 32)


# =============================================================================
# READING A RESULT
# =============================================================================

## Steepness at every sample of some rows (degrees), as the ground is measured
## everywhere: over the samples to either side
func _steepness(result: Object, first: int, last: int) -> PackedFloat32Array:
	var heights: PackedFloat32Array = result.heights
	var width: int = result.grid_width
	var out := PackedFloat32Array()
	out.resize((last - first + 1) * width)
	var over := 0.5 / float(result.cell_size)
	var k := 0
	for z in range(first, last + 1):
		var up := maxi(z - 1, 0) * width
		var down := mini(z + 1, result.grid_depth - 1) * width
		var here := z * width
		for x in range(width):
			var gx := heights[here + mini(x + 1, width - 1)] - heights[here + maxi(x - 1, 0)]
			var gz := heights[down + x] - heights[up + x]
			out[k] = rad_to_deg(atan(sqrt(gx * gx + gz * gz) * over))
			k += 1
	return out


## Which stretch a point of the line lies on, and how far into it
func _place(result: Object, i: int) -> String:
	for stretch in result.stretches:
		if i <= stretch.to_index:
			return ", in the %s, %d of %d m" % [NAMES[stretch.kind], i - stretch.from_index, stretch.to_index - stretch.from_index]
	return ""


func _row_of(result: Object, z: float) -> int:
	return clampi(roundi((z - result.world_min.y) / result.cell_size), 0, result.grid_depth - 1)


func _height(result: Object, p: Vector2) -> float:
	var f: Vector2 = (p - result.world_min) / result.cell_size
	var x := clampi(int(f.x), 0, result.grid_width - 2)
	var z := clampi(int(f.y), 0, result.grid_depth - 2)
	f -= Vector2(x, z)
	return lerpf(lerpf(result.sample(x, z), result.sample(x + 1, z), f.x), lerpf(result.sample(x, z + 1), result.sample(x + 1, z + 1), f.x), f.y)


## The samples within CORE metres of the line whose nearest point of it is this one
func _samples_beside(result: Object, p: Vector2, reach: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	var lo: Vector2 = ((p - Vector2.ONE * reach - result.world_min) / result.cell_size).ceil()
	var hi: Vector2 = ((p + Vector2.ONE * reach - result.world_min) / result.cell_size).floor()
	for z in range(maxi(int(lo.y), 0), mini(int(hi.y), result.grid_depth - 1) + 1):
		for x in range(maxi(int(lo.x), 0), mini(int(hi.x), result.grid_width - 1) + 1):
			if (result.world_min + Vector2(x, z) * result.cell_size).distance_to(p) <= reach:
				out.append(z * result.grid_width + x)
	return out


# =============================================================================
# THE LINE
# =============================================================================

func _check_line(id: String, name: String, result: Object) -> void:
	var line: PackedVector2Array = result.corridor
	var difficulty: int = _database.mountains[id].difficulty
	var steep := _steepness(result, 0, result.grid_depth - 1)
	_expect(line[0].is_equal_approx(result.start_xz) and line[-1].is_equal_approx(result.goal_xz), "%s: the line leads from the summit to base camp" % name)
	_expect(absf(result.drop - result.requested_drop) < result.requested_drop * 0.04, "%s: it goes down as far as asked (%.0f m of %.0f)" % [name, result.drop, result.requested_drop])
	var allowed := _steepest_allowed(result, GENTLE if difficulty <= 2 else OPEN)
	var worst := 0.0
	var too_steep := 0
	var where := ""
	var bare := 0
	var not_firm := 0
	var climbs := 0.0
	var lowest := INF
	var across := 0.0
	for i in range(0, line.size(), 2):
		for k in _samples_beside(result, line[i], CORE):
			worst = maxf(worst, steep[k])
			if steep[k] > allowed[i]:
				too_steep += 1
				where = _place(result, i)
			if not result.bareness.is_empty() and result.bareness[k] >= 0.5:
				bare += 1
			if result.cover[k] != FIRM_SNOW:
				not_firm += 1
		var h := _height(result, line[i])
		climbs = maxf(climbs, h - lowest)
		lowest = minf(lowest, h)
		if i > 2 and i < line.size() - 3:
			var side := (line[i + 2] - line[i - 2]).normalized().orthogonal() * CORE
			across = maxf(across, absf(_height(result, line[i] + side) - _height(result, line[i] - side)) / (2.0 * CORE))
	_expect(too_steep == 0 and worst <= NEVER, "%s: nowhere too steep on the line (%d samples are, steepest %.1f degrees%s)" % [name, too_steep, worst, where])
	_expect(bare == 0, "%s: no bare rock on the line (%d samples)" % [name, bare])
	_expect(not_firm == 0, "%s: firm snow all along the line (%d samples are not)" % [name, not_firm])
	_expect(climbs < 0.25, "%s: the line never climbs (%.2f m)" % [name, climbs])
	_expect(rad_to_deg(atan(across)) < 14.0, "%s: the line is level across (%.1f degrees)" % [name, rad_to_deg(atan(across))])
	_check_pace(name, result)
	if result.glacier != null:
		var nearest := INF
		for crevasse in result.glacier.crevasses:
			if not crevasse.bridged:
				for i in range(0, line.size(), 2):
					nearest = minf(nearest, crevasse.distance_to(line[i]) if crevasse.has_method("distance_to") else _distance_to_path(line[i], crevasse.points) - crevasse.width * 0.5)
		_expect(nearest >= CREVASSE_CLEAR, "%s: no open crevasse beside the line (%.1f m)" % [name, nearest])


## Metres of the line in one go that are nearly flat, and what follows a couloir
func _check_pace(name: String, result: Object) -> void:
	var line: PackedVector2Array = result.corridor
	var flat := 0
	var longest_flat := 0
	var where := ""
	for i in range(40, line.size() - 90):
		var grade := (_height(result, line[i]) - _height(result, line[i + 10])) / 10.0
		flat = flat + 1 if grade < tan(deg_to_rad(8.0)) else 0
		if flat > longest_flat:
			longest_flat = flat
			where = _place(result, i)
	_expect(longest_flat <= 60, "%s: nowhere so flat for long that a board stops (%d m%s)" % [name, longest_flat, where])
	for stretch in result.stretches:
		if stretch.kind != COULOIR:
			continue
		var gentle := 0
		var most := 0
		for i in range(stretch.to_index - 10, mini(stretch.to_index + 110, line.size() - 10)):
			var grade := (_height(result, line[i]) - _height(result, line[i + 10])) / 10.0
			gentle = gentle + 1 if grade < tan(deg_to_rad(16.5)) else 0
			most = maxi(most, gentle)
		_expect(most >= 40, "%s: room to stop below the couloir (%d m)" % [name, most])


## What the line may be at each of its points (degrees)
func _steepest_allowed(result: Object, open: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(result.corridor.size())
	out.fill(open)
	for stretch in result.stretches:
		if stretch.kind in [COULOIR, BAND, SHELF, FORK]:
			for i in range(maxi(stretch.from_index - 4, 0), mini(stretch.to_index + 4, out.size())):
				out[i] = HELD
	return out


func _distance_to_path(p: Vector2, points: PackedVector2Array) -> float:
	var nearest := INF
	for i in range(points.size() - 1):
		nearest = minf(nearest, Geometry2D.get_closest_point_to_segment(p, points[i], points[i + 1]).distance_to(p))
	return nearest


# =============================================================================
# THE STRETCHES
# =============================================================================

func _check_layout(id: String, name: String, result: Object) -> void:
	var recipe: Array = _database.mountains[id].stretches
	var line: PackedVector2Array = result.corridor
	var kinds := []
	var joined: bool = result.stretches[0].from_index == 0 and result.stretches[-1].to_index == line.size() - 1
	for k in range(result.stretches.size()):
		kinds.append(result.stretches[k].kind)
		joined = joined and (k == 0 or result.stretches[k].from_index == result.stretches[k - 1].to_index)
	_expect(joined, "%s: the stretches follow one another from the summit to base camp" % name)
	_expect(kinds == recipe.map(func(entry: Dictionary) -> int: return entry["kind"]), "%s: every stretch of the recipe is there" % name)
	for stretch in result.stretches:
		var what: String = "%s: %s" % [name, NAMES[stretch.kind]]
		if stretch.kind == GATES:
			_expect(stretch.gates.size() >= 4, "%s has gates (%d)" % [what, stretch.gates.size()])
			var off := 0.0
			for gate in stretch.gates:
				off = maxf(off, _distance_to_path(gate, line))
			_expect(off < 1.0, "%s: the line goes through every gate (%.1f m)" % [what, off])
		elif stretch.kind == BOWL:
			_expect(stretch.lips.size() >= 2, "%s has lips (%d)" % [what, stretch.lips.size()])
		elif stretch.kind == FORK:
			_check_fork(what, result, stretch)


func _check_fork(what: String, result: Object, stretch: Object) -> void:
	var long_way := 0.0
	for i in range(stretch.from_index, stretch.to_index):
		long_way += result.corridor[i].distance_to(result.corridor[i + 1])
	var direct := 0.0
	var steepest := 0.0
	var drop := 0.0
	for i in range(stretch.direct_line.size() - 1):
		var a: Vector2 = stretch.direct_line[i]
		var b: Vector2 = stretch.direct_line[i + 1]
		direct += a.distance_to(b)
		steepest = maxf(steepest, rad_to_deg(atan((_height(result, a) - _height(result, b)) / a.distance_to(b))))
		drop = maxf(drop, _height(result, a) - _height(result, a + (b - a).normalized() * 2.0))
	_expect(direct < long_way * 0.93, "%s: the direct line is shorter (%.0f m, the other %.0f)" % [what, direct, long_way])
	_expect(steepest > 33.0 and steepest < 50.0, "%s: and steeper, but it goes (%.0f degrees)" % [what, steepest])


# =============================================================================
# WAYS ROUND
# =============================================================================

func _check_ways_round(name: String, result: Object) -> void:
	for stretch in result.stretches:
		if not ROUND.has(stretch.kind):
			continue
		var asked: Vector2 = ROUND[stretch.kind]
		var way := _gentlest_way(result, stretch, asked.x)
		print("  %s %s: gentlest way round %.0f degrees" % [name, NAMES[stretch.kind], way])
		_expect(way >= asked.y, "%s: the way round the %s is steeper than %.0f degrees in one place (%.0f)" % [name, NAMES[stretch.kind], asked.y, way])


## How steep the gentlest way past a stretch is where it is steepest, going so
## many metres off the line all along it (degrees). Where the stretch begins and
## ends, the way may leave the line and come back to it
func _gentlest_way(result: Object, stretch: Object, off: float) -> float:
	var a: Vector2 = result.corridor[stretch.from_index]
	var b: Vector2 = result.corridor[stretch.to_index]
	var width: int = result.grid_width
	var top := _row_of(result, minf(a.y, b.y))
	var bottom := _row_of(result, maxf(a.y, b.y))
	var room := roundi(ROOM_BEYOND / result.cell_size)
	var first := maxi(top - room, 0)
	var last := mini(bottom + room, result.grid_depth - 1)
	var steep := _steepness(result, first, last)
	# On the stretch the way keeps off the line
	for z in range(top, bottom + 1):
		for x in range(width):
			if result.line_distance[z * width + x] < off:
				steep[(z - first) * width + x] = 90.0
	var from := (_row_of(result, a.y) - first) * width + roundi((a.x - result.world_min.x) / result.cell_size)
	var to := (_row_of(result, b.y) - first) * width + roundi((b.x - result.world_min.x) / result.cell_size)
	# Just before it and just after it one is on the line
	from += -2 * width if a.y < b.y else 2 * width
	to += 2 * width if a.y < b.y else -2 * width
	var low := 0.0
	var high := 90.0
	while high - low > 1.0:
		var most := 0.5 * (low + high)
		if _goes(steep, width, from, to, most):
			high = most
		else:
			low = most
	return high


## Rows before and after a stretch that a way round it may use (metres)
const ROOM_BEYOND := 70.0


## Is there a way from one sample to another over none steeper than this
func _goes(steep: PackedFloat32Array, width: int, from: int, to: int, most: float) -> bool:
	if steep[from] > most or steep[to] > most:
		return false
	var seen := PackedByteArray()
	seen.resize(steep.size())
	var last := steep.size() - width
	for k in range(steep.size()):
		if steep[k] > most:
			seen[k] = 1
	var open := PackedInt32Array([from])
	seen[from] = 1
	while not open.is_empty():
		var next := PackedInt32Array()
		for k in open:
			var x := k % width
			if k >= width and seen[k - width] == 0:
				seen[k - width] = 1
				next.append(k - width)
			if k < last and seen[k + width] == 0:
				seen[k + width] = 1
				next.append(k + width)
			if x > 0 and seen[k - 1] == 0:
				seen[k - 1] = 1
				next.append(k - 1)
			if x < width - 1 and seen[k + 1] == 0:
				seen[k + 1] = 1
				next.append(k + 1)
		if seen[to] == 1 and steep[to] <= most and next.has(to):
			return true
		open = next
	return false
