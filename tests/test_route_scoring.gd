extends SceneTree
## Headless checks for route grading, guidebook survey and route scoring:
## AlpineGrade bands, RouteMetrics on real terrain (book times, abseils),
## RouteSurvey's lines on every mountain, RouteScorer on synthetic runs
## (outcome, style, pace, plan, travel modes, full route, retreat) and the
## logbook; the guidebook and the map made while the game goes on, and the window
## on the map (MapPane, MapStrip). Each check says the rule it encodes.
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_route_scoring.gd
##
## A "-s" script is compiled before the autoloads exist, so project classes
## are reached with load() and autoloads through /root (see smoke_goal.gd).

const MOUNTAINS := ["knife_edge", "north_face", "the_couloir", "storm_peak", "long_way_down"]

## The normal route can be walked and ridden all the way: its steepest sustained
## piece, and its middle slope (degrees)
const WALKABLE_PIECE := 34.0
const WALKABLE_ROUTE := 27.0

var _enums: Node
var _locator: Node
var _main: Node
var _grade: GDScript
var _metrics: GDScript
var _survey: GDScript
var _scorer: GDScript
var _run_script: GDScript
var _conditions_script: GDScript
var _gear_script: GDScript
var _db_script: GDScript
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
	_grade = load("res://src/systems/planning/alpine_grade.gd")
	_metrics = load("res://src/systems/planning/route_metrics.gd")
	_survey = load("res://src/systems/planning/route_survey.gd")
	_scorer = load("res://src/systems/planning/route_scorer.gd")
	_run_script = load("res://src/core/data/run_context.gd")
	_conditions_script = load("res://src/core/data/start_conditions.gd")
	_gear_script = load("res://src/core/data/gear_state.gd")
	_db_script = load("res://src/data/mountain_database.gd")

	_check_grade_scale()

	var packed: PackedScene = load("res://src/scenes/main.tscn")
	_main = packed.instantiate()
	root.add_child(_main)
	for _i in range(4):
		await process_frame

	for id in MOUNTAINS:
		_main._ensure_terrain_loaded(id)
		await process_frame
		_check_high_camp(id)
		_check_survey(id)

	_main._ensure_terrain_loaded("long_way_down")
	await process_frame
	await _check_drawing()
	_check_scoring()
	_check_length()
	_check_map()
	await _check_window()
	_check_logbook()
	_finish("")


# =============================================================================
# GRADE SCALE
# =============================================================================

func _check_grade_scale() -> void:
	_expect(_grade.grade_name(_grade.grade_value(22.0, 0.0, 0, 0.0, 0.0)) == "F",
		"easy ground under 25 deg is F")
	_expect(_grade.grade_name(_grade.grade_value(33.0, 0.0, 0, 0.0, 0.0)).begins_with("PD"),
		"a 33 deg snow slope is PD (%s)" % _grade.grade_name(_grade.grade_value(33.0, 0.0, 0, 0.0, 0.0)))
	_expect(_grade.grade_name(_grade.grade_value(42.0, 0.0, 0, 0.0, 0.0)).begins_with("AD"),
		"42 deg sustained is AD (%s)" % _grade.grade_name(_grade.grade_value(42.0, 0.0, 0, 0.0, 0.0)))
	_expect(_grade.grade_name(_grade.grade_value(50.0, 0.0, 0, 0.0, 0.0)).begins_with("D"),
		"50 deg is D (%s)" % _grade.grade_name(_grade.grade_value(50.0, 0.0, 0, 0.0, 0.0)))
	_expect(_grade.grade_name(_grade.grade_value(80.0, 0.0, 0, 0.0, 0.0)).begins_with("ED"),
		"80 deg is ED (%s)" % _grade.grade_name(_grade.grade_value(80.0, 0.0, 0, 0.0, 0.0)))

	var previous := -1.0
	var monotonic := true
	for slope in range(20, 86, 2):
		var v: float = _grade.slope_index(float(slope))
		if v < previous:
			monotonic = false
		previous = v
	_expect(monotonic, "grade never drops as the slope steepens")

	var easy_rappel: float = _grade.grade_value(26.0, 0.0, 1, 0.0, 0.0)
	_expect(easy_rappel >= 5.0, "a line that needs an abseil is at least AD- (%s)" % _grade.grade_name(easy_rappel))
	_expect(_grade.grade_value(38.0, 0.0, 0, 0.5, 0.0) > _grade.grade_value(38.0, 0.0, 0, 0.0, 0.0),
		"exposure raises the grade")
	_expect(_grade.grade_value(38.0, 150.0, 0, 0.0, 0.0) > _grade.grade_value(38.0, 10.0, 0, 0.0, 0.0),
		"a long steep face grades harder than one steep move")
	_expect(_grade.grade_value(38.0, 0.0, 0, 0.0, 80.0) > _grade.grade_value(38.0, 0.0, 0, 0.0, 0.0),
		"steep ice grades harder than snow at the same angle")
	_expect(_grade.commitment(60.0) == "I" and _grade.commitment(150.0) == "II" and _grade.commitment(600.0) == "IV",
		"commitment grade follows the book time (I < 2 h, II < 4 h, IV < 12 h)")


# =============================================================================
# SURVEY AND BOOK TIMES
# =============================================================================

## Nobody pitches a tent on a boulder. The place is asked for as the map asks for
## it, while there is nobody near for whom the ground there would have been made
func _check_high_camp(id: String) -> void:
	var terrain: Object = _locator.get_service("TerrainService")
	var high_camp: GDScript = load("res://src/systems/high_camp.gd")
	var camp: Vector3 = high_camp.place_on(terrain)
	terrain.ensure_area(camp, 40.0)
	var in_the_way := 0
	for object: Object in terrain.scatter.get_objects_near(camp, high_camp.PAD_RADIUS):
		if object.collider_radius > 0.0:
			in_the_way += 1
	_expect(in_the_way == 0, "%s: the high camp stands on free ground (%d things in the way)" % [id, in_the_way])


func _check_survey(id: String) -> void:
	var terrain: Object = _locator.get_service("TerrainService")
	_survey.clear_cache()
	var routes: Array = _survey.survey(terrain)
	_expect(routes.size() >= 2, "%s: the guidebook has at least two lines (%d)" % [id, routes.size()])
	if routes.is_empty():
		return
	var normal = routes[0]
	_expect(normal.name == "Normal Route", "%s: the first line is the normal route" % id)
	_expect(normal.metrics.rappels == 0, "%s: the normal route needs no abseil" % id)
	var easiest := true
	for route in routes:
		if route.metrics.grade_value + 0.001 < normal.metrics.grade_value:
			easiest = false
	_expect(easiest, "%s: the normal route is the easiest line (%s)" % [id, normal.metrics.grade])
	_expect(normal.metrics.sustained_slope <= WALKABLE_PIECE and normal.metrics.median_slope <= WALKABLE_ROUTE,
		"%s: the normal route stays walkable (%.1f deg sustained, %.1f in the middle)" % [id, normal.metrics.sustained_slope, normal.metrics.median_slope])

	var climbed = _survey.match_climb(normal.get_ascent_line(), routes)
	_expect(climbed == normal, "%s: a climb up the normal route is called that (%s)" % [id, climbed.name if climbed != null else "none"])

	# What a plan begins with
	var proposed: PackedVector3Array = _survey.normal_waypoints(terrain)
	var apart := 0.0
	for i in range(mini(proposed.size(), normal.waypoints.size())):
		apart = maxf(apart, Vector2(proposed[i].x - normal.waypoints[i].x, proposed[i].z - normal.waypoints[i].z).length())
	_expect(proposed.size() > 2 and proposed.size() == normal.waypoints.size() and apart < 0.1,
		"%s: a plan begins with the normal route (%d waypoints, the book has %d)" % [id, proposed.size(), normal.waypoints.size()])
	var conditions: GDScript = load("res://src/core/data/start_conditions.gd")
	var mountain: Object = _locator.get_service("MountainDatabase").get_mountain(id)
	var home: float = conditions.arrival_hour(conditions.climb_option(conditions.DEFAULT_CLIMB), mountain) + normal.metrics.minutes / 60.0
	_expect(home < 18.0, "%s: after a steady climb the normal route ends before dark (%.2f h)" % [id, home])

	# The turnaround of a full route by it, with the pack one has at first
	var pack: Object = load("res://src/core/data/gear_state.gd").create_standard_loadout()
	var options := {"has_crampons": pack.has_crampons(), "weight_modifier": pack.get_weight_modifier(), "rope_length": pack.get_rope_length()}
	var day: Object = conditions.create_for_day(conditions.DEFAULT_CLIMB, conditions.DEFAULT_WEATHER, mountain)
	day.apply_route_mode(_enums.RouteMode["FULL_ROUTE"])
	var on_top: float = day.time_of_day + _metrics.measure(normal.get_ascent_line(), terrain, options).minutes / 60.0
	var down: float = _metrics.measure(normal.line, terrain, options).minutes
	var latest: float = load("res://src/ui/planning/planning_screen.gd").turnaround_hour(day.calculate_sunset(), down)
	_expect(latest > on_top + 0.5 and latest + down / 60.0 < day.calculate_sunset() - 1.0,
		"%s: a full route leaves time to spare before the turnaround (on top %.2f h, turnaround %.2f h, down %.2f h)" % [id, on_top, latest, latest + down / 60.0])

	var names := {}
	for route in routes:
		var m = route.metrics
		_expect(route.line.size() >= 2 and not route.name.is_empty(), "%s: %s has a line and a name" % [id, route.name])
		_expect(not names.has(route.name), "%s: line names are unique (%s)" % [id, route.name])
		names[route.name] = true
		_expect(not m.pitches.is_empty(), "%s: %s has a pitch topo" % [id, route.name])
		# Book pace: between a slow crawl and a jog, in game time
		var pace: float = m.length / maxf(m.minutes * 60.0, 1.0)
		_expect(pace > 0.02 and pace < 0.4, "%s: %s book pace is plausible (%.3f m/s game, %s)" % [id, route.name, pace, _metrics.format_minutes(m.minutes)])
		var pitch_minutes := 0.0
		for pitch in m.pitches:
			pitch_minutes += pitch.minutes
		_expect(absf(pitch_minutes - m.minutes) < 0.5, "%s: %s pitch times add up to the book time" % [id, route.name])
		var up = route.get_ascent_metrics(terrain)
		if not up.ascent_blocked:
			# (metre for metre: the climb is only the part above the high camp)
			_expect(up.length < m.length * 0.6 and up.minutes / up.length > m.minutes / m.length, "%s: %s takes longer up than down (%.0f m in %s, %.0f m in %s)" % [
				id, route.name, up.length, _metrics.format_minutes(up.minutes), m.length, _metrics.format_minutes(m.minutes)])

	for i in range(routes.size()):
		for j in range(i + 1, routes.size()):
			_expect(not _survey.is_same_line(routes[j].line, routes[i].line), "%s: %s and %s are distinct lines (%d%% shared)" % [
				id, routes[i].name, routes[j].name, roundi(100.0 * _survey.share_near(routes[j].line, routes[i].line, _survey.SAME_WITHIN))])

	if id == "long_way_down":
		var any_rappel := false
		for route in routes:
			if route.metrics.rappels > 0:
				any_rappel = true
		_expect(any_rappel, "long_way_down: some line abseils the cliff bands")


## The guidebook is drawn while the game goes on: in slices, with the same lines
## as in one piece; it is there again after a day whose changes were taken back,
## and a new one is drawn for ground that lies there otherwise
func _check_drawing() -> void:
	var terrain: Object = _locator.get_service("TerrainService")
	var lines := func() -> Array:
		return _survey.lines(terrain).map(func(route: Object) -> PackedVector3Array: return route.line)
	_survey.clear_cache()
	_expect(not _survey.is_drawn(terrain) and _survey.lines(terrain).is_empty(), "no line is there before it is drawn")
	_survey.survey(terrain)
	var whole: Array = lines.call()
	_survey.clear_cache()
	var times: Array[int] = []
	var done := false
	while not done:
		var from := Time.get_ticks_usec()
		done = _survey.go_on(terrain, from + 4000)
		times.append(Time.get_ticks_usec() - from)
	_expect(lines.call() == whole, "drawn in %d slices, the lines are the same" % times.size())
	_check_slices("the guidebook", times)

	# By itself, once the mountain is there (whoever asks gets what there is)
	_survey.clear_cache()
	var surveyor: Node = (load("res://src/systems/planning/route_surveyor.gd") as GDScript).of(terrain)
	var frames := 0
	while not _survey.is_drawn(terrain) and frames < 5000:
		await process_frame
		frames += 1
	_expect(_survey.is_drawn(terrain) and frames > 10 and lines.call() == whole, "the surveyor draws it while the game goes on (%d frames)" % frames)
	await process_frame
	_expect(not surveyor.is_processing(), "and rests when it is done")
	_check_makes_way(surveyor, terrain)

	var drawn: Object = _survey._drawing
	var at: Vector3 = terrain.corridor[terrain.corridor.size() / 2]
	terrain.edit_heights(Vector2(at.x, at.z), 12.0, func(_p: Vector2) -> float: return -2.0, "Test")
	_expect(_survey.is_drawn(terrain), "an avalanche does not rub the guidebook out")
	terrain.undo_changes()
	_expect(_survey.is_drawn(terrain) and _survey._drawing == drawn, "nor does a new day on the same mountain")


## On the way down the surveyor has what the ground ahead leaves of a frame
func _check_makes_way(surveyor: Node, terrain: Object) -> void:
	var states: Node = root.get_node("/root/GameStateManager")
	var was: int = states.current_state
	var printer: Object = surveyor._printer
	var counting := GDScript.new()
	counting.source_code = "extends \"res://src/systems/terrain/topo_map_generator.gd\"\nvar left := []\nfunc go_on(_terrain: TerrainService, until_usec: int) -> bool:\n\tleft.append(until_usec - Time.get_ticks_usec())\n\treturn false\n"
	counting.reload()
	surveyor._printer = counting.new()
	states.current_state = _enums.GameState["DESCENT"]
	for busy: int in [surveyor.RIDING_BUDGET_USEC, 0, 1000]:
		terrain.busy_usec = busy
		surveyor._process(0.016)
	var left: Array = surveyor._printer.left
	_expect(left.size() == 2 and left[0] > 1000 and left[1] <= surveyor.RIDING_BUDGET_USEC - 1000,
		"on the way down it takes what the ground ahead leaves of its time, if that is worth it (%s us)" % [left])
	left.clear()
	terrain.busy_usec = 5 * surveyor.RIDING_BUDGET_USEC
	for _frame in range(10):
		surveyor._process(0.016)
	_expect(left.size() == 5 and left.min() > 1000, "and has a turn in every other frame where that leaves nothing (%d of 10)" % left.size())
	terrain.busy_usec = 0
	states.current_state = was
	surveyor._printer = printer


## Work that is done a little in every frame. (One slice in ten may be longer: the
## machine that runs the tests has other things to do as well)
func _check_slices(what: String, times: Array[int]) -> void:
	var sorted := times.duplicate()
	sorted.sort()
	_expect(times.size() >= 10 and sorted[int(times.size() * 0.9)] < 10000,
		"%s holds no frame (%d slices, nine in ten under %.1f ms, the longest %.1f)" % [what, times.size(), sorted[int(times.size() * 0.9)] / 1000.0, sorted[-1] / 1000.0])


# =============================================================================
# THE MAP
# =============================================================================

## The printed map of the longest mountain: in slices, in its true shape, and
## showing what is there
func _check_map() -> void:
	var terrain: Object = _locator.get_service("TerrainService")
	var printer: Object = (load("res://src/systems/terrain/topo_map_generator.gd") as GDScript).new()
	# (intervals of its own, so that it is printed anew)
	printer.minor_contour_interval = 20.0
	printer.major_contour_interval = 100.0
	var times: Array[int] = []
	var done := false
	while not done:
		var from := Time.get_ticks_usec()
		done = printer.go_on(terrain, from + 4000)
		times.append(Time.get_ticks_usec() - from)
	_check_slices("the map", times)
	var map: Object = printer.get_terrain_map(terrain)
	var extent: Vector2 = map.extent()
	_expect(extent.y > extent.x * 4.0 and map.paper.get_size() == map.sample_count
		and is_equal_approx(extent.x / map.sample_count.x, extent.y / map.sample_count.y),
		"it keeps the shape of the mountain: %d x %d m on %d x %d pixels" % [extent.x, extent.y, map.sample_count.x, map.sample_count.y])

	# Contours lie at their heights
	var astray := 0
	var looked := 0
	for bold: bool in [false, true]:
		var pairs: PackedVector2Array = map.major_lines if bold else map.minor_lines
		for i in range(0, pairs.size(), 97):
			var height: float = terrain.get_height_at(Vector3(pairs[i].x, 0.0, pairs[i].y))
			var interval := 100.0 if bold else 20.0
			looked += 1
			if absf(height - roundf(height / interval) * interval) > 3.0:
				astray += 1
	_expect(looked > 200 and astray * 20 < looked, "contour lines lie at their heights (%d of %d do not)" % [astray, looked])
	var badly_numbered := 0
	for label: Vector3 in map.labels:
		if fmod(label.z, 100.0) > 0.01:
			badly_numbered += 1
	_expect(map.labels.size() > 10 and badly_numbered == 0, "bold lines have their numbers (%d)" % map.labels.size())

	# No cliff is left out, and the slope classes are those of the ground
	var overview: Object = terrain.overview
	var missing := 0
	for node in range(overview.size()):
		if overview.steepest[node] >= 70.0 and overview.glacier[node] == 0:
			var at: Vector3 = overview.position_of(node)
			if map.hazards.get_pixelv(_pixel_of(map, at)).a < 0.5:
				missing += 1
	_expect(missing == 0, "every cliff is on the map (%d missing)" % missing)
	var wrong := 0
	var steep := 0
	for k in range(400):
		var pixel := Vector2i(posmod(k * 7919, map.sample_count.x - 8) + 4, posmod(k * 104729, map.sample_count.y - 8) + 4)
		var corner: Vector2 = map.bounds_min + Vector2(pixel) * 4.0
		var height := func(x: int, z: int) -> float: return terrain.get_height_at(Vector3(corner.x + x * 4.0, 0.0, corner.y + z * 4.0))
		var east: float = (height.call(2, 0) + height.call(2, 1) - height.call(-1, 0) - height.call(-1, 1)) / 24.0
		var south: float = (height.call(0, 2) + height.call(1, 2) - height.call(0, -1) - height.call(1, -1)) / 24.0
		var angle := rad_to_deg(atan(Vector2(east, south).length()))
		var colour := Color(0, 0, 0, 0)
		for band: Dictionary in printer.SLOPE_CLASSES:
			if angle >= float(band["min"]):
				colour = band["color"]
		if colour.a > 0.0:
			steep += 1
		var printed: Color = map.slopes.get_pixelv(pixel)
		if (printed.a > 0.0) != (colour.a > 0.0) or (colour.a > 0.0 and absf(printed.r - colour.r) + absf(printed.g - colour.g) + absf(printed.b - colour.b) > 0.05):
			wrong += 1
	_expect(steep > 100 and wrong <= 4, "slope classes are those of the ground: nothing under 30, yellow from 30, violet from 45 (%d of 400 wrong, %d steep)" % [wrong, steep])

	# Snow that comes down while it is printed is not on it: half of it would be
	var printing: Object = printer.get_script().Printing.new()
	printing.begin(printer, terrain)
	printing.step(Time.get_ticks_usec() + 1000)
	var far_down: Vector3 = terrain.corridor[terrain.corridor.size() * 9 / 10]
	terrain.edit_heights(Vector2(far_down.x, far_down.z), 40.0, func(_p: Vector2) -> float: return -15.0, "Test")
	printing.step(printer.NEVER)
	_expect(printing.is_done() and printing.map.minor_lines == map.minor_lines and printing.map.major_lines == map.major_lines,
		"it shows the ground as it was when its printing began")
	terrain.undo_changes()


func _pixel_of(map: Object, at: Vector3) -> Vector2i:
	return Vector2i((Vector2(at.x, at.z) - map.bounds_min) / 4.0)


## The window on it: a metre is as long down the mountain as across, the whole
## length can be reached with the mouse, the keys and the strip, and what is drawn
## lies where it should
func _check_window() -> void:
	var terrain: Object = _locator.get_service("TerrainService")
	var pane: Control = (load("res://src/ui/planning/topo_map_display.gd") as GDScript).new()
	var strip: Control = pane.make_strip()
	var frame := Control.new()
	pane.size = Vector2(1310, 920)
	strip.size = Vector2(200, 912)
	root.add_child(frame)
	frame.add_child(pane)
	frame.add_child(strip)
	for _i in range(300):
		if pane.map_data != null:
			break
		await process_frame
	_expect(pane.map_data != null, "the plan shows the map when it is printed")
	if pane.map_data == null:
		return
	var start := Vector2(terrain.start_position.x, terrain.start_position.z)
	var camp := Vector2(terrain.goal_position.x, terrain.goal_position.z)
	var origin: Vector2 = pane.world_to_map(start)
	_expect(Rect2(Vector2.ZERO, pane.size).has_point(origin), "it opens at the summit (%s)" % origin)
	var across: Vector2 = pane.world_to_map(start + Vector2(100, 0)) - origin
	var along: Vector2 = pane.world_to_map(start + Vector2(0, 100)) - origin
	_expect(is_equal_approx(across.x, along.y) and across.x > 80.0, "100 m are as long down the mountain as across it (%.0f and %.0f pixels)" % [across.x, along.y])
	_expect(pane.map_to_world(pane.world_to_map(camp)).distance_to(camp) < 0.01, "a place on the map leads back to the place on the mountain")
	_expect(absf(pane.world_to_map(pane.world_bounds_min).x) < 1.0 and absf(pane.world_to_map(pane.world_bounds_max).x - pane.size.x) < 1.0, "the width of the mountain fills the window")
	_expect(not Rect2(Vector2.ZERO, pane.size).has_point(pane.world_to_map(camp)), "its length does not")

	# The wheel goes along it, and stops at its end (north is up, wherever the camp is)
	var is_north := camp.y < start.y
	var turn := InputEventMouseButton.new()
	turn.button_index = MOUSE_BUTTON_WHEEL_UP if is_north else MOUSE_BUTTON_WHEEL_DOWN
	turn.pressed = true
	turn.position = pane.size * 0.5
	for _i in range(60):
		pane._gui_input(turn)
	var beyond: float = pane.world_bounds_min.y - pane.get_view().position.y if is_north else pane.get_view().end.y - pane.world_bounds_max.y
	_expect(Rect2(Vector2.ZERO, pane.size).has_point(pane.world_to_map(camp)) and absf(beyond) < 1.0,
		"the wheel moves the window along to the camp and no further")
	# (Ctrl and the wheel look closer, at what is under the mouse)
	turn.ctrl_pressed = true
	turn.button_index = MOUSE_BUTTON_WHEEL_UP
	turn.position = pane.size * 0.5 + Vector2(120, -80)
	var under: Vector2 = pane.map_to_world(turn.position)
	var before: float = pane.zoom
	pane._gui_input(turn)
	_expect(pane.zoom > before * 1.05 and pane.map_to_world(turn.position).distance_to(under) < 0.1, "with Ctrl it looks closer, at the place under the mouse")
	turn.button_index = MOUSE_BUTTON_WHEEL_DOWN
	for _i in range(60):
		pane._gui_input(turn)
	var whole := Rect2(Vector2.ZERO, pane.size).grow(1.0)
	_expect(whole.has_point(pane.world_to_map(pane.world_bounds_min)) and whole.has_point(pane.world_to_map(pane.world_bounds_max)), "and from far away it shows the whole mountain")

	# The strip has the whole of it, in the same shape
	pane.fit_length(pane.VIEW_LENGTH)
	pane.centre_on(start)
	var rect: Rect2 = strip.get_map_rect()
	var extent: Vector2 = pane.world_bounds_max - pane.world_bounds_min
	_expect(absf(rect.size.y / rect.size.x - extent.y / extent.x) < 0.01 and strip.size.y - rect.size.y < 1.0, "the strip shows the whole mountain in its shape (%s)" % rect.size)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = strip.world_to_map(start.lerp(camp, 0.5))
	strip._gui_input(press)
	_expect(absf(pane.middle.y - (start.y + camp.y) * 0.5) < 2.0, "a click on it moves the window there")
	# And without a mouse
	strip.grab_focus()
	var stood: float = pane.middle.y
	var onward := "ui_up" if is_north else "ui_down"
	Input.action_press(onward)
	for _i in range(20):
		await process_frame
	Input.action_release(onward)
	_expect(strip.has_focus() and absf(pane.middle.y - camp.y) < absf(stood - camp.y) - 5.0,
		"with the focus on it, %s moves the window on to the camp (%.0f m)" % [onward, absf(pane.middle.y - stood)])
	frame.queue_free()
	await process_frame


# =============================================================================
# SCORING
# =============================================================================

func _make_run(path: PackedVector3Array, outcome: int, book_minutes: float) -> Object:
	var conditions: Object = _conditions_script.create_moderate()
	conditions.mountain_id = "long_way_down"
	conditions.knowledge_level = _enums.KnowledgeLevel["FAMILIAR"]
	var run: Object = _run_script.create_new_run("long_way_down", conditions)
	run.path_history = path
	var modes := PackedByteArray()
	modes.resize(path.size())
	modes.fill(0)
	run.path_modes = modes
	run.game_time_elapsed = book_minutes / 60.0
	run.current_time = 12.0 + run.game_time_elapsed
	run.is_complete = true
	run.outcome = outcome
	run.set_meta("planned_route", path)
	return run


func _dense(line: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in range(line.size() - 1):
		var a: Vector3 = line[i]
		var b: Vector3 = line[i + 1]
		var steps := maxi(1, int(ceil(a.distance_to(b) / 1.5)))
		for k in range(steps):
			out.append(a.lerp(b, float(k) / float(steps)))
	out.append(line[line.size() - 1])
	return out


func _check_scoring() -> void:
	var terrain: Object = _locator.get_service("TerrainService")
	var routes: Array = _survey.survey(terrain)
	var outcomes: Dictionary = _enums.ResolutionType
	var normal = routes[0]
	var path := _dense(normal.line)
	# The scorer's book time is for this pack (weight, rope, crampons)
	var probe: Object = _scorer.score_run(_make_run(path, outcomes["CLEAN_RETURN"], 60.0), terrain, routes)
	var book: float = probe.book_minutes
	_expect(book >= normal.metrics.minutes, "a full pack is no faster than the guidebook's party (%s vs %s)" % [_metrics.format_minutes(book), _metrics.format_minutes(normal.metrics.minutes)])

	var clean: Object = _scorer.score_run(_make_run(path, outcomes["CLEAN_RETURN"], book), terrain, routes)
	_expect(clean.total > 0, "a clean return on the normal route scores (%d)" % clean.total)
	_expect(clean.route_name == "Normal Route", "the scorer recognises the guidebook line followed (%s)" % clean.route_name)
	_expect(clean.grade == normal.metrics.grade, "the travelled line grades like the book (%s vs %s)" % [clean.grade, normal.metrics.grade])
	_expect(absf(clean.pace_factor - 1.0) < 0.06, "book pace scores even pace (x%.2f)" % clean.pace_factor)
	_expect(clean.plan_share > 0.95, "following the plan is on plan (%d%%)" % roundi(clean.plan_share * 100.0))
	_expect(clean.style_label == "Clean", "no incidents is clean style")

	var dead: Object = _scorer.score_run(_make_run(path, outcomes["FATALITY"], book), terrain, routes)
	_expect(dead.total == 0, "not coming home scores nothing (%d)" % dead.total)
	var hurt: Object = _scorer.score_run(_make_run(path, outcomes["INJURED_RETURN"], book), terrain, routes)
	_expect(hurt.total < clean.total and hurt.total > 0, "an injured return scores less than a clean one (%d < %d)" % [hurt.total, clean.total])

	# The weather window gone in (chosen at the hut): a harder one counts for
	# more, for a route brought home
	_expect(is_equal_approx(clean.weather_factor, 1.0) and clean.weather_id == "", "conditions built by hand earn no weather bonus")
	var settled_run: Object = _make_run(path, outcomes["CLEAN_RETURN"], book)
	settled_run.start_conditions.apply_weather_window("settled")
	var settled: Object = _scorer.score_run(settled_run, terrain, routes)
	_expect(settled.total == clean.total and settled.weather_id == "settled", "a settled day is the yardstick (%d = %d)" % [settled.total, clean.total])
	var front_run: Object = _make_run(path, outcomes["CLEAN_RETURN"], book)
	front_run.start_conditions.apply_weather_window("front")
	var front: Object = _scorer.score_run(front_run, terrain, routes)
	var front_factor: float = _conditions_script.weather_option("front")["score"]
	_expect(is_equal_approx(front.weather_factor, front_factor) and absi(front.total - roundi(clean.total * front_factor)) <= 1,
		"the same line with a front coming in counts x%.2f (%d vs %d)" % [front_factor, front.total, clean.total])
	var weather_lines := 0
	for line in front.lines:
		if str(line["label"]).begins_with("Weather:"):
			weather_lines += 1
	_expect(weather_lines == 1, "and the logbook says why")
	var storm_run: Object = _make_run(path, outcomes["FATALITY"], book)
	storm_run.start_conditions.apply_weather_window("storm")
	var lost: Object = _scorer.score_run(storm_run, terrain, routes)
	_expect(lost.total == 0 and is_equal_approx(lost.weather_factor, 1.0), "going out in a storm and not coming home earns nothing")
	_expect(front.to_dict().get("weather") == "front", "the logbook entry records the window")

	var fast: Object = _scorer.score_run(_make_run(path, outcomes["CLEAN_RETURN"], book * 0.6), terrain, routes)
	var slow: Object = _scorer.score_run(_make_run(path, outcomes["CLEAN_RETURN"], book * 2.0), terrain, routes)
	_expect(fast.pace_factor > 1.0 and slow.pace_factor < 1.0, "beating the book pays, dawdling costs (x%.2f / x%.2f)" % [fast.pace_factor, slow.pace_factor])
	_expect(_scorer.pace_factor(1.0, 1000.0) <= _scorer.PACE_MAX and _scorer.pace_factor(1000.0, 1.0) >= _scorer.PACE_MIN, "pace is bounded")

	var scrappy_run: Object = _make_run(path, outcomes["CLEAN_RETURN"], book)
	# (so many for every 800 m of the way)
	for _k in range(roundi(normal.metrics.length / _scorer.STYLE_LENGTH)):
		scrappy_run.incidents.append({"type": "slide_from_slip"})
		scrappy_run.incidents.append({"type": "slide_from_slip"})
		scrappy_run.incidents.append({"type": "fall_started"})
	var scrappy: Object = _scorer.score_run(scrappy_run, terrain, routes)
	_expect(scrappy.style_factor < 0.8 and scrappy.total < clean.total, "slides and a fall cost style (x%.2f, %s)" % [scrappy.style_factor, scrappy.style_label])

	var off_plan_run: Object = _make_run(path, outcomes["CLEAN_RETURN"], book)
	if routes.size() > 1:
		off_plan_run.set_meta("planned_route", routes[routes.size() - 1].line)
		var off_plan: Object = _scorer.score_run(off_plan_run, terrain, routes)
		_expect(off_plan.plan_factor < clean.plan_factor, "leaving the planned line costs (x%.2f < x%.2f)" % [off_plan.plan_factor, clean.plan_factor])

	# A hard line: harder grade, more points (clean, at book pace)
	var hardest = routes[0]
	for route in routes:
		if route.metrics.grade_value > hardest.metrics.grade_value:
			hardest = route
	if hardest != normal:
		var hard_run: Object = _make_run(_dense(hardest.line), outcomes["CLEAN_RETURN"], hardest.metrics.minutes)
		var rappels := 0
		for pitch in hardest.metrics.pitches:
			rappels += pitch.rappels
		for _r in range(rappels):
			hard_run.decisions.append({"type": "rappel_complete", "game_time": 0.1})
		var hard: Object = _scorer.score_run(hard_run, terrain, routes)
		_expect(hard.total > clean.total, "the harder line (%s) scores more than the normal route (%d > %d)" % [hard.grade, hard.total, clean.total])

	# Out of control: falling down ground earns no difficulty
	var adrift_run: Object = _make_run(_dense(hardest.line), outcomes["CLEAN_RETURN"], hardest.metrics.minutes)
	var adrift_modes := PackedByteArray()
	adrift_modes.resize(adrift_run.path_history.size())
	adrift_modes.fill(_metrics.MODE_ADRIFT)
	adrift_run.path_modes = adrift_modes
	var adrift: Object = _scorer.score_run(adrift_run, terrain, routes)
	_expect(adrift.grade_value < 0.5, "a line covered out of control grades as nothing (%.2f)" % adrift.grade_value)

	# Teleports are not travel
	var jump := PackedVector3Array([path[0], path[path.size() - 1]])
	var teleport: Object = _scorer.score_run(_make_run(jump, outcomes["CLEAN_RETURN"], book), terrain, routes)
	_expect(teleport.route_name.is_empty() and teleport.grade_value < 0.5, "a teleport is no line (%s, %.2f)" % [teleport.route_name, teleport.grade_value])

	# Full route: up the normal route, down it again
	var up_path := _dense(normal.get_ascent_line())
	var full_path := up_path.duplicate()
	full_path.append_array(path)
	var up_probe_run: Object = _make_run(up_path, outcomes["CLEAN_RETURN"], 60.0)
	var up_book: float = _scorer.score_run(up_probe_run, terrain, routes).book_minutes
	var full_run: Object = _make_run(full_path, outcomes["CLEAN_RETURN"], up_book + book)
	full_run.route_mode = _enums.RouteMode["FULL_ROUTE"]
	full_run.summit_reached = true
	full_run.summit_path_index = up_path.size() - 1
	full_run.summit_time = up_book / 60.0
	full_run.set_meta("planned_ascent", up_path)
	var full: Object = _scorer.score_run(full_run, terrain, routes)
	_expect(full.total > clean.total, "up and down scores more than down alone (%d > %d)" % [full.total, clean.total])
	_expect(full.ascent_route_name == "Normal Route" and full.route_name == "Normal Route", "both legs are recognised (%s / %s)" % [full.ascent_route_name, full.route_name])
	_expect(absf(full.pace_factor - 1.0) < 0.06, "both legs at book pace is even pace (x%.2f)" % full.pace_factor)

	var retreat_run: Object = _make_run(up_path.slice(0, up_path.size() / 2), outcomes["CLEAN_RETURN"], up_book * 0.6)
	retreat_run.route_mode = _enums.RouteMode["FULL_ROUTE"]
	var retreat: Object = _scorer.score_run(retreat_run, terrain, routes)
	_expect(retreat.retreated and retreat.total < clean.total, "turning back short of the summit keeps a fraction (%d)" % retreat.total)


## A long route is worth its length and is not punished for it
func _check_length() -> void:
	_expect(_scorer.line_points(1.0, 1350.0) > _scorer.line_points(1.0, 950.0) * 1.2,
		"1350 m of mountain earn more than 950 m (%.0f and %.0f points)" % [_scorer.line_points(1.0, 1350.0), _scorer.line_points(1.0, 950.0)])
	# The same small slips every so many metres, on a short way and on one that is
	# five times as long
	var styles: Array[float] = []
	for times: int in [1, 5]:
		var run: Object = _run_script.new()
		for _k in range(2 * times):
			run.incidents.append({"type": "slide_upset"})
		var score: Object = _scorer.RouteScore.new()
		_scorer._score_style(run, score, 800.0 * times)
		styles.append(score.style_factor)
	_expect(styles[0] < 1.0 and is_equal_approx(styles[0], styles[1]), "as clean a style over five times the way is as good a style (x%.2f and x%.2f)" % styles)

	# The card in the hand begins where the climber is: a long line has more pitches
	# than there is room for on it
	var card: GDScript = load("res://src/ui/planning/route_card.gd")
	var metrics: Object = _survey.lines(_locator.get_service("TerrainService"))[0].metrics
	var middle: int = metrics.pitches.size() / 2
	var altitude: float = (metrics.pitches[middle].start_elevation + metrics.pitches[middle].end_elevation) * 0.5
	var listed := []
	for options: Dictionary in [{"max_pitches": 5}, {"max_pitches": 5, "altitude": altitude}]:
		var box := VBoxContainer.new()
		card.fill(box, "A line", metrics, options)
		listed.append(box.get_children().filter(func(row: Node) -> bool: return row is Label and row.text.contains(".  ")).map(func(row: Node) -> int: return int(row.text)))
		box.free()
	_expect(listed[0] == [1, 2, 3, 4, 5], "at the hut the route card begins with the first pitch (%s)" % [listed[0]])
	_expect(listed[1].size() == 5 and absi(listed[1][0] - middle - 1) <= 3, "half way down with the pitch there (%s of %d, at %d m)" % [listed[1], metrics.pitches.size(), roundi(altitude)])

	# The climber's own card is measured before the way begins, not when the map comes
	# out; and it is there in a run that was put aside, which keeps no measurements
	var terrain: Object = _locator.get_service("TerrainService")
	var book: Object = _survey.lines(terrain)[0]
	var run: Object = _make_run(book.line, _enums.ResolutionType["CLEAN_RETURN"], 300.0)
	card.get_ready(run, terrain)
	var measured: Object = run.get_meta("plan_measured_descent", RefCounted.new())
	var page: Dictionary = card.for_run(run, terrain)
	_expect(page.get("metrics") == measured and page["title"] == book.name, "the card for a run is measured before it is looked at (%s)" % page.get("title"))
	var later: Dictionary = card.for_run(_run_script.from_save(run.to_save()), terrain)
	_expect(later.get("metrics") != null and later["title"] == book.name, "and is whole in a run that is picked up again")


# =============================================================================
# LOGBOOK AND UNLOCK
# =============================================================================

func _check_logbook() -> void:
	var progress: Object = _db_script.MountainProgress.new()
	var first: bool = progress.record_score({"total": 200, "mode": 0, "grade": "F"})
	var lower: bool = progress.record_score({"total": 150, "mode": 0, "grade": "F"})
	var full: bool = progress.record_score({"total": 500, "mode": 1, "grade": "PD"})
	_expect(first and not lower and progress.best_score == 200, "the best descent score is kept (%d)" % progress.best_score)
	_expect(full and progress.best_full_score == 500 and progress.best_score == 200, "full routes keep their own best")
	_expect(progress.logbook.size() == 3 and int(progress.logbook[0]["total"]) == 500, "the logbook lists the newest entry first")
	var restored: Object = _db_script.MountainProgress.from_dict(JSON.parse_string(JSON.stringify(progress.to_dict())))
	_expect(restored.best_score == 200 and restored.best_full_score == 500 and restored.logbook.size() == 3, "scores and logbook survive a save")
	for _k in range(40):
		progress.record_score({"total": 1, "mode": 0})
	_expect(progress.logbook.size() == _db_script.LOGBOOK_SIZE, "the logbook keeps the last %d entries" % _db_script.LOGBOOK_SIZE)

	var db: Object = _locator.get_service("MountainDatabase")
	var saved = db.progress.get("long_way_down")
	var saved_override: bool = db.full_route_override
	db.full_route_override = false
	db.progress["long_way_down"] = _db_script.MountainProgress.new()
	_expect(not db.is_full_route_unlocked(), "the full route is locked before the final mountain")
	_expect(not db.set_route_mode(_enums.RouteMode["FULL_ROUTE"]) and db.get_route_mode() == _enums.RouteMode["DESCENT"], "a locked full route cannot be chosen")
	db.progress["long_way_down"].best_outcome = _enums.ResolutionType["INJURED_RETURN"]
	_expect(db.is_full_route_unlocked(), "coming down The Long Way Down unlocks the full route")
	_expect(db.set_route_mode(_enums.RouteMode["FULL_ROUTE"]) and db.get_route_mode() == _enums.RouteMode["FULL_ROUTE"], "an unlocked full route can be chosen")
	db.set_route_mode(_enums.RouteMode["DESCENT"])
	if saved != null:
		db.progress["long_way_down"] = saved
	else:
		db.progress.erase("long_way_down")
	db.full_route_override = saved_override


# =============================================================================
# HARNESS
# =============================================================================

func _expect(condition: bool, what: String) -> void:
	_checks += 1
	if condition:
		print("[test_route_scoring] ok: %s" % what)
	else:
		print("[test_route_scoring] FAILED: %s" % what)
		_failures.append(what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	if _failures.is_empty():
		print("[test_route_scoring] PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("[test_route_scoring] FAIL: %d of %d: %s" % [_failures.size(), _checks, "; ".join(_failures)])
		quit(1)
