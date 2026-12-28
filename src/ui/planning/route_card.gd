class_name RouteCard
extends RefCounted
## Builds the guidebook's route card (title, grade, book time, abseils, a
## numbered pitch-by-pitch topo) into any VBoxContainer: the planning
## screen's guidebook, the paper map pulled out on the mountain, the pause
## map. The topo gives altitudes, so with an altimeter the climber can tell
## which pitch they are on; nothing about the route is marked on the
## mountain itself.

const PAPER_INK := Color(0.24, 0.2, 0.16)
const PAPER_DIM := Color(0.42, 0.37, 0.3)
const SCREEN_INK := Color(0.9, 0.9, 0.88)
const SCREEN_DIM := Color(0.62, 0.62, 0.66)


## Fill container with a route card. options:
##   on_paper     bool    dark ink for the paper map (default false: light text)
##   description  String  guidebook blurb under the title
##   ascending    bool    the line is climbed (pitch words change)
##   max_pitches  int     cap on listed pitches (default all)
##   altitude     float   where the climber is: with a cap, the list begins with
##                        the pitch at this height (default: with the first)
##   font_size    int     body size (default 13)
static func fill(container: Control, title: String, metrics: RouteMetrics.Result, options: Dictionary = {}) -> void:
	for child in container.get_children():
		child.queue_free()
	if metrics == null:
		return
	var on_paper: bool = options.get("on_paper", false)
	var ink := PAPER_INK if on_paper else SCREEN_INK
	var dim := PAPER_DIM if on_paper else SCREEN_DIM
	var body_size: int = options.get("font_size", 13)
	var ascending: bool = options.get("ascending", metrics.ascending)

	var heading := HBoxContainer.new()
	heading.add_theme_constant_override("separation", 8)
	container.add_child(heading)
	var title_label := _label(title, body_size + 3, ink)
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.add_child(title_label)
	var grade_label := _label(metrics.get_full_grade(), body_size + 3, AlpineGrade.grade_color(metrics.grade_value).darkened(0.25 if on_paper else 0.0))
	heading.add_child(grade_label)

	container.add_child(_label(summary_line(metrics, ascending), body_size, dim))

	var description: String = options.get("description", "")
	if not description.is_empty():
		var blurb := _label(description, body_size, ink)
		blurb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		container.add_child(blurb)

	var gear := gear_line(metrics, ascending)
	if not gear.is_empty():
		container.add_child(_label(gear, body_size, dim))

	var avalanche := _label(RouteMetrics.avalanche_line(metrics), body_size, dim)
	avalanche.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	container.add_child(avalanche)

	var max_pitches: int = options.get("max_pitches", 99)
	var first := 0
	if options.has("altitude"):
		first = clampi(pitch_at(metrics, options["altitude"]), 0, maxi(metrics.pitches.size() - max_pitches, 0))
	var end := mini(first + max_pitches, metrics.pitches.size())
	if first > 0:
		container.add_child(_label("  … %d before" % first, body_size - 1, dim))
	for i in range(first, end):
		var pitch := metrics.pitches[i]
		var line := _label("%d.  %s  [%s]" % [i + 1, RouteMetrics.describe_pitch(pitch, ascending), RouteMetrics.format_minutes(pitch.minutes)], body_size - 1, ink)
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		container.add_child(line)
	if end < metrics.pitches.size():
		container.add_child(_label("  … %d more" % (metrics.pitches.size() - end), body_size - 1, dim))


## The pitch a climber with an altimeter is on: the last that begins at this height
## or before it
static func pitch_at(metrics: RouteMetrics.Result, altitude: float) -> int:
	for i in range(metrics.pitches.size() - 1, 0, -1):
		var begins := metrics.pitches[i].start_elevation
		if (begins <= altitude) if metrics.ascending else (begins >= altitude):
			return i
	return 0


## "1h 34m · 526 m, down 205 m · 1 abseil"
static func summary_line(metrics: RouteMetrics.Result, ascending: bool = false) -> String:
	var parts: Array[String] = []
	parts.append(RouteMetrics.format_minutes(metrics.minutes))
	parts.append("%d m, %s %d m" % [roundi(metrics.length), "up" if ascending else "down", roundi(metrics.get_vertical())])
	if metrics.rappels > 0 and not ascending:
		parts.append("%d abseil%s" % [metrics.rappels, "" if metrics.rappels == 1 else "s"])
	if ascending and metrics.ascent_blocked:
		parts.append("no way up on foot")
	return " · ".join(parts)


## Gear the line asks for
static func gear_line(metrics: RouteMetrics.Result, ascending: bool = false) -> String:
	var needs: Array[String] = []
	if metrics.crampons_advised:
		needs.append("crampons")
	if metrics.sustained_slope >= 30.0 or metrics.glacier_metres > 0.0:
		needs.append("axe" if metrics.glacier_metres <= 0.0 else "axe to probe")
	if metrics.rope_required and not ascending:
		needs.append("%d m rope" % roundi(metrics.min_rope_length))
	if needs.is_empty():
		return ""
	return "Take: " + ", ".join(needs)


static func _label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label


# =============================================================================
# THE CARD FOR A RUN
# =============================================================================

## The card a climber carries for this run: the planned line for the leg
## they are on (ascent or descent), measured on the terrain and titled with
## the guidebook line it follows. Cached on the run per leg, once the guidebook
## is there (until then it is just the climber's own line).
static func for_run(run: RunContext, terrain: TerrainService) -> Dictionary:
	if run == null or terrain == null:
		return {}
	var climbing := run.is_full_route() and run.phase == GameEnums.RunPhase.ASCENT
	var metrics := _measured(run, terrain, climbing)
	if metrics == null:
		return {}
	var cache_key := "route_card_ascent" if climbing else "route_card_descent"
	if run.has_meta(cache_key):
		# (a run picked up again brings the words of it, but not what was measured)
		var known: Dictionary = run.get_meta(cache_key)
		if known.get("metrics") == metrics:
			return known
	var plan := _plan_of(run, climbing)
	var title := "Your line"
	var description := ""
	var copied_id := str(run.get_meta("guide_route", "")) if not climbing else ""
	for route in RouteSurvey.lines(terrain):
		var line := route.get_ascent_line() if climbing else route.line
		var share := RouteSurvey.share_near(plan, line, 15.0)
		if route.id == copied_id or share >= 0.95:
			# The book's line, copied onto the plan
			title = route.name
			description = route.description
			break
		if share >= 0.8:
			title = "Your line, near the %s" % route.name
	var card := {"title": title, "metrics": metrics, "ascending": climbing, "description": description}
	if RouteSurvey.is_drawn(terrain):
		run.set_meta(cache_key, card)
	return card


## Measure the plan before the climber sets out: a line down a whole mountain takes
## longer than a map may that is pulled out on the way
static func get_ready(run: RunContext, terrain: TerrainService) -> void:
	if run == null or terrain == null:
		return
	_measured(run, terrain, false)
	if run.is_full_route():
		_measured(run, terrain, true)


static func _plan_of(run: RunContext, climbing: bool) -> PackedVector3Array:
	var plan: Variant = run.get_meta("planned_ascent" if climbing else "planned_route", PackedVector3Array())
	return plan if plan is PackedVector3Array else PackedVector3Array()


## The plan for a leg, measured once (null: there is none)
static func _measured(run: RunContext, terrain: TerrainService, climbing: bool) -> RouteMetrics.Result:
	var key := "plan_measured_ascent" if climbing else "plan_measured_descent"
	if run.has_meta(key):
		return run.get_meta(key) as RouteMetrics.Result
	var plan := _plan_of(run, climbing)
	if plan.size() < 2 or not terrain.is_loaded():
		return null
	var metrics := RouteMetrics.measure(plan, terrain)
	run.set_meta(key, metrics)
	return metrics
