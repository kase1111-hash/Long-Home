class_name TerrainService
extends Node
## Central service for terrain queries and management
## Provides the main API for other systems to interact with terrain
##
## The ground of the whole mountain lies in packed arrays (TerrainGrid, and seen
## from afar TerrainOverview): heights, slopes and what lies there can be asked
## of any point at any time. What takes longer to find out - exact surfaces, the
## way to the next cliff, places to come to rest - is worked out chunk by chunk
## (TerrainChunk) when somebody asks or when the climber comes near
## (TerrainDetail), and is the same whenever that is.
##
## Owns the TerrainGenerator (meshes and colliders, collision_layer 1) and the
## TerrainScatter (trees and boulders) and tells them what to build when.

# =============================================================================
# SIGNALS
# =============================================================================

signal terrain_loaded(mountain_id: String)
## TEMPORARY: never sent; TerrainGenerator still listens for it
signal chunk_loaded(chunk_coords: Vector2i)
signal terrain_updated()
## The ground of a chunk now has all its detail (fine meshes, trees, stones), or
## has lost it again. The mountain itself is the same: terrain_updated is only
## for ground that has changed
signal chunk_ready(chunk_coords: Vector2i)
signal chunk_dropped(chunk_coords: Vector2i)

# =============================================================================
# CONFIGURATION
# =============================================================================

## Size of each chunk in world units
@export var chunk_size: float = 64.0

## Resolution of each chunk (cells per side)
@export var chunk_resolution: int = 32

## Chunks along x and along z for procedural mountains (chunk_size metres each).
## Zero: as many as the mountain asks for (MountainData.chunks)
@export var world_chunks: Vector2i = Vector2i.ZERO

## Radius of the base camp goal area (metres)
@export var goal_radius: float = 15.0

# =============================================================================
# STATE
# =============================================================================

## Currently loaded mountain ID
var current_mountain: String = ""

## What is known about each square of the mountain (chunk_coords -> TerrainChunk).
## For the terrain service and its parts only: everybody else asks the functions
## below, the grid or the overview
var chunks: Dictionary = {}

## The whole mountain as plain arrays, and seen from afar (8 m nodes)
var grid: TerrainGrid = null
var overview: TerrainOverview = null

## Chunks along x and along z, and the one in the north-western corner
var chunk_count: Vector2i = Vector2i.ZERO
var first_chunk: Vector2i = Vector2i.ZERO

## Terrain bounds
var terrain_bounds_min: Vector3 = Vector3.ZERO
var terrain_bounds_max: Vector3 = Vector3.ZERO

## Safe spawn point on the summit plateau (y = ground height)
var start_position: Vector3 = Vector3.ZERO

## Base camp centre on the low side (y = ground height)
var goal_position: Vector3 = Vector3.ZERO

## True from start_loading() until the mountain stands. The one from before can
## be asked about until the ground of the new one is ready.
var is_loading: bool = false

## Goes up with every mountain that is loaded; lets the generator skip duplicate
## rebuilds, and others know what they have worked out about this one
var load_serial: int = 0

## Goes up whenever the mountain stands as it was made: with every one that is
## loaded, and when what has changed on it is taken back. For whoever works
## something out about it once and keeps that (the guidebook, the printed map):
## it may have been worked out on ground that had changed by then
var fresh_serial: int = 0

## Corridor polyline from summit to base camp (world positions, procedural terrain only)
var corridor: PackedVector3Array = PackedVector3Array()

## Analysis tools
var slope_analyzer: SlopeAnalyzer
var surface_classifier: SurfaceClassifier

## DEM data loader
var dem_loader: DEMLoader

## Mesh + collision builder (child node)
var generator: TerrainGenerator

## Trees and boulders (child node, rebuilt after every load)
var scatter: TerrainScatter

## The glacier and its crevasses (procedural terrain only; null when none)
var glacier: GlacierField = null

## Ribs, crags, gullies and knolls on the mountain (procedural terrain only;
## ProceduralMountainGenerator.Landform)
var landforms: Array = []

## The heights were changed after loading (a crevasse opened, an avalanche
## ran): the next run reloads the mountain fresh
var modified: bool = false

## Everything that has changed the ground since the mountain was loaded:
## metres added at each vertex (vertex key -> metres), and how high it was
## before. What the edits left there (debris, the bed a slab slid off, edges cut
## out of snow) is in the grid. A run set aside saves all of it (get_changes) and
## puts it back on the fresh mountain (restore_changes), so avalanche debris and
## opened crevasses are still there; a new day takes it back (undo_changes).
var _changed_heights: Dictionary = {}
var _heights_before: Dictionary = {}

## Of a deferred edit (apply_height_deltas), what is still to come: the changed
## vertices whose slopes and surfaces are out of date, a square of ground in
## each, and the chunk meshes that are. One a frame is done, nearest the climber
## first, the ground before the meshes
var _pending_edits: Array[Dictionary] = []
var _pending_meshes: Dictionary = {}
const MESH_REBUILDS_PER_FRAME := 1
## What is this close to the climber does not wait (metres)
const UNDERFOOT := 6.0
## Vertices along the side of the squares in which a deferred edit is done
const EDIT_PART := 16

## The number of the shape the generator gives the mountains. It goes up
## whenever the same mountain comes out with its ground in another place, so
## that a run set aside on the old shape is not put back on the new one as it
## stood: its changes of height belong to ground that is not there any more
## (restore_changes), and the climber has to be stood on what is
## (is_same_ground). 1: the bare face. 2: ribs, crags, gullies and knolls.
## 3: outcrops and drifts beside the route as well. 4: the long mountains.
const GROUND_SHAPE := 4
## A climber whose feet are this close to the ground stands on it: on a slope
## the round foot of the body rests a little above the surface (metres)
const FEET_ON_GROUND := 0.6

## Where the ground changed last, seen from above, and which of its vertices
## were moved (vertex_key), for whoever hears terrain_updated and has only
## something to do with one part of the mountain
var changed_area: Rect2 = NOWHERE
var changed_vertices: Array[Vector2i] = []
const NOWHERE := Rect2(1.0e6, 1.0e6, 0.0, 0.0)

## A saved change of height larger than this is not believed (metres)
const MAX_RESTORED_DELTA := 200.0

## Current mountain manifest (loaded from DEM files)
var current_manifest: Dictionary = {}

## Result of the last procedural generation (null for DEM terrain)
var procedural_result: ProceduralMountainGenerator.Result = null

## World xz of chunk (0, 0)'s origin (DEM terrain may be offset)
var _chunk_origin: Vector2 = Vector2.ZERO

## The loading that is going on: what is still to be done, first things first,
## each called with a time (Time.get_ticks_usec) until which it may go on and
## saying whether it is done; how much of the whole each is, about; and what is
## behind them
var _loading_id: String = ""
var _loader: TerrainLoader = null
var _load_steps: Array[Callable] = []
var _load_shares: Array[float] = []
var _load_done: float = 0.0
var _load_usec: int = 0
## The mountain that can be asked about has not all its meshes and trees yet (its
## loading, or taking back what has changed on it, has begun and not ended)
var _half_built: bool = false
## What is going on is not a loading: the changes are being taken back
var _is_undoing: bool = false
## The first detail reaches this far round the start (metres)
const START_RADIUS := 96.0

## Which detail is made when
var _detail: TerrainDetail = null

## Cells made lately (vertex -> TerrainCell): the same few are asked for again
## and again
var _cells: Dictionary = {}
const CELLS_KEPT := 2048

# =============================================================================
# LIFECYCLE
# =============================================================================

## Exported chunk layout, remembered so DEM overrides can be undone
var _default_chunk_size: float = 0.0
var _default_chunk_resolution: int = 0


func _ready() -> void:
	_default_chunk_size = chunk_size
	_default_chunk_resolution = chunk_resolution
	slope_analyzer = SlopeAnalyzer.new()
	slope_analyzer.cell_size = chunk_size / chunk_resolution

	surface_classifier = SurfaceClassifier.new()

	dem_loader = DEMLoader.new()

	_detail = TerrainDetail.new()
	_detail.service = self

	# Mesh/collision builder must exist before anyone can load terrain
	generator = TerrainGenerator.new()
	generator.name = "TerrainGenerator"
	add_child(generator)

	# Trees and boulders, rebuilt after every load
	scatter = TerrainScatter.new()
	add_child(scatter)

	# Register with service locator
	ServiceLocator.register_service("TerrainService", self)

	print("[TerrainService] Initialized")


# =============================================================================
# TERRAIN LOADING
# =============================================================================

## Is there a mountain to ask about?
func is_loaded() -> bool:
	return grid != null and not grid.is_empty() and not is_loading


## Load terrain for a mountain, in one piece
func load_terrain(mountain_id: String) -> bool:
	start_loading(mountain_id)
	while not step_loading(INF):
		pass
	return true


## Begin to load a mountain without holding up the page: step_loading() until it
## says done, a slice at a time. load_terrain() does the same in one piece. The
## same mountain asked for again while it is being loaded goes on where it is;
## another one takes its place.
func start_loading(mountain_id: String) -> void:
	if is_loading and _loading_id == mountain_id:
		return
	print("[TerrainService] Loading terrain: %s" % mountain_id)
	_begin([_load_ground, _take_over, _build_ground, _build_scatter, _build_start], [0.55, 0.05, 0.2, 0.15, 0.05], mountain_id)
	if not generator.has_method("start_mountain") or not scatter.has_method("start_mountain"):
		# A builder that makes the whole mountain at once has to know all of it
		_load_steps.insert(1, _know_everything)
		_load_shares.insert(1, 0.1)


func _begin(steps: Array[Callable], shares: Array[float], mountain_id: String) -> void:
	is_loading = true
	_loading_id = mountain_id
	_load_steps = steps
	_load_shares = shares
	_load_done = 0.0
	_load_usec = 0
	_loader = null
	_is_undoing = false


## Go on loading for about budget_ms. True when the mountain stands
## (terrain_loaded has been emitted).
func step_loading(budget_ms: float = 30.0) -> bool:
	if not is_loading:
		return true
	var started := Time.get_ticks_usec()
	var until := TerrainDetail.NEVER if is_inf(budget_ms) else started + int(budget_ms * 1000.0)
	while not _load_steps.is_empty():
		if not _load_steps[0].call(until):
			break
		_load_steps.pop_front()
		_load_done += _load_shares.pop_front()
		if Time.get_ticks_usec() >= until:
			break
	_load_usec += Time.get_ticks_usec() - started
	if not _load_steps.is_empty():
		return false
	is_loading = false
	_loading_id = ""
	_half_built = false
	if _is_undoing:
		_finish_undoing()
	else:
		_finish_loading()
	return true


## Give up a loading and keep the mountain from before. False when it is too late
## for that: the new one has taken its place already, and has to be finished.
func cancel_loading() -> bool:
	if not is_loading:
		return true
	if _half_built:
		return false
	is_loading = false
	_loading_id = ""
	_loader = null
	_load_steps.clear()
	_load_shares.clear()
	return true


## How far the loading has come (0-1)
func get_load_progress() -> float:
	if not is_loading:
		return 1.0
	var part := _loader.get_progress() if _loader != null else 0.0
	return minf(_load_done + _load_shares[0] * part, 1.0)


# --- The steps of a loading, in this order -----------------------------------

func _load_ground(until: int) -> bool:
	if _loader == null:
		_loader = TerrainLoader.new()
		_loader.begin(
			_loading_id, world_chunks,
			_default_chunk_size if _default_chunk_size > 0.0 else chunk_size,
			_default_chunk_resolution if _default_chunk_resolution > 0 else chunk_resolution,
			dem_loader, surface_classifier)
	return _loader.step(until)


## Work out every chunk (see start_loading)
func _know_everything(until: int) -> bool:
	for coords: Vector2i in _loader.chunks:
		if not TerrainChunk.work_on(_loader.chunks, coords, TerrainChunk.Stage.ALL, _loader.classifier, until):
			return false
	return true


## The ground of the new mountain takes the place of the one from before
func _take_over(_until: int) -> bool:
	_half_built = true
	current_mountain = _loading_id
	grid = _loader.grid
	overview = _loader.overview
	surface_classifier = _loader.classifier
	chunks = _loader.chunks
	for chunk: TerrainChunk in chunks.values():
		chunk.service = self
	chunk_size = grid.cell_size * float(grid.chunk_resolution)
	chunk_resolution = grid.chunk_resolution
	chunk_count = grid.squares
	first_chunk = _loader.first_chunk
	_chunk_origin = _loader.chunk_origin
	slope_analyzer.cell_size = grid.cell_size
	terrain_bounds_min = Vector3(grid.origin.x, grid.lowest, grid.origin.y)
	terrain_bounds_max = Vector3(grid.origin.x + grid.extent().x, grid.highest, grid.origin.y + grid.extent().y)

	start_position = _loader.start_position
	goal_position = _loader.goal_position
	goal_radius = _loader.goal_radius
	corridor = _loader.corridor
	current_manifest = _loader.manifest
	procedural_result = _loader.result
	glacier = procedural_result.glacier if procedural_result != null else null
	landforms = procedural_result.landforms if procedural_result != null else []
	_loader = null

	modified = false
	changed_area = NOWHERE
	changed_vertices = []
	_changed_heights = {}
	_heights_before = {}
	_pending_edits.clear()
	_pending_meshes.clear()
	_forget_cells()
	_detail.forget()
	load_serial += 1
	fresh_serial += 1

	# (Before a frame goes by: what they have built stands on the old mountain)
	for builder: Object in [generator, scatter]:
		if builder.has_method("start_mountain"):
			builder.call("start_mountain")
	return true


## Meshes and colliders (the generator skips the duplicate rebuild on
## terrain_loaded)
func _build_ground(until: int) -> bool:
	if not generator.has_method("mountain_step"):
		generator.rebuild_all()
		return true
	return _build(generator, until)


## Trees and boulders, before anyone hears terrain_loaded (maps, anchors)
func _build_scatter(until: int) -> bool:
	if not scatter.has_method("mountain_step"):
		scatter.rebuild(self)
		return true
	return _build(scatter, until)


static func _build(builder: Object, until: int) -> bool:
	while not builder.call("mountain_step", maxi(until - Time.get_ticks_usec(), 1000)):
		if Time.get_ticks_usec() >= until:
			return false
	return true


func _build_start(until: int) -> bool:
	return _detail.make_area(start_position, START_RADIUS, until)


func _finish_loading() -> void:
	_detail.wait_at(start_position)
	print("[TerrainService] Terrain ready in %d ms" % (_load_usec / 1000))
	_print_terrain_stats()

	var emit_started := Time.get_ticks_msec()
	terrain_loaded.emit(current_mountain)
	terrain_updated.emit()
	var listeners_ms := Time.get_ticks_msec() - emit_started
	if listeners_ms > 50:
		print("[TerrainService] terrain_loaded listeners took %d ms" % listeners_ms)


## Get list of available mountains
func get_available_mountains() -> Array[String]:
	return dem_loader.get_available_mountains()


## Summarise the loaded world: elevation range, zone mix, corridor
func _print_terrain_stats() -> void:
	var counts := PackedInt32Array()
	counts.resize(GameEnums.TerrainZone.size())
	for slope in overview.slopes:
		counts[GameEnums.get_terrain_zone(slope)] += 1
	var pct := func(zone: int) -> float: return 100.0 * float(counts[zone]) / float(maxi(overview.size(), 1))
	print("[TerrainService] World %.0fx%.0f m, elevation %.0f-%.0f m, %d chunks, %d vertices" % [
		grid.extent().x, grid.extent().y, grid.lowest, grid.highest, chunks.size(), grid.width * grid.depth
	])
	print("[TerrainService] Zones: walkable %.1f%% | steep %.1f%% | slideable %.1f%% | downclimb %.1f%% | rappel %.1f%% | cliff %.1f%%" % [
		pct.call(GameEnums.TerrainZone.WALKABLE),
		pct.call(GameEnums.TerrainZone.STEEP),
		pct.call(GameEnums.TerrainZone.SLIDEABLE),
		pct.call(GameEnums.TerrainZone.DOWNCLIMB),
		pct.call(GameEnums.TerrainZone.RAPPEL_REQUIRED),
		pct.call(GameEnums.TerrainZone.CLIFF)
	])
	print("[TerrainService] Start %s -> goal %s, drop %.1f m, goal radius %.0f m" % [
		start_position, goal_position, start_position.y - goal_position.y, goal_radius
	])

	if procedural_result != null:
		var corridor_stats := get_corridor_stats()
		print("[TerrainService] Seed %d, %d cliff bands; corridor %.0f m long, max slope %.1f deg, mean %.1f deg, %d/%d samples over 34 deg (requested drop %.0f m)" % [
			procedural_result.seed, procedural_result.cliff_band_count, procedural_result.corridor_length,
			corridor_stats.max_slope, corridor_stats.mean_slope,
			corridor_stats.over_limit, corridor_stats.samples,
			procedural_result.requested_drop
		])


## Slope statistics along the corridor polyline (procedural terrain)
func get_corridor_stats() -> Dictionary:
	var stats := {"max_slope": 0.0, "mean_slope": 0.0, "over_limit": 0, "samples": 0}
	var sum := 0.0
	for point in corridor:
		if not has_terrain_at(point):
			continue
		var slope := get_slope_at(point)
		stats.samples += 1
		sum += slope
		stats.max_slope = maxf(stats.max_slope, slope)
		if slope > 34.0:
			stats.over_limit += 1
	if stats.samples > 0:
		stats.mean_slope = sum / float(stats.samples)
	return stats


# =============================================================================
# DETAIL WHERE IT IS WANTED
# =============================================================================

## Where the climber (or whoever is being watched) is, and how fast they go: the
## detail follows, nearest first and more of it ahead. Without a call it follows
## the climber.
func set_focus(position: Vector3, velocity: Vector3 = Vector3.ZERO) -> void:
	if is_loaded():
		_detail.set_focus(position, velocity)


## Have all detail within radius of a point now, before going on (a climber
## put down somewhere, a run picked up again, a jump in a replay)
func ensure_area(position: Vector3, radius: float = 40.0) -> void:
	if is_loaded():
		_detail.ensure_area(position, radius)


## Have the slopes, surfaces and cliff distances of a chunk exact now
func ensure_analysed(coords: Vector2i) -> void:
	TerrainChunk.work_on(chunks, coords, TerrainChunk.Stage.ALL, surface_classifier, TerrainDetail.NEVER)


## Are they? (Otherwise grid.surfaces holds a first reading there)
func is_analysed(coords: Vector2i) -> bool:
	return chunks.has(coords) and (chunks[coords] as TerrainChunk).stage == TerrainChunk.Stage.ALL


## The chunks in which something changes when these vertices (vertex_key) get
## other heights
func chunks_round(keys: Array) -> Array[Vector2i]:
	var vertices: Array[Vector2i] = []
	vertices.assign(keys)
	var found: Array[Vector2i] = []
	found.assign(_chunks_round(vertices).keys())
	return found


## Read the ground of chunks that will be edited, until this time
## (Time.get_ticks_usec). True when it is all known: apply_height_deltas would
## otherwise read it in one piece, a few milliseconds for each chunk.
func read_ahead(coords: Array[Vector2i], until_usec: int) -> bool:
	for each in coords:
		if not TerrainChunk.work_on(chunks, each, TerrainChunk.Stage.SURFACES, surface_classifier, until_usec):
			return false
	return true


## Has the ground there its fine meshes, trees and stones?
func has_detail(coords: Vector2i) -> bool:
	return _detail.has_detail(coords)


func _process(_delta: float) -> void:
	if grid == null or is_loading:
		return
	if not _finish_an_edit():
		_detail.work()


# =============================================================================
# WHEN THE GROUND CHANGES
# =============================================================================

## Where a snow bridge gives way: carve the fallen section of the crevasse
## down to the debris it leaves (floor_depth below the surface), then redo
## the analysis, surfaces, meshes and colliders of the chunks it touched
func carve_crevasse_section(crevasse: GlacierField.Crevasse, center: Vector2, floor_depth: float) -> void:
	var previous := crevasse.collapsed.duplicate()
	crevasse.collapsed.append(center)
	var half_length := GlacierField.SECTION_HALF_LENGTH
	var half_width := maxf(crevasse.width * 0.5, 1.1)
	var along_dir := crevasse.direction_at(center)
	var radius := half_length + half_width + 4.0
	var cut_at := func(p: Vector2) -> float:
		# Already open from an earlier fall
		for c in previous:
			if c.distance_to(p) < half_length:
				return 0.0
		var across := crevasse.distance_to(p)
		var along := absf((p - center).dot(along_dir))
		var cut := floor_depth * (1.0 - smoothstep(half_width - 0.3, half_width + 1.0, across))
		cut *= 1.0 - smoothstep(half_length - 0.5, half_length + 1.5, along)
		return -cut
	edit_heights(center, radius, cut_at, "Crevasse %d opened" % crevasse.id)


## Change the terrain inside a circle. delta_at(p: Vector2) -> float gives
## the metres added at each vertex (negative cuts). Returns the vertices changed.
func edit_heights(center: Vector2, radius: float, delta_at: Callable, label: String = "Terrain edit", defer_meshes: bool = false) -> int:
	var deltas := {}
	var lo := vertex_key(center - Vector2.ONE * radius)
	var hi := vertex_key(center + Vector2.ONE * radius)
	for kz in range(lo.y, hi.y + 1):
		for kx in range(lo.x, hi.x + 1):
			var key := Vector2i(kx, kz)
			var p := vertex_position(key)
			if p.distance_to(center) > radius:
				continue
			var delta: float = delta_at.call(p)
			if absf(delta) >= 0.01:
				deltas[key] = delta
	return apply_height_deltas(deltas, {}, {}, label, defer_meshes)


## What has changed on the mountain since it was loaded, as plain data for a
## suspended run's save file: the heights that edits changed and what they left
## there, and which crevasse bridges have fallen or been probed
func get_changes() -> Dictionary:
	var crevasses := {}
	if glacier != null:
		for crevasse in glacier.crevasses:
			if not crevasse.collapsed.is_empty() or crevasse.probed:
				crevasses[crevasse.id] = {"collapsed": crevasse.collapsed, "probed": crevasse.probed}
	# What a deferred edit has still to work out about the snow it cut into
	for edit in _pending_edits:
		_mark_cut_snow(_runs_round(edit["vertices"]), edit["seen"])
	var debris := {}
	var beds: Array[Vector2i] = []
	var cut: Array[Vector2i] = []
	if grid != null:
		for vertex: int in grid.debris:
			debris[_key_of(vertex)] = grid.debris[vertex]
		for vertex: int in grid.beds:
			beds.append(_key_of(vertex))
		for vertex: int in grid.cut_snow:
			cut.append(_key_of(vertex))
	return {
		"mountain": current_mountain,
		"shape": GROUND_SHAPE,
		"heights": _changed_heights.duplicate(),
		"debris": debris,
		"beds": beds,
		"cut": cut,
		"crevasses": crevasses,
	}


## Metres each vertex has been moved so far (vertex key -> metres), to look at only
func get_changed_heights() -> Dictionary:
	return _changed_heights


## Was get_changes() data taken on the ground that is loaded now? (Data from
## before the ground had a number is of the first shape.) DEM terrain is what
## its files say, whatever the generator does.
func is_same_ground(data: Dictionary) -> bool:
	if str(data.get("mountain", "")) != current_mountain:
		return false
	return procedural_result == null or int(data.get("shape", 1)) == GROUND_SHAPE


## Put get_changes() data back on a freshly loaded mountain. Returns the
## vertices changed (0 when there was nothing to put back, or the data is for
## another mountain, or for ground of another shape).
func restore_changes(data: Dictionary) -> int:
	if not is_same_ground(data):
		if str(data.get("mountain", "")) == current_mountain:
			print("[TerrainService] The changes saved were made on ground of another shape: left out")
		return 0
	# Bridges first: the surface of a crevasse depends on whether it is open
	var crevasses: Variant = data.get("crevasses")
	if glacier != null and crevasses is Dictionary:
		for crevasse in glacier.crevasses:
			var saved: Variant = (crevasses as Dictionary).get(crevasse.id)
			if not (saved is Dictionary):
				continue
			if saved.get("collapsed") is PackedVector2Array:
				crevasse.collapsed = saved["collapsed"]
			crevasse.probed = bool(saved.get("probed", false))

	var deltas := {}
	var heights: Variant = data.get("heights")
	if heights is Dictionary:
		for key in heights:
			var delta: Variant = heights[key]
			if key is Vector2i and (delta is float or delta is int) and absf(float(delta)) < MAX_RESTORED_DELTA:
				deltas[key] = float(delta)
	var debris := {}
	if data.get("debris") is Dictionary:
		for key in data["debris"]:
			var depth: Variant = data["debris"][key]
			if key is Vector2i and (depth is float or depth is int):
				debris[key] = float(depth)
	var beds := {}
	if data.get("beds") is Array:
		for key in data["beds"]:
			beds[key] = true
	var cut: Variant = data.get("cut")
	var changed := _change_ground(deltas, debris, beds, cut if cut is Array else [], "Mountain as it was left", false)
	overview.measure_cliffs(TerrainDetail.NEVER)
	return changed


## Take back all that has changed since the mountain was loaded (debris, slabs,
## opened crevasses, probe holes): a new day on it. The ground is then what a
## fresh load gives, without the time that takes.
func undo_changes() -> void:
	if grid == null or is_loading:
		return
	start_undoing()
	while not step_loading(INF):
		pass


## The same a slice at a time, with step_loading() like a loading. Whoever wants
## the mountain while this goes on (start_loading) gets it when it is done.
func start_undoing() -> void:
	if grid == null or is_loading:
		return
	_detail.wait_at(start_position)
	if not modified:
		_close_crevasses()
		return
	_begin([_undo_ground, _undo_cliffs, _undo_meshes, _undo_scatter], [0.1, 0.1, 0.2, 0.6], current_mountain)
	_is_undoing = true


func _close_crevasses() -> void:
	if glacier != null:
		for crevasse in glacier.crevasses:
			crevasse.collapsed = PackedVector2Array()
			crevasse.probed = false


func _undo_ground(_until: int) -> bool:
	_half_built = true
	_close_crevasses()
	_pending_edits.clear()
	_pending_meshes.clear()
	var vertices: Array[Vector2i] = []
	for key: Vector2i in _heights_before:
		grid.heights[_vertex_of(key)] = _heights_before[key]
		vertices.append(key)
	grid.debris.clear()
	grid.beds.clear()
	grid.cut_snow.clear()
	_changed_heights.clear()
	_heights_before.clear()

	# The chunks that were touched, and those whose cliffs may have been there:
	# as if nobody had looked at them yet
	var touched := _chunks_round(vertices)
	for coords in _chunks_near(touched.keys()):
		(chunks[coords] as TerrainChunk).go_back_to(TerrainChunk.Stage.NOTHING if touched.has(coords) else TerrainChunk.Stage.SURFACES)
	for coords: Vector2i in touched:
		_look_over_again(touched[coords], coords)
	modified = false
	fresh_serial += 1
	_changed(vertices)
	for coords in _chunks_drawn_round(vertices):
		_pending_meshes[coords] = true

	# (A scatter that knows where each thing stood at first is quicker than one
	# that begins anew)
	if scatter.has_method("undo_changes"):
		scatter.call("undo_changes")
	elif scatter.has_method("start_mountain"):
		scatter.call("start_mountain")
	return true


func _undo_cliffs(until: int) -> bool:
	return overview.measure_cliffs(until)


func _undo_meshes(until: int) -> bool:
	for coords: Vector2i in _pending_meshes.keys():
		_pending_meshes.erase(coords)
		_rebuild_chunk(coords)
		if Time.get_ticks_usec() >= until:
			break
	return _pending_meshes.is_empty()


func _undo_scatter(until: int) -> bool:
	return scatter.has_method("undo_changes") or _build_scatter(until)


func _finish_undoing() -> void:
	_detail.lost_detail()
	print("[TerrainService] The mountain as it was: %d vertices put back in %d ms" % [changed_vertices.size(), _load_usec / 1000])
	terrain_updated.emit()


## The world vertex grid key nearest a point (see apply_height_deltas)
func vertex_key(p: Vector2) -> Vector2i:
	var cell_size := chunk_size / float(chunk_resolution)
	return Vector2i(roundi((p.x - _chunk_origin.x) / cell_size), roundi((p.y - _chunk_origin.y) / cell_size))


## World position (xz) of a vertex grid key
func vertex_position(key: Vector2i) -> Vector2:
	return _chunk_origin + Vector2(key) * (chunk_size / float(chunk_resolution))


## The vertex of the grid a key stands for (-1 where there is no ground), and the
## other way round
func _vertex_of(key: Vector2i) -> int:
	var place := key - first_chunk * chunk_resolution
	if place.x < 0 or place.y < 0 or not grid.has_square(place / chunk_resolution):
		return -1
	return place.y * grid.width + place.x


func _key_of(vertex: int) -> Vector2i:
	return first_chunk * chunk_resolution + Vector2i(vertex % grid.width, vertex / grid.width)


## Add height to individual vertices: deltas maps world vertex keys
## (vertex_key) to metres; debris (key -> metres of avalanche debris that came to
## lie there) and beds (key -> true: a slab slid off here) say what those
## vertices are made of now. Then redo the slopes, surfaces, cliff distances,
## meshes and colliders around them. defer_meshes: the heights change now, but
## of the rest only what is under the climber; the other squares of ground
## follow over the next frames.
func apply_height_deltas(deltas: Dictionary, debris: Dictionary = {}, beds: Dictionary = {}, label: String = "Terrain edit", defer_meshes: bool = false) -> int:
	return _change_ground(deltas, debris, beds, null, label, defer_meshes)


## cut: null for something that happens now: which vertices become the edge of cut
## snow is worked out from the snow lying there. For changes that are put back it
## is known (a list of keys), and what is debris now can have been a bed before.
func _change_ground(deltas: Dictionary, debris: Dictionary, beds: Dictionary, cut: Variant, label: String, defer_meshes: bool) -> int:
	if grid == null:
		return 0
	var started := Time.get_ticks_msec()
	# The vertices of each square
	var parts := {}
	var changed: Array[Vector2i] = []
	for key: Vector2i in deltas:
		if _vertex_of(key) < 0:
			continue
		var part := Vector2i(floori(float(key.x) / EDIT_PART), floori(float(key.y) / EDIT_PART))
		if not parts.has(part):
			parts[part] = [] as Array[Vector2i]
		parts[part].append(key)
		changed.append(key)
	if changed.is_empty():
		return 0
	# What an edit before this one has left to be worked out there comes first:
	# it was made in the ground as it is now
	for k in range(_pending_edits.size() - 1, -1, -1):
		if _is_beside(_pending_edits[k]["part"], parts):
			_work_out_pending(_pending_edits.pop_at(k))
	if cut == null:
		# What is cut into is snow or not: what lies there now has to be known (of
		# whole chunks, so that nobody reads them again before a deferred edit has
		# come to them)
		for coords in _chunks_round(changed):
			TerrainChunk.work_on(chunks, coords, TerrainChunk.Stage.SURFACES, surface_classifier, TerrainDetail.NEVER)
	else:
		for key: Variant in cut:
			var vertex := _vertex_of(key) if key is Vector2i else -1
			if vertex >= 0:
				grid.cut_snow[vertex] = true

	for key in changed:
		var vertex := _vertex_of(key)
		if not _heights_before.has(key):
			_heights_before[key] = grid.heights[vertex]
		# (From the first height on each time: a mountain that is put back does not
		# lie a hair above or below the one that was left)
		var moved := float(_changed_heights.get(key, 0.0)) + float(deltas[key])
		_changed_heights[key] = moved
		grid.heights[vertex] = _heights_before[key] + moved
		if debris.has(key):
			grid.debris[vertex] = float(grid.debris.get(vertex, 0.0)) + float(debris[key])
		if beds.has(key) and (cut != null or not debris.has(key)):
			grid.beds[vertex] = true
	modified = true
	_forget_cells()

	var heights_ms := Time.get_ticks_msec() - started
	var side := EDIT_PART * grid.cell_size
	var seen := {}
	if not defer_meshes:
		_work_out(changed, false, null if cut != null else seen)
		parts.clear()
	for part: Vector2i in parts:
		var ground := Rect2(vertex_position(part * EDIT_PART), Vector2(side, side))
		if _is_underfoot(ground):
			_work_out(parts[part], true, seen)
		else:
			_pending_edits.append({"part": part, "middle": ground.get_center(), "vertices": parts[part], "seen": seen})
	_detail.look_again()
	print("[TerrainService] %s: %d vertices in %d ms (heights %d), %d squares of ground and %d chunk meshes queued" % [
		label, changed.size(), Time.get_ticks_msec() - started, heights_ms, _pending_edits.size(), _pending_meshes.size()
	])
	return changed.size()


func _is_beside(part: Vector2i, parts: Dictionary) -> bool:
	for z in range(-1, 2):
		for x in range(-1, 2):
			if parts.has(part + Vector2i(x, z)):
				return true
	return false


func _work_out_pending(edit: Dictionary) -> void:
	_work_out(edit["vertices"], true, edit["seen"])


## Does the climber stand on this ground or right beside it?
func _is_underfoot(ground: Rect2) -> bool:
	return ground.grow(UNDERFOOT).has_point(_climber_place())


func _is_chunk_underfoot(coords: Vector2i) -> bool:
	if not chunks.has(coords):
		return false
	var corner: Vector3 = chunks[coords].world_origin
	return _is_underfoot(Rect2(corner.x, corner.z, chunk_size, chunk_size))


## Where the climber is, seen from above (or far away when there is none)
func _climber_place() -> Vector2:
	var climber := ServiceLocator.get_service("PlayerController") as Node3D
	if climber == null or not climber.is_inside_tree():
		return Vector2(1.0e6, 1.0e6)
	return Vector2(climber.global_position.x, climber.global_position.z)


## Vertices have other heights than before: work out anew what follows from
## that, for them and what lies round them. defer_meshes: queue the meshes that
## are not underfoot. seen: see _mark_cut_snow (null: which snow was cut is known
## already)
func _work_out(vertices: Array[Vector2i], defer_meshes: bool, seen: Variant) -> void:
	var touched := _chunks_round(vertices)

	# Slopes, where they can have changed: the changed vertices and those next to
	# them. Cliffs that come, go or move count for all chunks they are near.
	var cliffs_moved: Array[Vector2i] = []
	for coords: Vector2i in touched:
		var chunk: TerrainChunk = chunks[coords]
		if chunk.read_shape_again(touched[coords]):
			cliffs_moved.append(coords)
		if chunk.stage < TerrainChunk.Stage.SURFACES:
			# (what has been begun begins again)
			chunk.go_back_to(chunk.stage)

	# Surfaces, in the same places
	var runs := _runs_round(vertices)
	if seen != null:
		_mark_cut_snow(runs, seen)
	for coords: Vector2i in touched:
		_look_over_again(touched[coords], coords)
	_read_surfaces_of(runs)

	# Cliff distances are left to those who ask, and to the detail: all of them at
	# once would hold up the picture
	for coords in _chunks_near(cliffs_moved):
		var chunk: TerrainChunk = chunks[coords]
		chunk.go_back_to(mini(chunk.stage, TerrainChunk.Stage.SURFACES))
	for coords: Vector2i in touched:
		var chunk: TerrainChunk = chunks[coords]
		if chunk.stage == TerrainChunk.Stage.ALL:
			chunk.measure_again(touched[coords])
		else:
			# (one that was being measured begins again)
			chunk.go_back_to(mini(chunk.stage, TerrainChunk.Stage.SURFACES))

	for coords in _chunks_drawn_round(vertices):
		if defer_meshes and not _is_chunk_underfoot(coords):
			_pending_meshes[coords] = true
		else:
			_rebuild_chunk(coords)
			_pending_meshes.erase(coords)
	_changed(vertices)
	_detail.look_again()
	terrain_updated.emit()


## Tell where the ground has changed, and forget what was said about it
func _changed(vertices: Array[Vector2i]) -> void:
	var around := Rect2i(vertices[0], Vector2i.ZERO)
	for key in vertices:
		around = around.expand(key)
	changed_vertices = vertices
	changed_area = Rect2(vertex_position(around.position), Vector2(around.size) * grid.cell_size)
	_forget_cells()


## The chunks in which something changes when these vertices (keys) move: their
## coordinates, and the part of each, in its own columns and rows. The vertices
## next to a moved one have other slopes.
func _chunks_round(vertices: Array[Vector2i]) -> Dictionary:
	var res := chunk_resolution
	var areas := {}
	for key in vertices:
		var home := Vector2i(floori(float(key.x) / float(res)), floori(float(key.y) / float(res)))
		var place := key - home * res
		var west := -1 if place.x == 0 else 0
		var east := 1 if place.x == res - 1 else 0
		var north := -1 if place.y == 0 else 0
		var south := 1 if place.y == res - 1 else 0
		for z in range(north, south + 1):
			for x in range(west, east + 1):
				var coords := home + Vector2i(x, z)
				var at := place - Vector2i(x, z) * res
				if areas.has(coords):
					areas[coords] = (areas[coords] as Rect2i).expand(at)
				elif chunks.has(coords):
					areas[coords] = Rect2i(at, Vector2i.ZERO)
	for coords: Vector2i in areas:
		var moved: Rect2i = areas[coords]
		areas[coords] = Rect2i(moved.position - Vector2i.ONE, moved.size + Vector2i(3, 3)).intersection(Rect2i(0, 0, res, res))
	return areas


## The chunks whose meshes show these vertices or lean with them: a mesh reaches
## one vertex into the chunks south and east of it, and one more all round it says
## how it slopes at its edges
func _chunks_drawn_round(vertices: Array[Vector2i]) -> Array[Vector2i]:
	var res := chunk_resolution
	var drawn := {}
	for key in vertices:
		var home := Vector2i(floori(float(key.x) / float(res)), floori(float(key.y) / float(res)))
		var place := key - home * res
		for z in range(-1 if place.y <= 1 else 0, 2 if place.y == res - 1 else 1):
			for x in range(-1 if place.x <= 1 else 0, 2 if place.x == res - 1 else 1):
				drawn[home + Vector2i(x, z)] = true
	var found: Array[Vector2i] = []
	for coords: Vector2i in drawn:
		if chunks.has(coords):
			found.append(coords)
	return found


## Chunks and those round them that a cliff in them counts for
func _chunks_near(middles: Array) -> Array[Vector2i]:
	var reach := ceili(TerrainChunk.CLIFF_REACH / chunk_size)
	var near := {}
	for middle: Vector2i in middles:
		for z in range(-reach, reach + 1):
			for x in range(-reach, reach + 1):
				if chunks.has(middle + Vector2i(x, z)):
					near[middle + Vector2i(x, z)] = true
	var found: Array[Vector2i] = []
	found.assign(near.keys())
	return found


## The mountain seen from afar, in part of a chunk; and if nobody has looked at
## the chunk closely, the first reading of its surfaces
func _look_over_again(area: Rect2i, coords: Vector2i) -> void:
	var chunk: TerrainChunk = chunks[coords]
	var first := (chunk.corner + area.position) / TerrainOverview.STEP
	var last := (chunk.corner + area.end - Vector2i.ONE) / TerrainOverview.STEP
	var nodes := Rect2i(first, last - first + Vector2i.ONE)
	overview.refresh(nodes, glacier, true)
	if chunk.stage < TerrainChunk.Stage.SURFACES:
		overview.spread_surfaces(nodes)


## The vertices (keys) and those next to them, each once, as runs in a row and in
## one chunk: the first vertex (of the grid) and how many there are
func _runs_round(vertices: Array[Vector2i]) -> Array[Vector2i]:
	var place := first_chunk * chunk_resolution
	var around := Rect2i(vertices[0], Vector2i.ZERO)
	for key in vertices:
		around = around.expand(key)
	# (One more on every side: no run goes on in the next row)
	var first := around.position - Vector2i.ONE * 2
	var size := around.size + Vector2i.ONE * 5
	var flags := PackedByteArray()
	flags.resize(size.x * size.y)
	for key in vertices:
		var middle := (key.y - first.y) * size.x + key.x - first.x
		for row in range(middle - size.x, middle + size.x + 1, size.x):
			flags[row - 1] = 1
			flags[row] = 1
			flags[row + 1] = 1
	var runs: Array[Vector2i] = []
	var from := flags.find(1)
	while from >= 0:
		var to := flags.find(0, from)
		while from < to:
			var at := first - place + Vector2i(from % size.x, from / size.x)
			var end := mini(to, from + chunk_resolution - posmod(at.x, chunk_resolution))
			var vertex := _vertex_of(at + place)
			if vertex >= 0:
				runs.append(Vector2i(vertex, end - from))
			from = end
		from = flags.find(1, to)
	return runs


## What was snow when the ground was cut there is snow still, however steep the
## edge that is left (TerrainGrid.cut_snow). (Debris on rock that was blown clear
## is no snow of its own to cut.)
## seen: the vertices of this edit that were looked at already, square by square.
## Those next to a square have their new surface by the time it is its turn, and
## what counts is the one from before.
func _mark_cut_snow(runs: Array[Vector2i], seen: Dictionary) -> void:
	for run in runs:
		for vertex in range(run.x, run.x + run.y):
			if seen.has(vertex):
				continue
			seen[vertex] = true
			if grid.surfaces[vertex] > SurfaceClassifier.SNOW_LAST:
				continue
			if not grid.debris.has(vertex) or not surface_classifier.is_blown_clear(vertex, grid.gradient(vertex)):
				grid.cut_snow[vertex] = true


func _read_surfaces_of(runs: Array[Vector2i]) -> void:
	for run in runs:
		var chunk: TerrainChunk = chunks[first_chunk + grid.square_of(run.x)]
		if chunk.stage >= TerrainChunk.Stage.SURFACES:
			var place := chunk.place_of(run.x)
			var from := place % chunk.resolution
			chunk.read_surfaces_of(surface_classifier, place / chunk.resolution, from, from + run.y)
		else:
			for vertex in range(run.x, run.x + run.y):
				grid.surfaces[vertex] = surface_classifier.surface_at(vertex)


## Have the meshes and the collider of a chunk made again
func _rebuild_chunk(coords: Vector2i) -> void:
	if generator.has_detail(coords):
		# At its edges a fine mesh shows the ground of its neighbours too
		for z in range(coords.y - 1, coords.y + 2):
			for x in range(coords.x - 1, coords.x + 2):
				TerrainChunk.work_on(chunks, Vector2i(x, z), TerrainChunk.Stage.SURFACES, surface_classifier, TerrainDetail.NEVER)
	generator.rebuild_chunk(coords)


## Do one piece of what a deferred edit has left. True when there was something
## to do.
func _finish_an_edit() -> bool:
	# Ground the climber has come to in the meantime: on the old collider they
	# would be under the ground as soon as the new one is there
	for coords: Vector2i in _pending_meshes:
		if _is_chunk_underfoot(coords):
			_pending_meshes.erase(coords)
			_rebuild_chunk(coords)
			return true
	if not _pending_edits.is_empty():
		var climber := _climber_place()
		var nearest := 0
		for k in range(1, _pending_edits.size()):
			if climber.distance_to(_pending_edits[k]["middle"]) < climber.distance_to(_pending_edits[nearest]["middle"]):
				nearest = k
		_work_out_pending(_pending_edits.pop_at(nearest))
		return true
	if _pending_meshes.is_empty():
		return false
	var focus := _climber_place()
	var queue: Array = _pending_meshes.keys()
	queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _middle_of(a).distance_squared_to(focus) < _middle_of(b).distance_squared_to(focus))
	for k in range(mini(MESH_REBUILDS_PER_FRAME, queue.size())):
		_pending_meshes.erase(queue[k])
		_rebuild_chunk(queue[k])
	return true


func _middle_of(coords: Vector2i) -> Vector2:
	return _chunk_origin + (Vector2(coords) + Vector2(0.5, 0.5)) * chunk_size


## Do all that is left of a deferred edit now (tests, screenshots)
func flush_pending_meshes() -> void:
	while not _pending_edits.is_empty():
		_work_out_pending(_pending_edits.pop_back())
	for coords: Vector2i in _pending_meshes:
		_rebuild_chunk(coords)
	_pending_meshes.clear()
	if overview != null:
		overview.measure_cliffs(TerrainDetail.NEVER)


func has_pending_meshes() -> bool:
	return not _pending_meshes.is_empty() or not _pending_edits.is_empty()


# =============================================================================
# GRID ACCESS (seam-aware)
# =============================================================================

## The vertex at indices relative to a chunk, which may lie in the chunks round
## it (x == resolution is the next chunk's first column). At the edge of the
## mountain it is the last one there is; -1 for a chunk that is not there.
func _vertex_in(coords: Vector2i, x: int, z: int) -> int:
	var place := (coords - first_chunk) * chunk_resolution + Vector2i(x, z)
	if grid == null or not grid.has_square(coords - first_chunk):
		return -1
	place = place.clamp(Vector2i.ZERO, Vector2i(grid.width - 1, grid.depth - 1))
	if not grid.has_square(place / chunk_resolution):
		place = (coords - first_chunk) * chunk_resolution + Vector2i(x, z).clamp(Vector2i.ZERO, Vector2i.ONE * (chunk_resolution - 1))
	return place.y * grid.width + place.x


## Height at grid indices relative to a chunk; indices may spill into
## neighbouring chunks
func get_grid_height(coords: Vector2i, x: int, z: int) -> float:
	var vertex := _vertex_in(coords, x, z)
	return grid.heights[vertex] if vertex >= 0 else 0.0


## Cell at grid indices relative to a chunk, spilling into neighbours like get_grid_height
func get_grid_cell(coords: Vector2i, x: int, z: int) -> TerrainCell:
	var vertex := _vertex_in(coords, x, z)
	return _cell_of(vertex) if vertex >= 0 else null


## TEMPORARY, with the last part of TerrainChunk: all cells of a chunk, [x][z]. The
## last ones made are kept, for loops that ask the chunk again for every cell.
var _all_cells: Array[Array] = []
var _all_cells_of: TerrainChunk = null

func cells_of_chunk(chunk: TerrainChunk) -> Array[Array]:
	if _all_cells_of == chunk:
		return _all_cells
	ensure_analysed(chunk.chunk_coords)
	_all_cells_of = chunk
	_all_cells = []
	for x in range(chunk.resolution):
		var column: Array = []
		for z in range(chunk.resolution):
			column.append(_make_cell(chunk, chunk.first_vertex + z * grid.width + x))
		_all_cells.append(column)
	return _all_cells


# =============================================================================
# POSITION QUERIES
# =============================================================================

## Get all loaded chunks keyed by chunk coordinates (Vector2i -> TerrainChunk)
func get_all_chunks() -> Dictionary:
	return chunks


## The mountain seen from above (world xz)
func get_ground_rect() -> Rect2:
	return Rect2() if grid == null else Rect2(grid.origin, grid.extent())


## Chunk coordinates of a point (whether or not there is a mountain there)
func chunk_coords_at(world_pos: Vector3) -> Vector2i:
	return Vector2i(
		floori((world_pos.x - _chunk_origin.x) / chunk_size),
		floori((world_pos.z - _chunk_origin.y) / chunk_size)
	)


## Get the chunk containing a world position
func get_chunk_at(world_pos: Vector3) -> TerrainChunk:
	return chunks.get(chunk_coords_at(world_pos), null)


## The ground at a point, written into a sample the caller keeps: for loops that
## ask thousands of times, anywhere on the mountain. False off the mountain.
func read_ground(world_pos: Vector3, into: TerrainGrid.Sample) -> bool:
	var index := grid.index_at(world_pos) if grid != null else -1
	into.index = index
	if index < 0:
		return false
	into.height = grid.height_at(world_pos)
	into.gradient = grid.gradient(index)
	into.surface = _surface_of(index)
	into.on_glacier = glacier != null and surface_classifier.is_glacier(index)
	return true


## Everything about the ground at a world position (null off the mountain),
## exact anywhere: where nobody has been yet, the chunk is worked out first
func get_cell_at(world_pos: Vector3) -> TerrainCell:
	var vertex := grid.index_at(world_pos) if grid != null else -1
	return _cell_of(vertex) if vertex >= 0 else null


func _cell_of(vertex: int) -> TerrainCell:
	var known: TerrainCell = _cells.get(vertex)
	if known != null:
		return known
	var cell := _make_cell(_finished_chunk_of(vertex), vertex)
	if _cells.size() >= CELLS_KEPT:
		_cells.clear()
	_cells[vertex] = cell
	return cell


## The chunk a vertex lies in, with everything known about it
func _finished_chunk_of(vertex: int) -> TerrainChunk:
	var chunk: TerrainChunk = chunks[first_chunk + grid.square_of(vertex)]
	if chunk.stage < TerrainChunk.Stage.ALL:
		ensure_analysed(chunk.chunk_coords)
	return chunk


## (the chunk is finished)
func _make_cell(chunk: TerrainChunk, vertex: int) -> TerrainCell:
	var place := chunk.place_of(vertex)
	var cell := TerrainCell.new()
	cell.read(grid, vertex, chunk.gradients[place], chunk.curvatures[place])
	var cliff := chunk.nearest_cliffs[place]
	cell.is_glacier = glacier != null and surface_classifier.is_glacier(vertex)
	cell.set_hazards(
		chunk.cliff_distances[place],
		grid.position_of(cliff) if cliff >= 0 else cell.position,
		chunk.exit_quality(vertex))
	return cell


func _forget_cells() -> void:
	_cells.clear()
	_all_cells = []
	_all_cells_of = null


## Get height at world position (interpolated on the render/collision
## triangles; 0 off the mountain)
func get_height_at(world_pos: Vector3) -> float:
	return grid.height_at(world_pos) if grid != null else 0.0


## Whether a world position lies over the mountain
func has_terrain_at(world_pos: Vector3) -> bool:
	return grid != null and grid.contains(world_pos)


## Whether a world position lies inside the base camp goal area
func is_at_goal(world_pos: Vector3) -> bool:
	var flat := Vector2(world_pos.x, world_pos.z)
	return flat.distance_to(Vector2(goal_position.x, goal_position.z)) <= goal_radius


## Metres up per metre east and per metre south at a world position
func _gradient_at(world_pos: Vector3) -> Vector2:
	var vertex := grid.index_at(world_pos) if grid != null else -1
	return grid.gradient(vertex) if vertex >= 0 else Vector2.ZERO


## Get slope angle at world position (degrees)
func get_slope_at(world_pos: Vector3) -> float:
	return rad_to_deg(atan(_gradient_at(world_pos).length()))


## Get slope direction at world position (downhill)
func get_slope_direction_at(world_pos: Vector3) -> Vector3:
	var gradient := _gradient_at(world_pos)
	if gradient.length() <= 0.001:
		return Vector3.ZERO
	return -Vector3(gradient.x, 0.0, gradient.y).normalized()


## Get surface type at world position
func get_surface_at(world_pos: Vector3) -> GameEnums.SurfaceType:
	var vertex := grid.index_at(world_pos) if grid != null else -1
	if vertex < 0:
		return GameEnums.SurfaceType.ROCK_DRY
	return _surface_of(vertex) as GameEnums.SurfaceType


## The surface of a vertex, exact anywhere: where nobody has been yet the grid
## holds a first reading only
func _surface_of(vertex: int) -> int:
	var chunk: TerrainChunk = chunks[first_chunk + grid.square_of(vertex)]
	if chunk.stage >= TerrainChunk.Stage.SURFACES:
		return grid.surfaces[vertex]
	return surface_classifier.surface_at(vertex)


## Get terrain zone at world position
func get_terrain_zone_at(world_pos: Vector3) -> GameEnums.TerrainZone:
	return GameEnums.get_terrain_zone(get_slope_at(world_pos))


## Get surface normal at world position
func get_normal_at(world_pos: Vector3) -> Vector3:
	var gradient := _gradient_at(world_pos)
	return Vector3(-gradient.x, 1.0, -gradient.y).normalized()


## Get friction coefficient at world position
func get_friction_at(world_pos: Vector3) -> float:
	return GameEnums.get_surface_friction(get_surface_at(world_pos)) if has_terrain_at(world_pos) else 0.5


# =============================================================================
# HAZARD QUERIES
# =============================================================================

## Check if position is near a cliff
func is_near_cliff(world_pos: Vector3, threshold: float = 10.0) -> bool:
	return has_terrain_at(world_pos) and get_cliff_distance(world_pos) < threshold


## Get distance to nearest cliff in metres. Cliffs further away than 50 m count
## as none: then it can be 1000
func get_cliff_distance(world_pos: Vector3) -> float:
	var vertex := grid.index_at(world_pos) if grid != null else -1
	if vertex < 0:
		return TerrainChunk.NO_CLIFF_DISTANCE
	var chunk := _finished_chunk_of(vertex)
	return chunk.cliff_distances[chunk.place_of(vertex)]


## Get direction to nearest cliff
func get_cliff_direction(world_pos: Vector3) -> Vector3:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return Vector3.ZERO
	return cell.cliff_direction


## Check if rope is required at position
func requires_rope_at(world_pos: Vector3) -> bool:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return false
	return cell.requires_rope


## Check if position is slideable
func is_slideable_at(world_pos: Vector3) -> bool:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return false
	return cell.is_slideable


## Get slide risk at position (0-1)
func get_slide_risk_at(world_pos: Vector3) -> float:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return 0.0
	return cell.slide_risk


## Check if position is an exit zone
func is_exit_zone_at(world_pos: Vector3) -> bool:
	var vertex := grid.index_at(world_pos) if grid != null else -1
	return vertex >= 0 and _finished_chunk_of(vertex).exit_quality(vertex) >= 0.0


# =============================================================================
# AREA QUERIES
# =============================================================================

## Get all cells in a radius. Each of them is made for the answer: for a few
## metres, not for a whole slope.
func get_cells_in_radius(center: Vector3, radius: float) -> Array[TerrainCell]:
	var results: Array[TerrainCell] = []
	if grid == null:
		return results
	# Chunk by chunk from the west, and in each column by column
	var first := chunk_coords_at(center - Vector3(radius, 0.0, radius))
	var last := chunk_coords_at(center + Vector3(radius, 0.0, radius))
	var reach := radius / grid.cell_size
	for cx in range(first.x, last.x + 1):
		for cz in range(first.y, last.y + 1):
			var chunk: TerrainChunk = chunks.get(Vector2i(cx, cz))
			if chunk == null:
				continue
			# Only the columns the circle crosses, and of each only the part inside
			# it. (One more on every side: the exact distance is what counts, below)
			var middle := Vector2(center.x - chunk.world_origin.x, center.z - chunk.world_origin.z) / grid.cell_size
			for x in range(maxi(floori(middle.x - reach), 0), mini(ceili(middle.x + reach), chunk.resolution - 1) + 1):
				var aside := maxf(absf(float(x) - middle.x) - 1.0, 0.0)
				var half := sqrt(maxf(reach * reach - aside * aside, 0.0))
				for z in range(maxi(floori(middle.y - half), 0), mini(ceili(middle.y + half), chunk.resolution - 1) + 1):
					var vertex := chunk.first_vertex + z * grid.width + x
					if grid.position_of(vertex).distance_squared_to(center) <= radius * radius:
						results.append(_cell_of(vertex))
	return results


## Find nearest exit zone to position. A glissade asks this every physics tick,
## so it goes through the chunks' own lists of exit zones, the chunk under the
## position first, and leaves out every chunk and every row that is further off
## than the best one found.
func find_nearest_exit_zone(world_pos: Vector3, max_distance: float = 100.0) -> TerrainCell:
	if grid == null:
		return null
	var nearest := -1
	var nearest_squared := max_distance * max_distance
	var middle := chunk_coords_at(world_pos)
	for ring in range(0, ceili(max_distance / chunk_size) + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1, 1 if absi(dx) == ring else 2 * ring):
				var chunk: TerrainChunk = chunks.get(middle + Vector2i(dx, dz), null)
				if chunk == null:
					continue
				var away := chunk.distance_from_above(world_pos)
				if away * away >= nearest_squared:
					continue
				ensure_analysed(chunk.chunk_coords)
				var found := chunk.nearest_exit(world_pos, nearest_squared)
				if found.x >= 0.0:
					nearest = int(found.x)
					nearest_squared = found.y
	return _cell_of(nearest) if nearest >= 0 else null


## Places to come to rest within radius: x, y and z, and how good it is (0-1)
func exit_zones_in_radius(world_pos: Vector3, radius: float) -> Array[Vector4]:
	var zones: Array[Vector4] = []
	if grid == null:
		return zones
	var first := chunk_coords_at(world_pos - Vector3(radius, 0.0, radius))
	var last := chunk_coords_at(world_pos + Vector3(radius, 0.0, radius))
	for cz in range(first.y, last.y + 1):
		for cx in range(first.x, last.x + 1):
			var chunk: TerrainChunk = chunks.get(Vector2i(cx, cz))
			if chunk == null or chunk.distance_from_above(world_pos) > radius:
				continue
			ensure_analysed(chunk.chunk_coords)
			chunk.list_exits_near(world_pos, radius, zones)
	return zones


## Somewhere to stand at a point, on the ground: there if it is gentle enough
## or the ground is where the climber's feet are, otherwise the nearest gentle
## place within radius metres that is no crevasse, and that point itself when
## there is none. For a climber whose position was taken on ground of another
## shape (is_same_ground).
func find_footing(world_pos: Vector3, radius: float = 40.0) -> Vector3:
	var spot := world_pos
	spot.y = get_height_at(world_pos)
	if (
		not has_terrain_at(world_pos)
		or get_slope_at(world_pos) < GameEnums.SLOPE_THRESHOLDS.slide_min
		or absf(world_pos.y - spot.y) < FEET_ON_GROUND
	):
		return spot
	# Ring by ring outwards over the grid, until no nearer one can follow (a
	# vertex lies up to a step from the point it is looked up by)
	var step := grid.cell_size
	var nearest := INF
	for ring in range(1, int(radius / step) + 1):
		if float(ring - 1) * step > nearest:
			break
		for dz in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1, 1 if absi(dz) == ring else 2 * ring):
				var vertex := grid.index_at(world_pos + Vector3(float(dx), 0.0, float(dz)) * step)
				if vertex < 0 or rad_to_deg(atan(grid.gradient(vertex).length())) >= GameEnums.SLOPE_THRESHOLDS.slide_min:
					continue
				var at := grid.position_of(vertex)
				var away := Vector2(at.x - world_pos.x, at.z - world_pos.z).length()
				if away < nearest and away <= radius:
					if glacier != null and glacier.crevasse_at(Vector2(at.x, at.z), SurfaceClassifier.SLOT_MARGIN) != null:
						continue
					nearest = away
					spot = at
	return spot


## Find cells matching a condition
func find_cells(center: Vector3, radius: float, condition: Callable) -> Array[TerrainCell]:
	return get_cells_in_radius(center, radius).filter(condition)


# =============================================================================
# SLIDE PATH ANALYSIS
# =============================================================================

## Predict where a slide from this position would end up
func predict_slide_path(start_pos: Vector3, start_velocity: Vector3 = Vector3.ZERO) -> PackedVector3Array:
	return slope_analyzer.predict_slide_path(start_pos, start_velocity, self)


## Check if a slide from here would be fatal
func would_slide_be_fatal(start_pos: Vector3) -> bool:
	var path := predict_slide_path(start_pos)

	if path.is_empty():
		return false

	# Check if path ends at a cliff or terminal area
	var end_pos := path[-1]
	var end_cell := get_cell_at(end_pos)

	if end_cell == null:
		return true  # Off terrain = fatal

	return end_cell.is_cliff or end_cell.distance_to_cliff < 5.0


# =============================================================================
# RAYCAST QUERIES
# =============================================================================

## Cast a ray along terrain and find intersections
func raycast_terrain(origin: Vector3, direction: Vector3, max_distance: float = 100.0) -> Dictionary:
	var result := {
		"hit": false,
		"position": Vector3.ZERO,
		"normal": Vector3.UP,
		"cell": null,
		"distance": max_distance
	}

	var step_size := chunk_size / chunk_resolution * 0.5
	var steps := int(max_distance / step_size)

	for i in range(steps):
		var pos := origin + direction * (i * step_size)
		var terrain_height := get_height_at(pos)

		if pos.y <= terrain_height:
			result.hit = true
			result.position = Vector3(pos.x, terrain_height, pos.z)
			result.cell = get_cell_at(result.position)
			result.normal = get_normal_at(result.position)
			result.distance = i * step_size
			break

	return result


# =============================================================================
# ENVIRONMENTAL UPDATES
# =============================================================================

## Update surface conditions based on weather/time
func update_surface_conditions(temperature: float, sun_altitude: float, sun_azimuth: float) -> void:
	surface_classifier.update_environment(temperature, sun_altitude, sun_azimuth)
	if grid == null:
		return

	# All surfaces anew, and what depends on them
	overview.refresh(Rect2i(0, 0, overview.width, overview.depth), glacier)
	overview.spread_surfaces(Rect2i(0, 0, overview.width, overview.depth))
	for coords: Vector2i in chunks:
		var chunk: TerrainChunk = chunks[coords]
		var stage := chunk.stage
		chunk.go_back_to(mini(stage, TerrainChunk.Stage.SHAPE))
		TerrainChunk.work_on(chunks, coords, stage, surface_classifier, TerrainDetail.NEVER)
	_forget_cells()

	changed_area = get_ground_rect()
	terrain_updated.emit()


## Advance time for surface condition changes
func advance_time(hours: float) -> void:
	surface_classifier.advance_time(hours)


# =============================================================================
# DEBUG
# =============================================================================

## Get debug info for position
func get_debug_info_at(world_pos: Vector3) -> Dictionary:
	var cell := get_cell_at(world_pos)
	if cell == null:
		return {"error": "No terrain at position"}

	return {
		"position": world_pos,
		"elevation": cell.elevation,
		"slope_angle": cell.slope_angle,
		"aspect": cell.aspect,
		"terrain_zone": GameEnums.TerrainZone.keys()[cell.terrain_zone],
		"surface_type": GameEnums.SurfaceType.keys()[cell.surface_type],
		"friction": cell.friction,
		"distance_to_cliff": cell.distance_to_cliff,
		"is_slideable": cell.is_slideable,
		"slide_risk": cell.slide_risk,
		"is_exit_zone": cell.is_exit_zone,
		"requires_rope": cell.requires_rope
	}
