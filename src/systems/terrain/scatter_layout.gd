class_name ScatterLayout
extends RefCounted
## Where the stones of a whole mountain are to lie, before any of it is looked at
## closely: the blocks as big as a hut beside the route and out on the slopes,
## what has broken off them, boulder fields and trains, the rows that leave a gate
## open, the séracs in the icefalls, and the litter along the route. The big
## blocks and the séracs are set down at once: they are seen from afar. For the
## rest this is a list of places for each chunk (pieces, litter); ScatterChunk
## puts there what fits.

const Kind := TerrainScatter.Kind

## Blocks as big as a house and clusters of big ones: one of them in so many
## metres of route, and how far from its line they stand (metres)
const LANDMARK_EVERY := 33.0
const LANDMARK_NEAREST := 11.0
const LANDMARK_FARTHEST := 40.0

## A gate's row goes on so far to either side (metres), with gaps between its
## trees or boulders that a walker gets through and a skier does not; out from
## the second distance on they may be wider
const ROW_REACH := 40.0
const ROW_TIGHT := 16.0
const ROW_GAP := Vector2(1.4, 1.9)
const ROW_GAP_OUTSIDE := 2.9
## Others stand so far above and below the row: it is a belt, not a fence
const BELT := Vector2(2.5, 7.0)

## What is tried for a post of the row where it cannot stand (metres up and down
## the slope)
const POST_SHIFTS: Array[float] = [0.0, 1.5, -1.5, 3.0, -3.0]

## One group of boulders at most in each of so many squares a side of a chunk:
## between the groups the slope stays open for a slide or a ski run
const GROUPS := 3

## Séracs tried for on each 8 x 8 m of steep ice, where it is just steep enough
## and in the middle of an icefall
const SERAC_CHANCE := Vector2(0.3, 2.0)
## and on gentler ice, where only a block lies here and there
const STRAY_CHANCE := 0.06

## Spots tried for each group of small things near the line, and after how many
## metres with none at the climber's feet the next one lies close by
const STREW_ATTEMPTS := 4
const STREW_GAP := 7.0
## Boulders strewn round the edge of the summit plateau and of base camp
const EDGE_BOULDERS := 7

## Numbers for one piece in a list of them: kind, x, z, size, heap
const PIECE := 5

var ground: ScatterGround = null
var forest: ScatterForest = null
var room: ScatterRoom = null

## The big blocks and the séracs, by chunk (counted from the north-western one)
var blocks: Dictionary = {}
## What else is to be put where, by chunk: PIECE numbers for each
var pieces: Dictionary = {}
## Where litter is to lie, by chunk: x, z and a number to draw it from
var litter: Dictionary = {}

var _seed: int = 0
var _heaps: int = 0
## What is still to be done
var _todo: Array[Callable] = []


func begin(on: ScatterGround, among: ScatterRoom, trees: ScatterForest, seed_value: int, start: Vector3, goal: Vector3, stretches: Array) -> void:
	ground = on
	room = among
	forest = trees
	_seed = seed_value
	# Each step has its own random numbers: more of one thing does not move
	# another. What has to stand in one place comes first, then the biggest: they
	# need the most room
	var gates := 0
	for stretch: ProceduralMountainGenerator.Stretch in stretches:
		if ground.route_length() <= 0.0:
			break
		for gate in stretch.gates:
			_todo.append(_set_gate.bind(gate, stretch, _new_rng([1, gates])))
			gates += 1
	var landmarks := int(ground.route_length() / LANDMARK_EVERY)
	for n in range(landmarks):
		_todo.append(_place_landmark.bind(n, landmarks, _new_rng([2, n])))
	_todo.append(_dress_edge.bind(start, TerrainScatter.SUMMIT_CLEARANCE, _new_rng([3, 0])))
	_todo.append(_dress_edge.bind(goal, TerrainScatter.BASE_CAMP_CLEARANCE, _new_rng([3, 1])))
	if ground.route_length() > 0.0:
		for hand in range(2):
			for n in range(ceili(ground.route_length() / 200.0)):
				_todo.append(_strew.bind(hand, n, _new_rng([4, hand, n])))
	for z in range(ground.grid.squares.y):
		for x in range(ground.grid.squares.x):
			if ground.grid.has_square(Vector2i(x, z)):
				_todo.append(_place_groups.bind(Vector2i(x, z), _new_rng([5, x, z])))
				if ground.glacier != null:
					_todo.append(_place_seracs.bind(Vector2i(x, z), _new_rng([6, x, z])))
	_todo.reverse()


func _new_rng(step: Array) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([_seed, step])
	return rng


## Go on until this time (Time.get_ticks_usec). True when all is laid out.
func step(until: int) -> bool:
	while not _todo.is_empty():
		(_todo.pop_back() as Callable).call()
		if Time.get_ticks_usec() >= until:
			break
	return _todo.is_empty()


# =============================================================================
# THE GATES
# =============================================================================

## Leave a gate open between two rows of trees or boulders. Going round them is
## no easier: they reach as far as the slope is open
func _set_gate(gate: Vector2, stretch: ProceduralMountainGenerator.Stretch, rng: RandomNumberGenerator) -> void:
	var along := ground.way_at(gate, stretch)
	var across := along.orthogonal()
	var half := stretch.gate_half_width
	# The ends of the row lie a little further up or down than its middle
	var bend := rng.randf_range(-5.0, 5.0)
	for side: float in [-1.0, 1.0]:
		var edge := half + rng.randf_range(0.05, 0.35)
		while edge < ROW_REACH:
			var size := _post_size(stretch.gates_of_trees, rng)
			var stands := false
			# (Where a big one finds no footing a small one still may)
			for share: float in [1.0, 0.75, 0.55]:
				var radius := _post_radius(stretch.gates_of_trees, size * share)
				var out := edge + radius
				var on := bend * pow(out / ROW_REACH, 2.0) + rng.randf_range(-1.2, 1.2) * smoothstep(half, half + 5.0, out)
				stands = _set_post(gate + across * side * out + along * on, along, size * share, stretch.gates_of_trees, rng)
				if stands:
					edge = out + radius + rng.randf_range(ROW_GAP.x, lerpf(ROW_GAP.y, ROW_GAP_OUTSIDE, smoothstep(ROW_TIGHT, ROW_REACH, out)))
					break
			if not stands:
				# (Rock or a step: right beside it one may stand)
				edge += 0.6
		for n in range(9):
			var size := _post_size(stretch.gates_of_trees, rng) * rng.randf_range(0.6, 1.0)
			var out := rng.randf_range(half + 1.0, ROW_REACH - 6.0)
			var on := rng.randf_range(BELT.x, BELT.y) * (1.0 if rng.randf() < 0.5 else -1.0)
			_set_post(gate + across * side * out + along * (bend * pow(out / ROW_REACH, 2.0) + on), along, size, stretch.gates_of_trees, rng)


func _post_size(is_tree: bool, rng: RandomNumberGenerator) -> float:
	return rng.randf_range(4.0, 9.0) * lerpf(0.68, 1.0, ground.warmth) if is_tree else rng.randf_range(1.2, 2.5)


func _post_radius(is_tree: bool, size: float) -> float:
	return ScatterForest.trunk_radius(size) if is_tree else size * 0.45


## True when it stands. along: the way through the gate; where the ground is no
## good it may stand a little further up or down
func _set_post(at: Vector2, along: Vector2, size: float, is_tree: bool, rng: RandomNumberGenerator) -> bool:
	for shift: float in POST_SHIFTS:
		if not is_tree:
			if _set_block(at + along * shift, size, rng, 0) != null:
				return true
		elif _set_tree(at + along * shift, size):
			return true
	return false


func _set_tree(at: Vector2, size: float) -> bool:
	var radius := ScatterForest.trunk_radius(size)
	var square := ground.square_of(at)
	at = _inside(at, square, radius + 0.01)
	var i := ground.vertex_of(at)
	if i < 0 or ground.slope_of(i) > TerrainScatter.MAX_TREE_SLOPE or ground.is_on_ice(i) or ground.surface_of(i) == GameEnums.SurfaceType.ICE:
		return false
	if not ground.is_clear(at, Kind.CONIFER, radius, minf(size * 0.3, TerrainScatter.MAX_BRANCHES)) or not room.has_room(at, radius, TerrainScatter.WALK_GAP):
		return false
	var known: PackedVector3Array = forest.set_trees.get(square, PackedVector3Array())
	known.append(Vector3(at.x, at.y, size))
	forest.set_trees[square] = known
	room.add(at, radius)
	return true


## The place nearest to a point that is so far inside a chunk's square
func _inside(p: Vector2, square: Vector2i, margin: float) -> Vector2:
	var area := ground.square_rect(square).grow(-margin)
	return p.clamp(area.position, area.end)


# =============================================================================
# BLOCKS AND BOULDERS
# =============================================================================

## A block as big as a house or a cluster of big ones beside the route, at uneven
## distances down it and on either hand: from most places one stands in view
func _place_landmark(number: int, total: int, rng: RandomNumberGenerator) -> void:
	var metres := (float(number) + rng.randf()) / float(total) * ground.route_length()
	var place := ground.route_place(metres)
	if rng.randf() >= maxf(ground.density_at(ground.node_of(place.origin)), 0.2):
		return
	var is_single := number % 2 == 0
	var size := rng.randf_range(5.6, 9.0) if is_single else rng.randf_range(3.0, 5.2)
	for attempt in range(16):
		var aside := rng.randf_range(LANDMARK_NEAREST, LANDMARK_FARTHEST) * (1.0 if rng.randf() < 0.5 else -1.0)
		var p := place * Vector2(rng.randf_range(-12.0, 12.0), aside)
		if not _put_block(p, size * (1.0 - 0.02 * float(attempt)), rng):
			continue
		if not is_single:
			_put_cluster(p, size, rng)
		return


## Boulders on open ground come in groups: a big block with its splinters, a
## field, or a train down the fall line. They are thickest below rock
func _place_groups(square: Vector2i, rng: RandomNumberGenerator) -> void:
	var area := ground.square_rect(square)
	var side := area.size.x / float(GROUPS)
	for number in range(GROUPS * GROUPS):
		var p := area.position + Vector2(float(number % GROUPS) + rng.randf(), float(number / GROUPS) + rng.randf()) * side
		var roll := rng.randf()
		var pick := rng.randf()
		var node := ground.node_of(p)
		var slope := ground.node_slopes[node]
		if slope > TerrainScatter.MAX_BOULDER_SLOPE - 4.0 or ground.node_ice[node] == 1:
			continue
		# Where one group lies there are others: whole slopes stay open between the
		# big fields
		var chance := lerpf(0.2, 0.8, smoothstep(112.0, 156.0, float(ground.fields[node]))) * lerpf(1.0, 0.75, ground.warmth)
		if ground.talus_at(node, 70.0) > 0.0:
			chance = maxf(chance, 0.7)
		if slope > 26.0 and ground.node_heights[node] > ground.snow_line():
			# Steep snow is for sliding, on foot or on skis
			chance *= 0.35
		if ground.node_heights[node] < ground.forest_edge_at(node) and ground.stand_at(node) > 0.5:
			chance *= 0.4
		if roll >= chance * ground.density_at(node):
			continue
		if pick < 0.42:
			_put_block(p, rng.randf_range(2.6, 5.4), rng)
		elif pick < 0.7 or slope < 12.0:
			_put_field(p, rng)
		else:
			_put_train(p, rng)


## A landmark: one block a few metres across, its splinters leaning against it
## and lying round it
func _put_block(p: Vector2, size: float, rng: RandomNumberGenerator) -> bool:
	_heaps += 1
	var heap := _heaps
	var big := _set_block(p, size, rng, heap)
	if big == null:
		return false
	p = Vector2(big.position.x, big.position.z)
	var downhill := -ground.grid.gradient(ground.vertex_of(p)).normalized()
	# Close about a very big one: the whole heap is soon walked round
	var strewn := lerpf(1.15, 0.8, smoothstep(5.0, 9.0, size))
	for n in range(rng.randi_range(4, 8)):
		# More of them have rolled below it than lie above
		var out := (Vector2.from_angle(rng.randf() * TAU) + downhill * 0.6).normalized() * size * rng.randf_range(0.5, strewn)
		_note(Kind.BOULDER, p + out, size * rng.randf_range(0.14, 0.42), heap)
	_note_stones(p + downhill * size * 0.7, size * 1.6, rng.randi_range(3, 6), rng)
	return true


## Set a big block down. It may lie across the edge of its chunk: all of them know
## where it is
func _set_block(p: Vector2, size: float, rng: RandomNumberGenerator, heap: int) -> TerrainScatter.ScatterObject:
	var square := ground.square_of(p)
	var rooms: Array[ScatterRoom] = [room]
	var block := ground.make(Kind.BOULDER, p, size, rng, rooms, ScatterGround.ANYWHERE, heap)
	if block != null:
		_keep(block, square)
	return block


func _keep(block: TerrainScatter.ScatterObject, square: Vector2i) -> void:
	if not blocks.has(square):
		blocks[square] = [] as Array[TerrainScatter.ScatterObject]
	blocks[square].append(block)


## Is it one of those that are known for the whole mountain?
func is_block(obj: TerrainScatter.ScatterObject, square: Vector2i) -> bool:
	return blocks.has(square) and blocks[square].has(obj)


## Big blocks round one that stands already, with room to walk between them
func _put_cluster(p: Vector2, size: float, rng: RandomNumberGenerator) -> void:
	var turn := rng.randf() * TAU
	for n in range(rng.randi_range(2, 4)):
		turn += rng.randf_range(1.1, 2.2)
		var other := size * rng.randf_range(0.5, 1.0)
		_put_block(p + Vector2.from_angle(turn) * ((size + other) * 0.45 + rng.randf_range(1.5, 4.0)), other, rng)


## A boulder field: thick in the middle, thinning outwards
func _put_field(p: Vector2, rng: RandomNumberGenerator) -> void:
	var radius := rng.randf_range(6.0, 12.0)
	for n in range(rng.randi_range(6, 13)):
		_note(Kind.BOULDER, p + Vector2.from_angle(rng.randf() * TAU) * radius * rng.randf(), 0.7 + 1.9 * pow(rng.randf(), 1.8), 0)
	_note_stones(p, radius * 1.15, rng.randi_range(6, 12), rng)


## A train: what came down one line and stopped where it lost its speed, the
## heavy pieces furthest
func _put_train(p: Vector2, rng: RandomNumberGenerator) -> void:
	var length := rng.randi_range(6, 12)
	for n in range(length):
		var i := ground.vertex_of(p)
		if i < 0:
			return
		var downhill := -ground.grid.gradient(i)
		if downhill.length() < 0.08:
			return
		var weight := float(n) / float(length)
		var aside := downhill.orthogonal().normalized() * rng.randf_range(-3.0, 3.0)
		_note(Kind.BOULDER, p + aside, 0.65 + rng.randf() * lerpf(0.7, 2.4, weight), 0)
		if rng.randf() < 0.75:
			_note(Kind.ROCK, p + aside * -0.8, rng.randf_range(0.45, 1.1), 0)
		p += downhill.normalized() * rng.randf_range(3.2, 6.5)


func _note_stones(p: Vector2, radius: float, count: int, rng: RandomNumberGenerator) -> void:
	for n in range(count):
		_note(Kind.ROCK, p + Vector2.from_angle(rng.randf() * TAU) * radius * sqrt(rng.randf()), rng.randf_range(0.4, 1.2), 0)


## Séracs: towers where the glacier breaks over a step, smaller blocks fallen
## from them where it eases off below
func _place_seracs(square: Vector2i, rng: RandomNumberGenerator) -> void:
	var area := ground.square_rect(square)
	var rooms: Array[ScatterRoom] = [room]
	var widest := 0.0
	for variant in range(int(TerrainScatter.VARIANTS[Kind.SERAC])):
		widest = maxf(widest, ground.rings.half_width(Kind.SERAC, variant))
	var side := maxi(roundi(area.size.x / ground.node_step), 1)
	for number in range(side * side):
		var corner := area.position + Vector2(number % side, number / side) * ground.node_step
		var node := ground.node_of(corner + Vector2.ONE)
		var slope := ground.node_slopes[node]
		if ground.node_ice[node] == 0 or slope < TerrainScatter.STRAY_SERAC_SLOPE:
			continue
		var icefall := smoothstep(TerrainScatter.SERAC_MIN_SLOPE, AvalancheField.ICEFALL_SLOPE + 2.0, slope)
		var expected := lerpf(SERAC_CHANCE.x, SERAC_CHANCE.y, icefall) if slope >= TerrainScatter.SERAC_MIN_SLOPE else STRAY_CHANCE
		while expected > 0.0:
			if rng.randf() < expected:
				var p := corner + Vector2(rng.randf(), rng.randf()) * ground.node_step
				var size := lerpf(1.3, 3.0, icefall) + lerpf(1.2, 4.0, icefall) * pow(rng.randf(), 1.7)
				if ground.glacier.crevasses_near(p, size * widest + TerrainScatter.SERAC_CREVASSE_CLEARANCE).is_empty():
					var tower := ground.make(Kind.SERAC, p, size, rng, rooms, ScatterGround.ANYWHERE)
					if tower != null:
						_keep(tower, square)
			expected -= 1.0


## A few boulders round the edge of the summit plateau, or of base camp
func _dress_edge(middle: Vector3, clearance: float, rng: RandomNumberGenerator) -> void:
	if middle == Vector3.ZERO:
		return
	for n in range(EDGE_BOULDERS):
		var out := Vector2.from_angle((float(n) + rng.randf()) / float(EDGE_BOULDERS) * TAU)
		var size := 0.8 + 1.8 * pow(rng.randf(), 1.6)
		_note(Kind.BOULDER, Vector2(middle.x, middle.z) + out * (clearance + size + rng.randf_range(0.0, 11.0)), size, 0)


## Something is to lie there, if it fits
func _note(kind: int, p: Vector2, size: float, heap: int) -> void:
	var square := ground.square_of(p)
	var list: PackedFloat32Array = pieces.get(square, PackedFloat32Array())
	list.append_array(PackedFloat32Array([kind, p.x, p.y, size, heap]))
	pieces[square] = list


# =============================================================================
# ALONG THE ROUTE
# =============================================================================

## Loose groups of small things near the line on either hand, here a few, there
## many, and stretches with none: the ground's own litter, which marks no way.
## part: 200 m of the route
func _strew(hand: int, part: int, rng: RandomNumberGenerator) -> void:
	var metres := float(part) * 200.0 + rng.randf_range(0.0, 6.0)
	var end := minf(float(part + 1) * 200.0, ground.route_length())
	var last_close := metres - 3.0
	while metres < end:
		var place := ground.route_place(metres)
		var density := clampf(ground.density_at(ground.node_of(place.origin)), 0.5, 1.5)
		var overdue := metres - last_close > STREW_GAP / density
		var reach := 2.2 if overdue else 5.2
		# Where a band of ice runs beside the line there is snow on either side of it
		# that holds a stone
		var try_first := rng.randf()
		for attempt in range(STREW_ATTEMPTS):
			var aside := 2.2 + reach * fposmod(try_first + float(attempt) / float(STREW_ATTEMPTS), 1.0)
			var p := place * Vector2(0.0, aside if hand == 0 else -aside)
			var i := ground.vertex_of(p)
			if i < 0 or not ground.suits(p, i, Kind.ROCK, 0.5):
				continue
			var square := ground.square_of(p)
			var sites: PackedVector3Array = litter.get(square, PackedVector3Array())
			sites.append(Vector3(p.x, p.y, float(rng.randi() & 0xFFFF)))
			litter[square] = sites
			if aside < 4.4:
				last_close = metres
			break
		var on := (1.5 + 12.0 * pow(rng.randf(), 1.6)) / density
		# (still nothing: the next try follows soon)
		metres += minf(on, 2.5) if overdue and last_close < metres else on
