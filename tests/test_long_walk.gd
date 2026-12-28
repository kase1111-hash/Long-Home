extends SceneTree
## Headless checks that a long mountain can be come down on foot: the walk from
## the summit to base camp reckoned with the game's own pace, fatigue and cold,
## on the shortest and the longest mountain, and what goes by such a walk (the
## weather, the hour on the summit, the times shown, the achievements).
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_long_walk.gd
##
## No mountain is loaded: a walk is a line of a length and a grade. That the
## real climber keeps this pace on real ground is for smoke_walk.gd to say.
##
## A "-s" script is compiled before the autoloads exist, so project classes are
## reached dynamically (see smoke_goal.gd).

const STEP := 0.5
## How it feels at 6100 m at noon in a stiff wind (degrees)
const BITTER := -30.0
## And how it feels up there before the sun is on it
const DAWN := -45.0
## The climb from the high camp of the highest mountain: metres of line, how
## steep they go up, and how steep the slope falls away to the side
const CLIMB: Array[Vector3] = [Vector3(145.0, 0.34, 0.15), Vector3(250.0, 0.46, 0.33), Vector3(260.0, 0.25, 0.15)]
## Metres between two of a walker's own tolls (PlayerController.fatigue_distance)
const TOLL_METRES := 10.0
## The toll (PlayerMovement._track_distance)
const TOLL := 0.0005

var _enums: Node
var _database: Node
var _conditions: GDScript
var _thermometer := GDScript.new()
var _base_walk_speed := 0.0
var _failures: Array[String] = []
var _checks := 0


## A thermometer that always says the same (compiled when it is needed: what it
## stands in for names the autoloads)
const THERMOMETER := """extends "res://src/systems/environment/temperature_system.gd"
var says := -30.0

func get_feels_like() -> float:
	return says
"""


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_enums = root.get_node_or_null("/root/GameEnums")
	if _enums == null:
		_finish("GameEnums autoload missing; run with --path <project root>")
		return
	_conditions = load("res://src/core/data/start_conditions.gd")
	_thermometer.source_code = THERMOMETER
	_thermometer.reload()
	var climber: Node = (load("res://src/entities/player/player_controller.gd") as GDScript).new()
	_base_walk_speed = climber.base_walk_speed
	climber.free()
	_database = (load("res://src/data/mountain_database.gd") as GDScript).new()
	root.add_child(_database)

	_check_lengths()
	_check_walks()
	_check_full_route()
	_check_standing_still()
	_check_riding()
	_check_arrival()
	_check_weather_windows()
	_check_achievements()
	_finish("")


# =============================================================================
# THE WALK
# =============================================================================

## What each mountain says about itself (tests/test_stretches.gd has whether it
## is built like that)
func _check_lengths() -> void:
	var before := 0.0
	for id: String in ["knife_edge", "north_face", "the_couloir", "storm_peak", "long_way_down"]:
		var mountain: Object = _database.get_mountain(id)
		var km: float = mountain.get_line_length() / 1000.0
		_expect(km > before and km > 1.5 and km < 4.0, "%s: %.1f km of line, more than the one before" % [id, km])
		_expect(mountain.estimated_time > km * 90.0 and mountain.estimated_time < km * 100.0, "and the time on foot goes by it (%.0f min)" % mountain.estimated_time)
		before = km


## Seconds, strength gone and cold at the foot of a mountain, walked without a
## stop in the standard kit
func _walk(id: String, climb: String, felt: float) -> Dictionary:
	var mountain: Object = _database.get_mountain(id)
	var metres: float = mountain.get_line_length()
	var day: Object = _conditions.create_for_day(climb, "settled", mountain)
	var body: Object = day.body_state
	var gear: Object = (load("res://src/core/data/gear_state.gd") as GDScript).create_standard_loadout()
	var grade: float = -mountain.get_built_descent() / metres
	var managers := _managers(body, gear, felt)
	var went := _go(managers, body, gear, metres, grade)
	_free(managers)
	return {"seconds": went.seconds, "metres": metres, "fatigue": body.fatigue, "cold": went.cold, "body": body}


## Go this many metres at this grade, across a slope that falls away to the side
## like this: the seconds it takes and the coldest the climber gets on the way
func _go(managers: Dictionary, body: Object, gear: Object, metres: float, grade: float, aside: float = 0.0) -> Dictionary:
	managers.fatigue.current_slope = rad_to_deg(atan(Vector2(grade, aside).length()))
	var walked := 0.0
	var toll := 0.0
	var seconds := 0.0
	var coldest := 0.0
	while walked < metres and seconds < 7200.0 and not body.would_collapse():
		var pace := _pace(body, gear, grade, aside)
		_live(managers, pace, pace * grade)
		walked += pace * STEP
		toll += pace * STEP
		if toll >= TOLL_METRES:
			toll -= TOLL_METRES
			body.add_fatigue(TOLL * (1.0 + managers.fatigue.current_slope / 45.0 if grade > 0.0 else 1.0))
		seconds += STEP
		coldest = maxf(coldest, body.cold_exposure)
	return {"seconds": seconds, "walked": walked, "cold": coldest}


## Walking pace as PlayerController.get_current_speed and PlayerMovement have it,
## on firm snow, in crampons, sure of foot
func _pace(body: Object, gear: Object, grade: float, aside: float = 0.0) -> float:
	var traction: GDScript = load("res://src/entities/player/traction_model.gd")
	var snow: int = _enums.SurfaceType["SNOW_FIRM"]
	return _base_walk_speed * traction.walk_surface_speed(snow, _enums.Footwear["CRAMPONS"]) * body.get_movement_modifier() \
		* gear.get_weight_modifier() * lerpf(0.55, 1.0, 0.9) * traction.tobler_factor(grade, aside, snow)


func _managers(body: Object, gear: Object, felt: float) -> Dictionary:
	var fatigue: Node = (load("res://src/systems/body/fatigue_manager.gd") as GDScript).new()
	fatigue.set_body_state(body)
	fatigue.carried_weight = gear.total_weight
	var cold: Node = (load("res://src/systems/body/cold_exposure_manager.gd") as GDScript).new()
	cold.set_body_state(body)
	cold.set_insulation(gear.get_warmth_rating())
	var thermometer: Node = _thermometer.new()
	thermometer.says = felt
	cold.temperature_system = thermometer
	return {"fatigue": fatigue, "cold": cold, "thermometer": thermometer}


func _live(managers: Dictionary, speed: float, climbed: float = 0.0) -> void:
	var effort: float = (load("res://src/systems/body/body_condition_service.gd") as GDScript).effort(speed, climbed)
	managers.fatigue.activity_level = effort
	managers.cold.set_activity_level(effort)
	managers.fatigue._physics_process(STEP)
	managers.cold._physics_process(STEP)


func _free(managers: Dictionary) -> void:
	for key in managers:
		managers[key].free()


func _check_walks() -> void:
	for id: String in ["knife_edge", "long_way_down"]:
		for climb: String in ["fast", "steady", "slow"]:
			var walk := _walk(id, climb, BITTER)
			var said := "%s, %s: %.0f m in %.0f min (%.2f m/s), strength gone %.2f, cold %.2f" % [
				id, climb, walk.metres, walk.seconds / 60.0, walk.metres / walk.seconds, walk.fatigue, walk.cold]
			print("[test_long_walk] %s" % said)
			_expect(walk.fatigue < 0.95, "walked down without a stop there is strength left: %s" % said)
			_expect(walk.cold < 0.3, "and walking keeps the cold off at %.0f felt: %s" % [BITTER, said])
			_expect(not walk.body.would_collapse(), "nobody breaks down on the way: %s" % said)
	var short := _walk("knife_edge", "steady", BITTER)
	var long := _walk("long_way_down", "steady", BITTER)
	_expect(short.fatigue < 0.55 and long.fatigue > 0.6, "the short one leaves a climber fresh enough, the long one ends tired (%.2f, %.2f)" % [short.fatigue, long.fatigue])
	_expect(long.seconds < 42.0 * 60.0 and short.seconds > 12.0 * 60.0, "a quarter of an hour of play for the one, forty minutes at most for the other (%.0f and %.0f min)" % [
		short.seconds / 60.0, long.seconds / 60.0])
	for id: String in ["knife_edge", "long_way_down"]:
		var said: float = _database.get_mountain(id).estimated_time
		var walk := _walk(id, "steady", BITTER)
		var took: float = walk.seconds / 60.0 * _enums.TIME_SCALE
		_expect(absf(said - took) < took * 0.2, "%s: on the mountain's clock that is about the time it is said to take (%.0f min, said %.0f)" % [id, took, said])


## The full route on the highest mountain: up from the high camp in the cold
## before sunrise, slowly because it is steep, and the whole way down after it
func _check_full_route() -> void:
	var mountain: Object = _database.get_mountain("long_way_down")
	var day: Object = _conditions.create_for_day("steady", "settled", mountain)
	day.apply_route_mode(_enums.RouteMode["FULL_ROUTE"])
	var body: Object = day.body_state
	var gear: Object = (load("res://src/core/data/gear_state.gd") as GDScript).create_standard_loadout()
	var up := _managers(body, gear, DAWN)
	var seconds := 0.0
	var walked := 0.0
	var coldest := 0.0
	for piece: Vector3 in CLIMB:
		var went := _go(up, body, gear, piece.x, piece.y, piece.z)
		seconds += went.seconds
		walked += went.walked
		coldest = maxf(coldest, went.cold)
	_free(up)
	var spent: float = body.fatigue
	print("[test_long_walk] up from the high camp at %.0f felt: %.0f m in %.0f min, strength gone %.2f, cold %.2f" % [DAWN, walked, seconds / 60.0, spent, coldest])
	_expect(walked > 650.0 and coldest < 0.4, "who climbs steadily stays warm enough at %.0f felt, however slowly it goes (%.0f m, cold %.2f)" % [DAWN, walked, coldest])
	_expect(spent > 0.1 and spent < 0.4, "the climb costs less than the climbs one arrives from (%.2f)" % spent)
	var metres: float = mountain.get_line_length()
	var down := _managers(body, gear, BITTER)
	var home := _go(down, body, gear, metres, -mountain.get_built_descent() / metres)
	_free(down)
	print("[test_long_walk] and down to base camp: %.0f m in %.0f min, strength gone %.2f, cold %.2f" % [home.walked, home.seconds / 60.0, body.fatigue, home.cold])
	_expect(home.walked >= metres and not body.would_collapse() and body.fatigue < 0.95, "and there is strength left for the whole way down after it (%.2f gone)" % body.fatigue)


## Whoever stands about in it is in danger all the same
func _check_standing_still() -> void:
	var gear: Object = (load("res://src/core/data/gear_state.gd") as GDScript).create_standard_loadout()
	var body: Object = (load("res://src/core/data/body_state.gd") as GDScript).new()
	var managers := _managers(body, gear, BITTER)
	var seconds := 0.0
	var failing := 0.0
	while body.cold_exposure < 1.0 and seconds < 7200.0:
		_live(managers, 0.0)
		seconds += STEP
		if body.cold_exposure < managers.cold.hypothermia_threshold:
			failing = seconds
	_free(managers)
	print("[test_long_walk] standing still at %.0f felt: hypothermia in %.0f min, dead in %.0f" % [BITTER, failing / 60.0, seconds / 60.0])
	_expect(failing > 10.0 * 60.0 and failing < 20.0 * 60.0 and seconds < 30.0 * 60.0,
		"standing still at %.0f felt is hypothermia in about a quarter of an hour, and death within the half hour (%.0f and %.0f min)" % [BITTER, failing / 60.0, seconds / 60.0])


## On skis the same way is a matter of minutes, but the turns and skids take
## their strength too: also a careful rider, who is at it for ten minutes, gets
## down the longest mountain without a stop
func _check_riding() -> void:
	var skis: GDScript = load("res://src/entities/player/ski_physics.gd")
	var metres: float = _database.get_mountain("long_way_down").get_line_length()
	var spent: Array[float] = []
	# (metres a second, how hard the edges work, how much of the time they brake)
	for rider: Vector3 in [Vector3(12.0, 0.7, 0.1), Vector3(6.0, 1.0, 0.3)]:
		var gear: Object = (load("res://src/core/data/gear_state.gd") as GDScript).create_standard_loadout()
		var body: Object = _conditions.create_for_day("steady", "settled", _database.get_mountain("long_way_down")).body_state
		var before: float = body.fatigue
		var managers := _managers(body, gear, BITTER)
		managers.fatigue.current_slope = 20.0
		var seconds := 0.0
		while seconds * rider.x < metres:
			_live(managers, rider.x)
			body.add_fatigue(lerpf(skis.effort_rate(rider.y, 0.1, false), skis.effort_rate(rider.y, 0.5, true), rider.z) * STEP)
			seconds += STEP
		_free(managers)
		spent.append(body.fatigue - before)
		var said := "%.1f minutes at %.0f m/s take %.2f of the strength, cold %.2f" % [seconds / 60.0, rider.x, spent[-1], body.cold_exposure]
		print("[test_long_walk] on skis down the longest: %s" % said)
		_expect(body.fatigue < 0.85 and body.cold_exposure < 0.1, "whoever rides it from a steady climb has strength left: %s" % said)
	_expect(spent[0] > 0.05 and spent[0] < spent[1] * 0.6, "and the longer it takes, the more it costs (%.2f, %.2f)" % [spent[0], spent[1]])


# =============================================================================
# THE DAY
# =============================================================================

func _check_arrival() -> void:
	for option: Dictionary in _conditions.CLIMBS:
		var before := 25.0
		for id: String in ["knife_edge", "the_couloir", "long_way_down"]:
			var mountain: Object = _database.get_mountain(id)
			var hour: float = _conditions.arrival_hour(option, mountain)
			_expect(hour < before, "%s, %s: on top at %.2f, sooner than on a shorter one" % [option["id"], id, hour])
			before = hour
			var day: Object = _conditions.create_for_day(option["id"], "settled", mountain)
			_expect(is_equal_approx(day.time_of_day, hour), "and that is when the day begins there")
		_expect(is_equal_approx(_conditions.arrival_hour(option, _database.get_mountain("knife_edge")), option["time_of_day"]), "the shortest is as the climb says")
	# The slowest climb, the longest walk: still home before night
	var last: Object = _database.get_mountain("long_way_down")
	var day: Object = _conditions.create_for_day("slow", "settled", last)
	var home: float = day.time_of_day + last.estimated_time / 60.0
	print("[test_long_walk] slow climb, longest walk: home at %.1f, sunset %.1f" % [home, day.calculate_sunset()])
	_expect(home < day.calculate_sunset() + 1.5, "who climbs slowly and walks down the longest is home by the last light (%.1f, sunset %.1f)" % [home, day.calculate_sunset()])


## The weather turns a few times on the way down, on a long mountain as on a
## short one
func _check_weather_windows() -> void:
	seed(11)
	var weather: Node = (load("res://src/systems/environment/weather_service.gd") as GDScript).new()
	var config_script: GDScript = (load("res://src/systems/environment/environment_service.gd") as GDScript).get_script_constant_map()["EnvironmentConfig"]
	for id: String in ["knife_edge", "long_way_down"]:
		var mountain: Object = _database.get_mountain(id)
		var config: Object = config_script.from_conditions(_conditions.create_for_day("steady", "front", mountain), mountain)
		var turns := 0.0
		var days := 60
		for i in range(days):
			weather.generate_weather_windows(config.start_hour, config.start_weather, config.start_wind,
				config.weather_stability, config.weather_volatility, config.wind_exposure, config.walk_hours)
			var hours := 0.0
			for window: Object in weather.weather_windows:
				hours += fposmod(window.end_time - window.start_time, 24.0)
				if hours >= config.walk_hours:
					break
				turns += 1.0
		turns /= days
		_expect(turns > 0.8 and turns < 4.0, "%s: %.1f changes of the sky in the %.1f hours down" % [id, turns, config.walk_hours])
	weather.free()


# =============================================================================
# ACHIEVEMENTS
# =============================================================================

func _check_achievements() -> void:
	var tracker: Object = (load("res://src/systems/save/progression_tracker.gd") as GDScript).new()
	var clean: int = _enums.ResolutionType["CLEAN_RETURN"]
	var shortest := _run_down("knife_edge", 156.0, 12.0)
	tracker.update_from_run(shortest, clean)
	for id: String in ["long_descent", "marathon", "night_descent"]:
		_expect(not tracker.achievements[id].is_unlocked, "a walk down the shortest mountain by day is no \"%s\"" % tracker.achievements[id].name)
	var longest := _run_down("long_way_down", 400.0, 13.5)
	tracker.update_from_run(longest, clean)
	for id: String in ["long_descent", "marathon", "night_descent"]:
		_expect(tracker.achievements[id].is_unlocked, "a late walk down the longest is \"%s\"" % tracker.achievements[id].name)


## A finished walk down a mountain, so many minutes of its clock from an hour
func _run_down(id: String, minutes: float, from_hour: float) -> Object:
	var mountain: Object = _database.get_mountain(id)
	var day: Object = _conditions.create_for_day("slow", "settled", mountain)
	day.time_of_day = from_hour
	var run: Object = (load("res://src/core/data/run_context.gd") as GDScript).create_new_run(id, day)
	run.start_elevation = mountain.summit_elevation
	run.target_elevation = mountain.summit_elevation - mountain.get_built_descent()
	run.current_elevation = run.target_elevation
	run.game_time_elapsed = minutes / 60.0
	run.current_time = from_hour + run.game_time_elapsed
	run.real_time_elapsed = minutes * 60.0 / _enums.TIME_SCALE
	return run


# =============================================================================
# HELPERS
# =============================================================================

func _expect(ok: bool, what: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(what)
		print("[test_long_walk] FAILED: %s" % what)
	return ok


func _finish(problem: String) -> void:
	if not problem.is_empty():
		_failures.append(problem)
	if _failures.is_empty():
		print("[test_long_walk] PASS (%d checks)" % _checks)
	else:
		print("[test_long_walk] FAIL: %d problem(s): %s" % [_failures.size(), "; ".join(_failures)])
	quit(0 if _failures.is_empty() else 1)
