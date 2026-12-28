class_name MountainPlan
extends RefCounted
## What a mountain is made of, before any ground is laid: the stretches of the
## descent one after the other, the line that is sure to go, and the walls that
## keep the rider on it.
##
## Everything is said in the mountain's own frame: s metres down from the
## summit, v metres across from the middle of the ground (Vector2(v, s)). The
## generator turns the finished mountain to where it looks in the world.
##
## A stretch comes from a recipe (MountainDatabase.MountainData.stretches): what
## it is, how long, how steep the line is on it and how far it moves across.
## The tables hold one value per metre of s. The way across a stretch is open
## ground (half_left, half_right), then sides that rise or fall away
## (side_left, side_right) and rock walls (wall_left, wall_right).
##
## A Barrier is a step in the rock over the whole width of the mountain, with
## one way through where the line comes. Without it the open face would let
## anybody ride round whatever a stretch asks. The line gets the height of the
## step back over a longer way (Barrier.way), so it is no steeper for it.

## Metres of ground behind the summit and beyond base camp
const BEHIND := 128.0
const BEYOND := 96.0
## Level ground round the summit and base camp (radius)
const PLATEAU := 9.0
## The line stays this far from the sides of the ground (metres)
const SIDE_ROOM := 130.0
## Metres that the open ground of one stretch takes to become that of the next
const BLEND := 13
## The face never lies flatter than this beside a barrier (rise over run)
const FLATTEST := 0.07
## Between summit and base camp the line never lies flatter than this along its
## own way, or a snowboard would come to a stop on it (rise over run: 9.5 degrees)
const SLOWEST := 0.167
## No cliff is lower than this where there is no way through it (metres)
const LEAST_CLIFF := 11.0
## No bend of the line is much tighter than this (radius, metres): it is ridden at
## ten metres a second and more. It takes so many rounds of easing at most.
const LEAST_BEND := 22.0
const EASINGS := 10
## A brink stays this far below the line above it and above the line below it (metres)
const BRINK_ROOM := 11.0


## One stretch, laid out
class Part:
	var kind: int = 0
	var from: float = 0.0
	var to: float = 0.0
	## Where it begins and ends across the mountain
	var v_from: float = 0.0
	var v_to: float = 0.0
	## What the recipe says about it
	var recipe: Dictionary = {}
	## Which way it is turned: the open ground of a bowl lies on this side of the line
	var hand: float = 1.0
	## Points on the line that the rider is held to (s): rows of crevasses, gates
	var marks: PackedFloat32Array = PackedFloat32Array()
	var barriers: Array[Barrier] = []
	## Straight down through a fork's barrier (v, s)
	var direct_line: PackedVector2Array = PackedVector2Array()
	var lips: Array[Lip] = []

	func length() -> float:
		return to - from


## A step in the rock across the whole face
class Barrier:
	## Middle of the way through it, along the line and across, and how wide
	## that is to either side
	var at: float = 0.0
	var gap: float = 0.0
	var gap_left: float = 9.0
	var gap_right: float = 9.0
	## It rises from the floor of the gap to its full height over so many metres
	var gap_edge: float = 8.0
	## How far down the line the way through reaches in all (metres)
	var way: float = 40.0
	var height: float = 16.0
	## How far below at the brink begins at either edge of the way through
	var left_down: float = 0.0
	var right_down: float = 0.0
	## Rise of the brink up the mountain going outwards (metres per metre)
	var left_tilt: float = 0.0
	var right_tilt: float = 0.0
	## A second, steeper way through (v), and how steep (rise over run)
	var chute: float = INF
	var chute_grade: float = 0.84
	var seed: int = 0
	## Per column of the ground: where the brink is (s), what share of the height
	## breaks off there, how wide the cliff is, and where the rest comes down
	var brink: PackedFloat32Array = PackedFloat32Array()
	var share: PackedFloat32Array = PackedFloat32Array()
	var width: PackedFloat32Array = PackedFloat32Array()
	## Where it breaks off twice: how much further down the second time (metres),
	## and the share of the first
	var ledge: PackedFloat32Array = PackedFloat32Array()
	var upper: PackedFloat32Array = PackedFloat32Array()
	var soft_at: PackedFloat32Array = PackedFloat32Array()
	var soft_way: PackedFloat32Array = PackedFloat32Array()
	## The part of s it changes
	var first: float = 0.0
	var last: float = 0.0


## A lip that the wind has built up across a bowl
class Lip:
	var at: Vector2 = Vector2.ZERO
	var half_width: float = 9.0
	var rise: float = 1.3


## Metres from the summit to base camp along s, and across the ground
var length: float = 0.0
var width: float = 0.0
## Metres down that the line really gets (a short mountain cannot give all that is asked)
var drop: float = 0.0
var parts: Array[Part] = []
var barriers: Array[Barrier] = []

## Per metre of s: where the line runs, and how steep it may be there at most
## along its own way (rise over run)
var line_v: PackedFloat32Array
var line_cap: PackedFloat32Array
## Metres down: the line as planned, and the face without the barriers' height
var line_drop: PackedFloat32Array
var face_drop: PackedFloat32Array
## The open ground: its middle, and how far it reaches to either side
var middle: PackedFloat32Array
var half_left: PackedFloat32Array
var half_right: PackedFloat32Array
## How far its edges wander in and out (metres)
var ragged: PackedFloat32Array
## Rise of the sides beyond it (metres per metre) and walls of rock (metres)
var side_left: PackedFloat32Array
var side_right: PackedFloat32Array
var wall_left: PackedFloat32Array
var wall_right: PackedFloat32Array
## How far the line's own bench is level to either side, over how many metres it
## then runs out into the face at most, and how rolling the open snow is (metres)
var core: PackedFloat32Array
var bench: PackedFloat32Array
var rolling: PackedFloat32Array
## 1 where the ground is glacier ice
var icy: PackedFloat32Array

var _rng: RandomNumberGenerator
var _hard: float = 0.0


## Lay the stretches of a recipe out over the ground there is.
## difficulty: 1-5. columns: samples across, cell metres apart
func build(recipe: Array[Dictionary], ground_length: float, ground_width: float, wanted_drop: float, difficulty: int, seed_value: int) -> void:
	_rng = RandomNumberGenerator.new()
	_rng.seed = seed_value + 11
	length = ground_length
	width = ground_width
	_hard = clampf((float(difficulty) - 1.0) / 4.0, 0.0, 1.0)
	_lay_parts(_fitting(recipe, length))
	_make_tables()
	var grade := PackedFloat32Array()
	grade.resize(line_v.size())
	var flexible := PackedFloat32Array()
	flexible.resize(line_v.size())
	for part in parts:
		_shape(part, grade, flexible)
	_smooth_tables()
	_set_caps(difficulty)
	_balance(grade, flexible, wanted_drop)


# =============================================================================
# WHERE THE STRETCHES LIE
# =============================================================================

## The recipe, or as much of it as goes on a shorter mountain: the summit, the
## run out and what is shortest between them
func _fitting(recipe: Array[Dictionary], room: float) -> Array[Dictionary]:
	var taken: Array[Dictionary] = recipe.duplicate()
	while taken.size() > 3:
		var total := 0.0
		var longest := 1
		for k in range(taken.size()):
			total += float(taken[k]["length"])
			if k > 0 and k < taken.size() - 1 and float(taken[k]["length"]) > float(taken[longest]["length"]):
				longest = k
		if total <= room * 1.2:
			break
		taken.remove_at(longest)
	return taken


func _lay_parts(recipe: Array[Dictionary]) -> void:
	var total := 0.0
	for entry in recipe:
		total += float(entry["length"])
	var scale := length / maxf(total, 1.0)
	var across := _rng.randf_range(-24.0, 24.0)
	# The line as a whole keeps to the middle of the ground
	var lowest := 0.0
	var highest := 0.0
	var at := 0.0
	for entry in recipe:
		at += float(entry.get("shift", 0.0))
		lowest = minf(lowest, at)
		highest = maxf(highest, at)
	across -= (lowest + highest) * 0.5
	var s := 0.0
	parts.clear()
	barriers.clear()
	for entry in recipe:
		var part := Part.new()
		part.kind = int(entry["kind"])
		part.recipe = entry
		part.from = s
		part.to = s + float(entry["length"]) * scale
		part.v_from = across
		part.v_to = across + float(entry.get("shift", 0.0))
		part.hand = float(entry.get("hand", 1.0 if _rng.randf() < 0.5 else -1.0))
		parts.append(part)
		s = part.to
		across = part.v_to


func _table(value: float = 0.0) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(int(ceil(length)) + 1)
	out.fill(value)
	return out


func _make_tables() -> void:
	line_v = _table()
	line_cap = _table()
	line_drop = _table()
	face_drop = _table()
	middle = _table()
	half_left = _table(36.0)
	half_right = _table(36.0)
	ragged = _table(10.0)
	side_left = _table()
	side_right = _table()
	wall_left = _table()
	wall_right = _table()
	core = _table(4.0)
	bench = _table(15.0)
	rolling = _table(1.0)
	icy = _table()


# =============================================================================
# WHAT EACH STRETCH IS LIKE
# =============================================================================

func _shape(part: Part, grade: PackedFloat32Array, flexible: PackedFloat32Array) -> void:
	var kinds := ProceduralMountainGenerator.StretchKind
	var i0 := int(ceil(part.from))
	var i1 := mini(int(part.to), line_v.size() - 1) if part != parts[-1] else line_v.size() - 1
	var span := maxf(part.length(), 1.0)
	var steep := tan(deg_to_rad(float(part.recipe.get("grade", 20.0))))
	var open := float(part.recipe.get("open", 0.0))
	var sides := Vector2(_rng.randf_range(0.05, 0.4), _rng.randf_range(0.05, 0.4))
	var swing := _rng.randf_range(7.0, 13.0) * part.hand
	var turns := maxf(1.0, roundf(span / _rng.randf_range(95.0, 125.0)))
	for i in range(i0, i1 + 1):
		var f := clampf((float(i) - part.from) / span, 0.0, 1.0)
		line_v[i] = lerpf(part.v_from, part.v_to, smoothstep(0.0, 1.0, f))
		middle[i] = 0.0
		grade[i] = steep
		side_left[i] = sides.x
		side_right[i] = sides.y
	match part.kind:
		kinds.SUMMIT:
			for i in range(i0, i1 + 1):
				var f := clampf((float(i) - part.from) / span, 0.0, 1.0)
				half_left[i] = lerpf(9.0, 24.0, f)
				half_right[i] = lerpf(9.0, 24.0, f)
				side_left[i] = lerpf(-0.75, -0.2, f)
				side_right[i] = lerpf(-0.75, -0.2, f)
				ragged[i] = 3.0
				rolling[i] = 0.4
				grade[i] = lerpf(0.03, steep, smoothstep(PLATEAU, PLATEAU + 26.0, float(i)))
		kinds.RUN:
			for i in range(i0, i1 + 1):
				var f := clampf((float(i) - part.from) / span, 0.0, 1.0)
				line_v[i] += swing * sin(TAU * turns * f) * _within(f)
				half_left[i] = open if open > 0.0 else 38.0
				half_right[i] = half_left[i]
				ragged[i] = 15.0
				rolling[i] = 1.7
				flexible[i] = 1.0
		kinds.BENCH:
			for i in range(i0, i1 + 1):
				half_left[i] = 34.0
				half_right[i] = 34.0
				ragged[i] = 14.0
				rolling[i] = 1.2
				side_left[i] *= 0.5
				side_right[i] *= 0.5
		kinds.BOWL:
			_shape_bowl(part, grade, open if open > 0.0 else 44.0, i0, i1)
		kinds.COULOIR:
			_shape_couloir(part, i0, i1)
		kinds.BAND, kinds.SHELF:
			_shape_band(part, grade, i0, i1)
		kinds.GLACIER:
			_shape_glacier(part, open if open > 0.0 else 62.0, i0, i1)
		kinds.GATES:
			_shape_gates(part, flexible, i0, i1)
		kinds.ICY_PITCH:
			for i in range(i0, i1 + 1):
				var f := clampf((float(i) - part.from) / span, 0.0, 1.0)
				line_v[i] += 0.6 * swing * sin(TAU * f) * _within(f)
				half_left[i] = 27.0
				half_right[i] = 27.0
				side_left[i] = 0.35
				side_right[i] = 0.35
				ragged[i] = 7.0
				rolling[i] = 0.5
			_lock(part, 0.55, 25.0)
		kinds.FORK:
			_shape_fork(part, grade, i0, i1)
		kinds.RUN_OUT:
			for i in range(i0, i1 + 1):
				var f := clampf((float(i) - part.from) / span, 0.0, 1.0)
				half_left[i] = lerpf(38.0, 78.0, f)
				half_right[i] = half_left[i]
				side_left[i] = 0.12
				side_right[i] = 0.12
				ragged[i] = 16.0
				rolling[i] = 1.3 * (1.0 - f)
				line_v[i] += swing * sin(TAU * f) * _within(f) * 0.8
				grade[i] = lerpf(steep, 0.03, smoothstep(length - 110.0, length - 24.0, float(i)))
				flexible[i] = 1.0 - f


## 0 at both ends of a stretch, 1 in the middle of it
func _within(f: float, ends: float = 0.2) -> float:
	return smoothstep(0.0, ends, f) * smoothstep(1.0, 1.0 - ends, f)


## A bowl: a steep head that eases off, with sides that rise round it. The line
## keeps to one edge, where nothing slides onto it. Lips lie on the open side
func _shape_bowl(part: Part, grade: PackedFloat32Array, open: float, i0: int, i1: int) -> void:
	var head := float(part.recipe.get("grade", 28.0))
	var foot := float(part.recipe.get("foot", head - 11.0))
	for i in range(i0, i1 + 1):
		var f := clampf((float(i) - part.from) / part.length(), 0.0, 1.0)
		var there := _within(f, 0.24)
		var reach := lerpf(26.0, open, smoothstep(0.0, 0.5, f)) - 8.0 * smoothstep(0.7, 1.0, f)
		half_left[i] = reach
		half_right[i] = reach
		middle[i] = part.hand * 0.5 * open * there
		side_left[i] = 0.12 + 0.55 * there
		side_right[i] = 0.12 + 0.55 * there
		ragged[i] = 11.0
		rolling[i] = 0.9
		grade[i] = tan(deg_to_rad(lerpf(head, foot, smoothstep(0.3, 1.0, f))))
	for k in range(int(part.recipe.get("lips", 2))):
		var lip := Lip.new()
		var s := part.from + part.length() * (0.2 + 0.2 * float(k)) + _rng.randf_range(-6.0, 6.0)
		lip.half_width = _rng.randf_range(8.0, 13.0)
		lip.rise = _rng.randf_range(1.25, 1.55)
		# By turns close to the line and further out in the bowl
		lip.at = Vector2(part.hand * (17.0 + 15.0 * float(k % 2) + _rng.randf_range(0.0, 7.0)), s)
		part.lips.append(lip)


## A couloir: a gully of snow between walls of rock, narrowing and bending
func _shape_couloir(part: Part, i0: int, i1: int) -> void:
	var narrow := float(part.recipe.get("half", 9.0))
	var wall := float(part.recipe.get("wall", 16.0))
	var bend := float(part.recipe.get("bend", 11.0)) * part.hand
	var bends := maxf(1.0, roundf(part.length() / 125.0))
	var uneven := Vector2(_rng.randf_range(0.8, 1.2), _rng.randf_range(0.8, 1.2))
	for i in range(i0, i1 + 1):
		var f := clampf((float(i) - part.from) / part.length(), 0.0, 1.0)
		var there := smoothstep(0.0, 0.2, f) * smoothstep(1.0, 0.7, f)
		var reach := lerpf(25.0, narrow, smoothstep(0.0, 0.26, f) * smoothstep(1.0, 0.78, f))
		half_left[i] = reach
		half_right[i] = reach
		wall_left[i] = wall * uneven.x * there
		wall_right[i] = wall * uneven.y * there
		side_left[i] = 0.3
		side_right[i] = 0.3
		ragged[i] = 2.0
		rolling[i] = 0.35
		core[i] = 5.0
		bench[i] = maxf(reach - core[i] + 1.5, 4.0)
		line_v[i] += bend * sin(TAU * bends * f) * there
	var count := maxi(1, roundi(part.length() / 190.0))
	for k in range(count):
		var f := (float(k) + 0.55) / float(count)
		var barrier := _lock(part, lerpf(0.14, 0.86, f), narrow + 3.0)
		barrier.left_down = _rng.randf_range(-24.0, 24.0)
		barrier.right_down = -barrier.left_down * _rng.randf_range(0.5, 1.0)


## A cliff band with one way through it, far to the side of where the rider
## arrives; or a shelf that runs down across a face with the cliff below it
func _shape_band(part: Part, grade: PackedFloat32Array, i0: int, i1: int) -> void:
	var shelf := part.kind == ProceduralMountainGenerator.StretchKind.SHELF
	var height := float(part.recipe.get("height", 18.0))
	var ramp := tan(deg_to_rad(float(part.recipe.get("ramp", 30.0))))
	var flat := tan(deg_to_rad(12.0 if shelf else float(part.recipe.get("grade", 13.0))))
	var barrier := Barrier.new()
	barrier.height = height
	barrier.way = height / (ramp - flat)
	barrier.at = part.to - barrier.way * 0.5 - 7.0
	barrier.gap = part.v_to
	barrier.gap_left = float(part.recipe.get("gap", 9.0))
	barrier.gap_right = barrier.gap_left
	barrier.left_down = _rng.randf_range(-3.0, 5.0)
	barrier.right_down = _rng.randf_range(-3.0, 5.0)
	_tilt(barrier)
	barrier.seed = _rng.randi()
	var there := barrier.at - barrier.way * 0.5 - 6.0
	var towards := signf(part.v_to - part.v_from)
	if shelf:
		# The brink runs up along the shelf on the side the rider comes from
		if towards > 0.0:
			barrier.left_down = -(there - part.from) - 30.0
			barrier.left_tilt = 0.0
		else:
			barrier.right_down = -(there - part.from) - 30.0
			barrier.right_tilt = 0.0
	part.barriers.append(barrier)
	barriers.append(barrier)
	var swings := maxf(absf(part.v_to - part.v_from) / 80.0, 1.0)
	var phase := _rng.randf_range(0.0, TAU)
	for i in range(i0, i1 + 1):
		var f := clampf((float(i) - part.from) / maxf(there - part.from, 1.0), 0.0, 1.0)
		# In one long swing over a band's bench; across a shelf it follows the rock,
		# a little up and down
		var over := lerpf(f, smoothstep(0.0, 1.0, f), 0.35) if shelf else smoothstep(0.0, 1.0, f)
		line_v[i] = lerpf(part.v_from, part.v_to, over)
		if shelf:
			line_v[i] += 14.0 * f * (1.0 - f) * sin(TAU * f * swings + phase)
		half_left[i] = 9.0 if shelf else 24.0
		half_right[i] = half_left[i]
		side_left[i] = 0.1
		side_right[i] = 0.1
		ragged[i] = 3.0 if shelf else 9.0
		rolling[i] = 0.4 if shelf else 0.8
		bench[i] = 6.5
		if shelf:
			core[i] = 4.6
		if absf(float(i) - barrier.at) <= barrier.way * 0.5:
			grade[i] = ramp
			core[i] = 5.0
		elif float(i) > there:
			grade[i] = flat


## A glacier across the way down: rows of crevasses that shut the straight way,
## open by turns to the left and to the right
func _shape_glacier(part: Part, open: float, i0: int, i1: int) -> void:
	var weave := float(part.recipe.get("weave", 7.0))
	var spacing := float(part.recipe.get("rows", 38.0))
	var s := part.from + 44.0
	while s < part.to - 30.0:
		part.marks.append(s)
		s += spacing * _rng.randf_range(0.92, 1.1)
	var hand := part.hand
	for i in range(i0, i1 + 1):
		var f := clampf((float(i) - part.from) / part.length(), 0.0, 1.0)
		# From one opening over to the next
		var row := 0
		while row < part.marks.size() and part.marks[row] < float(i):
			row += 1
		var before := 0.0 if row == 0 else hand * _alternate(row - 1)
		var after := 0.0 if row == part.marks.size() else hand * _alternate(row)
		var from := part.from if row == 0 else part.marks[row - 1]
		var to := part.to if row == part.marks.size() else part.marks[row]
		line_v[i] += weave * lerpf(before, after, smoothstep(from, to, float(i)))
		var reach := open * (1.0 + 0.1 * sin(9.0 * f + part.v_from))
		half_left[i] = reach
		half_right[i] = reach
		side_left[i] = 0.32
		side_right[i] = 0.32
		ragged[i] = 5.0
		rolling[i] = 0.8
		icy[i] = 1.0
	# Where a barrier meets the ice, one side of it goes on as one row of
	# crevasses and the other side as the next
	var walls := maxi(1, roundi(part.length() / 260.0))
	for k in range(walls):
		var row := clampi(roundi(float(part.marks.size()) * (float(k) + 0.5) / float(walls)) - 1, 0, maxi(part.marks.size() - 2, 0))
		if part.marks.size() < 2:
			break
		var upper := part.marks[row]
		var lower := part.marks[row + 1]
		var barrier := _lock(part, ((upper + lower) * 0.5 - part.from) / part.length(), open - 9.0)
		# hand > 0: open on the right, so the left side is shut there
		var shut_left := hand * _alternate(row) > 0.0
		# (no wall along the ice where the one passes into the other)
		barrier.gap_edge = 26.0
		barrier.left_down = (upper if shut_left else lower) - barrier.at
		barrier.right_down = (lower if shut_left else upper) - barrier.at


func _alternate(row: int) -> float:
	return 1.0 if row % 2 == 0 else -1.0


## Gaps between trees or boulders, set over from one side to the other
func _shape_gates(part: Part, flexible: PackedFloat32Array, i0: int, i1: int) -> void:
	var weave := float(part.recipe.get("weave", 5.0))
	var spacing := float(part.recipe.get("rows", 30.0))
	var s := part.from + float(part.recipe.get("first", 26.0))
	while s < part.to - 16.0:
		part.marks.append(s)
		s += spacing * _rng.randf_range(0.88, 1.12)
	for i in range(i0, i1 + 1):
		var row := 0
		while row < part.marks.size() and part.marks[row] < float(i):
			row += 1
		var before := 0.0 if row == 0 else part.hand * _alternate(row - 1)
		var after := 0.0 if row == part.marks.size() else part.hand * _alternate(row)
		var from := part.from if row == 0 else part.marks[row - 1]
		var to := part.to if row == part.marks.size() else part.marks[row]
		line_v[i] += weave * lerpf(before, after, smoothstep(from, to, float(i)))
		half_left[i] = 40.0
		half_right[i] = 40.0
		side_left[i] = 0.3
		side_right[i] = 0.3
		ragged[i] = 13.0
		rolling[i] = 1.2
		flexible[i] = 1.0
	_lock(part, 0.2, 27.0)
	if part.length() > 215.0:
		_lock(part, 0.78, 27.0)


## The line goes round in a wide bow; straight down there is a steep chute
func _shape_fork(part: Part, grade: PackedFloat32Array, i0: int, i1: int) -> void:
	var out := float(part.recipe.get("out", 100.0))
	var height := float(part.recipe.get("height", 14.0))
	var flat := tan(deg_to_rad(18.0))
	for i in range(i0, i1 + 1):
		var f := clampf((float(i) - part.from) / part.length(), 0.0, 1.0)
		line_v[i] = lerpf(part.v_from, part.v_to, f) + out * pow(sin(PI * f), 2.0)
		half_left[i] = lerpf(30.0, 15.0, _within(f, 0.3))
		half_right[i] = half_left[i]
		side_left[i] = 0.2
		side_right[i] = 0.2
		ragged[i] = 7.0
		rolling[i] = 0.7
		core[i] = 4.5
	var barrier := _lock(part, 0.5, 14.0)
	barrier.height = height
	barrier.way = height / (tan(deg_to_rad(float(part.recipe.get("ramp", 30.0)))) - flat)
	barrier.gap = lerpf(part.v_from, part.v_to, 0.5) + out
	barrier.chute = lerpf(part.v_from, part.v_to, 0.5)
	barrier.chute_grade = tan(deg_to_rad(float(part.recipe.get("chute", 39.0))))
	for i in range(i0, i1 + 1):
		if absf(float(i) - barrier.at) <= barrier.way * 0.5:
			grade[i] = flat + height / barrier.way
	var steps := int(part.length() / 2.0)
	for k in range(steps + 1):
		var f := float(k) / float(steps)
		part.direct_line.append(Vector2(lerpf(part.v_from, part.v_to, f), lerpf(part.from, part.to, f)))


## A barrier that holds the rider to the stretch: open for reach metres to
## either side of the line, share of the way down it
func _lock(part: Part, share: float, reach: float) -> Barrier:
	var barrier := Barrier.new()
	barrier.at = part.from + part.length() * share
	barrier.gap = line_v[clampi(int(barrier.at), 0, line_v.size() - 1)]
	barrier.gap_left = reach
	barrier.gap_right = reach
	barrier.height = float(part.recipe.get("lock", _rng.randf_range(11.0, 14.0) + 5.0 * _hard))
	barrier.way = minf(part.length() * 0.8, 110.0)
	barrier.left_down = _rng.randf_range(-9.0, 9.0)
	barrier.right_down = _rng.randf_range(-9.0, 9.0)
	_tilt(barrier)
	barrier.seed = _rng.randi()
	part.barriers.append(barrier)
	barriers.append(barrier)
	return barrier


## Outwards its brink climbs, more often than it drops
func _tilt(barrier: Barrier) -> void:
	barrier.left_tilt = _rng.randf_range(-0.3, 0.8)
	barrier.right_tilt = _rng.randf_range(-0.3, 0.8)


# =============================================================================
# FROM STRETCHES TO ONE MOUNTAIN
# =============================================================================

func _smooth_tables() -> void:
	var room := width * 0.5 - SIDE_ROOM
	for i in range(line_v.size()):
		line_v[i] = clampf(line_v[i], -room, room)
	# Level ground round the summit and the camp: the line does not turn there
	line_v = blur(blur(line_v, 6), 6)
	_ease_bends()
	middle = blur(blur(middle, BLEND), BLEND)
	var follow := blur(blur(line_v, 14), 14)
	for i in range(middle.size()):
		middle[i] += follow[i]
	half_left = blur(blur(half_left, BLEND), BLEND)
	half_right = blur(blur(half_right, BLEND), BLEND)
	side_left = blur(blur(side_left, BLEND), BLEND)
	side_right = blur(blur(side_right, BLEND), BLEND)
	wall_left = blur(blur(wall_left, 6), 6)
	wall_right = blur(blur(wall_right, 6), 6)
	ragged = blur(blur(ragged, BLEND), BLEND)
	rolling = blur(blur(rolling, BLEND), BLEND)
	core = blur(core, 6)
	bench = blur(bench, 6)
	for part in parts:
		for lip in part.lips:
			lip.at.x += line_v[clampi(int(lip.at.y), 0, line_v.size() - 1)]
	for barrier in barriers:
		if barrier.chute == INF:
			barrier.gap = line_v[clampi(int(barrier.at), 0, line_v.size() - 1)]


## No bend of the line is tighter than one can ride at speed (LEAST_BEND): where
## one is, the line cuts the corner a little more
func _ease_bends() -> void:
	for _round in range(EASINGS):
		var tight := _table()
		var found := false
		for i in range(4, line_v.size() - 4):
			var before := line_v[i] - line_v[i - 4]
			var after := line_v[i + 4] - line_v[i]
			var along := 1.0 + pow((before + after) / 8.0, 2.0)
			if absf(after - before) / 16.0 > along * sqrt(along) / LEAST_BEND:
				found = true
				for k in range(maxi(i - 10, 0), mini(i + 10, line_v.size() - 1) + 1):
					tight[k] = 1.0
		if not found:
			return
		tight = blur(tight, 6)
		var eased := blur(line_v, 9)
		for i in range(line_v.size()):
			line_v[i] = lerpf(line_v[i], eased[i], tight[i])



## How steep the line may be: gentle on the easier mountains, more in ramps and
## couloirs, nowhere so steep that one has to climb down
func _set_caps(difficulty: int) -> void:
	var open := tan(deg_to_rad(26.2 if difficulty <= 2 else 30.5))
	var held := tan(deg_to_rad(31.2))
	line_cap.fill(open)
	for part in parts:
		if part.kind == ProceduralMountainGenerator.StretchKind.COULOIR:
			_raise_cap(part.from, part.to, held)
		elif part.kind == ProceduralMountainGenerator.StretchKind.BAND or part.kind == ProceduralMountainGenerator.StretchKind.SHELF or part.kind == ProceduralMountainGenerator.StretchKind.FORK:
			var barrier: Barrier = part.barriers[0]
			_raise_cap(barrier.at - barrier.way * 0.5 - 8.0, barrier.at + barrier.way * 0.5 + 8.0, held)
	# On the inside of a bend the way down is shorter
	for i in range(6, line_cap.size() - 6):
		var before := (line_v[i] - line_v[i - 6]) / 6.0
		var after := (line_v[i + 6] - line_v[i]) / 6.0
		var bend := absf(after - before) / 6.0 / pow(1.0 + 0.25 * (before + after) * (before + after), 1.5)
		line_cap[i] *= 1.0 - minf(3.2 * bend, 0.3)


func _raise_cap(from: float, to: float, cap: float) -> void:
	for i in range(maxi(int(from), 0), mini(int(to), line_cap.size() - 1) + 1):
		line_cap[i] = maxf(line_cap[i], cap)


## Bring the line to the descent that is wanted, by the stretches that may be
## steeper or gentler, and take the barriers' height off the face beside it
func _balance(grade: PackedFloat32Array, flexible: PackedFloat32Array, wanted: float) -> void:
	var n := grade.size()
	var most := PackedFloat32Array()
	most.resize(n)
	var least := most.duplicate()
	for i in range(n):
		# Metres down per metre of s: more where the line runs across
		var over := line_v[mini(i + 1, n - 1)] - line_v[maxi(i - 1, 0)]
		over = sqrt(1.0 + over * over * 0.25)
		most[i] = line_cap[i] * over
		least[i] = SLOWEST * over if i > 40 and i < n - 70 else 0.0
	var now := PackedFloat32Array()
	var factor := 1.0
	var all := 1.0
	for _round in range(5):
		now = grade.duplicate()
		var fixed := 0.0
		var loose := 0.0
		for i in range(n):
			var g := grade[i] * all * lerpf(1.0, factor, flexible[i])
			now[i] = clampf(g, least[i], most[i])
			if now[i] < most[i]:
				loose += now[i] * flexible[i]
			fixed += now[i]
		var lacking := wanted - fixed
		if absf(lacking) < 0.5:
			break
		factor = clampf(factor * (1.0 + lacking / maxf(loose, 1.0)), 0.7, 1.32)
		if factor == 0.7 or factor == 1.32:
			all = clampf(all * wanted / maxf(fixed, 1.0), 0.6, 1.25)
	now = blur(now, 4)
	var acc := 0.0
	for i in range(n):
		line_drop[i] = acc
		acc += now[i]
	# The last metres of the table lie on base camp's level ground
	drop = line_drop[n - 1]
	var soft := _table()
	for barrier in barriers:
		_fit_barrier(barrier, now, soft)
	soft = blur(soft, 4)
	acc = 0.0
	for i in range(n):
		face_drop[i] = acc
		acc += now[i] - soft[i]


## A barrier takes no more height off the face than leaves it sloping
func _fit_barrier(barrier: Barrier, grade: PackedFloat32Array, soft: PackedFloat32Array) -> void:
	var i0 := clampi(int(barrier.at - barrier.way * 0.5), 0, grade.size() - 1)
	var i1 := clampi(int(barrier.at + barrier.way * 0.5), i0 + 1, grade.size() - 1)
	var per_metre := barrier.height / float(i1 - i0)
	for i in range(i0, i1):
		per_metre = minf(per_metre, maxf(grade[i] - soft[i] - FLATTEST, 0.0))
	barrier.height = per_metre * float(i1 - i0)
	barrier.at = float(i0 + i1) * 0.5
	barrier.way = float(i1 - i0)
	for i in range(i0, i1):
		soft[i] += per_metre


## Where the brinks run: wandering up and down the face, below the open ground
## of what comes before them and above that of what comes after
func lay_brink(barrier: Barrier, columns: int, cell: float) -> void:
	var noise := FastNoiseLite.new()
	noise.seed = barrier.seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	noise.frequency = 1.0
	var no_higher := _table_across(columns, -INF)
	var no_lower := _table_across(columns, INF)
	_mark_open_ground(barrier, columns, cell, no_higher, no_lower)
	# However much of its height is a slope of snow, what is left is a cliff
	var least := clampf(LEAST_CLIFF / maxf(barrier.height, 1.0), 0.6, 0.95)
	barrier.brink = _table_across(columns, 0.0)
	barrier.share = _table_across(columns, 0.0)
	barrier.width = _table_across(columns, 0.0)
	barrier.ledge = _table_across(columns, 0.0)
	barrier.upper = _table_across(columns, 1.0)
	barrier.soft_at = _table_across(columns, 0.0)
	barrier.soft_way = _table_across(columns, 0.0)
	var brink := barrier.brink
	for x in range(columns):
		var v := float(x) * cell - width * 0.5
		var off := v - barrier.gap
		var beyond := absf(off) - (barrier.gap_left if off < 0.0 else barrier.gap_right)
		var out := maxf(beyond, 0.0)
		var tilt := barrier.left_tilt if off < 0.0 else barrier.right_tilt
		var at := barrier.at + (barrier.left_down if off < 0.0 else barrier.right_down)
		at -= tilt * 170.0 * (1.0 - exp(-out / 170.0))
		at += 52.0 * minf(out / 90.0, 1.0) * noise.get_noise_2d(v / 240.0, 3.0)
		at = maxf(minf(at, no_lower[x]), no_higher[x])
		brink[x] = at
	# No corner where it has to keep clear of the open ground
	brink = blur(brink, 3)
	for x in range(columns):
		var v := float(x) * cell - width * 0.5
		var off := v - barrier.gap
		var beyond := absf(off) - (barrier.gap_left if off < 0.0 else barrier.gap_right)
		# Buttresses stand out of it and gullies run back into it
		var prow := 1.0 - 2.0 * absf(noise.get_noise_2d(v / 46.0, 11.0))
		brink[x] += minf(maxf(beyond, 0.0) / 14.0, 1.0) * (5.0 * prow + 4.0 * noise.get_noise_2d(v / 17.0, 17.0))
		var share := smoothstep(6.0 - barrier.gap_edge, 6.0, beyond)
		share *= clampf(0.88 + 0.42 * noise.get_noise_2d(v / 95.0, 29.0), least, 1.0)
		var soft_at := lerpf(barrier.at, brink[x] + 16.0, smoothstep(4.0, 22.0, beyond))
		var soft_way := lerpf(barrier.way, 44.0, smoothstep(4.0, 22.0, beyond))
		if barrier.chute != INF:
			var beside := absf(v - barrier.chute)
			var shut := smoothstep(5.0, 11.0, beside)
			share *= shut
			var length_there := barrier.height / maxf(barrier.chute_grade - tan(deg_to_rad(18.0)), 0.2)
			soft_at = lerpf(brink[x], soft_at, smoothstep(11.0, 22.0, beside))
			soft_way = lerpf(length_there, soft_way, smoothstep(11.0, 22.0, beside))
		barrier.share[x] = share
		# Steep all along, but not everywhere a cliff: here one wall, there a
		# broad face, there two steps with a ledge between
		var broadest := maxf(barrier.height * maxf(share, 0.4) / lerpf(2.1, 1.75, smoothstep(20.0, 70.0, beyond)), 3.0)
		barrier.width[x] = lerpf(2.5, broadest, clampf(0.5 + 1.1 * noise.get_noise_2d(v / 60.0, 41.0), 0.0, 1.0))
		barrier.ledge[x] = 20.0 * smoothstep(0.02, 0.3, noise.get_noise_2d(v / 85.0, 53.0)) * smoothstep(14.0, 40.0, beyond) * smoothstep(17.0, 21.0, barrier.height * share)
		if barrier.ledge[x] > 0.0:
			barrier.upper[x] = 0.55 + 0.25 * noise.get_noise_2d(v / 70.0, 61.0)
			barrier.width[x] = 2.5
		barrier.soft_at[x] = soft_at
		barrier.soft_way[x] = soft_way
	barrier.brink = brink
	barrier.first = barrier.at - barrier.way * 0.5
	barrier.last = barrier.at + barrier.way * 0.5
	for x in range(columns):
		barrier.first = minf(barrier.first, minf(brink[x] - 14.0, barrier.soft_at[x] - barrier.soft_way[x] * 0.5))
		barrier.last = maxf(barrier.last, maxf(brink[x] + 14.0, barrier.soft_at[x] + barrier.soft_way[x] * 0.5))


func _table_across(columns: int, value: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(columns)
	out.fill(value)
	return out


## The open ground above the barrier reaches down to here, that below it up to
## there, column by column
func _mark_open_ground(barrier: Barrier, columns: int, cell: float, no_higher: PackedFloat32Array, no_lower: PackedFloat32Array) -> void:
	var from := maxi(int(barrier.at) - 260, 0)
	var to := mini(int(barrier.at) + 260, line_v.size() - 1)
	var held_to := barrier.at - barrier.way * 0.5
	var free_from := barrier.at + barrier.way * 0.5
	for i in range(from, to + 1, 2):
		var above := float(i) < barrier.at
		var reach_left := minf(half_left[i] * 0.7, 26.0)
		var reach_right := minf(half_right[i] * 0.7, 26.0)
		var v_lo := minf(line_v[i] - 7.0, middle[i] - reach_left)
		var v_hi := maxf(line_v[i] + 7.0, middle[i] + reach_right)
		if (above and float(i) > held_to) or (not above and float(i) < free_from):
			continue
		for x in range(maxi(int((v_lo + width * 0.5) / cell), 0), mini(int((v_hi + width * 0.5) / cell), columns - 1) + 1):
			if above:
				no_higher[x] = maxf(no_higher[x], float(i) + BRINK_ROOM)
			else:
				no_lower[x] = minf(no_lower[x], float(i) - BRINK_ROOM)


# =============================================================================
# READING IT
# =============================================================================

## The point of the line at s (v, s)
func line_point(s: float) -> Vector2:
	var at := clampf(s, 0.0, length)
	var i := mini(int(at), line_v.size() - 2)
	return Vector2(lerpf(line_v[i], line_v[i + 1], at - float(i)), at)


## The way the line runs at s (unit)
func line_direction(s: float) -> Vector2:
	var at := clampf(s, 0.0, length)
	return (line_point(at + 2.0) - line_point(at - 2.0)).normalized()


func part_at(s: float) -> Part:
	for part in parts:
		if s < part.to:
			return part
	return parts[-1]


static func blur(values: PackedFloat32Array, radius: int) -> PackedFloat32Array:
	var last := values.size() - 1
	var out := PackedFloat32Array()
	out.resize(last + 1)
	var sum := 0.0
	for k in range(-radius, radius + 1):
		sum += values[clampi(k, 0, last)]
	var over := 1.0 / float(2 * radius + 1)
	for i in range(last + 1):
		out[i] = sum * over
		sum += values[mini(i + radius + 1, last)] - values[maxi(i - radius, 0)]
	return out
