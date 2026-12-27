extends SceneTree
## Headless checks for what stands and lies on the mountains (TerrainScatter,
## ScatterRings, ScatterMeshes). On all five: something is near at every tenth of
## the way down, the route stays clear and no line of colliders fences a slope
## off, nothing floats, trees, boulders and séracs keep to their ground, every
## object is drawn exactly once wherever the camera is, with few nodes, and the
## same mountain grows the same objects. On one of them: authored meshes, rope
## anchors, the map; then, in a live descent, that walking into a boulder is
## blocked harmlessly and sliding into a tree hurts, that a big block does not
## come between the climber and the camera, and that incidents announced on the
## EventBus reach the run.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_scatter.gd
##
## A "-s" script is compiled before the autoloads exist, so project classes
## are reached with load() and autoloads through /root (see smoke_goal.gd).

const CONIFER := 0
const SNAG := 1
const SHRUB := 2
const BOULDER := 3
const ROCK := 4
const LOG := 5
const TUFT := 6
const SERAC := 7

## The coldest first; the last one stays loaded for the live checks
const MOUNTAINS: Array[String] = ["long_way_down", "storm_peak", "the_couloir", "north_face", "knife_edge"]

## Two colliders closer than this do not let the climber (0.6 m wide) through,
## and a chain of such colliders may not be longer than the fence (metres)
const PASSAGE := 1.1
const LONGEST_FENCE := 20.0

var _enums: Node
var _locator: Node
var _state_manager: Node
var _main: Node
var _scatter_script: GDScript
var _meshes: GDScript
var _failures: Array[String] = []
var _checks := 0
## Trees per mountain (id -> conifers)
var _wooded: Dictionary = {}


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	if _enums == null or _locator == null or _state_manager == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	_scatter_script = load("res://src/systems/terrain/terrain_scatter.gd")
	_meshes = load("res://src/systems/terrain/scatter_meshes.gd")

	_check_meshes()

	_main = (load("res://src/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)
	for _i in range(4):
		await process_frame

	var terrain: Object = null
	for id in MOUNTAINS:
		_main._ensure_terrain_loaded(id)
		await process_frame
		terrain = _locator.get_service("TerrainService")
		_check_company(terrain, id)
		_check_clearances(terrain, id)
		_check_no_fences(terrain, id)
		_check_open_slopes(terrain, id)
		_check_ground(terrain, id)
		_check_seracs(terrain, id)
		_check_drawing(terrain, id)
	_expect(_wooded["long_way_down"] * 3 < _wooded["knife_edge"] and _wooded["storm_peak"] < _wooded["north_face"],
		"the colder the mountain, the fewer its trees (%s)" % str(_wooded))
	_check_colliders(terrain)
	_check_determinism(terrain)
	_check_override(terrain)
	_check_anchors(terrain)
	_check_queries(terrain)
	_check_map(terrain)
	await _check_collisions(terrain)
	_finish("")


# =============================================================================
# MESHES
# =============================================================================

func _check_meshes() -> void:
	for style in range(3):
		var tree: ArrayMesh = _meshes.build_conifer(11 + style, style, 0.6)
		var box: AABB = tree.get_aabb()
		_expect(tree.get_surface_count() == 1 and absf(box.size.y - 1.0) < 0.12 and box.position.y > -0.15,
			"conifer style %d is one unit tall, base at the ground (%.2f, %.2f)" % [style, box.size.y, box.position.y])
		_expect(box.size.x < 0.75 and box.size.z < 0.75, "conifer style %d is a slim tree (%.2f wide)" % [style, box.size.x])
	var boulder: ArrayMesh = _meshes.build_boulder(5, 1, 0.5)
	var rock_box: AABB = boulder.get_aabb()
	_expect(rock_box.size.x > 0.6 and rock_box.size.x < 1.3 and rock_box.size.y < rock_box.size.x,
		"a boulder is about a unit across and lower than wide (%.2f x %.2f)" % [rock_box.size.x, rock_box.size.y])
	_expect(rock_box.position.y < 0.0, "a boulder sits into the ground")
	var snag: ArrayMesh = _meshes.build_snag(3)
	_expect(absf(snag.get_aabb().size.y - 1.0) < 0.15, "a snag is one unit tall")
	var fit: Transform3D = _meshes.fit_to_unit(AABB(Vector3(-2, -1, -2), Vector3(4, 8, 4)))
	var top: Vector3 = fit * Vector3(0, 7, 0)
	var bottom: Vector3 = fit * Vector3(0, -1, 0)
	_expect(absf(top.y - 1.0) < 0.001 and absf(bottom.y) < 0.001, "an authored mesh of any size is fitted base-down, one unit tall")


# =============================================================================
# ON EVERY MOUNTAIN
# =============================================================================

func _flat(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)


## At every tenth of the way there is something near, more a little further off,
## and in all there is a good deal of everything the climate allows
func _check_company(terrain: Object, id: String) -> void:
	var scatter: Object = terrain.scatter
	var corridor: PackedVector3Array = terrain.corridor
	var lonely := PackedStringArray()
	var fewest_near := 999
	var fewest_around := 999
	for tenth in range(11):
		var here := corridor[roundi(float(tenth) / 10.0 * float(corridor.size() - 1))]
		var near := 0
		var around := 0
		for obj in scatter.get_objects_near(here, 40.0):
			if obj.kind == TUFT or obj.kind == ROCK or obj.size < 0.7:
				continue
			around += 1
			if obj.distance_to(_flat(here)) <= 15.0:
				near += 1
		# The summit and base camp themselves are kept free
		if tenth == 0 or tenth == 10:
			near = maxi(near, 1)
		fewest_near = mini(fewest_near, near)
		fewest_around = mini(fewest_around, around)
		if near < 1 or around < 5:
			lonely.append("%d %%" % (tenth * 10))
	_expect(lonely.is_empty(), "%s: trees or boulders within 15 m (at least %d) and 40 m (at least %d) all the way down%s" % [
		id, fewest_near, fewest_around, "" if lonely.is_empty() else ", not at " + ", ".join(lonely)])

	var counts: Dictionary = scatter.count_by_kind()
	_wooded[id] = counts[CONIFER]
	_expect(counts[BOULDER] > 900 and counts[ROCK] > 1500, "%s: boulders and stones lie about (%d, %d)" % [id, counts[BOULDER], counts[ROCK]])
	_expect(counts[SHRUB] > 40 and counts[SNAG] > 15 and counts[CONIFER] > 200,
		"%s: there are trees, with krummholz and snags (%d, %d, %d)" % [id, counts[CONIFER], counts[SHRUB], counts[SNAG]])

	# Boulders on every part of the mountain, not only at its foot
	var bmin: Vector3 = terrain.terrain_bounds_min
	var span: float = terrain.terrain_bounds_max.y - bmin.y
	var by_height := PackedInt32Array([0, 0, 0, 0, 0])
	var landmarks := 0
	for obj in scatter.objects:
		if obj.kind == BOULDER:
			by_height[clampi(int((obj.position.y - bmin.y) / span * 5.0), 0, 4)] += 1
			if obj.size >= 3.0:
				landmarks += 1
	var fewest := 9999
	for count in by_height:
		fewest = mini(fewest, count)
	_expect(fewest >= 60, "%s: boulders lie on every fifth of its height (%s)" % [id, str(by_height)])
	_expect(landmarks >= 25, "%s: some of them are as big as a hut (%d)" % [id, landmarks])


## Metres from an object's collider (or its middle, without one) to a point
func _edge_distance(obj: Object, p: Vector2) -> float:
	return obj.distance_to(p) - (obj.collider_radius if obj.collider_radius > 0.0 else 0.0)


func _check_clearances(terrain: Object, id: String) -> void:
	var scatter: Object = terrain.scatter
	var corridor: PackedVector3Array = terrain.corridor
	var needed: float = _scatter_script.CORRIDOR_CLEARANCE
	var solid := INF
	var small := INF
	# The line itself, between its points too
	for i in range(corridor.size() - 1):
		var a := _flat(corridor[i])
		var b := _flat(corridor[i + 1])
		for obj in scatter.get_objects_near(corridor[i], 9.0):
			var gap: float = _edge_distance(obj, Geometry2D.get_closest_point_to_segment(_flat(obj.position), a, b))
			if obj.kind == LOG:
				# It lies across: from any part of it to any part of the line
				var half: Vector2 = _flat(obj.basis.x) * obj.size * 0.5
				var ends := Geometry2D.get_closest_points_between_segments(_flat(obj.position) - half, _flat(obj.position) + half, a, b)
				gap = ends[0].distance_to(ends[1]) - obj.collider_radius
			if obj.collider_radius > 0.0:
				solid = minf(solid, gap)
			else:
				small = minf(small, gap)
	_expect(needed >= 3.0 and solid >= needed - 0.05, "%s: no collider within %.1f m of the route's line (nearest %.2f m)" % [id, needed, solid])
	_expect(small >= _scatter_script.SMALL_CLEARANCE and small < 3.0,
		"%s: small things come close to the line but not onto it (nearest %.2f m)" % [id, small])

	var summit := _flat(terrain.start_position)
	var base := _flat(terrain.goal_position)
	var intruders := 0
	for obj in scatter.get_objects_near(terrain.start_position, 20.0):
		var keep: float = _scatter_script.SUMMIT_CLEARANCE if obj.collider_radius > 0.0 else _scatter_script.SUMMIT_SMALL_CLEARANCE
		if _edge_distance(obj, summit) < keep - 0.01:
			intruders += 1
	for obj in scatter.get_objects_near(terrain.goal_position, 30.0):
		var keep: float = _scatter_script.BASE_CAMP_CLEARANCE if obj.collider_radius > 0.0 else _scatter_script.BASE_CAMP_SMALL_CLEARANCE
		if _edge_distance(obj, base) < keep - 0.01:
			intruders += 1
	_expect(intruders == 0, "%s: the summit plateau and base camp are kept free (%d intruders)" % [id, intruders])


## Join all colliders too close together to pass between: no such chain may be
## as long as a fence. And trees never stand that close to anything
func _check_no_fences(terrain: Object, id: String) -> void:
	var solid: Array = []
	var grid := {}
	for obj in terrain.scatter.objects:
		if obj.collider_radius <= 0.0:
			continue
		var key := Vector2i((_flat(obj.position) / 8.0).floor())
		if not grid.has(key):
			grid[key] = PackedInt32Array()
		grid[key].append(solid.size())
		solid.append(obj)
	var chain := PackedInt32Array()
	chain.resize(solid.size())
	for i in range(solid.size()):
		chain[i] = i
	var tight := 0
	for key in grid:
		for dz in range(0, 2):
			for dx in range(-1, 2):
				if dz == 0 and dx < 0:
					continue
				var beside: PackedInt32Array = grid.get(key + Vector2i(dx, dz), PackedInt32Array())
				for i in grid[key]:
					var a: Object = solid[i]
					for j in beside:
						if j == i:
							continue
						var b: Object = solid[j]
						var gap: float = minf(a.distance_to(_flat(b.position)), b.distance_to(_flat(a.position))) - a.collider_radius - b.collider_radius
						# The splinters of a block may touch, trees may not
						if gap < PASSAGE and (a.kind <= SNAG or b.kind <= SNAG) and a.kind != LOG and b.kind != LOG:
							tight += 1
						if gap < PASSAGE:
							var ra: int = i
							while chain[ra] != ra:
								ra = chain[ra]
							var rb: int = j
							while chain[rb] != rb:
								rb = chain[rb]
							chain[ra] = rb
	var extent := {}
	for i in range(solid.size()):
		var r: int = i
		while chain[r] != r:
			r = chain[r]
		var p := _flat(solid[i].position)
		var reach: float = solid[i].size * 0.5 if solid[i].kind == LOG else solid[i].collider_radius
		var box := Rect2(p - Vector2.ONE * reach, Vector2.ONE * reach * 2.0)
		extent[r] = (extent[r] as Rect2).merge(box) if extent.has(r) else box
	var longest := 0.0
	for r in extent:
		longest = maxf(longest, (extent[r] as Rect2).size.length())
	_expect(tight == 0, "%s: one can pass on either side of every tree (%d too close to something)" % [id, tight])
	_expect(longest <= LONGEST_FENCE, "%s: one can walk between %d colliders everywhere (longest chain %.1f m)" % [id, solid.size(), longest])


## Slides and ski runs beside the route: above the forest one gets 40 m down the
## fall line of steep snow (or to its end) from most places without meeting a
## collider, and the forest too has its open lanes
func _check_open_slopes(terrain: Object, id: String) -> void:
	var bmin: Vector3 = terrain.terrain_bounds_min
	var treeline: float = bmin.y + (terrain.terrain_bounds_max.y - bmin.y) * terrain.scatter.treeline_fraction
	var runs := [0, 0]
	var clear := [0, 0]
	for gz in range(4, 60):
		for gx in range(4, 60):
			var p := Vector3(bmin.x + float(gx) * 10.0, 0.0, bmin.z + float(gz) * 10.0)
			var cell: Object = terrain.get_cell_at(p)
			if cell == null or cell.slope_angle < 29.0 or cell.slope_angle > 42.0 or cell.is_glacier or cell.surface_type > _enums.SurfaceType["SNOW_POWDER"]:
				continue
			var zone := 1 if cell.elevation > treeline else 0
			runs[zone] += 1
			var open := true
			for step in range(8):
				# Where the snow ends the slide is over anyway
				var here: Object = terrain.get_cell_at(p)
				if here == null or here.surface_type > _enums.SurfaceType["SNOW_POWDER"]:
					break
				for obj in terrain.scatter.get_objects_near(p, 3.4):
					if obj.collider_radius > 0.0 and _edge_distance(obj, _flat(p)) < 1.0:
						open = false
						break
				if not open:
					break
				p += here.slope_direction.normalized() * 5.0
			if open:
				clear[zone] += 1
	var above := float(clear[1]) / float(maxi(runs[1], 1))
	var below := float(clear[0]) / float(maxi(runs[0], 1))
	_expect(above > 0.7, "%s: steep snow above the forest stays open for a slide (%.0f %% of %d runs of 40 m)" % [id, above * 100.0, runs[1]])
	_expect(below > 0.33, "%s: and there are lanes through the forest (%.0f %% of %d)" % [id, below * 100.0, runs[0]])


## Everything rests on the ground, on ground that suits it
func _check_ground(terrain: Object, id: String) -> void:
	var bmin: Vector3 = terrain.terrain_bounds_min
	var span: float = terrain.terrain_bounds_max.y - bmin.y
	var ice: int = _enums.SurfaceType["ICE"]
	var floating := 0
	var buried := 0
	var worst := 0.0
	var misplaced := 0
	var above_treeline := 0
	for obj in terrain.scatter.objects:
		# The bottom of a trunk, the outline of a stone, both ends of a log
		var around: float = 0.35 * obj.size
		match obj.kind:
			CONIFER, SNAG:
				around = 0.03 * obj.size
			SHRUB:
				around = 0.3 * obj.size
			LOG:
				around = 0.48 * obj.size
		var air := -INF
		var corners: Array[Vector3] = [obj.basis.x * around, -obj.basis.x * around]
		if obj.kind != LOG:
			corners.append_array([obj.basis.z * around, -obj.basis.z * around])
		for corner in corners:
			var foot: Vector3 = obj.position + corner
			air = maxf(air, foot.y - terrain.get_height_at(foot))
		if air > 0.05 + (0.04 * obj.size if obj.kind != LOG else 0.3):
			floating += 1
			if floating <= 3:
				print("[test_scatter] floating: kind %d size %.2f, %.2f m of air at %s (slope %.0f)" % [
					obj.kind, obj.size, air, str(obj.position), terrain.get_cell_at(obj.position).slope_angle])
		worst = maxf(worst, air)
		var tall: float = obj.collider_radius * 2.0 if obj.kind == LOG else obj.size * terrain.scatter.rings.height_of(obj.kind, obj.variant)
		if obj.position.y + tall < terrain.get_height_at(obj.position) + 0.1 * tall:
			buried += 1
		var cell: Object = terrain.get_cell_at(obj.position)
		var steepest := 0.0
		match obj.kind:
			CONIFER, SNAG, SHRUB, LOG:
				steepest = _scatter_script.MAX_TREE_SLOPE
				if (obj.position.y - bmin.y) / span > terrain.scatter.treeline_fraction + 0.01:
					above_treeline += 1
			SERAC:
				steepest = _scatter_script.MAX_SERAC_SLOPE
			ROCK:
				steepest = _scatter_script.MAX_ROCK_SLOPE
			_:
				steepest = _scatter_script.MAX_BOULDER_SLOPE
		if cell.slope_angle > steepest + 0.01 or cell.requires_rope and obj.kind != ROCK or cell.is_glacier != (obj.kind == SERAC) or obj.kind != SERAC and cell.surface_type == ice:
			misplaced += 1
			if misplaced <= 3:
				print("[test_scatter] misplaced: kind %d slope %.1f surface %d glacier %s at %s" % [obj.kind, cell.slope_angle, cell.surface_type, str(cell.is_glacier), str(obj.position)])
	_expect(floating == 0, "%s: nothing floats (%d of %d; most air under an edge %.2f m)" % [id, floating, terrain.scatter.objects.size(), worst])
	_expect(buried == 0, "%s: everything sticks out of the ground (%d buried)" % [id, buried])
	_expect(misplaced == 0, "%s: nothing on ground too steep for it, on ice, or on the glacier but its séracs (%d)" % [id, misplaced])
	_expect(above_treeline == 0, "%s: no tree above the treeline at %.0f %% (%d)" % [id, terrain.scatter.treeline_fraction * 100.0, above_treeline])


func _check_seracs(terrain: Object, id: String) -> void:
	var needed: float = _scatter_script.SERAC_CREVASSE_CLEARANCE
	var glacier: Object = terrain.glacier
	var seracs: Array = terrain.scatter.objects.filter(func(obj: Object) -> bool: return obj.kind == SERAC)
	if not seracs.is_empty() and id == "north_face":
		_check_serac_rules(terrain, seracs[0])
	if glacier == null:
		_expect(seracs.is_empty(), "%s: no glacier, no séracs" % id)
		return
	var nearest := INF
	var tightest := INF
	for obj in seracs:
		var p := _flat(obj.position)
		for crevasse in glacier.crevasses:
			nearest = minf(nearest, crevasse.distance_to(p) - crevasse.width * 0.5 - obj.collider_radius)
		for other in seracs:
			if other != obj:
				tightest = minf(tightest, p.distance_to(_flat(other.position)) - obj.collider_radius - other.collider_radius)
	_expect(seracs.size() >= 12, "%s: séracs stand in the icefalls (%d)" % [id, seracs.size()])
	_expect(nearest >= needed, "%s: none within %.0f m of a crevasse or snow bridge (nearest %.1f m)" % [id, needed, nearest])
	_expect(tightest >= _scatter_script.SERAC_GAP - 0.05, "%s: the icefall can be threaded (tightest gap %.1f m)" % [id, tightest])


## Wherever the camera is, near plus far is everything, once; and the full
## meshes are the ones round the camera
func _check_drawing(terrain: Object, id: String) -> void:
	var scatter: Object = terrain.scatter
	var rings: Object = scatter.rings
	var corridor: PackedVector3Array = terrain.corridor
	var shadow: int = rings.Look["SHADOW"]
	var in_sets := 0
	for draw_set in rings.draw_sets:
		in_sets += draw_set.tiles.size()
	_expect(in_sets == scatter.objects.size(), "%s: every object is in a mesh's set (%d)" % [id, in_sets])
	var nodes: int = rings.get_child_count()
	_expect(nodes <= 72 and scatter.get_child_count() == 3, "%s: few nodes draw it all (%d)" % [id, nodes])

	var wrong := 0
	var most_drawn := 0
	for along in [0.0, 0.33, 0.66, 1.0]:
		var eye := corridor[roundi(along * float(corridor.size() - 1))] + Vector3(0.0, 3.0, 0.0)
		rings.focus_on(eye)
		var drawn := 0
		for draw_set in rings.draw_sets:
			var times := PackedByteArray()
			times.resize(draw_set.tiles.size())
			times.fill(0)
			for ring in draw_set.rings:
				var count := 0
				for c in range(0, ring.cuts.size(), 2):
					for n in range(ring.cuts[c], ring.cuts[c + 1]):
						count += 1
						if ring.look != shadow:
							times[n] += 1
						var at := Vector2(ring.transforms[n * 12 + 3], ring.transforms[n * 12 + 11])
						var away := at.distance_to(_flat(eye))
						# A tile is drawn as a whole: its corners are 6 m from its middle
						if away < ring.inner - 6.0 or away > ring.outer + 6.0:
							wrong += 1
				if count != ring.instance.multimesh.instance_count or ring.instance.visible != (count > 0):
					wrong += 1
				if count > 0:
					drawn += 1 if ring.instance.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON else 2
			var last: Object = draw_set.rings[draw_set.rings.size() - 1]
			var out_to: float = INF
			for ring in draw_set.rings:
				if ring.look != shadow:
					out_to = ring.outer
			for n in range(times.size()):
				var at := Vector2(last.transforms[n * 12 + 3], last.transforms[n * 12 + 11])
				var visible_to: float = minf(out_to, rings.SMALL_BOULDER_RANGE) if draw_set.tiles[n] >= rings.SMALL_TILES else out_to
				if times[n] > 1 or times[n] == 0 and at.distance_to(_flat(eye)) < visible_to - 6.0:
					wrong += 1
		most_drawn = maxi(most_drawn, drawn)
	_expect(wrong == 0, "%s: near and far rings together draw every object once out to where it can be seen, from any place (%d wrong)" % [id, wrong])
	_expect(most_drawn <= 85, "%s: that is at most %d draw calls, shadows included" % [id, most_drawn])


# =============================================================================
# ON ONE MOUNTAIN
# =============================================================================

func _check_colliders(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var with_collider := 0
	var soft := 0
	for obj in scatter.objects:
		if obj.collider_radius > 0.0:
			with_collider += 1
		elif obj.kind == CONIFER or obj.kind == SNAG or obj.kind == LOG or obj.kind == SERAC or obj.kind == BOULDER and obj.size >= _scatter_script.MIN_COLLIDER_BOULDER:
			soft += 1
	var body: StaticBody3D = scatter.find_child("ScatterColliders", false, false)
	var blocks: StaticBody3D = scatter.find_child("ScatterBlocks", false, false)
	_expect(body.collision_layer == _scatter_script.OBSTACLE_LAYER and blocks.collision_layer == _scatter_script.OBSTACLE_LAYER | 1
		and body.is_in_group("scatter_obstacle") and blocks.is_in_group("scatter_obstacle"),
		"colliders are on the obstacle layer, those of the blocks on the terrain's too")
	_expect(soft == 0 and scatter.get_collider_count() == with_collider
		and body.get_shape_owners().size() + blocks.get_shape_owners().size() == with_collider,
		"trunks, logs and big boulders have colliders (%d)" % with_collider)
	var astray := 0
	var mixed_up := 0
	for owned_by: StaticBody3D in [body, blocks]:
		for id in owned_by.get_shape_owners():
			var obj: Object = owned_by.shape_owner_get_owner(id)
			var middle: Vector3 = owned_by.shape_owner_get_transform(id).origin
			if obj == null or middle.distance_to(obj.position) > obj.collider_height * 0.5 + 0.01:
				astray += 1
			elif (owned_by == blocks) != ((obj.kind == BOULDER or obj.kind == SERAC) and obj.collider_height >= _scatter_script.SIGHT_BLOCK_HEIGHT):
				mixed_up += 1
	_expect(astray == 0, "each stands where its object does and knows it (%d astray)" % astray)
	_expect(mixed_up == 0 and blocks.get_shape_owners().size() > 50,
		"no tree, log or low boulder is among the blocks that hide the climber (%d of %d)" % [mixed_up, blocks.get_shape_owners().size()])
	var player_scene: PackedScene = load("res://src/entities/player/player.tscn")
	var probe: CharacterBody3D = player_scene.instantiate()
	_expect(probe.collision_mask & _scatter_script.OBSTACLE_LAYER != 0 and probe.collision_mask & 1 != 0,
		"the climber collides with terrain and obstacles (mask %d)" % probe.collision_mask)
	probe.free()


## One number for everything placed: two engines on the same mountain print the
## same one
func _digest(scatter: Object) -> int:
	var all := PackedFloat32Array()
	for obj in scatter.objects:
		all.append_array([obj.kind, obj.variant, obj.size, obj.position.x, obj.position.y, obj.position.z, obj.basis.x.x, obj.collider_radius])
	return hash(all.to_byte_array())


func _check_determinism(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var before := _digest(scatter)
	scatter.rebuild(terrain)
	_expect(_digest(scatter) == before, "the same mountain grows the same objects (%d)" % before)


func _check_override(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var directory := "user://scatter_override_test"
	DirAccess.make_dir_recursive_absolute(directory)
	var box := BoxMesh.new()
	box.size = Vector3(2.0, 4.0, 2.0)
	ResourceSaver.save(box, directory + "/boulder.tres")
	var saved_directory: String = scatter.override_directory
	var before := _digest(scatter)
	scatter.override_directory = directory
	scatter.rebuild(terrain)
	var swapped := true
	var fitted := true
	var meshes: Node = scatter.find_child("ScatterMeshes", false, false)
	for child in meshes.get_children():
		var instance := child as MultiMeshInstance3D
		if not instance.name.begins_with("boulder"):
			continue
		if not (instance.multimesh.mesh is BoxMesh):
			swapped = false
		if instance.multimesh.instance_count > 0:
			var transform := instance.multimesh.get_instance_transform(0)
			var height := (transform * Vector3(0, 2, 0)).distance_to(transform * Vector3(0, -2, 0))
			fitted = fitted and height > 0.3 and height < 5.0
	_expect(swapped, "a mesh in the override folder replaces every boulder variant, near and far")
	_expect(fitted, "an authored mesh is scaled to each boulder's size")
	_expect(_digest(scatter) == before, "and lies where the boulder lay")
	ResourceSaver.save(PrismMesh.new(), directory + "/boulder_far.tres")
	scatter.rebuild(terrain)
	var by_distance := true
	for child in scatter.find_child("ScatterMeshes", false, false).get_children():
		var instance := child as MultiMeshInstance3D
		if instance.name.begins_with("boulder"):
			by_distance = by_distance and (instance.multimesh.mesh is PrismMesh) == instance.name.ends_with("_far")
	_expect(by_distance, "an authored far mesh is drawn far off only")
	scatter.override_directory = saved_directory
	DirAccess.remove_absolute(directory + "/boulder.tres")
	DirAccess.remove_absolute(directory + "/boulder_far.tres")
	scatter.rebuild(terrain)


# =============================================================================
# ANCHORS, QUERIES AND MAP
# =============================================================================

func _check_anchors(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var detector: Node = (load("res://src/systems/rope/anchor_detector.gd") as GDScript).new()
	detector.terrain_service = terrain
	var tree = null
	for obj in scatter.objects:
		if obj.kind == CONIFER and obj.size > 7.0:
			var cell: Object = terrain.get_cell_at(obj.position)
			if cell != null and cell.surface_type != _enums.SurfaceType["ICE"]:
				tree = obj
				break
	_expect(tree != null, "there is a big tree to sling")
	if tree != null:
		var stand: Vector3 = tree.position + Vector3(1.5, 0.0, 0.0)
		var anchor: Object = detector.find_anchor(stand, false)
		var tree_type: int = (load("res://src/systems/rope/anchor_point.gd") as GDScript).AnchorType["TREE"]
		_expect(anchor != null and anchor.anchor_type == tree_type, "a sound tree within reach is the anchor of choice")
	var slung := 0
	var wrong := 0
	for obj in scatter.objects:
		if obj.kind != BOULDER and obj.kind != LOG and obj.kind != SHRUB:
			continue
		var takes_sling: bool = obj.kind == BOULDER and obj.size >= 1.2 and obj.size <= detector.MAX_SLING_BOULDER
		if slung >= 40 and takes_sling:
			continue
		var found := false
		for anchor in detector.scatter_anchors(obj.position, 0.05):
			found = found or _flat(anchor.position).distance_to(_flat(obj.position)) < 0.05
		if found != takes_sling:
			wrong += 1
		if found:
			slung += 1
	_expect(slung > 0 and wrong == 0, "a big boulder takes a sling, a log, a shrub, a stone and a block as big as a hut do not (%d wrong)" % wrong)
	detector.free()


## Called on the mountains that have a glacier (see _check_seracs)
func _check_serac_rules(terrain: Object, serac: Object) -> void:
	var detector: Node = (load("res://src/systems/rope/anchor_detector.gd") as GDScript).new()
	detector.terrain_service = terrain
	var held := false
	for anchor in detector.scatter_anchors(serac.position, 0.5):
		held = held or _flat(anchor.position).distance_to(_flat(serac.position)) < 0.05
	_expect(not held, "a sérac is no anchor")
	detector.free()


## What the other systems ask, and the words they use
func _check_queries(terrain: Object) -> void:
	var scatter: Object = terrain.scatter
	var tree = null
	for obj in scatter.objects:
		if obj.kind == CONIFER and obj.size > 8.0:
			tree = obj
			break
	var branches: Vector3 = tree.position + Vector3(tree.footprint * 0.7, tree.size * 0.1, 0.0)
	_expect(scatter.is_in_branches(branches, 0.0) and not scatter.is_in_branches(tree.position + Vector3(0.0, tree.size + 8.0, 0.0), 0.75),
		"a tree hides what is in its branches, not what is above it")
	var by_hand := 0
	for obj in scatter.get_objects_near(tree.position, 5.0):
		if obj.is_tree() and obj.size >= 2.0:
			by_hand += 1
	_expect(by_hand >= 1 and scatter.count_trees_near(tree.position, 5.0, 2.0) == by_hand, "trees are counted by size (%d)" % by_hand)
	var wrong := 0
	for obj in scatter.objects.slice(0, 200):
		if not (obj in scatter.get_objects_near(obj.position, 0.5)):
			wrong += 1
	_expect(wrong == 0, "every object is found where it stands")
	for obj in scatter.objects:
		if obj.kind == LOG:
			var end: Vector2 = _flat(obj.position + obj.basis.x * obj.size * 0.5)
			var beyond: Vector2 = _flat(obj.position + obj.basis.x * (obj.size * 0.5 + 2.0))
			_expect(obj.distance_to(end) < 0.05 and absf(obj.distance_to(beyond) - 2.0) < 0.2, "the way to a log is the way to the nearest part of it")
			break
	_expect(_scatter_script.noun_for("serac") == "block of ice" and _scatter_script.noun_for("log") == "log"
		and _scatter_script.noun_for("snag") == "tree" and _scatter_script.noun_for("boulder") == "boulder",
		"each kind has its word for the climber")
	var sounds: GDScript = load("res://src/systems/audio/player_audio_manager.gd")
	_expect(sounds.obstacle_sound_for("conifer") == "impact_tree" and sounds.obstacle_sound_for("serac") == "impact_ice"
		and sounds.obstacle_sound_for("boulder") == "impact_rock", "and its sound")


func _check_map(terrain: Object) -> void:
	var generator: Object = (load("res://src/systems/terrain/topo_map_generator.gd") as GDScript).new()
	var map: Object = generator.get_terrain_map(terrain)
	var counts: Dictionary = terrain.scatter.count_by_kind()
	_expect(map.tree_points.size() == counts[CONIFER] + counts[SNAG], "the map prints the woodland (%d trees)" % map.tree_points.size())
	_expect(map.boulder_points.size() > 0, "the map stipples the big boulders (%d)" % map.boulder_points.size())
	_expect(map.landmark_points.size() >= 20 and map.landmark_points.size() * 2 < map.boulder_points.size(),
		"and gives the landmark blocks among them a bigger dot (%d)" % map.landmark_points.size())
	var image: Image = generator.get_terrain_image(terrain, Vector2i(640, 640))
	var tree_point: Vector2 = map.tree_points[0]
	var px := Vector2i(int((tree_point.x - map.bounds_min.x) / (map.bounds_max.x - map.bounds_min.x) * 640.0),
		int((tree_point.y - map.bounds_min.y) / (map.bounds_max.y - map.bounds_min.y) * 640.0))
	var colour := image.get_pixelv(px.clamp(Vector2i.ZERO, Vector2i(639, 639)))
	_expect(colour.g > colour.r and colour.g > colour.b, "woodland is printed green (%s)" % str(colour))


# =============================================================================
# COLLISIONS IN A LIVE DESCENT
# =============================================================================

func _check_collisions(terrain: Object) -> void:
	var states: Dictionary = _enums.GameState
	var db: Object = _locator.get_service("MountainDatabase")
	db.select_mountain("knife_edge", true)
	_state_manager.transition_to(int(states["MOUNTAIN_SELECT"]))
	await process_frame
	_state_manager.transition_to(int(states["LOADOUT_CONFIG"]))
	await process_frame
	_state_manager.transition_to(int(states["PLANNING"]))
	await process_frame
	var conditions: Resource = (load("res://src/core/data/start_conditions.gd") as GDScript).create_moderate()
	conditions.mountain_id = "knife_edge"
	var run: Object = _state_manager.start_run("knife_edge", conditions)
	_state_manager.transition_to(int(states["DESCENT"]))
	for _i in range(30):
		await process_frame
	var player: CharacterBody3D = _locator.get_service("PlayerController") as CharacterBody3D

	# Incidents announced on the EventBus reach the run's history
	var before: int = run.incidents.size()
	root.get_node("/root/EventBus").record_incident("micro_slip", {"test": true})
	_expect(run.incidents.size() == before + 1, "incidents announced by systems are kept in the run")
	root.get_node("/root/EventBus").record_decision("context_shot", {})
	root.get_node("/root/EventBus").record_decision("deploy_rope", {})
	_expect(run.get_decisions_by_type("deploy_rope").size() == 1 and run.get_decisions_by_type("context_shot").is_empty(),
		"climber decisions are kept, camera bookkeeping is not")

	var scatter: Object = terrain.scatter
	var flat_boulder = _find_on_gentle_ground(terrain, BOULDER, 1.6)
	if flat_boulder != null:
		var direction := Vector3(1, 0, 0)
		var start: Vector3 = flat_boulder.position - direction * (flat_boulder.collider_radius + 2.5)
		start.y = terrain.get_height_at(start) + 0.3
		player.global_position = start
		player.velocity = Vector3.ZERO
		await physics_frame
		var impacts_before: int = run.get_incidents_by_type("obstacle_impact").size()
		for _f in range(90):
			player.velocity.x = direction.x * 2.4
			player.velocity.z = direction.z * 2.4
			await physics_frame
		var gap := Vector2(player.global_position.x - flat_boulder.position.x, player.global_position.z - flat_boulder.position.z).length()
		_expect(gap > flat_boulder.collider_radius * 0.8, "walking into a boulder, the climber is stopped at it (%.2f m from its centre, radius %.2f)" % [gap, flat_boulder.collider_radius])
		_expect(run.get_incidents_by_type("obstacle_impact").size() == impacts_before, "bumping a boulder at walking pace does not hurt")

	await _check_camera(terrain, player)
	await _check_rings_follow(terrain, player)

	var tree = _find_on_gentle_ground(terrain, CONIFER, 6.0)
	_expect(tree != null, "a tree on gentle ground to slide into")
	if tree != null:
		var direction2 := Vector3(0, 0, 1)
		var start2: Vector3 = tree.position - direction2 * (tree.collider_radius + 3.0)
		start2.y = terrain.get_height_at(start2) + 0.2
		player.global_position = start2
		player.velocity = Vector3.ZERO
		await physics_frame
		player.start_slide(true, "test")
		var injuries_before: int = run.body_state.injuries.size()
		for _f in range(40):
			if run.get_incidents_by_type("obstacle_impact").size() > 0:
				break
			player.velocity.x = direction2.x * 9.0
			player.velocity.z = direction2.z * 9.0
			await physics_frame
		var hits: Array = run.get_incidents_by_type("obstacle_impact")
		_expect(not hits.is_empty(), "sliding into a tree at 9 m/s is a collision")
		if not hits.is_empty():
			var detail: Dictionary = hits[hits.size() - 1].get("details", {})
			_expect(str(detail.get("object", "")) == "conifer", "the collision knows it was a tree (%s)" % str(detail.get("object", "")))
		_expect(run.body_state.injuries.size() > injuries_before, "and it hurts (%d injuries)" % run.body_state.injuries.size())
		var speed := Vector2(player.velocity.x, player.velocity.z).length()
		_expect(speed < 4.0, "the tree stops the slide (%.1f m/s)" % speed)


## Just below a block as high as a house door the climber looks on down the
## slope: the camera stays on their side of it
func _check_camera(terrain: Object, player: CharacterBody3D) -> void:
	var pivot: Node3D = player.get_node("CameraPivot")
	var looked := 0
	var behind := PackedStringArray()
	for block in terrain.scatter.objects:
		if block.kind != BOULDER or block.collider_height < 2.0 or terrain.get_slope_at(block.position) > 26.0:
			continue
		var downhill: Vector3 = terrain.get_cell_at(block.position).slope_direction
		downhill = Vector3(downhill.x, 0.0, downhill.z).normalized()
		player.global_position = block.position + downhill * (block.collider_radius + 0.5)
		player.global_position.y = terrain.get_height_at(player.global_position) + 0.1
		player.velocity = Vector3.ZERO
		player.rotation.y = atan2(-downhill.x, -downhill.z)
		pivot.snap_behind_player()
		for _f in range(20):
			await physics_frame
		# From the climber's shoulders to the camera, and from inside the block
		# (a ray that starts in a shape goes through it) the other way round
		var shoulders: Vector3 = player.global_position + Vector3(0.0, 1.45, 0.0)
		var sight := PhysicsRayQueryParameters3D.create(shoulders, pivot.global_position, _scatter_script.OBSTACLE_LAYER)
		var back := PhysicsRayQueryParameters3D.create(pivot.global_position, shoulders, _scatter_script.OBSTACLE_LAYER)
		var space := player.get_world_3d().direct_space_state
		if not space.intersect_ray(sight).is_empty() or not space.intersect_ray(back).is_empty():
			behind.append(str(block.position.round()))
		looked += 1
		if looked >= 15:
			break
	_expect(looked >= 5 and behind.is_empty(), "with a block at the climber's back the camera is not in it, nor behind it (%d blocks%s)" % [
		looked, "" if behind.is_empty() else ", wrong at " + ", ".join(behind)])


## A few steps on, less than what makes everything be drawn afresh at once, the
## rings lie round the camera again within a moment
func _check_rings_follow(terrain: Object, player: CharacterBody3D) -> void:
	var rings: Object = terrain.scatter.rings
	var camera := player.get_viewport().get_camera_3d()
	var on_route: Vector3 = terrain.corridor[terrain.corridor.size() / 2]
	var farthest := 0.0
	var walked := 0.0
	var stale := 0
	for step in range(5):
		player.global_position = on_route + Vector3(9.0 * step, 0.0, 0.0)
		player.global_position.y = terrain.get_height_at(player.global_position) + 0.1
		player.velocity = Vector3.ZERO
		var from := camera.global_position
		player.get_node("CameraPivot").snap_behind_player()
		for _f in range(12):
			await physics_frame
			await process_frame
		if step == 0:
			continue
		walked = maxf(walked, camera.global_position.distance_to(from))
		farthest = maxf(farthest, camera.global_position.distance_to(rings._focus))
		var drawn: Array[PackedInt32Array] = []
		for draw_set in rings.draw_sets:
			for ring in draw_set.rings:
				drawn.append(ring.cuts.duplicate())
		rings.focus_on(rings._focus)
		for draw_set in rings.draw_sets:
			for ring in draw_set.rings:
				if ring.cuts != drawn.pop_front():
					stale += 1
	_expect(walked < rings.RING_JUMP and farthest < 6.0 and stale == 0,
		"the rings follow the camera (%.1f m from its place at most, %d not up to date)" % [farthest, stale])


func _find_on_gentle_ground(terrain: Object, kind: int, min_size: float):
	for obj in terrain.scatter.objects:
		if obj.kind != kind or obj.size < min_size or obj.collider_radius <= 0.0:
			continue
		var cell: Object = terrain.get_cell_at(obj.position)
		if cell == null or cell.slope_angle > 14.0:
			continue
		# Nothing else in the way of the run-up
		var crowded := false
		for other in terrain.scatter.get_objects_near(obj.position, obj.collider_radius + 5.0):
			if other != obj and other.collider_radius > 0.0:
				crowded = true
				break
		if not crowded:
			return obj
	return null


# =============================================================================
# HARNESS
# =============================================================================

func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_scatter] ok: %s" % what)
	else:
		print("[test_scatter] FAILED: %s" % what)
		_failures.append(what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	if _failures.is_empty():
		print("[test_scatter] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_scatter] FAIL: %d of %d: %s" % [_failures.size(), _checks, "; ".join(_failures)])
		quit(1)
