class_name MountainIce
extends RefCounted
## Lays the glacier of a mountain: a tongue of ice that the way down goes over
## from its head to its snout, with moraines along its edges and crevasses in
## it (GlacierField).
##
## Rows of crevasses shut it from one side by turns, now from the left, now from
## the right, and the line winds through the openings. Where one would go
## straight on lies a snow bridge that may not hold. In two rows, one after the
## other, the slots run on to the cliffs beside the ice, one to either side: past
## the line there is no way round. Nothing but the line's own snow is promised.
##
## Works in the mountain's own frame (MountainPlan); hand_over() turns the field
## to where the mountain looks.

## The ice ends over this many metres; moraines are this high and this far from it
const EDGE := 10.0
const MORAINE_HEIGHT := 3.5
const MORAINE_OFF := 5.0
## They close in a bow round the snout from so far above it, and so far below it
## there can be some of them
const BOW := 26.0
const BEYOND_SNOUT := 24.0
## How much the middle of the tongue stands over its edges (metres)
const SWELL := 1.6
## The snow over a bridged crevasse lies this much lower (metres)
const BRIDGE_SAG := 0.45
## Half width of the opening that the line goes through, measured from the line
## to the end of a slot (metres)
const OPENING := 7.7
## Slots that may be anywhere keep this far from the line (metres)
const CLEAR := 14.0
## Between the edges of two crevasses (metres)
const APART := 3.0

var ground: MountainGround
var plan: MountainPlan
var part: MountainPlan.Part = null
var field: GlacierField = null

## Ends of the ice (s), where bare ice begins, and where its tongue narrows
var head: float = 0.0
var snout: float = 0.0
var bare_from: float = 0.0

var _rng: RandomNumberGenerator
var _fine: FastNoiseLite
var _at: int = 0


## Is there a glacier on this mountain, and where
func setup(sheet: MountainGround, seed_value: int) -> void:
	ground = sheet
	plan = sheet.plan
	part = null
	field = null
	for candidate in plan.parts:
		if candidate.kind == ProceduralMountainGenerator.StretchKind.GLACIER:
			part = candidate
			break
	if part == null:
		return
	_rng = RandomNumberGenerator.new()
	_rng.seed = seed_value + 4241
	_fine = MountainGround.noise(seed_value + 909, 21.0, 2)
	head = part.from + 6.0
	snout = part.to - 2.0
	bare_from = lerpf(head, snout, 0.45)
	field = GlacierField.new()
	field.flow_direction = Vector2.DOWN
	field.grid_width = ground.width
	field.grid_depth = ground.depth
	field.cell_size = ground.cell
	field.weights = MountainGround.filled(ground.width * ground.depth, 0.0)
	field.moraine = MountainGround.filled(ground.width * ground.depth, 0.0)


## Middle of the ice at s (v)
func middle(s: float) -> float:
	return plan.middle[clampi(int(s), 0, plan.middle.size() - 1)]


## Half width of the ice at s: round at the head, a tongue at the snout
func half_width(s: float) -> float:
	if s <= head or s >= snout:
		return 0.0
	var i := clampi(int(s), 0, plan.half_left.size() - 1)
	var w := 0.5 * (plan.half_left[i] + plan.half_right[i]) - 3.0
	w *= sqrt(clampf((s - head) / 26.0, 0.0, 1.0))
	w *= lerpf(0.55, 1.0, smoothstep(snout - 6.0, snout - 80.0, s))
	return w * sqrt(clampf((snout - s) / 24.0, 0.0, 1.0))


## Metres from the edge of the ice to a point beside it (0 on it)
func distance(p: Vector2) -> float:
	if p.y > snout - BOW:
		# Round the snout
		return maxf(p.distance_to(Vector2(middle(snout - BOW), snout - BOW)) - half_width(snout - BOW), 0.0)
	var beyond := maxf(head - p.y, 0.0)
	var inside := clampf(p.y, head + 22.0, snout - 30.0)
	var beside := maxf(absf(p.x - middle(clampf(p.y, head, snout))) - half_width(inside), 0.0)
	return sqrt(beyond * beyond + beside * beside)


# =============================================================================
# THE ICE
# =============================================================================

## Some rows of ice and moraine (before the line is laid over them)
func ice_step() -> float:
	if part == null:
		return 1.0
	var first := maxi(int((head - 10.0 - ground.corner.y) / ground.cell), 1)
	var last := mini(int((snout + BEYOND_SNOUT - ground.corner.y) / ground.cell), ground.depth - 2)
	var to := mini(_at + 24, last - first + 1)
	while _at < to:
		_lay_row(first + _at)
		_at += 1
	if _at <= last - first:
		return float(_at) / float(last - first + 1)
	_at = 0
	return 1.0


func _lay_row(z: int) -> void:
	var s := ground.corner.y + float(z) * ground.cell
	var centre := middle(s)
	var w := half_width(s)
	# Round the snout the ridge of rubble closes in a bow
	var tongue := half_width(snout - BOW)
	var bow := Vector2(middle(snout - BOW), snout - BOW)
	var line := plan.line_v[clampi(int(s), 0, plan.line_v.size() - 1)]
	var reach := maxf(w, tongue) + 24.0
	var x0 := maxi(int((centre - reach - ground.corner.x) / ground.cell), 0)
	var x1 := mini(int((centre + reach - ground.corner.x) / ground.cell), ground.width - 1)
	var row := z * ground.width
	for x in range(x0, x1 + 1):
		var v := ground.corner.x + float(x) * ground.cell
		var ragged := 5.0 * _fine.get_noise_2d(v, s)
		var aside := absf(v - centre) + ragged
		var weight := 0.0
		if w > 0.5:
			weight = 1.0 - smoothstep(w - EDGE, w + 2.0, aside)
			ground.heights[row + x] += SWELL * maxf(1.0 - (aside / w) * (aside / w), 0.0) * minf(w / 20.0, 1.0)
		var off := INF
		if s > bow.y:
			off = Vector2(v, s).distance_to(bow) + ragged - tongue - MORAINE_OFF
		elif s > head + 24.0:
			off = aside - w - MORAINE_OFF
		if absf(off) < 12.0:
			# Not across the line, which leaves the ice there
			var stones := MORAINE_HEIGHT * exp(-off * off / 16.0) * smoothstep(9.0, 22.0, absf(v - line))
			stones *= 1.0 + 1.1 * _fine.get_noise_2d(v * 1.9, s * 1.9)
			if stones > 0.02:
				ground.heights[row + x] += stones
				field.moraine[row + x] = stones
		if weight > 0.0:
			field.weights[row + x] = weight


# =============================================================================
# CREVASSES
# =============================================================================

## Plan the crevasses, then cut them one after the other (after the line is laid)
func crevasses_step() -> float:
	if part == null:
		return 1.0
	if _at == 0:
		_plan_crevasses()
	var to := mini(_at + 2, field.crevasses.size())
	while _at < to:
		_cut(field.crevasses[_at])
		_at += 1
	if _at < field.crevasses.size():
		return float(_at) / float(field.crevasses.size())
	_at = 0
	_finish()
	return 1.0


func _plan_crevasses() -> void:
	var kinds := GlacierField.CrevasseKind
	# The rows that shut the way round come first: nothing may keep them away
	var shut := {}
	for barrier in part.barriers:
		for side: float in [-1.0, 1.0]:
			var s := barrier.at + (barrier.left_down if side < 0.0 else barrier.right_down)
			var gap := barrier.gap_left if side < 0.0 else barrier.gap_right
			shut[_nearest_mark(s)] = Vector2(side, absf(barrier.gap + side * (gap + 9.0) - _line(s)))
	for row in range(part.marks.size()):
		if shut.has(row):
			_open_row(row, shut[row].x, shut[row].y)
	for row in range(part.marks.size()):
		if not shut.has(row):
			_open_row(row, _shut_side(row), 0.0)
	# The bergschrund, where the ice pulls away from the face at its head
	var s := head + 17.0
	var w := half_width(s)
	for side: float in [-1.0, 1.0]:
		var from := _line(s) + side * (OPENING + _rng.randf_range(0.5, 3.0))
		var to := middle(s) + side * w * _rng.randf_range(0.72, 0.9)
		if (to - from) * side > 9.0:
			_add(kinds.BERGSCHRUND, _crooked(Vector2(from, s), Vector2(to, s + 7.0)), _rng.randf_range(2.2, 3.4), _rng.randf_range(10.0, 14.0), side == part.hand, _rng.randf_range(0.3, 0.8))
	_scatter_crevasses()


func _nearest_mark(s: float) -> int:
	var best := 0
	for k in range(part.marks.size()):
		if absf(part.marks[k] - s) < absf(part.marks[best] - s):
			best = k
	return best


## Which side of the line a row shuts: the one it does not swing out to
func _shut_side(row: int) -> float:
	return -part.hand * (1.0 if row % 2 == 0 else -1.0)


func _line(s: float) -> float:
	return plan.line_point(s).x


## A row: a slot from the edge of the ice to the way straight on, a bridge over
## that, the opening with the line in it, and mostly something on its other side
## as well. reach: how far from the line the slot must go (0: as the ice does)
func _open_row(row: int, side: float, reach: float) -> void:
	var kinds := GlacierField.CrevasseKind
	var s := part.marks[row]
	var line := _line(s)
	var edge := absf(middle(s) + side * (half_width(s) - 4.0) - line)
	var far := reach if reach > 0.0 else edge * _rng.randf_range(0.75, 1.0)
	var back := -_rng.randf_range(2.0, 7.0) if reach == 0.0 else 0.0
	var width := _rng.randf_range(2.2, 3.4)
	var depth := _rng.randf_range(8.0, 13.0)
	var bridge_to := _rng.randf_range(17.0, 23.0)
	if part.recipe.get("bridges", 0.7) > _rng.randf():
		_add(kinds.TRANSVERSE, _crooked(Vector2(line + side * OPENING, s), Vector2(line + side * bridge_to, s + back * 0.3)),
			_rng.randf_range(1.8, 2.8), depth, true, _rng.randf_range(0.08, 0.3))
		_add(kinds.TRANSVERSE, _crooked(Vector2(line + side * (bridge_to + APART), s + back * 0.3), Vector2(line + side * far, s + back)), width, depth, false, 0.0)
	else:
		_add(kinds.TRANSVERSE, _crooked(Vector2(line + side * OPENING, s), Vector2(line + side * far, s + back)), width, depth, false, 0.0)
	# On the other side the opening is wider, and what ends it is as often hidden
	var from := OPENING + _rng.randf_range(3.0, 7.0)
	var other := absf(middle(s) - side * (half_width(s) - 6.0) - line)
	var to := minf(from + _rng.randf_range(14.0, 34.0), other)
	if to - from > 8.0:
		_add(kinds.TRANSVERSE, _crooked(Vector2(line - side * from, s + _rng.randf_range(-3.0, 3.0)), Vector2(line - side * to, s + _rng.randf_range(-8.0, 2.0))),
			_rng.randf_range(1.5, 3.0), _rng.randf_range(7.0, 12.0), _rng.randf() < (0.75 if s < bare_from else 0.35), _rng.randf_range(0.3, 0.95))


## Between the rows and along the edges, away from the line
func _scatter_crevasses() -> void:
	var kinds := GlacierField.CrevasseKind
	var s := head + 26.0
	while s < snout - 18.0:
		var w := half_width(s)
		for side: float in [-1.0, 1.0]:
			if _rng.randf() < 0.55:
				var span := _rng.randf_range(9.0, 20.0)
				var from := _line(s) + side * (CLEAR + _rng.randf_range(0.0, 26.0))
				var to := from + side * span
				if absf(to - middle(s)) < w - 5.0:
					_add(kinds.TRANSVERSE, _crooked(Vector2(from, s), Vector2(to, s - _rng.randf_range(0.0, 5.0))),
						_rng.randf_range(1.2, 2.8), _rng.randf_range(7.0, 12.0), _rng.randf() < (0.8 if s < bare_from else 0.2), pow(_rng.randf(), 0.8))
			if _rng.randf() < 0.4:
				var length := _rng.randf_range(9.0, 16.0)
				var out := middle(s) + side * (w - 5.5)
				if absf(out - _line(s)) > length + CLEAR:
					_add(kinds.MARGINAL, PackedVector2Array([Vector2(out, s), Vector2(out - side * length * 0.7, s - length * 0.7)]),
						_rng.randf_range(0.9, 1.8), _rng.randf_range(5.0, 9.0), _rng.randf() < (0.7 if s < bare_from else 0.2), pow(_rng.randf(), 0.8))
		s += _rng.randf_range(7.0, 12.0)


## A slot from one point to another, not quite straight
func _crooked(from: Vector2, to: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array([from])
	var pieces := clampi(roundi(from.distance_to(to) / 13.0), 1, 6)
	for k in range(1, pieces):
		var f := float(k) / float(pieces)
		out.append(from.lerp(to, f) + Vector2(0.0, -1.5 * sin(PI * f) + _rng.randf_range(-1.7, 1.7)))
	out.append(to)
	return out


## Add a crevasse unless it comes too close to one that is there
func _add(kind: int, points: PackedVector2Array, width: float, depth: float, bridged: bool, strength: float) -> void:
	var crevasse := GlacierField.Crevasse.new()
	crevasse.kind = kind
	crevasse.points = points
	crevasse.width = width
	crevasse.depth = depth
	crevasse.bridged = bridged
	crevasse.bridge_strength = clampf(strength, 0.05, 1.0)
	if crevasse.length() < 6.0:
		return
	for other in field.crevasses:
		var room := (other.width + width) * 0.5 + APART
		# Seldom near enough to look at each part of it
		if absf(other.points[0].y - points[0].y) > 60.0:
			continue
		for i in range(other.points.size() - 1):
			for k in range(points.size() - 1):
				var pair := Geometry2D.get_closest_points_between_segments(other.points[i], other.points[i + 1], points[k], points[k + 1])
				if pair[0].distance_to(pair[1]) < room - 0.01 and not _in_a_row(other, crevasse):
					return
	crevasse.id = field.crevasses.size()
	field.crevasses.append(crevasse)


## The two halves of one row lie end to end
func _in_a_row(a: GlacierField.Crevasse, b: GlacierField.Crevasse) -> bool:
	return a.points[-1].distance_to(b.points[0]) < APART + 0.6


## An open slot goes down to its depth at once, a bridge sags a little
func _cut(crevasse: GlacierField.Crevasse) -> void:
	# At least the nearest row of samples (2 m apart) goes the full depth, so a
	# narrow slot is never lost between them
	var half := maxf(crevasse.width * 0.5, 1.1)
	var reach := half + 2.5
	var lo := crevasse.points[0]
	var hi := lo
	var starts := PackedFloat32Array([0.0])
	for i in range(1, crevasse.points.size()):
		lo = Vector2(minf(lo.x, crevasse.points[i].x), minf(lo.y, crevasse.points[i].y))
		hi = Vector2(maxf(hi.x, crevasse.points[i].x), maxf(hi.y, crevasse.points[i].y))
		starts.append(starts[i - 1] + crevasse.points[i - 1].distance_to(crevasse.points[i]))
	var length := starts[-1]
	var from := ((lo - Vector2.ONE * reach - ground.corner) / ground.cell).ceil()
	var to := ((hi + Vector2.ONE * reach - ground.corner) / ground.cell).floor()
	for z in range(int(from.y), int(to.y) + 1):
		for x in range(int(from.x), int(to.x) + 1):
			var where := crevasse.locate(ground.corner + Vector2(x, z) * ground.cell)
			if where.x >= reach:
				continue
			var segment := int(where.z)
			var along := lerpf(starts[segment], starts[segment + 1], where.y)
			var cut := smoothstep(0.0, 2.5, minf(along, length - along))
			if crevasse.bridged:
				cut *= BRIDGE_SAG * (1.0 - smoothstep(half, reach, where.x))
			else:
				cut *= crevasse.depth * (1.0 - smoothstep(half - 0.3, half + 1.0, where.x))
			ground.heights[z * ground.width + x] -= cut


# =============================================================================
# HANDING OVER
# =============================================================================

## Lips, elevations and the centre line for the field
func _finish() -> void:
	for crevasse in field.crevasses:
		crevasse.lip_heights.clear()
		var last := crevasse.points.size() - 1
		for i in range(last + 1):
			var p := crevasse.points[i]
			var across := (crevasse.points[mini(i + 1, last)] - crevasse.points[maxi(i - 1, 0)]).normalized().orthogonal()
			var reach := crevasse.width * 0.5 + 2.5
			var lip := minf(ground.height_at(p + across * reach), ground.height_at(p - across * reach))
			if crevasse.bridged:
				lip = maxf(lip, ground.height_at(p) + BRIDGE_SAG)
			crevasse.lip_heights.append(lip)
	var s := head
	while s <= snout:
		field.centreline.append(Vector2(middle(s), s))
		field.half_widths.append(half_width(s))
		s += 4.0
	field.head_elevation = ground.height_at(Vector2(middle(head + 8.0), head + 8.0))
	field.snout_elevation = ground.height_at(Vector2(middle(snout - 6.0), snout - 6.0))
	field.ela_elevation = ground.height_at(Vector2(middle(bare_from), bare_from))


## The field as it lies in the world
func hand_over(turn: ProceduralMountainGenerator.Turn) -> GlacierField:
	if field == null:
		return null
	field.grid_min = turn.corner
	field.weights = turn.samples(field.weights)
	field.moraine = turn.samples(field.moraine)
	field.flow_direction = turn.direction(field.flow_direction)
	field.centreline = turn.points(field.centreline)
	for crevasse in field.crevasses:
		crevasse.points = turn.points(crevasse.points)
	field.build_index()
	return field
