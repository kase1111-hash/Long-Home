extends SceneTree
## Headless checks for what is known of the ground after it has changed and round
## a place: a big edit that is spread over many frames leaves the ground that
## doing all of it at once leaves, and the cells and exit zones found round a
## place are the true ones. (How the ground is drawn: test_ground_mesh.gd)
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_ground.gd
##
## A "-s" script is compiled before the autoloads exist, so project classes
## are reached with load() and autoloads through /root (see smoke_goal.gd).

var _locator: Node
var _main: Node
var _failures: Array[String] = []
var _checks := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_locator = root.get_node_or_null("/root/ServiceLocator")
	if _locator == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	_main = (load("res://src/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)
	for _i in range(4):
		await process_frame

	_main._ensure_terrain_loaded("long_way_down")
	await process_frame
	var terrain: Object = _locator.get_service("TerrainService")
	_expect(not terrain.chunks.is_empty(), "the mountain is there")
	if terrain.chunks.is_empty():
		_finish("no terrain to look at")
		return

	# A script error ends a function early, and what it would have checked goes
	# unsaid: so each says at its very end that it got there
	_expect(_check_searches(terrain), "searches round a place: checked to the end")
	_expect(await _check_edit_in_parts(terrain), "an edit in parts: checked to the end")
	_finish("")


# =============================================================================
# CHANGED GROUND
# =============================================================================

## A big edit is spread over many frames, and only what lies round it is worked
## out anew: the ground comes out as if all of it were done at once
func _check_edit_in_parts(terrain: Object) -> bool:
	# A slab that leaves a bed, and its debris, over several seams
	var middle: Vector2i = terrain.vertex_key(Vector2(terrain.corridor[terrain.corridor.size() / 2].x, terrain.corridor[terrain.corridor.size() / 2].z))
	var deltas := {}
	for z in range(-40, 40):
		for x in range(-14, 15):
			deltas[middle + Vector2i(x, z)] = -0.9 if z < 0 else 0.03 * (15 - absi(x)) + 0.4 * float((x * 7 + z * 3) % 3)
	var debris := {}
	var beds := {}
	for key in deltas:
		if deltas[key] > 0.0:
			debris[key] = deltas[key]
		else:
			beds[key] = true

	var mountain: String = terrain.current_mountain
	terrain.load_terrain(mountain)
	await process_frame
	terrain.apply_height_deltas(deltas, debris, beds)
	var at_once := _ground_digest(terrain)
	for coords in terrain.chunks:
		terrain.chunks[coords].go_back_to(terrain.chunks[coords].Stage.NOTHING)
	_expect(_ground_digest(terrain) == at_once, "slopes and lists round an edit are those of the whole mountain analysed again")

	terrain.load_terrain(mountain)
	await process_frame
	var count: int = terrain.apply_height_deltas(deltas, debris, beds, "Test", true)
	var frames := 0
	while terrain.has_pending_meshes() and frames < 200:
		await process_frame
		frames += 1
	_expect(count == deltas.size() and frames > 5 and frames < 200, "the same edit takes %d frames when it may" % frames)
	_expect(_ground_digest(terrain) == at_once, "and leaves the same ground")

	terrain.load_terrain(mountain)
	await process_frame
	terrain.apply_height_deltas(deltas, debris, beds, "Test", true)
	_expect((terrain.get_changes()["heights"] as Dictionary).size() == deltas.size(), "a run set aside in the middle of it has all of it")
	return true


# =============================================================================
# SEARCHES
# =============================================================================

## The cells round a place and the nearest exit zone are those that asking
## every cell of the mountain gives: over a chunk, at its corner, off the map and
## where the nearest exit zone lies in the next chunk
func _check_searches(terrain: Object) -> bool:
	var all: Array[Object] = []
	var in_chunk := {}
	var side_cells: int = terrain.chunk_resolution
	for coords in terrain.chunks:
		in_chunk[coords] = []
		for i in range(side_cells * side_cells):
			var cell: Object = terrain.get_grid_cell(coords, i / side_cells, i % side_cells)
			all.append(cell)
			in_chunk[coords].append(cell)
	var side: float = terrain.chunk_size
	var corner: Vector3 = terrain.chunks[terrain.chunks.keys()[terrain.chunks.size() / 2]].world_origin
	var places := [
		[corner, 50.0], [corner + Vector3(0.5, 0.0, 0.5) * side, 50.0], [corner + Vector3(0.1, 0.0, 0.8) * side, 9.0],
		[terrain.corridor[terrain.corridor.size() / 2], 100.0], [all[0].position - Vector3(20.0, 0.0, 20.0), 50.0],
	]
	# Just outside a chunk that has exit zones, on either side of it
	for coords in terrain.chunks:
		var zones: Array = in_chunk[coords].filter(func(cell: Object) -> bool: return cell.is_exit_zone)
		if not zones.is_empty() and places.size() < 11:
			var zone: Vector3 = zones[0].position
			var edge: float = terrain.chunks[coords].world_origin.x
			places.append([Vector3(edge - 0.5, 0.0, zone.z), 50.0])
			places.append([Vector3(edge + side + 0.5, 0.0, zone.z), 50.0])
	var astray := 0
	var beyond := 0
	for place: Array in places:
		var at: Vector3 = place[0]
		at.y = terrain.get_height_at(at)
		var radius: float = place[1]
		var inside := {}
		var nearest := radius
		for cell in all:
			if cell.position.distance_squared_to(at) <= radius * radius:
				inside[cell.position] = true
			if cell.is_exit_zone:
				nearest = minf(nearest, cell.position.distance_to(at))
		var cells: Array = terrain.get_cells_in_radius(at, radius)
		var exit: Object = terrain.find_nearest_exit_zone(at, radius)
		if cells.size() != inside.size() or not cells.all(func(cell: Object) -> bool: return inside.has(cell.position)):
			astray += 1
		var zones := {}
		for zone: Vector4 in terrain.exit_zones_in_radius(at, radius):
			zones[Vector3(zone.x, zone.y, zone.z)] = zone.w
		for cell in cells:
			if cell.is_exit_zone and is_equal_approx(zones.get(cell.position, -1.0), cell.exit_zone_quality):
				zones.erase(cell.position)
		if not zones.is_empty():
			astray += 1
		if exit != null and terrain.get_chunk_at(exit.position) != terrain.get_chunk_at(at):
			beyond += 1
		if (exit != null) != (nearest < radius) or (exit != null and not is_equal_approx(exit.position.distance_to(at), nearest)):
			astray += 1
	_expect(astray == 0, "cells round a place and the nearest exit zone are the true ones (%d wrong)" % astray)
	_expect(beyond > 0, "some of those zones lie in the next chunk (%d)" % beyond)
	return true


## All that is known of the ground, as one number
func _ground_digest(terrain: Object) -> int:
	var known := []
	for coords in terrain.chunks:
		terrain.ensure_analysed(coords)
		var chunk: Object = terrain.chunks[coords]
		for list: PackedInt32Array in [chunk.cliffs, chunk.ropes, chunk.exits]:
			var sorted := list.duplicate()
			sorted.sort()
			known.append(hash(sorted))
		known.append(hash([chunk.gradients, chunk.curvatures, chunk.cliff_distances, chunk.nearest_cliffs, chunk.exit_rows]))
	known.append(hash([terrain.grid.heights, terrain.grid.surfaces]))
	return hash(known)


# =============================================================================
# HELPERS
# =============================================================================

func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_ground] ok: ", what)
	else:
		_failures.append(what)
		print("[test_ground] FAILED: ", what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	if _failures.is_empty():
		print("[test_ground] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_ground] FAIL: %d of %d checks" % [_failures.size(), _checks])
		for failure in _failures:
			print("[test_ground]   - ", failure)
		quit(1)
