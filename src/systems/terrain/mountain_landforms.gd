class_name MountainLandforms
extends MountainRockwork
## Rock ribs and gullies running down the fall line, crags, and rolls of wind-packed
## snow, laid out as an explicit list (Landform) and stamped onto the bare face.
##
## They keep off the line and the ways through the cliffs, off the floors of bowls
## and couloirs, both plateaus and the glacier with its moraines, which stay exactly
## as they are without them; near the line their sides stay below cliff steepness.
## They stand densely along the way down and thinly far out on the flanks. Faces too
## steep to hold snow are broken into buttresses and hollows as well.
##
## With them comes what the ground is made of: how bare the wind keeps it
## (Result.bareness) and where loose stones have gathered below the rock
## (Result.rubble).

## Metres either side of the line that they leave alone, and over which they then
## rise to their full height; the same beside a way through a cliff
const ROUTE_CLEAR := 10.0
const ROUTE_FADE := 7.0
const GAP_CLEAR := 14.0
const GAP_FADE := 8.0
## Either side of the direct way down a fork
const DIRECT_CLEAR := 7.0
## Closer to the line than this, a landform's sides are held to a step of
## MAX_STEP metres from one sample to the next (60 deg along the grid, 68 deg
## across its diagonal): steep rock, but no cliff
const GENTLE_DISTANCE := 50.0
const MAX_STEP := 3.4
## Out to the first distance from the line nothing changes the ground by more than
## the step from one sample to the next (metres). A sample that far off has
## neighbours further out, so all within the reach are looked at
const LOW_DISTANCE := 14.2
const LOW_REACH := 17.1
const LOW_STEP := 1.15
## A single sample stands no higher over all those around it than this, and lies
## no deeper below them (metres): two metres wide, it would be a needle or a hole
const MAX_TOOTH := 0.5
const MAX_HOLE := 0.25
## Faces steeper than this are broken up (the grade squared: 41 deg)
const FACE_GRADE_SQUARED := 0.75
## Share of the ground that ribs and crags take up near the way down, on the
## mildest mountain and on the wildest, and what is left of it far out
const COVER_MILD := 0.145
const COVER_WILD := 0.165
const FAR_SHARE := 0.3
## So near they stand at their densest, and so far off at their thinnest (metres)
const NEAR := 80.0
const FAR := 170.0
## Places that are tried for every rib or crag there is room for
const TRIES := 9.0
## Gullies are cut into slopes at least this steep (the grade: 30 deg)
const GULLY_GRADE := 0.577
## Rolls of snow for every piece of the way down: beside it, and anywhere
const KNOLLS_BESIDE := 16
const KNOLLS_ANYWHERE := 7
## Size of the squares that placed landforms are looked up by (metres)
const BUCKET := 32.0
## Samples that one step of the work looks at, about
const BLOCK := 6000

var forms: Array[Landform] = []

## Discs that placed landforms stand on, by square: Vector2i -> Array[Vector3] (v, s, radius)
var _taken: Dictionary = {}
var _wild: float = 0.0
var _cold: float = 0.0
## The way the rolls of snow lie
var _wind: Vector2 = Vector2.RIGHT
## Which side of which piece of the way down has rock beside it
var _rocky_sides: Dictionary = {}

## For raising them: the ground without them, the samples that they change, those
## of them near the line and nearest to it, and what those near it stand on
var _before: PackedFloat32Array
var _shaped: PackedInt32Array = PackedInt32Array()
var _near: PackedInt32Array = PackedInt32Array()
var _bed: PackedFloat32Array = PackedFloat32Array()
var _low: PackedInt32Array = PackedInt32Array()
var _sweep: int = 0
var _stage: int = 0


func setup(cliff_exposure: float, temperature: float) -> void:
	forms = []
	_taken.clear()
	_rocky_sides.clear()
	_wild = clampf((cliff_exposure - 0.2) / 0.7, 0.0, 1.0)
	# On a cold mountain the wind packs snow onto every ledge
	_cold = clampf((-5.0 - temperature) / 20.0, 0.0, 1.0)
	_wind = Vector2.from_angle(_rng.randf_range(0.0, TAU))


# =============================================================================
# WHERE THEY STAND
# =============================================================================

## Some rows of the ground: where nothing may be built
func keep_step() -> float:
	var to := mini(_at + 60, rows)
	while _at < to:
		_keep_row(_at)
		_at += 1
	if _at < rows:
		return float(_at) / float(rows)
	_at = 0
	return 1.0


func _keep_row(z: int) -> void:
	var s := corner.y + float(z) * cell
	var i := clampi(int(s), 0, plan.line_v.size() - 1)
	var row := z * columns
	var clear := ROUTE_CLEAR
	var fade := ROUTE_FADE
	for barrier in plan.barriers:
		if absf(s - barrier.at) < barrier.way * 0.5 + 8.0 and barrier.gap_left < 20.0:
			clear = GAP_CLEAR
			fade = GAP_FADE
	# The line, however it runs here: from the first sample near it to the last
	var lo := INF
	var hi := -INF
	for k in range(maxi(i - 24, 0), mini(i + 24, plan.line_v.size() - 1) + 1, 3):
		lo = minf(lo, plan.line_v[k])
		hi = maxf(hi, plan.line_v[k])
	if s > -24.0 and s < plan.length + 24.0:
		for x in range(_column(lo - clear - fade - 4.0), _column(hi + clear + fade + 4.0) + 1):
			free[row + x] = smoothstep(clear, clear + fade, route[row + x])
	var part := plan.part_at(s)
	# The floor of a bowl or a couloir is all snow
	if s > 0.0 and (part.kind == ProceduralMountainGenerator.StretchKind.BOWL or part.kind == ProceduralMountainGenerator.StretchKind.COULOIR):
		_keep(row, plan.middle[i] - plan.half_left[i], plan.middle[i] + plan.half_right[i], 6.0)
	if not part.direct_line.is_empty():
		var f := clampf((s - part.from) / part.length(), 0.0, 1.0)
		var v := lerpf(part.direct_line[0].x, part.direct_line[-1].x, f)
		_keep(row, v - DIRECT_CLEAR, v + DIRECT_CLEAR, 6.0)
	for plateau: Vector3 in [Vector3(ground.summit.x, ground.summit.y, SUMMIT_CLEAR), Vector3(ground.camp.x, ground.camp.y, CAMP_CLEAR)]:
		var reach := plateau.z + PLATEAU_FADE
		if absf(s - plateau.y) < reach:
			for x in range(_column(plateau.x - reach), _column(plateau.x + reach) + 1):
				var away := Vector2(corner.x + float(x) * cell, s).distance_to(Vector2(plateau.x, plateau.y))
				free[row + x] *= smoothstep(plateau.z, reach, away)
	if ice.part != null and s > ice.head - ICE_CLEAR - ICE_FADE and s < ice.snout + MountainIce.BEYOND_SNOUT:
		var middle := ice.middle(s)
		var weights := ice.field.weights
		var moraine := ice.field.moraine
		for x in range(_column(middle - 100.0), _column(middle + 100.0) + 1):
			if weights[row + x] > 0.0 or moraine[row + x] > 0.2:
				free[row + x] = 0.0
			else:
				free[row + x] *= smoothstep(ICE_CLEAR, ICE_CLEAR + ICE_FADE, ice.distance(Vector2(corner.x + float(x) * cell, s)))


## Nothing between two places on a row, and what there is rises beyond them
func _keep(row: int, from: float, to: float, fade: float) -> void:
	for x in range(_column(from - fade), _column(to + fade) + 1):
		var v := corner.x + float(x) * cell
		free[row + x] *= smoothstep(0.0, fade, maxf(from - v, v - to))


## One piece of the way down with everything on either side of it
func plan_step() -> float:
	var count := pieces() + 3
	if _at == 0:
		_plan_beside(0)
	elif _at <= pieces():
		if _at < pieces():
			_plan_beside(_at)
		_fill_sides(_at - 1)
		_plan_on_the_face(float(_at - 1) * PIECE)
		_plan_knolls(float(_at - 1) * PIECE)
	else:
		# Behind the summit and beyond base camp
		_plan_on_the_face(-PIECE if _at == pieces() + 1 else plan.length)
	_at += 1
	if _at < count:
		return float(_at) / float(count)
	_at = 0
	return 1.0


## Ribs and crags down both sides of the line, close enough to be seen well from it
func _plan_beside(piece: int) -> void:
	for side: float in [-1.0, 1.0]:
		var s := float(piece) * PIECE + _rng.randf_range(0.0, 34.0)
		while s < float(piece + 1) * PIECE:
			for attempt in range(7):
				# Where there is little room, something smaller
				var scale := 1.0 - 0.1 * float(attempt)
				var at := clampf(s + _rng.randf_range(-9.0, 9.0), 26.0, plan.length - 30.0)
				var form: Landform = null
				if _rng.randf() < lerpf(0.5, 0.42, _wild):
					form = _new_crag(scale)
				else:
					form = _new_rib(scale)
					form.half_length = minf(form.half_length, _rng.randf_range(20.0, 38.0))
				var reach := form.half_width if form.kind == ProceduralMountainGenerator.LandformKind.RIB else maxf(form.half_width, form.half_length)
				form.center = beside_line(at, side, _room_beside(at, side) + 1.0 + reach + _rng.randf_range(0.0, 13.0) * scale)
				# Down the fall line, turned towards the line's own direction beside it
				form.along = (ground.fall_line(form.center) + plan.line_direction(at) * 1.2).normalized()
				if _place(form, lerpf(12.0, 8.0, _wild)):
					_rocky_sides[Vector2i(int(at / PIECE), int(side))] = true
					break
			s += _rng.randf_range(lerpf(38.0, 26.0, _wild), lerpf(56.0, 42.0, _wild))


## Metres off the line to where a landform may stand: past the floor of a bowl
func _room_beside(s: float, side: float) -> float:
	var part := plan.part_at(s)
	if part.kind != ProceduralMountainGenerator.StretchKind.BOWL and part.kind != ProceduralMountainGenerator.StretchKind.COULOIR:
		return ROUTE_CLEAR
	var i := clampi(int(s), 0, plan.line_v.size() - 1)
	return maxf(side * (plan.middle[i] - plan.line_v[i]) + (plan.half_right[i] if side > 0.0 else plan.half_left[i]) + 4.0, ROUTE_CLEAR)


## A piece of the way down with nothing on one side of the line, because there is
## little room there: a small crag where there is most of it
func _fill_sides(piece: int) -> void:
	for side: float in [-1.0, 1.0]:
		if _rocky_sides.has(Vector2i(piece, int(side))) or _rocky_sides.has(Vector2i(piece - 1, int(side))):
			continue
		var spots: Array[Vector3] = []
		var form := _new_crag(0.1)
		form.height = _rng.randf_range(3.0, 4.0)
		var at := maxf(26.0, float(piece) * PIECE + 4.0)
		while at < minf(plan.length - 30.0, float(piece + 1) * PIECE - 4.0):
			for off: float in [3.5, 5.5, 8.0, 11.0, 15.0, 20.0, 26.0]:
				var p := beside_line(at, side, _room_beside(at, side) + off)
				var room := ground.sample(free, p) * 2.0
				for out: Vector2 in [Vector2(3.0, 0.0), Vector2(-3.0, 0.0), Vector2(0.0, 3.0), Vector2(0.0, -3.0)]:
					room += ground.sample(free, p + out)
				spots.append(Vector3(p.x, p.y, room - off * 0.01))
			at += 6.0
		spots.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.z > b.z)
		for spot in spots:
			form.center = Vector2(spot.x, spot.y)
			form.along = ground.fall_line(form.center)
			if _place(form, 3.0):
				_rocky_sides[Vector2i(piece, int(side))] = true
				break


## Ribs with gullies beside them, and crags, over the rest of the face from s to
## PIECE metres further down
func _plan_on_the_face(from: float) -> void:
	var span := float(columns - 1) * cell
	var near_area := PIECE * minf(2.0 * NEAR + 0.6 * (FAR - NEAR), span)
	var wanted := (near_area + (PIECE * span - near_area) * FAR_SHARE) * lerpf(COVER_MILD, COVER_WILD, _wild)
	var taken := 0.0
	for form in forms:
		if form.center.y >= from and form.center.y < from + PIECE:
			taken += _footprint(form)
	for _try in range(int(TRIES * PIECE * span / 4500.0)):
		if taken >= wanted:
			break
		var p := Vector2(corner.x + _rng.randf_range(12.0, span - 12.0), from + _rng.randf() * PIECE)
		var away := far_from_line(p)
		if ground.sample(route, p) < 34.0:
			continue
		# Rock comes in fields, with open slopes between them; thinner where
		# nobody looks: far out on the flanks, behind the summit
		var rocky := smoothstep(-0.25, 0.45, ground.rocky.get_noise_2d(p.x, p.y))
		if _rng.randf() > (0.06 + 0.94 * rocky) * (0.35 if p.y < -24.0 else lerpf(1.0, FAR_SHARE, smoothstep(NEAR, FAR, away))):
			continue
		var rib := _rng.randf() < 0.62
		var form := _new_rib(1.0) if rib else _new_crag(1.0)
		form.center = p
		form.along = ground.fall_line(p)
		if not _place(form, lerpf(30.0, 9.0, rocky) + _rng.randf_range(0.0, 6.0)):
			continue
		taken += _footprint(form)
		if not rib:
			continue
		# A gully down one side of it, and often another rib beyond. Only where
		# it is steep enough for snow to run down it and not lie where it falls in
		var fall := ground.height_at(p - form.along * 18.0) - ground.height_at(p + form.along * 18.0)
		if fall < 36.0 * GULLY_GRADE:
			continue
		var across := form.along.orthogonal() * (1.0 if _rng.randf() < 0.5 else -1.0)
		var gully := Landform.new()
		gully.kind = ProceduralMountainGenerator.LandformKind.GULLY
		gully.half_width = _rng.randf_range(4.5, 7.0)
		gully.half_length = form.half_length * _rng.randf_range(0.8, 1.15)
		gully.height = -_rng.randf_range(2.0, 4.0)
		gully.along = form.along
		gully.center = form.center + across * (form.half_width + gully.half_width) + form.along * _rng.randf_range(-8.0, 8.0)
		gully.variation = _rng.randi()
		if not _place(gully, -3.0):
			continue
		if _rng.randf() < 0.6:
			var twin := _new_rib(0.85)
			twin.half_length = maxf(minf(twin.half_length, form.half_length * _rng.randf_range(0.6, 1.1)), 18.0)
			twin.along = form.along.rotated(_rng.randf_range(-0.12, 0.12))
			twin.center = gully.center + across * (gully.half_width + twin.half_width) + form.along * _rng.randf_range(-14.0, 14.0)
			if _place(twin, -3.0):
				taken += _footprint(twin)


## Rolls and drifts of snow, most of them where the line passes
func _plan_knolls(from: float) -> void:
	var span := float(columns - 1) * cell
	for k in range(KNOLLS_BESIDE + KNOLLS_ANYWHERE):
		var form := Landform.new()
		form.kind = ProceduralMountainGenerator.LandformKind.KNOLL
		form.half_width = _rng.randf_range(4.0, 9.0)
		form.half_length = form.half_width * _rng.randf_range(1.2, 2.6)
		form.height = clampf(form.half_width * _rng.randf_range(0.17, 0.34), 0.7, 2.5)
		form.along = _wind.rotated(_rng.randf_range(-0.4, 0.4))
		form.bare = _rng.randf_range(0.5, 1.0) if _rng.randf() < 0.22 else 0.0
		form.variation = _rng.randi()
		if k < KNOLLS_BESIDE:
			var at := clampf(from + _rng.randf() * PIECE, 24.0, plan.length - 28.0)
			form.center = beside_line(at, 1.0 if _rng.randf() < 0.5 else -1.0, _rng.randf_range(14.0, 60.0))
		else:
			form.center = Vector2(corner.x + _rng.randf_range(8.0, span - 8.0), from + _rng.randf() * PIECE)
		_place(form, 1.0)


func _new_rib(scale: float) -> Landform:
	var form := Landform.new()
	form.kind = ProceduralMountainGenerator.LandformKind.RIB
	form.half_width = maxf(_rng.randf_range(4.2, 8.8) * scale, 4.0)
	form.half_length = maxf(lerpf(20.0, 68.0, pow(_rng.randf(), 1.4)) * scale, 18.0)
	form.height = clampf(form.half_width * _rng.randf_range(0.85, 1.35) * lerpf(0.85, 1.1, _wild), 3.0, 10.0)
	form.bare = _rng.randf_range(0.55, 1.0) - 0.3 * _cold
	form.variation = _rng.randi()
	return form


func _new_crag(scale: float) -> Landform:
	var form := Landform.new()
	form.kind = ProceduralMountainGenerator.LandformKind.CRAG
	var across := lerpf(5.2, 11.5, _rng.randf()) * scale
	# From a buttress to a wall across the slope
	var stretch := _rng.randf_range(0.75, 1.6)
	form.half_width = clampf(across * stretch, 4.0, 12.5)
	form.half_length = clampf(across / stretch, 4.0, 12.5)
	form.height = clampf(across * _rng.randf_range(0.7, 1.15) * lerpf(0.85, 1.1, _wild), 3.0, 10.0)
	form.bare = _rng.randf_range(0.5, 1.0) - 0.3 * _cold
	form.variation = _rng.randi()
	return form


## Ground a rib or a crag stands on (square metres)
func _footprint(form: Landform) -> float:
	match form.kind:
		ProceduralMountainGenerator.LandformKind.RIB:
			return 3.4 * form.half_length * form.half_width
		ProceduralMountainGenerator.LandformKind.CRAG:
			return 2.8 * form.half_length * form.half_width
	return 0.0


## Take a landform into the list if the ground under it is free and nothing
## else stands within gap metres (negative: they may touch). Returns whether it was.
func _place(form: Landform, gap: float) -> bool:
	var radius := form.half_width
	var ends := form.half_length - form.half_width
	if ends < 0.0:
		radius = form.half_length
		ends = 0.0
	var steps := int(ceil(ends / 7.0))
	var spots: Array[Vector3] = []
	for i in range(-steps, steps + 1):
		var p := form.center + form.along * (ends * float(i) / float(maxi(steps, 1)))
		if ground.sample(free, p) < 0.8:
			return false
		# Its flanks may run out where the ground has to stay, its body may not
		if form.kind != ProceduralMountainGenerator.LandformKind.KNOLL and ground.sample(route, p) < ROUTE_CLEAR + radius * 0.8:
			return false
		var key := Vector2i((p / BUCKET).floor())
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				for other: Vector3 in _taken.get(key + Vector2i(dx, dz), []):
					if Vector2(other.x, other.y).distance_to(p) < other.z + radius + gap:
						return false
		spots.append(Vector3(p.x, p.y, radius))
	for spot in spots:
		var key := Vector2i((Vector2(spot.x, spot.y) / BUCKET).floor())
		if not _taken.has(key):
			_taken[key] = []
		(_taken[key] as Array).append(spot)
	forms.append(form)
	return true


# =============================================================================
# THEIR SHAPE
# =============================================================================

## One landform after the other
func stamp_step() -> float:
	if _at < forms.size():
		var form := forms[_at]
		match form.kind:
			ProceduralMountainGenerator.LandformKind.RIB:
				_stamp_rib(form)
			ProceduralMountainGenerator.LandformKind.CRAG:
				_stamp_crag(form)
			ProceduralMountainGenerator.LandformKind.GULLY:
				_stamp_gully(form)
			ProceduralMountainGenerator.LandformKind.KNOLL:
				_stamp_knoll(form)
		_at += 1
	if _at < forms.size():
		return float(_at) / float(forms.size())
	_at = 0
	return 1.0


## The samples of row z (metres from the landform's middle) that lie within
## reach along and beside of it: first and last column, relative to nothing
## but the grid (x > y when there are none)
func _row_span(form: ProceduralMountainGenerator.Landform, z: float, reach: float, beside: float) -> Vector2i:
	var lo := -INF
	var hi := INF
	var a := form.along
	for strip: Vector3 in [Vector3(a.x, z * a.y, reach), Vector3(-a.y, z * a.x, beside)]:
		if absf(strip.x) < 0.0001:
			if absf(strip.y) > strip.z:
				return Vector2i(1, 0)
			continue
		var e0 := (-strip.z - strip.y) / strip.x
		var e1 := (strip.z - strip.y) / strip.x
		lo = maxf(lo, minf(e0, e1))
		hi = minf(hi, maxf(e0, e1))
	if lo > hi:
		return Vector2i(1, 0)
	var x0 := form.center.x - corner.x
	return Vector2i(
		maxi(0, int(ceil((x0 + lo) / cell))),
		mini(columns - 1, int(floor((x0 + hi) / cell))))


## First and last row of the grid within reach metres of a landform's middle
func _rows(form: ProceduralMountainGenerator.Landform, reach: float) -> Vector2i:
	var z0 := form.center.y - corner.y
	return Vector2i(
		maxi(0, int(ceil((z0 - reach) / cell))),
		mini(rows - 1, int(floor((z0 + reach) / cell))))


## A rib: a broken crest running down the fall line. It rises in steps, each
## one levelling off towards its lower end and breaking away there, with gaps
## between some of them; one flank is steeper than the other.
func _stamp_rib(form: Landform) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = form.variation
	var n := int(ceil(2.0 * form.half_length)) + 1
	var crest := _zeros(n)
	var ledge := _zeros(n)
	var bend := _zeros(n)
	var width := _zeros(n)
	var i := 0
	while i < n:
		var length := rng.randi_range(8, 22)
		var top := rng.randf_range(0.7, 1.0)
		if i > 10 and rng.randf() < 0.24:
			top = rng.randf_range(0.02, 0.25)
			length = rng.randi_range(5, 10)
		var foot := top * rng.randf_range(0.4, 0.8)
		for k in range(mini(length, n - i)):
			var f := float(k) / float(length)
			crest[i + k] = lerpf(foot, top, f)
			ledge[i + k] = 1.0 - f
		i += length
	crest = MountainPlan.blur(crest, 1)
	var wander := rng.randf_range(-5000.0, 5000.0)
	for k in range(n):
		var ends := smoothstep(0.0, 13.0, float(k)) * smoothstep(0.0, 7.0, float(n - 1 - k))
		crest[k] *= ends
		bend[k] = outline.get_noise_2d(wander + float(k) * 0.4, 0.0) * form.half_width * 1.1
		width[k] = form.half_width * (0.9 + 0.45 * outline.get_noise_2d(wander + float(k) * 0.9, 400.0)) * lerpf(0.55, 1.0, ends)
	# Flat top as a share of the width: the flanks stay two samples wide, or the
	# grid would cut them into a row of even teeth
	var broadest := clampf(1.0 - 4.4 / form.half_width, 0.0, 0.5)
	var core_left := rng.randf_range(0.0, broadest)
	var core_right := rng.randf_range(0.0, broadest)
	var rubble_side := -1.0 if core_left < core_right else 1.0
	var snow_kept := 0.75 - 0.55 * form.bare

	var ax := form.along.x
	var az := form.along.y
	var beside := form.half_width * 2.1 + 3.0
	var below := form.half_width * 1.4 + 3.0
	var span_rows := _rows(form, form.half_length + below + beside)
	for gz in range(span_rows.x, span_rows.y + 1):
		var wz := corner.y + float(gz) * cell
		var rz := wz - form.center.y
		var span := _row_span(form, rz, form.half_length + below, beside)
		for gx in range(span.x, span.y + 1):
			var index := gz * columns + gx
			var room := free[index]
			if room <= 0.0:
				continue
			var wx := corner.x + float(gx) * cell
			var rx := wx - form.center.x
			var t := rx * ax + rz * az + form.half_length
			if t < 0.0:
				continue
			var k := mini(int(t), n - 1)
			var u := rz * ax - rx * az - bend[k]
			var edge := outline.get_noise_2d(wx, wz)
			var facet := facets.get_noise_2d(wx, wz)
			var r := absf(u) / width[k] + 0.4 * edge + 0.14 * facet
			var core := core_left if u < 0.0 else core_right
			var body := clampf((1.0 - r) / (1.0 - core), 0.0, 1.0)
			var h := 0.0
			if body > 0.0 and t < float(n):
				h = form.height * crest[k] * (body + 0.2 * facet * minf(body * 2.0, 1.0))
				if h > 0.0:
					h *= room
					if h > rock[index]:
						rock[index] = h
					# Bare along the shoulders, snow where the crest lies back
					var stands := clampf(h / 1.8, 0.0, 1.0)
					var bare := stands * (0.66 + 0.3 * body) + 0.3 * facet + 0.5 * edge
					bare -= snow_kept * ledge[k] * smoothstep(0.55, 0.95, body)
					bare = clampf(bare * (0.75 + 0.25 * form.bare), WINDSWEPT, 1.0) * room
					if bare > bareness[index]:
						bareness[index] = bare
			# Stones along the foot of the gentler flank and below the end
			if h < 1.0:
				var fan := 0.0
				if t >= float(n) - 7.0:
					fan = 1.05 - (t - float(n) + 7.0) / (below + 7.0) - 0.6 * maxf(absf(u) / form.half_width - 0.7, 0.0)
				elif u * rubble_side > 0.0:
					fan = 0.95 - 1.1 * maxf(r - 1.0, 0.0) - 0.5 * (1.0 - crest[k])
				var stones := clampf((fan + 0.2 * facet + 0.8 * edge) * room, 0.0, 1.0)
				if stones > rubble[index]:
					rubble[index] = stones


## A crag: one to three blocks standing out of the slope, their tops lying
## nearer level than the ground, so that they are highest and steepest on the
## downhill side, and a fan of stones below
func _stamp_crag(form: Landform) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = form.variation
	# Blocks: middle (along, across), radius as a share of the crag's, height share
	var blocks: Array[Vector4] = [Vector4(rng.randf_range(-0.1, 0.15), rng.randf_range(-0.15, 0.15), rng.randf_range(0.68, 0.9), 1.0)]
	for _k in range(rng.randi_range(0, 2)):
		var angle := rng.randf_range(0.0, TAU)
		blocks.append(Vector4(0.55 * cos(angle), 0.6 * sin(angle), rng.randf_range(0.35, 0.55), rng.randf_range(0.45, 0.85)))
	var snow_kept := 0.95 - 0.6 * form.bare

	var ax := form.along.x
	var az := form.along.y
	var fan_length := form.half_length * 1.5 + 4.0
	var reach := form.half_length + fan_length
	var beside := form.half_width * 1.5 + 2.0
	var span_rows := _rows(form, reach + beside)
	for gz in range(span_rows.x, span_rows.y + 1):
		var wz := corner.y + float(gz) * cell
		var rz := wz - form.center.y
		var span := _row_span(form, rz, reach, beside)
		for gx in range(span.x, span.y + 1):
			var index := gz * columns + gx
			var room := free[index]
			if room <= 0.0:
				continue
			var wx := corner.x + float(gx) * cell
			var rx := wx - form.center.x
			var t := (rx * ax + rz * az) / form.half_length
			if t < -1.4:
				continue
			var u := (rz * ax - rx * az) / form.half_width
			var edge := outline.get_noise_2d(wx, wz)
			var facet := facets.get_noise_2d(wx, wz)
			var h := 0.0
			var body := 0.0
			for block in blocks:
				var dt := (t - block.x) / block.z
				var du := (u - block.y) / block.z
				var r := sqrt(dt * dt + du * du) + 0.38 * edge
				if r >= 1.0:
					continue
				# Steep below, running back into the slope above
				var core := lerpf(0.15, 0.62, clampf(dt * 0.7 + 0.5, 0.0, 1.0))
				var b := minf((1.0 - r) / (1.0 - core), 1.0)
				var top := form.height * block.w * lerpf(0.4, 1.0, clampf(dt * 0.6 + 0.6, 0.0, 1.0))
				if top * b > h:
					h = top * b
					body = b
			if h > 0.0:
				h *= (1.0 + 0.22 * facet) * room
				if h > rock[index]:
					rock[index] = h
				var stands := clampf(h / 1.8, 0.0, 1.0)
				# The top keeps snow on its uphill part, the lip and the faces are blown clear
				var bare := stands * (0.95 - 0.15 * body) + 0.3 * facet + 0.5 * edge
				bare -= snow_kept * smoothstep(0.7, 1.0, body) * clampf(0.75 - 0.9 * t, 0.0, 1.0)
				bare = clampf(bare * (0.75 + 0.25 * form.bare), WINDSWEPT, 1.0) * room
				if bare > bareness[index]:
					bareness[index] = bare
			if h < 1.0 and t > 0.1:
				var out := (t * form.half_length - 0.55 * form.half_length) / fan_length
				var fan := 1.15 - out - 0.75 * maxf(absf(u) - 0.55 - 0.35 * out, 0.0)
				var stones := clampf((fan + 0.2 * facet + 0.8 * edge) * room, 0.0, 1.0)
				if stones > rubble[index]:
					rubble[index] = stones
				# The stones lie a little proud of the slope
				soft[index] += 0.09 * form.height * clampf(fan, 0.0, 1.0) * room


## A gully: a trough down the fall line, deepest part-way down
func _stamp_gully(form: Landform) -> void:
	var ax := form.along.x
	var az := form.along.y
	var wander := float(form.variation % 9973)
	var beside := form.half_width * 1.7
	var span_rows := _rows(form, form.half_length + beside)
	for gz in range(span_rows.x, span_rows.y + 1):
		var wz := corner.y + float(gz) * cell
		var rz := wz - form.center.y
		var span := _row_span(form, rz, form.half_length, beside)
		for gx in range(span.x, span.y + 1):
			var index := gz * columns + gx
			var room := free[index]
			if room <= 0.0:
				continue
			var wx := corner.x + float(gx) * cell
			var rx := wx - form.center.x
			var t := (rx * ax + rz * az) / form.half_length
			var u := rz * ax - rx * az
			u -= outline.get_noise_2d(wander + t * form.half_length * 0.5, 900.0) * form.half_width * 0.9
			var r := absf(u) / form.half_width + 0.3 * outline.get_noise_2d(wx, wz)
			if r >= 1.0:
				continue
			var depth := (1.0 - smoothstep(0.05, 1.0, r)) * smoothstep(0.0, 0.35, 1.0 - absf(t))
			soft[index] += form.height * depth * room


## A knoll: a roll of old snow, long with the wind, its lee side the steeper
func _stamp_knoll(form: Landform) -> void:
	var ax := form.along.x
	var az := form.along.y
	var span_rows := _rows(form, (form.half_length + form.half_width) * 1.2)
	for gz in range(span_rows.x, span_rows.y + 1):
		var wz := corner.y + float(gz) * cell
		var rz := wz - form.center.y
		var span := _row_span(form, rz, form.half_length * 1.2, form.half_width * 1.2)
		for gx in range(span.x, span.y + 1):
			var index := gz * columns + gx
			var room := free[index]
			if room <= 0.0:
				continue
			var wx := corner.x + float(gx) * cell
			var rx := wx - form.center.x
			var t := (rx * ax + rz * az) / form.half_length
			var u := (rz * ax - rx * az) / form.half_width
			# The highest point lies towards the lee
			t = (t - 0.3) / (0.7 if t > 0.3 else 1.3)
			var edge := outline.get_noise_2d(wx, wz)
			var r2 := t * t + u * u + 0.55 * edge
			if r2 >= 1.0:
				continue
			var body := 1.0 - maxf(r2, 0.0)
			body *= body
			soft[index] += form.height * body * room
			var bare := WINDSWEPT * room
			if form.bare > 0.0:
				# Scoured on the side the wind comes from
				bare = clampf((form.bare * (body - 0.25 * t) + 0.6 * facets.get_noise_2d(wx, wz)) * room, bare, 0.7)
			if bare > bareness[index]:
				bareness[index] = bare


## Steep ground is rock, and rock is not smooth: buttresses and hollows on the
## cliffs and on every other face too steep to hold snow
func faces_step() -> float:
	var to := mini(maxi(_at, 1) + 14, rows - 1)
	var over := 1.0 / (2.0 * cell)
	var least := FACE_GRADE_SQUARED / (over * over)
	for z in range(maxi(_at, 1), to):
		var row := z * columns
		var wz := corner.y + float(z) * cell
		for index in range(row + 1, row + columns - 1):
			var gx := heights[index + 1] - heights[index - 1]
			var gz := heights[index + columns] - heights[index - columns]
			var steep := gx * gx + gz * gz
			if steep < least:
				continue
			var room := free[index]
			if room <= 0.0:
				continue
			var wx := corner.x + float(index - row) * cell
			var rough := 3.4 * outline.get_noise_2d(wx * 1.3, wz * 1.3) + 1.5 * facets.get_noise_2d(wx, wz)
			soft[index] += rough * room * smoothstep(FACE_GRADE_SQUARED, 1.9, steep * over * over)
	_at = to
	if _at < rows - 1:
		return float(_at) / float(rows)
	_at = 0
	return 1.0


# =============================================================================
# RAISING THEM
# =============================================================================

## Put what was stamped onto the heights. Near the line the rock is then brought
## down wherever it stands more than a step above the sample beside it, never
## below the face it stands on; and single samples that stick out of the ground
## everywhere are brought in line with those around them.
func raise_step() -> float:
	match _stage:
		0:
			if _at == 0:
				_before = heights.duplicate()
				_shaped.clear()
				_near.clear()
				_bed.clear()
				_low.clear()
			_add_rows()
		1:
			if _going_over(_near, 4):
				_lower_steep_sides()
		2:
			if _going_over(_low, 4):
				_lower_steps()
		3:
			if _going_over(_shaped, 1):
				_trim_teeth()
	if _stage < 4:
		return 0.25 * float(_stage)
	_stage = 0
	_before.clear()
	return 1.0


## Is there more of a list to go over in this stage? Once is from its first to its
## last, then back, so many times
func _going_over(list: PackedInt32Array, sweeps: int) -> bool:
	if _at >= list.size():
		_at = 0
		_sweep += 1
	if _sweep < sweeps and not list.is_empty():
		return true
	_sweep = 0
	_at = 0
	_stage += 1
	return false


func _add_rows() -> void:
	# The summit stays the highest point and the foot of the mountain the
	# lowest: the snow line and the treeline are measured between them
	var top := ground.top - 1.0
	var bottom := ground.lowest
	var to := mini(_at + 3 * BLOCK, rock.size())
	for index in range(_at, to):
		var up := rock[index]
		var over := soft[index]
		if up == 0.0 and over == 0.0:
			continue
		var before := heights[index]
		heights[index] = clampf(before + up + over, minf(before, bottom), maxf(before, top))
		var x := index % columns
		if x == 0 or x == columns - 1 or index < columns or index >= columns * (rows - 1):
			continue
		_shaped.append(index)
		var away := route[index]
		if away < LOW_REACH:
			_low.append(index)
		if up > 0.0 and away < GENTLE_DISTANCE:
			_near.append(index)
			_bed.append(before)
	_at = to
	if _at >= rock.size():
		_at = 0
		_stage = 1


func _lower_steep_sides() -> void:
	var to := mini(_at + BLOCK, _near.size())
	for k in range(_at, to):
		var from := k if _sweep % 2 == 0 else _near.size() - 1 - k
		var i := _near[from]
		var most := minf(minf(heights[i - 1], heights[i + 1]), minf(heights[i - columns], heights[i + columns])) + MAX_STEP
		if heights[i] > most:
			heights[i] = minf(heights[i], maxf(most, _bed[from]))
	_at = to


## Whatever stands or is cut close to the line comes down in steps that one can
## take without hands: nowhere there does the change from one sample to the next,
## across the corner too, exceed LOW_STEP. Going over them there and back carries
## the limit on from one to the next.
func _lower_steps() -> void:
	var around: Array[int] = [-1, 1, -columns, columns, -columns - 1, -columns + 1, columns - 1, columns + 1]
	var to := mini(_at + BLOCK / 3, _low.size())
	for k in range(_at, to):
		var i := _low[k if _sweep % 2 == 0 else _low.size() - 1 - k]
		var change := heights[i] - _before[i]
		if absf(change) < 0.05:
			continue
		var limit := change
		for step in around:
			if minf(route[i], route[i + step]) > LOW_DISTANCE:
				continue
			var beside := heights[i + step] - _before[i + step]
			if change > 0.0:
				limit = minf(limit, maxf(beside + LOW_STEP, 0.0))
			else:
				limit = maxf(limit, minf(beside - LOW_STEP, 0.0))
		if limit != change:
			heights[i] = _before[i] + limit
	_at = to


func _trim_teeth() -> void:
	var to := mini(_at + BLOCK, _shaped.size())
	for k in range(_at, to):
		var i := _shaped[k]
		var height := heights[i]
		var west := heights[i - 1]
		var east := heights[i + 1]
		if height > west + MAX_TOOTH and height > east + MAX_TOOTH:
			var most := maxf(maxf(west, east), maxf(heights[i - columns], heights[i + columns]))
			most = maxf(most, maxf(maxf(heights[i - columns - 1], heights[i - columns + 1]), maxf(heights[i + columns - 1], heights[i + columns + 1])))
			heights[i] = minf(height, most + MAX_TOOTH)
		elif height < west - MAX_HOLE and height < east - MAX_HOLE:
			var least := minf(minf(west, east), minf(heights[i - columns], heights[i + columns]))
			least = minf(least, minf(minf(heights[i - columns - 1], heights[i - columns + 1]), minf(heights[i + columns - 1], heights[i + columns + 1])))
			heights[i] = maxf(height, least - MAX_HOLE)
	_at = to
