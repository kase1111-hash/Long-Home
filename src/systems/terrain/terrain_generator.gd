class_name TerrainGenerator
extends Node3D
## Builds what is seen of the ground and what stands under it, from the packed
## arrays of TerrainService.grid.
##
## The colliders of the whole mountain are made when it is loaded, each from the
## same heights as the finest mesh, and never go: a body far from the climber
## lies on the ground like any other.
##
## The picture is a tree of square tiles. The tiles of a chunk have a vertex every
## 2 m or every 4 m and exist only near the climber (detail_step, which
## TerrainDetail calls). Above them come tiles of 2 x 2, 4 x 4 and 8 x 8 chunks
## with a vertex every 8, 16 and 32 m, all of them made when the mountain is
## loaded. A tile is drawn as one mesh until the camera is close enough for its
## parts; a chunk whose detail is not there yet is drawn with a vertex every 8 m.
## So there is always something to draw, and never a hole.
##
## Each vertex carries what the ground is made of, taken from the grid: COLOR has
## the shares of rock, ice, scree and earth (the rest is snow), UV two traits (the
## snow caught on the rock; the kind of snow, or below zero how wet the ground
## is). terrain_ground.gdshader draws the ground from them, in the colours of the
## mountain's MountainPalette; all tiles share one material.
##
## Neighbours take the vertices on their common edge from the same place in the
## grid, normals included, so equally fine tiles meet without a seam. Between a
## fine one and a coarse one hang aprons (SKIRTS).

# =============================================================================
# SIGNALS
# =============================================================================

## The fine meshes of a chunk are there, or have been made again
signal chunk_mesh_generated(chunk_coords: Vector2i)

# =============================================================================
# CONFIGURATION
# =============================================================================

## Material for terrain rendering (the ground shader's is built when null)
@export var terrain_material: Material

## How finely a tile is drawn is its level: it has a vertex for every so many of
## the grid, two to the power of the level. This is the coarsest one of a single
## chunk, which can be made at any time; anything finer is detail.
const CHUNK_LEVEL := 2
## Tiles come in so many sizes: 1, 2, 4 and 8 chunks along the side
const SIZES := 4

## Metres from the camera to the middle of a chunk (for a larger tile: of the
## nearest of its chunks) from which the next coarser level will do. Set by
## set_picture_detail()
@export var lod_distances: Array[float] = [140.0, 280.0, 560.0, 1120.0]

## The same for each PictureQuality.Detail
const LOD_DISTANCES := {
	PictureQuality.Detail.LOW: [75.0, 170.0, 400.0, 800.0],
	PictureQuality.Detail.MEDIUM: [105.0, 220.0, 480.0, 960.0],
	PictureQuality.Detail.HIGH: [140.0, 280.0, 560.0, 1120.0],
}

## Depth of the apron hanging from each edge of a tile, for each level (metres).
## It hides the cracks beside a tile of another level: the coarser of the two
## strays from the ground, by up to 15 m with a vertex every 8 m and 45 m with one
## every 32 m, where an edge crosses a cliff
const SKIRTS: Array[float] = [16.0, 16.0, 28.0, 48.0, 48.0]

## Where a vertex seen from afar (CHUNK_LEVEL and coarser) looks for what the ground
## round it is made of: so many vertices of the grid to either side, 8 m apart, all
## that lie in the square it stands for. They are the middles of the nodes of
## TerrainOverview, where the first reading of a mountain looks too: so a place has
## the same colours before and after it is known exactly
const LOOKS: Array[int] = [-2, 2]
const LOOKS_FAR: Array[int] = [-6, -2, 2, 6]

## The ground is drawn after everything that stands on it (Material.
## render_priority): each of its pixels costs more than any other, so those that
## a tree, a boulder or the climber hides are not to be worked out at all
const DRAWN_AFTER := 1

## Seconds between two looks at how far off everything is
const LOOK_INTERVAL := 0.25

## Time in one frame for meshes further off that have to be made again, or that
## join the chunks of a tile into one (microseconds)
const BUDGET_USEC := 500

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

## Snow at the foot of a wall and on its rim looks like rock with snow on it, or it
## would climb the wall in white triangles as high as a house, in the 2 m meshes and
## in those of 4 m that take their place further off. It lies by a wall
## where the ground goes up or down to one side by so much (metres per metre), and is
## asked only where the ground is as steep as this over both sides (the same, squared)
const BY_A_WALL := 1.4
const MAY_BE_BY_A_WALL := 0.3
const SNOW_BY_A_WALL := Color(0.9, 0.0, 0.0, 0.0)

# =============================================================================
# STATE
# =============================================================================

## A square piece of the mountain that can be drawn as one mesh: a chunk, or 2 x 2,
## 4 x 4 or 8 x 8 of them (fewer at the edge of the mountain)
class Tile:
	## Its chunks, counted from the north-western one of the mountain
	var area: Rect2i = Rect2i()
	## The box in which the middles of its chunks lie
	var low: Vector3 = Vector3.INF
	var high: Vector3 = -Vector3.INF
	## The level of the mesh it always has (a chunk: can always have)
	var level: int = 0
	## Its four quarters; none for a chunk
	var parts: Array = []
	## Level -> ArrayMesh
	var meshes: Dictionary = {}
	## A chunk with its fine meshes
	var has_detail: bool = false
	## What draws it, and the level it is drawn at: -1 while it is not
	var node: MeshInstance3D = null
	var shown: int = -1
	## Its parts are drawn, or parts of theirs
	var is_split: bool = false


## A mesh in the making: a row of vertices after the other
class Sheet:
	var tile: Tile = null
	var level: int = 0
	## How many steps of the level it is long and wide, and the row that is next
	var columns: int = 0
	var rows: int = 0
	var next_row: int = 0
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var shares: PackedColorArray = PackedColorArray()
	var traits: PackedVector2Array = PackedVector2Array()


## Not drawn (Tile.shown)
const NOWHERE := -1
## A time that never comes (Time.get_ticks_usec)
const NEVER := 1 << 62

## Reference to terrain service
var terrain_service: TerrainService

## The ground that is drawn, and whether chunks are missing in it
var _grid: TerrainGrid = null
var _has_gaps: bool = false

## The nodes that draw a chunk by itself, for chunks with detail and those that
## stand in between (chunk_coords -> MeshInstance3D)
var chunk_meshes: Dictionary = {}

## What stands under every chunk of the mountain (chunk_coords -> StaticBody3D)
var chunk_colliders: Dictionary = {}

## Parent node for terrain meshes
var mesh_parent: Node3D

## Parent node for collision shapes
var collider_parent: Node3D

## The tiles by their size, chunks first, each by its place among those of its
## size (Vector2i -> Tile); and the largest ones, once all are there
var _tiles: Array[Dictionary] = []
var _roots: Array[Tile] = []

## What is still to be done for a mountain that is being loaded: the size and
## the place that are next, and the mesh in the making
var _next_size: int = 0
var _next_place: Vector2i = Vector2i.ZERO
var _loading_sheet: Sheet = null
var _loading_usec: int = 0
## What is left of the mountain before: its colliders and its tiles
var _leaving: Array = []

## Fine meshes in the making (chunk_coords -> Sheet)
var _detail_sheets: Dictionary = {}
## Meshes to be made when there is time, first come first served
var _orders: Array[Sheet] = []

## The corners of a mesh are the same for all of one shape (Vector2i(columns,
## rows) -> PackedInt32Array)
static var _corners: Dictionary = {}

## Camera to go by while it is the one in use (null = whichever is)
var camera: Camera3D = null

## Where the picture was last chosen for, and how long ago
var _eye: Vector3 = Vector3.INF
var _since_look: float = 0.0

## The textures of the ground shader, made once for the whole session
static var _noise_map: ImageTexture = null
static var _wind_map: ImageTexture = null
static var _cell_maps: Array[ImageTexture] = []

## Shares and traits by GameEnums.SurfaceType, and the traits below the snow line.
## (Traits go in UV: the Compatibility renderer of Godot 4.2 passes on only the
## first of the four bytes of a CUSTOM channel)
var _type_shares: PackedColorArray = PackedColorArray()
var _type_traits: PackedVector2Array = PackedVector2Array()
var _type_traits_below: PackedVector2Array = PackedVector2Array()

## TerrainService.load_serial the ground was built for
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

	print("[TerrainGenerator] Connected to TerrainService")

	# Terrain may already be loaded (generator attached late)
	if terrain_service.is_loaded():
		_on_terrain_loaded(terrain_service.current_mountain)


## The service has its own generator build the mountain while it loads it; any
## other one does so now
func _on_terrain_loaded(_mountain_id: String) -> void:
	if _built_serial == terrain_service.load_serial:
		return
	start_mountain()
	while not mountain_step(NEVER):
		pass


func _process(delta: float) -> void:
	_since_look += delta
	if _since_look >= LOOK_INTERVAL:
		_update_lod_from_camera(false)
	if not _orders.is_empty():
		_work_off_orders(Time.get_ticks_usec() + BUDGET_USEC)


func _update_lod_from_camera(at_once: bool = true) -> void:
	_since_look = 0.0
	# Always follow the camera that is rendering right now. A camera cached
	# earlier (the drone's, before it found its subject, sits near the
	# origin 3 km below the mountain) would drive every chunk to its
	# coarsest LOD
	var active := camera
	if active == null or not is_instance_valid(active) or not active.current:
		active = get_viewport().get_camera_3d()
	if active != null:
		update_lod(active.global_position, at_once)


# =============================================================================
# GROUND MATERIAL
# =============================================================================

## The ground shader with its textures; _dress_for_mountain() gives it the colours
func _create_ground_material() -> ShaderMaterial:
	make_textures(NEVER)
	var material := ShaderMaterial.new()
	material.shader = GROUND_SHADER
	material.set_shader_parameter("noise_map", _noise_map)
	material.set_shader_parameter("wind_map", _wind_map)
	material.set_shader_parameter("cell_map", _cell_maps[0])
	material.set_shader_parameter("third_cell_map", _cell_maps[1])
	return material


## Make the textures of the ground shader, one after the other until this time
## (Time.get_ticks_usec). True when all of them are there. The first generator needs
## them; in a browser they are made before it, with pictures in between
static func make_textures(until_usec: int) -> bool:
	if _noise_map == null:
		_noise_map = _make_noise_map()
	elif _wind_map == null:
		_wind_map = _make_wind_map()
	elif _cell_maps.is_empty():
		_cell_maps = _make_cell_maps()
	if not _cell_maps.is_empty():
		return true
	return make_textures(until_usec) if Time.get_ticks_usec() < until_usec else false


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


## The light that rock has back from the snow round it (EnvironmentVisuals)
func set_snow_light(light: Vector3) -> void:
	var material := terrain_material as ShaderMaterial
	if material != null and material.shader == GROUND_SHADER:
		material.set_shader_parameter("snow_light", light)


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
# THE WHOLE MOUNTAIN
# =============================================================================

## Begin with the mountain that TerrainService has now. The one from before goes
## with the first steps.
func start_mountain() -> void:
	if terrain_service == null:
		return
	_clear()
	_grid = terrain_service.grid
	_has_gaps = false
	for z in range(_grid.squares.y):
		for x in range(_grid.squares.x):
			_has_gaps = _has_gaps or not _grid.has_square(Vector2i(x, z))
	_built_serial = terrain_service.load_serial
	_dress_for_mountain(terrain_service.current_mountain)
	_loading_usec = 0
	# Every size whose mesh takes whole steps, down to the odd chunk at an edge
	_tiles = [{}]
	while _tiles.size() < SIZES and _grid.chunk_resolution % (1 << _level_of(_tiles.size())) == 0:
		_tiles.append({})


## Go on with it for about so long: first the old mountain goes, then come the
## colliders of all chunks, then the tiles, from the smallest up. True when the
## whole mountain is there, if only coarsely.
func mountain_step(budget_us: int) -> bool:
	if _next_size >= _tiles.size() and _loading_sheet == null:
		return true
	var started := Time.get_ticks_usec()
	var until := NEVER if budget_us >= NEVER else started + budget_us
	while true:
		if not _leaving.is_empty():
			_let_go_of(_leaving.pop_back())
		elif _loading_sheet != null:
			if _add_rows(_loading_sheet, until):
				_keep(_loading_sheet)
				_loading_sheet = null
		else:
			_lay_tile(_next_size, _next_place)
			_go_to_next_place()
		if _loading_sheet == null and _next_size >= _tiles.size():
			break
		if Time.get_ticks_usec() >= until:
			_loading_usec += Time.get_ticks_usec() - started
			return false
	_roots.assign(_tiles.back().values())
	_loading_usec += Time.get_ticks_usec() - started
	print("[TerrainGenerator] Built %d colliders and the ground from afar in %d ms" % [
		chunk_colliders.size(), _loading_usec / 1000
	])
	_eye = Vector3.INF
	_update_lod_from_camera(false)
	if _eye == Vector3.INF:
		update_lod(_eye, false)
	return true


## All of it now, with the detail of every chunk (tests and tools)
func rebuild_all() -> void:
	if terrain_service == null:
		return
	start_mountain()
	while not mountain_step(NEVER):
		pass
	for coords: Vector2i in chunk_colliders:
		terrain_service.ensure_analysed(coords)
	for coords: Vector2i in chunk_colliders:
		detail_step(coords, NEVER)
	_update_lod_from_camera()


func _clear() -> void:
	for tiles: Dictionary in _tiles:
		_leaving.append_array(tiles.values())
	_tiles = []
	_roots = []
	chunk_meshes.clear()
	_leaving.append_array(chunk_colliders.values())
	chunk_colliders.clear()
	_detail_sheets.clear()
	_orders.clear()
	_loading_sheet = null
	_next_size = 0
	_next_place = Vector2i.ZERO


## Chunks along the side of the tiles of a size, and the level they always have
static func _side_of(size: int) -> int:
	return 1 << size


static func _level_of(size: int) -> int:
	return CHUNK_LEVEL + maxi(size - 1, 0)


func _go_to_next_place() -> void:
	var side := _side_of(_next_size)
	_next_place.x += 1
	if _next_place.x * side >= _grid.squares.x:
		_next_place = Vector2i(0, _next_place.y + 1)
	if _next_place.y * side >= _grid.squares.y:
		_next_place = Vector2i.ZERO
		_next_size += 1


## Put a tile in its place, and begin its mesh. A chunk gets its collider here, a
## larger tile finds its parts ready.
func _lay_tile(size: int, place: Vector2i) -> void:
	var tile := Tile.new()
	tile.level = _level_of(size)
	if size == 0:
		if not _grid.has_square(place):
			return
		tile.area = Rect2i(place, Vector2i.ONE)
		_tiles[0][place] = tile
		_lay_collider(place)
		_measure(tile)
		return
	var side := _side_of(size)
	tile.area = Rect2i(place * side, Vector2i.ONE * side).intersection(Rect2i(Vector2i.ZERO, _grid.squares))
	var is_whole := true
	for z in range(2):
		for x in range(2):
			var part: Tile = _tiles[size - 1].get(place * 2 + Vector2i(x, z))
			if part != null:
				tile.parts.append(part)
				tile.low = _least(tile.low, part.low)
				tile.high = -_least(-tile.high, -part.high)
				is_whole = is_whole and (size == 1 or part.meshes.has(part.level))
	if tile.parts.is_empty():
		return
	_tiles[size][place] = tile
	# (Where a chunk is missing there is no one mesh for all: its parts are drawn)
	if is_whole and _chunks_in(tile) == tile.area.size.x * tile.area.size.y:
		_loading_sheet = _new_sheet(tile, tile.level)


static func _least(a: Vector3, b: Vector3) -> Vector3:
	return Vector3(minf(a.x, b.x), minf(a.y, b.y), minf(a.z, b.z))


func _chunks_in(tile: Tile) -> int:
	if tile.parts.is_empty():
		return 1
	var count := 0
	for part: Tile in tile.parts:
		count += _chunks_in(part)
	return count


## Where the middle of a chunk lies, half way between its lowest and its highest
## ground
func _measure(tile: Tile) -> void:
	var res := _grid.chunk_resolution
	var corner := _grid.first_vertex(tile.area.position)
	var heights := _grid.heights
	var low := INF
	var high := -INF
	for z in range(0, res, 4):
		for i in range(corner + z * _grid.width, corner + z * _grid.width + res, 4):
			low = minf(low, heights[i])
			high = maxf(high, heights[i])
	var middle := _grid.origin + (Vector2(tile.area.position) + Vector2(0.5, 0.5)) * float(res) * _grid.cell_size
	tile.low = Vector3(middle.x, (low + high) * 0.5, middle.y)
	tile.high = tile.low


# =============================================================================
# DETAIL
# =============================================================================

## Go on with the fine meshes of a chunk for about so long, the finest first.
## True when they are there. The surfaces of the chunk and of those round it have
## to be known (TerrainDetail sees to that).
func detail_step(coords: Vector2i, budget_us: int) -> bool:
	var tile := _chunk_at(coords)
	if tile == null or tile.has_detail:
		return true
	var until := NEVER if budget_us >= NEVER else Time.get_ticks_usec() + budget_us
	var sheet: Sheet = _detail_sheets.get(coords)
	if sheet == null:
		sheet = _new_sheet(tile, 0)
		_detail_sheets[coords] = sheet
	while _add_rows(sheet, until):
		_keep(sheet)
		if sheet.level == CHUNK_LEVEL - 1:
			_detail_sheets.erase(coords)
			_begin_detail(coords, tile)
			return true
		sheet = _new_sheet(tile, sheet.level + 1)
		_detail_sheets[coords] = sheet
		if Time.get_ticks_usec() >= until:
			break
	return false


func has_detail(coords: Vector2i) -> bool:
	var tile := _chunk_at(coords)
	return tile != null and tile.has_detail


## The fine meshes of a chunk go, finished or not. What is seen of it from now on
## is there already, or made here and now.
func drop_detail(coords: Vector2i) -> void:
	_detail_sheets.erase(coords)
	var tile := _chunk_at(coords)
	if tile == null:
		return
	for level in range(CHUNK_LEVEL):
		tile.meshes.erase(level)
	if not tile.has_detail:
		return
	tile.has_detail = false
	if _tiles.size() > 1:
		var joined: Tile = _tiles[1][tile.area.position / 2]
		joined.meshes.erase(CHUNK_LEVEL - 1)
		if joined.is_split or joined.shown == CHUNK_LEVEL - 1:
			_choose(joined, _eye)
	elif tile.shown != NOWHERE:
		_choose(tile, _eye)
	if tile.shown == NOWHERE:
		_forget_node(tile)


## A chunk has all its fine meshes: they are drawn from the next look on
func _begin_detail(coords: Vector2i, tile: Tile) -> void:
	tile.has_detail = true
	if tile.node == null:
		_make_node(tile)
		tile.node.mesh = tile.meshes[0]
		tile.node.visible = false
	_since_look = LOOK_INTERVAL
	chunk_mesh_generated.emit(coords)


func _chunk_at(coords: Vector2i) -> Tile:
	if _tiles.is_empty() or terrain_service == null:
		return null
	return _tiles[0].get(coords - terrain_service.first_chunk)


# =============================================================================
# CHANGES
# =============================================================================

## The heights or surfaces of a chunk have changed (a crevasse bridge giving way,
## the debris of an avalanche): a new collider and, where there are any, new fine
## meshes at once. What is seen of it from afar follows within a few frames.
func rebuild_chunk(coords: Vector2i) -> void:
	var tile := _chunk_at(coords)
	if tile == null:
		return
	_lay_collider(tile.area.position)
	_measure(tile)
	_detail_sheets.erase(coords)
	tile.meshes.erase(CHUNK_LEVEL)
	for sheet in _orders:
		if sheet.tile == tile:
			sheet.next_row = 0
	if tile.has_detail:
		for level in range(CHUNK_LEVEL):
			_make_now(tile, level)
	if tile.shown != NOWHERE:
		_show(tile, tile.shown)
	# (Slopes are taken over the edge of a tile, by at most half a chunk)
	for size in range(1, _tiles.size()):
		var from := (tile.area.position - Vector2i.ONE).clamp(Vector2i.ZERO, _grid.squares) / _side_of(size)
		var to := (tile.area.position + Vector2i.ONE) / _side_of(size)
		for z in range(from.y, to.y + 1):
			for x in range(from.x, to.x + 1):
				var larger: Tile = _tiles[size].get(Vector2i(x, z))
				if larger != null:
					for level: int in larger.meshes:
						_order(larger, level)
	chunk_mesh_generated.emit(coords)


## Have a mesh made when there is time. One that is being made begins again.
func _order(tile: Tile, level: int) -> void:
	for sheet in _orders:
		if sheet.tile == tile and sheet.level == level:
			sheet.next_row = 0
			return
	_orders.append(_new_sheet(tile, level))


func _work_off_orders(until: int) -> void:
	while not _orders.is_empty():
		var sheet := _orders[0]
		var tile := sheet.tile
		var is_chunk := tile.parts.is_empty()
		# (The detail may have come or gone in the meantime)
		if (is_chunk and tile.has_detail) or (sheet.level < tile.level and not _has_all_detail(tile)):
			_orders.pop_front()
			continue
		if not _add_rows(sheet, until):
			return
		_keep(sheet)
		_orders.pop_front()
		if tile.is_split:
			_choose(tile, _eye)
		elif is_chunk and _orders.is_empty():
			_since_look = LOOK_INTERVAL
		if Time.get_ticks_usec() >= until:
			return


# =============================================================================
# WHAT IS DRAWN
# =============================================================================

## How much the picture may cost (PictureQuality.Detail): how far off the ground
## is drawn how finely
func set_picture_detail(level: int) -> void:
	lod_distances.assign(LOD_DISTANCES.get(level, LOD_DISTANCES[PictureQuality.Detail.HIGH]))
	if not _roots.is_empty() and is_inside_tree():
		_update_lod_from_camera()


## Choose the tiles for a camera. The whole mountain stays visible (fog handles
## distance). at_once: make what is to be made for it now, instead of a little in
## each frame.
func update_lod(camera_pos: Vector3, at_once: bool = true) -> void:
	_eye = camera_pos
	for root: Tile in _roots:
		_choose(root, camera_pos)
	# (What is made for one look may be what the next one waits for)
	while at_once and not _orders.is_empty():
		_work_off_orders(NEVER)
		for root: Tile in _roots:
			_choose(root, camera_pos)


func set_camera(cam: Camera3D) -> void:
	camera = cam


## The level at which a chunk is drawn: a vertex every 2 to the power of this
## vertices of the grid (-1: not at all)
func get_chunk_lod(coords: Vector2i) -> int:
	if _chunk_at(coords) == null:
		return NOWHERE
	for size in range(_tiles.size()):
		var tile: Tile = _tiles[size].get((coords - terrain_service.first_chunk) / _side_of(size))
		if tile != null and tile.shown != NOWHERE:
			return tile.shown
	return NOWHERE


func _choose(tile: Tile, eye: Vector3) -> void:
	var away := eye.distance_to(eye.clamp(tile.low, tile.high)) if eye != Vector3.INF else INF
	var wanted := 0
	for distance in lod_distances:
		if away > distance:
			wanted += 1
	if tile.parts.is_empty():
		_show(tile, mini(wanted, CHUNK_LEVEL) if tile.has_detail else CHUNK_LEVEL)
		return
	if tile.meshes.has(tile.level) and (wanted >= tile.level or not _has_finer(tile)):
		_show(tile, tile.level)
		return
	# Four chunks that are to be drawn equally coarse are drawn as one
	if tile.level == CHUNK_LEVEL and wanted == CHUNK_LEVEL - 1 and tile.meshes.has(tile.level) and _has_all_detail(tile):
		if tile.meshes.has(wanted):
			_show(tile, wanted)
			return
		# (Until then one by one)
		_order(tile, wanted)
	if not tile.is_split:
		if tile.level == CHUNK_LEVEL and tile.meshes.has(tile.level) and not _has_all_parts(tile):
			_show(tile, tile.level)
			return
		_hide(tile)
		tile.is_split = true
	for part: Tile in tile.parts:
		_choose(part, eye)


## Are the meshes there that four chunks need to be drawn one by one? Those that
## are not are ordered; the four are drawn as one until then.
func _has_all_parts(tile: Tile) -> bool:
	var is_ready := true
	for part: Tile in tile.parts:
		if not part.has_detail and not part.meshes.has(CHUNK_LEVEL):
			_order(part, CHUNK_LEVEL)
			is_ready = false
	return is_ready


## Is anything gained by drawing the parts of a tile? Chunks without detail are no
## finer than the four of them together
func _has_finer(tile: Tile) -> bool:
	if tile.level > CHUNK_LEVEL:
		return true
	for part: Tile in tile.parts:
		if part.has_detail:
			return true
	return false


func _has_all_detail(tile: Tile) -> bool:
	for part: Tile in tile.parts:
		if not part.has_detail:
			return false
	return true


## Draw a tile as one mesh, at this level
func _show(tile: Tile, level: int) -> void:
	if tile.is_split:
		_hide(tile)
	if not tile.meshes.has(level):
		_make_now(tile, level)
	if tile.node == null:
		_make_node(tile)
	if tile.node.mesh != tile.meshes[level]:
		tile.node.mesh = tile.meshes[level]
	if tile.shown == NOWHERE:
		tile.node.visible = true
	tile.shown = level


## Draw nothing of a tile, nor of its parts
func _hide(tile: Tile) -> void:
	if tile.is_split:
		tile.is_split = false
		for part: Tile in tile.parts:
			_hide(part)
	if tile.shown != NOWHERE:
		tile.shown = NOWHERE
		tile.node.visible = false
		if tile.parts.is_empty() and not tile.has_detail:
			_forget_node(tile)


func _make_node(tile: Tile) -> void:
	tile.node = MeshInstance3D.new()
	tile.node.material_override = terrain_material
	var corner := _grid.origin + Vector2(tile.area.position * _grid.chunk_resolution) * _grid.cell_size
	tile.node.position = Vector3(corner.x, 0.0, corner.y)
	if tile.parts.is_empty():
		var coords := tile.area.position + terrain_service.first_chunk
		tile.node.name = "Chunk_%d_%d" % [coords.x, coords.y]
		chunk_meshes[coords] = tile.node
	else:
		tile.node.name = "Tile_%d_%d_%d" % [tile.level, tile.area.position.x, tile.area.position.y]
	mesh_parent.add_child(tile.node)


## A chunk without detail that is not drawn needs neither node nor mesh
func _forget_node(tile: Tile) -> void:
	_let_go_of(tile)
	tile.meshes.erase(CHUNK_LEVEL)
	chunk_meshes.erase(tile.area.position + terrain_service.first_chunk)


## The node of a tile, or a collider, goes
static func _let_go_of(what: Object) -> void:
	var tile := what as Tile
	var node: Node = tile.node if tile != null else what as Node
	if node == null:
		return
	if tile != null:
		# Unbind before freeing so the renderer never sees an instance whose
		# mesh RID was released first (the headless dummy renderer complains)
		tile.node.mesh = null
		tile.node = null
	node.get_parent().remove_child(node)
	node.queue_free()


# =============================================================================
# MESHES
# =============================================================================

func _make_now(tile: Tile, level: int) -> void:
	var sheet := _new_sheet(tile, level)
	_add_rows(sheet, NEVER)
	_keep(sheet)


func _new_sheet(tile: Tile, level: int) -> Sheet:
	var sheet := Sheet.new()
	sheet.tile = tile
	sheet.level = level
	sheet.columns = tile.area.size.x * _grid.chunk_resolution >> level
	sheet.rows = tile.area.size.y * _grid.chunk_resolution >> level
	return sheet


## Go on with a mesh until this time, but at least by one row. True when all its
## vertices are there.
func _add_rows(sheet: Sheet, until: int) -> bool:
	var count := sheet.columns + 1
	if sheet.next_row == 0:
		# With the lower edges of the four aprons
		var all := count * (sheet.rows + 1) + 2 * count + 2 * (sheet.rows + 1)
		sheet.vertices.resize(all)
		sheet.normals.resize(all)
		sheet.shares.resize(all)
		sheet.traits.resize(all)
	var vertices := sheet.vertices
	var normals := sheet.normals
	var shares := sheet.shares
	var traits := sheet.traits
	var share_of := _type_shares
	var traits_of := _type_traits
	var traits_below := _type_traits_below
	var snow_line := terrain_service.surface_classifier.snow_line

	# In vertices of the grid: from one of the mesh to the next, and half of that
	var step := 1 << sheet.level
	var half := step >> 1
	var looks := LOOKS_FAR if sheet.level > CHUNK_LEVEL + 1 else LOOKS
	var spacing := _grid.cell_size * step
	var inv_2s := 1.0 / (2.0 * spacing)
	var area := Rect2i(sheet.tile.area.position * _grid.chunk_resolution, sheet.tile.area.size * _grid.chunk_resolution)
	var from := area.position.x - step
	var length := area.size.x + 1 + 2 * step
	while sheet.next_row <= sheet.rows:
		var gz := sheet.next_row
		var z := area.position.y + gz * step
		var here: PackedFloat32Array = _along(_grid.heights, area, from, z, length)
		var north: PackedFloat32Array = _along(_grid.heights, area, from, z - step, length)
		var south: PackedFloat32Array = _along(_grid.heights, area, from, z + step, length)
		var kinds: PackedByteArray = _along(_grid.surfaces, area, from, z, length)
		var at := gz * count
		if step == 1:
			for x in range(1, count + 1):
				var height := here[x]
				vertices[at] = Vector3((x - 1) * spacing, height, gz * spacing)
				# Normal from central differences on the same sample grid
				var dx := (here[x + 1] - here[x - 1]) * inv_2s
				var dz := (south[x] - north[x]) * inv_2s
				normals[at] = Vector3(-dx, 1.0, -dz).normalized()
				var kind := kinds[x]
				shares[at] = share_of[kind]
				if kind <= SurfaceClassifier.SNOW_LAST and dx * dx + dz * dz > MAY_BE_BY_A_WALL:
					var beside := maxf(maxf(absf(here[x - 1] - height), absf(here[x + 1] - height)), maxf(absf(north[x] - height), absf(south[x] - height)))
					if beside > BY_A_WALL * spacing and not _stays_white(from + x, z):
						shares[at] = SNOW_BY_A_WALL
				traits[at] = traits_below[kind] if height < snow_line else traits_of[kind]
				at += 1
		elif sheet.level < CHUNK_LEVEL:
			# A coarse vertex stands for the ground round it, so it takes the mean
			# of what lies there, half a step away to all sides
			var kinds_north: PackedByteArray = _along(_grid.surfaces, area, from, z - half, length)
			var kinds_south: PackedByteArray = _along(_grid.surfaces, area, from, z + half, length)
			var x := step
			for gx in range(count):
				var height := here[x]
				vertices[at] = Vector3(gx * spacing, height, gz * spacing)
				var dx := (here[x + step] - here[x - step]) * inv_2s
				var dz := (south[x] - north[x]) * inv_2s
				normals[at] = Vector3(-dx, 1.0, -dz).normalized()
				var kind := kinds[x]
				traits[at] = traits_below[kind] if height < snow_line else traits_of[kind]
				var beside := share_of[kinds[x - half]] + share_of[kinds[x + half]] + share_of[kinds_north[x]] + share_of[kinds_south[x]]
				shares[at] = share_of[kind] * 0.4 + beside * 0.15
				if kind <= SurfaceClassifier.SNOW_LAST and dx * dx + dz * dz > MAY_BE_BY_A_WALL:
					var most := maxf(maxf(absf(here[x - step] - height), absf(here[x + step] - height)), maxf(absf(north[x] - height), absf(south[x] - height)))
					if most > BY_A_WALL * spacing and not _stays_white(from + x, z):
						shares[at] = SNOW_BY_A_WALL
				at += 1
				x += step
		else:
			# From afar it takes the mean of fewer places (LOOKS)
			var rows: Array[PackedByteArray] = []
			for beside in looks:
				rows.append(_along(_grid.surfaces, area, from, z + beside, length))
			var part := 1.0 / (looks.size() * looks.size())
			var x := step
			for gx in range(count):
				var height := here[x]
				vertices[at] = Vector3(gx * spacing, height, gz * spacing)
				var dx := (here[x + step] - here[x - step]) * inv_2s
				var dz := (south[x] - north[x]) * inv_2s
				normals[at] = Vector3(-dx, 1.0, -dz).normalized()
				var state_of := traits_below if height < snow_line else traits_of
				var share := Color(0.0, 0.0, 0.0, 0.0)
				var state := Vector2.ZERO
				for row in rows:
					for beside in looks:
						var kind := row[x + beside]
						share += share_of[kind]
						state += state_of[kind]
				shares[at] = share * part
				traits[at] = state * part
				at += 1
				x += step
		sheet.next_row += 1
		if Time.get_ticks_usec() >= until:
			break
	return sheet.next_row > sheet.rows


## Whether snow at vertex (x, z) of the grid is to look like snow although it lies by
## a wall: beside a crevasse, where an avalanche broke away or came to rest, and at
## the rim of the mountain, where the land beyond goes on with the same ground
func _stays_white(x: int, z: int) -> bool:
	if x <= 0 or z <= 0 or x >= _grid.width - 1 or z >= _grid.depth - 1:
		return true
	var vertex := z * _grid.width + x
	return terrain_service.surface_classifier.is_glacier(vertex) or _grid.cut_snow.has(vertex) or _grid.debris.has(vertex)


## So many samples of the grid in a row, from vertex (from, z) to the east. Off the
## mountain it goes on flat, as it does where a chunk beside area is missing.
func _along(samples: Variant, area: Rect2i, from: int, z: int, count: int) -> Variant:
	var width := _grid.width
	if not _has_gaps and from >= 0 and from + count <= width:
		var first := clampi(z, 0, _grid.depth - 1) * width + from
		return samples.slice(first, first + count)
	var row: Variant = samples.slice(0, 0)
	row.resize(count)
	var last := Vector2i(width - 1, _grid.depth - 1)
	for k in range(count):
		var place := Vector2i(from + k, z).clamp(Vector2i.ZERO, last)
		if _has_gaps and not _grid.has_square(place / _grid.chunk_resolution):
			place = place.clamp(area.position, area.end - Vector2i.ONE)
		row[k] = samples[place.y * width + place.x]
	return row


## Turn finished vertices into the mesh of a tile
func _keep(sheet: Sheet) -> void:
	_hang_aprons(sheet)
	var shape := Vector2i(sheet.columns, sheet.rows)
	if not _corners.has(shape):
		_corners[shape] = _make_corners(sheet.columns, sheet.rows)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = sheet.vertices
	arrays[Mesh.ARRAY_NORMAL] = sheet.normals
	arrays[Mesh.ARRAY_COLOR] = sheet.shares
	arrays[Mesh.ARRAY_TEX_UV] = sheet.traits
	arrays[Mesh.ARRAY_INDEX] = _corners[shape]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	sheet.tile.meshes[sheet.level] = mesh
	if sheet.tile.shown == sheet.level:
		sheet.tile.node.mesh = mesh


## Copy each edge of a mesh downward (north, south, west, east), so that cracks
## between differently fine neighbours never show: where one mesh stands higher
## than its neighbour one looks at its apron from outside
func _hang_aprons(sheet: Sheet) -> void:
	var vertices := sheet.vertices
	var normals := sheet.normals
	var shares := sheet.shares
	var traits := sheet.traits
	var count := sheet.columns + 1
	var down := Vector3(0.0, SKIRTS[sheet.level], 0.0)
	var to := count * (sheet.rows + 1)
	# First vertex, from one to the next, how many
	for edge: Vector3i in [
		Vector3i(0, 1, count), Vector3i(sheet.rows * count, 1, count),
		Vector3i(0, count, sheet.rows + 1), Vector3i(sheet.columns, count, sheet.rows + 1),
	]:
		for from in range(edge.x, edge.x + edge.y * edge.z, edge.y):
			vertices[to] = vertices[from] - down
			normals[to] = normals[from]
			shares[to] = shares[from]
			traits[to] = traits[from]
			to += 1


## The corners of the triangles of a mesh so many steps long and wide: split along
## the (x + 1, z) -> (x, z + 1) diagonal, matching HeightMapShape3D and
## TerrainGrid.height_at, then the aprons.
## Godot front faces wind clockwise, so seen from above (+Y) each triangle
## runs TL -> TR -> BL.
static func _make_corners(columns: int, rows: int) -> PackedInt32Array:
	var corners := PackedInt32Array()
	corners.resize((columns * rows + 2 * columns + 2 * rows) * 6)
	var count := columns + 1
	var at := 0
	for z in range(rows):
		for x in range(columns):
			var top_left := z * count + x
			corners[at] = top_left
			corners[at + 1] = top_left + 1
			corners[at + 2] = top_left + count
			corners[at + 3] = top_left + 1
			corners[at + 4] = top_left + count + 1
			corners[at + 5] = top_left + count
			at += 6
	var below := count * (rows + 1)
	# First vertex, from one to the next, steps. North and east run the other way
	# round, seen from outside
	var edges: Array[Vector3i] = [
		Vector3i(0, 1, columns), Vector3i(rows * count, 1, columns),
		Vector3i(0, count, rows), Vector3i(columns, count, rows),
	]
	for k in range(4):
		var edge := edges[k]
		var turned := k == 0 or k == 3
		for i in range(edge.z):
			var a := edge.x + i * edge.y
			var b := a + edge.y
			var c := below + i
			var d := c + 1
			corners[at] = a
			corners[at + 1] = c if turned else b
			corners[at + 2] = b if turned else c
			corners[at + 3] = b
			corners[at + 4] = c if turned else d
			corners[at + 5] = d if turned else c
			at += 6
		below += edge.z + 1
	return corners


## What a vertex with this surface (GameEnums.SurfaceType) carries: the shares of
## rock, ice, scree and earth, and its traits
func shares_of(surface: int) -> Color:
	return _type_shares[surface]


func traits_of(surface: int, is_below_snow_line: bool) -> Vector2:
	return _type_traits_below[surface] if is_below_snow_line else _type_traits[surface]


## The shares and traits of each surface type
func _build_type_tables() -> void:
	var count := GameEnums.SurfaceType.size()
	_type_shares.resize(count)
	_type_traits.resize(count)
	_type_traits_below.resize(count)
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
		# Below the snow line the rock is bare
		var is_rock := type >= GameEnums.SurfaceType.ROCK and type != GameEnums.SurfaceType.MIXED
		_type_traits_below[type] = Vector2(0.0 if is_rock else caught, ground_state)


# =============================================================================
# COLLIDERS
# =============================================================================

## What stands under a chunk, from the same heights as its finest mesh; in the
## place of the one that is there
func _lay_collider(square: Vector2i) -> void:
	var coords := square + terrain_service.first_chunk
	var old: Node = chunk_colliders.get(coords)
	if old != null:
		collider_parent.remove_child(old)
		old.queue_free()

	var res := _grid.chunk_resolution
	var cell := _grid.cell_size
	var area := Rect2i(square * res, Vector2i.ONE * res)
	# Divided by the cell size, because the shape is scaled uniformly by it (see
	# below)
	var heights := PackedFloat32Array()
	heights.resize((res + 1) * (res + 1))
	var at := 0
	for z in range(area.position.y, area.end.y + 1):
		for height: float in _along(_grid.heights, area, area.position.x, z, res + 1):
			heights[at] = height / cell
			at += 1
	var shape := HeightMapShape3D.new()
	shape.map_width = res + 1
	shape.map_depth = res + 1
	shape.map_data = heights

	# HeightMapShape3D is centred on its XZ extent with 1 unit between samples:
	# scale to the cell size and shift by half a chunk so sample (0, 0) lands on
	# the chunk's corner. The scale must be uniform: the physics engine does not
	# support non-uniformly scaled shapes, and a (cell, 1, cell) heightmap
	# flips its contact normals now and then, so a body moving fast over it
	# hits the underside of the ground and stops dead.
	var node := CollisionShape3D.new()
	node.shape = shape
	node.position = Vector3(res * cell * 0.5, 0.0, res * cell * 0.5)
	node.scale = Vector3.ONE * cell

	var body := StaticBody3D.new()
	body.name = "Collider_%d_%d" % [coords.x, coords.y]
	body.add_child(node)
	var corner := _grid.origin + Vector2(area.position) * cell
	body.position = Vector3(corner.x, 0.0, corner.y)
	body.collision_layer = 1  # Terrain layer
	body.collision_mask = 0   # Terrain doesn't need to detect anything
	collider_parent.add_child(body)
	chunk_colliders[coords] = body
