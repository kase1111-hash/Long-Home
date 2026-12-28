class_name ScatterChunk
extends RefCounted
## All that stands and lies on one chunk near the climber: its trees and big
## blocks, which are known already (ScatterForest, ScatterLayout), and what is
## worked out only here: smaller boulders, stones, tufts and logs, with the
## colliders of all of them.
##
## It is made a little at a time (work) and asks nobody next door: the numbers it
## draws depend on the mountain and the chunk alone, and the colliders it adds lie
## inside its own edges. So the same things come back after it was dropped, and in
## whatever order the chunks are made.

const Kind := TerrainScatter.Kind

enum Stage { TREES, BLOCKS, PIECES, GROUND, VIEW, LITTER, SETTLE, COLLIDERS, BODIES, DRAWING, DONE }

## Chance per 2 x 2 m of a surface (index: GameEnums.SurfaceType) to hold a
## boulder, a handful of stones, and a tuft of grass or heather in a mild climate
const BOULDER_CHANCE: Array[float] = [0.0015, 0.0015, 0.0015, 0.0015, 0.0, 0.010, 0.010, 0.010, 0.022, 0.008, 0.006, 0.012]
const ROCK_CHANCE: Array[float] = [0.008, 0.008, 0.008, 0.008, 0.0, 0.035, 0.035, 0.035, 0.07, 0.025, 0.025, 0.04]
const TUFT_CHANCE: Array[float] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.05, 0.05, 0.05, 0.09, 0.2, 0.1, 0.05]
const WALL_ROCK_CHANCE := 0.03
const LOG_CHANCE := 0.006
## Under a cliff its rockfall adds up to this
const TALUS_BOULDER := 0.04
const TALUS_ROCK := 0.08
const TALUS_REACH := 30.0
## Tufts grow so much higher than the last trees (metres)
const TUFT_BELT := 70.0

## What the climber is to see beside the route, in squares SQUARES to a side of
## the chunk. How far from the line, and in each square there at least so many
## things, so many of them trees or with a collider, and so many as big as BIG
const SQUARES := 4
const VIEW := [[14.0, 12.0, 3.0, 0.2], [30.0, 7.0, 1.7, 0.5], [48.0, 3.6, 1.0, 0.35]]
const VIEW_ATTEMPTS := 6
const BIG := 1.8

## The chunk, counted from the north-western one
var square: Vector2i = Vector2i.ZERO
var stage: int = Stage.TREES
## Everything on it
var objects: Array[TerrainScatter.ScatterObject] = []
## How many of them stand on the chunk whether it is made or not: they come first
var known: int = 0
var collider_count: int = 0

var _scatter: TerrainScatter = null
var _ground: ScatterGround = null
var _area: Rect2 = Rect2()
var _first_vertex: int = 0
var _at: int = 0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _rooms: Array[ScatterRoom] = []
## The forest's dwarf shrubs, on which no stone comes to lie: middle, half width
var _shrubs: PackedVector3Array = PackedVector3Array()

## The colliders: one body for the blocks that hide what is behind them, one for
## all else
var _body: StaticBody3D = null
var _block_body: StaticBody3D = null

## What stands in each square of the view: things, standing, big
var _things: PackedInt32Array = PackedInt32Array()
var _standing: PackedInt32Array = PackedInt32Array()
var _big: PackedInt32Array = PackedInt32Array()


func _init(scatter: TerrainScatter, on: Vector2i) -> void:
	_scatter = scatter
	_ground = scatter.ground
	square = on
	_area = _ground.square_rect(square)
	_first_vertex = _ground.grid.first_vertex(square)
	_rooms = [scatter.room, ScatterRoom.new(_area.position, _area.size, 4.0)]
	for list: PackedInt32Array in [_things, _standing, _big]:
		list.resize(SQUARES * SQUARES)
	_begin_stage(Stage.TREES)


func is_done() -> bool:
	return stage == Stage.DONE


func _begin_stage(next: int) -> void:
	stage = next
	_at = 0
	_rng.seed = hash([_scatter.get_seed(), "chunk", next, square.x, square.y])


## Go on until this time (Time.get_ticks_usec). True when all is there.
func work(until: int) -> bool:
	while stage != Stage.DONE:
		if not _go_on():
			_begin_stage(stage + 1)
		if Time.get_ticks_usec() >= until:
			break
	return stage == Stage.DONE


## One small piece of the work of this stage. False when there is no more of it.
func _go_on() -> bool:
	_at += 1
	match stage:
		Stage.TREES:
			return _take_trees(_at - 1)
		Stage.BLOCKS:
			for block: TerrainScatter.ScatterObject in _scatter.layout.blocks.get(square, []):
				_add(block)
			known = objects.size()
		Stage.PIECES:
			var pieces: PackedFloat32Array = _scatter.layout.pieces.get(square, PackedFloat32Array())
			var n := (_at - 1) * ScatterLayout.PIECE
			if n >= pieces.size():
				return false
			_put(int(pieces[n]), Vector2(pieces[n + 1], pieces[n + 2]), pieces[n + 3], int(pieces[n + 4]))
			return true
		Stage.GROUND:
			_look_at_row(_at - 1)
			return _at * 2 < _ground.grid.chunk_resolution
		Stage.VIEW:
			return _ground.route.size() > 1 and _fill_view(_at - 1)
		Stage.LITTER:
			var sites: PackedVector3Array = _scatter.layout.litter.get(square, PackedVector3Array())
			if _at > sites.size():
				return false
			_rng.seed = hash([_scatter.get_seed(), int(sites[_at - 1].z), square.x, square.y])
			_put_litter(Vector2(sites[_at - 1].x, sites[_at - 1].y))
			return true
		Stage.SETTLE:
			# What came down before the chunk was made (the known ones have already)
			if _at == 1:
				_at = known + 1
			if _at > objects.size() or not _scatter.has_ground_changed(square):
				return false
			_scatter.settle(objects[_at - 1])
			return true
		Stage.COLLIDERS:
			if _at > objects.size():
				return false
			_add_collider(objects[_at - 1])
			return true
		Stage.BODIES:
			for body: StaticBody3D in [_body, _block_body]:
				if body != null and not body.is_inside_tree():
					_scatter.add_child(body)
					return true
		Stage.DRAWING:
			# One kind at a time
			var of_kind: Array[TerrainScatter.ScatterObject] = []
			for n in range(objects.size()):
				if objects[n].kind == _at - 1 and (n >= known or not objects[n].is_tree() and not ScatterRings.is_drawn_afar(objects[n])):
					of_kind.append(objects[n])
			_scatter.rings.add_chunk(square, of_kind)
			return _at < TerrainScatter.KIND_NAMES.size()
	return false


## Take everything away again
func drop() -> void:
	for body: StaticBody3D in [_body, _block_body]:
		if body != null:
			if body.is_inside_tree():
				_scatter.remove_child(body)
			body.queue_free()
	_body = null
	_block_body = null
	for n in range(mini(known, objects.size())):
		objects[n].shape_owner = -1
	_scatter.rings.drop_chunk(square)


## Bodies that never came into the world go with the chunk
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if is_instance_valid(_body) and _body.get_parent() == null:
			_body.free()
		if is_instance_valid(_block_body) and _block_body.get_parent() == null:
			_block_body.free()


# =============================================================================
# WHAT STANDS THERE
# =============================================================================

func _take_trees(batch: int) -> bool:
	var forest := _scatter.forest
	var chunk := square.y * _ground.grid.squares.x + square.x
	var from := forest.chunk_first[chunk] + batch * 8
	var to := forest.chunk_first[chunk + 1]
	for tree in range(from, mini(from + 8, to)):
		var obj := forest.object_of(tree)
		_add(obj)
		if obj.kind == Kind.SHRUB:
			_shrubs.append(Vector3(obj.position.x, obj.position.z, obj.size * 0.4))
	return from + 8 < to


func _add(obj: TerrainScatter.ScatterObject) -> void:
	objects.append(obj)
	var part := Vector2i((Vector2(obj.position.x, obj.position.z) - _area.position) / _area.size.x * float(SQUARES))
	part = part.clamp(Vector2i.ZERO, Vector2i.ONE * (SQUARES - 1))
	var n := part.y * SQUARES + part.x
	_things[n] += 1
	if obj.collider_radius > 0.0 or obj.is_tree():
		_standing[n] += 1
	if obj.size >= BIG and obj.kind != Kind.LOG:
		_big[n] += 1


func _put(kind: int, p: Vector2, size: float, heap: int = 0) -> bool:
	if kind == Kind.BOULDER or kind == Kind.ROCK:
		for shrub in _shrubs:
			if p.distance_squared_to(Vector2(shrub.x, shrub.y)) < shrub.z * shrub.z:
				return false
	var obj := _ground.make(kind, p, size, _rng, _rooms, _area, heap)
	if obj != null:
		_add(obj)
	return obj != null


func _put_log(p: Vector2) -> bool:
	var obj := _ground.make_log(p, _rng, _rooms, _area)
	if obj != null:
		_add(obj)
	return obj != null


## One row of the ground, 4 m wide: every other vertex speaks for itself and its
## neighbours
func _look_at_row(row: int) -> void:
	var count := _ground.grid.chunk_resolution / 2
	var first := _first_vertex + (row * 2 + _rng.randi_range(0, 1)) * _ground.width + _rng.randi_range(0, 1)
	_ground.read_surfaces(first, count)
	var tuft_climate := smoothstep(0.1, 0.7, _ground.warmth)
	for k in range(count):
		var i := first + k * 2
		var middle := _ground.origin + Vector2(i % _ground.width, i / _ground.width) * _ground.cell
		var node := _ground.node_of(middle)
		if _ground.node_ice[node] == 1:
			continue
		var surface := _ground.surface_of(i)
		var steep := _ground.slope_of(i)
		if steep > TerrainScatter.MAX_ROCK_SLOPE or surface == GameEnums.SurfaceType.ICE:
			continue
		var density := _ground.density_at(node) * 4.0
		var height := _ground.heights_at(i)
		var talus := _ground.talus_at(node, TALUS_REACH)
		var field := 0.4 + 1.2 * smoothstep(100.0, 175.0, float(_ground.fields[node]))
		var boulders := (BOULDER_CHANCE[surface] * field + TALUS_BOULDER * talus) * density
		var rocks := (ROCK_CHANCE[surface] * field + TALUS_ROCK * talus) * density
		var tufts := TUFT_CHANCE[surface] * tuft_climate * density if height < _ground.treeline + TUFT_BELT else 0.0
		var logs := 0.0
		if steep > TerrainScatter.MAX_BOULDER_SLOPE:
			boulders = 0.0
			tufts = 0.0
			rocks = 0.0 if ScatterGround.is_snow(surface) else WALL_ROCK_CHANCE * density
		elif steep < 28.0 and height < _ground.forest_edge_at(node) and _ground.stand_at(node) > 0.6:
			logs = LOG_CHANCE * density
		var expected := boulders + rocks + tufts + logs
		while expected > 0.0:
			var roll := _rng.randf()
			var p := middle + Vector2(_rng.randf_range(-0.48, 0.48), _rng.randf_range(-0.48, 0.48)) * _ground.cell
			if roll < expected:
				roll = _rng.randf() * (boulders + rocks + tufts + logs)
				if roll < boulders:
					_put(Kind.BOULDER, p, 0.6 + 2.4 * pow(_rng.randf(), 2.4) + 0.9 * talus * _rng.randf())
				elif roll < boulders + rocks:
					_put(Kind.ROCK, p, 0.45 + 0.85 * pow(_rng.randf(), 1.6))
				elif roll < boulders + rocks + tufts:
					_put(Kind.TUFT, p, _rng.randf_range(0.5, 1.15))
				else:
					_put_log(p)
			expected -= 1.0


# =============================================================================
# THE VIEW FROM THE ROUTE
# =============================================================================

## Where a square beside the route holds too little, put more there. One attempt
## at a time
func _fill_view(number: int) -> bool:
	var part := number / VIEW_ATTEMPTS
	if part >= SQUARES * SQUARES:
		return false
	var side := _area.size.x / float(SQUARES)
	var corner := _area.position + Vector2(part % SQUARES, part / SQUARES) * side
	var node := _ground.node_of(corner + Vector2.ONE * side * 0.5)
	for ring: Array in VIEW:
		if _ground.node_away[node] >= ring[0]:
			continue
		var density := clampf(_ground.density_at(node), 0.3, 1.4)
		var p := corner + Vector2(_rng.randf(), _rng.randf()) * side
		# Steep open snow is for sliding: little there that one could run into
		var is_steep := _ground.node_slopes[node] > 28.0 and _ground.node_heights[node] > _ground.snow_line()
		var luck := _rng.randf()
		if (float(_standing[part]) + luck < ring[2] * density * (0.4 if is_steep else 1.0)
				or float(_big[part]) + luck < ring[3] * density):
			_put_company(p, is_steep)
		elif float(_things[part]) + luck < ring[1] * density:
			_put_litter(p)
		else:
			break
		return true
	# (enough of everything there: on to the next)
	_at = (part + 1) * VIEW_ATTEMPTS
	return true


## Company for the walker beside the route, where no trees were planted: a block
## with its splinters, in the forest a boulder or a fallen tree
func _put_company(p: Vector2, is_steep: bool) -> void:
	var node := _ground.node_of(p)
	if _ground.node_heights[node] < _ground.forest_edge_at(node):
		if _rng.randf() < 0.3 and _put_log(p):
			return
		_put(Kind.BOULDER, p, 0.95 + 1.5 * pow(_rng.randf(), 1.5))
		return
	var size := 1.4 + 2.4 * pow(_rng.randf(), 1.5)
	if is_steep:
		size *= 0.8
	var heap := -(_at + 1)
	if not _put(Kind.BOULDER, p, size, heap):
		# Too steep or too tight for it: something smaller still fits
		_put(Kind.BOULDER, p, _rng.randf_range(0.9, 1.3))
		return
	var downhill := -_ground.grid.gradient(_ground.vertex_of(p)).normalized()
	for n in range(_rng.randi_range(2, 5)):
		var out := (Vector2.from_angle(_rng.randf() * TAU) + downhill * 0.6).normalized() * size * _rng.randf_range(0.5, 1.15)
		_put(Kind.BOULDER, p + out, size * _rng.randf_range(0.14, 0.42), heap)
	for n in range(_rng.randi_range(1, 4)):
		_put(Kind.ROCK, p + downhill * size * 0.7 + Vector2.from_angle(_rng.randf() * TAU) * size * 1.6 * sqrt(_rng.randf()), _rng.randf_range(0.4, 1.2))


## A handful of small things without a collider, strewn along a line of any
## direction: stones and knee-high blocks, or, up to a little above the trees,
## dwarf shrubs, heather and grass with a stone or two between them
func _put_litter(p: Vector2) -> void:
	var node := _ground.node_of(p)
	var grows := _ground.node_heights[node] < _ground.treeline + ScatterGround.SHRUB_BELT and _rng.randf() < lerpf(0.2, 0.6, _ground.warmth)
	var spread := Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(0.8, 2.8)
	var across := spread.orthogonal() * _rng.randf_range(0.25, 0.8)
	for n in range(_rng.randi_range(3, 9)):
		var at := p
		if n > 0:
			at += spread * (_rng.randf() - _rng.randf()) * 1.5 + across * (_rng.randf() - _rng.randf()) * 1.5
		var pick := _rng.randf()
		if grows and pick < 0.42:
			_put(Kind.SHRUB, at, _rng.randf_range(0.35, 0.95))
		elif grows and pick < 0.42 + 0.4 * _ground.warmth:
			_put(Kind.TUFT, at, _rng.randf_range(0.5, 1.1))
		elif pick < 0.72:
			_put(Kind.ROCK, at, 0.45 + 0.9 * pow(_rng.randf(), 1.5))
		else:
			_put(Kind.BOULDER, at, _rng.randf_range(0.45, TerrainScatter.MIN_COLLIDER_BOULDER - 0.01))


# =============================================================================
# COLLIDERS
# =============================================================================

func _add_collider(obj: TerrainScatter.ScatterObject) -> void:
	if obj.collider_radius <= 0.0:
		return
	var body := _block_body if obj.hides_climber() else _body
	if body == null:
		var is_block := obj.hides_climber()
		body = StaticBody3D.new()
		# (two chunks may not give their bodies one name)
		body.name = "%s_%d_%d" % ["ScatterBlocks" if is_block else "ScatterColliders", square.x, square.y]
		body.collision_layer = TerrainScatter.OBSTACLE_LAYER | (TerrainScatter.TERRAIN_LAYER if is_block else 0)
		body.collision_mask = 0
		body.add_to_group("scatter_obstacle")
		if is_block:
			_block_body = body
		else:
			_body = body
	obj.shape_owner = body.create_shape_owner(obj)
	seat_collider(obj)
	for shape in _scatter.shapes_of(obj):
		body.shape_owner_add_shape(obj.shape_owner, shape)
	collider_count += 1


## Put an object's collider where the object is
func seat_collider(obj: TerrainScatter.ScatterObject) -> void:
	if obj.shape_owner < 0:
		return
	var body := _block_body if obj.hides_climber() else _body
	var place := Transform3D(obj.basis, obj.position)
	if not obj.is_shaped():
		# Cylinders stand upright, they and boxes have their middle in the middle
		place = Transform3D(obj.basis if obj.kind == Kind.LOG else Basis.IDENTITY, obj.position + Vector3(0.0, obj.collider_height * 0.5, 0.0))
	body.shape_owner_set_transform(obj.shape_owner, place)
