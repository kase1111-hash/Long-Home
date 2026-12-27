extends SceneTree
## Headless checks for what lies round the mountain: that the flanks begin at
## the rim of the terrain without a gap or a step, that there is ground wherever
## one looks down, that real ranges with gaps between them stand round it, that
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

const MOST_TRIANGLES := 60000
const MOST_DRAWS := 10
const MOST_READS := 4
const MOST_BUILD_MS := 300
## What _time_sums() takes on the machine the milliseconds are meant for
const SUMS_MS := 10.0

## The camera of the climber sees this far (player.tscn)
const FAR_PLANE := 4000.0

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
		_expect(_check_left_out(id), "%s, what is left out: checked to the end" % id)
		_expect(_check_costs(id), "%s, costs: checked to the end" % id)
		_expect(_check_trees(id), "%s, trees: checked to the end" % id)
		_expect(await _check_rays(id), "%s, rays: checked to the end" % id)
		prints[id] = _fingerprint()
		print("[test_surroundings] %s has the fingerprint %d (rounded to 5 cm: %d)" % [id, prints[id], _fingerprint(0.05)])

	_expect(_check_shader(), "shader: checked to the end")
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

	# The terrain, as it is drawn
	var worst := 0.0
	var missing := 0
	var count := 0
	var odd_looks := 0
	var odd_normals := 0
	var open := 0
	var short := 0
	for coords in generator.chunk_lod_meshes:
		var meshes: Array = generator.chunk_lod_meshes[coords]
		var place: Transform3D = generator.chunk_meshes[coords].transform
		for level in range(meshes.size()):
			var arrays: Array = meshes[level].surface_get_arrays(0)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var size: int = _terrain.chunks[coords].resolution / (1 << level)
			for side in range(4):
				var before := Vector3.INF
				for i in range(size + 1):
					var at: int = [i, size * (size + 1) + i, i * (size + 1), i * (size + 1) + size][side]
					var v: Vector3 = place * vertices[at]
					# (The far corner of a chunk that only touches the rim)
					var other: Vector3 = place * vertices[[1, size * (size + 1) + 1, size + 1, (size + 1) + size][side]]
					var first: Vector3 = place * vertices[[0, size * (size + 1), 0, size][side]]
					if not (_on_edge(first, low, high) and _on_edge(other, low, high) and (is_equal_approx(first.x, other.x) and (absf(first.x - low.x) < 0.01 or absf(first.x - high.x) < 0.01) or is_equal_approx(first.z, other.z) and (absf(first.z - low.y) < 0.01 or absf(first.z - high.y) < 0.01))):
						break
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
	_expect(count >= 4 * roundi((high.x - low.x + high.y - low.y) * 0.5 / _terrain.chunks.values()[0].cell_size), "%s: the whole rim was looked at (%d vertices)" % [id, count])
	_expect(missing == 0 and worst <= EXACT, "%s: the flanks begin exactly at the rim (%.4f m at worst, %d vertices without a partner)" % [id, worst, missing])
	_expect(open == 0, "%s: slopes lead away from every metre of the rim (%d gaps)" % [id, open])
	_expect(short == 0, "%s: an apron closes the gap below the coarser meshes (%d places too short)" % [id, short])
	_expect(odd_looks == 0, "%s: at the rim the flanks show the ground of the terrain (%d differ)" % [id, odd_looks])
	_expect(odd_normals == 0, "%s: at the rim the flanks catch the light like the terrain (%d differ)" % [id, odd_normals])
	return true


func _on_edge(v: Vector3, low: Vector2, high: Vector2) -> bool:
	if v.x < low.x - 0.01 or v.x > high.x + 0.01 or v.z < low.y - 0.01 or v.z > high.y + 0.01:
		return false
	return absf(v.x - low.x) < 0.01 or absf(v.x - high.x) < 0.01 or absf(v.z - low.y) < 0.01 or absf(v.z - high.y) < 0.01


func _key(v: Vector3) -> Vector2i:
	return Vector2i(roundi(v.x * 10.0), roundi(v.z * 10.0))


# =============================================================================
# THE LAND
# =============================================================================

## Down to a valley, up to peaks, with gaps between them
func _check_ranges(id: String) -> bool:
	var floor_y := INF
	var reach := 0.0
	var skyline := PackedFloat32Array()
	skyline.resize(72)
	skyline.fill(-INF)
	var middle: Vector3 = (_terrain.terrain_bounds_min + _terrain.terrain_bounds_max) * 0.5
	var eye := Vector3(middle.x, _terrain.terrain_bounds_max.y, middle.z)
	var shares := [0, 0, 0]
	for land in _named("Land"):
		var arrays: Array = land.mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i in range(vertices.size()):
			# (The curtain of haze is known by its normals)
			if arrays[Mesh.ARRAY_NORMAL][i].y < 0.0:
				continue
			var v := vertices[i]
			var way := Vector2(v.x - eye.x, v.z - eye.z)
			floor_y = minf(floor_y, v.y)
			reach = maxf(reach, way.length())
			var sector := posmod(int(floorf(way.angle() / TAU * skyline.size())), skyline.size())
			skyline[sector] = maxf(skyline[sector], rad_to_deg(atan2(v.y - eye.y, way.length())))
			for kind in range(3):
				if arrays[Mesh.ARRAY_COLOR][i][kind] > 0.6:
					shares[kind] += 1
	var high := 0
	var low := 0
	var turns := 0
	for i in range(skyline.size()):
		high += 1 if skyline[i] > 3.0 else 0
		low += 1 if skyline[i] < 1.0 else 0
		if skyline[i] > skyline[i - 1] and skyline[i] >= skyline[(i + 1) % skyline.size()]:
			turns += 1
	var drop: float = _terrain.terrain_bounds_min.y - floor_y
	_expect(drop > 200.0 and drop < 600.0, "%s: beyond the rim it goes down to a valley (%.0f m below the lowest ground)" % [id, drop])
	_expect(high >= 14, "%s: peaks stand above the summit (%d of 72 directions)" % [id, high])
	_expect(low >= 7, "%s: and between them one looks far out (%d of 72 directions)" % [id, low])
	_expect(turns >= 8, "%s: the skyline goes up and down (%d tops)" % [id, turns])
	_expect(shares.min() > 20, "%s: there are faces of rock, glaciers and forests %s" % [id, str(shares)])
	_expect(reach + 0.5 * Vector2(_terrain.chunk_size * 10.0, _terrain.chunk_size * 10.0).length() < FAR_PLANE, "%s: all of it lies before the far plane of the camera (%.0f m away)" % [id, reach])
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
			var along := Vector3(low.x + (high.x - low.x) * (i + 4) / 8.0, 0.0, (low.z + 1.0 if side < 0.0 else high.z - 3.0))
			eyes.append(Vector3(along.x, _terrain.get_height_at(along) + 20.0, along.z + 40.0 * side))
			along = Vector3((low.x + 1.0 if side < 0.0 else high.x - 3.0), 0.0, low.z + (high.z - low.z) * (i + 4) / 8.0)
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
	var draws := 0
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
		draws += mesh.get_surface_count()
		for surface in range(mesh.get_surface_count()):
			var arrays := mesh.surface_get_arrays(surface)
			var corners: int = arrays[Mesh.ARRAY_INDEX].size() if arrays[Mesh.ARRAY_INDEX] != null else arrays[Mesh.ARRAY_VERTEX].size()
			triangles += corners / 3 * times
	_expect(triangles > 20000 and triangles <= MOST_TRIANGLES, "%s: at most %d triangles (%d)" % [id, MOST_TRIANGLES, triangles])
	_expect(triangles == _horizon.triangle_count, "%s: and it knows how many (%d)" % [id, _horizon.triangle_count])
	_expect(draws >= 7 and draws <= MOST_DRAWS, "%s: at most %d draw calls (%d)" % [id, MOST_DRAWS, draws])
	_expect(shadows == 0, "%s: none of it casts a shadow (%d do)" % [id, shadows])
	_expect(others == 0, "%s: nothing has a collider (%d do)" % [id, others])
	return true


## The forest goes on beyond the rim, up to the treeline
func _check_trees(id: String) -> bool:
	var places: Array[Transform3D] = _horizon.tree_places
	var drawn := 0
	for forest in _named("Forest"):
		drawn += forest.multimesh.instance_count
	var half: float = _terrain.chunk_size * 5.0
	var inside := 0
	var above := 0
	var highest: float = _horizon._treeline + 80.0
	for place in places:
		if absf(place.origin.x) < half and absf(place.origin.z) < half:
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
	var floor_y: float = _horizon._floor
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
		var target := Vector3(middle.x + way.x * far, floor_y - 30.0, middle.z + way.y * far)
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
		var from := place.origin + Vector3.UP * 4.0
		var query := PhysicsRayQueryParameters3D.create(from, place.origin - Vector3.UP * 0.5, RAY_LAYER)
		var hit := space.intersect_ray(query)
		if hit.is_empty() or hit.position.y > place.origin.y + 1.5:
			afloat += 1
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
	# the horizon: there it would be a wall before the sky
	var bank := Expression.new()
	var above_and_below := []
	if bank.parse(code.get_slice("if (curtain > 0.0) {", 1).get_slice("ALPHA = ", 1).get_slice(";", 0), ["above", "lost"]) == OK:
		for lost: float in [0.0, 0.1, 0.5, 1.0]:
			above_and_below.append([bank.execute([1.0, lost]), bank.execute([0.0, lost])])
	_expect(above_and_below == [[0.0, 0.0], [0.0, 0.1], [0.0, 0.5], [0.0, 1.0]], "the bank of haze ends at the horizon and gathers with the fog %s" % str(above_and_below))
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


# =============================================================================
# WEATHER AND HOUR
# =============================================================================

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
	_terrain.apply_height_deltas({middle: 1.0, middle + Vector2i(1, 0): 1.0})
	await process_frame
	var kept := true
	for i in range(flanks.size()):
		kept = kept and flanks[i].mesh == meshes[i]
	_expect(kept, "an edit in the middle leaves the flanks alone")

	# A slab on the west rim, over a corner, and a trench on the north rim
	var before := _fingerprint()
	var deltas := {}
	var west := -5 * res
	for i in range(14):
		for j in range(5):
			deltas[Vector2i(west + j, west + i)] = 3.0
			deltas[Vector2i(i * 2, west + j)] = -2.5
	_terrain.apply_height_deltas(deltas)
	await process_frame
	_expect(_fingerprint() != before, "an edit at the rim changes the flanks")
	_expect(_check_rim("after a slide"), "rim after a slide: checked to the end")
	var still := true
	for i in range(land.size()):
		still = still and _named("Land")[i].mesh == land[i]
	_expect(still and _named("Flank").size() == 4, "and nothing further out is built again")

	# One row inside the west rim: no height on the rim moves, but the ground
	# there leans another way
	deltas = {}
	for i in range(20):
		deltas[Vector2i(west + 1, i - 60)] = 1.5
	_terrain.apply_height_deltas(deltas)
	await process_frame
	_expect(_check_rim("after an edit beside the rim"), "rim after an edit beside it: checked to the end")

	# Debris too thin to be seen as a step turns snow into lumps
	deltas = {}
	for i in range(20):
		deltas[Vector2i(i + 30, west)] = 0.0
	_terrain.apply_height_deltas(deltas, func(cell: Object, _delta: float) -> void: cell.debris_depth += 0.5)
	await process_frame
	_expect(_check_rim("after debris on the rim"), "rim after debris: checked to the end")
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
	_expect(_named("Flank").size() == 4 and _named("Land").size() == 1 and _named("Forest").size() == 2, "and those of the last one are gone (%d nodes)" % _horizon.get_child_count())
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
