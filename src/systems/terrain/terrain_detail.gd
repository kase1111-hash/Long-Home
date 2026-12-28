class_name TerrainDetail
extends RefCounted
## Decides which part of the mountain gets its detail next, and how long that
## may take in each frame. Everything fine (exact surfaces and cliffs, the 2 m
## meshes, stones and tufts, the colliders of trees) exists only near the
## climber; this is the one place where such work is started, for
## TerrainService and on behalf of the ground and the scatter it owns.
##
## A chunk is made in this order: what is known about its own ground
## (TerrainChunk) and about the surfaces round it, its ground (generator), what
## lies and grows on it (scatter). Both builders have the same functions:
## detail_step(coords, budget_us) -> bool, has_detail(coords) and
## drop_detail(coords); one without them is taken to have everything already.

# =============================================================================
# CONFIGURATION
# =============================================================================

## Time for all of it in one frame while the climber moves, and while they stand
## still (microseconds)
const BUDGET_USEC := 1500
const RESTING_BUDGET_USEC := 4000
## Slower than this is standing still (metres a second)
const RESTING_SPEED := 0.5
## A step shorter than this is not worth beginning (microseconds)
const LEAST_USEC := 150

## Detail reaches this far round the place where the climber will be in a few
## seconds (metres, to the nearest edge of a chunk). It is made nearest first,
## and dropped again when it is a chunk further away than this. The ground is
## worked out for one chunk more, so that it is known before the meshes come.
const RADIUS := 224.0
const LOOK_AHEAD := 3.0
## (Whoever falls faster than this does not outrun the detail for long)
const LOOK_AHEAD_MAX := 120.0
## The order is thought over again after so many metres
const RETHINK := 12.0

## Somebody who is further away than this from one frame to the next has been put
## there: they get the ground under them at once (metres)
const JUMP := 30.0
const JUMP_RADIUS := 40.0

## Whoever calls set_focus is followed for this long after the last call, then
## the climber again (seconds)
const FOLLOW := 0.5

## A time that never comes (Time.get_ticks_usec)
const NEVER := 1 << 62

# =============================================================================
# STATE
# =============================================================================

var service: TerrainService = null

## Where the climber is and where they are going, seen from above
var _place: Vector2 = Vector2.INF
var _ahead: Vector2 = Vector2.INF
var _speed: float = 0.0
var _followed_until: int = 0
## Nobody has set out on this mountain yet (wait_at)
var _is_waiting: bool = false

## Chunks to be made, nearest first, and to be known about only; how far down
## the list all is done; and where the climber was going when it was made
var _queue: Array[Vector2i] = []
var _with_meshes: int = 0
var _next: int = 0
var _thought_at: Vector2 = Vector2.INF

## Chunks whose detail has been begun, of these the finished ones, and those that
## are out of reach by now
var _begun: Dictionary = {}
var _ready: Dictionary = {}
var _to_drop: Array[Vector2i] = []

## How long the last frame's work took (microseconds)
var last_usec: int = 0


# =============================================================================
# WHERE
# =============================================================================

## A new mountain: nothing is there yet
func forget() -> void:
	_begun.clear()
	_ready.clear()
	_to_drop.clear()
	_queue.clear()
	_next = 0
	_thought_at = Vector2.INF
	_place = Vector2.INF
	_ahead = Vector2.INF


func set_focus(position: Vector3, velocity: Vector3) -> void:
	_followed_until = Time.get_ticks_msec() + int(FOLLOW * 1000.0)
	_look_at(position, velocity)


## A fresh mountain, on which somebody will set out from here before long: get
## this place ready, without haste. (The climber of the last run is still about,
## asleep where that ended, on this mountain or another one: it is not for them.)
func wait_at(position: Vector3) -> void:
	_place = Vector2(position.x, position.z)
	_ahead = _place
	_speed = 0.0
	_is_waiting = true


func _look_at(position: Vector3, velocity: Vector3) -> void:
	var place := Vector2(position.x, position.z)
	var way := Vector2(velocity.x, velocity.z)
	var jumped := _place != Vector2.INF and place.distance_to(_place) > JUMP
	_place = place
	_speed = way.length()
	_ahead = place + (way * LOOK_AHEAD).limit_length(LOOK_AHEAD_MAX)
	if jumped:
		ensure_area(position, JUMP_RADIUS)


## The ground has changed somewhere: go through the list again
func look_again() -> void:
	_next = 0


## A builder has begun anew: what it had made has to be made again
func lost_detail() -> void:
	_next = 0
	for coords: Vector2i in _ready.keys():
		if not has_detail(coords):
			_ready.erase(coords)
			service.chunk_dropped.emit(coords)


# =============================================================================
# THE WORK
# =============================================================================

## Go on for one frame
func work() -> void:
	var started := Time.get_ticks_usec()
	_follow_climber()
	if _place == Vector2.INF:
		return
	if _thought_at == Vector2.INF or _thought_at.distance_to(_ahead) > RETHINK:
		_think()
	if not _to_drop.is_empty():
		_drop(_to_drop.pop_back())
	var until := started + (RESTING_BUDGET_USEC if _speed < RESTING_SPEED else BUDGET_USEC)
	while _next < _queue.size():
		if not _make(_queue[_next], _next < _with_meshes, until):
			break
		_next += 1
		if Time.get_ticks_usec() + LEAST_USEC >= until:
			break
	if _next >= _queue.size() and service.overview.has_cliffs_to_measure():
		service.overview.measure_cliffs(until)
	last_usec = Time.get_ticks_usec() - started


func _follow_climber() -> void:
	if Time.get_ticks_msec() < _followed_until:
		return
	var climber := ServiceLocator.get_service("PlayerController") as Node3D
	if climber == null or not climber.is_inside_tree() or (_is_waiting and not climber.can_process()):
		return
	_is_waiting = false
	var body := climber as CharacterBody3D
	_look_at(climber.global_position, body.velocity if body != null else Vector3.ZERO)


## Which chunks are wanted: those round the place ahead, the nearest to the
## climber or to that place first
func _think() -> void:
	_thought_at = _ahead
	_next = 0
	_queue.clear()
	var ahead := Vector3(_ahead.x, 0.0, _ahead.y)
	var here := Vector3(_place.x, 0.0, _place.y)
	var known := RADIUS + service.chunk_size
	var middle := service.chunk_coords_at(ahead)
	var reach := ceili(known / service.chunk_size)
	# As one number each: metres, then the place in the list of those found
	var found: Array[Vector2i] = []
	var near := PackedInt64Array()
	var far := PackedInt64Array()
	for z in range(middle.y - reach, middle.y + reach + 1):
		for x in range(middle.x - reach, middle.x + reach + 1):
			var chunk: TerrainChunk = service.chunks.get(Vector2i(x, z))
			if chunk == null:
				continue
			var away := chunk.distance_from_above(ahead)
			if away >= known:
				continue
			var order := int(minf(away, chunk.distance_from_above(here)) * 16.0) * 65536 + found.size()
			found.append(chunk.chunk_coords)
			if away < RADIUS:
				near.append(order)
			else:
				far.append(order)
	near.sort()
	far.sort()
	_with_meshes = near.size()
	for order in near:
		_queue.append(found[order % 65536])
	for order in far:
		_queue.append(found[order % 65536])

	_to_drop.clear()
	for coords: Vector2i in _begun:
		if (service.chunks[coords] as TerrainChunk).distance_from_above(ahead) >= known:
			_to_drop.append(coords)


## Take the detail from a chunk that is out of reach
func _drop(coords: Vector2i) -> void:
	for builder in _builders():
		builder.call("drop_detail", coords)
	_begun.erase(coords)
	if _ready.erase(coords):
		service.chunk_dropped.emit(coords)


## Go on with a chunk until this time. True when there is nothing left to do on it.
func _make(coords: Vector2i, with_meshes: bool, until: int) -> bool:
	var chunks := service.chunks
	var classifier := service.surface_classifier
	if not TerrainChunk.work_on(chunks, coords, TerrainChunk.Stage.ALL, classifier, until):
		return false
	if not with_meshes or _ready.has(coords) or not chunks.has(coords):
		return true
	var builders := _builders()
	if builders.is_empty():
		return true
	# At its edges a mesh shows the ground of its neighbours too
	for z in range(coords.y - 1, coords.y + 2):
		for x in range(coords.x - 1, coords.x + 2):
			if not TerrainChunk.work_on(chunks, Vector2i(x, z), TerrainChunk.Stage.SURFACES, classifier, until):
				return false
	_begun[coords] = true
	for builder in builders:
		if builder.call("has_detail", coords):
			continue
		var left := until - Time.get_ticks_usec()
		if left < LEAST_USEC:
			return false
		if not builder.call("detail_step", coords, left):
			return false
	_ready[coords] = true
	service.chunk_ready.emit(coords)
	return true


## The builders that make their detail chunk by chunk
func _builders() -> Array[Object]:
	var able: Array[Object] = []
	for builder: Object in [service.generator, service.scatter]:
		if builder != null and builder.has_method("detail_step"):
			able.append(builder)
	return able


## Has the ground there all its detail?
func has_detail(coords: Vector2i) -> bool:
	if not service.chunks.has(coords):
		return false
	for builder in _builders():
		if not builder.call("has_detail", coords):
			return false
	return true


## All detail within radius of a place, until this time. True when it is there.
func make_area(position: Vector3, radius: float, until: int) -> bool:
	var reach := ceili(radius / service.chunk_size)
	var middle := service.chunk_coords_at(position)
	for ring in range(reach + 1):
		for z in range(middle.y - ring, middle.y + ring + 1):
			for x in range(middle.x - ring, middle.x + ring + 1, 1 if absi(z - middle.y) == ring else 2 * ring):
				var chunk: TerrainChunk = service.chunks.get(Vector2i(x, z))
				if chunk == null or chunk.distance_from_above(position) > radius:
					continue
				while not _make(chunk.chunk_coords, true, until):
					if Time.get_ticks_usec() >= until:
						return false
	return true


func ensure_area(position: Vector3, radius: float) -> void:
	_place = Vector2(position.x, position.z)
	_ahead = _place
	make_area(position, radius, NEVER)
