extends SceneTree
## Headless checks for how the ground is drawn and what stands under it: the
## shares each kind of ground puts on a vertex, that meshes of every fineness
## show the heights and surfaces of the grid and meet at their edges, that the
## whole mountain has its ground from afar and its colliders as soon as it is
## loaded, in slices or at once, that whoever rides down it never sees a hole and
## never waits, that ground which changed is drawn and stood on as it is now,
## that all of it shares one material which follows the mountain, and that the
## ground shader understands all of it.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_ground_mesh.gd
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

## The longest mountain, 3.6 km of it and with a glacier; and one that is made
## up for an unknown name, 640 m square
const MOUNTAIN := "long_way_down"
const SMALL := "a_small_one"

## Riding speed (metres a second), and a second in frames
const PACE := 25.0
const FRAMES := 60.0

## No piece of the work may be longer than this on the machine it is meant for
## (microseconds), and what _time_sums() takes there
const LONGEST_PIECE := 1000.0
const SUMS_USEC := 1000.0

## A time that never comes
const NEVER := 1 << 62

## Nothing lies or grows on the ground here: it is not what is looked at
const NOTHING_ON_IT := """
extends TerrainScatter

var grown := {}

func _ready() -> void:
	pass

func rebuild(_service: TerrainService) -> void:
	pass

func start_mountain() -> void:
	grown.clear()

func mountain_step(_budget_us: int) -> bool:
	return true
"""

## Or something does, chunk by chunk, and all of it once more after start_mountain
const GROWS_AGAIN := """

func detail_step(coords: Vector2i, _budget_us: int) -> bool:
	grown[coords] = true
	return true

func has_detail(coords: Vector2i) -> bool:
	return grown.has(coords)

func drop_detail(coords: Vector2i) -> void:
	grown.erase(coords)
"""

var _enums: Node
var _terrain: Node
var _generator: Node3D
var _failures: Array[String] = []
var _checks := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_enums = root.get_node_or_null("/root/GameEnums")
	if _enums == null or root.get_node_or_null("/root/ServiceLocator") == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	root.add_child((load("res://src/data/mountain_database.gd") as GDScript).new())
	_terrain = (load("res://src/systems/terrain/terrain_service.gd") as GDScript).new()
	root.add_child(_terrain)
	await process_frame
	var bare := GDScript.new()
	bare.source_code = NOTHING_ON_IT
	bare.reload()
	_terrain.scatter.queue_free()
	_terrain.scatter = bare.new()
	_terrain.add_child(_terrain.scatter)
	_generator = _terrain.generator
	# Time passes only where a check lets it
	_terrain.set_process(false)
	_generator.set_process(false)

	_terrain.load_terrain(MOUNTAIN)
	_expect(_terrain.current_mountain == MOUNTAIN and _terrain.chunk_count.y > 50, "the mountain is there")
	if _terrain.current_mountain != MOUNTAIN:
		_finish("no terrain to look at")
		return

	# A script error ends a function early, and what it would have checked goes
	# unsaid: so each says at its very end that it got there
	_expect(_check_types(_generator), "kinds of ground: checked to the end")
	_expect(_check_shader(_generator), "shader: checked to the end")
	_expect(_check_chance(), "chance: checked to the end")
	_expect(_check_textures(_generator), "textures: checked to the end")
	_expect(await _check_colliders(), "colliders: checked to the end")
	_expect(_check_from_afar(), "ground from afar: checked to the end")
	_expect(_check_closer_look(), "a closer look: checked to the end")
	_expect(_check_fine_meshes(), "finest meshes: checked to the end")
	_expect(_check_meeting(), "edges: checked to the end")
	_expect(await _check_ride(), "ride: checked to the end")
	_expect(_check_picture_detail(), "picture detail: checked to the end")
	_expect(_check_dropping(), "dropping detail: checked to the end")
	_expect(_check_snow_line(), "snow line: checked to the end")
	_expect(await _check_debris(), "debris: checked to the end")
	_expect(_check_crevasse(), "crevasse: checked to the end")
	_expect(_check_border(), "border: checked to the end")
	_expect(await _check_undoing(), "undoing: checked to the end")
	_expect(_check_slices(), "slices: checked to the end")
	_expect(_check_joined(), "joined chunks: checked to the end")
	_expect(_check_gaps(), "missing chunks: checked to the end")
	_expect(_check_material(), "material: checked to the end")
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
# WHAT STANDS UNDER IT
# =============================================================================

## Every chunk of the mountain has its collider as soon as it is loaded, whether
## or not anybody is near, and a ray meets it where grid.height_at says
func _check_colliders() -> bool:
	var grid: Object = _terrain.grid
	var colliders: Dictionary = _generator.chunk_colliders
	_expect(colliders.size() == _terrain.chunks.size() and colliders.size() > 600, "every chunk has something to stand on (%d of %d)" % [colliders.size(), _terrain.chunks.size()])
	var uneven := 0
	for coords: Vector2i in colliders:
		var holder: CollisionShape3D = colliders[coords].get_child(0)
		if holder.scale != Vector3.ONE * grid.cell_size:
			uneven += 1
	_expect(uneven == 0, "all of them are scaled alike to all sides (%d are not)" % uneven)

	await physics_frame
	await physics_frame
	var space := root.get_world_3d().direct_space_state
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var worst := 0.0
	var missed := 0
	for i in range(600):
		var x := rng.randf_range(1.0, grid.width - 3.0)
		var z := rng.randf_range(1.0, grid.depth - 3.0)
		var at := Vector3(grid.origin.x + x * grid.cell_size, 0.0, grid.origin.y + z * grid.cell_size)
		var height: float = grid.height_at(at)
		var query := PhysicsRayQueryParameters3D.create(Vector3(at.x, height + 60.0, at.z), Vector3(at.x, height - 60.0, at.z), 1)
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			missed += 1
		else:
			worst = maxf(worst, absf(hit.position.y - height))
	# (Now and then a ray slips through where two triangles meet)
	_expect(missed <= 3 and worst < 0.02, "they are as high as the grid says (%.3f m off at worst, %d of 600 rays met nothing)" % [worst, missed])
	return true


# =============================================================================
# MESHES
# =============================================================================

## The tiles that are there from the start: all of the mountain at 8, 16 and 32 m
func _check_from_afar() -> bool:
	var tiles: Array = _generator._tiles
	_expect(tiles.size() == 4, "there are tiles of 1, 2, 4 and 8 chunks a side (%d sizes)" % tiles.size())
	var shares: PackedColorArray = _generator._type_shares
	var chunks: int = _terrain.chunks.size()
	for size in range(1, tiles.size()):
		var covered := 0
		var level: int = size + 1
		var looks: Array = _generator.LOOKS_FAR if level == 4 else _generator.LOOKS
		var wrong := 0
		var strangers := 0
		var changed := 0
		var bad_sums := 0
		var bad_aprons := 0
		for tile: Object in tiles[size].values():
			covered += tile.area.size.x * tile.area.size.y
			if not tile.meshes.has(level):
				wrong += 1
				continue
			var arrays: Array = tile.meshes[level].surface_get_arrays(0)
			wrong += _wrong_heights(arrays, tile.area, level)
			bad_aprons += _count_bad_aprons(arrays, _shape(tile.area, level), _generator.SKIRTS[level])
			# The strongest share belongs to some cell in reach
			var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
			var shape := _shape(tile.area, level)
			for gz in range(0, shape.y + 1, 3):
				for gx in range(0, shape.x + 1, 3):
					var color := colors[gz * (shape.x + 1) + gx]
					if _parts(color).min() < -NEARLY * 2.0:
						bad_sums += 1
					var kind := _strongest(color)
					var step := 1 << level
					var middle: Vector2i = tile.area.position * _terrain.grid.chunk_resolution + Vector2i(gx, gz) * step
					var found := false
					for dz: int in looks:
						for dx: int in looks:
							found = found or _strongest(shares[_terrain.grid.surfaces[_vertex(middle + Vector2i(dx, dz))]]) == kind
					strangers += 0 if found else 1
					changed += 0 if kind == _strongest(shares[_terrain.grid.surfaces[_vertex(middle)]]) else 1
		var name := "a vertex every %d m" % (2 << level)
		_expect(covered == chunks and wrong == 0, "%s: %d chunks of %d are there, at the heights of the grid (%d wrong)" % [name, covered, chunks, wrong])
		_expect(strangers == 0 and bad_sums == 0, "%s: only ground that is there is shown (%d wrong, %d do not add up)" % [name, strangers, bad_sums])
		_expect(changed > 0, "%s: a vertex stands for the ground round it, not for one place (%d follow their neighbours)" % [name, changed])
		_expect(bad_aprons == 0, "%s: the aprons look like the edges they hang from (%d wrong)" % [name, bad_aprons])
	var early := 0
	for coords: Vector2i in _terrain.chunks:
		early += int(_generator.has_detail(coords))
	_expect(early > 0 and early < 30, "and finer ones only where one sets out (%d chunks)" % early)
	return true


## A place seen from afar has the same colours before and after somebody has looked
## at it closely: they do not leap as the climber comes nearer
func _check_closer_look() -> bool:
	var area: Rect2i = _generator._tiles[3][Vector2i(0, 3)].area
	var tiles := []
	for size in range(1, 4):
		for tile: Object in _generator._tiles[size].values():
			if area.encloses(tile.area):
				tiles.append(tile)
	var first_reading: PackedByteArray = _terrain.grid.surfaces.duplicate()
	var around := area.grow(1)
	for z in range(around.position.y, around.end.y):
		for x in range(around.position.x, around.end.x):
			if _terrain.chunks.has(_terrain.first_chunk + Vector2i(x, z)):
				_terrain.ensure_analysed(_terrain.first_chunk + Vector2i(x, z))
	var learned := 0
	for i in range(first_reading.size()):
		learned += int(first_reading[i] != _terrain.grid.surfaces[i])
	_expect(learned > 10000, "looked at closely, the ground is another one in many places (%d vertices)" % learned)
	var leaps := {}
	var vertices := {}
	for tile: Object in tiles:
		var before: PackedColorArray = tile.meshes[tile.level].surface_get_arrays(0)[Mesh.ARRAY_COLOR]
		var sheet: Object = _generator._new_sheet(tile, tile.level)
		_generator._add_rows(sheet, NEVER)
		for i in range((sheet.columns + 1) * (sheet.rows + 1)):
			var a := _parts(before[i])
			var b := _parts(sheet.shares[i])
			var most := 0.0
			for k in range(a.size()):
				most = maxf(most, absf(a[k] - b[k]))
			leaps[tile.level] = leaps.get(tile.level, 0) + int(most > 0.3)
			vertices[tile.level] = vertices.get(tile.level, 0) + 1
	for level: int in leaps:
		_expect(leaps[level] < 0.02 * vertices[level], "with a vertex every %d m its colours are the same from afar (%d of %d leap)" % [2 << level, leaps[level], vertices[level]])
	_expect(leaps.size() == 3, "at all three distances")
	return true


## Every vertex of a finest mesh shows the ground of its place, and the triangles
## between them lie where height_at says
func _check_fine_meshes() -> bool:
	var grid: Object = _terrain.grid
	var wrong := 0
	var wrong_shares := 0
	var bad_traits := 0
	var bad_aprons := 0
	var off := 0.0
	var seen := {}
	var looked_at := 0
	var by_a_wall := 0
	var by_a_wall_further_off := 0
	var white_further_off := 0
	var types: PackedColorArray = _generator._type_shares
	var snow_line: float = _terrain.surface_classifier.snow_line
	for coords: Vector2i in _some_chunks():
		_make_detail(coords)
		var tile: Object = _generator._chunk_at(coords)
		var level := looked_at % 2
		looked_at += 1
		var arrays: Array = tile.meshes[level].surface_get_arrays(0)
		var shape := _shape(tile.area, level)
		wrong += _wrong_heights(arrays, tile.area, level)
		bad_aprons += _count_bad_aprons(arrays, shape, _generator.SKIRTS[level])
		if level == 1:
			var drawn: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
			for i in range((shape.x + 1) * (shape.y + 1)):
				var at: Vector2i = tile.area.position * grid.chunk_resolution + 2 * Vector2i(i % (shape.x + 1), i / (shape.x + 1))
				if grid.surfaces[_vertex(at)] <= _terrain.surface_classifier.SNOW_LAST and _is_by_a_wall(at, 2):
					by_a_wall_further_off += 1
					white_further_off += int(not _near(drawn[i], _generator.SNOW_BY_A_WALL))
		if level == 0:
			var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
			var traits: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for z in range(shape.y + 1):
				for x in range(shape.x + 1):
					var i := z * (shape.x + 1) + x
					# (At the last row and column that is the neighbour's ground)
					var at: Vector2i = tile.area.position * grid.chunk_resolution + Vector2i(x, z)
					var surface: int = grid.surfaces[_vertex(at)]
					seen[surface] = true
					if surface <= _terrain.surface_classifier.SNOW_LAST and _is_by_a_wall(at):
						by_a_wall += 1
						wrong_shares += int(not _near(colors[i], _generator.SNOW_BY_A_WALL))
					elif not _near(colors[i], types[surface]):
						wrong_shares += 1
					if traits[i].distance_to(_generator.traits_of(surface, vertices[i].y < snow_line)) > NEARLY:
						bad_traits += 1
			# In the middle of either triangle of some squares
			var corners: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			for t in range(0, shape.x * shape.y * 6, 51):
				var middle: Vector3 = (vertices[corners[t]] + vertices[corners[t + 1]] + vertices[corners[t + 2]]) / 3.0 + tile.node.position
				if middle.x < _terrain.terrain_bounds_max.x and middle.z < _terrain.terrain_bounds_max.z:
					off = maxf(off, absf(middle.y - grid.height_at(middle)))
	_expect(looked_at > 40 and seen.size() >= 4, "%d chunks with their detail show several kinds of ground (%d)" % [looked_at, seen.size()])
	_expect(wrong == 0, "each vertex is where the grid has it (%d wrong)" % wrong)
	_expect(off < 0.01, "and so is the ground between them (%.3f m off at worst)" % off)
	_expect(wrong_shares == 0, "each vertex shows the ground of its place (%d wrong)" % wrong_shares)
	_expect(by_a_wall > 0, "snow by a wall of rock looks like rock with snow on it, and does not climb the wall (%d places)" % by_a_wall)
	_expect(by_a_wall_further_off > 0 and white_further_off == 0, "nor does it in the meshes that take over further off (%d of %d places do)" % [white_further_off, by_a_wall_further_off])
	_expect(bad_traits == 0, "and carries the state it is in (%d wrong)" % bad_traits)
	_expect(bad_aprons == 0, "the aprons look like the edge they hang from (%d wrong)" % bad_aprons)
	return true


## Whether the ground goes up or down steeply to one side of this vertex, off the
## ice and inside the rim of the mountain, in a mesh with a vertex every `step`
func _is_by_a_wall(at: Vector2i, step: int = 1) -> bool:
	if at.x <= 0 or at.y <= 0 or at.x >= _terrain.grid.width - 1 or at.y >= _terrain.grid.depth - 1:
		return false
	var heights: PackedFloat32Array = _terrain.grid.heights
	var cell: float = _terrain.grid.cell_size * step
	var here := heights[_vertex(at)]
	var rim := Vector2i(_terrain.grid.width - 1, _terrain.grid.depth - 1)
	var beside := func(way: Vector2i) -> float:
		return heights[_vertex((at + way * step).clamp(Vector2i.ZERO, rim))]
	var west: float = beside.call(Vector2i.LEFT)
	var east: float = beside.call(Vector2i.RIGHT)
	var north: float = beside.call(Vector2i.UP)
	var south: float = beside.call(Vector2i.DOWN)
	var most := maxf(maxf(absf(west - here), absf(east - here)), maxf(absf(north - here), absf(south - here)))
	return (
		most > _generator.BY_A_WALL * cell
		and Vector2(east - west, south - north).length_squared() > _generator.MAY_BE_BY_A_WALL * 4.0 * cell * cell
		and not _terrain.surface_classifier.is_glacier(_vertex(at))
	)


## Neighbours of one level share their edge: heights, normals and ground
func _check_meeting() -> bool:
	var apart := {}
	var edges := 0
	for size in range(_generator._tiles.size()):
		var tiles: Dictionary = _generator._tiles[size]
		for place: Vector2i in tiles:
			for way: Vector2i in [Vector2i(1, 0), Vector2i(0, 1)]:
				var other: Object = tiles.get(place + way)
				if other == null:
					continue
				for level: int in tiles[place].meshes:
					if not other.meshes.has(level):
						continue
					var here := _edge_of(tiles[place], level, way.x == 1, true)
					var there := _edge_of(other, level, way.x == 1, false)
					edges += 1
					for i in range(mini(here.size(), there.size())):
						if here[i][0].distance_to(there[i][0]) > 0.001:
							apart["heights"] = apart.get("heights", 0) + 1
						if here[i][1].dot(there[i][1]) < 0.999:
							apart["normals"] = apart.get("normals", 0) + 1
						if not _near(here[i][2], there[i][2]) or here[i][3].distance_to(there[i][3]) > NEARLY:
							apart["ground"] = apart.get("ground", 0) + 1
	_expect(edges > 200 and apart.is_empty(), "equally fine neighbours meet without a seam (%d edges, not alike: %s)" % [edges, apart])
	return true


## An edge of a tile: place, normal, shares and traits of its vertices
func _edge_of(tile: Object, level: int, is_east_west: bool, is_far: bool) -> Array:
	var arrays: Array = tile.meshes[level].surface_get_arrays(0)
	var shape := _shape(tile.area, level)
	var corner: Vector3 = Vector3(tile.area.position.x, 0.0, tile.area.position.y) * _terrain.chunk_size
	var edge := []
	for i in range((shape.y if is_east_west else shape.x) + 1):
		var at := i * (shape.x + 1) + (shape.x if is_far else 0) if is_east_west else (shape.y * (shape.x + 1) if is_far else 0) + i
		edge.append([arrays[Mesh.ARRAY_VERTEX][at] + corner, arrays[Mesh.ARRAY_NORMAL][at], arrays[Mesh.ARRAY_COLOR][at], arrays[Mesh.ARRAY_TEX_UV][at]])
	return edge


## Vertices that are not where the grid has them
func _wrong_heights(arrays: Array, area: Rect2i, level: int) -> int:
	var grid: Object = _terrain.grid
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var shape := _shape(area, level)
	if vertices.size() != (shape.x + 1) * (shape.y + 1) + 2 * (shape.x + 1) + 2 * (shape.y + 1):
		return vertices.size()
	var wrong := 0
	var step := 1 << level
	for z in range(shape.y + 1):
		for x in range(shape.x + 1):
			var height: float = grid.heights[_vertex(area.position * grid.chunk_resolution + Vector2i(x, z) * step)]
			var expected := Vector3(x * step * grid.cell_size, height, z * step * grid.cell_size)
			if not vertices[z * (shape.x + 1) + x].is_equal_approx(expected):
				wrong += 1
	return wrong


## Vertices of the four aprons that differ from the edge vertex above them
func _count_bad_aprons(arrays: Array, shape: Vector2i, deep: float) -> int:
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var traits: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var row := shape.x + 1
	var below := row * (shape.y + 1)
	var bad := 0
	for side in range(4):
		for i in range(row if side < 2 else shape.y + 1):
			var edge: int = [i, shape.y * row + i, i * row, i * row + shape.x][side]
			if not vertices[below].is_equal_approx(vertices[edge] - Vector3(0.0, deep, 0.0)):
				bad += 1
			elif not _near(colors[below], colors[edge]) or traits[below].distance_to(traits[edge]) > NEARLY:
				bad += 1
			below += 1
	return bad


# =============================================================================
# WHAT IS DRAWN
# =============================================================================

## Down the whole mountain at riding speed: at every moment all of the ground is
## drawn, once, with no crack beside it that its apron does not hide; the finest
## meshes are there before one comes to them; and no frame waits for them
func _check_ride() -> bool:
	for coords: Vector2i in _generator._tiles[0]:
		_generator.drop_detail(coords + _terrain.first_chunk)
	_terrain._detail.forget()
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	var from: Vector3 = _terrain.start_position
	var to: Vector3 = _terrain.goal_position
	var frames := int(absf(to.z - from.z) / PACE * FRAMES)
	_terrain.ensure_area(from, 96.0)
	var holes: Array[String] = []
	var cracks: Array[String] = []
	var coarse := 0
	var known := {}
	var times := PackedInt32Array()
	var looks := PackedInt32Array()
	var most_nodes := 0
	var fine_most := 0
	for frame in range(frames):
		var part := float(frame) / frames
		var eye := from.lerp(to, part)
		eye.y = _terrain.get_height_at(eye) + 1.7
		camera.global_position = eye
		_terrain.set_focus(eye, (to - from).normalized() * PACE)
		var started := Time.get_ticks_usec()
		_terrain._process(1.0 / FRAMES)
		var half_way := Time.get_ticks_usec()
		_generator._process(1.0 / FRAMES)
		if half_way - started > 100:
			times.append(half_way - started)
		if Time.get_ticks_usec() - half_way > 50:
			looks.append(Time.get_ticks_usec() - half_way)
		if frame % 10 == 0:
			var drawn := _drawn(holes)
			if frame % 60 == 0:
				_find_cracks(drawn, known, cracks)
			var under: Vector2i = _terrain.chunk_coords_at(eye) - _terrain.first_chunk
			if drawn.get(under, 9) != 0:
				coarse += 1
			most_nodes = maxi(most_nodes, _generator.mesh_parent.get_child_count())
			var fine := 0
			for tile: Object in _generator._tiles[0].values():
				fine += int(tile.has_detail)
			fine_most = maxi(fine_most, fine)
		if frame % 300 == 299:
			# (What is freed goes at the end of a frame)
			await process_frame
	camera.queue_free()
	_expect(frames > 7000 and holes.is_empty(), "in %d frames down %.1f km there is never a hole nor ground drawn twice %s" % [frames, absf(to.z - from.z) / 1000.0, str(holes.slice(0, 3))])
	_expect(cracks.is_empty(), "between fine and coarse ground an apron hides every crack %s" % str(cracks.slice(0, 3)))
	_expect(coarse == 0, "the ground under one's feet is always the finest (%d of %d times it is not)" % [coarse, frames / 10])
	_expect(fine_most < 160, "and what lies behind is let go of (at most %d chunks have detail)" % fine_most)
	times.sort()
	looks.sort()
	for kind: Array in [["the detail", times, _terrain._detail.BUDGET_USEC], ["what is seen of it", looks, _generator.BUDGET_USEC]]:
		var took: PackedInt32Array = kind[1]
		print("[test_ground_mesh] %s was worked on in %d frames: half of them took up to %d us, 19 of 20 up to %d, the longest %d" % [kind[0], took.size(), took[took.size() / 2], took[took.size() * 95 / 100], took[-1]])
		_expect(took[took.size() / 2] < kind[2] * 1.3, "%s keeps to its time" % kind[0])
	print("[test_ground_mesh] at most %d nodes" % most_nodes)
	return true


## Which level each chunk is drawn at, from what stands in the scene (chunk ->
## level); chunks drawn twice, wrongly or not at all go to complaints
func _drawn(complaints: Array[String]) -> Dictionary:
	var found := {}
	var grid: Object = _terrain.grid
	for node: MeshInstance3D in _generator.mesh_parent.get_children():
		if not node.visible or node.is_queued_for_deletion():
			continue
		if node.mesh == null:
			complaints.append("%s has no mesh" % node.name)
			continue
		var box := node.mesh.get_aabb()
		var chunk: float = _terrain.chunk_size
		var area := Rect2i(
			roundi((node.position.x + box.position.x - grid.origin.x) / chunk), roundi((node.position.z + box.position.z - grid.origin.y) / chunk),
			roundi(box.size.x / chunk), roundi(box.size.z / chunk))
		var level := -1
		for k in range(5):
			var shape := _shape(area, k)
			if node.mesh.surface_get_array_index_len(0) == (shape.x * shape.y + 2 * shape.x + 2 * shape.y) * 6:
				level = k
		if level < 0:
			complaints.append("%s has an odd mesh" % node.name)
		for z in range(area.position.y, area.end.y):
			for x in range(area.position.x, area.end.x):
				if found.has(Vector2i(x, z)):
					complaints.append("%s is drawn twice" % Vector2i(x, z))
				found[Vector2i(x, z)] = level
	for z in range(grid.squares.y):
		for x in range(grid.squares.x):
			if grid.has_square(Vector2i(x, z)) != found.has(Vector2i(x, z)):
				complaints.append("%s is drawn %s" % [Vector2i(x, z), "without ground" if found.has(Vector2i(x, z)) else "nowhere"])
	return found


## Where two levels meet, the higher edge has to have an apron that reaches down
## to the other one. (known: what was found out about an edge before)
func _find_cracks(drawn: Dictionary, known: Dictionary, complaints: Array[String]) -> void:
	for square: Vector2i in drawn:
		for way: Vector2i in [Vector2i(1, 0), Vector2i(0, 1)]:
			var other: int = drawn.get(square + way, -1)
			var level: int = drawn[square]
			if other < 0 or other == level:
				continue
			var key := [square, way, level, other]
			if not known.has(key):
				known[key] = _is_open(square, way, level, other)
			if known[key]:
				complaints.append("between %s and %s, levels %d and %d" % [square, square + way, level, other])


func _is_open(square: Vector2i, way: Vector2i, level: int, other: int) -> bool:
	var res: int = _terrain.grid.chunk_resolution
	var corner := (square + way) * res
	var along := Vector2i(way.y, way.x)
	for k in range(res + 1):
		var higher := _on_edge(corner, along, k, level) - _on_edge(corner, along, k, other)
		if higher > _generator.SKIRTS[level] or -higher > _generator.SKIRTS[other]:
			return true
	return false


## Height of a mesh of this level at a point of an edge
func _on_edge(corner: Vector2i, along: Vector2i, k: int, level: int) -> float:
	var step := 1 << level
	var before := k / step * step
	var from: float = _terrain.grid.heights[_vertex(corner + along * before)]
	if before == k:
		return from
	return lerpf(from, _terrain.grid.heights[_vertex(corner + along * (before + step))], float(k - before) / step)


## Fewer details, coarser ground nearer by
func _check_picture_detail() -> bool:
	var picture_quality := load("res://src/systems/settings/picture_quality.gd") as GDScript
	var levels: Dictionary = picture_quality.Detail
	_expect(_generator.is_in_group(picture_quality.GROUP), "the ground hears how much the picture may cost")
	var eye: Vector3 = _terrain.corridor[_terrain.corridor.size() / 2]
	_terrain.ensure_area(eye, 224.0)
	var before: Array = _generator.lod_distances.duplicate()
	var triangles: Array[int] = []
	var complaints: Array[String] = []
	for level in [levels.HIGH, levels.MEDIUM, levels.LOW, levels.HIGH]:
		_generator.set_picture_detail(level)
		_generator.update_lod(eye)
		_drawn(complaints)
		var count := 0
		for node: MeshInstance3D in _generator.mesh_parent.get_children():
			if node.visible:
				count += node.mesh.surface_get_array_index_len(0) / 3
		triangles.append(count)
	_expect(triangles[1] < triangles[0] and triangles[2] < triangles[1] and triangles[3] == triangles[0],
		"with less detail it has fewer triangles, and with all of it as many as before (%s)" % [triangles])
	_expect(triangles[0] < 200000, "in all they are few enough")
	_expect(_generator.lod_distances == before and complaints.is_empty(), "which is how it was built %s" % [complaints])
	return true


## A chunk without its detail is still drawn, at once
func _check_dropping() -> bool:
	var eye: Vector3 = _terrain.corridor[_terrain.corridor.size() / 2]
	var coords: Vector2i = _terrain.chunk_coords_at(eye)
	_terrain.ensure_area(eye, 100.0)
	_generator.update_lod(eye)
	_expect(_generator.has_detail(coords) and _generator.get_chunk_lod(coords) == 0, "the ground at one's feet is as fine as can be")
	_generator.drop_detail(coords)
	var complaints: Array[String] = []
	var drawn := _drawn(complaints)
	_expect(not _generator.has_detail(coords) and complaints.is_empty(), "without its detail the chunk is still to be seen %s" % [complaints])
	_expect(drawn.get(coords - _terrain.first_chunk) == 2 and _generator.get_chunk_lod(coords) == 2, "only more coarsely")
	_generator.detail_step(coords, 1)
	_expect(not _generator.has_detail(coords), "it does not come back in one short step")
	_generator.drop_detail(coords)
	var steps := 1
	while not _generator.detail_step(coords, 1) and steps < 1000:
		steps += 1
	_expect(steps > 30 and steps < 1000, "but in %d of them" % steps)
	_generator.update_lod(eye)
	_expect(_generator.get_chunk_lod(coords) == 0, "and is drawn finely again")
	var outside: Vector2i = _terrain.first_chunk - Vector2i.ONE
	_generator.drop_detail(outside)
	_generator.rebuild_chunk(outside)
	_expect(_generator.detail_step(outside, 1) and not _generator.has_detail(outside) and _generator.get_chunk_lod(outside) == -1, "off the mountain there is nothing to do")
	return true


# =============================================================================
# CHANGED GROUND
# =============================================================================

## No snow is caught on the rock below the snow line
func _check_snow_line() -> bool:
	var rock: int = _enums.SurfaceType["ROCK_DRY"]
	var classifier: Object = _terrain.surface_classifier
	var before: float = classifier.snow_line
	var coords := _chunk_with(rock)
	_make_detail(coords)
	var counts: Array[int] = []
	for line in [-10000.0, 10000.0]:
		classifier.snow_line = line
		_generator.rebuild_chunk(coords)
		var arrays: Array = _generator._chunk_at(coords).meshes[0].surface_get_arrays(0)
		var with_snow := 0
		var bare: Color = _generator.shares_of(rock)
		for i in range(1089):
			if _near(arrays[Mesh.ARRAY_COLOR][i], bare) and arrays[Mesh.ARRAY_TEX_UV][i].x > 0.02 and arrays[Mesh.ARRAY_TEX_UV][i].x < _generator.CAUGHT_MIXED - 0.02:
				with_snow += 1
		counts.append(with_snow)
	classifier.snow_line = before
	_generator.rebuild_chunk(coords)
	_expect(counts[0] > 0 and counts[1] == 0, "snow is caught on the rock above the snow line only (%d and %d vertices)" % [counts[0], counts[1]])
	return true


## An avalanche comes to rest: its debris is on the ground at any distance, and
## one stands on it
func _check_debris() -> bool:
	var packed: int = _enums.SurfaceType["SNOW_PACKED"]
	for has_detail: bool in [true, false]:
		var name := "a chunk with detail" if has_detail else "a chunk without"
		var coords := _chunk_with(_enums.SurfaceType["ROCK_DRY"], [] if has_detail else [_chunk_with(_enums.SurfaceType["ROCK_DRY"])])
		var tile: Object = _generator._chunk_at(coords)
		if has_detail:
			_make_detail(coords)
		else:
			for z in range(-1, 2):
				for x in range(-1, 2):
					_generator.drop_detail(coords + Vector2i(x, z))
		var middle: Vector2 = _middle_of(coords)
		var collider: Node = _generator.chunk_colliders[coords]
		var debris := _debris_round(middle, 24.0, 6.0)
		_terrain.apply_height_deltas(debris, debris)
		_terrain.flush_pending_meshes()

		_expect(_generator.has_detail(coords) == has_detail, "%s: it is as finely drawn as before" % name)
		_expect(_generator.chunk_colliders[coords] != collider, "%s: under the debris there is something new to stand on" % name)
		await physics_frame
		await physics_frame
		var above := Vector3(middle.x + 0.3, _terrain.get_height_at(Vector3(middle.x + 0.3, 0.0, middle.y + 0.4)) + 20.0, middle.y + 0.4)
		var hit := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(above, above + Vector3.DOWN * 60.0, 1))
		_expect(not hit.is_empty() and absf(hit.position.y - above.y + 20.0) < 0.02, "%s: at the height it has now" % name)

		# What is seen from afar follows, a little in each frame
		var frames := 0
		while not _generator._orders.is_empty() and frames < 500:
			_generator._process(0.001)
			frames += 1
		_expect(frames < 500, "%s: from afar it is up to date after %d frames" % [name, frames])
		var wrong := 0
		var lying := 0
		var levels := {}
		var tiles := [tile]
		for size in range(1, _generator._tiles.size()):
			tiles.append(_generator._tiles[size][tile.area.position / (1 << size)])
		for each: Object in tiles:
			for level: int in each.meshes:
				levels[level] = true
				var arrays: Array = each.meshes[level].surface_get_arrays(0)
				wrong += _wrong_heights(arrays, each.area, level)
				var shape := _shape(each.area, level)
				for gz in range(shape.y + 1):
					for gx in range(shape.x + 1):
						var at: int = _vertex(each.area.position * 32 + Vector2i(gx, gz) * (1 << level))
						var place: Vector3 = _terrain.grid.position_of(at)
						if Vector2(place.x, place.z).distance_to(middle) > 24.0 - 1.5 * (1 << level):
							continue
						lying += int(_terrain.grid.surfaces[at] == packed)
						if _strongest(arrays[Mesh.ARRAY_COLOR][gz * (shape.x + 1) + gx]) != 0 or absf(arrays[Mesh.ARRAY_TEX_UV][gz * (shape.x + 1) + gx].y - _generator.SNOW_LUMPS) > NEARLY:
							wrong += 1
		_expect(levels.has(4) and levels.has(0) == has_detail, "%s: every mesh of it was looked at (levels %s)" % [name, levels.keys()])
		_expect(lying > (60 if has_detail else 0) and wrong == 0, "%s: where debris came to rest every mesh shows debris, as high as it is (%d wrong, %d vertices)" % [name, wrong, lying])
	return true


## Bridges fall in: the meshes of the chunks they lay on show the ice that was
## under them, and the snow that lies at the bottom now
func _check_crevasse() -> bool:
	var ice: int = _enums.SurfaceType["ICE"]
	var bridged: Array = _terrain.glacier.crevasses.filter(func(crevasse: Object) -> bool: return crevasse.bridged).slice(0, 3)
	_expect(bridged.size() == 3, "the glacier has bridged crevasses")
	var new_ice := 0
	var other := 0
	var wrong := 0
	var looked_at := 0
	for crevasse: Object in bridged:
		var middle: Vector2 = crevasse.points[crevasse.points.size() / 2]
		_terrain.ensure_area(Vector3(middle.x, 0.0, middle.y), 40.0)
		var before := _ground_round(middle, 10.0)
		_terrain.carve_crevasse_section(crevasse, middle, 12.0)
		_terrain.flush_pending_meshes()
		var after := _ground_round(middle, 10.0)
		looked_at += after.size()
		for vertex: int in after:
			if after[vertex][0] != before[vertex][0]:
				new_ice += int(after[vertex][0] == ice)
				other += int(after[vertex][0] != ice)
			if after[vertex][1] != _strongest(_generator.shares_of(after[vertex][0])):
				wrong += 1
	_expect(new_ice > 3 and other > 3, "where bridges fell in there is ice now, and snow (%d and %d vertices)" % [new_ice, other])
	_expect(looked_at > 150 and wrong == 0, "and the meshes show the ground as it is after the fall (%d of %d wrong)" % [wrong, looked_at])
	return true


## Ground that moves right beside the border of a chunk: the neighbour, which draws
## the vertices on it too, leans and looks like it
func _check_border() -> bool:
	var coords: Vector2i = _terrain.chunk_coords_at(_terrain.corridor[_terrain.corridor.size() / 3])
	var res: int = _terrain.chunk_resolution
	for z in range(-1, 2):
		for x in range(-1, 2):
			_make_detail(coords + Vector2i(x, z))
	var deltas := {}
	for along in range(8, 14):
		for place: Vector2i in [Vector2i(1, along), Vector2i(res - 1, along + 8), Vector2i(along, 1), Vector2i(along + 8, res - 1)]:
			deltas[coords * res + place] = 3.0
	_terrain.apply_height_deltas(deltas)
	_terrain.flush_pending_meshes()
	var behind := {}
	for z in range(-1, 2):
		for x in range(-1, 2):
			var tile: Object = _generator._chunk_at(coords + Vector2i(x, z))
			var arrays: Array = tile.meshes[0].surface_get_arrays(0)
			var sheet: Object = _generator._new_sheet(tile, 0)
			_generator._add_rows(sheet, NEVER)
			for i in range((res + 1) * (res + 1)):
				if arrays[Mesh.ARRAY_NORMAL][i].dot(sheet.normals[i]) < 0.999 or not _near(arrays[Mesh.ARRAY_COLOR][i], sheet.shares[i]):
					behind[Vector2i(x, z)] = behind.get(Vector2i(x, z), 0) + 1
	_expect(behind.is_empty(), "ground that moves beside a border moves on both sides of it (vertices out of date by chunk: %s)" % behind)
	return true


## The changes of a day are taken back while what grows on the ground begins anew:
## the finest meshes show the ground as it is known in the end
func _check_undoing() -> bool:
	var bare: Node = _terrain.scatter
	var growing := GDScript.new()
	growing.source_code = NOTHING_ON_IT + GROWS_AGAIN
	growing.reload()
	_terrain.scatter = growing.new()
	_terrain.add_child(_terrain.scatter)
	var place: Vector3 = _terrain.corridor[_terrain.corridor.size() / 2]
	var middle := Vector2(place.x, place.z)
	_terrain.ensure_area(place, 60.0)
	var debris := _debris_round(middle, 40.0, 3.0)
	_terrain.apply_height_deltas(debris, debris)
	_terrain.flush_pending_meshes()
	_terrain.undo_changes()
	_expect(not _terrain.scatter.has_detail(_terrain.chunk_coords_at(place)), "what grew there is gone")
	_terrain.ensure_area(place, 60.0)
	var wrong := 0
	var ground := _ground_round(middle, 40.0)
	for vertex: int in ground:
		var surface: int = ground[vertex][0]
		var width: int = _terrain.grid.width
		var by_a_wall: bool = surface <= _terrain.surface_classifier.SNOW_LAST and _is_by_a_wall(Vector2i(vertex % width, vertex / width))
		if ground[vertex][1] != _strongest(_generator.SNOW_BY_A_WALL if by_a_wall else _generator.shares_of(surface)):
			wrong += 1
	_expect(ground.size() > 1000 and wrong == 0, "with the debris gone the ground looks like what it is (%d of %d vertices do not)" % [wrong, ground.size()])
	_terrain.scatter.queue_free()
	_terrain.scatter = bare
	await process_frame
	return true


## Kind of ground and what the finest mesh shows, by vertex, within a radius
func _ground_round(center: Vector2, radius: float) -> Dictionary:
	var found := {}
	var grid: Object = _terrain.grid
	for tile: Object in _generator._tiles[0].values():
		if not tile.has_detail:
			continue
		var colors: PackedColorArray = tile.meshes[0].surface_get_arrays(0)[Mesh.ARRAY_COLOR]
		for z in range(grid.chunk_resolution):
			for x in range(grid.chunk_resolution):
				var vertex: int = grid.first_vertex(tile.area.position) + z * grid.width + x
				var place: Vector3 = grid.position_of(vertex)
				if Vector2(place.x, place.z).distance_to(center) <= radius:
					found[vertex] = [grid.surfaces[vertex], _strongest(colors[z * (grid.chunk_resolution + 1) + x])]
	return found


# =============================================================================
# THE WHOLE MOUNTAIN
# =============================================================================

## The mountain in small slices is the mountain made in one go, no slice is long,
## and rebuild_all makes everything there is
func _check_slices() -> bool:
	# (Nor is it one to begin when there is a long mountain to be let go of)
	_terrain.load_terrain(MOUNTAIN)
	var begun := INF
	for _i in range(5):
		var before := _time_sums()
		var started := Time.get_ticks_usec()
		_generator.start_mountain()
		var took := Time.get_ticks_usec() - started
		begun = minf(begun, took * SUMS_USEC / ((before + _time_sums()) * 0.5))
		while not _generator.mountain_step(NEVER):
			pass
	_expect(begun < LONGEST_PIECE, "to begin with a mountain takes no longer than a slice (%d us)" % begun)
	_expect(_generator.collider_parent.get_child_count() == _terrain.chunks.size(), "nothing is left of the one before (%d colliders)" % _generator.collider_parent.get_child_count())
	_terrain.load_terrain(SMALL)
	_expect(_terrain.chunks.size() == 100 and _generator.chunk_colliders.size() == 100, "a small mountain is there (%d chunks)" % _terrain.chunks.size())
	# (Once more: near the start the surfaces have been worked out exactly since)
	_generator.start_mountain()
	while not _generator.mountain_step(NEVER):
		pass
	var in_one_go := _digest()
	_expect(in_one_go.size() > 30, "with %d tiles" % in_one_go.size())
	var slices := _time_slices(_generator.start_mountain, _generator.mountain_step)
	_expect(_digest() == in_one_go, "in slices it comes out the same")
	_expect(slices.size() > 300 and slices[-1] < LONGEST_PIECE, "no slice is long (%d slices, the longest %d us)" % [slices.size(), slices[-1]])
	_expect(_generator.mountain_step(0), "and then there is nothing left to do")
	var coords: Vector2i = _terrain.chunk_coords_at(_terrain.start_position)
	_make_detail(coords)
	slices = _time_slices(_generator.drop_detail.bind(coords), func(budget: int) -> bool: return _generator.detail_step(coords, budget))
	_expect(slices.size() > 30 and slices[-1] < LONGEST_PIECE, "nor is one for the detail of a chunk (%d slices, the longest %d us)" % [slices.size(), slices[-1]])

	# (A loading that is begun anew half way leaves nothing behind)
	_generator.start_mountain()
	for _i in range(200):
		_generator.mountain_step(0)
	_generator.start_mountain()
	while not _generator.mountain_step(1000):
		pass
	_expect(_digest() == in_one_go and _generator.collider_parent.get_child_count() == 100, "begun anew half way it is the same again")

	_generator.rebuild_all()
	var with_detail := 0
	for each: Vector2i in _terrain.chunks:
		with_detail += int(_generator.has_detail(each))
	var complaints: Array[String] = []
	_drawn(complaints)
	_expect(with_detail == 100 and complaints.is_empty(), "rebuild_all makes all of it now, with the detail of every chunk (%d) %s" % [with_detail, complaints])
	return true


## The time each slice of a piece of work takes when it gets next to none, sorted.
## The best of a few tries for each, in sums done just before and after: the
## machine may be busy with something else.
func _time_slices(begin: Callable, go_on: Callable) -> PackedFloat32Array:
	var best := PackedFloat32Array()
	for _i in range(5):
		begin.call()
		var times := PackedFloat32Array()
		var finished := false
		var before := _time_sums()
		while not finished and times.size() < 5000:
			var started := Time.get_ticks_usec()
			finished = go_on.call(1)
			times.append(Time.get_ticks_usec() - started)
		var speed := SUMS_USEC / ((before + _time_sums()) * 0.5)
		if best.is_empty():
			best.resize(times.size())
			best.fill(INF)
		_expect(best.size() == times.size(), "it takes as many slices as the last time (%d)" % times.size())
		for k in range(mini(times.size(), best.size())):
			best[k] = minf(best[k], times[k] * speed)
	best.sort()
	return best


## All tiles made at load, as one number each
func _digest() -> Array:
	var known := []
	for size in range(1, _generator._tiles.size()):
		for place: Vector2i in _generator._tiles[size]:
			var tile: Object = _generator._tiles[size][place]
			var arrays: Array = tile.meshes[tile.level].surface_get_arrays(0)
			known.append(hash([size, place, arrays[Mesh.ARRAY_VERTEX], arrays[Mesh.ARRAY_NORMAL], arrays[Mesh.ARRAY_COLOR], arrays[Mesh.ARRAY_TEX_UV], arrays[Mesh.ARRAY_INDEX]]))
	return known


## Four chunks that want the same mesh are drawn as one: the same ground without
## the aprons between them
func _check_joined() -> bool:
	# (The small mountain, with all its detail)
	var eye := Vector3(10.0, _terrain.get_height_at(Vector3(10.0, 0.0, 10.0)), 10.0)
	for tile: Object in _generator._tiles[1].values():
		tile.meshes.erase(1)
	_generator.update_lod(eye, false)
	var waiting: int = _generator._orders.size()
	var complaints: Array[String] = []
	_drawn(complaints)
	_expect(waiting > 3 and complaints.is_empty(), "chunks stand in for those that are not joined yet (%d of them) %s" % [waiting, complaints])
	var frames := 0
	while not _generator._orders.is_empty() and frames < 500:
		_generator._process(0.0)
		frames += 1
	_drawn(complaints)
	_expect(frames >= 1 and frames < 500 and complaints.is_empty(), "which are joined a little in each frame (%d of them) %s" % [frames, complaints])
	var joined := 0
	var wrong := 0
	for tile: Object in _generator._tiles[1].values():
		if tile.shown != 1:
			continue
		joined += 1
		if tile.node.material_override != _generator.terrain_material:
			wrong += 1
		var arrays: Array = tile.meshes[1].surface_get_arrays(0)
		wrong += _wrong_heights(arrays, tile.area, 1)
		var here := {}
		var triangles := 0
		for part: Object in tile.parts:
			var own: Array = part.meshes[1].surface_get_arrays(0)
			for i in range(own[Mesh.ARRAY_VERTEX].size()):
				var place: Vector3 = own[Mesh.ARRAY_VERTEX][i] + Vector3(part.area.position.x, 0.0, part.area.position.y) * 64.0
				here[(place * 100.0).round()] = own[Mesh.ARRAY_COLOR][i]
			triangles += own[Mesh.ARRAY_INDEX].size() / 3
		for i in range(arrays[Mesh.ARRAY_VERTEX].size()):
			var place: Vector3 = arrays[Mesh.ARRAY_VERTEX][i] + Vector3(tile.area.position.x, 0.0, tile.area.position.y) * 64.0
			var color: Variant = here.get((place * 100.0).round())
			if color == null or not _near(color, arrays[Mesh.ARRAY_COLOR][i]):
				wrong += 1
		if arrays[Mesh.ARRAY_INDEX].size() / 3 >= triangles:
			wrong += 1
	_expect(joined > 3 and wrong == 0, "%d of them have the vertices of their chunks and fewer triangles (%d wrong)" % [joined, wrong])
	return true


## A mountain from a map file may lack chunks: the ground beside the gap is
## drawn, ends flat and has its colliders, and nothing is drawn in the gap
func _check_gaps() -> bool:
	var grid: Object = _terrain.grid
	var gone: Array[Vector2i] = [Vector2i(3, 4), Vector2i(9, 9)]
	grid.leave_out(gone)
	_generator.rebuild_all()
	var complaints: Array[String] = []
	_drawn(complaints)
	_expect(complaints.is_empty(), "round the gaps all is drawn, and nothing in them %s" % [complaints])
	_expect(_generator.chunk_colliders.size() == 98, "where there is ground, one can stand (%d)" % _generator.chunk_colliders.size())
	_generator.update_lod(Vector3(0.0, 60000.0, 0.0))
	_drawn(complaints)
	_expect(complaints.is_empty(), "from afar too %s" % [complaints])
	var beside: Object = _generator._tiles[0][Vector2i(2, 4)]
	var steps := 0.0
	var vertices: PackedVector3Array = beside.meshes[0].surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	for z in range(32):
		steps = maxf(steps, absf(vertices[z * 33 + 32].y - vertices[z * 33 + 31].y))
	_expect(steps == 0.0, "beside a gap the ground ends flat (%.3f m)" % steps)
	return true


## Microseconds this machine needs right now for a fixed piece of work
func _time_sums() -> float:
	var started := Time.get_ticks_usec()
	var points := PackedVector3Array()
	points.resize(1000)
	for i in range(10000):
		var v := points[i % 1000]
		points[(i * 7) % 1000] = Vector3(v.z + i, sin(v.x), v.y * 0.5)
	return float(Time.get_ticks_usec() - started)


# =============================================================================
# MATERIAL
# =============================================================================

## One material for all, its colours those of the mountain, its noise kept
func _check_material() -> bool:
	var palettes: GDScript = load("res://src/systems/terrain/mountain_palette.gd")
	var material: ShaderMaterial = _generator.terrain_material
	var noise: Texture2D = material.get_shader_parameter("noise_map")
	var wind: Texture2D = material.get_shader_parameter("wind_map")
	var cells: Texture2D = material.get_shader_parameter("cell_map")
	_expect(noise != null and wind != null and cells != null, "the material has its noise and its cells")
	var growth := {}
	var looks := {}
	for id in ["storm_peak", "knife_edge", "long_way_down"]:
		_terrain.load_terrain(id)
		_expect(_terrain.current_mountain == id, "%s is loaded" % id)
		var strangers := 0
		for node: MeshInstance3D in _generator.mesh_parent.get_children():
			if node.material_override != material:
				strangers += 1
		_expect(strangers == 0 and _generator.terrain_material == material, "%s: all tiles share the one material (%d do not)" % [id, strangers])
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


## Steps along the sides of the mesh of a tile
func _shape(area: Rect2i, level: int) -> Vector2i:
	return area.size * _terrain.grid.chunk_resolution / (1 << level)


## A vertex of the grid; at the end of the mountain the last one there is
func _vertex(place: Vector2i) -> int:
	return clampi(place.y, 0, _terrain.grid.depth - 1) * _terrain.grid.width + clampi(place.x, 0, _terrain.grid.width - 1)


## Chunks from all over the mountain, four times two of them side by side
func _some_chunks() -> Array[Vector2i]:
	var some: Array[Vector2i] = []
	for z in range(0, _terrain.chunk_count.y, 9):
		for x in range(0, _terrain.chunk_count.x - 1, 5):
			for beside in range(4):
				some.append(_terrain.first_chunk + Vector2i(x + beside % 2, mini(z + beside / 2, _terrain.chunk_count.y - 1)))
	return some


## The fine meshes of a chunk, as TerrainDetail has them made
func _make_detail(coords: Vector2i) -> void:
	for z in range(coords.y - 1, coords.y + 2):
		for x in range(coords.x - 1, coords.x + 2):
			if _terrain.chunks.has(Vector2i(x, z)):
				_terrain.ensure_analysed(Vector2i(x, z))
	_generator.detail_step(coords, NEVER)


func _middle_of(coords: Vector2i) -> Vector2:
	var corner: Vector3 = _terrain.chunks[coords].world_origin
	return Vector2(corner.x, corner.z) + Vector2.ONE * 0.5 * _terrain.chunk_size


## The vertices within radius of a point, each with the same metres on it
func _debris_round(at: Vector2, radius: float, metres: float) -> Dictionary:
	var debris := {}
	var lo: Vector2i = _terrain.vertex_key(at - Vector2.ONE * radius)
	var hi: Vector2i = _terrain.vertex_key(at + Vector2.ONE * radius)
	for z in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			if (_terrain.vertex_position(Vector2i(x, z)) as Vector2).distance_to(at) <= radius:
				debris[Vector2i(x, z)] = metres
	return debris


## The chunk with the most vertices of this surface, and none of its neighbours
## among those that are not wanted
func _chunk_with(type: int, unwanted: Array = []) -> Vector2i:
	var grid: Object = _terrain.grid
	var best := Vector2i.ZERO
	var most := -1
	for coords: Vector2i in _terrain.chunks:
		if unwanted.any(func(other: Vector2i) -> bool: return (coords - other).length() < 3.0):
			continue
		var count := 0
		var first: int = grid.first_vertex(coords - _terrain.first_chunk)
		for z in range(grid.chunk_resolution):
			count += grid.surfaces.slice(first + z * grid.width, first + z * grid.width + grid.chunk_resolution).count(type)
		if count > most:
			most = count
			best = coords
	return best


func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_ground_mesh] ok: ", what)
	else:
		_failures.append(what)
		print("[test_ground_mesh] FAILED: ", what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	if _failures.is_empty():
		print("[test_ground_mesh] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_ground_mesh] FAIL: %d of %d checks" % [_failures.size(), _checks])
		for failure in _failures:
			print("[test_ground_mesh]   - ", failure)
		quit(1)
