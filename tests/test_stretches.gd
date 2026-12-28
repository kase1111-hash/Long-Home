extends SceneTree
## Headless checks for the way down the mountains: that the line that is sure to
## go does so on every mountain (snow all the way, never too steep, a bench after
## every couloir, no crevasse beside it), that the easiest way round a hard
## stretch is steeper than the way through it, that lips throw a rider and forks
## have a shorter, steeper way, and that a mountain is the same whichever way it
## looks and in however small steps it is built. And that a rider sees every gate
## of the mountains as they are in the game soon enough.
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
## Tightest bend of the line (radius, metres): at 11 metres a second it takes two
## thirds of one's weight to hold it
const LEAST_BEND := 19.0
## Below an icy pitch the ground goes down no more than so many metres over so many
## metres straight on (22 degrees), over so many to either side of the line
const RUN_OUT_DROP := 18.0
const RUN_OUT_LENGTH := 45.0
const RUN_OUT_HALF := 16.0
## No open crevasse nearer to the line than this (metres)
const CREVASSE_CLEAR := 5.0
## A gate shows from this far up the line (metres): time to turn at 12 m/s
const GATE_SEEN := 40
## The camera behind a rider: metres behind them, and over their feet
const EYE_BEHIND := 5
const EYE_HEIGHT := 3.2

## How far off the line a way counts as another one (metres), and how steep it
## must be at least in one place (degrees), for each kind of stretch that asks
## something of the rider. Steeper than 44 degrees there is no snow, only rock.
const ROUND := {
	COULOIR: Vector2(20.0, 40.0),
	BAND: Vector2(20.0, 45.0),
	SHELF: Vector2(20.0, 45.0),
	GLACIER: Vector2(35.0, 40.0),
	GATES: Vector2(43.0, 40.0),
	ICY_PITCH: Vector2(35.0, 40.0),
	FORK: Vector2(20.0, 36.0),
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
			_check_lips(name, result)
			_check_cover(name, result)
			await process_frame
	_check_turns(chosen[0])
	await process_frame
	_check_slices(chosen[-1])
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
	if name == id:
		var said: float = _database.mountains[id].get_line_length()
		_expect(absf(line.size() - 1 - said) < said * 0.02, "%s: it is as long as the mountain tells the player (%d m, said %.0f)" % [name, line.size() - 1, said])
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
	var tightest := INF
	for i in range(6, line.size() - 6):
		var turn := absf((line[i] - line[i - 6]).angle_to(line[i + 6] - line[i]))
		tightest = minf(tightest, 6.0 / maxf(turn, 0.001))
	_expect(tightest >= LEAST_BEND, "%s: no bend of the line is too tight to ride (radius %.0f m)" % [name, tightest])
	_check_pace(name, result)
	if result.glacier != null:
		var nearest := INF
		for crevasse in result.glacier.crevasses:
			if not crevasse.bridged:
				for i in range(0, line.size(), 2):
					nearest = minf(nearest, crevasse.distance_to(line[i]) - crevasse.width * 0.5)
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
			# (other seeds only show that the recipe holds; nobody rides them)
			if name == id:
				_check_gates_seen(what, result, stretch)
		elif stretch.kind == BOWL:
			_expect(stretch.lips.size() >= 2, "%s has lips (%d)" % [what, stretch.lips.size()])
		elif stretch.kind == FORK:
			_check_fork(what, result, stretch)
		elif stretch.kind == ICY_PITCH:
			_check_run_out(what, result, line[stretch.to_index])


## Over the ground alone, without what stands on it: no roll and no edge of a
## bench hides all of the snow between the two sides of a gate until it is too late
func _check_gates_seen(what: String, result: Object, stretch: Object) -> void:
	var line: PackedVector2Array = result.corridor
	var least := GATE_SEEN
	for gate in stretch.gates:
		var there := 0
		for i in range(stretch.from_index, stretch.to_index + 1):
			if line[i].distance_squared_to(gate) < line[there].distance_squared_to(gate):
				there = i
		var across := (line[there + 6] - line[there - 6]).normalized().orthogonal()
		for back in range(6, GATE_SEEN + 1, 2):
			var feet := line[there - back]
			var eye := line[there - back - EYE_BEHIND]
			var height := maxf(_height(result, feet) + EYE_HEIGHT, _height(result, eye) + 0.35)
			if not [-2.5, 0.0, 2.5].any(func(aside: float) -> bool: return _sees(result, eye, height, gate + across * aside)):
				least = mini(least, back - 2)
				break
	_expect(least >= GATE_SEEN, "%s: every gate shows from %d m up the line (%d m)" % [what, GATE_SEEN, least])


## Whether the snow at a place shows from an eye at a height, over the ground between
func _sees(result: Object, eye: Vector2, height: float, place: Vector2) -> bool:
	var aim := _height(result, place) + 0.3
	var steps := int(eye.distance_to(place))
	for k in range(1, steps):
		var f := float(k) / float(steps)
		if _height(result, eye.lerp(place, f)) > lerpf(height, aim, f):
			return false
	return true


## Nobody stops on ice: who slides off the end of it comes to snow to stop on, not
## to the edge of a cliff
func _check_run_out(what: String, result: Object, end: Vector2) -> void:
	var down := Vector2(0.0, signf(result.goal_xz.y - result.start_xz.y))
	var most := 0.0
	var off := -RUN_OUT_HALF
	while off <= RUN_OUT_HALF:
		var from := end + Vector2(off, 0.0)
		most = maxf(most, _height(result, from) - _height(result, from + down * RUN_OUT_LENGTH))
		off += 4.0
	_expect(most <= RUN_OUT_DROP, "%s runs out on gentle snow (%.0f m down in the next %.0f)" % [what, most, RUN_OUT_LENGTH])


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


## A rider who comes straight to the edge of a lip flies, not for too long, and
## comes down on the slope below at a slant, on snow that is clear of rock
func _check_lips(name: String, result: Object) -> void:
	var down := Vector2(0.0, signf(result.goal_xz.y - result.start_xz.y))
	var shortest := INF
	var longest := 0.0
	var hardest := 0.0
	var rock := 0
	var lips := 0
	for stretch in result.stretches:
		for lip: Vector2 in stretch.lips:
			lips += 1
			var grade := (_height(result, lip - down * 4.0) - _height(result, lip)) / 4.0
			for speed: float in [10.0, 12.5, 15.0]:
				var along := speed / sqrt(1.0 + grade * grade)
				var sink := along * grade
				var p := lip
				var h := _height(result, lip)
				var air := 0.0
				while air < 3.0:
					air += 0.01
					sink += 9.8 * 0.01
					p += down * along * 0.01
					h -= sink * 0.01
					if h < _height(result, p):
						break
				var below := (_height(result, p) - _height(result, p + down * 2.0)) / 2.0
				shortest = minf(shortest, air)
				longest = maxf(longest, air)
				hardest = maxf(hardest, (sink - along * below) / sqrt(1.0 + below * below))
			for ahead in range(2, 36, 2):
				for k in _samples_beside(result, lip + down * float(ahead), 5.0):
					if result.bareness[k] >= 0.5 or result.rubble[k] >= 0.5:
						rock += 1
	if lips == 0:
		return
	_expect(shortest >= 0.5 and longest <= 1.1, "%s: %d lips, off which one flies for %.2f to %.2f seconds" % [name, lips, shortest, longest])
	_expect(hardest < 6.5, "%s: and comes down softly (%.1f m/s at most)" % [name, hardest])
	_expect(rock == 0, "%s: on snow that is clear of rock (%d samples are not)" % [name, rock])


## What the layout lays on the ground itself: powder in the bowls, ice on the icy
## pitches, and none of it on rock or where the ground is too steep for it
func _check_cover(name: String, result: Object) -> void:
	var width: int = result.grid_width
	var steep := _steepness(result, 0, result.grid_depth - 1)
	var misplaced := 0
	for k in range(width, result.cover.size() - width):
		if result.cover[k] != 0 and (result.bareness[k] >= 0.5 or result.rubble[k] >= 0.5 or steep[k] > 44.5):
			misplaced += 1
			print("  %s: cover %d at column %d, row %d: slope %.1f, bareness %.2f, rubble %.2f" % [name, result.cover[k], k % width, k / width, steep[k], result.bareness[k], result.rubble[k]])
	_expect(misplaced == 0, "%s: neither snow nor ice is laid on rock or on a face (%d samples)" % [name, misplaced])
	for stretch in result.stretches:
		if stretch.kind != BOWL and stretch.kind != ICY_PITCH:
			continue
		var wanted := POWDER if stretch.kind == BOWL else ICE
		var found := 0
		var a: Vector2 = result.corridor[stretch.from_index]
		var b: Vector2 = result.corridor[stretch.to_index]
		for z in range(_row_of(result, minf(a.y, b.y)), _row_of(result, maxf(a.y, b.y)) + 1):
			for x in range(width):
				if result.cover[z * width + x] == wanted:
					found += 1
		var wide: float = found * result.cell_size * result.cell_size / absf(a.y - b.y)
		_expect(wide >= (25.0 if wanted == POWDER else 10.0), "%s: %s for %.0f m across on the %s" % [name, "powder" if wanted == POWDER else "ice", wide, NAMES[stretch.kind]])


# =============================================================================
# BUILDING IT
# =============================================================================

## A mountain may look either way and have its sides swapped: it is the same
## mountain. (Only the drifts, the outcrops and the patches beside the line go by
## the wind, which blows from where it does.)
func _check_turns(id: String) -> void:
	var ways: Array[Object] = []
	for orientation in range(4):
		var generator: Object = _script.new()
		generator.orientation = orientation
		generator.with_near_ground = false
		ways.append(generator.generate(id, _mountain(id), Vector2i(SIZES[id].x, SIZES[id].y), 64.0, 32))
	var width: int = ways[0].grid_width
	var depth: int = ways[0].grid_depth
	_expect(ways[0].start_xz.y < ways[0].goal_xz.y and ways[1].start_xz.y > ways[1].goal_xz.y, "%s: the way down leads towards +z or towards -z" % id)
	for orientation in range(1, 4):
		var other: Object = ways[orientation]
		var same := true
		for z in range(depth):
			var to := depth - 1 - z if orientation & 1 != 0 else z
			for field: String in ["heights", "bareness", "rubble", "line_distance", "cover"]:
				var row: Variant = ways[0].get(field).slice(z * width, (z + 1) * width)
				if orientation & 2 != 0:
					row.reverse()
				same = same and row == other.get(field).slice(to * width, (to + 1) * width)
		_expect(same, "%s: turned about (%d) it is the same ground" % [id, orientation])
		var turn := Vector2(-1.0 if orientation & 2 != 0 else 1.0, -1.0 if orientation & 1 != 0 else 1.0)
		var off := 0.0
		for i in range(other.corridor.size()):
			off = maxf(off, other.corridor[i].distance_to(ways[0].corridor[i] * turn))
		for k in range(other.stretches.size()):
			for list: String in ["lips", "gates", "direct_line"]:
				for i in range(other.stretches[k].get(list).size()):
					off = maxf(off, other.stretches[k].get(list)[i].distance_to(ways[0].stretches[k].get(list)[i] * turn))
		for k in range(other.landforms.size()):
			off = maxf(off, other.landforms[k].center.distance_to(ways[0].landforms[k].center * turn))
		_expect(off < 0.01, "%s: with the line, the lips, the gates and the ribs where they belong (%.3f m off)" % [id, off])
	var seen := {}
	for mountain in MOUNTAINS:
		seen[_script.orientation_for(hash(mountain))] = true
	_expect(seen.size() == 4, "the seed decides which way, and the five mountains look all ways (%d of 4)" % seen.size())


## Built a little at a time it is the mountain one gets in one go
func _check_slices(id: String) -> void:
	var whole := _generate(id, id)
	var generator: Object = _script.new()
	var mountain := _mountain(id)
	generator.begin(id, mountain, Vector2i(SIZES[id].x, SIZES[id].y), 64.0, 32)
	var steps := 1
	var longest := 0
	var done := 0.0
	var backwards := 0
	var finished := false
	while not finished:
		var started := Time.get_ticks_usec()
		finished = generator.step(0.2 if steps % 3 == 0 else 2.0)
		longest = maxi(longest, Time.get_ticks_usec() - started)
		steps += 1
		if generator.get_progress() < done:
			backwards += 1
		done = generator.get_progress()
	print("  %s: %d steps, the longest of %.1f ms" % [id, steps, longest / 1000.0])
	_expect(steps > 100 and backwards == 0 and is_equal_approx(done, 1.0), "%s: it is built in slices (%d), and always gets on" % [id, steps])
	var other: Object = generator.result
	var same := true
	for field: String in ["heights", "bareness", "rubble", "cover", "line_distance", "corridor", "snow_line_elevation"]:
		same = same and whole.get(field) == other.get(field)
	same = same and whole.landforms.size() == other.landforms.size() and whole.stretches.size() == other.stretches.size()
	if whole.glacier != null:
		same = same and whole.glacier.weights == other.glacier.weights and whole.glacier.crevasses.size() == other.glacier.crevasses.size()
	_expect(same, "%s: and is the same as in one go" % id)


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
