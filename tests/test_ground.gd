extends SceneTree
## Headless checks for how the ground is drawn: the shares each kind of ground
## puts on a vertex, that every mesh of every chunk (coarser ones and aprons
## too) carries what its cells are made of, that a chunk rebuilt after the
## ground changed shows the new ground, that all chunks share one material which
## follows the mountain, and that the ground shader understands all of it.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_ground.gd
##
## A "-s" script is compiled before the autoloads exist, so project classes
## are reached with load() and autoloads through /root (see smoke_goal.gd).

const SHADER_PATH := "res://src/systems/terrain/terrain_ground.gdshader"

## COLOR and UV come back from the mesh as they went in, but for one step of
## the bytes the engine stores colours in
const NEARLY := 0.006

## The most textures a pixel may read: more is too slow in a browser
const MOST_READS := 9

var _enums: Node
var _locator: Node
var _main: Node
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

	_main._ensure_terrain_loaded("long_way_down")
	await process_frame
	var terrain: Object = _locator.get_service("TerrainService")
	var generator: Object = terrain.generator
	_expect(generator != null and not generator.chunk_meshes.is_empty(), "the mountain has meshes")
	if generator == null or generator.chunk_meshes.is_empty():
		_finish("no terrain to look at")
		return

	# A script error ends a function early, and what it would have checked goes
	# unsaid: so each says at its very end that it got there
	_expect(_check_types(generator), "kinds of ground: checked to the end")
	_expect(_check_shader(generator), "shader: checked to the end")
	_expect(_check_textures(generator), "textures: checked to the end")
	_expect(_check_all_chunks(terrain, generator), "finest meshes: checked to the end")
	_expect(_check_coarse_meshes(terrain, generator), "coarser meshes: checked to the end")
	_expect(_check_snow_line(terrain, generator), "snow line: checked to the end")
	_expect(_check_debris(terrain, generator), "debris: checked to the end")
	_expect(_check_crevasse(terrain, generator), "crevasse: checked to the end")
	_expect(_check_update_area(terrain, generator), "one area: checked to the end")
	_expect(await _check_material(terrain, generator), "material: checked to the end")
	_finish("")


# =============================================================================
# KINDS OF GROUND
# =============================================================================

func _check_types(generator: Object) -> bool:
	var types: Dictionary = _enums.SurfaceType
	var shares: PackedColorArray = generator._type_shares
	var traits: PackedVector2Array = generator._type_traits
	_expect(shares.size() == types.size() and traits.size() == types.size(), "every kind of ground has its shares and traits")

	var sound := true
	var pure := true
	for type in types.values():
		var parts := _parts(shares[type])
		var sum := 0.0
		for part in parts:
			sound = sound and part >= 0.0 and part <= 1.0
			sum += part
		sound = sound and is_equal_approx(sum, 1.0)
		pure = pure and parts.max() > 0.99
		# UV of a mesh may be stored in a short form that holds little
		sound = sound and traits[type].x >= 0.0 and traits[type].x <= 1.0 and absf(traits[type].y) <= 1.0
	_expect(sound, "the shares of each kind of ground lie between 0 and 1 and add up to 1")
	_expect(pure, "a cell is wholly one kind of ground: what is seen is what the boots stand on")

	var expected := {
		"SNOW_FIRM": 0, "SNOW_SOFT": 0, "SNOW_PACKED": 0, "SNOW_POWDER": 0,
		"ROCK": 1, "ROCK_DRY": 1, "ROCK_WET": 1, "MIXED": 1,
		"ICE": 2, "SCREE": 3, "GRASS": 4, "MUD": 4,
	}
	var wrong: Array[String] = []
	for name in types:
		if not expected.has(name) or _strongest(shares[types[name]]) != expected[name]:
			wrong.append(name)
	_expect(wrong.is_empty(), "snow looks like snow, ice like ice, rock, scree and earth like themselves %s" % str(wrong))

	# The four kinds of snow, in the order the shader takes them
	var powder: float = traits[types["SNOW_POWDER"]].y
	var soft: float = traits[types["SNOW_SOFT"]].y
	var firm: float = traits[types["SNOW_FIRM"]].y
	var debris: float = traits[types["SNOW_PACKED"]].y
	_expect(powder >= 0.0 and powder < soft and soft < firm and firm < debris, "powder, soft and firm snow and debris can be told apart")
	_expect(traits[types["ROCK_WET"]].y < 0.0 and traits[types["MUD"]].y < 0.0 and traits[types["ROCK_DRY"]].y >= 0.0, "wet rock and mud are wet, dry rock is not")
	_expect(traits[types["MIXED"]].x > traits[types["ROCK_DRY"]].x + 0.3, "a mixed face holds much more snow than plain rock")
	return true


# =============================================================================
# SHADER AND TEXTURES
# =============================================================================

func _check_shader(generator: Object) -> bool:
	var material: ShaderMaterial = generator.terrain_material as ShaderMaterial
	_expect(material != null and material.shader != null and material.shader.resource_path == SHADER_PATH, "the ground is drawn by its shader")
	if material == null or material.shader == null:
		return false
	# A shader that does not compile has no uniforms at all
	var known := {}
	for uniform in material.shader.get_shader_uniform_list():
		known[str(uniform.name)] = true
	_expect(known.size() >= 10, "the ground shader compiles (%d uniforms)" % known.size())
	var strangers: Array[String] = []
	for name in ["noise_map", "wind_map", "rock_light", "rock_dark", "scree_color", "soil_color", "lichen_color", "bed_height", "bed_dip", "growth", "wind_direction"]:
		if not known.has(name) or material.get_shader_parameter(name) == null:
			strangers.append(name)
	_expect(strangers.is_empty(), "the shader asks for what the generator gives it %s" % str(strangers))

	var code := ""
	for line in material.shader.code.split("\n"):
		code += line.get_slice("//", 0) + "\n"
	# Every read of a texture is written out once; noise() is the one that is
	# called from several places, so its own read does not count
	var reads := code.count("texture(") + code.count("textureLod(") - 1 + code.count("noise(") - 1
	_expect(reads > 0 and reads <= MOST_READS, "a pixel reads at most %d textures (%d)" % [MOST_READS, reads])
	_expect(not code.contains("hint_screen_texture") and not code.contains("hint_depth_texture") and not code.contains("SCREEN_TEXTURE") and not code.contains("DEPTH_TEXTURE"),
		"the ground reads neither the screen nor the depth: the browser would copy them")
	return true


func _check_textures(generator: Object) -> bool:
	for map in [["noise", generator._noise_map], ["wind", generator._wind_map]]:
		var texture: ImageTexture = map[1]
		_expect(texture != null and texture.get_width() == generator.NOISE_SIZE and texture.get_height() == generator.NOISE_SIZE, "the %s texture is there" % map[0])
		if texture == null:
			continue
		var image := texture.get_image()
		if image == null or image.is_empty():
			continue  # The dummy renderer of an older engine keeps no pictures
		_expect(image.has_mipmaps(), "the %s texture has mipmaps, so it does not flicker far away" % map[0])
		# A repeat must not end in a line: the step over the border is like any
		# other step
		var over := 0.0
		var inside := 0.0
		var last := image.get_width() - 1
		var half := image.get_width() / 2
		for i in range(image.get_width()):
			over += _difference(image.get_pixel(last, i), image.get_pixel(0, i))
			over += _difference(image.get_pixel(i, last), image.get_pixel(i, 0))
			inside += _difference(image.get_pixel(half, i), image.get_pixel(half + 1, i))
			inside += _difference(image.get_pixel(i, half), image.get_pixel(i, half + 1))
		_expect(inside > 0.0 and over < 2.0 * inside, "the %s texture repeats without a seam (%.1f over the border, %.1f inside)" % [map[0], over, inside])
	return true


func _difference(a: Color, b: Color) -> float:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) + absf(a.a - b.a)


# =============================================================================
# MESHES
# =============================================================================

## Every vertex of every finest mesh shows the cell it stands for
func _check_all_chunks(terrain: Object, generator: Object) -> bool:
	var wrong := 0
	var bad_traits := 0
	var bad_sums := 0
	var bad_seams := 0
	var bad_aprons := 0
	var seen := {}
	for coords in generator.chunk_meshes:
		var chunk: Object = terrain.chunks[coords]
		var res: int = chunk.resolution
		var arrays: Array = generator.chunk_lod_meshes[coords][0].surface_get_arrays(0)
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		var traits: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		for z in range(res + 1):
			for x in range(res + 1):
				var i := z * (res + 1) + x
				var cell: Object = terrain.get_grid_cell(coords, x, z)
				if cell == null:
					continue
				var ok := _near(colors[i], generator._type_shares[cell.surface_type])
				if x == res or z == res:
					bad_seams += 0 if ok else 1
				else:
					wrong += 0 if ok else 1
					seen[cell.surface_type] = true
				if absf(traits[i].y - generator._type_traits[cell.surface_type].y) > NEARLY:
					bad_traits += 1
				if _parts(colors[i]).min() < -NEARLY:
					bad_sums += 1
		bad_aprons += _count_bad_aprons(arrays, res)
	_expect(seen.size() >= 4, "the mountain shows several kinds of ground (%d)" % seen.size())
	_expect(wrong == 0, "each vertex shows the ground of its cell (%d wrong)" % wrong)
	_expect(bad_seams == 0, "the last row and column show the neighbour's ground (%d wrong)" % bad_seams)
	_expect(bad_traits == 0, "each vertex carries the state of its cell (%d wrong)" % bad_traits)
	_expect(bad_sums == 0, "the shares of rock, ice, scree and earth never exceed the whole (%d wrong)" % bad_sums)
	_expect(bad_aprons == 0, "the aprons look like the edge they hang from (%d wrong)" % bad_aprons)
	return true


## The coarser meshes: their shares lie between those of the cells round the
## vertex and still add up, and on the seam two chunks agree
func _check_coarse_meshes(terrain: Object, generator: Object) -> bool:
	var outside := 0
	var bad_sums := 0
	var bad_aprons := 0
	var changed := 0
	var disagree := 0
	var seams := 0
	var levels := 0
	for coords in generator.chunk_meshes:
		var chunk: Object = terrain.chunks[coords]
		var res: int = chunk.resolution
		var meshes: Array = generator.chunk_lod_meshes[coords]
		levels = meshes.size()
		for level in range(1, meshes.size()):
			var step := 1 << level
			var size := res / step
			var arrays: Array = meshes[level].surface_get_arrays(0)
			var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
			for gz in range(size + 1):
				for gx in range(size + 1):
					var c := colors[gz * (size + 1) + gx]
					if _parts(c).min() < -NEARLY * 2.0:
						bad_sums += 1
					var centre: Object = terrain.get_grid_cell(coords, gx * step, gz * step)
					if centre == null:
						continue
					# The strongest share belongs to some cell in reach
					var found := false
					var kind := _strongest(c)
					for dz in range(-step, step + 1):
						for dx in range(-step, step + 1):
							var near: Object = terrain.get_grid_cell(coords, gx * step + dx, gz * step + dz)
							if near != null and _strongest(generator._type_shares[near.surface_type]) == kind:
								found = true
					outside += 0 if found else 1
					if kind != _strongest(generator._type_shares[centre.surface_type]):
						changed += 1
			bad_aprons += _count_bad_aprons(arrays, size)
			# East edge against the neighbour's west edge, south against north
			for way in [Vector2i(1, 0), Vector2i(0, 1)]:
				if not generator.chunk_lod_meshes.has(coords + way):
					continue
				var other: PackedColorArray = generator.chunk_lod_meshes[coords + way][level].surface_get_arrays(0)[Mesh.ARRAY_COLOR]
				for i in range(size + 1):
					var here := i * (size + 1) + size if way.x == 1 else size * (size + 1) + i
					var there := i * (size + 1) if way.x == 1 else i
					if not _near(colors[here], other[there]):
						disagree += 1
					seams += 1
	_expect(levels == 3, "each chunk has two coarser meshes (%d meshes)" % levels)
	_expect(bad_sums == 0, "in the coarser meshes too the shares add up (%d wrong)" % bad_sums)
	_expect(outside == 0, "a coarse mesh shows only ground that is there (%d wrong)" % outside)
	_expect(changed > 0, "a coarse vertex stands for the cells round it, not for one (%d follow their neighbours)" % changed)
	_expect(seams > 0 and disagree == 0, "two chunks agree on the ground along their seam (%d of %d wrong)" % [disagree, seams])
	_expect(bad_aprons == 0, "the aprons of the coarser meshes look like their edges (%d wrong)" % bad_aprons)
	return true


## Vertices of the four aprons that differ from the edge vertex above them
func _count_bad_aprons(arrays: Array, size: int) -> int:
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var traits: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var surface := (size + 1) * (size + 1)
	if vertices.size() != surface + 4 * (size + 1):
		return 1
	var bad := 0
	for side in range(4):
		for i in range(size + 1):
			var edge: int = [i, size * (size + 1) + i, i * (size + 1), i * (size + 1) + size][side]
			var below := surface + side * (size + 1) + i
			if vertices[below].y >= vertices[edge].y or absf(vertices[below].x - vertices[edge].x) + absf(vertices[below].z - vertices[edge].z) > 0.01:
				bad += 1
			elif not _near(colors[below], colors[edge]) or traits[below].distance_to(traits[edge]) > NEARLY:
				bad += 1
	return bad


## No snow is caught on the rock below the snow line
func _check_snow_line(terrain: Object, generator: Object) -> bool:
	var types: Dictionary = _enums.SurfaceType
	var classifier: Object = terrain.surface_classifier
	var before: float = classifier.snow_line
	var coords: Vector2i = _chunk_with(terrain, types["ROCK_DRY"])
	var chunk: Object = terrain.chunks[coords]
	var counts: Array[int] = []
	for line in [-10000.0, 10000.0]:
		classifier.snow_line = line
		generator._fill_cell_ground(chunk)
		var with_snow := 0
		for x in range(chunk.resolution):
			for z in range(chunk.resolution):
				if chunk.cells[x][z].surface_type == types["ROCK_DRY"] and generator._cell_traits[z * (chunk.resolution + 1) + x].x > 0.0:
					with_snow += 1
		counts.append(with_snow)
	classifier.snow_line = before
	_expect(counts[0] > 0 and counts[1] == 0, "snow is caught on the rock above the snow line only (%d and %d cells)" % [counts[0], counts[1]])
	return true


# =============================================================================
# CHANGED GROUND
# =============================================================================

## An avalanche comes to rest: its debris is on the finest and the coarser mesh
func _check_debris(terrain: Object, generator: Object) -> bool:
	var types: Dictionary = _enums.SurfaceType
	var coords: Vector2i = _chunk_with(terrain, types["ROCK_DRY"])
	var chunk: Object = terrain.chunks[coords]
	var res: int = chunk.resolution
	var old_mesh: Object = generator.chunk_meshes[coords].mesh
	var middle: Vector3 = chunk.world_origin + Vector3(0.5, 0.0, 0.5) * chunk.chunk_size
	var at := Vector2(middle.x, middle.z)
	terrain.edit_heights(at, 15.0, func(_p: Vector2) -> float: return 1.5,
		func(cell: Object, delta: float) -> void: cell.debris_depth += delta)
	terrain.flush_pending_meshes()

	var mesh: Object = generator.chunk_meshes[coords].mesh
	_expect(mesh != old_mesh, "the chunk under the debris is built again")
	var wrong := 0
	var lying := 0
	var lumps: float = generator._type_traits[types["SNOW_PACKED"]].y
	for level in range(3):
		var step := 1 << level
		var size := res / step
		var arrays: Array = generator.chunk_lod_meshes[coords][level].surface_get_arrays(0)
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		var traits: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		for gz in range(size + 1):
			for gx in range(size + 1):
				if Vector2(gx, gz).distance_to(Vector2(size, size) * 0.5) * step * chunk.cell_size > 15.0 - 3.0 * step:
					continue
				var i := gz * (size + 1) + gx
				var cell: Object = terrain.get_grid_cell(coords, gx * step, gz * step)
				if cell.surface_type == types["SNOW_PACKED"]:
					lying += 1
				if _strongest(colors[i]) != 0 or absf(traits[i].y - lumps) > NEARLY:
					wrong += 1
	_expect(lying > 60, "debris lies on the ground (%d vertices)" % lying)
	_expect(wrong == 0, "where debris came to rest every mesh shows debris (%d wrong)" % wrong)
	_expect(generator.chunk_meshes[coords].material_override == generator.terrain_material, "the chunk built again keeps the material of the others")
	return true


## A bridge falls in: the meshes of the chunks it lay on show the ice that was
## under it
func _check_crevasse(terrain: Object, generator: Object) -> bool:
	var types: Dictionary = _enums.SurfaceType
	var bridged: Object = null
	for crevasse in terrain.glacier.crevasses:
		if crevasse.bridged and (bridged == null or crevasse.width > bridged.width):
			bridged = crevasse
	_expect(bridged != null, "the glacier has a bridged crevasse")
	if bridged == null:
		return false
	var points: PackedVector2Array = bridged.points
	var middle: Vector2 = points[points.size() / 2]
	var before := _ground_round(terrain, generator, middle, 10.0)
	terrain.carve_crevasse_section(bridged, middle, 12.0)
	terrain.flush_pending_meshes()
	var after := _ground_round(terrain, generator, middle, 10.0)
	var new_ice := 0
	var wrong := 0
	for p in after:
		if after[p][0] == types["ICE"] and before[p][0] != types["ICE"]:
			new_ice += 1
		if after[p][1] != _strongest(generator._type_shares[after[p][0]]):
			wrong += 1
	_expect(new_ice > 0, "where the bridge fell in there is ice now (%d vertices)" % new_ice)
	_expect(wrong == 0, "and the meshes show the ground as it is after the fall (%d of %d wrong)" % [wrong, after.size()])
	return true


## Kind of ground and what the finest mesh shows, by place, within a radius
func _ground_round(terrain: Object, generator: Object, center: Vector2, radius: float) -> Dictionary:
	var found := {}
	for coords in generator.chunk_meshes:
		var chunk: Object = terrain.chunks[coords]
		var res: int = chunk.resolution
		var colors := PackedColorArray()
		for x in range(res):
			for z in range(res):
				var cell: Object = chunk.cells[x][z]
				var p := Vector2(cell.position.x, cell.position.z)
				if p.distance_to(center) > radius:
					continue
				if colors.is_empty():
					colors = generator.chunk_lod_meshes[coords][0].surface_get_arrays(0)[Mesh.ARRAY_COLOR]
				found[p] = [cell.surface_type, _strongest(colors[z * (res + 1) + x])]
	return found


## Ground that changed its kind but not its height: update_area() alone
func _check_update_area(terrain: Object, generator: Object) -> bool:
	var types: Dictionary = _enums.SurfaceType
	var coords: Vector2i = _chunk_with(terrain, types["SNOW_FIRM"])
	var chunk: Object = terrain.chunks[coords]
	var middle: int = chunk.resolution / 2
	var place: int = middle * (chunk.resolution + 1) + middle
	var shown: Array[int] = []
	for type in [types["ICE"], types["SNOW_SOFT"]]:
		chunk.cells[middle][middle].surface_type = type
		generator.update_area(chunk.cells[middle][middle].position, 2.0)
		shown.append(_strongest(generator.chunk_meshes[coords].mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR][place]))
	_expect(shown[0] == 2 and shown[1] == 0, "a cell that freezes over looks like ice, and like snow once snow lies on it")
	return true


# =============================================================================
# MATERIAL
# =============================================================================

## One material for all, its colours those of the mountain, its noise kept
func _check_material(terrain: Object, generator: Object) -> bool:
	var palettes: GDScript = load("res://src/systems/terrain/mountain_palette.gd")
	var material: ShaderMaterial = generator.terrain_material
	var noise: Texture2D = material.get_shader_parameter("noise_map")
	var wind: Texture2D = material.get_shader_parameter("wind_map")
	_expect(noise != null and wind != null, "the material has its noise")
	var growth := {}
	var looks := {}
	for id in ["storm_peak", "knife_edge", "long_way_down"]:
		_main._ensure_terrain_loaded(id)
		await process_frame
		_expect(terrain.current_mountain == id, "%s is loaded" % id)
		var strangers := 0
		for coords in generator.chunk_meshes:
			if generator.chunk_meshes[coords].material_override != material:
				strangers += 1
		_expect(strangers == 0 and generator.terrain_material == material, "%s: all chunks share the one material (%d do not)" % [id, strangers])
		var palette: Object = palettes.for_mountain(id)
		_expect(material.get_shader_parameter("rock_light") == palette.rock_light
			and material.get_shader_parameter("rock_dark") == palette.rock_dark
			and material.get_shader_parameter("scree_color") == palette.scree
			and material.get_shader_parameter("soil_color") == palette.soil
			and material.get_shader_parameter("lichen_color") == palette.lichen
			and is_equal_approx(material.get_shader_parameter("bed_height"), palette.bed_height)
			and material.get_shader_parameter("bed_dip") == palette.bed_dip,
			"%s: the ground takes the colours and beds of its rock" % id)
		var blows: Vector2 = material.get_shader_parameter("wind_direction")
		_expect(absf(blows.length() - 1.0) < 0.001, "%s: the wind has a direction" % id)
		growth[id] = material.get_shader_parameter("growth")
		looks[id] = palette.rock_light
	_expect(looks["storm_peak"] != looks["knife_edge"], "two mountains are of different rock")
	_expect(growth["knife_edge"] > growth["long_way_down"], "more grows on the mild mountain than on the cold one (%.2f and %.2f)" % [growth["knife_edge"], growth["long_way_down"]])
	_expect(material.get_shader_parameter("noise_map") == noise and material.get_shader_parameter("wind_map") == wind, "the noise is made once and kept from mountain to mountain")
	return true


# =============================================================================
# HELPERS
# =============================================================================

## Snow, rock, ice, scree and earth
func _parts(share: Color) -> Array[float]:
	return [1.0 - share.r - share.g - share.b - share.a, share.r, share.g, share.b, share.a]


## Which of them wins: 0 snow, 1 rock, 2 ice, 3 scree, 4 earth
func _strongest(share: Color) -> int:
	var parts := _parts(share)
	return parts.find(parts.max())


func _near(a: Color, b: Color) -> bool:
	return maxf(maxf(absf(a.r - b.r), absf(a.g - b.g)), maxf(absf(a.b - b.b), absf(a.a - b.a))) <= NEARLY


## The chunk with the most cells of this kind
func _chunk_with(terrain: Object, type: int) -> Vector2i:
	var best := Vector2i.ZERO
	var most := -1
	for coords in terrain.chunks:
		var count := 0
		for column in terrain.chunks[coords].cells:
			for cell in column:
				if cell.surface_type == type:
					count += 1
		if count > most:
			most = count
			best = coords
	return best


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
