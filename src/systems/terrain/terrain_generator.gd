class_name TerrainGenerator
extends Node3D
## Generates visual terrain meshes and collision shapes from terrain data
## Handles LOD and chunk-based rendering
##
## Mesh and collision for a chunk are built from the same (resolution + 1)^2
## height samples: interior samples from the chunk itself, the last row/column
## from the neighbouring chunk (via TerrainService.get_grid_height), so chunk
## seams are watertight and normals match across them.
##
## Each vertex carries what the ground is made of, taken from the terrain cell
## it stands for: COLOR has the shares of rock, ice, scree and earth (the rest
## is snow), UV two traits (the snow caught on the rock; the kind of snow, or
## below zero how wet the ground is). terrain_ground.gdshader draws the ground
## from them, in the colours of the mountain's MountainPalette; all chunks share
## one material.
##
## A chunk is its own mesh near the camera. Further off, where four that form a
## square are drawn equally coarse, one mesh takes the place of the four: a view
## down the whole mountain would otherwise be a hundred draw calls of ground, and
## as many again for its shadows.

# =============================================================================
# SIGNALS
# =============================================================================

signal chunk_mesh_generated(chunk_coords: Vector2i)
signal all_meshes_generated()

# =============================================================================
# CONFIGURATION
# =============================================================================

## Material for terrain rendering (the ground shader's is built when null)
@export var terrain_material: Material

## Generate collision shapes
@export var generate_collision: bool = true

## LOD distances: metres from the camera to the middle of a chunk from which the
## next coarser mesh will do. Set by set_picture_detail()
@export var lod_distances: Array[float] = [140.0, 280.0, 560.0]

## The LOD distances for each PictureQuality.Detail
const LOD_DISTANCES := {
	PictureQuality.Detail.LOW: [75.0, 170.0, 560.0],
	PictureQuality.Detail.MEDIUM: [105.0, 220.0, 560.0],
	PictureQuality.Detail.HIGH: [140.0, 280.0, 560.0],
}

## Chunks along the side of a block, which is drawn as one mesh when all of them
## are equally coarse
const BLOCK := 2

## The ground is drawn after everything that stands on it (Material.
## render_priority): each of its pixels costs more than any other, so those that
## a tree, a boulder or the climber hides are not to be worked out at all
const DRAWN_AFTER := 1

## Depth of the apron hanging from each chunk edge (hides LOD seam cracks)
@export var skirt_depth: float = 6.0

## LOD resolution multipliers (1.0 = full res, 0.5 = half, etc.)
@export var lod_resolutions: Array[float] = [1.0, 0.5, 0.25]

## Draws the ground from what the vertices carry
const GROUND_SHADER: Shader = preload("res://src/systems/terrain/terrain_ground.gdshader")

## Pixels along the side of the ground shader's noise textures (MAP_SIZE there)
const NOISE_SIZE := 256

## The ground shader's irregular cells: how many along the side of its map before
## they repeat, and into how many parts the map divides the side of one
const CELLS := 16
const CELL_PARTS := 16

## The state of the ground as the shader reads it: above zero the kind of snow,
## from powder over firm to the lumps an avalanche leaves; below zero, wet
const SNOW_POWDER := 0.05
const SNOW_SOFT := 0.25
const SNOW_FIRM := 0.5
const SNOW_LUMPS := 1.0
const WET := -1.0

## How much snow the rock holds: little where snow lies all round, much on a
## face the rules call mixed, none below the snow line
const CAUGHT_BARE := 0.25
const CAUGHT_MIXED := 0.9
const CAUGHT_BY_SNOW := 0.6

# =============================================================================
# STATE
# =============================================================================

## Reference to terrain service
var terrain_service: TerrainService

## Generated mesh instances (chunk_coords -> MeshInstance3D)
var chunk_meshes: Dictionary = {}

## LOD meshes per chunk (chunk_coords -> Array[ArrayMesh])
var chunk_lod_meshes: Dictionary = {}

## What the coarser ones of them were made from, to join them into blocks
## without reading them back from the graphics card (chunk_coords -> arrays by LOD)
var _chunk_lod_arrays: Dictionary = {}

## Current LOD level per chunk (chunk_coords -> int)
var chunk_current_lod: Dictionary = {}

## The coarse meshes of whole blocks, made when first wanted and thrown away when
## one of their chunks is built anew, and the nodes that show them:
## Vector3i(block x, block z, LOD) -> ArrayMesh, block -> MeshInstance3D
var _block_meshes: Dictionary = {}
var _block_nodes: Dictionary = {}
## Corners of a block mesh for each LOD: the same for all blocks
var _block_indices: Dictionary = {}
## Blocks whose mesh of the LOD they want is still to be made (block -> LOD)
var _blocks_to_join: Dictionary = {}
## The chunk in the corner of the map, from which the blocks are counted: from
## anywhere else those along its edges might want chunks that are not there
var _first_chunk: Vector2i = Vector2i.ZERO

## Generated collision shapes (chunk_coords -> StaticBody3D)
var chunk_colliders: Dictionary = {}

## Parent node for terrain meshes
var mesh_parent: Node3D

## Parent node for collision shapes
var collider_parent: Node3D

## Camera reference for LOD updates
var camera: Camera3D = null

## LOD update interval (seconds)
var lod_update_interval: float = 0.25

## Time since last LOD update
var lod_update_timer: float = 0.0

## The textures of the ground shader, made once for the whole session
static var _noise_map: ImageTexture = null
static var _wind_map: ImageTexture = null
static var _cell_maps: Array[ImageTexture] = []

## Shares and traits by GameEnums.SurfaceType, and the cells of the chunk being
## built: (resolution + 1)^2, the seam row and column from the neighbours.
## (Traits go in UV: the Compatibility renderer of Godot 4.2 passes on only the
## first of the four bytes of a CUSTOM channel)
var _type_shares: PackedColorArray = PackedColorArray()
var _type_traits: PackedVector2Array = PackedVector2Array()
var _cell_shares: PackedColorArray = PackedColorArray()
var _cell_traits: PackedVector2Array = PackedVector2Array()

## Padded height samples for the chunk being built: (resolution + 3)^2,
## covering grid indices -1 .. resolution + 1
var _padded: PackedFloat32Array = PackedFloat32Array()
var _padded_stride: int = 0

## TerrainService.load_serial the current meshes were built for
var _built_serial: int = -1


# =============================================================================
# LIFECYCLE
# =============================================================================

func _ready() -> void:
	mesh_parent = Node3D.new()
	mesh_parent.name = "TerrainMeshes"
	add_child(mesh_parent)

	collider_parent = Node3D.new()
	collider_parent.name = "TerrainColliders"
	add_child(collider_parent)

	_build_type_tables()
	if terrain_material == null:
		terrain_material = _create_ground_material()
	terrain_material.render_priority = DRAWN_AFTER

	add_to_group(PictureQuality.GROUP)
	set_picture_detail(PictureQuality.detail)

	# Get terrain service
	ServiceLocator.get_service_async("TerrainService", _on_terrain_service_ready)


func _on_terrain_service_ready(service: Object) -> void:
	terrain_service = service as TerrainService
	if terrain_service == null:
		return
	terrain_service.terrain_loaded.connect(_on_terrain_loaded)
	terrain_service.chunk_loaded.connect(_on_chunk_loaded)

	print("[TerrainGenerator] Connected to TerrainService")

	# Terrain may already be loaded (generator attached late)
	if not terrain_service.is_loading and not terrain_service.chunks.is_empty():
		rebuild_all()


func _process(delta: float) -> void:
	# Periodically update LOD based on camera position
	lod_update_timer += delta
	if lod_update_timer >= lod_update_interval:
		lod_update_timer = 0.0
		_update_lod_from_camera(false)
	elif not _blocks_to_join.is_empty():
		var block: Vector2i = _blocks_to_join.keys()[0]
		_show_block(block, _blocks_to_join[block])
		_blocks_to_join.erase(block)


func _update_lod_from_camera(at_once: bool = true) -> void:
	# Always follow the camera that is rendering right now. A camera cached
	# earlier (the drone's, before it found its subject, sits near the
	# origin 3 km below the mountain) would drive every chunk to its
	# coarsest LOD
	var active := camera
	if active == null or not is_instance_valid(active) or not active.current:
		active = get_viewport().get_camera_3d()
	if active == null:
		return

	update_lod(active.global_position, at_once)


# =============================================================================
# GROUND MATERIAL
# =============================================================================

## The ground shader with its textures; _dress_for_mountain() gives it the colours
func _create_ground_material() -> ShaderMaterial:
	if _noise_map == null or _wind_map == null or _cell_maps.is_empty():
		var started := Time.get_ticks_msec()
		_noise_map = _make_noise_map()
		_wind_map = _make_wind_map()
		_cell_maps = _make_cell_maps()
		print("[TerrainGenerator] Ground textures made in %d ms" % (Time.get_ticks_msec() - started))
	var material := ShaderMaterial.new()
	material.shader = GROUND_SHADER
	material.set_shader_parameter("noise_map", _noise_map)
	material.set_shader_parameter("wind_map", _wind_map)
	material.set_shader_parameter("cell_map", _cell_maps[0])
	material.set_shader_parameter("third_cell_map", _cell_maps[1])
	return material


## The colours and beds of this mountain's rock, how much grows between it and
## the wind that shapes its snow
func _dress_for_mountain(mountain_id: String) -> void:
	var material := terrain_material as ShaderMaterial
	if material == null or material.shader != GROUND_SHADER:
		return
	var palette := MountainPalette.for_mountain(mountain_id)
	material.set_shader_parameter("rock_light", palette.rock_light)
	material.set_shader_parameter("rock_dark", palette.rock_dark)
	material.set_shader_parameter("scree_color", palette.scree)
	material.set_shader_parameter("soil_color", palette.soil)
	material.set_shader_parameter("lichen_color", palette.lichen)
	material.set_shader_parameter("bed_height", maxf(palette.bed_height, 0.1))
	material.set_shader_parameter("bed_dip", palette.bed_dip)
	material.set_shader_parameter("growth", _growth(mountain_id))
	# The day's wind starts out along +X (WeatherService); the wind that made
	# the ripples came from about there, a little differently on each mountain
	var turn := float(absi(mountain_id.hash()) % 1000) / 1000.0 - 0.5
	material.set_shader_parameter("wind_direction", Vector2.RIGHT.rotated(turn))


## 0 on the cold giants, 1 on a mild mountain where turf reaches up to the snow
static func _growth(mountain_id: String) -> float:
	var temperature := -20.0
	var db := ServiceLocator.get_service("MountainDatabase") as MountainDatabase
	if db != null:
		var mountain := db.get_mountain(mountain_id)
		if mountain != null:
			temperature = mountain.typical_temperature
	return smoothstep(-20.0, -6.0, temperature)


## Four seamless noises in one texture: two broad ones, a fine grain and thin
## ridges. Computed here and now, not by a NoiseTexture2D: that one fills in
## later from a thread, and a browser build has none
static func _make_noise_map() -> ImageTexture:
	var broad := _make_noise(1301, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 4.0, 5)
	var other := _make_noise(2203, FastNoiseLite.TYPE_PERLIN, 5.0, 5)
	var grain := _make_noise(3517, FastNoiseLite.TYPE_PERLIN, 40.0, 2)
	var ridges := _make_noise(4021, FastNoiseLite.TYPE_PERLIN, 5.0, 3)
	return _pack_texture([broad, other, grain, ridges], [0, 0, 0, 0])


## What the wind does to snow, as slopes along the wind (first channel) and
## across it (second): ripples in rg, drifts and sastrugi in ba
static func _make_wind_map() -> ImageTexture:
	# Crests lie across the wind, a few times longer than they are apart
	var ripples := _make_slopes(_make_noise(5077, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 15.0, 2, 4), 4, 5.0)
	var drifts := _make_slopes(_make_noise(6133, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 7.0, 3, 2), 2, 7.0)
	return _pack_texture([ripples, ripples, drifts, drifts], [0, 1, 0, 1])


## Where the irregular cells of the ground lie: blocks and chips of rock, stones,
## plates of ice, lumps of debris. The plane is a grid of squares with a point
## somewhere in each, and to a cell belongs whatever is nearest to its point.
##
## For every part of a square the maps hold the way from its middle to the three
## nearest points, in 64ths of a square and 128 more: the first two in one map,
## the third in the other. The shader needs only those three to find out which
## point is the nearest to a pixel and how far it is to the border with the next,
## so the borders are sharp lines whatever the size of these pictures. (With two
## some corners would have a notch, a fourth changes nothing that can be seen.)
static func _make_cell_maps() -> Array[ImageTexture]:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7013
	var points_x := PackedInt32Array()
	var points_z := PackedInt32Array()
	for i in range(CELLS * CELLS):
		points_x.append(rng.randi_range(6, 58))
		points_z.append(rng.randi_range(6, 58))

	var side := CELLS * CELL_PARTS
	var nearest := PackedByteArray()
	nearest.resize(side * side * 4)
	var third := PackedByteArray()
	third.resize(side * side * 4)
	var part := 64 / CELL_PARTS
	var block := 4
	# From the middle of a block to that of the part in its corner
	var reach := 0.5 * (block - 1) * part * sqrt(2.0)
	var near_x := PackedInt32Array()
	var near_z := PackedInt32Array()
	var distances := PackedFloat32Array()
	near_x.resize(25)
	near_z.resize(25)
	distances.resize(25)
	for cell in range(CELLS * CELLS):
		var cell_x := cell % CELLS
		var cell_z := cell / CELLS
		for i in range(25):
			var dx := i % 5 - 2
			var dz := i / 5 - 2
			var from := posmod(cell_z + dz, CELLS) * CELLS + posmod(cell_x + dx, CELLS)
			near_x[i] = points_x[from] + dx * 64
			near_z[i] = points_z[from] + dz * 64
		for corner in range(0, CELL_PARTS * CELL_PARTS, block):
			if corner / CELL_PARTS % block != 0:
				continue
			# Few points can be among the three nearest anywhere in a block
			var corner_x := corner % CELL_PARTS
			var corner_z := corner / CELL_PARTS
			var middle := Vector2(corner_x + 0.5 * block, corner_z + 0.5 * block) * part
			for i in range(25):
				distances[i] = middle.distance_to(Vector2(near_x[i], near_z[i]))
			var sorted := distances.duplicate()
			sorted.sort()
			var limit := sorted[2] + 2.0 * reach + 0.01
			var close := PackedInt32Array()
			for i in range(25):
				if distances[i] <= limit:
					close.append(i)
			for z in range(corner_z, corner_z + block):
				var middle_z := z * part + part / 2
				var at := ((cell_z * CELL_PARTS + z) * side + cell_x * CELL_PARTS + corner_x) * 4
				for x in range(corner_x, corner_x + block):
					var middle_x := x * part + part / 2
					var first := 0
					var second := 0
					var last := 0
					var first_far := 1 << 30
					var second_far := 1 << 30
					var last_far := 1 << 30
					for i in close:
						var way_x := near_x[i] - middle_x
						var way_z := near_z[i] - middle_z
						var far := way_x * way_x + way_z * way_z
						if far >= last_far:
							continue
						if far >= second_far:
							last = i
							last_far = far
						elif far >= first_far:
							last = second
							last_far = second_far
							second = i
							second_far = far
						else:
							last = second
							last_far = second_far
							second = first
							second_far = first_far
							first = i
							first_far = far
					nearest[at] = near_x[first] - middle_x + 128
					nearest[at + 1] = near_z[first] - middle_z + 128
					nearest[at + 2] = near_x[second] - middle_x + 128
					nearest[at + 3] = near_z[second] - middle_z + 128
					third[at] = near_x[last] - middle_x + 128
					third[at + 1] = near_z[last] - middle_z + 128
					at += 4
	var maps: Array[ImageTexture] = []
	for bytes: PackedByteArray in [nearest, third]:
		maps.append(ImageTexture.create_from_image(Image.create_from_data(side, side, false, Image.FORMAT_RGBA8, bytes)))
	return maps


## A seamless noise image, NOISE_SIZE wide, with this many features along a
## side. stretch leaves out rows: drawn out to a square the features are that
## many times longer than wide
static func _make_noise(seed_value: int, type: FastNoiseLite.NoiseType, features: float, octaves: int, stretch: int = 1) -> Image:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.noise_type = type
	noise.frequency = features / float(NOISE_SIZE)
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = octaves
	return noise.get_seamless_image(NOISE_SIZE, NOISE_SIZE / stretch, false, false, 0.25)


## The slopes of a height image drawn out to a square, as a normal map. The
## image is first laid round itself, because neither the scaling nor the slopes
## look past the border: without that every repeat ends in a visible line
static func _make_slopes(heights: Image, stretch: int, strength: float) -> Image:
	var margin := 8
	var width := heights.get_width()
	var depth := heights.get_height()
	var laid := Image.create(width + 2 * margin, depth + 2 * margin, false, heights.get_format())
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var from := Vector2i(
				width - margin if dx < 0 else 0,
				depth - margin if dz < 0 else 0
			)
			var size := Vector2i(
				width if dx == 0 else margin,
				depth if dz == 0 else margin
			)
			var to := Vector2i(margin + maxi(dx, 0) * width, margin + maxi(dz, 0) * depth)
			if dx < 0:
				to.x = 0
			if dz < 0:
				to.y = 0
			laid.blit_rect(heights, Rect2i(from, size), to)
	laid.resize(laid.get_width(), laid.get_height() * stretch, Image.INTERPOLATE_CUBIC)
	laid.bump_map_to_normal_map(strength)
	return laid.get_region(Rect2i(margin, margin * stretch, width, depth * stretch))


## One RGBA texture with mipmaps from one channel of each of four images
static func _pack_texture(images: Array[Image], channels: Array[int]) -> ImageTexture:
	var bytes := PackedByteArray()
	bytes.resize(NOISE_SIZE * NOISE_SIZE * 4)
	for k in range(4):
		var source := images[k].get_data()
		var stride := source.size() / (NOISE_SIZE * NOISE_SIZE)
		var from := channels[k]
		for i in range(k, bytes.size(), 4):
			bytes[i] = source[from]
			from += stride
	var image := Image.create_from_data(NOISE_SIZE, NOISE_SIZE, false, Image.FORMAT_RGBA8, bytes)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


# =============================================================================
# MESH GENERATION
# =============================================================================

func _on_terrain_loaded(_mountain_id: String) -> void:
	# TerrainService.load_terrain() already called rebuild_all() for this load
	if _built_serial == terrain_service.load_serial:
		return
	rebuild_all()


func _on_chunk_loaded(chunk_coords: Vector2i) -> void:
	# Bulk loads are handled once in _on_terrain_loaded
	if terrain_service == null or terrain_service.is_loading:
		return
	if chunk_meshes.has(chunk_coords):
		return
	_build_chunk(chunk_coords)


## Clear and rebuild meshes + collision for every loaded chunk
func rebuild_all() -> void:
	if terrain_service == null:
		return
	var started := Time.get_ticks_msec()
	_clear_all_meshes()
	_built_serial = terrain_service.load_serial
	_dress_for_mountain(terrain_service.current_mountain)

	_first_chunk = Vector2i(1 << 20, 1 << 20)
	for coords: Vector2i in terrain_service.chunks:
		_first_chunk = Vector2i(mini(_first_chunk.x, coords.x), mini(_first_chunk.y, coords.y))
	for coords in terrain_service.chunks:
		_build_chunk(coords)

	print("[TerrainGenerator] Built %d chunk meshes in %d ms" % [
		chunk_meshes.size(), Time.get_ticks_msec() - started
	])
	all_meshes_generated.emit()


func _build_chunk(chunk_coords: Vector2i) -> void:
	var chunk: TerrainChunk = terrain_service.chunks.get(chunk_coords)
	if chunk == null:
		return
	_fill_padded_samples(chunk)
	_fill_cell_ground(chunk)
	_generate_chunk_mesh(chunk)
	if generate_collision:
		_generate_chunk_collision(chunk)
	chunk_mesh_generated.emit(chunk_coords)


## Rebuild one chunk's meshes and collider after its heights changed (a
## crevasse bridge giving way), replacing the old ones
func rebuild_chunk(chunk_coords: Vector2i) -> void:
	var old_mesh: Node = chunk_meshes.get(chunk_coords, null)
	if old_mesh != null and is_instance_valid(old_mesh):
		mesh_parent.remove_child(old_mesh)
		old_mesh.queue_free()
	chunk_meshes.erase(chunk_coords)
	var old_collider: Node = chunk_colliders.get(chunk_coords, null)
	if old_collider != null and is_instance_valid(old_collider):
		collider_parent.remove_child(old_collider)
		old_collider.queue_free()
	chunk_colliders.erase(chunk_coords)
	_build_chunk(chunk_coords)


func _clear_all_meshes() -> void:
	for instance in chunk_meshes.values():
		var mesh_instance: MeshInstance3D = instance
		# Unbind before freeing so the renderer never sees an instance whose
		# mesh RID was released first (the headless dummy renderer complains)
		mesh_instance.mesh = null
		mesh_instance.queue_free()
	chunk_meshes.clear()

	for collider in chunk_colliders.values():
		collider.queue_free()
	chunk_colliders.clear()

	# Clear LOD data
	chunk_lod_meshes.clear()
	_chunk_lod_arrays.clear()
	chunk_current_lod.clear()
	for node: MeshInstance3D in _block_nodes.values():
		node.mesh = null
		node.queue_free()
	_block_nodes.clear()
	_block_meshes.clear()
	_blocks_to_join.clear()


## Gather (resolution + 3)^2 samples around the chunk, seams included
func _fill_padded_samples(chunk: TerrainChunk) -> void:
	var res := chunk.resolution
	var stride := res + 3
	_padded_stride = stride
	_padded.resize(stride * stride)

	var heightmap := chunk.heightmap
	var coords := chunk.chunk_coords
	for z in range(-1, res + 2):
		var row := (z + 1) * stride
		for x in range(-1, res + 2):
			var h: float
			if x >= 0 and x < res and z >= 0 and z < res:
				h = heightmap[z * res + x]
			else:
				h = terrain_service.get_grid_height(coords, x, z)
			_padded[row + x + 1] = h


func _padded_height(x: int, z: int) -> float:
	return _padded[(z + 1) * _padded_stride + x + 1]


## What the ground is made of at each vertex of the chunk, seams included
func _fill_cell_ground(chunk: TerrainChunk) -> void:
	var res := chunk.resolution
	var side := res + 1
	_cell_shares.resize(side * side)
	_cell_traits.resize(side * side)
	var cells := chunk.cells
	var coords := chunk.chunk_coords
	var snow_line := terrain_service.surface_classifier.snow_line
	for x in range(side):
		var column: Array = cells[x] if x < res else []
		for z in range(side):
			var cell: TerrainCell
			if x < res and z < res:
				cell = column[z]
			else:
				cell = terrain_service.get_grid_cell(coords, x, z)
			var i := z * side + x
			if cell == null:
				_cell_shares[i] = Color(1.0, 0.0, 0.0, 0.0)
				_cell_traits[i] = Vector2.ZERO
				continue
			var type: int = cell.surface_type
			var traits := _type_traits[type]
			if cell.elevation < snow_line and type >= GameEnums.SurfaceType.ROCK and type != GameEnums.SurfaceType.MIXED:
				traits.x = 0.0  # Below the snow line the rock is bare
			_cell_shares[i] = _type_shares[type]
			_cell_traits[i] = traits


## Generate mesh for a terrain chunk (generates all LOD levels)
func _generate_chunk_mesh(chunk: TerrainChunk) -> void:
	# Generate meshes for all LOD levels
	var lod_meshes: Array[ArrayMesh] = []
	var lod_arrays: Array[Array] = []
	for resolution in lod_resolutions:
		var arrays := _create_terrain_arrays(chunk, resolution)
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		lod_meshes.append(mesh)
		# (The finest is never part of a block)
		lod_arrays.append(arrays if resolution < 1.0 else [])
	_chunk_lod_arrays[chunk.chunk_coords] = lod_arrays

	# Store LOD meshes for this chunk
	chunk_lod_meshes[chunk.chunk_coords] = lod_meshes

	# Create mesh instance with highest detail (LOD 0)
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = lod_meshes[0] if not lod_meshes.is_empty() else null
	mesh_instance.name = "Chunk_%d_%d" % [chunk.chunk_coords.x, chunk.chunk_coords.y]

	if terrain_material:
		mesh_instance.material_override = terrain_material

	# Position at chunk origin
	mesh_instance.position = chunk.world_origin

	mesh_parent.add_child(mesh_instance)
	chunk_meshes[chunk.chunk_coords] = mesh_instance

	# Initialize current LOD level
	chunk_current_lod[chunk.chunk_coords] = 0

	# What its block looked like is out of date, and this mesh stands in for its
	# own part of it until the next look at the distances
	_drop_block(_block_of(chunk.chunk_coords))


## The arrays of a terrain mesh, from the padded sample grid
func _create_terrain_arrays(chunk: TerrainChunk, resolution_scale: float) -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)

	var res := chunk.resolution
	var step := maxi(1, int(round(1.0 / resolution_scale)))
	var grid_size := res / step
	var cell := chunk.cell_size
	var sample_spacing := cell * step
	var half := step / 2

	# Calculate vertex and index counts (surface + four skirt strips)
	var surface_vertex_count := (grid_size + 1) * (grid_size + 1)
	var skirt_vertex_count := 4 * (grid_size + 1)
	var vertex_count := surface_vertex_count + skirt_vertex_count
	var index_count := grid_size * grid_size * 6 + 4 * grid_size * 6

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var shares := PackedColorArray()
	var traits := PackedVector2Array()
	var indices := PackedInt32Array()

	vertices.resize(vertex_count)
	normals.resize(vertex_count)
	shares.resize(vertex_count)
	traits.resize(vertex_count)
	indices.resize(index_count)

	var origin_y := chunk.world_origin.y
	var inv_2s := 1.0 / (2.0 * sample_spacing)
	var padded := _padded
	var stride := _padded_stride
	var cell_shares := _cell_shares
	var cell_traits := _cell_traits
	var side := res + 1

	# Generate vertices
	var vertex_idx := 0
	for gz in range(grid_size + 1):
		var z := gz * step
		var z_prev := maxi(z - step, -1)
		var z_next := mini(z + step, res + 1)
		var row := (z + 1) * stride + 1
		var row_prev := (z_prev + 1) * stride + 1
		var row_next := (z_next + 1) * stride + 1
		var half_row := 0 if z == 0 or z == res else half * side
		for gx in range(grid_size + 1):
			var x := gx * step
			var height := padded[row + x]

			# Local position within chunk (heights are absolute, world_origin.y is 0)
			vertices[vertex_idx] = Vector3(x * cell, height - origin_y, z * cell)

			# Normal from central differences on the same sample grid
			var east := padded[row + mini(x + step, res + 1)]
			var west := padded[row + maxi(x - step, -1)]
			var south := padded[row_next + x]
			var north := padded[row_prev + x]
			var dx := (east - west) * inv_2s
			var dz := (south - north) * inv_2s
			normals[vertex_idx] = Vector3(-dx, 1.0, -dz).normalized()

			# What the ground is made of here. A coarse vertex stands for the
			# cells round it, so it takes their mean; on the chunk's edge only
			# those along the edge, which the neighbour sees too
			var at := z * side + x
			traits[vertex_idx] = cell_traits[at]
			if half == 0:
				shares[vertex_idx] = cell_shares[at]
			else:
				var half_x := 0 if x == 0 or x == res else half
				shares[vertex_idx] = cell_shares[at] * 0.4 + (
					cell_shares[at - half_x] + cell_shares[at + half_x]
					+ cell_shares[at - half_row] + cell_shares[at + half_row]
				) * 0.15

			vertex_idx += 1

	# Generate indices (triangles); split along the (x+1, z) -> (x, z+1) diagonal,
	# matching HeightMapShape3D and TerrainChunk.get_height_at_world.
	# Godot front faces wind clockwise, so seen from above (+Y) each triangle
	# runs TL -> TR -> BL.
	var index_idx := 0
	for z in range(grid_size):
		for x in range(grid_size):
			var top_left := z * (grid_size + 1) + x
			var top_right := top_left + 1
			var bottom_left := (z + 1) * (grid_size + 1) + x
			var bottom_right := bottom_left + 1

			# First triangle (faces up)
			indices[index_idx] = top_left
			indices[index_idx + 1] = top_right
			indices[index_idx + 2] = bottom_left

			# Second triangle (faces up)
			indices[index_idx + 3] = top_right
			indices[index_idx + 4] = bottom_right
			indices[index_idx + 5] = bottom_left

			index_idx += 6

	# Skirts: copy each edge row/column downward and stitch it, facing outwards,
	# so cracks between differently tessellated neighbours never show: where one
	# mesh stands higher than its neighbour one looks at its skirt from outside
	var skirt_base := surface_vertex_count
	var edges: Array[PackedInt32Array] = []
	var north := PackedInt32Array()
	var south := PackedInt32Array()
	var west := PackedInt32Array()
	var east := PackedInt32Array()
	for i in range(grid_size + 1):
		north.append(i)
		south.append(grid_size * (grid_size + 1) + i)
		west.append(i * (grid_size + 1))
		east.append(i * (grid_size + 1) + grid_size)
	edges.append(north)
	edges.append(south)
	edges.append(west)
	edges.append(east)

	for k in range(edges.size()):
		var edge := edges[k]
		# North and east run the other way round, seen from outside
		var turned := k == 0 or k == 3
		for i in range(edge.size()):
			var src := edge[i]
			vertices[skirt_base + i] = vertices[src] - Vector3(0.0, skirt_depth, 0.0)
			normals[skirt_base + i] = normals[src]
			shares[skirt_base + i] = shares[src]
			traits[skirt_base + i] = traits[src]
		for i in range(edge.size() - 1):
			var a := edge[i]
			var b := edge[i + 1]
			var c := skirt_base + i
			var d := skirt_base + i + 1
			indices[index_idx] = a
			indices[index_idx + 1] = c if turned else b
			indices[index_idx + 2] = b if turned else c
			indices[index_idx + 3] = b
			indices[index_idx + 4] = c if turned else d
			indices[index_idx + 5] = d if turned else c
			index_idx += 6
		skirt_base += edge.size()

	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = shares
	arrays[Mesh.ARRAY_TEX_UV] = traits
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays


## The shares and traits of each surface type
func _build_type_tables() -> void:
	var count := GameEnums.SurfaceType.size()
	_type_shares.resize(count)
	_type_traits.resize(count)
	for type in range(count):
		# Shares of rock, ice, scree and earth; what is left is snow
		var share := Color(0.0, 0.0, 0.0, 0.0)
		var caught := CAUGHT_BARE
		var ground_state := 0.0
		match type:
			GameEnums.SurfaceType.SNOW_FIRM:
				caught = CAUGHT_BY_SNOW
				ground_state = SNOW_FIRM
			GameEnums.SurfaceType.SNOW_SOFT:
				caught = CAUGHT_BY_SNOW
				ground_state = SNOW_SOFT
			GameEnums.SurfaceType.SNOW_PACKED:
				caught = CAUGHT_BY_SNOW
				ground_state = SNOW_LUMPS
			GameEnums.SurfaceType.SNOW_POWDER:
				caught = CAUGHT_BY_SNOW
				ground_state = SNOW_POWDER
			GameEnums.SurfaceType.ICE:
				share.g = 1.0
			GameEnums.SurfaceType.ROCK, GameEnums.SurfaceType.ROCK_DRY:
				share.r = 1.0
			GameEnums.SurfaceType.ROCK_WET:
				share.r = 1.0
				ground_state = WET
			GameEnums.SurfaceType.MIXED:
				share.r = 1.0
				caught = CAUGHT_MIXED
			GameEnums.SurfaceType.SCREE:
				share.b = 1.0
			GameEnums.SurfaceType.GRASS:
				share.a = 1.0
			GameEnums.SurfaceType.MUD:
				share.a = 1.0
				ground_state = WET
		_type_shares[type] = share
		_type_traits[type] = Vector2(caught, ground_state)


# =============================================================================
# COLLISION GENERATION
# =============================================================================

## Generate collision shape for a chunk from the same samples as the mesh
func _generate_chunk_collision(chunk: TerrainChunk) -> void:
	var static_body := StaticBody3D.new()
	static_body.name = "Collider_%d_%d" % [chunk.chunk_coords.x, chunk.chunk_coords.y]

	var collision_shape := CollisionShape3D.new()
	var heightmap_shape := HeightMapShape3D.new()

	var map_width := chunk.resolution + 1
	var map_depth := chunk.resolution + 1

	heightmap_shape.map_width = map_width
	heightmap_shape.map_depth = map_depth

	var height_data := PackedFloat32Array()
	height_data.resize(map_width * map_depth)

	# Heights are relative to world_origin.y and pre-divided by the cell size,
	# because the shape is scaled uniformly by it (see below)
	for z in range(map_depth):
		for x in range(map_width):
			height_data[z * map_width + x] = (_padded_height(x, z) - chunk.world_origin.y) / chunk.cell_size

	heightmap_shape.map_data = height_data
	collision_shape.shape = heightmap_shape

	# HeightMapShape3D is centred on its XZ extent with 1 unit between samples:
	# scale to the cell size and shift by half a chunk so sample (0, 0) lands on
	# the chunk origin. The scale must be uniform: the physics engine does not
	# support non-uniformly scaled shapes, and a (cell, 1, cell) heightmap
	# flips its contact normals now and then, so a body moving fast over it
	# hits the underside of the ground and stops dead.
	collision_shape.position = Vector3(chunk.chunk_size * 0.5, 0.0, chunk.chunk_size * 0.5)
	collision_shape.scale = Vector3.ONE * chunk.cell_size

	static_body.add_child(collision_shape)
	static_body.position = chunk.world_origin

	# Set collision layer/mask
	static_body.collision_layer = 1  # Terrain layer
	static_body.collision_mask = 0   # Terrain doesn't need to detect anything

	collider_parent.add_child(static_body)
	chunk_colliders[chunk.chunk_coords] = static_body


# =============================================================================
# LOD MANAGEMENT
# =============================================================================

## How much the picture may cost (PictureQuality.Detail): how far off the ground
## is drawn how finely
func set_picture_detail(level: int) -> void:
	lod_distances.assign(LOD_DISTANCES.get(level, LOD_DISTANCES[PictureQuality.Detail.HIGH]))
	if terrain_service != null and is_inside_tree():
		_update_lod_from_camera()


## Update LOD based on camera position. at_once: join the meshes of the blocks
## that have not been joined yet now, instead of one a frame
func update_lod(camera_pos: Vector3, at_once: bool = true) -> void:
	_blocks_to_join.clear()
	# Blocks whose chunks do not all want the same coarse mesh, and what those of
	# the others want
	var wanted := {}
	for coords: Vector2i in chunk_meshes:
		var chunk: TerrainChunk = terrain_service.chunks.get(coords)
		if chunk == null:
			continue

		var chunk_center := chunk.world_origin + Vector3(
			chunk.chunk_size * 0.5,
			(chunk.min_elevation + chunk.max_elevation) * 0.5,
			chunk.chunk_size * 0.5
		)
		var distance := camera_pos.distance_to(chunk_center)

		# Determine LOD level based on distance thresholds
		var target_lod := 0
		for i in range(lod_distances.size()):
			if distance > lod_distances[i]:
				target_lod = i + 1

		# Clamp to available LOD levels
		target_lod = mini(target_lod, lod_resolutions.size() - 1)

		# Switch mesh if LOD level changed
		if target_lod != int(chunk_current_lod.get(coords, 0)):
			set_chunk_lod(coords, target_lod)

		var block := _block_of(coords)
		var others: Vector2i = wanted.get(block, Vector2i(target_lod, 0))
		wanted[block] = Vector2i(target_lod if others.x == target_lod else 0, others.y + 1)

	# The whole mountain stays visible (fog handles distance); LOD alone
	# keeps the triangle count down. Distance culling once hid every
	# chunk when a far-away camera was sampled
	for block: Vector2i in wanted:
		var alike: Vector2i = wanted[block]
		var joined_lod := alike.x if alike.y == BLOCK * BLOCK else 0
		if joined_lod > 0 and not at_once and not _block_meshes.has(Vector3i(block.x, block.y, joined_lod)):
			# (Until then its chunks are drawn one by one)
			_blocks_to_join[block] = joined_lod
			joined_lod = 0
		_show_block(block, joined_lod)


func _block_of(chunk_coords: Vector2i) -> Vector2i:
	var from_corner := chunk_coords - _first_chunk
	return Vector2i(floori(float(from_corner.x) / BLOCK), floori(float(from_corner.y) / BLOCK))


## The chunk of a block with the least x and z
func _corner_of(block: Vector2i) -> Vector2i:
	return _first_chunk + block * BLOCK


## Draw a block as one mesh of this LOD, or, with 0, chunk by chunk
func _show_block(block: Vector2i, lod_level: int) -> void:
	var node: MeshInstance3D = _block_nodes.get(block)
	if lod_level > 0:
		if node == null:
			node = MeshInstance3D.new()
			node.name = "Block_%d_%d" % [block.x, block.y]
			node.material_override = terrain_material
			mesh_parent.add_child(node)
			_block_nodes[block] = node
		var key := Vector3i(block.x, block.y, lod_level)
		if not _block_meshes.has(key):
			_block_meshes[key] = _create_block_mesh(block, lod_level)
		if node.mesh != _block_meshes[key]:
			node.mesh = _block_meshes[key]
			node.position = terrain_service.chunks[_corner_of(block)].world_origin
	if node != null:
		node.visible = lod_level > 0
	for z in range(BLOCK):
		for x in range(BLOCK):
			var own: MeshInstance3D = chunk_meshes.get(_corner_of(block) + Vector2i(x, z))
			if own != null:
				own.visible = lod_level <= 0


func _drop_block(block: Vector2i) -> void:
	for lod_level in range(1, lod_resolutions.size()):
		_block_meshes.erase(Vector3i(block.x, block.y, lod_level))
	if _block_nodes.has(block):
		_show_block(block, 0)


## The meshes of a block's chunks joined into one, without the skirts between them
func _create_block_mesh(block: Vector2i, lod_level: int) -> ArrayMesh:
	var joined := []
	joined.resize(Mesh.ARRAY_MAX)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var shares := PackedColorArray()
	var traits := PackedVector2Array()
	var origin: Vector3 = terrain_service.chunks[_corner_of(block)].world_origin
	for z in range(BLOCK):
		for x in range(BLOCK):
			var coords := _corner_of(block) + Vector2i(x, z)
			var own: Array = _chunk_lod_arrays[coords][lod_level]
			var place := Transform3D(Basis.IDENTITY, terrain_service.chunks[coords].world_origin - origin)
			vertices.append_array(place * (own[Mesh.ARRAY_VERTEX] as PackedVector3Array))
			normals.append_array(own[Mesh.ARRAY_NORMAL])
			shares.append_array(own[Mesh.ARRAY_COLOR])
			traits.append_array(own[Mesh.ARRAY_TEX_UV])
			if not _block_indices.has(lod_level):
				_block_indices[lod_level] = _join_block_indices(own[Mesh.ARRAY_INDEX], own[Mesh.ARRAY_VERTEX].size())
	joined[Mesh.ARRAY_VERTEX] = vertices
	joined[Mesh.ARRAY_NORMAL] = normals
	joined[Mesh.ARRAY_COLOR] = shares
	joined[Mesh.ARRAY_TEX_UV] = traits
	joined[Mesh.ARRAY_INDEX] = _block_indices[lod_level]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, joined)
	return mesh


## The corners of a block's chunks one after the other, given those of one: its
## surface and then its four skirts of equal length (north, south, west, east)
static func _join_block_indices(own: PackedInt32Array, vertex_count: int) -> PackedInt32Array:
	# grid * grid * 6 corners of ground, and 6 for each step along a skirt
	var grid := roundi(sqrt(4.0 + own.size() / 6.0)) - 2
	var ground := grid * grid * 6
	var joined := PackedInt32Array()
	for z in range(BLOCK):
		for x in range(BLOCK):
			var first := (z * BLOCK + x) * vertex_count
			for i in range(ground):
				joined.append(own[i] + first)
			var outside: Array[bool] = [z == 0, z == BLOCK - 1, x == 0, x == BLOCK - 1]
			for side in range(4):
				if outside[side]:
					for i in range(ground + side * grid * 6, ground + (side + 1) * grid * 6):
						joined.append(own[i] + first)
	return joined


## Get current LOD level for a chunk
func get_chunk_lod(chunk_coords: Vector2i) -> int:
	return chunk_current_lod.get(chunk_coords, 0)


## Force a specific LOD level for a chunk (useful for debugging)
func set_chunk_lod(chunk_coords: Vector2i, lod_level: int) -> void:
	if not chunk_meshes.has(chunk_coords):
		return

	var lod_meshes: Array = chunk_lod_meshes.get(chunk_coords, [])
	lod_level = clampi(lod_level, 0, lod_meshes.size() - 1)

	if lod_level < lod_meshes.size():
		var mesh_instance: MeshInstance3D = chunk_meshes[chunk_coords]
		mesh_instance.mesh = lod_meshes[lod_level]
		chunk_current_lod[chunk_coords] = lod_level


## Set the camera reference for LOD updates
func set_camera(cam: Camera3D) -> void:
	camera = cam


# =============================================================================
# DYNAMIC UPDATES
# =============================================================================

## Update terrain visuals for a specific area (e.g., after avalanche, tracks)
func update_area(center: Vector3, radius: float) -> void:
	if terrain_service == null:
		return

	# Find affected chunks, seen from above: chunk origins lie at height zero
	var affected_chunks: Array[Vector2i] = []
	var flat_center := Vector2(center.x, center.z)

	for coords in terrain_service.chunks:
		var chunk: TerrainChunk = terrain_service.chunks[coords]
		var chunk_center := Vector2(chunk.world_origin.x, chunk.world_origin.z) + Vector2.ONE * chunk.chunk_size * 0.5

		if chunk_center.distance_to(flat_center) < radius + chunk.chunk_size:
			affected_chunks.append(coords)

	# Regenerate affected chunk meshes
	for coords in affected_chunks:
		# Clean up existing mesh instance
		if chunk_meshes.has(coords):
			var old_instance: MeshInstance3D = chunk_meshes[coords]
			old_instance.mesh = null
			old_instance.queue_free()
			chunk_meshes.erase(coords)

		# Clean up LOD data for this chunk
		chunk_lod_meshes.erase(coords)
		chunk_current_lod.erase(coords)

		# Regenerate the chunk with new LOD meshes
		var chunk: TerrainChunk = terrain_service.chunks[coords]
		_fill_padded_samples(chunk)
		_fill_cell_ground(chunk)
		_generate_chunk_mesh(chunk)


# =============================================================================
# DEBUG VISUALIZATION
# =============================================================================

## Draw debug visualization for terrain analysis
func draw_debug_overlay(chunk: TerrainChunk) -> void:
	# This would create visual markers for cliffs, exit zones, etc.
	# Useful during development

	for cliff_coords in chunk.cliff_cells:
		var cell := chunk.get_cell(cliff_coords)
		_create_debug_marker(cell.position, Color.RED, "cliff")

	for exit_coords in chunk.exit_zone_cells:
		var cell := chunk.get_cell(exit_coords)
		_create_debug_marker(cell.position, Color.GREEN, "exit")


func _create_debug_marker(pos: Vector3, color: Color, _type: String) -> void:
	var marker := CSGSphere3D.new()
	marker.radius = 1.0
	marker.position = pos + Vector3(0, 1, 0)

	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.emission_enabled = true
	material.emission = color
	marker.material = material

	add_child(marker)
