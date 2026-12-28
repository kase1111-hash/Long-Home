class_name MountainOutcrops
extends MountainRockwork
## Breaks up the snow close to the line, where the climber sees most of it, and
## more thinly everywhere else: outcrops (low rock, Landforms like the others),
## patches the wind has blown clear, which change what the ground is made of but
## not its height, and drifts lying across the prevailing wind.
##
## Each stretch gets as much as it lacks: one with a rib beside it gets little, a
## bare one gets the most. The floors of bowls and couloirs stay open. The ice that
## gathers in the hollows there is broken up into sheets. The first few metres
## either side of the line keep their snow, and their height for a little further.

## No height changes nearer to the line than this, and over the second an outcrop
## rises to its full height (metres)
const ROUTE_CLEAR := 8.2
const ROUTE_FADE := 2.0
## Out to here an outcrop is a stair one can walk over: no sample stands more
## than the low step over the one beside it, further off the other (metres)
const LOW_DISTANCE := 14.2
const LOW_STEP := 1.04
const STEP := 2.2
## Lower than this it is counted as a clear patch (metres), and on ground
## steeper than this (the grade: 38 deg) there is rock enough without it
const LEAST_HEIGHT := 0.7
const MAX_GRADE := 0.78
## How many of the outcrops beside the line stand right next to it
const CLOSE := 0.7
## Kept open either side of the direct way down a fork (metres)
const DIRECT_CLEAR := 7.0
## No bare ground nearer to the line than this (metres), nor to the middle of base
## camp, where the tents stand
const PATCH_ROUTE_CLEAR := 4.75
const PATCH_CAMP_CLEAR := 10.0
## Snow that is left between a clear patch and the next rock (metres)
const PATCH_GAP := 2.5
## Lying so far below what is round it, at the foot of a wall, a place is blown
## full and not clear (metres)
const PATCH_HOLLOW := -1.0
## On ground steeper than this (the grade: 38 deg) loose stones do not stay: a
## patch there is bedrock
const PATCH_STONES_GRADE := 0.78
## Ice beside the line: it is looked at from the first to the second distance from
## it (metres), and left where the noise that breaks it up is above this
const ICE_FROM := 2.5
const ICE_REACH := 18.0
const ICE_LEFT_ABOVE := 0.12
## What the ground beside a stretch of the line is brought to where less of it is
## clear of snow: from x to y metres off the line, a share drawn between z and w.
## Little is asked for further off, where the larger landforms stand. A stretch
## is NEAR_WINDOW metres long
const NEAR_BANDS: Array[Vector4] = [
	Vector4(PATCH_ROUTE_CLEAR, 9.0, 0.15, 0.45),
	Vector4(9.0, 16.0, 0.1, 0.3),
	Vector4(16.0, 32.0, 0.03, 0.12),
	Vector4(32.0, 52.0, 0.01, 0.07),
]
const NEAR_WINDOW := 14.0
## Separate pieces of rock round every point of the line, 7 to 27 m away
const NEAR_PIECES := 6
## No side of the line has less of its ground clear of snow than this share of it,
## looked at from x to y metres off the line
const SIDE_LEAST := 0.16
const SIDE_BAND := Vector4(PATCH_ROUTE_CLEAR, 26.0, 0.0, 0.0)
## Places tried for outcrops and patches further off, for every hectare: near the
## way down, and the share of that far out on the flanks
const FACE_TRIES := 10.0
const FAR_SHARE := 0.33
const NEAR := 80.0
const FAR := 170.0
## Drifts: the lee side's width, the reach of the longest and the distance over
## which they rise beside the line (metres), how many different ones there are,
## and how many trains of them lie on every piece of the way down: beside the
## line, and anywhere
const DRIFT_LEE := 2.0
const DRIFT_REACH := 12.0
const DRIFT_ROUTE_FADE := 1.5
const DRIFT_MOULDS := 9
const DRIFTS_BESIDE := 28
const DRIFTS_ANYWHERE := 10
## A drift's lee side adds a quarter of its height to the grade of the slope it
## lies on. Together they stay below this (the grade: 43 deg), where snow still
## holds, so on steep ground drifts are lower; none is lower than the second (metres)
const DRIFT_MAX_GRADE := 0.93
const DRIFT_LEAST_HEIGHT := 0.3
## Nothing lies nearer to a lip than this, nor on the ground one comes down on
## behind it (metres)
const LIP_CLEAR := 16.0
const LANDING := 40.0

## The landforms that the outcrops join
var forms: Array[Landform]
## Below this the ground is rock and scree anyway (metres)
var snow_line: float = 0.0
## The way the wind blows (v, s)
var wind: Vector2 = Vector2.RIGHT

## The middles of the outcrops and clear patches made so far
var _pieces: Array[Vector2] = []
## How many outcrops of each shape there are
var _shapes_made := PackedInt32Array()
## The drifts that are laid down many times over: samples from the middle, heights,
## and half the length of the crest
var _moulds: Array[PackedInt32Array] = []
var _profiles: Array[PackedFloat32Array] = []
var _halves := PackedFloat32Array()


func setup(landforms: Array[Landform], lowest_snow: float, wind_direction: Vector2) -> void:
	forms = landforms
	snow_line = lowest_snow
	wind = wind_direction
	_pieces.clear()
	_shapes_made.resize(ProceduralMountainGenerator.OutcropShape.size())
	_shapes_made.fill(0)
	_cast_moulds()


## How much a stretch is broken up: open floors stay open
func _dress(s: float) -> float:
	match plan.part_at(s).kind:
		ProceduralMountainGenerator.StretchKind.BOWL:
			return 0.0
		ProceduralMountainGenerator.StretchKind.COULOIR:
			return 0.25
		ProceduralMountainGenerator.StretchKind.SHELF:
			return 0.6
	return 1.0


# =============================================================================
# OUTCROPS AND CLEAR PATCHES
# =============================================================================

## A piece of the way down with the outcrops and patches beside it
func dress_step() -> float:
	var count := pieces() + 2
	if _at == 0:
		_dress_plateaus()
		_dress_face(-PIECE)
	elif _at <= pieces():
		var from := float(_at - 1) * PIECE
		for side: float in [-1.0, 1.0]:
			var s := maxf(from + _rng.randf_range(0.0, 9.0), 20.0)
			while s < minf(from + PIECE, plan.length - 26.0):
				if _rng.randf() < _dress(s):
					_outcrop_beside_line(s, side)
				s += _rng.randf_range(6.0, 18.0)
			s = maxf(from + _rng.randf_range(0.0, 6.0), 3.0)
			while s < minf(from + PIECE, plan.length - 6.0):
				if _rng.randf() < _dress(s):
					_dress_stretch(s, side)
				s += _rng.randf_range(6.5, 12.5)
		_dress_face(from)
	else:
		_dress_face(plan.length)
	_at += 1
	if _at < count:
		return float(_at) / float(count)
	_at = 0
	return 1.0


## From every point of the line a few separate pieces of rock are to be seen close
## by, on a shelf as well as elsewhere, and some on either side. Counts the
## outcrops and patches made so far, which never touch each other, and clears
## another patch wherever there are too few. Those below the snow line do not
## count: the ground round them is rock as well.
func gaps_step() -> float:
	var s := float(_at) * 6.0
	var to := minf(s + 60.0, plan.length)
	var separate: Array[Vector2] = []
	for piece in _pieces:
		if piece.y > s - 60.0 and piece.y < to + 60.0 and ground.sample(heights, piece) > snow_line:
			separate.append(piece)
	while s < to:
		if _dress(s) > 0.5:
			_fill_gap(s, separate)
			if _at % 2 == 0:
				_fill_side(s, -1.0, separate)
				_fill_side(s, 1.0, separate)
		_at += 1
		s = float(_at) * 6.0
	if s < plan.length:
		return s / plan.length
	_at = 0
	return 1.0


func _fill_gap(s: float, separate: Array[Vector2]) -> void:
	var here := plan.line_point(s)
	var seen := 0
	for piece in separate:
		var away := piece.distance_squared_to(here)
		if away > 49.0 and away < 729.0:
			seen += 1
	for attempt in range(40):
		if seen >= NEAR_PIECES:
			break
		var side := 1.0 if _rng.randf() < 0.5 else -1.0
		# In a hollow only where nothing else is free, and there as high as may be
		var p := _windiest(s + _rng.randf_range(-10.0, 10.0), side, 7.0, 21.0, 1 if attempt < 24 else 4)
		if attempt < 24 and ground.exposure(p) < 0.1:
			continue
		if ground.sample(heights, p) > snow_line and _clear_patch(p, 0.7) >= 12.0:
			separate.append(p)
			seen += 1


## Patches on one side of the line where hardly any of the ground is clear, where
## it stands out most in the wind
func _fill_side(s: float, side: float, separate: Array[Vector2]) -> void:
	var share := _covered_share(s, side, SIDE_BAND)
	for _attempt in range(10):
		if share >= SIDE_LEAST:
			return
		var p := _windiest(s, side, 7.0, 24.0, 4)
		if ground.sample(heights, p) > snow_line and _clear_patch(p, 0.8) >= 12.0:
			separate.append(p)
			share = _covered_share(s, side, SIDE_BAND)


## An outcrop beside the route, more often close to it than further off. Fewer
## come where rock takes up much of the ground already.
func _outcrop_beside_line(s: float, side: float) -> void:
	var share := _covered_share(s, side, NEAR_BANDS[1])
	if _rng.randf() < smoothstep(0.2, 0.6, share):
		return
	var close := _rng.randf() < CLOSE
	for _try in range(8):
		var form := _new_outcrop(_rng.randf_range(0.8, 1.25) if close else 1.0)
		# Close by, its near side lies level with the snow, as bare slabs
		var off := ROUTE_CLEAR + 0.8 * minf(form.half_width, form.half_length) + _rng.randf_range(0.0, 4.5)
		if not close:
			off = _rng.randf_range(15.0, 32.0)
		if _outcrop_at(form, beside_line(s + _rng.randf_range(-6.0, 6.0), side, off), 2.5):
			return


## Patches on one side of about ten metres of the route. What lies next to the
## line, close to it and further off are looked at by themselves: the nearest
## ground fills most of the view and must not be bare because a crag stands
## behind it
func _dress_stretch(s: float, side: float) -> void:
	for band in NEAR_BANDS:
		var area := NEAR_WINDOW * (band.y - band.x)
		var wanted := (_rng.randf_range(band.z, band.w) - _covered_share(s, side, band)) * area
		for _try in range(4):
			if wanted < 8.0:
				break
			var best := _windiest(s, side, band.x + 1.0, band.y, 6)
			wanted -= _clear_patch(best, _rng.randf_range(0.55, 0.85) if band.x < 15.0 else 0.95)


## Of a few places beside the line the one that stands out most in the wind.
## from, to: how far off the line they may be (metres)
func _windiest(s: float, side: float, from: float, to: float, places: int) -> Vector2:
	var best := Vector2.ZERO
	var most := -INF
	for _k in range(places):
		var p := beside_line(s + _rng.randf_range(-6.0, 6.0), side, _rng.randf_range(from, to))
		var exposure := ground.exposure(p) + _rng.randf_range(0.0, 0.15)
		if exposure > most:
			most = exposure
			best = p
	return best


## The summit and base camp are seen all round: patches on them and round
## them, and rock where their level ground ends
func _dress_plateaus() -> void:
	for middle: Vector2 in [ground.summit, ground.camp]:
		var nearest := 7.5 if middle == ground.summit else 15.0
		var turn := _rng.randf_range(0.0, TAU)
		for k in range(9):
			var angle := turn + (float(k) + _rng.randf_range(-0.3, 0.3)) * TAU / 9.0
			_clear_patch(middle + Vector2.from_angle(angle) * _rng.randf_range(nearest, nearest + 13.0), 0.75)
		for k in range(5):
			var angle := turn + (float(k) + _rng.randf_range(-0.3, 0.3)) * TAU / 5.0
			for _try in range(3):
				var form := _new_outcrop(0.9)
				if _outcrop_at(form, middle + Vector2.from_angle(angle) * _rng.randf_range(26.0, 36.0), 2.5):
					break


## The same further off, thinly: most of it where rock shows already and on
## shoulders and level ground, so that the long steep slopes stay open. from: the
## first of the PIECE metres down the mountain that it is done for
func _dress_face(from: float) -> void:
	var span := float(columns - 1) * cell
	for _k in range(int(FACE_TRIES * PIECE * span / 10000.0)):
		var p := Vector2(corner.x + _rng.randf_range(10.0, span - 10.0), from + _rng.randf() * PIECE)
		var chance := _rng.randf()
		var outcrop := _rng.randf() < 0.4
		if ground.sample(route, p) < 34.0:
			continue
		var rocky := smoothstep(-0.2, 0.5, ground.rocky.get_noise_2d(p.x, p.y))
		var level := 1.0 - smoothstep(0.42, 0.55, ground.grade(p))
		if chance > maxf(0.7 * level, 0.45 * rocky) * lerpf(1.0, FAR_SHARE, smoothstep(NEAR, FAR, far_from_line(p))):
			continue
		if outcrop:
			_outcrop_at(_new_outcrop(1.0), p, 4.0)
		elif ground.exposure(p) > -0.3:
			_clear_patch(p, 1.0)


## What has to stay open: the floor of a bowl or a couloir, and the direct way
## down a fork
func _is_kept_open(p: Vector2, reach: float) -> bool:
	if p.y <= 0.0 or p.y >= plan.length:
		return false
	var part := plan.part_at(p.y)
	if part.kind == ProceduralMountainGenerator.StretchKind.BOWL or part.kind == ProceduralMountainGenerator.StretchKind.COULOIR:
		var i := int(p.y)
		return p.x > plan.middle[i] - plan.half_left[i] - reach and p.x < plan.middle[i] + plan.half_right[i] + reach
	if not part.direct_line.is_empty():
		var f := (p.y - part.from) / part.length()
		return absf(p.x - lerpf(part.direct_line[0].x, part.direct_line[-1].x, f)) < DIRECT_CLEAR + reach
	return false


func _is_by_a_lip(p: Vector2, clear: float) -> bool:
	for part in plan.parts:
		for lip in part.lips:
			if absf(p.x - lip.at.x) < lip.half_width + clear and p.y > lip.at.y - clear - 8.0 and p.y < lip.at.y + LANDING + clear:
				return true
	return false


## How much of the ground beside the route is no snow, in a window that is
## NEAR_WINDOW long and reaches from band.x to band.y metres off the line
func _covered_share(s: float, side: float, band: Vector4) -> float:
	var covered := 0
	var seen := 0
	var rows := ceili((band.y - band.x) / 2.6)
	for step in range(5):
		var at := clampf(s + NEAR_WINDOW * (0.25 * float(step) - 0.5), 0.0, plan.length)
		var foot := plan.line_point(at)
		var across := across_line(at) * side
		for k in range(rows):
			var index := ground.index_at(foot + across * lerpf(band.x, band.y, (float(k) + 0.5) / float(rows)))
			if index < 0:
				continue
			seen += 1
			if is_covered(index) or heights[index] < snow_line or is_steep(index):
				covered += 1
	return float(covered) / float(maxi(seen, 1))


func _new_outcrop(scale: float) -> Landform:
	var form := Landform.new()
	form.kind = ProceduralMountainGenerator.LandformKind.OUTCROP
	# Of two shapes the one that stands here less often, so that all are to be seen
	form.shape = _rng.randi_range(0, ProceduralMountainGenerator.OutcropShape.size() - 1)
	var other := _rng.randi_range(0, ProceduralMountainGenerator.OutcropShape.size() - 1)
	if _shapes_made[other] < _shapes_made[form.shape]:
		form.shape = other
	match form.shape:
		ProceduralMountainGenerator.OutcropShape.SLAB:
			form.half_length = _rng.randf_range(2.8, 5.0)
			form.half_width = _rng.randf_range(3.0, 5.4)
			form.height = _rng.randf_range(1.2, 2.8)
		ProceduralMountainGenerator.OutcropShape.LEDGES:
			form.half_length = _rng.randf_range(4.2, 6.8)
			form.half_width = _rng.randf_range(3.2, 6.0)
			form.height = _rng.randf_range(1.2, 2.4)
		ProceduralMountainGenerator.OutcropShape.BAND:
			form.half_length = _rng.randf_range(2.5, 3.4)
			form.half_width = _rng.randf_range(4.2, 7.0)
			form.height = _rng.randf_range(1.5, 3.2)
		ProceduralMountainGenerator.OutcropShape.TOR:
			form.half_length = _rng.randf_range(3.0, 4.2)
			form.half_width = form.half_length * _rng.randf_range(0.85, 1.2)
			form.height = _rng.randf_range(2.4, 4.0)
		ProceduralMountainGenerator.OutcropShape.SPINE:
			form.half_length = _rng.randf_range(4.2, 7.0)
			form.half_width = _rng.randf_range(2.6, 3.4)
			form.height = _rng.randf_range(1.4, 3.0)
	form.half_length = minf(form.half_length * scale, 7.0)
	form.half_width = minf(form.half_width * scale, 7.0)
	form.bare = _rng.randf_range(0.6, 1.0)
	form.variation = _rng.randi()
	return form


## Build an outcrop at a point if the ground there is free: nothing else
## within gap metres of it, not too steep, clear of the ice, of both plateaus
## and of what has to stay open. Returns whether it was.
func _outcrop_at(form: Landform, p: Vector2, gap: float) -> bool:
	var index := ground.index_at(p)
	var reach := maxf(form.half_length, form.half_width)
	if index < 0 or is_covered(index) or route[index] < ROUTE_CLEAR + minf(form.half_length, form.half_width) * 0.5:
		return false
	if p.distance_to(ground.summit) < SUMMIT_CLEAR + reach or p.distance_to(ground.camp) < CAMP_CLEAR + reach or _is_by_a_lip(p, reach):
		return false
	if _is_kept_open(p, reach):
		return false
	if not is_off_the_ice(p, reach * 1.5) or ground.grade(p) > MAX_GRADE:
		return false
	form.center = p
	form.along = ground.fall_line(p).rotated(float(form.variation % 100) * 0.01 - 0.5)
	var across := form.along.orthogonal()
	var ahead := form.along * (form.half_length + gap)
	var aside := across * (form.half_width + gap)
	for out: Vector2 in [ahead, -ahead, aside, -aside, (ahead + aside) * 0.7, (ahead - aside) * 0.7, (aside - ahead) * 0.7, (ahead + aside) * -0.7]:
		index = ground.index_at(p + out)
		if index < 0 or is_covered(index) or soft[index] < -0.5:
			return false
	_stamp_outcrop(form)
	_shapes_made[form.shape] += 1
	return true


## An outcrop: bedrock breaking through the snow. Seen from above it is buried
## in the slope, on its lower side it breaks off: as one slab, in ledges, as a
## band across the slope, as a pile of blocks or as a low broken spine.
func _stamp_outcrop(form: Landform) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = form.variation
	var ax := form.along.x
	var az := form.along.y
	var bend := rng.randf_range(-1.4, 1.4)
	var lean := rng.randf_range(-0.35, 0.35)
	var ledges := 3.0 if form.half_length > 5.4 else 2.0
	var beat := rng.randf_range(3.6, 5.2)
	var offset := rng.randf_range(0.0, beat)
	var split := Vector2(rng.randf_range(-0.4, 0.4), rng.randf_range(0.3, 0.6) * (1.0 if rng.randf() < 0.5 else -1.0))
	var snow_kept := rng.randf_range(0.2, 0.9) * (1.3 - form.bare)

	# Its shape is worked out on a patch of its own first, with a rim left free
	var reach := maxf(form.half_length, form.half_width) * 1.25 + 3.0
	var side := int(ceil(2.0 * reach / cell)) + 3
	var x0 := int(floor((form.center.x - reach - corner.x) / cell)) - 1
	var z0 := int(floor((form.center.y - reach - corner.y) / cell)) - 1
	if x0 < 1 or z0 < 1 or x0 + side >= columns - 1 or z0 + side >= rows - 1:
		return
	var rise := _zeros(side * side)
	var bare := _zeros(side * side)
	for gz in range(1, side - 1):
		var wz := corner.y + float(z0 + gz) * cell
		var rz := wz - form.center.y
		for gx in range(1, side - 1):
			var wx := corner.x + float(x0 + gx) * cell
			var rx := wx - form.center.x
			var along := rx * ax + rz * az
			var t := along / form.half_length
			var u := (rz * ax - rx * az) / form.half_width
			if absf(t) > 1.7 or absf(u) > 1.7:
				continue
			var index := (z0 + gz) * columns + x0 + gx
			var route := route[index]
			if route < PATCH_ROUTE_CLEAR:
				continue
			var edge := outline.get_noise_2d(wx * 2.3, wz * 2.3)
			var facet := facets.get_noise_2d(wx * 1.3, wz * 1.3)
			# Between a square and a circle, with a ragged outline
			var r := 0.5 * (maxf(absf(t), absf(u)) + sqrt(t * t + u * u)) + 0.34 * edge + 0.12 * facet
			var h := 0.0
			match form.shape:
				ProceduralMountainGenerator.OutcropShape.SLAB:
					h = lerpf(0.3, 1.0, smoothstep(-0.9, 0.5, t + lean * u)) * clampf((1.0 - r) / 0.3, 0.0, 1.0)
				ProceduralMountainGenerator.OutcropShape.LEDGES:
					var stair := (t + 1.0 + 0.25 * bend * u) * 0.5 * ledges
					h = lerpf(0.3, 1.0, stair - floorf(stair)) * clampf((1.0 - r) / 0.3, 0.0, 1.0)
				ProceduralMountainGenerator.OutcropShape.BAND:
					r = maxf(absf(t - bend * 0.4 * (u * u - 0.4)), absf(u)) + 0.3 * edge + 0.1 * facet
					h = lerpf(0.55, 1.0, clampf(0.5 + 0.5 * facet + lean * u, 0.0, 1.0)) * clampf((1.0 - r) / 0.35, 0.0, 1.0)
				ProceduralMountainGenerator.OutcropShape.TOR:
					var other := sqrt((t - split.x) * (t - split.x) + (u - split.y) * (u - split.y)) / 0.62 + 0.3 * edge
					var main := sqrt((t + split.x) * (t + split.x) + (u + split.y * 0.6) * (u + split.y * 0.6)) / 0.8 + 0.3 * edge
					h = maxf(clampf((1.0 - main) / 0.55, 0.0, 1.0), 0.62 * clampf((1.0 - other) / 0.5, 0.0, 1.0))
					r = minf(main, other)
				ProceduralMountainGenerator.OutcropShape.SPINE:
					r = sqrt(t * t * t * t + (u + 0.5 * bend * t * 0.5) * (u + 0.5 * bend * t * 0.5)) + 0.35 * edge
					h = lerpf(0.35, 1.0, fposmod(along + offset, beat) / beat) * clampf((1.0 - r) / 0.5, 0.0, 1.0)
			var at := gz * side + gx
			var stones := 0.0
			if h > 0.0:
				bare[at] = 0.5 + 0.55 * minf(h * 2.0, 1.0) + 0.3 * facet - snow_kept * smoothstep(0.35, -0.7, t)
				rise[at] = form.height * h * (1.0 + 0.25 * facet) * clampf((route - ROUTE_CLEAR) / ROUTE_FADE, 0.0, 1.0)
			else:
				# Stones along its foot, most of them below it
				stones = 0.95 - (0.55 if t > 0.3 else 1.5) * (r - 1.0) * minf(form.half_length, form.half_width) / 1.6 + 0.9 * facet
			if stones > rubble[index]:
				rubble[index] = minf(stones, 1.0)
	form.height = _ease_steps(rise, side, x0, z0)
	for at in range(side * side):
		var clear := bare[at]
		if clear <= 0.0:
			continue
		var index := (z0 + at / side) * columns + x0 + at % side
		if rise[at] > rock[index]:
			rock[index] = rise[at]
		clear = clampf(clear, WINDSWEPT, 1.0)
		if clear > bareness[index]:
			bareness[index] = clear
	# What the edge of the free ground has left flat is a clear patch and no more
	if form.height >= LEAST_HEIGHT:
		forms.append(form)
	_pieces.append(form.center)


## Bring a square of raised ground down until no sample stands more than a step
## over any beside it: a low one close to the route, so that it can be walked
## over there. Two passes, there and back, carry the limit all the way across.
## Returns the highest that is left.
func _ease_steps(rise: PackedFloat32Array, side: int, x0: int, z0: int) -> float:
	var highest := 0.0
	for at in range(side + 1, side * (side - 1) - 1):
		if rise[at] > 0.0:
			_ease_step(rise, at, [-1, -side - 1, -side, -side + 1], side, x0, z0)
	for at in range(side * (side - 1) - 2, side, -1):
		if rise[at] > 0.0:
			_ease_step(rise, at, [1, side - 1, side, side + 1], side, x0, z0)
			highest = maxf(highest, rise[at])
	return highest


func _ease_step(rise: PackedFloat32Array, at: int, steps: Array[int], side: int, x0: int, z0: int) -> void:
	var here := route[(z0 + at / side) * columns + x0 + at % side]
	for step in steps:
		var other := at + step
		var most := rise[other] + LOW_STEP
		if rise[at] <= most:
			continue
		if minf(here, route[(z0 + other / side) * columns + x0 + other % side]) > LOW_DISTANCE:
			most += STEP - LOW_STEP
		rise[at] = minf(rise[at], most)


## A patch the wind has blown clear: bedrock or frost-shattered stones, long
## down the slope, with snow left in it and stones round its edge. The ground
## keeps its height. Returns the square metres it took, 0 where something
## shows already.
func _clear_patch(p: Vector2, scale: float) -> float:
	var half_length := _rng.randf_range(2.4, 7.0) * scale
	var half_width := minf(_rng.randf_range(1.6, 4.2) * scale, half_length)
	var stony := _rng.randf()
	var turn := _rng.randf_range(-0.6, 0.6)
	var middle := ground.index_at(p)
	if middle < 0 or is_covered(middle) or route[middle] < PATCH_ROUTE_CLEAR:
		return 0.0
	if p.distance_to(ground.camp) < PATCH_CAMP_CLEAR + half_width or not is_off_the_ice(p, 0.0) or _is_by_a_lip(p, half_length * 1.45):
		return 0.0
	if ground.exposure(p) < PATCH_HOLLOW:
		return 0.0
	var along := ground.fall_line(p).rotated(turn)
	for reach_down: float in [-0.7, 0.0, 0.7]:
		if ground.grade(p + along * half_length * reach_down) > PATCH_STONES_GRADE:
			stony = 0.0
	# Snow all round it keeps it a piece of its own
	var ahead := along * (half_length + PATCH_GAP)
	var aside := along.orthogonal() * (half_width + PATCH_GAP)
	for out: Vector2 in [ahead, -ahead, aside, -aside, (ahead + aside) * 0.7, (ahead - aside) * 0.7, (aside - ahead) * 0.7, (ahead + aside) * -0.7]:
		var index := ground.index_at(p + out)
		if index < 0 or is_covered(index):
			return 0.0

	var reach := half_length * 1.45
	var x0 := maxi(1, int(ceil((p.x - reach - corner.x) / cell)))
	var x1 := mini(columns - 2, int(floor((p.x + reach - corner.x) / cell)))
	var z0 := maxi(1, int(ceil((p.y - reach - corner.y) / cell)))
	var z1 := mini(rows - 2, int(floor((p.y + reach - corner.y) / cell)))
	var taken := 0
	for gz in range(z0, z1 + 1):
		var wz := corner.y + float(gz) * cell
		var rz := wz - p.y
		for gx in range(x0, x1 + 1):
			var rx := corner.x + float(gx) * cell - p.x
			var t := (rx * along.x + rz * along.y) / half_length
			var u := (rz * along.x - rx * along.y) / half_width
			var r := sqrt(t * t + u * u)
			if r > 1.5:
				continue
			var index := gz * columns + gx
			var route := route[index]
			if route < PATCH_ROUTE_CLEAR:
				continue
			var edge := outline.get_noise_2d((rx + p.x) * 2.3, wz * 2.3)
			var facet := facets.get_noise_2d((rx + p.x) * 1.3, wz * 1.3)
			var inside := 1.0 - r + 0.55 * edge + 0.35 * facet - 0.08 * maxf(PATCH_ROUTE_CLEAR + 2.5 - route, 0.0)
			if inside <= 0.0:
				continue
			# Bedrock in the middle of the one, stones all over the other
			var clear := clampf(0.42 + 1.1 * inside + 0.35 * facet - 0.75 * stony, WINDSWEPT, 1.0)
			var stones := clampf(0.4 + 1.2 * inside - 0.4 * facet, 0.0, 1.0)
			if clear > bareness[index]:
				bareness[index] = clear
			if stones > rubble[index]:
				rubble[index] = stones
			if clear >= 0.5 or stones >= 0.5:
				taken += 1
	if taken >= 3:
		_pieces.append(p)
	return float(taken) * cell * cell


# =============================================================================
# DRIFTS
# =============================================================================

## Drifts and wind lips: low waves in the snow, their crests across the wind,
## rising gently on the side it comes from and dropping off in its lee. All of
## them lie the same way, so a few are worked out once and laid down many times.
func _cast_moulds() -> void:
	_moulds.clear()
	_profiles.clear()
	_halves.clear()
	var crest := wind.orthogonal()
	var span := int(ceil(DRIFT_REACH / cell))
	for k in range(DRIFT_MOULDS):
		var half := lerpf(4.0, 10.0, float(k) / float(DRIFT_MOULDS - 1))
		var rise := _rng.randf_range(5.0, 7.0)
		var bow := _rng.randf_range(-1.8, 3.0)
		var swing := _rng.randf_range(-0.9, 0.9)
		var places := PackedInt32Array()
		var profile := PackedFloat32Array()
		for dz in range(-span, span + 1):
			for dx in range(-span, span + 1):
				var out := Vector2(dx, dz) * cell
				var b := out.dot(crest) / half
				if absf(b) > 1.2:
					continue
				var a := out.dot(wind) - bow * b * b - swing * sin(3.0 * b)
				if a < -rise - 1.0 or a > DRIFT_LEE + 2.0:
					continue
				var h := pow(maxf(1.0 + a / rise, 0.0), 1.4) if a < 0.0 else maxf(1.0 - a / DRIFT_LEE, 0.0)
				places.append(dz * columns + dx)
				profile.append(h * clampf(2.2 * (1.0 - b * b), 0.0, 1.0))
		_moulds.append(places)
		_profiles.append(profile)
		_halves.append(half)


## They come in trains, one behind the other, most of them where the line passes
func drifts_step() -> float:
	var crest := wind.orthogonal()
	var from := float(_at) * PIECE
	for k in range(DRIFTS_BESIDE + DRIFTS_ANYWHERE):
		var p := Vector2(corner.x + _rng.randf() * float(columns - 1) * cell, from + _rng.randf() * PIECE)
		if k < DRIFTS_BESIDE:
			var side := 1.0 if _rng.randf() < 0.5 else -1.0
			p = beside_line(clampf(p.y, 4.0, plan.length - 6.0), side, 9.0 + 45.0 * pow(_rng.randf(), 1.6))
		for _wave in range(_rng.randi_range(2, 4)):
			var mould := _rng.randi_range(0, DRIFT_MOULDS - 1)
			var height := _rng.randf_range(0.5, 0.9)
			_lay_drift(p, crest * _halves[mould], _moulds[mould], _profiles[mould], height)
			p += wind * _rng.randf_range(7.5, 12.0) + crest * _rng.randf_range(-5.0, 5.0)
	_at += 1
	if _at < pieces():
		return float(_at) / float(pieces())
	_at = 0
	return 1.0


## One drift with its middle at p. end is the way from there to the end of its crest.
func _lay_drift(p: Vector2, end: Vector2, places: PackedInt32Array, profile: PackedFloat32Array, height: float) -> void:
	var middle := ground.index_at(p)
	# On open snow, and not on the crest of another
	if middle < 0 or is_covered(middle) or soft[middle] > DRIFT_LEAST_HEIGHT:
		return
	var crest := end.normalized()
	if not is_off_the_ice(p, 7.0) or not is_off_the_ice(p + crest * 9.0, 2.0) or not is_off_the_ice(p - crest * 9.0, 2.0):
		return
	var by_the_ice := not is_off_the_ice(p, DRIFT_REACH + 4.0)
	var moraines := ice.part != null
	var inset := DRIFT_REACH + cell
	var from := p - corner
	if from.x < inset or from.y < inset or from.x > float(columns - 1) * cell - inset or from.y > float(rows - 1) * cell - inset:
		return
	if p.distance_to(ground.summit) < SUMMIT_CLEAR + DRIFT_REACH or p.distance_to(ground.camp) < CAMP_CLEAR + DRIFT_REACH or _is_by_a_lip(p, LIP_CLEAR):
		return
	var grade := maxf(ground.grade(p), maxf(ground.grade(p + end * 0.7), ground.grade(p - end * 0.7)))
	height = minf(height, (DRIFT_MAX_GRADE - grade) * 4.0)
	if height < DRIFT_LEAST_HEIGHT:
		return
	for k in range(places.size()):
		var index := middle + places[k]
		var route := route[index]
		if route < ROUTE_CLEAR or rock[index] > 0.0 or bareness[index] > 0.4 or rubble[index] > 0.4:
			continue
		if soft[index] < 0.0 or (moraines and ice.field.moraine[index] > 0.2):
			continue
		var h := profile[k] * height * clampf((route - ROUTE_CLEAR) / DRIFT_ROUTE_FADE, 0.0, 1.0)
		if by_the_ice and not is_off_the_ice(corner + Vector2(index % columns, index / columns) * cell, 0.0):
			continue
		if h > soft[index]:
			soft[index] = h
		# No water gathers in the hollows between them, so no ice does
		if bareness[index] < WINDSWEPT:
			bareness[index] = WINDSWEPT


## Water gathers where the line's bench meets the slope beside it, and would
## freeze into a ribbon that runs along it for hundreds of metres. The wind keeps
## most of that ground dry, so it is snow, or rock where it is steep, and what is
## left of the ice lies in separate sheets.
func dry_step() -> float:
	var to := mini(maxi(_at, 1) + 60, rows - 1)
	for z in range(maxi(_at, 1), to):
		var s := corner.y + float(z) * cell
		var i := clampi(int(s), 0, plan.line_v.size() - 1)
		var lo := INF
		var hi := -INF
		for k in range(maxi(i - 18, 0), mini(i + 18, plan.line_v.size() - 1) + 1, 3):
			lo = minf(lo, plan.line_v[k])
			hi = maxf(hi, plan.line_v[k])
		var x0 := maxi(int((lo - ICE_REACH - corner.x) / cell), 1)
		var x1 := mini(int((hi + ICE_REACH - corner.x) / cell) + 1, columns - 2)
		for x in range(x0, x1 + 1):
			var index := z * columns + x
			var away := route[index]
			if away > ICE_REACH or away < ICE_FROM or bareness[index] > 0.0:
				continue
			if outline.get_noise_2d(corner.x + float(x) * cell + 900.0, s) < ICE_LEFT_ABOVE:
				bareness[index] = WINDSWEPT
	_at = to
	if _at < rows - 1:
		return float(_at) / float(rows)
	_at = 0
	return 1.0
