extends SceneTree
## Headless checks for avalanches: the day's snowpack and bulletin (problems,
## danger, determinism), where the field says slopes can release, the flow
## physics (Voellmy runout, mass, the bed and debris carved into the
## terrain), the planning tools (bulletin, ATES, the reduction method), how
## dangerous a way over it is on skis and on foot; then, in a live descent at
## High danger: the last day's avalanches are on the mountain, natural releases
## near the climber and a serac fall run,
## a collapse gives warning, a slope releases under the climber, who is
## carried, pulls the airbag and comes out; a burial is dug out; a snow pit
## reads the snowpack; and a burial with the head under and no one digging
## ends the run.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_avalanche.gd
##
## A "-s" script is compiled before the autoloads exist, so project classes
## are reached with load() and autoloads through /root (see smoke_goal.gd).

const SNOW_FIRM := 0
const SNOW_PACKED := 2
const SNOW_POWDER := 3
## Slabs drawn to see what the field lets go
const SLAB_DRAWS := 60
## Natural avalanches start this close to the climber (AvalancheSystem.NATURAL_REACH)
const REACH := 400.0
## The field is worked out in squares of 64 m, near when their middle is near
const HALF_A_SQUARE := 46.0

var _enums: Node
var _locator: Node
var _state_manager: Node
var _main: Node
var _conditions_script: GDScript
var _field_script: GDScript
var _metrics_script: GDScript
var _reduction_script: GDScript
var _system_script: GDScript
var _failures: Array[String] = []
var _checks := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	_state_manager = root.get_node_or_null("/root/GameStateManager")
	if _enums == null or _locator == null or _state_manager == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	_conditions_script = load("res://src/systems/avalanche/avalanche_conditions.gd")
	_field_script = load("res://src/systems/avalanche/avalanche_field.gd")
	_metrics_script = load("res://src/systems/planning/route_metrics.gd")
	_reduction_script = load("res://src/systems/avalanche/reduction_method.gd")
	_system_script = load("res://src/systems/avalanche/avalanche_system.gd")
	_main = (load("res://src/scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_main)
	for _i in range(4):
		await process_frame

	_check_conditions()
	_check_reduction_method()
	_main._ensure_terrain_loaded("knife_edge")
	await process_frame
	var terrain: Object = _locator.get_service("TerrainService")
	_check_forest(terrain)
	_main._ensure_terrain_loaded("north_face")
	await process_frame
	_check_field(terrain)
	_check_planning(terrain)
	_check_risk(terrain)
	await _check_live(terrain)
	_finish("")


# =============================================================================
# THE DAY AND THE BULLETIN
# =============================================================================

func _check_conditions() -> void:
	var service: Object = _locator.get_service("AvalancheService")
	_expect(service != null, "the avalanche service runs from the start")
	var a: Object = service.generate("north_face", 1234)
	var b: Object = service.generate("north_face", 1234)
	_expect(a.headline == b.headline and a.danger == b.danger and a.problems.size() == b.problems.size(),
		"the same seed draws the same day")

	var low: Object = _day(0.0, 10.0, 270.0, false, -8.0)
	_expect(low.get_max_danger() == 1 and low.problems.is_empty(), "no new snow, little wind, a bonded pack, cold: Low danger")
	var storm: Object = _day(65.0, 20.0, 270.0, false, -8.0)
	_expect(_has_problem(storm, "Storm slab") and storm.get_max_danger() >= 3,
		"65 cm of new snow: a storm slab problem and at least Considerable (%s)" % storm.LEVEL_NAMES[storm.get_max_danger()])
	var windy: Object = _day(25.0, 60.0, 270.0, false, -8.0)
	var wind: Object = _problem(windy, "Wind slab")
	_expect(wind != null, "strong wind with snow to move: a wind slab problem")
	if wind != null:
		# Wind from the west loads the east-facing lee slopes (E is sector 2)
		_expect((wind.aspects >> 2) & 1 == 1 and (wind.aspects >> 6) & 1 == 0,
			"wind from the west loads the lee (east) slopes, not the windward ones (%s)" % wind.aspect_text())
	var weak: Object = _day(10.0, 10.0, 270.0, true, -8.0)
	_expect(_has_problem(weak, "Persistent slab") and _problem(weak, "Persistent slab").remote,
		"a buried weak layer: a persistent slab, remote triggering possible")
	var cold: Object = _day(0.0, 10.0, 270.0, false, -12.0)
	var warm: Object = _day(15.0, 10.0, 270.0, false, 4.0)
	_expect(not _has_problem(cold, "Wet loose"), "a cold day: no wet snow problem")
	_expect(_has_problem(warm, "Wet loose") and _problem(warm, "Wet loose").active_hours.x >= 10.0,
		"a warm day: wet loose snow in the afternoon")
	_expect(_problem(warm, "Wet loose") == null or _problem(warm, "Wet loose").aspects & 0b01111100 == _problem(warm, "Wet loose").aspects,
		"wet snow on the sunny aspects")
	_expect(storm.get_max_danger() > low.get_max_danger(), "more new snow, higher danger")

	# Many days: the levels a bulletin season sees
	var hist := [0, 0, 0, 0, 0, 0]
	for k in range(200):
		var day: Object = service.generate("storm_peak", 500 + k * 13)
		hist[day.get_max_danger()] += 1
	_expect(hist[1] > 10 and hist[2] > 10 and hist[3] > 10 and hist[4] > 0,
		"a stormy peak sees Low, Moderate, Considerable and High days (%s)" % str(hist.slice(1)))
	var high: Object = service.generate_with_danger("long_way_down", 4, 77)
	_expect(high.get_max_danger() == 4, "a High day can be asked for (developer shortcut)")
	_expect(high.headline.begins_with("High"), "the headline names the danger (%s)" % high.headline)
	_expect(high.get_snowpack_lines().size() == 4 and not high.get_advice().is_empty(), "the bulletin describes the snowpack and gives advice")

	# Compass: north is -z, east +x (as on the maps)
	_expect(_conditions_script.aspect_of(Vector2(0, -1)) == 0 and _conditions_script.aspect_of(Vector2(1, 0)) == 2 and _conditions_script.aspect_of(Vector2(0, 1)) == 4,
		"aspects read the map's compass (downhill to -z faces north)")


## A day with chosen weather (seeded otherwise), its problems rebuilt
func _day(new_snow: float, wind: float, wind_from: float, weak_layer: bool, temperature_offset: float) -> Object:
	var c: Object = _conditions_script.new()
	c.seed = 99
	c.elevation_range = Vector2(3700.0, 4100.0)
	c.band_edges = Vector2(3833.0, 3967.0)
	c.new_snow_cm = new_snow
	c.wind_kmh = wind
	c.wind_from = wind_from
	c.weak_layer = weak_layer
	c.weak_layer_kind = "facets above a crust" if weak_layer else ""
	c.weak_layer_depth = 0.7
	c.temperature_offset = temperature_offset
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	c._build_problems(rng)
	c._rate_danger()
	c._write_headline()
	return c


func _problem(c: Object, name: String) -> Object:
	for p in c.problems:
		if p.get_name() == name:
			return p
	return null


func _has_problem(c: Object, name: String) -> bool:
	return _problem(c, name) != null


func _check_reduction_method() -> void:
	var c: Object = _day(15.0, 50.0, 270.0, false, -8.0)  # Wind slab on the east side, loose snow in the shade
	var metrics: Object = _metrics_script.Result.new()
	metrics.start_elevation = 4100.0
	metrics.end_elevation = 3700.0
	metrics.avalanche_metres = 120.0
	metrics.avalanche_max_slope = 38.0
	metrics.avalanche_aspect_metres[4] = 120.0  # All of it facing south
	var lee: Object = _problem(c, "Wind slab")
	var lee_has_south: bool = lee != null and (lee.aspects >> 4) & 1 == 1
	var out: Dictionary = _reduction_script.evaluate(c, metrics)
	_expect(out.applies and float(out.rf1) == 2.0, "reduction method: steepest 38 deg divides by 2 (%s)" % out.text)
	if not lee_has_south:
		_expect(float(out.rf2) == 4.0, "a line off the bulletin's aspects divides by 4")
	metrics.avalanche_max_slope = 43.0
	metrics.avalanche_aspect_metres[4] = 0.0
	metrics.avalanche_aspect_metres[1] = 120.0  # Now on the loaded north-east slope
	var bad: Dictionary = _reduction_script.evaluate(c, metrics)
	_expect(float(bad.rf1) == 1.0 and float(bad.rf2) == 1.0 and not bad.acceptable,
		"a 43 deg slope on the loaded aspect: no reduction, not recommended (%s)" % bad.text)
	metrics.avalanche_metres = 0.0
	var none: Dictionary = _reduction_script.evaluate(c, metrics)
	_expect(not none.applies and none.acceptable, "a line without 30 deg slopes is outside the method")


# =============================================================================
# THE FIELD
# =============================================================================

func _check_forest(terrain: Object) -> void:
	var service: Object = _locator.get_service("AvalancheService")
	var day: Object = service.generate_with_danger("knife_edge", 3, 11)
	var field: Object = _field_script.build(terrain, day)
	# The same slopes with their trees and without: where the woods stand, the slopes
	# face other ways and lie lower than those above the treeline
	var open_sum := 0.0
	var wood_sum := 0.0
	var wood_n := 0
	for i in range(field.slope.size()):
		if field.snow[i] == 0 or field.slope[i] < 32.0 or field.slope[i] > 45.0 or field.forest[i] < 0.6:
			continue
		var trees: float = field.forest[i]
		field._rate_cell(i, 0.0)
		wood_sum += maxf(field.dry[i], field.wet[i])
		field.forest[i] = 0.0
		field._rate_cell(i, 0.0)
		open_sum += maxf(field.dry[i], field.wet[i])
		field.forest[i] = trees
		wood_n += 1
	_expect(wood_n >= 5, "there is steep forest on the beginner's mountain (%d places)" % wood_n)
	_expect(wood_sum < 0.5 * open_sum, "dense forest anchors the snowpack (%.2f with the trees, %.2f without)" % [wood_sum / maxi(wood_n, 1), open_sum / maxi(wood_n, 1)])


func _check_field(terrain: Object) -> void:
	var service: Object = _locator.get_service("AvalancheService")
	var day: Object = service.generate_with_danger("north_face", 4, 77)
	var field: Object = _field_script.build(terrain, day)
	_expect(field.start_cells.size() > 50, "a High day leaves many unstable start zones (%d)" % field.start_cells.size())
	var bad := 0
	for i in field.start_cells:
		if field.slope[i] < 30.0 or field.snow[i] == 0:
			bad += 1
	_expect(bad == 0, "start zones are snow slopes of 30 deg or more")
	var ground: Rect2 = terrain.get_ground_rect().grow(-20.0)
	_expect(Array(field.start_cells).all(func(i: int) -> bool: return ground.has_point(field.world_of(i))), "and none of them where the mapped mountain ends")
	var steep_rock := 0
	for i in range(field.slope.size()):
		if field.snow[i] == 0 and field.dry[i] > 0.0:
			steep_rock += 1
	_expect(steep_rock == 0, "rock, scree and bare ice do not release")
	var flat := 0
	for i in range(field.slope.size()):
		if field.slope[i] < 27.0 and field.dry[i] > 0.0:
			flat += 1
	_expect(flat == 0, "gentle slopes do not release")
	# The normal route keeps off the start zones
	var corridor: PackedVector3Array = terrain.corridor
	var exposed := 0
	for p in corridor:
		var i: int = field.index_of(Vector2(p.x, p.z))
		if field.dry[i] > 0.1:
			exposed += 1
	_expect(corridor.size() > 10 and float(exposed) / float(corridor.size()) < 0.1,
		"the normal route rarely crosses a start zone (%d of %d points)" % [exposed, corridor.size()])
	# Slabs: each spreads from its trigger over steep snow, crown above. A few
	# starts are patches of snow between rocks, too small for one. A slab's top
	# is always crown; where its sides are ragged they count as crown as well,
	# which now and then brings the mean of it down to the slab's
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var slabs := 0
	var without_trigger := 0
	var topless := 0
	var high_crowns := 0
	for _draw in range(SLAB_DRAWS):
		var trigger: int = field.pick_start(rng, 0.0)
		var area: PackedInt32Array = field.slab_area(trigger, 1200.0, 0.0)
		if not area.has(trigger):
			without_trigger += 1
		if area.size() < 10:
			continue
		slabs += 1
		var mean_y := 0.0
		var top := area[0]
		for i in area:
			mean_y += field.elevation[i]
			if field.elevation[i] > field.elevation[top]:
				top = i
		mean_y /= float(area.size())
		var crown: PackedInt32Array = field.crown_of(area)
		var crown_y := 0.0
		for i in crown:
			crown_y += field.elevation[i]
		crown_y /= float(maxi(crown.size(), 1))
		if not crown.has(top):
			topless += 1
		if crown_y > mean_y:
			high_crowns += 1
	_expect(without_trigger == 0 and slabs >= SLAB_DRAWS * 3 / 4, "a slab breaks around its trigger (%d of %d starts)" % [slabs, SLAB_DRAWS])
	_check_field_in_pieces(terrain, day, field)
	_expect(topless == 0 and high_crowns * 10 >= slabs * 9, "the crown is the slab's upper edge (above the middle of %d of %d slabs, %d without their top)" % [high_crowns, slabs, topless])


## The field is worked out in squares, those near the climber first and a little in
## every frame, and is the same as in one piece
func _check_field_in_pieces(terrain: Object, day: Object, whole: Object) -> void:
	var at := Vector2(terrain.start_position.x, terrain.start_position.z)
	var field: Object = _field_script.begin(terrain, day)
	_expect(field.start_cells.is_empty() and field.dry.size() == whole.dry.size(), "nothing of the field is worked out before it is asked for")
	var times: Array[int] = []
	var done := false
	while not done:
		var from := Time.get_ticks_usec()
		done = field.go_on(at, REACH, from + 1000)
		times.append(Time.get_ticks_usec() - from)
	times.sort()
	_expect(times.size() > 10 and times[int(times.size() * 0.9)] < 5000,
		"it holds no frame (%d slices, nine in ten under %.1f ms, the longest %.1f)" % [times.size(), times[int(times.size() * 0.9)] / 1000.0, times[-1] / 1000.0])
	var near := 0
	var other := 0
	for i in whole.start_cells:
		if whole.world_of(i).distance_to(at) < REACH - 100.0:
			near += 1
			if not field.start_cells.has(i) or field.dry[i] != whole.dry[i] or field.pack[i] != whole.pack[i]:
				other += 1
	_expect(near > 20 and other == 0 and field.start_cells.size() < whole.start_cells.size(),
		"round the climber it is the field of the whole mountain (%d of %d start zones, %d other)" % [field.start_cells.size(), whole.start_cells.size(), other])
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	var furthest := 0.0
	for _draw in range(200):
		furthest = maxf(furthest, whole.world_of(whole.pick_start_near(rng, 0.0, at, REACH)).distance_to(at))
	_expect(furthest > 100.0 and furthest <= REACH + HALF_A_SQUARE, "natural avalanches start in the climber's part of the mountain (%.0f m away at most)" % furthest)


# =============================================================================
# PLANNING
# =============================================================================

func _check_planning(terrain: Object) -> void:
	var survey: GDScript = load("res://src/systems/planning/route_survey.gd")
	var routes: Array = survey.survey(terrain)
	_expect(routes.size() >= 2, "the guidebook has lines to rate")
	if routes.size() >= 2:
		var normal: Object = routes[0].metrics
		var direct: Object = routes[1].metrics
		_expect(normal.ates <= 2, "the normal route is not Complex avalanche terrain (ATES %d)" % normal.ates)
		_expect(direct.ates >= normal.ates and direct.avalanche_metres >= normal.avalanche_metres,
			"the face direct has at least as much avalanche terrain (%d m vs %d m)" % [roundi(direct.avalanche_metres), roundi(normal.avalanche_metres)])
		_expect(_metrics_script.avalanche_line(direct).begins_with("Avalanche terrain:"), "route cards print the avalanche terrain (%s)" % _metrics_script.avalanche_line(direct))

	var screen: Control = load("res://src/ui/planning/planning_screen.gd").new()
	root.add_child(screen)
	await_frames_sync()
	screen._refresh_all()
	var bulletin: Node = screen.find_child("BulletinContent", true, false)
	_expect(bulletin != null and bulletin.get_child_count() > 6, "the planning screen has an avalanche bulletin tab")
	_expect(screen.find_child("SlopeToggle", true, false) != null, "the map has a slope-angle toggle")
	# Hidden, not freed: it still waits on services that register later
	screen.visible = false


func await_frames_sync() -> void:
	pass


## A slope is as dangerous on foot as on skis, and a long mountain as dangerous as
## the slopes a way over it crosses: to be thought about, and not certain death
func _check_risk(terrain: Object) -> void:
	var system: Object = _system_script.new()
	system._rng.seed = 5
	system.trigger_scale = 1000.0
	var released: Array[int] = []
	for speed: float in [12.0, 1.2]:
		var count := 0
		system._moved = speed / 60.0
		for _frame in range(roundi(500.0 / system._moved)):
			if system._happens(system.TRIGGER_PER_METRE, system.TRIGGER_STANDING, 1.0 / 60.0):
				count += 1
		released.append(count)
	system.free()
	_expect(released[0] > 100 and float(released[1]) / float(released[0]) > 0.8 and float(released[1]) / float(released[0]) < 1.5,
		"500 m of a slope at walking pace and at ten times the speed are about as likely to release it (%d and %d)" % [released[1], released[0]])

	var service: Object = _locator.get_service("AvalancheService")
	var risks: Array[float] = []
	for danger: int in [2, 4]:
		var field: Object = _field_script.build(terrain, service.generate_with_danger("north_face", danger, 77))
		for route: Object in (load("res://src/systems/planning/route_survey.gd") as GDScript).lines(terrain).slice(0, 2):
			var load := 0.0
			for i in range(1, route.line.size()):
				var cell: int = field.index_of(Vector2(route.line[i].x, route.line[i].z))
				load += pow(field.instability(cell, 0.0), 2.0) * route.line[i].distance_to(route.line[i - 1])
			risks.append(1.0 - exp(-_system_script.TRIGGER_PER_METRE * load))
	_expect(risks[2] < 0.03, "the normal route is hardly ever the one that slides (%.1f %% at High danger)" % (risks[2] * 100.0))
	_expect(risks[3] > risks[2] and risks[3] > risks[1] and risks[3] > 0.005 and risks[3] < 0.3,
		"the face direct is a risk that grows with the danger, not certain death (%.1f %% at Moderate, %.1f %% at High)" % [risks[1] * 100.0, risks[3] * 100.0])


# =============================================================================
# LIVE
# =============================================================================

func _check_live(terrain: Object) -> void:
	var states: Dictionary = _enums.GameState
	var db: Object = _locator.get_service("MountainDatabase")
	db.select_mountain("north_face", true)
	_state_manager.transition_to(int(states["MOUNTAIN_SELECT"]))
	await process_frame
	_state_manager.transition_to(int(states["LOADOUT_CONFIG"]))
	await process_frame
	_state_manager.transition_to(int(states["PLANNING"]))
	await process_frame
	var service: Object = _locator.get_service("AvalancheService")
	var conditions: Resource = (load("res://src/core/data/start_conditions.gd") as GDScript).create_moderate()
	conditions.mountain_id = "north_face"
	conditions.avalanche = service.generate_with_danger("north_face", 4, 77)
	var run: Object = _state_manager.start_run("north_face", conditions)
	_state_manager.transition_to(int(states["DESCENT"]))
	for _i in range(30):
		await process_frame
	var player: CharacterBody3D = _locator.get_service("PlayerController") as CharacterBody3D
	var system: Object = _locator.get_service("AvalancheSystem")
	_expect(system != null and system.active, "the avalanche system runs a descent with a bulletin")
	if system == null or not system.active:
		return
	var field: Object = system.field
	system.natural_scale = 0.0
	system.trigger_scale = 0.0
	Engine.time_scale = 4.0

	# --- The last day's avalanches are on the mountain: those nearest to the
	# climber at once, the others while the climber is on the way
	var recent: Array = system.find_children("RecentAvalanche*", "", false, false)
	_expect(recent.size() >= 1 and recent.size() <= system.RECENT_FIRST and not system._recent_places.is_empty(),
		"a High day: the last day's avalanches lie on the mountain (%d, and %d more further down)" % [recent.size(), system._recent_places.size()])
	_expect(system.to_save()["recent_places"] == system._recent_places, "those still to come are kept with a run that is put aside")
	_expect(terrain.modified, "their debris changed the terrain")
	_expect(not terrain.has_pending_meshes(), "and is drawn before the climber sets out")
	_expect(_deepest_old_debris(terrain) > 0.3, "old debris lies on the slopes")

	# In a browser the first ones are laid in slices behind the note
	var laid: Array[Array] = []
	var slices := 0
	var browser: GDScript = load("res://src/systems/web/browser_host.gd")
	for is_sliced: bool in [false, true]:
		terrain.undo_changes()
		browser.in_slices = is_sliced
		system._on_descent_ready()
		var changed: bool = terrain.modified
		while not system.lay_first(0):
			slices += 1
		laid.append([changed, terrain.grid.heights.duplicate(), system._recent_places.duplicate()])
	browser.in_slices = false
	_expect(laid[0][0] and not laid[1][0] and slices > 20, "they can be laid in slices (%d)" % slices)
	_expect(laid[0][1] == laid[1][1] and laid[0][2] == laid[1][2], "and are the same then")
	recent = system.find_children("RecentAvalanche*", "", false, false).filter(func(one: Node) -> bool: return not one.is_queued_for_deletion())
	system.natural_scale = 0.0
	system.trigger_scale = 0.0

	# Stand safe on the summit while the mountain moves
	_place(player, terrain, Vector2(terrain.start_position.x, terrain.start_position.z))
	for _f in range(3000):
		await physics_frame
		if system._recent_places.is_empty():
			break
	_expect(system._recent_places.is_empty() and system.find_children("RecentAvalanche*", "", false, false).size() > recent.size(),
		"the others come while the climber is on the way (%d)" % system.find_children("RecentAvalanche*", "", false, false).size())
	system.finish_recent_avalanches()
	terrain.flush_pending_meshes()
	_check_small_steps(terrain, system)
	# (what the checks below look for may lie anywhere on the mountain)
	while not field.go_on(Vector2(player.global_position.x, player.global_position.z), 100000.0, system.NEVER):
		pass

	# --- Flow physics on a slope away from the climber
	var rng := RandomNumberGenerator.new()
	rng.seed = 21
	# A path whose snow mostly stops on the mapped mountain (some run off it), deep
	# enough to bury the climber
	var flow: Object = null
	var burial_spot := Vector2.INF
	# (the day's dice have been thrown a different number of times in every run)
	system._rng.seed = 21
	# How far down the snow of one path runs depends on the steps in it: many together
	# are what an atlas gives
	var angles: Array[float] = []
	for _attempt in range(16):
		if flow != null and angles.size() >= 9:
			break
		var start: int = field.pick_start(rng, 0.0)
		var dice: int = system._rng.state
		var candidate: Object = system._build_flow(start, true, 120)
		if candidate == null:
			continue
		candidate.run_to_end(terrain, 0.05)
		angles.append(candidate.runout_angle())
		if flow == null and candidate.deposited_volume > 0.5 * (candidate.released_volume + candidate.entrained_volume) and _deepest_debris(terrain, candidate, 90.0).z > 1.2:
			# The same slab again, from the start, so heights can be compared
			system._rng.state = dice
			flow = system._build_flow(start, true, 120)
	_expect(flow != null and flow.positions.size() > 5, "a release builds a flow (%d parcels, %d m3)" % [flow.positions.size() if flow else 0, roundi(flow.released_volume) if flow else 0])
	if flow != null:
		var bed_point: Vector2 = flow.slab_points[0]
		var bed_before: float = terrain.get_height_at(Vector3(bed_point.x, 0, bed_point.y))
		var snowy: Array[Vector3] = []
		for point in flow.slab_points:
			var under: Object = terrain.get_cell_at(Vector3(point.x, 0, point.y))
			if under != null and under.surface_type <= SNOW_POWDER:
				snowy.append(under.position)
		flow.run_to_end(terrain, 0.05)
		_expect(flow.finished and flow.time < flow.MAX_TIME, "the snow comes to rest (%.0f s)" % flow.time)
		angles.sort()
		var usual := angles[angles.size() / 2]
		_expect(usual > 15.0 and usual < 40.0, "runout angles in the range avalanche atlases give (%.1f deg, of %d paths between %.1f and %.1f)" % [usual, angles.size(), angles[0], angles[-1]])
		_expect(flow.max_speed > 5.0 and flow.max_speed < 45.0, "speeds a slab reaches (%.1f m/s)" % flow.max_speed)
		_expect(absf(flow.deposited_volume + flow.lost_volume - flow.released_volume - flow.entrained_volume) < 0.01 * (flow.released_volume + flow.entrained_volume),
			"mass is kept: released + entrained = deposited + run off the map (%.0f + %.0f = %.0f + %.0f m3)" % [flow.released_volume, flow.entrained_volume, flow.deposited_volume, flow.lost_volume])
		_expect(flow.entrained_volume <= flow.released_volume * 1.01, "the track adds at most what released")
		var cracks := _shoot_cracks(terrain, system, flow)
		system._apply_terrain([flow])
		terrain.flush_pending_meshes()
		_check_cracks(terrain, system, cracks)
		var deepest := Vector2i.ZERO
		var deepest_depth := 0.0
		for key in flow.deposit:
			var d: float = flow.debris_depth(key)
			var at: Vector2 = flow.deposit_point(key)
			if not terrain.has_terrain_at(Vector3(at.x, 0, at.y)):
				continue
			if d > deepest_depth:
				deepest_depth = d
				deepest = key
		var bed_after: float = terrain.get_height_at(Vector3(bed_point.x, 0, bed_point.y))
		_expect(bed_before - bed_after > flow.slab_depth * 0.6, "the bed is lowered by the slab (%.2f m of %.2f)" % [bed_before - bed_after, flow.slab_depth])
		var deep_point: Vector2 = flow.deposit_point(deepest)
		if deepest_depth > 0.8:
			burial_spot = deep_point
		var deep_cell: Object = terrain.get_cell_at(Vector3(deep_point.x, 0, deep_point.y))
		_expect(deepest_depth > 0.5 and deep_cell != null and deep_cell.debris_depth > 0.4, "debris piles up where it stopped (%.1f m)" % deepest_depth)
		_expect(deep_cell != null and deep_cell.surface_type == SNOW_PACKED, "the debris is hard, packed snow")
		# All over the slab, but where its own debris came to rest
		var bare_bed := 0
		var firm_bed := 0
		for place in snowy:
			var cell: Object = terrain.get_cell_at(place)
			if cell.debris_depth > 0.0:
				continue
			bare_bed += 1
			if cell.avalanche_bed and cell.surface_type == SNOW_FIRM:
				firm_bed += 1
		_expect(bare_bed * 2 > flow.slab_points.size() and firm_bed == bare_bed, "the bed is the old, firm surface (%d of %d places, %d in the slab)" % [firm_bed, bare_bed, flow.slab_points.size()])
		_expect(not terrain.has_pending_meshes(), "terrain meshes rebuilt")

		# --- A burial in that debris: dug out stroke by stroke
		_expect(deepest_depth > 0.8, "deep enough to be buried in (%.1f m)" % deepest_depth)
		if deepest_depth > 0.8:
			_place(player, terrain, deep_point)
			system._rng.seed = 5
			system._catch(flow)
			system.burial_depth = 0.6
			system.air_pocket = false
			system._bury()
			_expect(system.is_buried() and system.burial_depth >= 0.5, "buried with the head under (%.2f m)" % system.burial_depth)
			_expect(player.current_state == _enums.PlayerMovementState["CAUGHT"] and player.held_by == system, "the debris holds the climber")
			_expect(not run.get_incidents_by_type("avalanche_burial").is_empty(), "the burial is in the run's history")
			var strokes := 0
			while system.is_buried() and strokes < 100:
				system.dig_stroke()
				strokes += 1
			_expect(not system.is_buried() and player.held_by == null, "dug out after %d strokes" % strokes)
			_expect(strokes > 10, "digging out of 60 cm of debris takes work")
			_expect(player.current_state != _enums.PlayerMovementState["CAUGHT"], "standing again")
			for _f in range(10):
				await physics_frame

	_check_ground_ahead(terrain, player)
	await _check_free_when_it_settles(terrain, system, player)
	_check_trauma(terrain, system, run, player.global_position)

	# --- Natural releases and a serac fall
	_place(player, terrain, Vector2(terrain.start_position.x, terrain.start_position.z))
	var released := []
	var on_release := func(f): released.append(f)
	system.avalanche_released.connect(on_release)
	system.natural_scale = 300.0
	for _f in range(600):
		await physics_frame
		if not released.is_empty():
			break
	system.natural_scale = 0.0
	_expect(not released.is_empty() and released[0].natural, "the snowpack lets go on its own at High danger")
	if not released.is_empty():
		_expect(released[0].origin.distance_to(player.global_position) < REACH + 100.0, "within sight and hearing of the climber (%.0f m)" % released[0].origin.distance_to(player.global_position))
	if not field.icefall_cells.is_empty():
		var serac: Object = system.release_serac(field.icefall_cells[0])
		_expect(serac != null and serac.kind == 3, "an icefall sheds a serac")
	for _f in range(3000):
		await physics_frame
		if not system.is_running():
			break
	_expect(not system.is_running(), "the avalanches come to rest")
	_expect(not system.is_caught(), "the summit stays out of their way")
	system.avalanche_released.disconnect(on_release)

	# --- Warning signs
	var sign_cell := -1
	for i in range(field.pack.size()):
		if field.pack[i] > 0.25 and field.slope[i] < 25.0 and field.snow[i] == 1:
			sign_cell = i
			break
	if sign_cell >= 0:
		_place(player, terrain, field.world_of(sign_cell))
		var before_signs: int = run.get_decisions_by_type("whumpf").size() + run.get_decisions_by_type("shooting_cracks").size()
		system.warning(sign_cell)
		var after_signs: int = run.get_decisions_by_type("whumpf").size() + run.get_decisions_by_type("shooting_cracks").size()
		_expect(after_signs == before_signs + 1, "a collapse or shooting cracks give warning")
		for _f in range(3000):
			await physics_frame
			if not system.is_running():
				break
		if system.is_caught():
			await _wait_free(system, run)

	# --- Snow pit
	var pit_cell := -1
	for i in range(field.slope.size()):
		if field.snow[i] == 1 and field.slope[i] < 12.0 and field.pack[i] > 0.0:
			pit_cell = i
			break
	if pit_cell >= 0 and _state_manager.is_run_active():
		_place(player, terrain, field.world_of(pit_cell))
		player.gear_state.add_item(_gear_item(_enums.GearType["SHOVEL_PROBE"], 1.0, 0.95))
		for _f in range(10):
			await physics_frame
		system.start_pit()
		_expect(system.pit_timer > 0.0, "with a shovel, the climber digs a pit")
		for _f in range(900):
			await physics_frame
			if system.pit_timer < 0.0:
				break
		var pits: Array = run.get_decisions_by_type("snow_pit")
		_expect(not pits.is_empty() and str(pits[0].get("details", {}).get("result", "")).begins_with("ECT"),
			"an extended column test reads the snowpack (%s)" % (str(pits[0].get("details", {}).get("result", "")) if not pits.is_empty() else "none"))
		player.gear_state.remove_item(_enums.GearType["SHOVEL_PROBE"])
		system.start_pit()
		_expect(system.pit_timer < 0.0, "without a shovel there is no pit")

	# --- A slope releases under the climber: caught, the airbag, out again
	var slope_cell := -1
	var best := 0.0
	for i in field.start_cells:
		var v: float = field.instability(i, 0.0)
		if field.slope[i] > 32.0 and field.slope[i] < 40.0 and v > best:
			best = v
			slope_cell = i
	_expect(slope_cell >= 0, "a loaded slope to stand on")
	if slope_cell >= 0 and _state_manager.is_run_active():
		player.gear_state.add_item(_gear_item(_enums.GearType["AIRBAG"], 1.0, 2.6))
		_place(player, terrain, field.world_of(slope_cell))
		for _f in range(5):
			await physics_frame
		var triggered := false
		system.trigger_scale = 2000.0
		for _f in range(900):
			await physics_frame
			if system.is_caught() or not run.get_incidents_by_type("avalanche_triggered").is_empty():
				triggered = true
				break
		system.trigger_scale = 0.0
		if not system.is_caught() and not triggered:
			# The hazard did not fire in time: release it by hand
			system.release(field.index_of(Vector2(player.global_position.x, player.global_position.z)), false)
		_expect(not run.get_incidents_by_type("avalanche_triggered").is_empty(), "the climber's weight releases the slope")
		_expect(system.is_caught(), "standing on the slab that broke, the climber goes with it")
		# No tree in the way of this ride: a climber dead of injuries cannot run
		# out of air afterwards
		system._trauma_cooldown = 1000.0
		var y0: float = player.global_position.y
		_expect(player.current_state == _enums.PlayerMovementState["CAUGHT"], "caught: the movement state says so")
		Input.action_press("slide_initiate")
		await physics_frame
		await physics_frame
		Input.action_release("slide_initiate")
		await physics_frame
		_expect(system.airbag_deployed, "Space in the first seconds pulls the airbag")
		await physics_frame
		_expect(run.travel_mode == 4, "carried by the snow counts as out of control (mode %d)" % run.travel_mode)
		var carried := 0.0
		for _f in range(120):
			await physics_frame
			carried = maxf(carried, y0 - player.global_position.y)
		_expect(carried > 3.0, "the snow carries the climber down (%.0f m)" % carried)
		var final_depth: float = await _wait_free(system, run)
		_expect(final_depth < 1.0, "the airbag keeps the climber near the surface (%.2f m)" % final_depth)
		_expect(not run.get_incidents_by_type("avalanche_caught").is_empty(), "being caught is in the run's history")

	# --- Head under, no one digging: the air runs out
	if _state_manager.is_run_active():
		if burial_spot != Vector2.INF and flow != null:
			_place(player, terrain, burial_spot)
			system._catch(flow)
			system.burial_depth = 0.7
			system.air_pocket = false
			system._bury()
			# In case the debris here is shallower than asked
			system.burial_depth = 0.7
			Engine.time_scale = 8.0
			for _f in range(4000):
				await physics_frame
				if run.is_complete:
					break
			_expect(run.is_complete and run.outcome == _enums.ResolutionType["FATALITY"] and run.end_cause.contains("avalanche"),
				"buried with the head under and no one digging: the air runs out (%s)" % run.end_cause)
	Engine.time_scale = 1.0

	# --- Without a bulletin the system stays out of the way (tests and tools)
	if _state_manager.is_run_active():
		_state_manager.complete_run(_enums.ResolutionType["CLEAN_RETURN"], "test")
	await process_frame
	_state_manager.transition_to(int(states["POST_GAME"]))
	await process_frame
	_state_manager.transition_to(int(states["PLANNING"]))
	await process_frame
	var plain: Resource = (load("res://src/core/data/start_conditions.gd") as GDScript).create_moderate()
	plain.mountain_id = "north_face"
	_state_manager.start_run("north_face", plain)
	_state_manager.transition_to(int(states["DESCENT"]))
	for _i in range(30):
		await process_frame
	_expect(not system.active, "a run without a bulletin has no avalanches")
	_expect(not terrain.modified, "and starts on a fresh mountain")


## Cracks across the slab, across the ground its debris will lie on, and on
## the summit, out of its way (the system's dice are left as they were)
func _shoot_cracks(terrain: Object, system: Object, flow: Object) -> PackedVector3Array:
	var runout := Vector2.ZERO
	var deepest := 0.0
	for key in flow.deposit:
		var at: Vector2 = flow.deposit_point(key)
		if flow.debris_depth(key) > deepest and terrain.has_terrain_at(Vector3(at.x, 0, at.y)):
			deepest = flow.debris_depth(key)
			runout = at
	var dice: int = system._rng.state
	for spot in [flow.slab_points[0], runout, Vector2(terrain.start_position.x, terrain.start_position.z)]:
		system._spawn_cracks(Vector3(spot.x, 0, spot.y))
	system._rng.state = dice
	return _crack_pieces(system)


## The avalanche has run: cracks go with the snow they were in
func _check_cracks(terrain: Object, system: Object, before: PackedVector3Array) -> void:
	var hanging := 0
	var buried := 0
	for i in range(0, before.size(), 2):
		var gap := _crack_gap(terrain, before, i)
		if gap.y > 0.1:
			hanging += 1
		elif gap.x < 0.0:
			buried += 1
	_expect(hanging > 0 and buried > 0, "an avalanche takes snow with cracks in it, and buries some (%d and %d of %d pieces)" % [hanging, buried, before.size() / 2])
	var now := _crack_pieces(system)
	_expect(now.size() / 2 == before.size() / 2 - hanging - buried and not now.is_empty(), "those cracks are gone, the others are still there (%d pieces)" % (now.size() / 2))
	var lowest := INF
	var highest := -INF
	for i in range(0, now.size(), 2):
		var gap := _crack_gap(terrain, now, i)
		lowest = minf(lowest, gap.x)
		highest = maxf(highest, gap.y)
	_expect(lowest > 0.0 and highest < 0.05, "and lie on the snow (%.2f to %.2f m above it)" % [lowest, highest])


## How far above the ground the ends of a piece of crack are (lower, higher)
func _crack_gap(terrain: Object, pieces: PackedVector3Array, i: int) -> Vector2:
	var a: float = pieces[i].y - terrain.get_height_at(pieces[i])
	var b: float = pieces[i + 1].y - terrain.get_height_at(pieces[i + 1])
	return Vector2(minf(a, b), maxf(a, b))


## Both ends of every piece of crack drawn on the mountain, as it is drawn
## (two triangles a piece)
func _crack_pieces(system: Object) -> PackedVector3Array:
	var ends := PackedVector3Array()
	for node in system.get_children():
		if not (node is MeshInstance3D) or node.is_queued_for_deletion() or node.mesh == null:
			continue
		var verts: PackedVector3Array = node.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for i in range(0, verts.size(), 6):
			ends.append((verts[i] + verts[i + 5]) * 0.5)
			ends.append((verts[i + 1] + verts[i + 2]) * 0.5)
	return ends


## The snow slams the climber into what stands in its way, by name, and carries
## them past what is out of reach and over what it covers
func _check_trauma(terrain: Object, system: Object, run: Object, climber: Vector3) -> void:
	var tree: Object = null
	var stone: Object = null
	# There may be none near the climber: then further down the line
	var places := PackedVector3Array([climber])
	for k in range(4, 10):
		places.append(terrain.corridor[terrain.corridor.size() * k / 11])
	for place in places:
		if tree != null and stone != null:
			break
		# (small boulders are known where the ground has its detail)
		terrain.ensure_area(place, 120.0)
		for obj in terrain.scatter.get_objects_near(place, 250.0):
			var alone := true
			for other in terrain.scatter.get_objects_near(obj.position, 6.0):
				alone = alone and (other == obj or other.collider_radius <= 0.0)
			if not alone:
				continue
			if tree == null and obj.get_kind_name() == "conifer" and obj.size > 5.0:
				tree = obj
			elif stone == null and obj.get_kind_name() == "boulder" and obj.collider_radius > 0.0 and obj.size < 1.2:
				stone = obj
	_expect(tree != null and stone != null, "a lone tree and a small boulder to be carried into")
	if tree == null or stone == null:
		return
	var before: int = run.get_incidents_by_type("injury").size()
	system._check_trauma(tree.position + Vector3(tree.collider_radius + 1.2, 0.0, 0.0), 9.0)
	system._check_trauma(stone.position, 9.0)
	_expect(run.get_incidents_by_type("injury").size() == before, "past a tree, and over a boulder under the snow, nothing happens")
	system._check_trauma(tree.position + Vector3(tree.collider_radius + 0.3, 0.0, 0.0), 9.0)
	var hits: Array = run.get_incidents_by_type("injury")
	_expect(hits.size() == before + 1 and str(hits[hits.size() - 1].get("details", {}).get("cause", "")) == "conifer", "into a tree hurts")
	run.body_state.injuries.clear()


## Where a slide's debris lies deepest on ground no steeper than this: x, z and
## the depth in the vector's z. The mean of a point and its neighbours, because
## debris is smoothed before it goes onto the mountain
func _deepest_debris(terrain: Object, flow: Object, steepest: float) -> Vector3:
	var best := Vector3.ZERO
	for key in flow.deposit:
		var at: Vector2 = flow.deposit_point(key)
		var cell: Object = terrain.get_cell_at(Vector3(at.x, 0, at.y))
		if cell == null or cell.slope_angle > steepest:
			continue
		var depth := 0.0
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				depth += flow.debris_depth(key + Vector2i(dx, dz)) / 9.0
		if depth > best.z and _has_room(terrain, at):
			best = Vector3(at.x, at.y, depth)
	return best


## Can the climber stand here, with no tree or boulder in the place, and not at the
## camp, where the run would end?
func _has_room(terrain: Object, at: Vector2) -> bool:
	if at.distance_to(Vector2(terrain.goal_position.x, terrain.goal_position.z)) < terrain.goal_radius + 5.0:
		return false
	for obj in terrain.scatter.get_objects_near(Vector3(at.x, 0.0, at.y), 4.0):
		if obj.collider_radius > 0.0 and obj.distance_to(at) < obj.collider_radius + 0.6:
			return false
	return true


## Out of the slide, but where its debris comes to rest: the climber is lifted
## onto it, and stays there
func _check_free_when_it_settles(terrain: Object, system: Object, player: CharacterBody3D) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var spot := Vector2.INF
	var flow: Object = null
	var deepest := 0.0
	for _attempt in range(16):
		flow = system._build_flow(system.field.pick_start(rng, 0.0), true, 120)
		if flow == null:
			continue
		flow.run_to_end(terrain, 0.05)
		var found := _deepest_debris(terrain, flow, 30.0)
		deepest = found.z
		spot = Vector2(found.x, found.y)
		if deepest > 1.0:
			break
	_expect(deepest > 1.0, "a slide that comes to rest on gentle ground (%.1f m deep)" % deepest)
	_place(player, terrain, spot)
	player.change_state(_enums.PlayerMovementState["STANDING"])
	for _f in range(5):
		await physics_frame
	var before: float = terrain.get_height_at(player.global_position)
	system._finish_flow(flow)
	terrain.flush_pending_meshes()
	var rose: float = terrain.get_height_at(player.global_position) - before
	var lowest := INF
	var falls := false
	for _f in range(60):
		await physics_frame
		lowest = minf(lowest, player.global_position.y - terrain.get_height_at(player.global_position))
		falls = falls or player.current_state == _enums.PlayerMovementState["FALLING"]
	_expect(rose > 0.5 and lowest > -0.1 and not falls,
		"debris that settles where the climber stands lifts them onto it (%.1f m up, %.2f m over the snow at least)" % [rose, lowest])


## An avalanche becomes part of the ground in small steps: all that takes long, the
## reading of the ground under it above all, is done before it is laid there
func _check_small_steps(terrain: Object, system: Object) -> void:
	var chunk_script: GDScript = load("res://src/systems/terrain/terrain_chunk.gd")
	var read: int = chunk_script.Stage.SURFACES
	var count: int = terrain.corridor.size()
	var settled: int = system._settled.size()
	var laid: Object = null
	# Touched chunks nobody had read when the last look was taken at them, one step
	# before the ground changed
	var touched: Array = []
	var unread := 0
	var saved: Dictionary = {}
	for k in range(2, 10):
		var place: Vector3 = terrain.corridor[count * k / 11]
		system._recent_places = PackedVector2Array([Vector2(place.x, place.z)])
		laid = null
		touched = []
		while not system._recent_places.is_empty():
			var flow: Object = system._recent_flow
			var edit: Object = system._edits.get(flow.id) if flow != null else null
			if edit != null:
				if touched.is_empty():
					# (as on a mountain where the climber has not come this far)
					touched = terrain.chunks_round(edit.deltas.keys())
					for coords in touched:
						terrain.chunks[coords].go_back_to(chunk_script.Stage.NOTHING)
				unread = touched.filter(func(coords: Vector2i) -> bool: return terrain.chunks[coords].stage < read).size()
			system._place_next_recent(Time.get_ticks_usec() + 1, false)
			if system._recent_is_laid:
				laid = flow
				saved = system.to_save()
		if laid != null and touched.size() > 3:
			break
	_expect(laid != null and touched.size() > 3 and unread <= 1,
		"the ground is read before an avalanche is laid on it, not in the same moment (%d chunks, %d of them unread just before)" % [touched.size(), unread])
	_expect(laid != null and saved["recent_places"].is_empty() and saved["settled"].size() == system._settled.size() and system._settled.size() > settled,
		"a run put aside in between has it on the mountain, and not once more to come")
	terrain.flush_pending_meshes()

	# The same for one that ran before the climber's eyes
	var rng := RandomNumberGenerator.new()
	rng.seed = 8
	var flow: Object = null
	for _attempt in range(16):
		flow = system._build_flow(system.field.pick_start(rng, 0.0), true, 120)
		if flow != null and flow.slab_points.size() > 40:
			break
	flow.run_to_end(terrain, 0.05)
	settled = system._settled.size()
	system.flows.assign([flow])
	system._step_flows(1.0 / 60.0)
	var waits: bool = not system.flows.is_empty()
	for _step in range(2000):
		if system.flows.is_empty():
			break
		system._step_flows(1.0 / 60.0)
	_expect(waits and system.flows.is_empty() and system._settled.size() == settled + 1, "nor does the snow that has just come to rest hold up the picture")
	terrain.flush_pending_meshes()

	# What the climber could set off is known before anything further down the mountain
	var known: Object = system.field
	system.field = known.get_script().begin(terrain, system.conditions)
	system._recent_places = PackedVector2Array([Vector2(terrain.goal_position.x, terrain.goal_position.z)])
	# (Physics frames that follow a long picture in one go share the work of one)
	var times := 0
	for _tick in range(8):
		var before := [system.field._tile, system.field._row, system.field._known.count(1)]
		system._physics_process(1.0 / 60.0)
		times += int(before != [system.field._tile, system.field._row, system.field._known.count(1)])
	_expect(times == 1, "after a long picture the snow is not read on in every physics frame there is to catch up (%d of 8)" % times)
	while system._recent_dice == null and not system._recent_places.is_empty():
		system._worked_in = -1
		system._physics_process(1.0 / 60.0)
	_expect(system._was_at.is_finite() and system.field._next_tile(system._was_at, system.NEAR_REACH) < 0, "the snow round the climber is read first")
	system._recent_places.clear()
	system._recent_dice = null
	system._recent_start = -1
	system._recent_flow = null
	system.field = known

	# A run that ends while one is being looked for
	system._recent_places = PackedVector2Array([Vector2(terrain.start_position.x, terrain.start_position.z)])
	while system._recent_dice == null and not system._recent_places.is_empty():
		system._place_next_recent(Time.get_ticks_usec() + 1, false)
	var busy: bool = system._recent_dice != null
	var conditions: Object = system.conditions
	var field: Object = system.field
	system._reset()
	_expect(busy and system._recent_dice == null and system._recent_tries == 0 and system._recent_start < 0, "leaves nothing to the next one")
	system.conditions = conditions
	system.field = field
	system.active = true


## Wait until the climber is out of the snow (or the run ends); returns the
## deepest burial seen at the end
func _wait_free(system: Object, run: Object) -> float:
	var depth := 0.0
	for _f in range(6000):
		await physics_frame
		if system.is_buried():
			depth = system.burial_depth
			# Dig out so the test can go on
			system.dig_stroke()
		if not system.is_caught() or run.is_complete:
			break
	return depth


func _gear_item(type: int, condition: float, weight: float) -> Object:
	var gear_state: GDScript = load("res://src/core/data/gear_state.gd")
	return gear_state.GearItem.new(type, condition, weight)


## The ground a big avalanche leaves is worked out over many frames. A climber who
## comes to a part of it in the meantime gets that part first: on the old collider
## they would be inside the mountain when the new one comes
func _check_ground_ahead(terrain: Object, player: CharacterBody3D) -> void:
	var middle := Vector2(terrain.corridor[terrain.corridor.size() / 2].x, terrain.corridor[terrain.corridor.size() / 2].z)
	_place(player, terrain, Vector2(terrain.start_position.x, terrain.start_position.z))
	terrain.edit_heights(middle, 70.0, func(_p: Vector2) -> float: return 0.02, "Test", true)
	while terrain._pending_edits.size() > 4:
		terrain._process(0.0)
	var waiting: Array = terrain._pending_meshes.keys()
	# (The first of them: nothing that is still to be worked out lies in it)
	var ahead: Vector2i = waiting[0]
	var corner: Vector3 = terrain.chunks[ahead].world_origin
	_place(player, terrain, Vector2(corner.x, corner.z) + Vector2.ONE * 32.0)
	terrain._process(0.0)
	_expect(waiting.size() > 1 and terrain.has_pending_meshes() and not terrain._pending_meshes.has(ahead), "ground the climber comes to does not wait for the rest of an edit")
	terrain.flush_pending_meshes()


func _place(player: CharacterBody3D, terrain: Object, p: Vector2) -> void:
	player.global_position = Vector3(p.x, terrain.get_height_at(Vector3(p.x, 0, p.y)) + 0.3, p.y)
	player.velocity = Vector3.ZERO


func _deepest_old_debris(terrain: Object) -> float:
	var deepest := 0.0
	for depth: float in terrain.grid.debris.values():
		deepest = maxf(deepest, depth)
	return deepest


# =============================================================================
# HARNESS
# =============================================================================

func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_avalanche] ok: %s" % what)
	else:
		print("[test_avalanche] FAILED: %s" % what)
		_failures.append(what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	Engine.time_scale = 1.0
	if _failures.is_empty():
		print("[test_avalanche] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_avalanche] FAIL: %d of %d: %s" % [_failures.size(), _checks, "; ".join(_failures)])
		quit(1)
