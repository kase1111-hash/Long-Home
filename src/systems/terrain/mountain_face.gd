class_name MountainFace
extends RefCounted
## Lays the bare face of a mountain from its plan: the ridge behind the summit,
## open slopes with their sides, spurs and gullies, couloirs, cliff bands, and
## last the bench of the line that is sure to go.
##
## The shape of it all is worked out every 4 m only and enlarged; what is
## sharper than that (the cliffs, the line) is then cut into the 2 m samples
## where it lies. Every function that ends in _step does a bounded piece of its
## work and says how much of it is done (1: that was the last piece).

## The coarse grid: metres between its samples, and those it has beyond the ground
const COARSE := 4.0
const ROOM := 1
## Coarse rows that a strip is enlarged at once with, and those it needs besides
const STRIP := 32
const OVERLAP := 3
## Steepness behind the summit and beyond base camp (rise over run)
const BACK_GRADE := 0.62
const RUNOUT_GRADE := 0.14
## A brink's cliff is worked out so far above and below it (metres)
const CLIFF_ABOVE := 12.0
const CLIFF_BELOW := 30.0
## Share of a cliff's height that lies at its foot as a cone of snow
const APRON := 0.22
## The distance to the line is exact up to here, and near enough beyond it (metres)
const LINE_NEAR := 22.0
## No rock shows through the snow nearer to the line than this (metres)
const SNOW_CLEAR := 4.75
## Steepest that the direct way down a fork is made (rise over run: 40 degrees),
## how far it is level to either side, and how far on that runs out (metres)
const DIRECT_CAP := 0.84
const DIRECT_CORE := 3.0
const DIRECT_BLEND := 5.0
## A lip is built up over so many metres of the slope above its edge
const LIP_LENGTH := 14.0
## The grid that is measured on beyond that: its samples stand for so many each
## way, and it reaches a little further than anybody asks
const FAR_TIMES := 4
const FAR_REACH := ProceduralMountainGenerator.LINE_DISTANCE_MAX + 8.0
## Points of the line (one a metre) that are taken for one straight piece. In a
## bend this makes the distance to it up to 0.15 m wrong: what is kept clear is
## kept clear by so much more
const STRIDE := 5

var ground: MountainGround
var plan: MountainPlan

var _seed: int = 0
var _columns: int = 0
var _rows: int = 0
var _coarse: PackedFloat32Array = PackedFloat32Array()
## Noise on small grids of their own, enlarged to the coarse one
var _broad: PackedFloat32Array
var _warp: PackedFloat32Array
var _patchy: PackedFloat32Array
var _spurs: FastNoiseLite
var _fine: FastNoiseLite
## Per metre of s: the middle of the whole face, how far the spurs have turned
## towards it, and the ridges that close it in on either side (metres from the
## middle of the open ground, height)
var _spine: PackedFloat32Array
var _turned: PackedFloat32Array
var _crest_at: Array[PackedFloat32Array] = []
var _crest_height: Array[PackedFloat32Array] = []
## How far the summit ridge lies before or behind the summit, per coarse column
var _ridge_line: PackedFloat32Array

## Distance to the line on the wide grid and close to it, and the height the
## line has at its point nearest to a sample
var _far: PackedFloat32Array
var _far_columns: int = 0
var _far_rows: int = 0
var _near: PackedFloat32Array
var _wanted: PackedFloat32Array
## The columns of every row that lie near the line
var _first_column: PackedInt32Array = PackedInt32Array()
var _last_column: PackedInt32Array = PackedInt32Array()

var _at: int = 0
var _strips: Array[PackedFloat32Array] = []


func setup(sheet: MountainGround, seed_value: int) -> void:
	ground = sheet
	plan = sheet.plan
	_seed = seed_value
	_columns = (ground.width + 1) / 2 + 2 * ROOM + 1
	_rows = (ground.depth + 1) / 2 + 2 * ROOM + 1
	_spurs = MountainGround.noise(seed_value + 101, 1.0, 2)
	_spurs.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_spurs.fractal_gain = 0.42
	_fine = MountainGround.noise(seed_value + 202, 16.0, 0)
	_at = 0


# =============================================================================
# THE COARSE SHAPE
# =============================================================================

## The edges of the cliffs, one after the other, then the ridges to either side
func brinks_step() -> float:
	if _at < plan.barriers.size():
		plan.lay_brink(plan.barriers[_at], ground.width, ground.cell)
		_at += 1
		return float(_at) / float(plan.barriers.size() + 1)
	_lay_ridges()
	_at = 0
	return 1.0


func _lay_ridges() -> void:
	var n := plan.line_v.size()
	var slow := MountainGround.noise(_seed + 303, 1.0, 0)
	_turned = MountainGround.filled(n, 0.0)
	_spine = MountainPlan.blur(MountainPlan.blur(plan.middle, 110), 110)
	_crest_at.clear()
	_crest_height.clear()
	for side in range(2):
		var at := MountainGround.filled(n, 0.0)
		var height := MountainGround.filled(n, 0.0)
		for i in range(n):
			var s := float(i)
			at[i] = 232.0 + 62.0 * slow.get_noise_2d(s / 330.0, 7.0 + 50.0 * side)
			height[i] = maxf(30.0 + 40.0 * slow.get_noise_2d(s / 210.0, 31.0 + 50.0 * side), 4.0)
			height[i] *= smoothstep(40.0, 330.0, s) * lerpf(1.0, 0.45, smoothstep(plan.length - 320.0, plan.length, s))
		_crest_at.append(at)
		_crest_height.append(height)
	var turned := 0.0
	for i in range(n):
		_turned[i] = turned
		turned += clampf(0.25 + 0.4 * (plan.side_left[i] + plan.side_right[i]), -0.4, 0.55)
	_ridge_line = MountainGround.filled(_columns, 0.0)
	for x in range(_columns):
		var v := _coarse_v(x)
		var out := absf(v - ground.summit.x)
		_ridge_line[x] = minf(out / 60.0, 1.0) * (30.0 * slow.get_noise_2d(v / 130.0, 90.0) - 0.12 * minf(out, 200.0) * slow.get_noise_2d(3.0, 5.0))


func _coarse_v(x: int) -> float:
	return ground.corner.x + (2.0 * float(x - ROOM) + 0.5) * ground.cell


func _coarse_s(z: int) -> float:
	return ground.corner.y + (2.0 * float(z - ROOM) + 0.5) * ground.cell


## The slow noise of the face: how it wanders (every 16 m), its broad swells
## and the patchiness of its open snow (every 8 m)
func noise_step() -> float:
	match _at:
		0:
			_warp = _spread(MountainGround.noise(_seed + 11, 260.0, 0), 4)
		1:
			_broad = _spread(MountainGround.noise(_seed, 170.0, 3), 2)
		2:
			_patchy = _spread(MountainGround.noise(_seed + 77, 58.0, 2), 2)
	_at += 1
	if _at < 3:
		return float(_at) / 3.0
	_coarse.resize(_columns * _rows)
	_at = 0
	return 1.0


## Noise on every so many coarse samples, enlarged to all of them
func _spread(noise: FastNoiseLite, times: int) -> PackedFloat32Array:
	var columns := _columns / times + 2
	var rows := _rows / times + 2
	var small := PackedFloat32Array()
	small.resize(columns * rows)
	var step := COARSE * float(times)
	var i := 0
	for z in range(rows):
		var y := float(z) * step
		for x in range(columns):
			small[i] = noise.get_noise_2d(float(x) * step, y)
			i += 1
	var image := MountainGround.enlarge(small, columns, times)
	return image.get_region(Rect2i(0, 0, _columns, _rows)).get_data().to_float32_array()


## Some rows of the coarse shape
func coarse_step() -> float:
	var to := mini(_at + 6, _rows)
	while _at < to:
		_coarse_row(_at)
		_at += 1
	if _at < _rows:
		return float(_at) / float(_rows)
	_at = 0
	return 1.0


func _coarse_row(z: int) -> void:
	var out := _coarse
	var warp := _warp
	var broad := _broad
	var patchy := _patchy
	var fall := plan.face_drop
	var last := fall.size() - 1
	var end := float(last)
	var s := _coarse_s(z)
	var at := clampi(int(s), 0, last)
	var middle := plan.middle[at]
	var half_left := plan.half_left[at]
	var half_right := plan.half_right[at]
	var ragged := plan.ragged[at]
	var rolling := plan.rolling[at]
	var turned := _turned[at]
	# The ridge goes on behind the summit, askew and in bends
	var askew := 0.55 * s + 11.0 * sin(s / 16.0) if s < 0.0 else 0.0
	var spine := _spine[at] + askew
	var side := plan.side_right
	var wall := plan.wall_right
	var crest_left := _crest_at[0][at]
	var crest_right := _crest_at[1][at]
	var high_left := _crest_height[0][at]
	var high_right := _crest_height[1][at]
	# Near the summit the ground falls away to all sides
	var peak := 1.0 - smoothstep(0.0, 330.0, s)
	var ridge := 1.0 - smoothstep(40.0, 230.0, s)
	var tame := 1.0 - 0.5 * smoothstep(plan.length - 160.0, plan.length + 20.0, s)
	var near: Array[MountainPlan.Barrier] = []
	var fallen := 0.0
	for barrier in plan.barriers:
		if s >= barrier.last:
			fallen += barrier.height
		elif s > barrier.first:
			near.append(barrier)
	var first := z * _columns
	var v := _coarse_v(0)
	var top := ground.top - fallen
	for x in range(_columns):
		var i := first + x
		var u := v - middle
		var away := absf(u)
		var o := away - half_right
		var crest := crest_right
		var high := high_right
		side = plan.side_right
		wall = plan.wall_right
		if u < 0.0:
			side = plan.side_left
			wall = plan.wall_left
			o = away - half_left
			crest = crest_left
			high = high_left
		if s < 0.0:
			# Round the summit, not along a line behind it
			o = sqrt(u * u + s * s) - MountainPlan.PLATEAU
		var patch := patchy[i]
		o -= patch * ragged
		var h := patch * rolling
		var q := s
		if o > 0.0:
			# From open snow to the wild face
			var t := o * o / (o * o + 26.0 * o + 260.0)
			var bent := warp[i]
			# What the sides are like changes sooner in one place and later in another
			var there := clampi(int(s + minf(o, 90.0) * (bent + patch)), 0, last)
			var aside := absf(v - spine)
			var spur := _spurs.get_noise_2d((aside + turned + 30.0 * bent) * 0.0085, (s - 0.25 * aside) * 0.0034)
			h += t * (side[there] * 48.0 + tame * (17.0 * broad[i] + (20.0 + 16.0 * bent) * spur) + 7.0 * patch) - patch * rolling * t
			var walled := wall[there]
			if walled > 0.3:
				# Ridges of rock on either side, that sink back into the face
				h += walled * minf(o * o / 42.0, 1.0) * (1.0 + 0.6 * patch + 0.3 * spur) * (1.0 - 0.8 * smoothstep(12.0, 95.0, o))
			var from_crest := absf(aside - crest)
			if from_crest < 120.0:
				var stands := 1.0 - from_crest / 120.0
				h += high * stands * (0.45 + 0.55 * stands) * (1.0 + 0.5 * spur)
			var far := o * o / (o * o + 8100.0)
			q += 46.0 * bent * far
			if peak > 0.0:
				h -= peak * 78.0 * (1.0 - exp(-absf(u - askew) * 0.0062))
				q -= ridge * _ridge_line[x]
			h += 0.6 * _fine.get_noise_2d(v, s) * t
		if q <= 0.0:
			h += q * BACK_GRADE
		elif q >= end:
			h -= fall[last] + (q - end) * RUNOUT_GRADE
		else:
			var k := int(q)
			var d := fall[k]
			h -= d + (fall[k + 1] - d) * (q - float(k)) if k < last else d
		for barrier in near:
			var c := mini(maxi(2 * (x - ROOM), 0), ground.width - 1)
			var share := barrier.share[c]
			var down := clampf((s - barrier.soft_at[c]) / barrier.soft_way[c] + 0.5, 0.0, 1.0) * (1.0 - share)
			if share > 0.0:
				var b := clampf((s - barrier.brink[c]) / 24.0 + 0.5, 0.0, 1.0)
				down += share * b * b * (3.0 - 2.0 * b)
			h -= barrier.height * down
		out[i] = top + h
		if s > end and out[i] < ground.lowest:
			ground.lowest = out[i]
		v += COARSE


## Strips of the coarse shape enlarged to the samples of the ground
func enlarge_step() -> float:
	if _at == 0:
		_strips.clear()
	var rows_here := (ground.depth + 1) / 2
	var from := _at + ROOM
	var to := mini(_at + STRIP, rows_here) + ROOM
	var lo := maxi(from - OVERLAP, 0)
	var hi := mini(to + OVERLAP, _rows)
	var image := MountainGround.enlarge(_coarse.slice(lo * _columns, hi * _columns), _columns, 2)
	var tall := mini((to - from) * 2, ground.depth - _at * 2)
	_strips.append(image.get_region(Rect2i(ROOM * 2, (from - lo) * 2, ground.width, tall)).get_data().to_float32_array())
	_at += STRIP
	if _at < rows_here:
		return float(_at) / float(rows_here)
	var heights := PackedFloat32Array()
	for strip in _strips:
		heights.append_array(strip)
	_strips.clear()
	ground.heights = heights
	_at = 0
	return 1.0


# =============================================================================
# CLIFFS
# =============================================================================

## One barrier after the other: its broad step becomes a cliff
func cliffs_step() -> float:
	if _at < plan.barriers.size():
		_cut_cliff(plan.barriers[_at])
		_at += 1
	if _at < plan.barriers.size():
		return float(_at) / float(plan.barriers.size())
	_at = 0
	return 1.0


func _cut_cliff(barrier: MountainPlan.Barrier) -> void:
	var heights := ground.heights
	var bareness := ground.bareness
	var cell := ground.cell
	var width := ground.width
	var rough := ground.outline
	var facets := ground.facets
	for x in range(width):
		var share := barrier.share[x]
		if share < 0.02:
			continue
		var brink := barrier.brink[x]
		var tall := barrier.height * share
		var over := 1.0 / barrier.width[x]
		var ledge := barrier.ledge[x]
		var upper := barrier.upper[x]
		var v := ground.corner.x + float(x) * cell
		var from := maxi(int(ceil((brink - CLIFF_ABOVE - ground.corner.y) / cell)), 0)
		var to := mini(int((brink + CLIFF_BELOW - ground.corner.y) / cell), ground.depth - 1)
		var i := from * width + x
		var d := ground.corner.y + float(from) * cell - brink
		for _z in range(from, to + 1):
			var b := clampf(d / 24.0 + 0.5, 0.0, 1.0)
			var c := clampf(d / CLIFF_BELOW, 0.0, 1.0)
			var cliff := clampf(d * over + 0.5, 0.0, 1.0)
			if ledge > 0.0:
				# It breaks off twice, with a ledge between
				cliff = upper * cliff + (1.0 - upper) * clampf((d - ledge) * over + 0.5, 0.0, 1.0)
			heights[i] -= tall * ((1.0 - APRON) * cliff + APRON * c * (2.0 - c) - b * b * (3.0 - 2.0 * b))
			if d > -7.0 and d < 1.0 and share > 0.4:
				# The edge is blown clear: one sees where the ground ends
				var bare := 0.85 + 0.12 * d + 0.7 * rough.get_noise_2d(v, d * 2.0 + brink) + 0.25 * facets.get_noise_2d(v, brink + d)
				if bare > bareness[i]:
					bareness[i] = minf(bare, 1.0)
			i += width
			d += cell


# =============================================================================
# THE LINE
# =============================================================================

## A way over the ground at a steady pace: a point every metre along it, the
## height it is given and how steep it may be there
class Track:
	var points: PackedVector2Array = PackedVector2Array()
	## Metres down from the summit (s), point by point
	var at: PackedFloat32Array = PackedFloat32Array()
	var heights: PackedFloat32Array = PackedFloat32Array()
	var caps: PackedFloat32Array = PackedFloat32Array()


var line: Track


## Follow the line over the face and give it heights: those of the face where
## it is gentle enough, and as near to them as it can be where it is not
func follow_line() -> void:
	line = Track.new()
	var p := plan.line_point(0.0)
	var s := 0.0
	line.points.append(p)
	line.at.append(0.0)
	line.caps.append(plan.line_cap[0])
	while s < plan.length - 0.5:
		# A metre on along the line
		var next := minf(s + 1.0, plan.length)
		var over := plan.line_point(next).distance_to(p)
		if over > 1.0:
			next = s + (next - s) / over
		s = next if plan.length - next > 0.5 else plan.length
		p = plan.line_point(s)
		line.points.append(p)
		line.at.append(s)
		line.caps.append(plan.line_cap[mini(int(s), plan.line_cap.size() - 1)])
	_level(line, ground.top, ground.top - plan.drop, true)


## Heights for a track: never up, never steeper than it may be, and as close to
## the ground as that allows
func _level(track: Track, first: float, last: float, fixed: bool) -> void:
	var n := track.points.size()
	var face := PackedFloat32Array()
	face.resize(n)
	for i in range(n):
		face[i] = ground.height_at(track.points[i])
	if fixed:
		# The plateaus of the summit and of base camp
		for i in range(mini(int(MountainPlan.PLATEAU) + 3, n)):
			face[i] = first
			face[n - 1 - i] = last
	face = MountainPlan.blur(face, 5)
	var high := face.duplicate()
	var low := face.duplicate()
	for i in range(1, n):
		high[i] = maxf(high[i], high[i - 1] - track.caps[i])
		low[i] = minf(low[i], low[i - 1])
	for i in range(n - 2, -1, -1):
		high[i] = maxf(high[i], high[i + 1])
		low[i] = minf(low[i], low[i + 1] + track.caps[i + 1])
	for i in range(n):
		face[i] = 0.5 * (high[i] + low[i])
	track.heights = MountainPlan.blur(face, 3)


## How far everything is from the line: exactly for what is near it, from a
## grid of eight metres for the rest
func distance_step() -> float:
	if _at == 0:
		_far_columns = (ground.width + FAR_TIMES - 1) / FAR_TIMES + 1
		_far_rows = (ground.depth + FAR_TIMES - 1) / FAR_TIMES + 1
		_far = MountainGround.filled(_far_columns * _far_rows, FAR_REACH)
		_near = MountainGround.filled(ground.width * ground.depth, LINE_NEAR)
		_wanted = MountainGround.filled(ground.width * ground.depth, 0.0)
		_first_column.resize(ground.depth)
		_first_column.fill(ground.width)
		_last_column.resize(ground.depth)
		_last_column.fill(-1)
	var n := line.points.size()
	for _k in range(12):
		if _at >= n - 1:
			break
		if _at % (3 * STRIDE) == 0:
			_measure_far(line.points[_at], line.points[mini(_at + 3 * STRIDE, n - 1)])
		_measure_near(_at, mini(_at + STRIDE, n - 1))
		_at += STRIDE
	if _at < n - 1:
		return float(_at) / float(n)
	var image := MountainGround.enlarge(_far, _far_columns, FAR_TIMES)
	ground.line_distance = image.get_region(Rect2i(0, 0, ground.width, ground.depth)).get_data().to_float32_array()
	_at = 0
	return 1.0


func _measure_far(a: Vector2, b: Vector2) -> void:
	var step := ground.cell * float(FAR_TIMES)
	# The middle of the samples that one of the grid stands for
	var origin := ground.corner + Vector2.ONE * ground.cell * 0.5 * float(FAR_TIMES - 1)
	var along := b - a
	var over := 1.0 / maxf(along.length_squared(), 0.0001)
	var lo := ((Vector2(minf(a.x, b.x), minf(a.y, b.y)) - origin) / step - Vector2.ONE * FAR_REACH / step).ceil()
	var hi := ((Vector2(maxf(a.x, b.x), maxf(a.y, b.y)) - origin) / step + Vector2.ONE * FAR_REACH / step).floor()
	for z in range(maxi(int(lo.y), 0), mini(int(hi.y), _far_rows - 1) + 1):
		for x in range(maxi(int(lo.x), 0), mini(int(hi.x), _far_columns - 1) + 1):
			var to := origin + Vector2(x, z) * step - a
			var d := to.distance_to(along * clampf(to.dot(along) * over, 0.0, 1.0))
			var k := z * _far_columns + x
			if d < _far[k]:
				_far[k] = d


func _measure_near(i: int, j: int) -> void:
	var a := line.points[i]
	var b := line.points[j]
	var along := b - a
	var over := 1.0 / maxf(along.length_squared(), 0.0001)
	var ha := line.heights[i]
	var hb := line.heights[j]
	var cell := ground.cell
	var width := ground.width
	var x0 := maxi(int(ceil((minf(a.x, b.x) - LINE_NEAR - ground.corner.x) / cell)), 0)
	var x1 := mini(int((maxf(a.x, b.x) + LINE_NEAR - ground.corner.x) / cell), width - 1)
	var z0 := maxi(int(ceil((minf(a.y, b.y) - LINE_NEAR - ground.corner.y) / cell)), 0)
	var z1 := mini(int((maxf(a.y, b.y) + LINE_NEAR - ground.corner.y) / cell), ground.depth - 1)
	# What lies beside another piece is that one's to measure
	var least := -0.8 if i > 0 else -100.0
	var most := 1.8 if j < line.points.size() - 1 else 100.0
	for z in range(z0, z1 + 1):
		var dy := ground.corner.y + float(z) * cell - a.y
		var k := z * width + x0
		var dx := ground.corner.x + float(x0) * cell - a.x
		_first_column[z] = mini(_first_column[z], x0)
		_last_column[z] = maxi(_last_column[z], x1)
		for _x in range(x0, x1 + 1):
			var t := (dx * along.x + dy * along.y) * over
			if t >= least and t <= most:
				t = clampf(t, 0.0, 1.0)
				var ox := dx - along.x * t
				var oy := dy - along.y * t
				var d := sqrt(ox * ox + oy * oy)
				if d < _near[k]:
					_near[k] = d
					_wanted[k] = ha + (hb - ha) * t
			k += 1
			dx += cell


## The bench of the line, some rows at a time: level across, and running out
## into the face to either side
func bench_step() -> float:
	var to := mini(_at + 60, ground.depth)
	var last := plan.core.size() - 1
	var width := ground.width
	while _at < to:
		var s := ground.corner.y + float(_at) * ground.cell
		var i := clampi(int(s), 0, last)
		var core := plan.core[i]
		var room := plan.bench[i]
		var row := _at * width
		for x in range(_first_column[_at], _last_column[_at] + 1):
			var k := row + x
			var d := _near[k]
			if d >= LINE_NEAR:
				continue
			ground.line_distance[k] = d
			if d < SNOW_CLEAR:
				ground.bareness[k] = 0.0
			var wanted := _wanted[k]
			var away := ground.heights[k] - wanted
			# The more there is to make up for, the wider; and never the same width
			var blend := minf(5.0 + 1.6 * absf(away), room) * (1.0 + 0.22 * _fine.get_noise_2d(float(x) * 1.7, s * 0.8))
			var f := clampf((d - core) / blend, 0.0, 1.0)
			ground.heights[k] = wanted + away * f * f * (3.0 - 2.0 * f)
		_at += 1
	if _at < ground.depth:
		return float(_at) / float(ground.depth)
	_flatten(ground.summit, ground.top)
	_flatten(ground.camp, ground.base)
	_near.clear()
	_wanted.clear()
	_far.clear()
	_at = 0
	return 1.0


## The lips in the bowls: snow that the wind has built up across the slope, higher
## and higher, until it breaks off. A rider who keeps to the ground up to its edge
## is thrown into the air by it, and comes down on the open slope below
func lips_step() -> float:
	for part in plan.parts:
		for lip in part.lips:
			_build_lip(lip)
	return 1.0


func _build_lip(lip: MountainPlan.Lip) -> void:
	# Its edge lies on a row of samples, the next one is on the slope again
	var edge := roundi((lip.at.y - ground.corner.y) / ground.cell)
	lip.at.y = ground.corner.y + float(edge) * ground.cell
	var half := lip.half_width
	var x0 := int(ceil((lip.at.x - half - ground.corner.x) / ground.cell))
	var x1 := int((lip.at.x + half - ground.corner.x) / ground.cell)
	for z in range(edge - int(LIP_LENGTH / ground.cell), edge + 1):
		var up := pow(1.0 - float(edge - z) * ground.cell / LIP_LENGTH, 1.5) * lip.rise
		for x in range(x0, x1 + 1):
			var aside := absf(ground.corner.x + float(x) * ground.cell - lip.at.x) / half
			var k := z * ground.width + x
			ground.heights[k] += up * (1.0 - aside * aside) * smoothstep(6.0, 12.0, ground.line_distance[k])


## The direct way down every fork: steep, but without a drop in it
func direct_step() -> float:
	for part in plan.parts:
		if not part.direct_line.is_empty():
			_lay_direct(part)
	return 1.0


func _lay_direct(part: MountainPlan.Part) -> void:
	var from := part.direct_line[0]
	var to := part.direct_line[-1]
	var length := from.distance_to(to)
	var along := (to - from) / length
	var track := Track.new()
	for i in range(int(length) + 1):
		track.points.append(from + along * float(i))
		track.caps.append(DIRECT_CAP)
	_level(track, 0.0, 0.0, false)
	var reach := DIRECT_CORE + DIRECT_BLEND
	var across := along.orthogonal()
	for z in range(int((from.y - ground.corner.y) / ground.cell), int((to.y - ground.corner.y) / ground.cell) + 1):
		var s := ground.corner.y + float(z) * ground.cell
		var v := from.x + along.x * (s - from.y) / along.y
		for x in range(int((v - reach * 1.5 - ground.corner.x) / ground.cell), int((v + reach * 1.5 - ground.corner.x) / ground.cell) + 1):
			var p := ground.corner + Vector2(x, z) * ground.cell
			var aside := absf((p - from).dot(across))
			var k := z * ground.width + x
			var at := (p - from).dot(along)
			# Where it leaves the line and comes back to it, that one's bench stays
			var weight := (1.0 - smoothstep(DIRECT_CORE, reach, aside)) * smoothstep(7.0, 16.0, ground.line_distance[k])
			if weight <= 0.0 or at < 0.0 or at > length - 1.0:
				continue
			var wanted := lerpf(track.heights[int(at)], track.heights[int(at) + 1], at - floorf(at))
			ground.heights[k] = lerpf(ground.heights[k], wanted, weight)
			if aside < DIRECT_CORE:
				ground.bareness[k] *= 1.0 - weight


func _flatten(centre: Vector2, height: float) -> void:
	var reach := MountainPlan.PLATEAU * 2.0
	var lo := ((centre - Vector2.ONE * reach - ground.corner) / ground.cell).ceil()
	var hi := ((centre + Vector2.ONE * reach - ground.corner) / ground.cell).floor()
	for z in range(int(lo.y), int(hi.y) + 1):
		for x in range(int(lo.x), int(hi.x) + 1):
			var k := z * ground.width + x
			var f := smoothstep(MountainPlan.PLATEAU, reach, (ground.corner + Vector2(x, z) * ground.cell).distance_to(centre))
			ground.heights[k] = lerpf(height, ground.heights[k], f)
