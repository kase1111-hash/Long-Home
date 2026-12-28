class_name MountainCover
extends MountainRockwork
## Says what lies on the ground where the layout decides it (Result.cover): firm
## snow all along the line, powder in the bowls, ice on the icy pitches, and what
## is left of the snow below the snow line. Everywhere else the classifier's rules
## hold (BY_RULE).

const Cover := ProceduralMountainGenerator.Cover

## The line's own snow reaches so far to either side at least, and at most (metres)
const LINE_LEAST := 4.6
const LINE_MOST := 9.0
## On an icy pitch it is a strip, no wider than this to either side (metres)
const ICY_LINE := 3.4
## Snow lies on the glacier where the noise that spreads it is above this
const SNOW_ON_ICE := 0.12
## Below the snow line snow still lies in patches, down to so many metres below it
const PATCHES := 45.0


## Some rows of the ground
func cover_step() -> float:
	var to := mini(_at + 40, rows)
	while _at < to:
		_cover_row(_at)
		_at += 1
	if _at < rows:
		return float(_at) / float(rows)
	_at = 0
	return 1.0


func _cover_row(z: int) -> void:
	var cover := ground.cover
	var s := corner.y + float(z) * cell
	var i := clampi(int(s), 0, plan.line_v.size() - 1)
	var part := plan.part_at(s)
	var row := z * columns
	var kind := Cover.BY_RULE
	if s > 0.0 and s < plan.length:
		if part.kind == ProceduralMountainGenerator.StretchKind.BOWL:
			kind = Cover.POWDER
		elif part.kind == ProceduralMountainGenerator.StretchKind.ICY_PITCH:
			kind = Cover.ICE
	if kind != Cover.BY_RULE:
		var from := plan.middle[i] - plan.half_left[i]
		var to := plan.middle[i] + plan.half_right[i]
		# It neither begins nor ends in a line across the slope
		var ends := minf(s - part.from, part.to - s)
		for x in range(_column(from - 8.0), _column(to + 8.0) + 1):
			var v := corner.x + float(x) * cell
			# Ice comes to an end in tongues down the slope, powder in bays
			var edge := 13.0 * outline.get_noise_2d(v * 1.3, s * 0.35) if kind == Cover.ICE else 9.0 * outline.get_noise_2d(v * 0.8, s * 0.8)
			if minf(minf(v - from, to - v), ends * 0.7) + edge > 3.0:
				_lay(row + x, kind)
	var least := ICY_LINE if part.kind == ProceduralMountainGenerator.StretchKind.ICY_PITCH else LINE_LEAST
	var most := ICY_LINE + 1.2 if part.kind == ProceduralMountainGenerator.StretchKind.ICY_PITCH else LINE_MOST
	var lo := INF
	var hi := -INF
	for k in range(maxi(i - 10, 0), mini(i + 10, plan.line_v.size() - 1) + 1, 2):
		lo = minf(lo, plan.line_v[k])
		hi = maxf(hi, plan.line_v[k])
	if s > -LINE_MOST and s < plan.length + LINE_MOST:
		for x in range(_column(lo - most), _column(hi + most) + 1):
			var away := route[row + x]
			if away > most:
				continue
			var v := corner.x + float(x) * cell
			if away < least + (most - least) * clampf(0.4 + 1.3 * outline.get_noise_2d(v, s), 0.0, 1.0):
				_lay(row + x, Cover.FIRM_SNOW)
	if ice.part != null and s > ice.head and s < ice.snout:
		# Old snow lies on the ice in tongues, not only where the line runs
		var middle := ice.middle(s)
		var half := ice.half_width(s)
		for x in range(_column(middle - half), _column(middle + half) + 1):
			var v := corner.x + float(x) * cell
			if cover[row + x] == Cover.BY_RULE and outline.get_noise_2d(v * 0.55, s * 0.3) > SNOW_ON_ICE:
				_lay(row + x, Cover.FIRM_SNOW)
	if s > plan.length - 420.0:
		_leave_patches(row, s)


## What is laid down lies there whatever the rules say: so none on bare rock and
## stones, and none where the ground is too steep to hold it
func _lay(index: int, kind: Cover) -> void:
	if bareness[index] >= 0.5 or rubble[index] >= 0.5:
		return
	var x := index % columns
	if x > 0 and x < columns - 1 and index >= columns and index < heights.size() - columns and not is_steep(index):
		ground.cover[index] = kind


## The snow line is no line: below it snow lies on in patches, fewer and fewer
func _leave_patches(row: int, s: float) -> void:
	var cover := ground.cover
	var top := ground.snow_line
	for index in range(row, row + columns):
		var height := heights[index]
		if height >= top or height < top - PATCHES or cover[index] != Cover.BY_RULE or bareness[index] >= 0.5 or rubble[index] >= 0.5:
			continue
		var v := corner.x + float(index - row) * cell
		if 0.5 + 0.75 * outline.get_noise_2d(v * 0.45, s * 0.45) + 0.35 * facets.get_noise_2d(v * 0.5, s * 0.5) > (top - height) / PATCHES:
			_lay(index, Cover.FIRM_SNOW)
