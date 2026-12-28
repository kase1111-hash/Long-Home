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
## The land beyond the map is layered like the mountain
const LAND_SHADER_PATH := "res://src/systems/environment/horizon_ground.gdshader"

## COLOR and UV come back from the mesh as they went in, but for one step of
## the bytes the engine stores colours in
const NEARLY := 0.006

## The most textures a pixel may read: more is too slow in a browser. Bare rock is
## what costs most to work out, so there it has to be fewer; the cells are read
## without a filter, two pictures at a time
const MOST_READS_SNOW := 6
const MOST_READS_ROCK := 3
const MOST_CELLS := 3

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
	_expect(_check_chance(), "chance: checked to the end")
	_expect(_check_textures(generator), "textures: checked to the end")
	_expect(_check_all_chunks(terrain, generator), "finest meshes: checked to the end")
	_expect(_check_coarse_meshes(terrain, generator), "coarser meshes: checked to the end")
	_expect(_check_blocks(terrain, generator), "blocks: checked to the end")
	_expect(_check_picture_detail(terrain, generator), "picture detail: checked to the end")
	_expect(_check_snow_line(terrain, generator), "snow line: checked to the end")
	_expect(_check_debris(terrain, generator), "debris: checked to the end")
	_expect(_check_crevasse(terrain, generator), "crevasse: checked to the end")
	_expect(_check_update_area(terrain, generator), "one area: checked to the end")
	_expect(await _check_material(terrain, generator), "material: checked to the end")
	_expect(_check_searches(terrain), "searches round a place: checked to the end")
	_expect(await _check_edit_in_parts(terrain), "an edit in parts: checked to the end")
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
	for name in ["noise_map", "wind_map", "cell_map", "third_cell_map", "rock_light", "rock_dark", "scree_color", "soil_color", "lichen_color", "bed_height", "bed_dip", "growth", "wind_direction"]:
		if not known.has(name) or material.get_shader_parameter(name) == null:
			strangers.append(name)
	_expect(strangers.is_empty(), "the shader asks for what the generator gives it %s" % str(strangers))

	var code := ""
	for line in material.shader.code.split("\n"):
		code += line.get_slice("//", 0) + "\n"
	# What a pixel of each kind of ground reads: what is asked for before the
	# kinds, and what the block of that kind asks for itself
	var kinds := {}
	for kind in ["rock > 0.0", "scree > 0.0", "ice > 0.0", "earth > 0.0", "snow_seen > 0.002"]:
		_expect(code.count("if (%s) {" % kind) == 1, "a pixel without it passes over the block for %s" % kind.get_slice(" ", 0))
		kinds[kind] = _block(code, "if (%s) {" % kind)
	var shared := code.substr(code.find("void fragment()"))
	for kind in kinds:
		shared = shared.replace(kinds[kind], "")
	# (Snow alone does without the noise that only borders and rock need)
	var beside_snow := _block(code, "if (!all_snow) {")
	_expect(_reads(beside_snow) == 1, "snow alone is spared one of the noises")
	var on_snow := _reads(shared) - 1 + _reads(kinds["snow_seen > 0.002"])
	_expect(on_snow > 0 and on_snow <= MOST_READS_SNOW, "snow reads at most %d pictures (%d)" % [MOST_READS_SNOW, on_snow])
	for kind in ["rock > 0.0", "scree > 0.0", "earth > 0.0"]:
		var on_rock: int = _reads(shared) + _reads(kinds[kind])
		_expect(on_rock > 0 and on_rock <= MOST_READS_ROCK, "bare ground reads at most %d (%d, %s)" % [MOST_READS_ROCK, on_rock, kind])
		_expect(kinds[kind].count("cells(") <= MOST_CELLS, "and looks for its cells %d times at most (%d)" % [MOST_CELLS, kinds[kind].count("cells(")])
	# On a fine screen the grain of the snow can still be seen where it is left out
	# on a coarse one
	_expect(code.contains("(far < 14.0 || px < 0.02 || "), "the grain of the snow ends where it is too small to be seen, not at a ring")
	# In a branch a GPU cannot tell by itself how fine a picture is to be read
	_expect(code.count("texture(") == 0 and code.count("textureLod(") > 0, "every read says how fine it is to be")
	_expect(_looped(code) == 0, "nothing is worked out over and over in a loop (%d)" % _looped(code))
	for pair in [["CELLS", generator.CELLS], ["CELL_PARTS", generator.CELL_PARTS], ["MAP_SIZE", generator.NOISE_SIZE]]:
		_expect(code.contains("const float %s = %.1f;" % pair), "the shader knows the size of its pictures: %s is %d" % pair)
	_expect(not code.contains("hint_screen_texture") and not code.contains("hint_depth_texture") and not code.contains("SCREEN_TEXTURE") and not code.contains("DEPTH_TEXTURE"),
		"the ground reads neither the screen nor the depth: the browser would copy them")
	return true


## The numbers for beds and crystals only look random: none may come round again
## within a face or a few steps
func _check_chance() -> bool:
	for path in [SHADER_PATH, LAND_SHADER_PATH]:
		var name: String = path.get_file()
		var code: String = (load(path) as Shader).code
		_expect(code.contains("bed_random = by_number(bed_id)"), "%s: beds take their numbers from by_number()" % name)
		var found := _numbers(code, "h = fract\\(n \\* ([\\d.]+) \\+ ([\\d.]+)\\);\\s*h \\*= h \\+ ([\\d.]+);\\s*return fract\\(h \\* h \\* vec3\\(([\\d.]+), ([\\d.]+), ([\\d.]+)\\)\\)")
		_expect(found.size() == 6, "%s: by_number() is read" % name)
		if found.size() != 6:
			return false
		for which in range(3):
			var tones: Array[float] = []
			for bed in range(-150, 150):
				var h := fposmod(bed * found[0] + found[1], 1.0)
				h *= h + found[2]
				tones.append(fposmod(h * h * found[3 + which], 1.0) - 0.5)
			var alike := 0.0
			var after := 0
			for apart in range(1, 41):
				var sum := 0.0
				for bed in range(tones.size() - apart):
					sum += tones[bed] * tones[bed + apart]
				# (A twelfth is the mean square of numbers spread evenly over -0.5 to 0.5)
				sum *= 12.0 / (tones.size() - apart)
				if absf(sum) > absf(alike):
					alike = sum
					after = apart
			_expect(absf(alike) < 0.35, "%s: the beds follow no pattern (number %d: %.2f alike after %d)" % [name, which, alike, after])
	var steps := _numbers((load(SHADER_PATH) as Shader).code, "fract\\(floor\\(crystal_at\\) \\* vec2\\(([\\d.]+), ([\\d.]+)\\)\\)")
	_expect(steps.size() == 2, "the crystals in the snow are read")
	for step in steps:
		var nearest := 1.0
		for apart in range(1, 401):
			nearest = minf(nearest, absf(apart * step - roundf(apart * step)))
		_expect(nearest > 0.001, "no two crystals within four metres are the same (%.5f)" % nearest)
	return true


## The numbers a pattern finds in a piece of the shader, none if it is not there
func _numbers(code: String, pattern: String) -> Array[float]:
	var numbers: Array[float] = []
	var found := RegEx.create_from_string(pattern).search(code)
	if found != null:
		for i in range(1, found.get_group_count() + 1):
			numbers.append(float(found.get_string(i)))
	return numbers


## What stands between the brace at the end of start and the one that closes it
func _block(code: String, start: String) -> String:
	var from := code.find(start)
	if from < 0:
		return ""
	from += start.length()
	var depth := 1
	var end := from
	while end < code.length() and depth > 0:
		depth += 1 if code[end] == "{" else (-1 if code[end] == "}" else 0)
		end += 1
	return code.substr(from, end - from)


## Pictures read in a piece of the shader, but for those in which cells lie
func _reads(code: String) -> int:
	return code.count("textureLod(") + code.count("noise(")


func _looped(code: String) -> int:
	return code.count("for (") + code.count("while (")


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
	return _check_cells(generator)


## The maps of the cells name the three nearest points for every part of the
## plane, over the edge of the picture too
func _check_cells(generator: Object) -> bool:
	var side: int = generator.CELLS * generator.CELL_PARTS
	var material: ShaderMaterial = generator.terrain_material
	var pictures: Array[Image] = []
	for name in ["cell_map", "third_cell_map"]:
		var texture: ImageTexture = material.get_shader_parameter(name)
		_expect(texture != null and texture.get_width() == side and texture.get_height() == side, "%s is there, %d pixels a side" % [name, side])
		var image: Image = texture.get_image() if texture != null else null
		if image == null or image.is_empty():
			return true  # The dummy renderer of an older engine keeps no pictures
		_expect(not image.has_mipmaps(), "%s has no mipmaps: the mean of two ways leads nowhere" % name)
		pictures.append(image)
	# The points themselves, from what the parts of the plane say of their nearest
	var points := {}
	for z in range(side):
		for x in range(side):
			points[_point_near(pictures[0], generator.CELL_PARTS, side, x, z, 0)] = true
	_expect(points.size() == generator.CELLS * generator.CELLS, "one point to each cell (%d)" % points.size())
	var wrong := 0
	var tried := 0
	var full := float(generator.CELLS)
	for i in range(0, side * side, 131):
		var x := i % side
		var z := i / side
		var here := (Vector2(x, z) + Vector2(0.5, 0.5)) / float(generator.CELL_PARTS)
		var distances: Array[float] = []
		for point: Vector2 in points:
			var way := (point - here).abs()
			way = Vector2(minf(way.x, full - way.x), minf(way.y, full - way.y))
			distances.append(way.length())
		distances.sort()
		var told: Array[float] = []
		for which in range(3):
			told.append(_way_to(pictures[which / 2], x, z, which % 2).length())
		told.sort()
		tried += 1
		for which in range(3):
			if absf(told[which] - distances[which]) > 0.001:
				wrong += 1
	_expect(tried > 400 and wrong == 0, "each part of the plane knows its three nearest points (%d of %d wrong)" % [wrong, tried * 3])
	return true


## The way from the middle of a pixel to one of the points it names, in cells
func _way_to(image: Image, x: int, z: int, which: int) -> Vector2:
	var pixel := image.get_pixel(x, z)
	var way := Vector2(pixel.r8, pixel.g8) if which == 0 else Vector2(pixel.b8, pixel.a8)
	return (way - Vector2(128.0, 128.0)) / 64.0


func _point_near(image: Image, parts: int, side: int, x: int, z: int, which: int) -> Vector2:
	var full := side / parts
	var point := (Vector2(x, z) + Vector2(0.5, 0.5)) / float(parts) + _way_to(image, x, z, which)
	return Vector2(fposmod(point.x, full), fposmod(point.y, full)).snapped(Vector2.ONE / 64.0)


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


## Four chunks that want the same coarse mesh are drawn as one: the same ground
## without the aprons between them, and none of it twice
func _check_blocks(terrain: Object, generator: Object) -> bool:
	var coords: Array = terrain.chunks.keys()
	var last: Vector2i = coords.reduce(func(a: Vector2i, b: Vector2i) -> Vector2i: return Vector2i(maxi(a.x, b.x), maxi(a.y, b.y)))
	var corner: Object = terrain.chunks[last]
	var eye: Vector3 = corner.world_origin + Vector3(corner.chunk_size, corner.max_elevation, corner.chunk_size)
	generator.update_lod(eye, false)
	var waiting: int = generator._blocks_to_join.size()
	var whole := _chunks_drawn(terrain, generator)
	_expect(waiting > 3 and whole.is_empty(), "chunks stand in for the blocks that are not joined yet (%d of them): %s" % [waiting, whole])
	generator._process(0.0)
	_expect(generator._blocks_to_join.size() == waiting - 1, "which are joined one a frame")
	generator.update_lod(eye)
	whole = _chunks_drawn(terrain, generator)
	_expect(generator._blocks_to_join.is_empty() and whole.is_empty(), "then every chunk is drawn once, in a block or alone: %s" % whole)

	var joined := 0
	var wrong := 0
	for block: Vector2i in generator._block_nodes:
		var node: MeshInstance3D = generator._block_nodes[block]
		if not node.visible:
			continue
		joined += 1
		if node.material_override != generator.terrain_material:
			wrong += 1
		# The ground of its chunks, corner by corner
		var arrays := node.mesh.surface_get_arrays(0)
		var here := {}
		var triangles := 0
		for z in range(2):
			for x in range(2):
				var chunk: Vector2i = generator._corner_of(block) + Vector2i(x, z)
				var own: Array = generator.chunk_lod_meshes[chunk][generator.get_chunk_lod(chunk)].surface_get_arrays(0)
				for i in own[Mesh.ARRAY_INDEX]:
					here[((own[Mesh.ARRAY_VERTEX][i] + terrain.chunks[chunk].world_origin) * 100.0).round()] = true
				triangles += own[Mesh.ARRAY_INDEX].size() / 3
		for i in arrays[Mesh.ARRAY_INDEX]:
			var at: Vector3 = ((arrays[Mesh.ARRAY_VERTEX][i] + node.position) * 100.0).round()
			if not here.has(at):
				wrong += 1
		if arrays[Mesh.ARRAY_INDEX].size() / 3 >= triangles:
			wrong += 1
	_expect(joined > 3 and wrong == 0, "%d blocks have the vertices of their chunks and fewer triangles (%d wrong)" % [joined, wrong])

	# From very far off nothing is left to be drawn chunk by chunk, not at the edges either
	generator.update_lod(eye + Vector3.UP * 9000.0)
	var alone := 0
	for chunk: Vector2i in terrain.chunks:
		alone += int(generator.chunk_meshes[chunk].visible)
	_expect(alone == 0 and _chunks_drawn(terrain, generator).is_empty(), "the blocks cover the whole map (%d chunks beside them)" % alone)
	generator.update_lod(eye)

	# Ground that changes comes out of its block until the next look at the distances
	var changed: Vector2i = generator._corner_of(generator._block_nodes.keys()[0])
	generator.rebuild_chunk(changed)
	whole = _chunks_drawn(terrain, generator)
	_expect(whole.is_empty(), "a chunk built again is drawn as it is now: %s" % whole)
	generator.update_lod(eye)
	return true


## What is wrong with the chunks drawn now: each is to be seen once
func _chunks_drawn(terrain: Object, generator: Object) -> String:
	for coords: Vector2i in terrain.chunks:
		var node: MeshInstance3D = generator._block_nodes.get(generator._block_of(coords))
		var in_block := node != null and node.visible
		if generator.chunk_meshes[coords].visible == in_block:
			return "%s is drawn %s" % [coords, "twice" if in_block else "nowhere"]
	return ""


## Fewer details, coarser ground nearer by
func _check_picture_detail(terrain: Object, generator: Object) -> bool:
	var picture_quality := load("res://src/systems/settings/picture_quality.gd") as GDScript
	var levels: Dictionary = picture_quality.Detail
	_expect(generator.is_in_group(picture_quality.GROUP), "the ground hears how much the picture may cost")
	var eye: Vector3 = terrain.corridor[terrain.corridor.size() / 2]
	var before: Array = generator.lod_distances.duplicate()
	var triangles: Array[int] = []
	for level in [levels.HIGH, levels.MEDIUM, levels.LOW, levels.HIGH]:
		generator.set_picture_detail(level)
		generator.update_lod(eye)
		var count := 0
		for coords in terrain.chunks:
			count += generator.chunk_lod_meshes[coords][generator.get_chunk_lod(coords)].surface_get_array_index_len(0) / 3
		triangles.append(count)
	_expect(triangles[1] < triangles[0] and triangles[2] < triangles[1] and triangles[3] == triangles[0],
		"with less detail it has fewer triangles, and with all of it as many as before (%s)" % [triangles])
	_expect(generator.lod_distances == before, "which is how it was built")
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
	var debris := _debris_round(terrain, at, 15.0, 1.5)
	terrain.apply_height_deltas(debris, debris)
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
	var vertex: int = chunk.first_vertex + middle * terrain.grid.width + middle
	for type in [types["ICE"], types["SNOW_SOFT"]]:
		terrain.grid.surfaces[vertex] = type
		terrain._forget_cells()
		generator.update_area(terrain.grid.position_of(vertex), 2.0)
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
	var cells: Texture2D = material.get_shader_parameter("cell_map")
	_expect(noise != null and wind != null and cells != null, "the material has its noise and its cells")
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
	_expect(material.get_shader_parameter("noise_map") == noise and material.get_shader_parameter("wind_map") == wind and material.get_shader_parameter("cell_map") == cells, "the noise is made once and kept from mountain to mountain")
	return true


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


## The vertices within radius of a point, each with the same metres on it
func _debris_round(terrain: Object, at: Vector2, radius: float, metres: float) -> Dictionary:
	var debris := {}
	var lo: Vector2i = terrain.vertex_key(at - Vector2.ONE * radius)
	var hi: Vector2i = terrain.vertex_key(at + Vector2.ONE * radius)
	for z in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			if (terrain.vertex_position(Vector2i(x, z)) as Vector2).distance_to(at) <= radius:
				debris[Vector2i(x, z)] = metres
	return debris


## The cells round a place and the nearest exit zone are those that asking
## every cell of the mountain gives: over a chunk, at its corner, off the map and
## where the nearest exit zone lies in the next chunk
func _check_searches(terrain: Object) -> bool:
	var all: Array[Object] = []
	var in_chunk := {}
	for coords in terrain.chunks:
		in_chunk[coords] = []
		for column in terrain.chunks[coords].cells:
			for cell in column:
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
