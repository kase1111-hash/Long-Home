extends SceneTree
## Headless checks for what lies round the mountain: that the flanks begin at
## the rim of the terrain without a gap or a step, that there is ground wherever
## one looks down, that real ranges with gaps between them stand round it and
## never on it, that the valleys beside a long mountain fall along with it, that
## the same mountain always gets the same land and another one another, that
## height edits at the rim and mountains from height files work, that it fades
## and takes its haze from the weather and the hour, and what it costs.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_surroundings.gd
##
## A "-s" script is compiled before the autoloads exist, so project classes
## are reached with load() and autoloads through /root (see smoke_goal.gd).

const MOUNTAINS: Array[String] = ["knife_edge", "north_face", "the_couloir", "storm_peak", "long_way_down"]
const LAND_SHADER := "res://src/systems/environment/horizon_ground.gdshader"

## Drawn at one time, wherever one stands and all round
const MOST_TRIANGLES := 60000
const MOST_DRAWS := 24
const MOST_READS := 4
const MOST_BUILD_MS := 300
const MOST_EDIT_MS := 2.8
## What _time_sums() takes on the machine the milliseconds are meant for
const SUMS_MS := 10.0

## The cameras of the climber and of the drone see this far
const FAR_PLANE := 6000.0

## Heights must agree to this (metres)
const EXACT := 0.002

## A height file for a mountain that no generator made: written by this test
const DEM_PATH := "user://test_surroundings/"
const DEM_ID := "test_height_file"
const DEM_FROM := Vector2(100.0, -260.0)
const DEM_SIZE := Vector2(384.0, 256.0)

## Bodies of the surroundings, for rays, lie on a layer of their own
const RAY_LAYER := 1 << 25

var _enums: Node
var _locator: Node
var _main: Node
var _terrain: Object
var _visuals: Object
var _horizon: Node3D
var _failures: Array[String] = []
var _checks := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	if _enums == null or _locator == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	_main = (load("res://src/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)
	for _i in range(4):
		await process_frame

	var prints := {}
	for id in MOUNTAINS:
		_main._ensure_terrain_loaded(id)
		if _locator.get_service("EnvironmentService") == null:
			# As main.gd does when a run begins, only without a climber
			var environment: Node = (load("res://src/systems/environment/environment_service.gd") as GDScript).new()
			environment.name = "EnvironmentService"
			_main.world.add_child(environment)
		await process_frame
		_terrain = _locator.get_service("TerrainService")
		_visuals = _locator.get_service("EnvironmentService").visuals
		_horizon = _visuals.horizon if _visuals != null else null
		if _horizon == null or _terrain.current_mountain != id:
			_finish("%s: nothing lies round the mountain" % id)
			return
		# A script error ends a function early, and what it would have checked
		# goes unsaid: so each says at its very end that it got there
		_expect(_check_rim(id), "%s, rim: checked to the end" % id)
		_expect(_check_ranges(id), "%s, ranges: checked to the end" % id)
		_expect(_check_valley(id), "%s, valley: checked to the end" % id)
		_expect(_check_left_out(id), "%s, what is left out: checked to the end" % id)
		_expect(_check_costs(id), "%s, costs: checked to the end" % id)
		_expect(_check_trees(id), "%s, trees: checked to the end" % id)
		_expect(await _check_rays(id), "%s, rays: checked to the end" % id)
		prints[id] = _fingerprint()
		print("[test_surroundings] %s has the fingerprint %d (rounded to 5 cm: %d)" % [id, prints[id], _fingerprint(0.05)])

	_expect(_check_shader(), "shader: checked to the end")
	_expect(_check_sight(), "sight: checked to the end")
	_expect(await _check_weather(), "weather: checked to the end")
	_expect(_check_sky(), "sky: checked to the end")
	_expect(_check_sun_detail(), "sun's shadow: checked to the end")
	_expect(await _check_height_edits(), "height edits: checked to the end")
	_expect(await _check_rebuilding(prints), "rebuilding: checked to the end")
	_expect(await _check_height_file(), "height file: checked to the end")
	_finish("")


# =============================================================================
# THE RIM
# =============================================================================

## Vertex for vertex the flanks take over from the finest mesh of the terrain,
## and in look too; under the coarser meshes hangs an apron deep enough
func _check_rim(id: String) -> bool:
	var generator: Object = _terrain.generator
	var low := Vector2(INF, INF)
	var high := -low
	for coords in _terrain.chunks:
		var origin: Vector3 = _terrain.chunks[coords].world_origin
		low = Vector2(minf(low.x, origin.x), minf(low.y, origin.z))
		high = Vector2(maxf(high.x, origin.x + _terrain.chunk_size), maxf(high.y, origin.z + _terrain.chunk_size))

	# The flank: its top and its bottom on the rim, its look, and its triangles
	var top := {}
	var bottom := {}
	var look := {}
	var joined := {}
	var inside := 0
	for flank in _named("Flank"):
		_expect(flank.material_override == generator.terrain_material and generator.terrain_material != null, "%s: %s wears the ground of the mountain" % [id, flank.name])
		var arrays: Array = flank.mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for i in range(vertices.size()):
			var v := vertices[i]
			if v.x > low.x + 0.01 and v.x < high.x - 0.01 and v.z > low.y + 0.01 and v.z < high.y - 0.01:
				inside += 1
			if not _on_edge(v, low, high):
				continue
			var key := _key(v)
			if not top.has(key) or v.y > top[key]:
				top[key] = v.y
				look[key] = [arrays[Mesh.ARRAY_COLOR][i], arrays[Mesh.ARRAY_TEX_UV][i], arrays[Mesh.ARRAY_NORMAL][i]]
			bottom[key] = minf(bottom.get(key, INF), v.y)
		# Which neighbours on the rim share a triangle that reaches outwards
		for t in range(0, indices.size(), 3):
			for e in range(3):
				var a := vertices[indices[t + e]]
				var b := vertices[indices[t + (e + 1) % 3]]
				var c := vertices[indices[t + (e + 2) % 3]]
				if _on_edge(a, low, high) and _on_edge(b, low, high) and not _on_edge(c, low, high) and a.y >= top[_key(a)] - EXACT and b.y >= top[_key(b)] - EXACT:
					joined[[_key(a), _key(b)]] = true
					joined[[_key(b), _key(a)]] = true
	_expect(inside == 0, "%s: the flanks stay outside the terrain (%d vertices inside)" % [id, inside])

	# The terrain, as it is drawn close by and from afar: the finest mesh where the
	# climber can come to it, and every coarser one there is
	for coords: Vector2i in _terrain.chunks:
		if _touches_rim(coords):
			_terrain.ensure_analysed(coords)
			for beside in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(-1, -1)]:
				if _terrain.chunks.has(coords + beside):
					_terrain.ensure_analysed(coords + beside)
			generator.detail_step(coords, 1 << 62)
	var worst := 0.0
	var missing := 0
	var count := 0
	var odd_looks := 0
	var odd_normals := 0
	var open := 0
	var short := 0
	var levels := {}
	for tiles: Dictionary in generator._tiles:
		for tile: Object in tiles.values():
			var corner: Vector3 = Vector3(low.x, 0.0, low.y) + Vector3(tile.area.position.x, 0.0, tile.area.position.y) * _terrain.chunk_size
			for level: int in tile.meshes:
				var shape: Vector2i = tile.area.size * _terrain.chunk_resolution / (1 << level)
				var row := shape.x + 1
				var arrays: Array = []
				for side in range(4):
					# (Only a side of the tile that lies on a side of the mountain)
					var is_outer: bool = [corner.z < low.y + 0.01, corner.z + tile.area.size.y * _terrain.chunk_size > high.y - 0.01, corner.x < low.x + 0.01, corner.x + tile.area.size.x * _terrain.chunk_size > high.x - 0.01][side]
					if not is_outer:
						continue
					if arrays.is_empty():
						arrays = tile.meshes[level].surface_get_arrays(0)
					levels[level] = true
					var before := Vector3.INF
					for i in range((shape.x if side < 2 else shape.y) + 1):
						var at: int = [i, shape.y * row + i, i * row, i * row + shape.x][side]
						var v: Vector3 = corner + arrays[Mesh.ARRAY_VERTEX][at]
						var key := _key(v)
						if not top.has(key):
							missing += 1
							continue
						if level == 0:
							count += 1
							worst = maxf(worst, absf(v.y - top[key]))
							var seen: Array = look[key]
							if not _near(seen[0], arrays[Mesh.ARRAY_COLOR][at]) or seen[1].distance_to(arrays[Mesh.ARRAY_TEX_UV][at]) > 0.01:
								odd_looks += 1
							if seen[2].dot(arrays[Mesh.ARRAY_NORMAL][at]) < 0.995:
								odd_normals += 1
							if before.is_finite() and not joined.has([_key(before), key]):
								open += 1
						elif before.is_finite():
							# Between two vertices of the coarser mesh its edge runs
							# straight: the apron reaches below it everywhere
							var steps := 1 << level
							for s in range(1, steps + 1):
								var on_line := before.lerp(v, float(s) / steps)
								if bottom.get(_key(on_line), INF) > on_line.y - 1.0:
									short += 1
						before = v
	_expect(count >= 4 * roundi((high.x - low.x + high.y - low.y) * 0.5 / _terrain.grid.cell_size) and levels.size() >= 5, "%s: the whole rim was looked at (%d vertices, levels %s)" % [id, count, levels.keys()])
	_expect(missing == 0 and worst <= EXACT, "%s: the flanks begin exactly at the rim (%.4f m at worst, %d vertices without a partner)" % [id, worst, missing])
	_expect(open == 0, "%s: slopes lead away from every metre of the rim (%d gaps)" % [id, open])
	_expect(short == 0, "%s: an apron closes the gap below the coarser meshes (%d places too short)" % [id, short])
	_expect(odd_looks == 0, "%s: at the rim the flanks show the ground of the terrain (%d differ)" % [id, odd_looks])
	_expect(odd_normals == 0, "%s: at the rim the flanks catch the light like the terrain (%d differ)" % [id, odd_normals])
	_check_far_flanks(id, top, low, high)
	return true


func _touches_rim(coords: Vector2i) -> bool:
	var place: Vector2i = coords - _terrain.first_chunk
	return place.x == 0 or place.y == 0 or place.x == _terrain.chunk_count.x - 1 or place.y == _terrain.chunk_count.y - 1


## From afar each piece of the flanks is drawn by a coarser mesh, which has to be
## the same piece: one of the two is drawn at any distance, never both, and beside
## a fine one no gap opens. (Between two vertices on the rim it cuts the corner:
## how far it may be below the terrain is what the terrain's own aprons hide)
func _check_far_flanks(id: String, top: Dictionary, low: Vector2, high: Vector2) -> void:
	var fine := _named("Flank")
	var far := _named("FarFlank")
	var unlike := 0
	var lower := 0.0
	var ends := {}
	for i in range(mini(fine.size(), far.size())):
		if far[i].visibility_range_begin <= 0.0 or far[i].visibility_range_begin != fine[i].visibility_range_end or fine[i].visibility_range_begin != 0.0 or far[i].visibility_range_end != 0.0 or fine[i].custom_aabb != far[i].custom_aabb:
			unlike += 1
		if not far[i].custom_aabb.encloses(far[i].mesh.get_aabb()) or not fine[i].custom_aabb.encloses(fine[i].mesh.get_aabb()):
			unlike += 1
		if far[i].material_override != fine[i].material_override:
			unlike += 1
		var points := {}
		for v: Vector3 in fine[i].mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
			points[v] = true
		var on_rim := PackedVector3Array()
		for v: Vector3 in far[i].mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
			if not points.has(v):
				unlike += 1
			if _on_edge(v, low, high) and v.y >= top[_key(v)] - EXACT:
				on_rim.append(v)
		for side: Vector3 in [on_rim[0], on_rim[-1]]:
			ends[_key(side)] = ends.get(_key(side), 0) + 1
		for k in range(on_rim.size() - 1):
			var steps := roundi(on_rim[k].distance_to(on_rim[k + 1] * Vector3(1.0, 0.0, 1.0) + Vector3(0.0, on_rim[k].y, 0.0)) / _terrain.grid.cell_size)
			for step in range(steps):
				var on_line := on_rim[k].lerp(on_rim[k + 1], float(step) / steps)
				lower = maxf(lower, top[_key(on_line)] - on_line.y)
	_expect(fine.size() >= 4 and far.size() == fine.size() and unlike == 0, "%s: each of the %d pieces of the flanks has its like for afar (%d are not alike)" % [id, fine.size(), unlike])
	_expect(ends.size() == fine.size() and ends.values().min() == 2, "%s: together they go all round" % id)
	_expect(lower < _terrain.generator.SKIRTS[2], "%s: at the rim they lie no further below it than an apron reaches (%.1f m)" % [id, lower])


func _on_edge(v: Vector3, low: Vector2, high: Vector2) -> bool:
	if v.x < low.x - 0.01 or v.x > high.x + 0.01 or v.z < low.y - 0.01 or v.z > high.y + 0.01:
		return false
	return absf(v.x - low.x) < 0.01 or absf(v.x - high.x) < 0.01 or absf(v.z - low.y) < 0.01 or absf(v.z - high.y) < 0.01


func _key(v: Vector3) -> Vector2i:
	return Vector2i(roundi(v.x * 10.0), roundi(v.z * 10.0))


# =============================================================================
# THE LAND
# =============================================================================

## From the summit, half way down and at base camp one sees down to a valley and
## up to peaks, with gaps between them
func _check_ranges(id: String) -> bool:
	var arrays: Array = _named("Land")[0].mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var shares := [0, 0, 0]
	for i in range(vertices.size()):
		for kind in range(3):
			# (The curtain of haze is known by its normals)
			if normals[i].y >= 0.0 and arrays[Mesh.ARRAY_COLOR][i][kind] > 0.6:
				shares[kind] += 1
	_expect(shares.min() > 20, "%s: there are faces of rock, glaciers and forests %s" % [id, str(shares)])

	var eyes := {"summit": _terrain.start_position, "camp": _terrain.goal_position}
	eyes["half way"] = _terrain.corridor[_terrain.corridor.size() / 2] if not _terrain.corridor.is_empty() else (_terrain.start_position + _terrain.goal_position) * 0.5
	for place: String in eyes:
		var eye: Vector3 = eyes[place] + Vector3.UP * 2.0
		var skyline := PackedFloat32Array()
		skyline.resize(72)
		skyline.fill(-INF)
		var floor_y := INF
		for i in range(vertices.size()):
			var way := Vector2(vertices[i].x - eye.x, vertices[i].z - eye.z)
			if normals[i].y < 0.0 or way.length() > FAR_PLANE:
				continue
			if way.length() < 2500.0:
				floor_y = minf(floor_y, vertices[i].y)
			var sector := posmod(int(floorf(way.angle() / TAU * skyline.size())), skyline.size())
			skyline[sector] = maxf(skyline[sector], rad_to_deg(atan2(vertices[i].y - eye.y, way.length())))
		var high := 0
		var low := 0
		var turns := 0
		var highest := -INF
		for i in range(skyline.size()):
			high += 1 if skyline[i] > 3.0 else 0
			low += 1 if skyline[i] < (1.0 if place == "summit" else 6.0) else 0
			highest = maxf(highest, skyline[i])
			if skyline[i] > skyline[i - 1] and skyline[i] >= skyline[(i + 1) % skyline.size()]:
				turns += 1
		_expect(floor_y < eye.y - 200.0, "%s, %s: it goes down to a valley (%.0f m)" % [id, place, eye.y - floor_y])
		_expect(high >= 14 and highest < 40.0, "%s, %s: peaks stand above it (%d of 72 directions, up to %.0f degrees)" % [id, place, high, highest])
		_expect(low >= (3 if place == "camp" else 5), "%s, %s: and between them one looks far out (%d of 72 directions)" % [id, place, low])
		_expect(turns >= 8, "%s, %s: the skyline goes up and down (%d tops)" % [id, place, turns])
	return true


## Beside the mountain lie valleys, all along it and as far below each part of it;
## the massifs keep their distance, and none of the land reaches onto the mountain
func _check_valley(id: String) -> bool:
	var grid: Object = _terrain.grid
	var size: Vector2 = grid.extent()
	var middle: Vector2 = grid.origin + size * 0.5
	var land: Array = _named("Land")[0].mesh.surface_get_arrays(0)
	var parts := maxi(int(maxf(size.x, size.y) / 256.0), 1)
	var is_long := size.y >= size.x
	var floors := PackedFloat32Array()
	var levels := PackedFloat32Array()
	floors.resize(parts)
	floors.fill(INF)
	levels.resize(parts)
	var above := 0
	var inside := 0
	for i in range(land[Mesh.ARRAY_VERTEX].size()):
		var v: Vector3 = land[Mesh.ARRAY_VERTEX][i]
		if land[Mesh.ARRAY_NORMAL][i].y < 0.0:
			continue
		var way := (Vector2(v.x, v.z) - middle).abs() - size * 0.5
		if way.x < 0.0 and way.y < 0.0:
			inside += 1
		var across := way.x if is_long else way.y
		var along: float = (v.z - grid.origin.y) / size.y if is_long else (v.x - grid.origin.x) / size.x
		if along < 0.0 or along >= 1.0 or across > 1100.0:
			continue
		floors[int(along * parts)] = minf(floors[int(along * parts)], v.y)
		# A stone's throw from the rim nothing is higher than the mountain there
		if across < 250.0:
			var beside := Vector3(clampf(v.x, grid.origin.x, grid.origin.x + size.x - 4.0), 0.0, clampf(v.z, grid.origin.y, grid.origin.y + size.y - 4.0))
			if v.y > _terrain.get_height_at(beside) + 60.0:
				above += 1
	var shallow := INF
	var deep := -INF
	for k in range(parts):
		var sum := 0.0
		var from: Vector2 = grid.origin + (Vector2(0.0, size.y) if is_long else Vector2(size.x, 0.0)) * ((k + 0.5) / parts)
		var over: Vector2 = Vector2(size.x - 4.0, 0.0) if is_long else Vector2(0.0, size.y - 4.0)
		for side: Vector2 in [from, from + over]:
			sum += _terrain.get_height_at(Vector3(side.x, 0.0, side.y))
		levels[k] = sum * 0.5
		shallow = minf(shallow, levels[k] - floors[k])
		deep = maxf(deep, levels[k] - floors[k])
	_expect(inside == 0 and above == 0, "%s: none of the land lies on the mountain nor towers over its edge (%d vertices inside, %d too high)" % [id, inside, above])
	_expect(shallow > 150.0 and deep < 1300.0, "%s: valleys go down on both sides all along it (%.0f to %.0f m)" % [id, shallow, deep])
	if parts > 4:
		var fall := levels[0] - levels[parts - 1]
		var floor_fall := (floors[0] - floors[parts - 1]) * signf(fall)
		_expect(floor_fall > absf(fall) * 0.4, "%s: and fall along with it (%.0f m, the mountain %.0f)" % [id, floor_fall, absf(fall)])
	var nearest := INF
	for peak: Object in _horizon._peaks:
		var way: Vector2 = (Vector2(peak.x, peak.z) - middle).abs() - size * 0.5
		nearest = minf(nearest, Vector2(maxf(way.x, 0.0), maxf(way.y, 0.0)).length())
	_expect(_horizon._peaks.size() >= 15 and nearest > 700.0, "%s: %d massifs keep their distance (%.0f m)" % [id, _horizon._peaks.size(), nearest])
	return true


## Slopes that turn their backs on every eye are not in the mesh: none of them
## may show its face to a drone that hovers beyond the rim
func _check_left_out(id: String) -> bool:
	var arrays: Array = _named("Land")[0].mesh.surface_get_arrays(0)
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var drawn := {}
	for t in range(0, indices.size(), 3):
		drawn[Vector3i(indices[t], indices[t + 1], indices[t + 2])] = true
	var eyes := PackedVector3Array()
	var low: Vector3 = _terrain.terrain_bounds_min
	var high: Vector3 = _terrain.terrain_bounds_max
	for i in range(-4, 5):
		for side in [-1.0, 1.0]:
			var along := Vector3(low.x + (high.x - 3.0 - low.x) * (i + 4) / 8.0, 0.0, (low.z + 1.0 if side < 0.0 else high.z - 3.0))
			eyes.append(Vector3(along.x, _terrain.get_height_at(along) + 20.0, along.z + 40.0 * side))
			along = Vector3((low.x + 1.0 if side < 0.0 else high.x - 3.0), 0.0, low.z + (high.z - 3.0 - low.z) * (i + 4) / 8.0)
			eyes.append(Vector3(along.x + 40.0 * side, _terrain.get_height_at(along) + 20.0, along.z))
	var width: int = _horizon._row_slots[_horizon.FLANK_ROWS.size() - 1].size()
	var left_out := 0
	var missed := 0
	for a in range(v.size() - 2 * width):
		if a % width == width - 1:
			continue
		var b := a + width
		var pair := [Vector3i(a, b, a + 1), Vector3i(a + 1, b, b + 1)] if absf(v[a + 1].y - v[b].y) <= absf(v[a].y - v[b + 1].y) else [Vector3i(a, b, b + 1), Vector3i(a, b + 1, a + 1)]
		for triangle: Vector3i in pair:
			if drawn.has(triangle):
				continue
			left_out += 1
			var face := (v[triangle.z] - v[triangle.x]).cross(v[triangle.y] - v[triangle.x])
			for eye in eyes:
				if face.dot(eye - v[triangle.x]) > 0.0:
					missed += 1
					break
	_expect(left_out > 0 and missed == 0, "%s: what is left out shows its face to nobody, %d eyes beyond the rim included (%d of %d do)" % [id, eyes.size(), missed, left_out])
	return true


func _check_costs(id: String) -> bool:
	var triangles := 0
	var most_triangles := 0
	var most_draws := 0
	var eyes: Array[Vector3] = [_terrain.start_position, _terrain.goal_position, (_terrain.start_position + _terrain.goal_position) * 0.5]
	var seen := PackedInt32Array([0, 0, 0])
	var draws := PackedInt32Array([0, 0, 0])
	var shadows := 0
	var others := 0
	var nodes: Array[Node] = [_horizon]
	while not nodes.is_empty():
		var node: Node = nodes.pop_back()
		nodes.append_array(node.get_children())
		if node is CollisionObject3D or node is CollisionShape3D or node is Light3D or node is GPUParticles3D:
			others += 1
		if not node is GeometryInstance3D:
			continue
		if node.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			shadows += 1
		var mesh: Mesh = node.multimesh.mesh if node is MultiMeshInstance3D else node.mesh
		var times: int = node.multimesh.instance_count if node is MultiMeshInstance3D else 1
		var own := 0
		for surface in range(mesh.get_surface_count()):
			var arrays := mesh.surface_get_arrays(surface)
			var corners: int = arrays[Mesh.ARRAY_INDEX].size() if arrays[Mesh.ARRAY_INDEX] != null else arrays[Mesh.ARRAY_VERTEX].size()
			own += corners / 3 * times
		if not str(node.name).begins_with("FarFlank"):
			triangles += own
		for k in range(eyes.size()):
			var away: float = eyes[k].distance_to(node.custom_aabb.get_center())
			if away >= node.visibility_range_begin and (node.visibility_range_end == 0.0 or away < node.visibility_range_end):
				seen[k] += own
				draws[k] += mesh.get_surface_count()
	most_triangles = maxi(seen[0], maxi(seen[1], seen[2]))
	most_draws = maxi(draws[0], maxi(draws[1], draws[2]))
	_expect(most_triangles > 20000 and most_triangles <= MOST_TRIANGLES, "%s: at most %d triangles from the summit, the camp and half way %s" % [id, MOST_TRIANGLES, seen])
	_expect(triangles == _horizon.triangle_count, "%s: and it knows how many there are (%d)" % [id, _horizon.triangle_count])
	_expect(most_draws >= 7 and most_draws <= MOST_DRAWS, "%s: at most %d draw calls, those behind one's back too %s" % [id, MOST_DRAWS, draws])
	_expect(shadows == 0, "%s: none of it casts a shadow (%d do)" % [id, shadows])
	_expect(others == 0, "%s: nothing has a collider (%d do)" % [id, others])
	return true


## The forest goes on beyond the rim, up to the treeline
func _check_trees(id: String) -> bool:
	var places: Array[Transform3D] = _horizon.tree_places
	var drawn := 0
	for forest in _named("Forest"):
		drawn += forest.multimesh.instance_count
	var ground: Rect2 = _terrain.get_ground_rect()
	var inside := 0
	var above := 0
	var highest: float = _horizon._treeline + 80.0
	for place in places:
		if ground.has_point(Vector2(place.origin.x, place.origin.z)):
			inside += 1
		if place.origin.y > highest:
			above += 1
	_expect(places.size() >= 300 and places.size() <= 1500 and drawn == places.size(), "%s: a forest stands on the flanks (%d trees, %d drawn)" % [id, places.size(), drawn])
	_expect(inside == 0, "%s: none of it in the way of the climber (%d)" % [id, inside])
	_expect(above == 0, "%s: none of it above the treeline (%d)" % [id, above])
	return true


## Rays from all over the terrain, down into the valley and to places a little
## way under the surface of the land: each must meet the front of some ground on
## its way. Trees must stand on it too
func _check_rays(id: String) -> bool:
	var bodies: Array[StaticBody3D] = []
	var corners := PackedVector3Array()
	for node in _named("Flank") + _named("Land"):
		var arrays: Array = node.mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var faces := PackedVector3Array()
		for i in range(vertices.size()):
			if normals[i].y > 0.0:
				corners.append(vertices[i])
		for t in range(0, indices.size(), 3):
			# The curtain of haze is not there on a clear day
			if normals[indices[t]].y < 0.0 or normals[indices[t + 1]].y < 0.0 or normals[indices[t + 2]].y < 0.0:
				continue
			for corner in range(3):
				faces.append(vertices[indices[t + corner]])
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		var holder := CollisionShape3D.new()
		holder.shape = shape
		var body := StaticBody3D.new()
		body.collision_layer = RAY_LAYER
		body.collision_mask = 0
		body.add_child(holder)
		root.add_child(body)
		bodies.append(body)
	await physics_frame
	await physics_frame

	var space := root.get_world_3d().direct_space_state
	var rng := RandomNumberGenerator.new()
	rng.seed = 20
	var lost: Array[String] = []
	var beyond := 0
	var middle: Vector3 = (_terrain.terrain_bounds_min + _terrain.terrain_bounds_max) * 0.5
	var half := Vector2(_terrain.terrain_bounds_max.x - _terrain.terrain_bounds_min.x, _terrain.terrain_bounds_max.z - _terrain.terrain_bounds_min.z) * 0.5
	var floor_y: float = _terrain.terrain_bounds_min.y - _horizon.VALLEY_DEPTH
	for i in range(4000):
		var eye := Vector3(middle.x + rng.randf_range(-0.98, 0.98) * half.x, 0.0, middle.z + rng.randf_range(-0.98, 0.98) * half.y)
		# On foot, or with the drone
		eye.y = _terrain.get_height_at(eye) + (1.7 if i % 3 > 0 else rng.randf_range(5.0, 120.0))
		if i % 5 == 0:
			# Beyond the rim, where the drone follows a climber who stands on it
			var out := rng.randf_range(half[i / 5 % 2], half[i / 5 % 2] + 40.0) * signf(rng.randf() - 0.5)
			if i / 5 % 2 == 0:
				eye.x = middle.x + out
			else:
				eye.z = middle.z + out
			var above := Vector3(eye.x, _terrain.terrain_bounds_max.y + 400.0, eye.z)
			var ground := space.intersect_ray(PhysicsRayQueryParameters3D.create(above, Vector3(eye.x, floor_y - 30.0, eye.z), RAY_LAYER))
			if ground.is_empty():
				lost.append("%s straight down" % above.round())
				continue
			eye.y = ground.position.y + rng.randf_range(4.0, 40.0)
		var way := Vector2.from_angle(rng.randf() * TAU)
		var far := rng.randf_range(300.0, 3300.0)
		# (Measured from somewhere on the middle line of the mountain)
		var line := (half - Vector2.ONE * half[half.min_axis_index()]) * rng.randf_range(-1.0, 1.0)
		var target := Vector3(middle.x + line.x + way.x * far, floor_y - 30.0, middle.z + line.y + way.y * far)
		if i % 2 == 0:
			target = corners[rng.randi() % corners.size()] - Vector3(0.0, 5.0, 0.0)
		var query := PhysicsRayQueryParameters3D.create(eye, target, 1 | RAY_LAYER)
		query.hit_back_faces = false
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			# (Now and then a ray slips through the collider of the terrain
			# itself: one that went below its surface has met ground)
			var met_terrain := false
			for step in range(400):
				var at := eye.lerp(target, step / 400.0)
				if absf(at.x - middle.x) < half.x and absf(at.z - middle.z) < half.y and at.y < _terrain.get_height_at(at) - 0.1:
					met_terrain = true
					break
			if not met_terrain:
				lost.append("%s to %s" % [eye.round(), target.round()])
		elif hit.collider.collision_layer == RAY_LAYER:
			beyond += 1
	_expect(beyond > 500, "%s: from the terrain one sees the land (%d of 4000 rays)" % [id, beyond])
	_expect(lost.is_empty(), "%s: there is ground wherever one looks (%d rays lost, such as %s)" % [id, lost.size(), str(lost.slice(0, 3))])

	var afloat := 0
	for place: Transform3D in _horizon.tree_places:
		# (Now and then a ray slips through between two triangles: then the next one
		# beside it counts)
		var stands := false
		for aside: float in [0.0, 0.04, -0.04]:
			var from := place.origin + Vector3(aside, 4.0, 2.0 * aside)
			var query := PhysicsRayQueryParameters3D.create(from, from - Vector3.UP * 4.5, RAY_LAYER)
			var hit := space.intersect_ray(query)
			stands = stands or (not hit.is_empty() and hit.position.y <= place.origin.y + 1.5)
		afloat += 0 if stands else 1
	_expect(afloat == 0, "%s: the trees stand on the ground (%d do not)" % [id, afloat])
	for body in bodies:
		body.free()
	return true


# =============================================================================
# SHADER
# =============================================================================

func _check_shader() -> bool:
	var material := _named("Land")[0].material_override as ShaderMaterial
	_expect(material != null and material.shader != null and material.shader.resource_path == LAND_SHADER, "the land is drawn by its shader")
	_expect((load(LAND_SHADER) as Shader).code.count(", shadows_disabled") == 1, "which takes no shadows, but for the desktop that can be taken out")
	if material == null or material.shader == null:
		return false
	# A shader that does not compile has no uniforms at all
	var strangers: Array[String] = []
	var uniforms: Array = material.shader.get_shader_uniform_list()
	for uniform in uniforms:
		if material.get_shader_parameter(uniform.name) == null:
			strangers.append(str(uniform.name))
	_expect(uniforms.size() >= 10, "its shader compiles (%d uniforms)" % uniforms.size())
	_expect(strangers.is_empty(), "each uniform is given %s" % str(strangers))
	var code := ""
	for line in material.shader.code.split("\n"):
		code += line.get_slice("//", 0) + "\n"
	# The one read inside noise() happens each time that noise() is called
	var reads := code.count("texture(") + code.count("textureLod(") + code.count("textureGrad(") + code.count("texelFetch(") - 1
	_expect(code.count("vec4 noise(") == 1, "it reads its noise through one function")
	reads += code.count("noise(") - 1
	_expect(reads > 0 and reads <= MOST_READS, "a pixel reads at most %d textures (%d)" % [MOST_READS, reads])
	var looped := 0
	for start in range(code.length()):
		if code.substr(start, 5) == "for (" or code.substr(start, 7) == "while (":
			# As far as the brace that closes it
			var depth := 0
			var end := code.find("{", start)
			while end < code.length():
				depth += 1 if code[end] == "{" else (-1 if code[end] == "}" else 0)
				end += 1
				if depth == 0:
					break
			var body := code.substr(start, end - start)
			looped += body.count("texture") + body.count("noise(")
	_expect(looped == 0, "and none of them over and over in a loop (%d)" % looped)
	# In fog the sky comes through the land evenly: no pattern of dots, and no
	# ridge laid over another, for which what is nearer has to be drawn first
	_expect(code.contains("ALPHA =") and not code.contains("FRAGCOORD"), "the land fades without a pattern of dots")
	_expect(code.contains("depth_draw_always") and material.render_priority < 0, "it hides what lies behind it and goes before clouds and snow")
	# The bank of haze behind it gathers with the fog, and at no time stands above
	# the horizon: there it would be a wall before the sky. Land that goes for being
	# too far away leaves the same haze where it was, since it has hidden the bank
	var left := Expression.new()
	var all := Expression.new()
	var above_and_below := []
	var near_land := []
	if left.parse(code.get_slice("float left = ", 1).get_slice(";", 0), ["above", "melted", "gone"]) == OK \
			and all.parse(code.get_slice("ALPHA = ", 1).get_slice(";", 0), ["left", "above", "lost", "gone"]) == OK:
		for lost: float in [0.0, 0.1, 0.5, 1.0]:
			var both := []
			for above: float in [1.0, 0.0]:
				both.append(all.execute([left.execute([above, lost, 1.0]), above, lost, 1.0]))
			above_and_below.append(both)
			near_land.append(all.execute([left.execute([0.0, lost, 0.0]), 0.0, lost, 0.0]))
	_expect(above_and_below == [[0.0, 0.0], [0.0, 0.1], [0.0, 0.5], [0.0, 1.0]], "the bank of haze ends at the horizon and gathers with the fog %s" % str(above_and_below))
	_expect(near_land == [1.0, 1.0, 1.0, 1.0], "the land before it hides it below the horizon %s" % str(near_land))
	_expect(code.contains("float gone = curtain > 0.0 ? 1.0 : smoothstep("), "and where the land is too far away the bank takes its place")
	var indices: PackedInt32Array = _named("Land")[0].mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX]
	var width: int = _horizon._row_slots[_horizon.FLANK_ROWS.size() - 1].size()
	var backwards := 0
	var row := 0
	for t in range(0, indices.size(), 3):
		var own := mini(indices[t], mini(indices[t + 1], indices[t + 2])) / width
		backwards += 1 if own < row else 0
		row = maxi(row, own)
	_expect(_named("Land").size() == 1 and row > 20 and backwards == 0, "it is drawn in one go, from the inside outwards (%d rows, %d triangles out of turn)" % [row, backwards])
	_expect(not code.contains("hint_screen_texture") and not code.contains("hint_depth_texture") and not code.contains("SCREEN_TEXTURE") and not code.contains("DEPTH_TEXTURE"),
		"the land reads neither the screen nor the depth: the browser would copy them")
	return true


## Whoever looks from the climber's camera or the drone's sees as far as there is
## something to see, the land has melted away before that, and wherever one stands
## there are clouds overhead
func _check_sight() -> bool:
	var climber: Node = (load("res://src/entities/player/player.tscn") as PackedScene).instantiate()
	var eye: Camera3D = climber.get_node("CameraPivot/Camera3D")
	_expect(eye.far == FAR_PLANE, "the climber sees %.0f m far" % eye.far)
	climber.queue_free()
	var flying: Node = (load("res://src/systems/drone/drone_service.gd") as GDScript).new()
	root.add_child(flying)
	flying.initialize()
	var other: Camera3D = flying.drone_camera
	_expect(other != null and other.far == FAR_PLANE, "and so does the drone")
	flying.queue_free()
	var code: String = (load(LAND_SHADER) as Shader).code
	_expect(code.contains("const float SIGHT = %.1f;" % FAR_PLANE), "which the land knows")

	# The clouds hang as far above the foot of a long mountain as above its summit
	var camera := Camera3D.new()
	root.add_child(camera)
	var before := root.get_camera_3d()
	camera.make_current()
	var line: PackedVector3Array = _terrain.corridor
	for k: int in [0, line.size() / 2, line.size() - 1]:
		camera.global_position = line[k] + Vector3.UP * 2.0
		_visuals._follow_clouds()
		var above: float = _visuals.clouds.global_position.y - camera.global_position.y
		_expect(above > 200.0 and above < 800.0, "%.0f m up the clouds are %.0f m above the camera" % [camera.global_position.y, above])
	if before != null and before != camera:
		before.make_current()
	camera.queue_free()
	return true


# =============================================================================
# WEATHER AND HOUR
# =============================================================================

## What the snow gives back of the light, how bright the shade is, and that nothing
## glows in the dark that is only snow in the air
func _check_light(states: Dictionary) -> void:
	var weather: Object = _locator.get_service("WeatherService")
	var clock: Object = _locator.get_service("TimeService")
	var effects: Node3D = load("res://src/entities/player/surface_effects.gd").new()
	effects._puff_texture = effects._make_puff_texture()
	var plume: CPUParticles3D = effects._make_emitter("Plume", 4, 1.0, false, 0.9)
	var boulders: ShaderMaterial = _terrain.scatter.rings._materials[Vector2i(_terrain.scatter.Kind.BOULDER, 0)]
	var ground: ShaderMaterial = _terrain.generator.terrain_material
	var back := {}
	var plumes := {}
	var flakes := {}
	var dimmer := 0.0
	for hour: float in [12.0, 17.0, 18.0, 0.0]:
		clock.current_time = hour
		weather.reset_for_run(states["SNOW"])
		_visuals.reset_for_run()
		await process_frame
		flakes[hour] = _visuals._snow_material.albedo_color.get_luminance()
		weather.reset_for_run(states["CLEAR"])
		_visuals.reset_for_run()
		await process_frame
		var air: Environment = _visuals.environment
		var shade: float = _visuals.light_in(air.ambient_light_color) * air.ambient_light_energy
		# Between the horizon and the sky overhead, as it is with a high sun
		var up := asin(clampf(_visuals._get_sun_direction().y, -1.0, 1.0))
		var cloud: float = _visuals._get_cloud_cover(states["CLEAR"])
		var sky: Dictionary = _visuals._update_sky_and_fog(rad_to_deg(up), cloud, 1.0, states["CLEAR"], 0.0)
		var plain: Color = (sky["horizon"] as Color).lerp(sky["top"], _visuals.AMBIENT_ZENITH_MIX)
		var energy := lerpf(_visuals.AMBIENT_ENERGY_NIGHT, _visuals.AMBIENT_ENERGY_DAY, sky["brightness"]) + cloud * 0.15
		dimmer = maxf(dimmer, absf(1.0 - shade / (_visuals.light_in(plain) * energy)))
		var light: Vector3 = ground.get_shader_parameter("snow_light")
		_expect(light == boulders.get_shader_parameter("snow_light"), "at %d o'clock boulders have the same light from the snow as the ground" % hour)
		back[hour] = Color(light.x, light.y, light.z).get_luminance() / shade
		effects._tint_self_light(plume, Color(0.94, 0.96, 1.0))
		plumes[hour] = _visuals.light_in(((plume.mesh as QuadMesh).material as StandardMaterial3D).emission)
	_expect(dimmer < 0.02, "a low sun makes the shade blue and leaves it as bright as it was (%.0f %% off)" % (100.0 * dimmer))
	_expect(back[12.0] > 0.9, "at noon the snow gives rock as much light as the sky does (%.2f)" % back[12.0])
	_expect(back[18.0] < 0.4 and back[0.0] < 0.4, "but little where it lies in the shade itself, or boulders would be as pale as the snow (%.2f in the evening, %.2f at night)" % [back[18.0], back[0.0]])
	_expect(plumes[12.0] > 0.8 and plumes[18.0] < 0.4 * plumes[12.0] and plumes[0.0] < 0.02 * plumes[12.0], "the spray of a board shines as snow does in the sun, and does not glow in the dark (%.2f, %.2f, %.3f)" % [plumes[12.0], plumes[18.0], plumes[0.0]])
	_expect(flakes[12.0] > 0.7 and flakes[0.0] < 0.4 * flakes[12.0] and flakes[0.0] > 0.05, "nor do the flakes (%.2f, %.2f at night)" % [flakes[12.0], flakes[0.0]])
	plume.queue_free()
	effects.queue_free()


func _check_weather() -> bool:
	var material := _named("Land")[0].material_override as ShaderMaterial
	var weather: Object = _locator.get_service("WeatherService")
	var clock: Object = _locator.get_service("TimeService")
	var states: Dictionary = _enums.WeatherState
	weather.set_process(false)
	clock.is_paused = true
	var fades := {}
	var hazes := {}
	var clear := {}
	var shades := {}
	for hour: float in [12.0, 18.0, 0.0]:
		for state: String in states:
			clock.current_time = hour
			weather.reset_for_run(states[state])
			_visuals.reset_for_run()
			await process_frame
			var name := "%s %d" % [state, hour]
			fades[name] = float(material.get_shader_parameter("fade"))
			hazes[name] = Color(material.get_shader_parameter("haze_color"))
			# What the fog leaves of a mountain 2 km away
			clear[name] = exp(-2000.0 * _visuals.environment.fog_density)
			shades[name] = _visuals.environment.ambient_light_color
	var told := ""
	for state: String in states:
		told += " %s %.2f" % [state, fades["%s 12" % state]]
	print("[test_surroundings] left of the ridges at noon:%s" % told)
	_expect(fades["CLEAR 12"] == 1.0 and fades["PARTLY_CLOUDY 12"] == 1.0, "on a clear day all of the land is to be seen")
	_expect(clear["CLEAR 12"] > 0.6, "and the air is clear: %.0f %% of a mountain two kilometres away comes through" % (100.0 * clear["CLEAR 12"]))
	_expect(clear["CLEAR 12"] > clear["OVERCAST 12"] + 0.2, "less of it under a grey sky (%.0f %%)" % (100.0 * clear["OVERCAST 12"]))
	_expect(fades["OVERCAST 12"] > 0.5, "under a grey sky the ridges still stand (%.2f)" % fades["OVERCAST 12"])
	_expect(fades["STORM 12"] < 0.05 and fades["SNOW 12"] < 0.4, "falling snow and storm swallow them (%.2f, %.2f)" % [fades["SNOW 12"], fades["STORM 12"]])
	_expect(fades["WHITEOUT 12"] == 0.0 and fades["WHITEOUT 0"] == 0.0, "in a whiteout nothing is left")

	var same := true
	for name: String in hazes:
		var haze: Color = hazes[name]
		same = same and haze.a > 0.0 and haze.get_luminance() < 1.2
	_expect(same, "the haze is a colour at any hour")
	var noon: Color = hazes["CLEAR 12"]
	var dusk: Color = hazes["CLEAR 18"]
	var night: Color = hazes["CLEAR 0"]
	_expect(night.get_luminance() < 0.15 * noon.get_luminance(), "at night the haze is dark (%.3f, %.3f at noon)" % [night.get_luminance(), noon.get_luminance()])
	_expect(dusk.r / dusk.b > 1.4 * noon.r / noon.b, "at dusk it is warm (red to blue %.2f, %.2f at noon)" % [dusk.r / dusk.b, noon.r / noon.b])
	var shade: Color = shades["CLEAR 18"]
	_expect(shade.b > 1.15 * shade.r, "but the shade is blue: snow in it does not look like earth (red %.2f, blue %.2f)" % [shade.r, shade.b])
	await _check_light(states)
	# The fog itself takes the same colour, but for the blue of clear air
	weather.reset_for_run(states["STORM"])
	clock.current_time = 12.0
	_visuals.reset_for_run()
	await process_frame
	var fog: Color = _visuals.environment.fog_light_color
	var haze := Color(material.get_shader_parameter("haze_color"))
	_expect(maxf(absf(fog.r - haze.r), maxf(absf(fog.g - haze.g), absf(fog.b - haze.b))) < 0.01, "haze and fog are of one colour")
	return true


# =============================================================================
# CHANGES
# =============================================================================

## The background follows the sun and the hour; what the snow reflects is made
## anew only when there is a difference to be seen (it takes several frames)
func _check_sky() -> bool:
	var sky: Object = _visuals.sky
	_expect(_visuals.environment.sky == sky and _visuals.sun_light.sky_mode == DirectionalLight3D.SKY_MODE_LIGHT_ONLY,
		"the sky paints the sun itself: its light does not touch the reflection")
	var top := Color(0.2, 0.4, 0.8)
	var rim := Color(0.7, 0.8, 0.9)
	var sun := Vector3(0.0, 0.6, 0.8)
	sky.paint(top, rim, rim, sun, Color.WHITE, 1.0, 0.0, 0.25, true)
	var reflected: PackedVector3Array = sky._reflected.duplicate()
	_expect(reflected == sky._shown, "another day is reflected at once")
	# A minute in which the sun goes on and the sky turns by a hair at a time
	var followed := 0
	var steps := 240
	for i in range(steps):
		sun = sun.rotated(Vector3.UP, deg_to_rad(0.0105))
		top.r += 0.0001
		sky.paint(top, rim, rim, sun, Color.WHITE, 1.0, 0.0, 0.25)
		if sky._reflected != reflected:
			followed += 1
			reflected = sky._reflected.duplicate()
	_expect(sky._shown[3].is_equal_approx(sun), "the disc stands where the sun is")
	_expect(followed >= 1 and followed <= 3, "its reflection was made %d times in %d looks at the sky" % [followed, steps])
	sky.paint(Color(0.45, 0.47, 0.5), Color(0.5, 0.5, 0.52), rim, Vector3.ZERO, Color.WHITE, 0.2, 0.0, 0.25)
	_expect(sky._reflected == sky._shown, "a storm is reflected as soon as it is there")
	_visuals._refresh(0.0)
	return true


## A cheaper picture has a smaller shadow map, which reaches less far, so that
## its dots stay as fine; and with Forward+ nothing changes
func _check_sun_detail() -> bool:
	var picture_quality := load("res://src/systems/settings/picture_quality.gd") as GDScript
	_expect(_visuals.is_in_group(picture_quality.GROUP), "the sun's shadow hears how much the picture may cost")
	var sun: DirectionalLight3D = _visuals.sun_light
	var levels: Dictionary = picture_quality.Detail
	var compatibility: bool = _visuals._is_compatibility
	var reach := sun.directional_shadow_max_distance
	var blur := sun.shadow_blur
	_visuals._is_compatibility = false
	_visuals.set_picture_detail(levels.LOW)
	_expect(sun.directional_shadow_max_distance == reach, "with Forward+ the shadow stays as it is")
	_visuals._is_compatibility = true
	var reaches: Array[float] = []
	var dots: Array[float] = []
	for level in [levels.LOW, levels.MEDIUM, levels.HIGH]:
		_visuals.set_picture_detail(level)
		reaches.append(sun.directional_shadow_max_distance)
		dots.append(sun.directional_shadow_max_distance / _visuals.SHADOWS[level]["size"])
	_expect(reaches[0] < reaches[1] and reaches[1] < reaches[2] and dots.max() < dots.min() * 1.4,
		"the cheaper the picture, the nearer the shadow ends (%s m), as fine as ever" % [reaches])
	_visuals.set_picture_detail(picture_quality.detail)
	_visuals._is_compatibility = compatibility
	sun.directional_shadow_max_distance = reach
	sun.shadow_blur = blur
	return true


## An avalanche near the rim takes the flank with it
func _check_height_edits() -> bool:
	var flanks := _named("Flank")
	var land: Array = _named("Land").map(func(node: MeshInstance3D) -> Mesh: return node.mesh)
	var meshes := flanks.map(func(node: MeshInstance3D) -> Mesh: return node.mesh)
	var res: int = _terrain.chunk_resolution
	var middle: Vector2i = _terrain.vertex_key(Vector2(0.0, 0.0))
	var corner: Vector2i = _terrain.first_chunk * res
	_terrain.apply_height_deltas({middle: 1.0, middle + Vector2i(1, 0): 1.0})
	await process_frame
	var kept := true
	for i in range(flanks.size()):
		kept = kept and flanks[i].mesh == meshes[i]
	_expect(kept, "an edit in the middle leaves the flanks alone")

	# A slab on the west rim, over a corner, and a trench on the north rim
	var before := _fingerprint()
	var deltas := {}
	for i in range(14):
		for j in range(5):
			deltas[corner + Vector2i(j, i)] = 3.0
			deltas[Vector2i(i * 2, corner.y + j)] = -2.5
	_terrain.apply_height_deltas(deltas)
	await process_frame
	_expect(_fingerprint() != before, "an edit at the rim changes the flanks")
	_expect(_check_rim("after a slide"), "rim after a slide: checked to the end")
	var still := true
	for i in range(land.size()):
		still = still and _named("Land")[i].mesh == land[i]
	_expect(still and _named("Flank").size() == flanks.size(), "and nothing further out is built again")

	# One row inside the west rim: no height on the rim moves, but the ground
	# there leans another way
	deltas = {}
	for i in range(20):
		deltas[Vector2i(corner.x + 1, i - 60)] = 1.5
	_terrain.apply_height_deltas(deltas)
	await process_frame
	_expect(_check_rim("after an edit beside the rim"), "rim after an edit beside it: checked to the end")

	# Debris too thin to be seen as a step turns snow into lumps
	deltas = {}
	var debris := {}
	for i in range(20):
		deltas[Vector2i(i + 30, corner.y)] = 0.0
		debris[Vector2i(i + 30, corner.y)] = 0.5
	_terrain.apply_height_deltas(deltas, debris)
	await process_frame
	_expect(_check_rim("after debris on the rim"), "rim after debris: checked to the end")

	# It is done within one frame, while somebody rides: what lies elsewhere along
	# the rim of a long mountain is not gone through (see _check_rebuilding for how
	# the time is measured)
	var grid: Object = _terrain.grid
	var quickest := INF
	for go in range(6):
		for z in range(800, 820):
			grid.heights[z * grid.width] += 0.5 if go % 2 == 0 else -0.5
		_terrain.changed_area = Rect2(grid.origin + Vector2(0.0, 800.0 * grid.cell_size), Vector2(0.0, 19.0 * grid.cell_size))
		var sums := _time_sums()
		var started := Time.get_ticks_usec()
		_horizon.follow_rim(_terrain)
		var took := (Time.get_ticks_usec() - started) / 1000.0
		quickest = minf(quickest, took / ((sums + _time_sums()) * 0.5) * SUMS_MS)
	_expect(_check_rim("after quick edits"), "rim after quick edits: checked to the end")
	_expect(quickest < MOST_EDIT_MS, "the flanks follow an edit in at most %.1f ms (%.2f)" % [MOST_EDIT_MS, quickest])
	return true


## The same mountain has the same surroundings, always; another has others
func _check_rebuilding(prints: Dictionary) -> bool:
	var last: String = MOUNTAINS[MOUNTAINS.size() - 1]
	_terrain.load_terrain(last)
	await process_frame
	_expect(_fingerprint() == prints[last], "loaded again, the mountain has its surroundings as they were")
	_terrain.load_terrain(MOUNTAINS[0])
	await process_frame
	_expect(_fingerprint() == prints[MOUNTAINS[0]], "back on the first mountain they are those of the first")
	var different := {}
	for id in prints:
		different[prints[id]] = true
	_expect(different.size() == prints.size(), "each mountain has its own (%d)" % different.size())
	_expect(_named("Flank").size() == _named("FarFlank").size() and _horizon.get_child_count() == 2 * _named("Flank").size() + 3 and _named("Land").size() == 1 and _named("Forest").size() == 2, "and those of the last one are gone (%d nodes)" % _horizon.get_child_count())
	# Nothing to do when the terrain is the same
	var meshes := _named("Land").map(func(node: MeshInstance3D) -> Mesh: return node.mesh)
	_horizon.build(_terrain)
	_expect(_named("Land")[0].mesh == meshes[0], "the same terrain is not dressed twice")
	# A machine may be slow or busy with something else: the time is measured
	# in sums that were done just before and just after, and the best of a few
	# tries counts
	var quickest := INF
	for _i in range(5):
		var before := _time_sums()
		_horizon._built_serial = -1
		_horizon.build(_terrain)
		quickest = minf(quickest, _horizon.build_ms / ((before + _time_sums()) * 0.5) * SUMS_MS)
	_expect(_fingerprint() == prints[MOUNTAINS[0]], "built five more times it is still the same")
	# In a browser it is built a slice at a time while the note is up
	_horizon._built_serial = -1
	_horizon.start(_terrain)
	_horizon.follow_rim(_terrain)
	var is_waiting: bool = _horizon.is_building() and _horizon._build_usec == 0
	var slices := 1
	while not _horizon.step(0):
		slices += 1
	_expect(is_waiting and not _horizon.is_building(), "it can be begun and left until there is time")
	_expect(slices > 100 and _fingerprint() == prints[MOUNTAINS[0]], "and built in %d slices it is the same" % slices)
	_expect(quickest <= MOST_BUILD_MS, "it is built in at most %d ms (%d)" % [MOST_BUILD_MS, quickest])
	return true


## Milliseconds this machine needs right now for a fixed piece of work
func _time_sums() -> float:
	var started := Time.get_ticks_usec()
	var points := PackedVector3Array()
	points.resize(1000)
	for i in range(100000):
		var v := points[i % 1000]
		points[(i * 7) % 1000] = Vector3(v.z + i, sin(v.x), v.y * 0.5)
	return (Time.get_ticks_usec() - started) / 1000.0


## A mountain from a height file: not square, not round the origin, and with no
## generator that could be asked about it
func _check_height_file() -> bool:
	var side := 129
	DirAccess.make_dir_recursive_absolute(DEM_PATH + DEM_ID)
	var heights := FileAccess.open(DEM_PATH + DEM_ID + "/heightmap.r32", FileAccess.WRITE)
	for z in range(side):
		for x in range(side):
			var away := Vector2(x - 40.0, z - 70.0).length()
			heights.store_float(2600.0 - 2.1 * away + 14.0 * sin(x * 0.21) * cos(z * 0.17))
	heights.close()
	var manifest := FileAccess.open(DEM_PATH + DEM_ID + "/manifest.json", FileAccess.WRITE)
	manifest.store_string(JSON.stringify({
		"name": "Height file",
		"heightmap": {"format": "r32", "filename": "heightmap", "resolution": side},
		"bounds": {"min_x": DEM_FROM.x, "max_x": DEM_FROM.x + DEM_SIZE.x, "min_z": DEM_FROM.y, "max_z": DEM_FROM.y + DEM_SIZE.y},
	}))
	manifest.close()
	var usual: String = _terrain.dem_loader.mountains_data_path
	_terrain.dem_loader.mountains_data_path = DEM_PATH
	_terrain.load_terrain(DEM_ID)
	_terrain.dem_loader.mountains_data_path = usual
	await process_frame
	_expect(_terrain.procedural_result == null and _terrain.chunks.size() == 24, "the height file is loaded (%d chunks)" % _terrain.chunks.size())
	_expect(_check_rim("height file"), "height file, rim: checked to the end")
	_expect(_check_left_out("height file"), "height file, what is left out: checked to the end")
	_expect(_check_costs("height file"), "height file, costs: checked to the end")
	_expect(await _check_rays("height file"), "height file, rays: checked to the end")
	for file in ["/heightmap.r32", "/manifest.json"]:
		DirAccess.remove_absolute(DEM_PATH + DEM_ID + file)
	DirAccess.remove_absolute(DEM_PATH + DEM_ID)
	DirAccess.remove_absolute(DEM_PATH)
	return true


# =============================================================================
# HELPERS
# =============================================================================

## The nodes of the surroundings whose names begin like this
func _named(beginning: String) -> Array:
	return _horizon.get_children().filter(func(node: Node) -> bool: return str(node.name).begins_with(beginning))


## One number for all that is drawn: every vertex and tree, to a hundredth
func _fingerprint(step: float = 0.01) -> int:
	var number := 17
	for node in _named("Flank") + _named("Land"):
		var arrays: Array = node.mesh.surface_get_arrays(0)
		var rounded := PackedInt32Array()
		for v: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
			rounded.append(roundi(v.x / step))
			rounded.append(roundi(v.y / step))
			rounded.append(roundi(v.z / step))
		for c: Color in arrays[Mesh.ARRAY_COLOR]:
			rounded.append(roundi(c.r * 50.0) + 100 * roundi(c.g * 50.0) + 10000 * roundi(c.b * 50.0) + 1000000 * roundi(c.a * 50.0))
		number = hash([number, hash(rounded), hash(arrays[Mesh.ARRAY_INDEX])])
	for place: Transform3D in _horizon.tree_places:
		number = hash([number, place.origin.snapped(Vector3.ONE * step), snappedf(place.basis.y.y, step)])
	return number


func _near(a: Color, b: Color) -> bool:
	return maxf(maxf(absf(a.r - b.r), absf(a.g - b.g)), maxf(absf(a.b - b.b), absf(a.a - b.a))) <= 0.01


func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_surroundings] ok: ", what)
	else:
		_failures.append(what)
		print("[test_surroundings] FAILED: ", what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	if _failures.is_empty():
		print("[test_surroundings] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_surroundings] FAIL: %d of %d checks" % [_failures.size(), _checks])
		for failure in _failures:
			print("[test_surroundings]   - ", failure)
		quit(1)
