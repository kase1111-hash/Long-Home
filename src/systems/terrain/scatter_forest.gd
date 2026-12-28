class_name ScatterForest
extends RefCounted
## Every tree of a mountain, from the summit to base camp: where it stands, how
## big it is, which way it is turned and what it looks like, in plain packed
## arrays. The trees one sees on the far side of the valley are the same ones the
## climber walks into later; near them each becomes a ScatterObject with a
## collider (ScatterChunk).
##
## Trees grow below a treeline set by the mountain's climate, in dense stands
## with clearings between them, tall low down and stunted at the ragged upper
## edge; above that edge only krummholz, snags and single storm-beaten trees, and
## above the last of those dwarf shrubs. Steep snow, where avalanches run, stays
## open. Beside the route each part of the forest has trees in it. They ask for
## nothing but height, slope, the first look of the ground and noise (ScatterGround).

const Kind := TerrainScatter.Kind

## How a tree looks: its kind in the lowest bits, then the variant, then whether
## the storms have bent it
const KIND_BITS := 3
const VARIANT_SHIFT := 2
const VARIANT_BITS := 7
const BENT := 128

const NONE := -1

## Trees per 2 x 2 m in the middle of a stand, in a clearing, and above the forest
const STAND_CHANCE := 0.3
const CLEARING_CHANCE := 0.009
const OUTPOST_CHANCE := 0.04
## How well they grow on a surface (index: GameEnums.SurfaceType): rooted in the
## cracks of rock, not at all on ice
const TREE_GROUND: Array[float] = [1.0, 1.0, 1.0, 0.8, 0.0, 0.4, 0.4, 0.3, 0.45, 1.0, 1.0, 0.3]
## Avalanches keep snow steeper than this clear of trees (degrees: from here on
## fewer, from there on next to none)
const AVALANCHE_SLOPE := Vector2(25.5, 31.0)

## Beside the route, so many trees at least in each square of SQUARE metres of
## the forest: next to the line, a little way off, and as far as the view reaches
const SQUARE := 16.0
const COMPANY := [[14.0, 4.0], [30.0, 2.6], [48.0, 1.7]]
const COMPANY_ATTEMPTS := 4

var ground: ScatterGround = null
var room: ScatterRoom = null

## Foot of each trunk (as low as the ground is now), height in metres, turn about
## the upright and look
var places: PackedVector3Array = PackedVector3Array()
var sizes: PackedFloat32Array = PackedFloat32Array()
var yaws: PackedFloat32Array = PackedFloat32Array()
var looks: PackedByteArray = PackedByteArray()
## Which of its mesh's trees in its chunk each is (ScatterRings.add_known)
var draw_places: PackedInt32Array = PackedInt32Array()
## Where the trees of each chunk begin (counted from the north-western one, row
## by row), and at the end how many there are
var chunk_first: PackedInt32Array = PackedInt32Array([0])

## What stands there whatever the noise says (the gates): chunk -> x, z, size
var set_trees: Dictionary = {}

## The trees at each node of the ground: the first, then chained
var _first: PackedInt32Array = PackedInt32Array()
var _next: PackedInt32Array = PackedInt32Array()
## The height of the foot, at first, of those that have come down (tree -> metres)
var _stood_at: Dictionary = {}

## The chunk that is being planted, and how many trees each of its squares has
var _area: Rect2 = Rect2()
var _in_square: PackedInt32Array = PackedInt32Array()


func begin(on: ScatterGround, among: ScatterRoom) -> void:
	ground = on
	room = among
	_first.resize(ground.nodes.x * ground.nodes.y)
	_first.fill(NONE)


# =============================================================================
# PLANTING
# =============================================================================

## Plant the next chunk (they come row by row, and always in the same order: a
## tree may stand right at the edge of its chunk, for it knows its neighbours).
## chunk_seed: the numbers that are drawn for it
func plant_chunk(square: Vector2i, chunk_seed: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = chunk_seed
	_area = ground.square_rect(square)
	_in_square.resize(16)
	_in_square.fill(0)
	if ground.grid.has_square(square):
		var known: PackedVector3Array = set_trees.get(square, PackedVector3Array())
		for spot in known:
			_plant(Kind.CONIFER, Vector2(spot.x, spot.y), spot.z, rng, true)
		var from := ground.node_of(_area.position + Vector2.ONE)
		var side := maxi(roundi(_area.size.x / ground.node_step), 1)
		for z in range(side):
			for x in range(side):
				_plant_node(from + z * ground.nodes.x + x, _area.position + Vector2(x, z) * ground.node_step, rng)
		if ground.route.size() > 1:
			for part in range(16):
				_keep_company(part, rng)
	chunk_first.append(places.size())


func _plant_node(node: int, corner: Vector2, rng: RandomNumberGenerator) -> void:
	var height := ground.node_heights[node]
	if height > ground.treeline + ScatterGround.SHRUB_BELT + 6.0 or ground.node_ice[node] == 1 or ground.node_slopes[node] > TerrainScatter.MAX_TREE_SLOPE + 8.0:
		return
	var stand := ground.stand_at(node)
	var chance := OUTPOST_CHANCE * (0.35 + stand)
	if height < ground.forest_edge_at(node):
		chance = lerpf(CLEARING_CHANCE, STAND_CHANCE, stand)
	var expected := chance * 16.0 * ground.density_at(node)
	while expected > 0.0:
		if rng.randf() < expected:
			_grow(corner + Vector2(rng.randf(), rng.randf()) * ground.node_step, node, stand, rng)
		expected -= 1.0


## A tree for a place: tall in the heart of a low stand, short at its margin and
## towards the forest's upper edge
func _grow(p: Vector2, node: int, stand: float, rng: RandomNumberGenerator) -> void:
	var height := ground.node_heights[node]
	var below_edge := ground.forest_edge_at(node) - height
	var pick := rng.randf()
	if height > ground.treeline:
		_plant(Kind.SHRUB, p, rng.randf_range(0.45, 1.0), rng)
	elif below_edge <= 0.0:
		if pick < 0.58:
			_plant(Kind.SHRUB, p, rng.randf_range(0.6, 1.6), rng)
		elif pick < 0.74:
			_plant(Kind.SNAG, p, rng.randf_range(2.5, 6.0), rng)
		else:
			_plant(Kind.CONIFER, p, rng.randf_range(1.8, 4.6), rng)
	elif pick < 0.035:
		_plant(Kind.SNAG, p, rng.randf_range(4.0, 10.0), rng)
	elif pick < 0.1:
		_plant(Kind.SHRUB, p, rng.randf_range(0.6, 1.4), rng)
	else:
		_plant(Kind.CONIFER, p, maxf(_tall(below_edge) * rng.randf_range(0.6, 1.5) * lerpf(0.55, 1.0, stand), 1.8), rng)


## How tall trees grow so far below the forest's upper edge. A cold mountain's
## stay small
func _tall(below_edge: float) -> float:
	return lerpf(4.0, 10.5, smoothstep(0.0, 130.0, below_edge)) * lerpf(0.68, 1.0, ground.warmth)


## Where the route passes there is no part of the forest without a tree: clumps
## in the squares that have too few
func _keep_company(part: int, rng: RandomNumberGenerator) -> void:
	var corner := _area.position + Vector2(part % 4, part / 4) * _area.size.x * 0.25
	var node := ground.node_of(corner + _area.size * 0.125)
	var away := ground.node_away[node]
	var wanted := 0.0
	for ring: Array in COMPANY:
		if away < ring[0]:
			wanted = ring[1] * minf(ground.density_at(node), 1.4)
			break
	if wanted <= 0.0 or ground.node_heights[node] > ground.treeline:
		return
	for attempt in range(COMPANY_ATTEMPTS):
		if float(_in_square[part]) + rng.randf() >= wanted:
			return
		var p := corner + Vector2(rng.randf(), rng.randf()) * _area.size.x * 0.25
		var there := ground.node_of(p)
		var below_edge := ground.forest_edge_at(there) - ground.node_heights[there]
		if below_edge > 0.0:
			_plant(Kind.CONIFER, p, rng.randf_range(0.65, 1.2) * _tall(below_edge), rng)
			for n in range(rng.randi_range(2, 5)):
				var beside := p + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(1.8, 6.0)
				var other := rng.randf()
				if other < 0.2:
					_plant(Kind.SHRUB, beside, rng.randf_range(0.6, 1.4), rng)
				elif other < 0.27:
					_plant(Kind.SNAG, beside, rng.randf_range(3.0, 7.0), rng)
				else:
					_plant(Kind.CONIFER, beside, rng.randf_range(0.35, 0.95) * _tall(below_edge), rng)
		else:
			_plant(Kind.SNAG if rng.randf() < 0.3 else Kind.CONIFER, p, rng.randf_range(2.2, 4.8), rng)
			for n in range(rng.randi_range(2, 5)):
				_plant(Kind.SHRUB if rng.randf() < 0.75 else Kind.CONIFER, p + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(1.0, 4.5), rng.randf_range(0.7, 1.7), rng)


## One tree, if it can stand there. is_set: it belongs there (a gate), has its
## room already and grows on any ground
func _plant(kind: int, p: Vector2, size: float, rng: RandomNumberGenerator, is_set: bool = false) -> bool:
	if kind == Kind.CONIFER:
		size = maxf(size, 1.8)
	var radius := 0.0 if kind == Kind.SHRUB else trunk_radius(size)
	# (its trunk stands inside its own chunk)
	if not _area.grow(-radius).has_point(p):
		return false
	var i := ground.vertex_of(p)
	if i < 0:
		return false
	var gradient := ground.grid.gradient(i)
	var slope := rad_to_deg(atan(gradient.length()))
	if not is_set:
		if slope > TerrainScatter.MAX_TREE_SLOPE:
			return false
		if not room.has_room(p, radius, TerrainScatter.WALK_GAP if radius > 0.0 else 0.25 * size):
			return false
		if ground.heights_at(i) > ground.treeline + (ScatterGround.SHRUB_BELT if kind == Kind.SHRUB else 0.0):
			return false
	var node := ground.node_of(p)
	var stormy := ground.heights_at(i) > ground.forest_edge_at(node) - ScatterGround.STORM_BELT
	var variant := ground.pick_variant(kind, size, true, stormy, rng)
	var footprint := size * ground.rings.half_width(kind, variant)
	if kind != Kind.SHRUB:
		footprint = minf(footprint, TerrainScatter.MAX_BRANCHES)
	if not ground.is_clear(p, kind, radius, footprint):
		return false
	if not is_set:
		var luck := rng.randf()
		if ground.is_on_ice(i):
			return false
		var surface := ground.surface_of(i)
		if luck >= TREE_GROUND[surface] * (1.0 - 0.92 * smoothstep(AVALANCHE_SLOPE.x, AVALANCHE_SLOPE.y, slope) if ScatterGround.is_snow(surface) else 1.0):
			return false
		if ground.is_cliff_near(p, i, 4.0):
			return false

	var foot := ground.ground_at(p)
	var bent := kind == Kind.CONIFER and size < 4.6 and ground.heights_at(i) > ground.forest_edge_at(node)
	var yaw := rng.randf_range(0.0, TAU)
	if kind == Kind.CONIFER and variant == ScatterMeshes.Conifer.FLAGGED or kind == Kind.SHRUB and variant == TerrainScatter.MAT_SHRUB:
		yaw = TerrainScatter.LEE.angle() + rng.randf_range(-0.35, 0.35)
	var y := foot.x
	if kind == Kind.SHRUB:
		var height := size * ground.rings.height_of(kind, variant)
		var basis := _lying(p, i, size, yaw)
		var hollow := maxf(ground.hollow_under(p, basis, foot.x, footprint * 0.8), ground.hollow_under(p, basis, foot.x, footprint * 0.55) if size > 1.1 else 0.0)
		if hollow > height * 0.45:
			return false
		y -= size * 0.12 + hollow
	else:
		# The trunk's downhill side reaches the ground too; on the edge of a step
		# the foot reaches down over it
		var hollow := ground.hollow_under(p, Basis.IDENTITY, foot.x, 0.04 * size)
		if hollow > TerrainScatter.MAX_STEP_UNDER_TRUNK and not is_set:
			return false
		y = minf(y - 0.12 - minf(Vector2(foot.y, foot.z).length(), 1.0) * 0.05 * size, y - hollow - 0.05)
		if not is_set:
			room.add(p, radius)

	var tree := places.size()
	places.append(Vector3(p.x, y, p.y))
	sizes.append(size)
	yaws.append(yaw)
	draw_places.append(0)
	looks.append(kind | variant << VARIANT_SHIFT | (BENT if bent else 0))
	_next.append(_first[node])
	_first[node] = tree
	var part := Vector2i((p - _area.position) / _area.size.x * 4.0).clamp(Vector2i.ZERO, Vector2i(3, 3))
	_in_square[part.y * 4 + part.x] += 1
	return true


## Lying on the ground, as shrubs do
func _lying(p: Vector2, i: int, size: float, yaw: float) -> Basis:
	var gradient := ground.grid.gradient(i)
	if size <= 1.1:
		var under := ground.ground_at(p)
		gradient = Vector2(under.y, under.z)
	return ScatterGround.settled(gradient, 0.7, yaw)


# =============================================================================
# ONE TREE
# =============================================================================

static func trunk_radius(size: float) -> float:
	return snappedf(clampf(0.03 * size + 0.12, 0.2, 0.55), 0.05)


func size() -> int:
	return places.size()


func kind_of(tree: int) -> int:
	return looks[tree] & KIND_BITS


func variant_of(tree: int) -> int:
	return looks[tree] >> VARIANT_SHIFT & VARIANT_BITS


## How it is turned, and leans
func basis_of(tree: int) -> Basis:
	var yaw := yaws[tree]
	var kind := kind_of(tree)
	if kind == Kind.SHRUB:
		var p := Vector2(places[tree].x, places[tree].z)
		return _lying(p, ground.vertex_of(p), sizes[tree], yaw)
	var basis := Basis(Vector3.UP, -yaw)
	# (No two alike, and always the same for the same tree)
	var lean := fposmod(yaw * 7.13, 1.0)
	if kind == Kind.SNAG:
		# Dead trees lean
		return basis * Basis(Vector3.RIGHT, lerpf(-0.14, 0.14, lean))
	if looks[tree] & BENT:
		# Bent by the storms at the treeline, all the same way
		return Basis(Vector3(TerrainScatter.LEE.y, 0.0, -TerrainScatter.LEE.x), lerpf(0.04, 0.16, lean)) * basis
	return basis


## A tree with all that is known about it, for whoever stands near it
func object_of(tree: int) -> TerrainScatter.ScatterObject:
	var obj := TerrainScatter.ScatterObject.new()
	obj.kind = kind_of(tree)
	obj.variant = variant_of(tree)
	obj.size = sizes[tree]
	obj.basis = basis_of(tree)
	obj.position = places[tree]
	obj.placed_height = _stood_at.get(tree, obj.position.y)
	obj.footprint = obj.size * ground.rings.half_width(obj.kind, obj.variant)
	if obj.kind != Kind.SHRUB:
		obj.footprint = minf(obj.footprint, TerrainScatter.MAX_BRANCHES)
		obj.collider_radius = trunk_radius(obj.size)
		obj.collider_height = snappedf(minf(obj.size, 6.0), 0.5)
	return obj


## The trees within radius (xz) of a point, in no order
func near(p: Vector2, radius: float) -> PackedInt32Array:
	var found := PackedInt32Array()
	if _first.is_empty():
		return found
	var low := (p - ground.origin - Vector2(radius, radius)) / ground.node_step
	var high := (p - ground.origin + Vector2(radius, radius)) / ground.node_step
	var limit := radius * radius
	for z in range(maxi(floori(low.y), 0), mini(floori(high.y), ground.nodes.y - 1) + 1):
		for x in range(maxi(floori(low.x), 0), mini(floori(high.x), ground.nodes.x - 1) + 1):
			var tree := _first[z * ground.nodes.x + x]
			while tree != NONE:
				var dx := places[tree].x - p.x
				var dz := places[tree].z - p.y
				if dx * dx + dz * dz <= limit:
					found.append(tree)
				tree = _next[tree]
	return found


## The trees at a node
func at_node(node: int) -> PackedInt32Array:
	var found := PackedInt32Array()
	var tree := _first[node]
	while tree != NONE:
		found.append(tree)
		tree = _next[tree]
	return found


# =============================================================================
# WHEN THE GROUND GOES DOWN
# =============================================================================

## A tree stands so far below where it stood at first (0 or less). True when
## that is somewhere else than it stands now.
func lower(tree: int, by: float) -> bool:
	var first: float = _stood_at.get(tree, places[tree].y)
	var place := Vector3(places[tree].x, first + by, places[tree].z)
	if place == places[tree]:
		return false
	places[tree] = place
	if by == 0.0:
		_stood_at.erase(tree)
	else:
		_stood_at[tree] = first
	return true


func get_lowered() -> Array:
	return _stood_at.keys()
