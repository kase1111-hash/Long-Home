class_name AvalancheSystem
extends Node
## Avalanches during a descent: triggering, warning signs, natural releases,
## the flow itself, being caught, buried and dug out.
##
## Triggering. Every metre of an unstable slope (AvalancheField) that is
## crossed loads the weak layer anew: the hazard grows with the square of the
## instability and with the load (a walker or a kicked step more than a
## skier, a crash or a hard landing most of all). It goes by metres and not by
## seconds, so that a slope is as dangerous on foot as on skis, and a route as
## dangerous as the slopes it crosses. Slab problems give warning
## first: a collapse ("whumpf") underfoot or cracks shooting out from the
## skis, and a collapse can release a steep slope nearby (remote trigger).
##
## Natural releases follow the danger (none at Low, several an hour at High)
## and the warmth (wet snow in the afternoon); icefalls shed seracs, most in
## the afternoon. They start on the slopes round the climber (NATURAL_REACH):
## what comes down further away on a mountain of several kilometres nobody
## sees or hears. Before the run, the last day's naturals have already run:
## crowns and debris are on the mountain to be read, all along the route.
##
## The flow (AvalancheFlow) runs over the real terrain; when it stops, the
## bed it slid off and the debris it left are carved into the heightfield.
##
## Caught. The climber is carried with the snow. Space pulls the airbag (in
## the first seconds) or swims; pushing across the flow fights toward its
## edge. Trees, rocks and cliffs on the way hurt. As the snow slows, Space
## punches a hand up and makes an air pocket. Where it stops decides the
## burial: on the surface, partly buried (dig out), buried with the head under
## (dig before the air runs out), or deep, where only rescuers can help: a
## party that saw it, homing on a transceiver, or a slow probe line without.
##
## Snow pit (V, with a shovel): an extended column test reads the snowpack
## where you stand.

# =============================================================================
# CONSTANTS
# =============================================================================

## Release hazard at instability 1 (scaled by instability squared): per metre
## that is crossed, and per second of standing on it
const TRIGGER_PER_METRE := 0.0004
const TRIGGER_STANDING := 0.0001
## Collapses and shooting cracks at slab instability 1, likewise
const SIGN_PER_METRE := 0.002
const SIGN_STANDING := 0.0005
## So many of them at most on a route of this length (metres), and in proportion
## on a longer one, up to three times as many
const MOST_SIGNS := 12
const SIGNS_LENGTH := 1000.0
## Further than this in one step is not walked or ridden (metres)
const LONGEST_STEP := 3.0
## The snow that is read before all other: what can break when the climber sets off
## a slope (metres)
const NEAR_REACH := 180.0
## A collapse can release a steep slope this far away (metres)
const REMOTE_REACH := 25.0
## Natural releases and serac falls start this close to the climber (metres)
const NATURAL_REACH := 400.0
## Natural releases there per game hour, by the day's highest danger (1-5)
const NATURAL_RATE: Array[float] = [0.0, 0.0, 0.15, 0.8, 3.0, 8.0]
## Serac falls per game hour from a glacier's icefalls in afternoon warmth
const ICEFALL_RATE := 0.6
## Slab area by size (m^2)
const SLAB_AREA: Array[float] = [0.0, 220.0, 1100.0, 4000.0, 10000.0]
## and how much smaller or bigger than that one can be
const LEAST_SLAB := 0.6
const MOST_SLAB := 1.4
## Parcels per avalanche (bigger slabs share them out)
const MAX_PARCELS := 220
const PRESIM_PARCELS := 70
## The last day's avalanches: one more for every so many metres of route beyond
## the first, twice as many at most; they start this near the route (metres),
## and end this far from the summit and the camp
const RECENT_LENGTH := 1500.0
const RECENT_REACH := 230.0
const RECENT_CLEARANCE := 40.0
## So many of them, those nearest to the start, are there before the climber sets
## out. The others are worked out on the way, and only if the climber is not
## this close to them (metres)
const RECENT_FIRST := 2
const RECENT_UNSEEN := 160.0
## Microseconds of a physics frame for that, and for reading the snowpack ahead
const RECENT_BUDGET := 1500
const FIELD_BUDGET := 700
## Reading ahead goes on in so many physics frames between two pictures: at 30
## pictures in a second that is still all of them
const FIELD_TIMES := 2
## Simulation substep (seconds)
const SUBSTEP := 1.0 / 30.0
## Work that is done in one piece has this much time (microseconds)
const NEVER := 1 << 62
const MAX_FLOWS := 3
## Caught by moving snow this close (metres) and this fast (m/s)
const CATCH_RADIUS := 3.0
const CATCH_SPEED := 2.0

## Burial depth gained per second in moving snow, per 10 m/s of flow
const SINK_RATE := 0.32
## Depth shed per second while swimming hard
const SWIM_RATE := 0.45
## An inflated airbag rises in the moving snow (m/s of depth shed)
const AIRBAG_LIFT := 0.6
## Seconds after being caught to pull the airbag handle
const AIRBAG_WINDOW := 3.0
## Sideways speed fighting for the edge of the flow (m/s)
const ESCAPE_DRIFT := 2.2
## The snow is slowing: a last chance to make an air pocket (m/s)
const POCKET_SPEED := 6.0
## Burial: free by itself, partly buried, head under, beyond self-rescue (m)
const SURFACE_DEPTH := 0.15
const PARTIAL_DEPTH := 0.35
const HEAD_UNDER_DEPTH := 0.5
const DEEP_BURIAL := 1.0
## Game minutes of air under the snow, without and with an air pocket
const AIR_MINUTES := 15.0
const POCKET_AIR_MINUTES := 35.0
## Dig strokes per metre of snow above you (a free hand halves it)
const DIG_STROKES_PER_METRE := 40.0
## Real seconds before a deep burial is resolved
const DEEP_WAIT := 8.0
## Snow pit: real seconds to dig and test
const PIT_TIME := 25.0
## The snow slams the climber into what has its edge this close (metres), looked
## for among the objects this near, and carries them over what is lower than this
const TRAUMA_REACH := 0.6
const TRAUMA_SEARCH := 4.0
const TRAUMA_HEIGHT := 1.0

# =============================================================================
# SIGNALS
# =============================================================================

signal avalanche_released(flow: AvalancheFlow)
signal avalanche_stopped(flow: AvalancheFlow)
signal climber_caught(flow: AvalancheFlow)
signal climber_buried(depth: float)
signal climber_freed()
signal warning_sign(kind: String)
signal pit_dug(result: String)

# =============================================================================
# STATE
# =============================================================================

## Tuning hooks (tests): multiply the trigger and natural rates
@export var trigger_scale: float = 1.0
@export var natural_scale: float = 1.0

var terrain_service: TerrainService = null
var player: PlayerController = null
var conditions: AvalancheConditions = null
var field: AvalancheField = null
var active: bool = false

var flows: Array[AvalancheFlow] = []
var _visuals: Dictionary = {}  # flow id -> AvalancheVisual
var _next_id: int = 1

## Caught and buried
var caught_flow: AvalancheFlow = null
var caught_time: float = 0.0
var burial_depth: float = 0.0
var airbag_deployed: bool = false
var air_pocket: bool = false
var buried: bool = false
var dig_progress: float = 0.0
var air_left: float = 0.0  # game minutes
var _deep_wait: float = 0.0
var _trauma_cooldown: float = 0.0
var _escape_dir: Vector2 = Vector2.ZERO

## Snow pit (seconds left, -1 when not digging)
var pit_timer: float = -1.0

## Storm loading during the run (instability multiplier)
var loading: float = 1.0

## What every avalanche that has come to rest left to be seen (crown, debris
## blocks), as plain data: a run set aside saves it with the day's state
## (to_save) and Continue hands it back (pending_restore)
var _settled: Array[Dictionary] = []

## to_save() data to take up at the next descent_ready instead of drawing
## the day afresh (Main sets it when a run is picked up again)
var pending_restore: Dictionary = {}
var _natural_clock: float = 0.0
var _icefall_clock: float = 0.0
var _signs_left: int = MOST_SIGNS
## Where the climber was a physics frame ago (xz), and how far that is (metres)
var _was_at: Vector2 = Vector2.INF
var _moved: float = 0.0
## The last frame in which snow was read or avalanches of the last day were laid,
## and in how many physics frames since the picture before
var _worked_in: int = -1
var _times_worked: int = 0
## The last day's avalanches that are still to be laid on the mountain: the place
## on the route each is to be near. And the one that is being worked out: the cell
## it starts in, then the snow itself
var _recent_places: PackedVector2Array = PackedVector2Array()
## How many of them have to be there before anything else happens (lay_first)
var _first_left: int = 0
var _recent_start: int = -1
var _recent_flow: AvalancheFlow = null
var _recent_tries: int = 0
var _recent_dice: RandomNumberGenerator = null
## Is it part of the ground already? (It is drawn a frame later)
var _recent_is_laid: bool = false
## What the flows that have come to rest will do to the ground (by flow id), made
## ready before it is done
var _edits: Dictionary = {}
var _cracks: Array[ShootingCracks] = []
var _rng := RandomNumberGenerator.new()


# =============================================================================
# LIFECYCLE
# =============================================================================

func _ready() -> void:
	ServiceLocator.register_service("AvalancheSystem", self)
	_rng.randomize()
	EventBus.descent_ready.connect(_on_descent_ready)
	# (while the mountain of the next run is got ready, nothing slides on it that
	# belongs to the last one)
	EventBus.run_started.connect(func(_run: RunContext) -> void: active = false)
	EventBus.run_ended.connect(_on_run_ended)
	# After the climber's own physics step, so the snow places them last
	process_physics_priority = 11
	add_to_group(BrowserHost.DRAW_AHEAD)


func _on_descent_ready() -> void:
	_reset()
	# Only for the descent it was handed over for
	var saved := pending_restore
	pending_restore = {}
	var run := GameStateManager.current_run
	conditions = null
	if run != null and run.start_conditions != null:
		conditions = run.start_conditions.avalanche
	# The day runs as warm or cold as the bulletin's freezing level said
	var temperature := ServiceLocator.get_service("TemperatureSystem") as TemperatureSystem
	if temperature != null:
		temperature.base_temperature = AvalancheConditions.SEA_LEVEL_TEMPERATURE + (conditions.temperature_offset if conditions != null else 0.0)
	if conditions == null or not _resolve():
		active = false
		return
	field = AvalancheField.begin(terrain_service, conditions)
	_rng.seed = conditions.seed ^ 0x5A17
	_signs_left = _most_signs()
	active = true
	if saved.is_empty():
		_choose_recent_places()
		_first_left = mini(RECENT_FIRST, _recent_places.size())
		if not BrowserHost.in_slices:
			lay_first(NEVER)
	else:
		# A run picked up again: the mountain already carries what slid (the
		# terrain was put back as it was left); show it, and go on from there
		_restore(saved)
	if player != null and not player.landed.is_connected(_on_player_landed):
		player.landed.connect(_on_player_landed)
	print("[AvalancheSystem] %s danger (%s), %d avalanches of the last day lie there, %d more to come" % [
		AvalancheConditions.LEVEL_NAMES[conditions.get_max_danger()],
		"/".join(Array(conditions.danger).map(func(d: int) -> String: return str(d))),
		_settled.size(), _recent_places.size()
	])


## Lay those avalanches of the last day on the mountain that the climber may see
## from the start, until this time (Time.get_ticks_usec). True when they are all
## there; nothing slides before that.
func lay_first(until_usec: int) -> bool:
	while _first_left > 0:
		if _place_next_recent(until_usec, true):
			_first_left -= 1
		if _first_left > 0 and Time.get_ticks_usec() >= until_usec:
			return false
	return true


func _on_run_ended(_run: RunContext, _outcome: GameEnums.ResolutionType) -> void:
	_release_player()
	pit_timer = -1.0


func _reset() -> void:
	_release_player()
	flows.clear()
	for visual in _visuals.values():
		if is_instance_valid(visual):
			visual.queue_free()
	_visuals.clear()
	for crack in _cracks:
		if is_instance_valid(crack):
			crack.queue_free()
	_cracks.clear()
	caught_flow = null
	buried = false
	burial_depth = 0.0
	airbag_deployed = false
	air_pocket = false
	pit_timer = -1.0
	loading = 1.0
	_natural_clock = 0.0
	_icefall_clock = 0.0
	_signs_left = MOST_SIGNS
	_was_at = Vector2.INF
	_moved = 0.0
	_recent_places.clear()
	_first_left = 0
	_recent_start = -1
	_recent_flow = null
	_recent_dice = null
	_recent_tries = 0
	_recent_is_laid = false
	_edits.clear()
	_settled.clear()
	field = null
	active = false


func _resolve() -> bool:
	if not is_instance_valid(terrain_service):
		terrain_service = ServiceLocator.get_service("TerrainService") as TerrainService
		if terrain_service != null:
			terrain_service.terrain_updated.connect(_on_terrain_updated)
	if not is_instance_valid(player):
		player = ServiceLocator.get_service("PlayerController") as PlayerController
	return terrain_service != null and player != null and player.is_inside_tree()


func _physics_process(delta: float) -> void:
	if not active or field == null or _first_left > 0:
		return
	if GameStateManager.current_state != GameEnums.GameState.DESCENT or not GameStateManager.is_run_active():
		return
	if not _resolve():
		return

	_measure_way()
	_update_loading(delta)
	_step_flows(delta)
	# (After a long picture several physics frames follow each other, and together
	# they would make the next one as long)
	if _worked_in != Engine.get_process_frames():
		_worked_in = Engine.get_process_frames()
		_times_worked = 0
	_times_worked += 1
	if _recent_places.is_empty():
		if _times_worked <= FIELD_TIMES:
			field.go_on(_was_at, NATURAL_REACH + 80.0, Time.get_ticks_usec() + FIELD_BUDGET)
	elif flows.is_empty() and _times_worked == 1:
		# (the snow the climber could set off comes before any of it)
		var until := Time.get_ticks_usec() + RECENT_BUDGET
		if field.go_on(_was_at, NEAR_REACH, until):
			_place_next_recent(until, false)

	if caught_flow != null or buried:
		_update_caught(delta)
		return

	_check_caught()
	if caught_flow != null:
		return
	_update_pit(delta)
	_check_triggers(delta)
	_check_naturals(delta)


## How far the climber has come since the last physics frame, on foot or gliding
func _measure_way() -> void:
	var pos := player.global_position
	var here := Vector2(pos.x, pos.z)
	_moved = here.distance_to(_was_at) if _was_at.is_finite() else 0.0
	if _moved > LONGEST_STEP * maxf(Engine.time_scale, 1.0):
		_moved = 0.0
	_was_at = here


## A long route gives as many warnings as several short ones
func _most_signs() -> int:
	return roundi(MOST_SIGNS * clampf(_route_length() / SIGNS_LENGTH, 1.0, 3.0))


func _route_length() -> float:
	var length := 0.0
	var corridor := terrain_service.corridor
	for i in range(1, corridor.size()):
		length += corridor[i].distance_to(corridor[i - 1])
	return length


# =============================================================================
# CONDITIONS NOW
# =============================================================================

## How active the wet problems are now (0 in the cold, 1+ in afternoon warmth)
func wet_activity() -> float:
	var temperature := -8.0
	var system := ServiceLocator.get_service("TemperatureSystem") as TemperatureSystem
	if system != null:
		temperature = system.get_air_temperature()
	var hour := 12.0
	var time := ServiceLocator.get_service("TimeService") as TimeService
	if time != null:
		hour = time.current_time
	var sun := 1.0 if hour >= 10.0 and hour <= 18.0 else 0.25
	return clampf((temperature + 1.5) / 3.0, 0.0, 1.5) * sun


## Instability of the snowpack at a world point now (0-1)
func instability_at(p: Vector2) -> float:
	if field == null:
		return 0.0
	var i := field.index_of(p)
	field.know(i)
	return clampf(field.instability(i, wet_activity()) * loading, 0.0, 1.0)


## Heavy snow during the run loads the slopes
func _update_loading(delta: float) -> void:
	var weather := ServiceLocator.get_service("WeatherService") as WeatherService
	if weather == null:
		return
	if weather.precipitation == WeatherService.PrecipitationType.HEAVY_SNOW:
		var game_hours := delta * GameEnums.TIME_SCALE / 3600.0
		loading = minf(loading + 0.15 * game_hours, 1.4)


# =============================================================================
# HUMAN TRIGGERS AND WARNING SIGNS
# =============================================================================

## Load the climber puts on the snowpack with every metre now (0 when it cannot)
func _load_factor() -> float:
	if player.held_by != null:
		return 0.0
	match player.current_state:
		GameEnums.PlayerMovementState.DOWNCLIMBING:
			return 1.1  # Kicking steps into the slope
		GameEnums.PlayerMovementState.SKIING:
			return 0.8
		GameEnums.PlayerMovementState.SLIDING:
			return 0.7
		GameEnums.PlayerMovementState.WALKING, GameEnums.PlayerMovementState.TRAVERSING, \
		GameEnums.PlayerMovementState.STANDING, GameEnums.PlayerMovementState.RESTING, GameEnums.PlayerMovementState.ARRESTED:
			return 1.0
	return 0.0


## The chance that something with this hazard happens now: per metre that was
## crossed since the last look, and per second that went by
func _happens(per_metre: float, per_second: float, delta: float) -> bool:
	return _rng.randf() < 1.0 - exp(-trigger_scale * (per_metre * _moved + per_second * delta))


func _check_triggers(delta: float) -> void:
	var load := _load_factor()
	# Clinging to the face (downclimbing) loads the slope as much as standing on it
	if load <= 0.0 or (not player.is_on_floor() and not player.is_clinging()):
		return
	var flat := _was_at
	if not field.contains(flat):
		return
	var i := field.index_of(flat)
	field.know(i)
	if field.snow[i] == 0:
		return
	var wet := wet_activity()
	var inst := clampf(field.instability(i, wet) * loading, 0.0, 1.0)
	if inst > 0.0 and field.slope[i] >= AvalancheField.START_ZONE_SLOPE:
		var hazard := inst * inst * load
		if _happens(TRIGGER_PER_METRE * hazard, TRIGGER_STANDING * hazard, delta):
			release(i, false)
			return
	var pack := clampf(field.pack[i] * loading, 0.0, 1.0)
	if pack > 0.05 and _signs_left > 0:
		var hazard := pack * pack * load
		if _happens(SIGN_PER_METRE * hazard, SIGN_STANDING * hazard, delta):
			warning(i)


## A collapse underfoot or shooting cracks; a collapse may release a slope nearby
func warning(i: int) -> void:
	_signs_left -= 1
	var problem := field.pack_problem_at(i)
	var cracks := problem != null and problem.type == AvalancheConditions.ProblemType.WIND_SLAB
	var pos := player.global_position
	if cracks:
		player.say("Cracks shoot out across the snow from your feet.", 3.5)
		_spawn_cracks(pos)
		EventBus.record_decision("shooting_cracks", {"position": pos})
		warning_sign.emit("cracks")
	else:
		player.say("Whumpf. The snowpack drops under you with a deep thud.", 3.5)
		_shake(0.18)
		EventBus.record_decision("whumpf", {"position": pos})
		warning_sign.emit("whumpf")
	# A collapse travels: it can release a steep slope nearby
	if problem != null and problem.remote:
		var target := _remote_target(Vector2(pos.x, pos.z))
		if target >= 0 and _rng.randf() < 0.35 * field.instability(target, wet_activity()) * loading:
			release(target, false, true)


func _remote_target(flat: Vector2) -> int:
	var best := -1
	var best_value := 0.15
	var reach := int(ceil(REMOTE_REACH / AvalancheField.STEP))
	field.know_round(flat, REMOTE_REACH)
	var centre := field.index_of(flat)
	var cx := centre % field.width
	var cz := centre / field.width
	var wet := wet_activity()
	for dz in range(-reach, reach + 1):
		for dx in range(-reach, reach + 1):
			var x := cx + dx
			var z := cz + dz
			if x < 0 or z < 0 or x >= field.width or z >= field.height:
				continue
			var n := z * field.width + x
			if field.slope[n] < AvalancheField.START_ZONE_SLOPE:
				continue
			if field.world_of(n).distance_to(flat) > REMOTE_REACH:
				continue
			var v := field.instability(n, wet)
			if v > best_value:
				best_value = v
				best = n
	return best


## A sudden load (a crash, a hard landing): a one-off chance to release
func shock(magnitude: float) -> void:
	if not active or field == null or caught_flow != null:
		return
	var pos := player.global_position
	var flat := Vector2(pos.x, pos.z)
	if not field.contains(flat):
		return
	var i := field.index_of(flat)
	field.know(i)
	if field.slope[i] < AvalancheField.START_ZONE_SLOPE:
		return
	var inst := clampf(field.instability(i, wet_activity()) * loading, 0.0, 1.0)
	if _rng.randf() < inst * clampf(magnitude / 6.0, 0.0, 1.0) * 0.5 * trigger_scale:
		release(i, false)


func _on_player_landed(impact: float) -> void:
	if impact > 3.0:
		shock(impact)


# =============================================================================
# NATURAL RELEASES
# =============================================================================

func _check_naturals(delta: float) -> void:
	var game_hours := delta * GameEnums.TIME_SCALE / 3600.0
	var wet := wet_activity()
	var rate := NATURAL_RATE[conditions.get_max_danger()] * natural_scale
	# Wet snow comes down in the warmth, whatever the morning rating said
	rate += 1.5 * maxf(wet - 0.5, 0.0) * natural_scale
	if flows.size() < MAX_FLOWS and _rng.randf() < 1.0 - exp(-rate * game_hours):
		var start := field.pick_start_near(_rng, wet, _was_at, NATURAL_REACH)
		if start >= 0:
			release(start, true)
	if not field.icefall_cells.is_empty():
		var ice_rate := ICEFALL_RATE * (0.3 + clampf(wet, 0.0, 1.0)) * natural_scale
		if flows.size() < MAX_FLOWS and _rng.randf() < 1.0 - exp(-ice_rate * game_hours):
			var serac := field.pick_icefall_near(_rng, _was_at, NATURAL_REACH)
			if serac >= 0:
				release_serac(serac)


## The day's avalanche state as plain data, for a suspended run's save file
func to_save() -> Dictionary:
	if _recent_is_laid:
		# It is in the ground, which is saved too: what is seen of it belongs to it
		_place_next_recent(NEVER, false)
	return {
		"settled": _settled.duplicate(true),
		"next_id": _next_id,
		"loading": loading,
		"natural_clock": _natural_clock,
		"icefall_clock": _icefall_clock,
		"signs_left": _signs_left,
		"rng_state": _rng.state,
		"recent_places": _recent_places.duplicate(),
	}


## Take up to_save() data: the crowns and debris of what has already slid,
## and the day's clocks and dice where they were
func _restore(data: Dictionary) -> void:
	var settled: Variant = data.get("settled")
	if settled is Array:
		for entry in settled:
			if not (entry is Dictionary) or not (entry.get("positions") is PackedVector3Array):
				continue
			var flow := AvalancheFlow.new()
			flow.id = int(entry.get("id", _next_id))
			flow.kind = clampi(int(entry.get("kind", AvalancheFlow.Kind.SLAB)), 0, AvalancheFlow.Kind.size() - 1) as AvalancheFlow.Kind
			flow.size = int(entry.get("size", 1))
			flow.slab_depth = float(entry.get("slab_depth", 0.0))
			flow.positions = entry["positions"]
			if entry.get("crown_points") is PackedVector2Array and entry.get("crown_downhill") is PackedVector2Array \
					and (entry["crown_points"] as PackedVector2Array).size() == (entry["crown_downhill"] as PackedVector2Array).size():
				flow.crown_points = entry["crown_points"]
				flow.crown_downhill = entry["crown_downhill"]
			_show_settled(flow)
	_next_id = maxi(int(data.get("next_id", _next_id)), _next_id)
	loading = maxf(float(data.get("loading", loading)), 0.0)
	_natural_clock = float(data.get("natural_clock", 0.0))
	_icefall_clock = float(data.get("icefall_clock", 0.0))
	_signs_left = clampi(int(data.get("signs_left", _signs_left)), 0, _most_signs())
	if data.get("recent_places") is PackedVector2Array:
		_recent_places = data["recent_places"].duplicate()
	if data.get("rng_state") is int:
		_rng.state = data["rng_state"]
	print("[AvalancheSystem] %d earlier avalanches back on the mountain" % _settled.size())


## An avalanche that has come to rest, drawn as it lies (crown and debris
## blocks), and remembered for a save
func _show_settled(flow: AvalancheFlow) -> void:
	var old: Node = _visuals.get(flow.id)
	if old != null and is_instance_valid(old):
		old.queue_free()
	var visual := AvalancheVisual.new()
	visual.name = "RecentAvalanche%d" % flow.id
	add_child(visual)
	visual.build_static(flow, terrain_service)
	_visuals[flow.id] = visual
	_remember_settled(flow)


func _remember_settled(flow: AvalancheFlow) -> void:
	_settled.append({
		"id": flow.id,
		"kind": int(flow.kind),
		"size": flow.size,
		"slab_depth": flow.slab_depth,
		"positions": flow.positions,
		"crown_points": flow.crown_points,
		"crown_downhill": flow.crown_downhill,
	})


## The last day's naturals ran all along the route. Where: one place on each
## stretch of it, those nearest to the climber first
func _choose_recent_places() -> void:
	var count := clampi(roundi(NATURAL_RATE[conditions.get_max_danger()] * 1.6), 0, 4)
	if conditions.new_snow_cm >= 30.0:
		count += 1
	var corridor := terrain_service.corridor
	if count == 0 or corridor.size() < 2:
		return
	count = roundi(float(count) * clampf(_route_length() / RECENT_LENGTH, 1.0, 2.0))
	var places: Array[Vector2] = []
	for k in range(count):
		var point := corridor[int(float(corridor.size() - 1) * (float(k) + _rng.randf()) / float(count))]
		places.append(Vector2(point.x, point.z))
	var climber := Vector2(player.global_position.x, player.global_position.z)
	places.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.distance_squared_to(climber) < b.distance_squared_to(climber))
	_recent_places = PackedVector2Array(places)


## Go on with the next of them until this time (Time.get_ticks_usec): read the
## snowpack there, let it run to its end, and lay its crown and debris on the
## mountain to be read. Kept clear of the summit and the camp. True when it is
## there, or when nothing there would slide.
func _place_next_recent(until_usec: int, at_once: bool) -> bool:
	var place := _recent_places[0]
	if _recent_flow == null:
		if not field.go_on(place, RECENT_REACH, until_usec):
			return false
		if _recent_dice == null:
			_recent_dice = RandomNumberGenerator.new()
			_recent_dice.seed = hash([conditions.seed, place])
			_recent_tries = 0
		if _recent_start < 0:
			_recent_tries += 1
			_recent_start = field.pick_start_near(_recent_dice, 0.6, place, RECENT_REACH)
		if _recent_start >= 0:
			# (as far as the slab can reach)
			var problem := field.problem_now(_recent_start, 0.6)
			var area := SLAB_AREA[problem.size] * MOST_SLAB if problem != null else 0.0
			if not field.know_round(field.world_of(_recent_start), AvalancheField.slab_reach(area), until_usec):
				return false
			_recent_flow = _start_recent(_recent_start)
			_recent_start = -1
			if Time.get_ticks_usec() >= until_usec and _recent_flow != null:
				return false
	while _recent_flow != null and not _recent_flow.finished:
		_recent_flow.step(0.2, terrain_service)
		if Time.get_ticks_usec() >= until_usec:
			return false
	if _recent_flow != null and not _recent_is_laid:
		if not _make_ready(_recent_flow, until_usec):
			return false
		# (looked at last of all: the climber has gone on in the meantime)
		if _is_in_the_way(_recent_flow, at_once):
			_edits.erase(_recent_flow.id)
			_recent_flow = null
	if _recent_flow == null and _recent_tries < 4:
		return false if until_usec != NEVER else _place_next_recent(until_usec, at_once)
	if _recent_flow != null:
		if not _recent_is_laid:
			_apply_terrain([_recent_flow], at_once)
			_recent_is_laid = true
			if Time.get_ticks_usec() >= until_usec:
				return false
		_show_settled(_recent_flow)
	_recent_flow = null
	_recent_is_laid = false
	_recent_dice = null
	_recent_places.remove_at(0)
	return true


## (with dice of its own: the day's are thrown for what happens on the way)
func _start_recent(start: int) -> AvalancheFlow:
	var dice := _rng
	_rng = _recent_dice
	var flow := _build_flow(start, true, PRESIM_PARCELS, 0.6)
	_rng = dice
	return flow


## An avalanche of the last day that reaches the summit or the camp, or, once the
## climber is on the way, one that would appear before their eyes
func _is_in_the_way(flow: AvalancheFlow, before_the_start: bool) -> bool:
	var spots: Array[Vector3] = [terrain_service.start_position, terrain_service.goal_position]
	var run := GameStateManager.current_run
	if run != null and run.is_full_route():
		spots.append(run.high_camp)
	for spot in spots:
		var flat := Vector2(spot.x, spot.z)
		if flow.debris_depth_at(flat) > AvalancheFlow.MIN_DEBRIS:
			return true
		for point in flow.slab_points:
			if point.distance_to(flat) < RECENT_CLEARANCE:
				return true
	if before_the_start:
		return false
	for point in flow.slab_points:
		if point.distance_to(_was_at) < RECENT_UNSEEN:
			return true
	for p in flow.positions:
		if Vector2(p.x, p.z).distance_to(_was_at) < RECENT_UNSEEN:
			return true
	return false


## Lay all of them that are still to come on the mountain now
func finish_recent_avalanches() -> void:
	_first_left = 0
	while not _recent_places.is_empty():
		_place_next_recent(NEVER, true)


# =============================================================================
# RELEASE
# =============================================================================

## Release the slope at a field cell. Returns the flow (null when nothing went)
func release(i: int, natural: bool, remote: bool = false) -> AvalancheFlow:
	var flow := _build_flow(i, natural, MAX_PARCELS)
	if flow == null:
		return null
	flows.append(flow)
	var visual := AvalancheVisual.new()
	visual.name = "Avalanche%d" % flow.id
	add_child(visual)
	visual.build(flow, terrain_service)
	_visuals[flow.id] = visual

	var pos := player.global_position
	var distance := Vector2(pos.x, pos.z).distance_to(Vector2(flow.origin.x, flow.origin.z))
	if natural:
		if distance < 350.0:
			EventBus.record_incident("avalanche_natural", {"size": flow.size, "distance": distance, "kind": AvalancheFlow.KIND_NAMES[flow.kind]})
			if distance < 150.0:
				player.say("A roar above. The slope is coming down.", 3.0)
			else:
				player.say("A distant roar. An avalanche runs somewhere on the mountain.", 3.0)
			_shake(0.12 if distance < 150.0 else 0.04)
	else:
		EventBus.record_incident("avalanche_triggered", {
			"size": flow.size,
			"remote": remote,
			"problem": AvalancheConditions.PROBLEM_NAMES.get(flow.problem_type, "loose"),
			"slope": field.slope[i],
		})
		if remote:
			player.say("The collapse runs away from you. A slope beside you breaks.", 3.5)
		elif flow.kind == AvalancheFlow.Kind.SLAB:
			player.say("A crack shoots across the slope above you. Everything moves.", 3.5)
		else:
			player.say("The snow around your feet starts to slide.", 3.0)
		_shake(0.35)
	EventBus.emit_camera_signal(GameEnums.CameraSignal.CRITICAL_MOMENT, 1.0)

	# Standing on the slab that broke: you go with it
	var flat := Vector2(pos.x, pos.z)
	if caught_flow == null and player.held_by == null:
		for point in flow.slab_points:
			if point.distance_to(flat) < AvalancheField.STEP * 0.9:
				_catch(flow)
				break
	avalanche_released.emit(flow)
	return flow


## A serac breaks off an icefall
func release_serac(i: int) -> AvalancheFlow:
	var p2 := field.world_of(i)
	var flow := AvalancheFlow.new()
	flow.id = _next_id
	_next_id += 1
	flow.natural = true
	flow.configure(AvalancheFlow.Kind.ICE, 2 if _rng.randf() < 0.4 else 1, 1.5, _rng.randi())
	flow.deposit_origin = Vector2(terrain_service.terrain_bounds_min.x, terrain_service.terrain_bounds_min.z)
	var down := field.downhill[i].normalized()
	var across := Vector2(-down.y, down.x)
	var blocks := 24 if flow.size == 1 else 50
	for k in range(blocks):
		var q := p2 + across * _rng.randf_range(-5.0, 5.0) + down * _rng.randf_range(-3.0, 3.0)
		var y := terrain_service.get_height_at(Vector3(q.x, 0.0, q.y))
		flow.add_parcel(Vector3(q.x, y + AvalancheFlow.FLOW_LIFT, q.y), _rng.randf_range(1.5, 4.0), Vector3(down.x, 0.0, down.y) * 2.0)
	flow.origin = Vector3(p2.x, terrain_service.get_height_at(Vector3(p2.x, 0.0, p2.y)), p2.y)
	flow.slab_points.append(p2)
	flows.append(flow)
	var visual := AvalancheVisual.new()
	visual.name = "Serac%d" % flow.id
	add_child(visual)
	visual.build(flow, terrain_service)
	_visuals[flow.id] = visual
	var pos := player.global_position
	var distance := Vector2(pos.x, pos.z).distance_to(p2)
	if distance < 350.0:
		EventBus.record_incident("serac_fall", {"distance": distance, "size": flow.size})
		player.say("A crack like a gunshot from the icefall. Ice is falling.", 3.0)
	avalanche_released.emit(flow)
	return flow


## Build the flow for a release at field cell i (null when the snow holds)
## (wet: how active the wet problems are, by default as they are now)
func _build_flow(i: int, natural: bool, max_parcels: int, wet: float = -1.0) -> AvalancheFlow:
	if wet < 0.0:
		wet = wet_activity()
	field.know_round(field.world_of(i), AvalancheField.STEP * 2.0)
	var problem := field.problem_now(i, wet)
	if problem == null:
		problem = field.pack_problem_at(i)
	if problem == null:
		return null
	var flow := AvalancheFlow.new()
	flow.id = _next_id
	_next_id += 1
	flow.natural = natural
	flow.problem_type = problem.type
	var size := problem.size
	if not natural and size > 1 and _rng.randf() < 0.4:
		size -= 1  # Most human-triggered slides are smaller than the worst case
	var kind := AvalancheFlow.Kind.SLAB
	if problem.type == AvalancheConditions.ProblemType.LOOSE_DRY:
		kind = AvalancheFlow.Kind.LOOSE
	elif problem.is_wet():
		kind = AvalancheFlow.Kind.WET
	var depth := problem.depth * _rng.randf_range(0.8, 1.2)
	flow.configure(kind, size, depth, _rng.randi())
	flow.deposit_origin = Vector2(terrain_service.terrain_bounds_min.x, terrain_service.terrain_bounds_min.z)

	var cells := PackedInt32Array()
	if problem.is_slab():
		cells = field.slab_area(i, SLAB_AREA[size] * _rng.randf_range(LEAST_SLAB, MOST_SLAB), wet)
	else:
		# Loose snow starts at a point and fans out, gathering snow as it goes
		cells.append(i)
		var cx := i % field.width
		var cz := i / field.width
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var n := (cz + dz) * field.width + (cx + dx)
				if (dx != 0 or dz != 0) and n >= 0 and n < field.slope.size() and field.snow[n] == 1 and field.slope[n] >= AvalancheField.MIN_RELEASE_SLOPE:
					cells.append(n)
	if cells.is_empty():
		return null

	# Parcels: one per cell, or shared out on big slabs
	var stride := maxi(1, int(ceil(float(cells.size()) / float(max_parcels))))
	var cell_volume := AvalancheField.STEP * AvalancheField.STEP * depth
	var top := Vector3(0.0, -INF, 0.0)
	for k in range(cells.size()):
		var c := cells[k]
		var p2 := field.world_of(c)
		flow.slab_points.append(p2)
		var y := terrain_service.get_height_at(Vector3(p2.x, 0.0, p2.y))
		if y > top.y:
			top = Vector3(p2.x, y, p2.y)
		if k % stride != 0:
			continue
		var jitter := Vector2(_rng.randf_range(-1.2, 1.2), _rng.randf_range(-1.2, 1.2))
		var q := p2 + jitter
		var qy := terrain_service.get_height_at(Vector3(q.x, 0.0, q.y))
		var down := field.downhill[c]
		var share := mini(stride, cells.size() - k)
		flow.add_parcel(Vector3(q.x, qy + AvalancheFlow.FLOW_LIFT, q.y), cell_volume * float(share), Vector3(down.x, 0.0, down.y) * 0.5)
	flow.origin = top
	if problem.is_slab():
		for c in field.crown_of(cells):
			flow.crown_points.append(field.world_of(c))
			flow.crown_downhill.append(field.downhill[c].normalized())
	return flow


# =============================================================================
# FLOWS
# =============================================================================

func _step_flows(delta: float) -> void:
	if flows.is_empty():
		return
	var steps := maxi(1, int(ceil(delta / SUBSTEP)))
	var dt := delta / float(steps)
	var done: Array[AvalancheFlow] = []
	for flow in flows:
		for _s in range(steps):
			flow.step(dt, terrain_service)
		var visual: AvalancheVisual = _visuals.get(flow.id)
		if visual != null:
			visual.update(flow, delta)
		# (one that has the climber in it goes on to the burial without a pause)
		if flow.finished and _make_ready(flow, NEVER if flow == caught_flow else Time.get_ticks_usec() + RECENT_BUDGET):
			done.append(flow)
	for flow in done:
		flows.erase(flow)
		_finish_flow(flow)


## The snow has stopped: carve the bed and the debris, settle the visuals
func _finish_flow(flow: AvalancheFlow) -> void:
	_apply_terrain([flow])
	if player.held_by == null:
		_lift_onto_debris()
	var visual: AvalancheVisual = _visuals.get(flow.id)
	if visual != null:
		visual.settle(flow, terrain_service)
	_remember_settled(flow)
	EventBus.record_decision("avalanche_stopped", {
		"size": flow.size,
		"runout_angle": flow.runout_angle(),
		"released": flow.released_volume,
		"entrained": flow.entrained_volume,
	})
	avalanche_stopped.emit(flow)
	if flow == caught_flow:
		_bury()


## The debris came to rest where a climber stands who is not in it, or not any
## more: the ground has risen over them, and they would fall through the mountain
func _lift_onto_debris() -> void:
	var pos := player.global_position
	if not terrain_service.has_terrain_at(pos):
		return
	var ground := terrain_service.get_height_at(pos)
	if pos.y >= ground:
		return
	player.global_position.y = ground + 0.1
	player.velocity.y = maxf(player.velocity.y, 0.0)
	player.jumped()
	# The feet were planted on the ground that was there before
	var body := player.get_node_or_null("AnimationController") as PlayerAnimationController
	if body != null:
		body.cut()


## What the snow that came down does to the ground: vertex key -> metres of height,
## metres of debris, and where the bed is that a slab slid off
class GroundEdit:
	var deltas := {}
	var debris := {}
	var beds := {}
	## The cells of the slab, and the chunks that are touched
	var slab := PackedInt32Array()
	var chunks: Array[Vector2i] = []


## Get everything ready that laying a flow on the ground needs (_apply_terrain),
## until this time: the debris spread out, the vertices it changes, and the ground
## there read as it is now. True when it is all there.
func _make_ready(flow: AvalancheFlow, until_usec: int) -> bool:
	while not flow.is_spread_out():
		flow.smooth_deposit()
		if Time.get_ticks_usec() >= until_usec:
			return false
	var edit: GroundEdit = _edits.get(flow.id)
	if edit == null:
		edit = _edit_by(flow)
		_edits[flow.id] = edit
		if Time.get_ticks_usec() >= until_usec:
			return false
	if edit.chunks.is_empty():
		edit.chunks = terrain_service.chunks_round(edit.deltas.keys())
	return terrain_service.read_ahead(edit.chunks, until_usec)


## The bed a slab slid off is lowered by the slab's thickness, the debris raised
## where it stopped
func _edit_by(flow: AvalancheFlow) -> GroundEdit:
	var edit := GroundEdit.new()
	if flow.kind == AvalancheFlow.Kind.SLAB or flow.kind == AvalancheFlow.Kind.WET:
		var nodes := {}
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for point in flow.slab_points:
			nodes[field.index_of(point)] = true
			lo = Vector2(minf(lo.x, point.x), minf(lo.y, point.y))
			hi = Vector2(maxf(hi.x, point.x), maxf(hi.y, point.y))
		var k_lo := terrain_service.vertex_key(lo - Vector2.ONE * AvalancheField.STEP)
		var k_hi := terrain_service.vertex_key(hi + Vector2.ONE * AvalancheField.STEP)
		for kz in range(k_lo.y, k_hi.y + 1):
			for kx in range(k_lo.x, k_hi.x + 1):
				var key := Vector2i(kx, kz)
				if nodes.has(field.index_of(terrain_service.vertex_position(key))):
					edit.deltas[key] = -flow.slab_depth
					edit.beds[key] = true
		edit.slab = PackedInt32Array(nodes.keys())
	for k in flow.deposit:
		var depth := flow.debris_depth(k)
		if depth < AvalancheFlow.MIN_DEBRIS:
			continue
		var key := terrain_service.vertex_key(flow.deposit_point(k))
		edit.deltas[key] = float(edit.deltas.get(key, 0.0)) + depth
		edit.debris[key] = float(edit.debris.get(key, 0.0)) + depth
	return edit


## Lay finished flows on the mountain. at_once: do not spread the work over the
## next frames
func _apply_terrain(finished: Array, at_once: bool = false) -> void:
	for flow: AvalancheFlow in finished:
		_make_ready(flow, NEVER)
		var edit: GroundEdit = _edits[flow.id]
		_edits.erase(flow.id)
		field.has_slid(edit.slab)
		terrain_service.apply_height_deltas(edit.deltas, edit.debris, edit.beds, "Avalanche", not at_once)


# =============================================================================
# CAUGHT
# =============================================================================

func _check_caught() -> void:
	if flows.is_empty() or player.held_by != null:
		return
	var pos := player.global_position
	for flow in flows:
		var here: Dictionary = flow.flow_at(pos, CATCH_RADIUS)
		if int(here.count) >= 2 and (here.velocity as Vector3).length() > CATCH_SPEED:
			if player.current_state == GameEnums.PlayerMovementState.ROPING:
				# The anchor holds; the snow pours over you
				player.say("The snow pours over you. The anchor holds.", 3.0)
				player._apply_impact_injury(0.2, (here.velocity as Vector3).length(), "avalanche", false)
				return
			_catch(flow)
			return


func _catch(flow: AvalancheFlow) -> void:
	caught_flow = flow
	caught_time = 0.0
	burial_depth = 0.1
	air_pocket = false
	buried = false
	_trauma_cooldown = 0.5
	_escape_dir = Vector2.ZERO
	pit_timer = -1.0
	if player.current_state == GameEnums.PlayerMovementState.ROPING:
		var rope := ServiceLocator.get_service("RopeService") as RopeService
		if rope != null:
			rope.stop_rope_work()
	# Skis are ripped off in the tumble
	if player.is_on_skis():
		player.set_footwear(GameEnums.Footwear.BOOTS)
	player.held_by = self
	player.velocity = Vector3.ZERO
	player.change_state(GameEnums.PlayerMovementState.CAUGHT)
	var has_airbag := player.gear_state != null and player.gear_state.has_item(GameEnums.GearType.AIRBAG)
	player.say("You're caught. Swim ({slide_initiate})%s!" % (" and pull the airbag" if has_airbag else ""), 3.0)
	EventBus.record_incident("avalanche_caught", {"size": flow.size, "natural": flow.natural})
	climber_caught.emit(flow)


func _update_caught(delta: float) -> void:
	var fatal := ServiceLocator.get_service("FatalEventManager") as FatalEventManager
	if fatal != null and fatal.is_in_fatal_sequence():
		return
	if GameStateManager.current_run != null:
		GameStateManager.current_run.travel_mode = RouteMetrics.MODE_ADRIFT
	if buried:
		_update_buried(delta)
		return
	caught_time += delta
	_trauma_cooldown -= delta
	var pos := player.global_position
	var flat := Vector2(pos.x, pos.z)
	var here: Dictionary = caught_flow.flow_at(pos, 6.0)
	var flow_velocity: Vector3 = here.velocity
	var speed := flow_velocity.length()
	var swim := player.input_handler.is_action_just_pressed("slide_initiate")
	var has_airbag := player.gear_state != null and player.gear_state.has_item(GameEnums.GearType.AIRBAG)

	# The airbag handle, then swimming
	if swim and has_airbag and not airbag_deployed and caught_time <= AIRBAG_WINDOW:
		airbag_deployed = true
		swim = false
		player.say("You pull the handle. The airbag bangs open.", 2.5)
		EventBus.record_decision("airbag_deployed", {})
	if swim and speed < POCKET_SPEED and not air_pocket and caught_time > 0.8:
		air_pocket = true
		player.say("You thrust a hand up and cup the other over your face.", 3.0)
		EventBus.record_decision("air_pocket", {})
	elif swim:
		burial_depth = maxf(0.0, burial_depth - SWIM_RATE * 0.35)
		player.add_fatigue(0.01)

	# Sinking in the moving snow; an airbag rises
	burial_depth += SINK_RATE * (speed / 10.0) * delta * _rng.randf_range(0.5, 1.5)
	if airbag_deployed:
		burial_depth = maxf(0.0, burial_depth - AIRBAG_LIFT * delta)
	burial_depth = clampf(burial_depth, 0.0, 3.0)

	# Fight across the flow toward its edge
	var push := player.movement.get_input_direction_world()
	var drift := Vector3.ZERO
	if push != Vector3.ZERO and speed > 0.5:
		var along := flow_velocity / speed
		var across := push - along * push.dot(along)
		if across.length() > 0.3:
			drift = across.normalized() * ESCAPE_DRIFT * (0.5 if burial_depth > 0.6 else 1.0)
	var move := flow_velocity + drift
	if int(here.count) == 0:
		# Out of the moving snow: thrown clear at the edge
		_free("You claw out at the edge of the slide.", true)
		return
	var next := pos + move * delta
	if not terrain_service.has_terrain_at(next):
		next = pos  # The snow piles up at the edge of the world, and you with it
	next.y = terrain_service.get_height_at(next) + AvalancheFlow.FLOW_LIFT - minf(burial_depth, 1.2) * 0.5
	player.global_position = next
	player.velocity = Vector3.ZERO

	# What the snow carries you into
	if _trauma_cooldown <= 0.0 and speed > 6.0:
		_check_trauma(next, speed)
	if player.body_state != null:
		player.body_state.cold_exposure = minf(1.0, player.body_state.cold_exposure + 0.002 * delta)


func _check_trauma(pos: Vector3, speed: float) -> void:
	var scatter := terrain_service.scatter
	if scatter != null:
		var flat := Vector2(pos.x, pos.z)
		for obj in scatter.get_objects_near(pos, TRAUMA_SEARCH):
			if obj.collider_radius <= 0.0 or obj.collider_height < TRAUMA_HEIGHT or obj.distance_to(flat) > obj.collider_radius + TRAUMA_REACH:
				continue
			_trauma_cooldown = 1.0
			var kind := obj.get_kind_name()
			var serious := speed > 11.0
			player._apply_impact_injury(clampf(0.25 + (speed - 6.0) / 15.0, 0.2, 0.9), speed, kind, serious)
			player.say("The snow slams you into a %s." % TerrainScatter.noun_for(kind), 2.5)
			_shake(0.3)
			return
	var cell := terrain_service.get_cell_at(pos)
	if cell != null and cell.is_cliff and speed > 9.0 and _rng.randf() < 0.4:
		_trauma_cooldown = 1.5
		player._apply_landing_injury(clampf(0.3 + (speed - 9.0) / 20.0, 0.3, 0.9), speed)
		player.say("Over a rock band. You hit hard.", 2.5)
		_shake(0.35)


## The snow stopped with the climber in it: how deep?
func _bury() -> void:
	var pos := player.global_position
	var flat := Vector2(pos.x, pos.z)
	var debris := caught_flow.debris_depth_at(flat)
	var depth := minf(burial_depth, debris + 0.1)
	caught_flow = null
	burial_depth = depth
	var ground := terrain_service.get_height_at(pos)
	if depth < SURFACE_DEPTH:
		player.global_position = Vector3(pos.x, ground + 0.1, pos.z)
		player.jumped()
		_free("The snow stops. You are on top of the debris.", false)
		return
	buried = true
	dig_progress = 0.0
	_deep_wait = 0.0
	air_left = POCKET_AIR_MINUTES if air_pocket else AIR_MINUTES
	player.global_position = Vector3(pos.x, ground - depth + 0.9, pos.z)
	player.jumped()
	EventBus.record_incident("avalanche_burial", {"depth": depth, "air_pocket": air_pocket, "airbag": airbag_deployed})
	climber_buried.emit(depth)
	if depth < PARTIAL_DEPTH:
		player.say("Buried to the waist and set like concrete. Dig ({slide_initiate})!", 3.0)
	elif depth < DEEP_BURIAL:
		if depth >= HEAD_UNDER_DEPTH:
			player.say("Dark, and the snow is setting. Dig toward the light ({slide_initiate}), and keep your breath.", 4.0)
		else:
			player.say("Buried to the chest. Your face is clear. Dig ({slide_initiate})!", 3.0)
	else:
		player.say("Buried deep. You cannot move a finger.", 4.0)


func _update_buried(delta: float) -> void:
	var game_minutes := delta * GameEnums.TIME_SCALE / 60.0
	if player.body_state != null:
		player.body_state.cold_exposure = minf(1.0, player.body_state.cold_exposure + 0.003 * delta)
	if burial_depth >= DEEP_BURIAL:
		_deep_wait += delta
		if _deep_wait >= DEEP_WAIT:
			_resolve_deep_burial()
		return
	if burial_depth >= HEAD_UNDER_DEPTH:
		air_left -= game_minutes
		if air_left <= 0.0:
			_asphyxia()
			return
	if player.input_handler.is_action_just_pressed("slide_initiate") or player.input_handler.is_action_just_pressed("probe"):
		dig_stroke()


## One stroke of digging yourself out
func dig_stroke() -> void:
	if not buried:
		return
	var strokes := maxf(burial_depth * DIG_STROKES_PER_METRE, 4.0)
	if air_pocket:
		strokes *= 0.5  # A hand already up
	if player.gear_state != null and player.gear_state.has_item(GameEnums.GearType.SHOVEL_PROBE) and burial_depth < HEAD_UNDER_DEPTH:
		strokes *= 0.7  # Arms free enough to reach the shovel
	dig_progress = minf(1.0, dig_progress + 1.0 / strokes)
	player.add_fatigue(0.004)
	if dig_progress >= 1.0:
		var pos := player.global_position
		player.global_position = Vector3(pos.x, terrain_service.get_height_at(pos) + 0.1, pos.z)
		player.jumped()
		EventBus.record_decision("dug_out", {"depth": burial_depth})
		_free("You drag yourself out of the debris.", false)


## Deep burial: only rescuers can help, and only if someone saw it
func _resolve_deep_burial() -> void:
	var pos := player.global_position
	var witnessed_chance := 0.2
	if terrain_service.corridor.size() >= 2:
		var corridor_distance := INF
		for point in terrain_service.corridor:
			corridor_distance = minf(corridor_distance, Vector2(point.x, point.z).distance_to(Vector2(pos.x, pos.z)))
		if corridor_distance < 60.0:
			witnessed_chance = 0.5  # Other parties on the normal route
	var witnessed := _rng.randf() < witnessed_chance
	var transceiver := player.gear_state != null and player.gear_state.has_item(GameEnums.GearType.TRANSCEIVER)
	if not witnessed:
		_asphyxia()
		return
	var minutes := _rng.randf_range(12.0, 25.0) if transceiver else _rng.randf_range(45.0, 120.0)
	var survival := burial_survival(minutes, air_pocket)
	if _rng.randf() < survival:
		buried = false
		_release_player()
		var how := "homing on your transceiver" if transceiver else "with a probe line"
		EventBus.record_decision("avalanche_rescue", {"minutes": minutes, "transceiver": transceiver})
		GameStateManager.complete_run(GameEnums.ResolutionType.RESCUE, "Dug out of avalanche debris after %d minutes by a party %s" % [roundi(minutes), how])
	else:
		_asphyxia()


## Survival against burial time (game minutes): the curve from avalanche
## burial statistics. Most survive the first quarter hour; asphyxia takes
## most of the rest by 35 minutes, unless an air pocket buys time.
static func burial_survival(minutes: float, pocket: bool) -> float:
	if minutes <= 18.0:
		return lerpf(0.95, 0.91, minutes / 18.0)
	if minutes <= 35.0:
		return lerpf(0.91, 0.6 if pocket else 0.34, (minutes - 18.0) / 17.0)
	if minutes <= 90.0:
		return lerpf(0.6 if pocket else 0.34, 0.4 if pocket else 0.07, (minutes - 35.0) / 55.0)
	return lerpf(0.4 if pocket else 0.07, 0.03, clampf((minutes - 90.0) / 60.0, 0.0, 1.0))


func _asphyxia() -> void:
	buried = false
	var pos := player.global_position
	EventBus.record_incident("avalanche_fatal", {"depth": burial_depth})
	var fatal := ServiceLocator.get_service("FatalEventManager") as FatalEventManager
	if fatal != null:
		fatal.trigger_avalanche(pos)
	else:
		_release_player()
		GameStateManager.complete_run(GameEnums.ResolutionType.FATALITY, "Buried in avalanche debris")


func _free(message: String, at_edge: bool) -> void:
	caught_flow = null
	buried = false
	burial_depth = 0.0
	_release_player()
	player.say(message, 3.0)
	var next := PlayerStateMachine._back_on_feet(player)
	player.change_state(next)
	EventBus.record_decision("avalanche_survived", {"edge": at_edge, "airbag": airbag_deployed})
	climber_freed.emit()


func _release_player() -> void:
	if is_instance_valid(player) and player.held_by == self:
		player.held_by = null
		player.velocity = Vector3.ZERO


# =============================================================================
# SNOW PIT
# =============================================================================

func _update_pit(delta: float) -> void:
	if pit_timer >= 0.0:
		if player.current_state != GameEnums.PlayerMovementState.STANDING or player.input_handler.move_input.length() > 0.5:
			pit_timer = -1.0
			player.say("You leave the pit half dug.", 2.0)
			return
		pit_timer -= delta
		if pit_timer < 0.0:
			snow_pit_result()
		return
	if player.input_handler.is_action_just_pressed("snow_pit"):
		start_pit()


func start_pit() -> void:
	if player.gear_state == null or not player.gear_state.has_item(GameEnums.GearType.SHOVEL_PROBE):
		player.say("You need a shovel to dig a pit.", 2.0)
		return
	if player.current_state != GameEnums.PlayerMovementState.STANDING:
		player.say("Stand still on the snow to dig a pit.", 2.0)
		return
	var cell := player.current_cell
	if cell == null or not TractionModel.is_snow(cell.surface_type):
		player.say("No snow here to test.", 2.0)
		return
	pit_timer = PIT_TIME
	player.say("You dig a pit and isolate a column (stand still).", 2.5)


## The extended column test where the climber stands: taps to fracture,
## and whether the crack runs across the column
func snow_pit_result() -> String:
	pit_timer = -1.0
	var pos := player.global_position
	var i := field.index_of(Vector2(pos.x, pos.z))
	field.know(i)
	var problem := field.pack_problem_at(i)
	var value := clampf(field.pack[i] * loading, 0.0, 1.0)
	var wet_problem := field.problem_now(i, wet_activity())
	var text := ""
	if problem == null:
		problem = field.problem_now(i, 0.0)
		value = clampf(field.dry[i], 0.0, 1.0)
	if problem == null or value < 0.12:
		text = "ECTX. Nothing fractures: the snowpack is well bonded here."
	else:
		var depth_cm := roundi(problem.depth * 100.0)
		if value > 0.55:
			text = "ECTP %d. The column fails and the crack runs clean across, %d cm down. Unstable." % [clampi(roundi(11.0 - value * 10.0), 1, 10), depth_cm]
		elif value > 0.35:
			text = "ECTP %d. It propagates, with effort, on a layer %d cm down. Suspect." % [clampi(roundi(28.0 - value * 30.0), 11, 22), depth_cm]
		else:
			text = "ECTN %d. A layer %d cm down fractures but does not propagate." % [clampi(roundi(30.0 - value * 30.0), 12, 30), depth_cm]
	if wet_problem != null and wet_problem.is_wet() and wet_activity() > 0.5:
		text += " The surface snow is wet and weakening."
	player.say(text, 6.0)
	EventBus.record_decision("snow_pit", {"result": text, "instability": value})
	pit_dug.emit(text)
	return text


# =============================================================================
# EFFECTS
# =============================================================================

func _shake(amount: float) -> void:
	var camera := player.camera_pivot as PlayerCamera
	if camera != null:
		camera.add_shake(amount)


## Dark crack lines racing out across the snow from the climber
func _spawn_cracks(origin: Vector3) -> void:
	var cracks := ShootingCracks.new()
	cracks.name = "ShootingCracks"
	var cell := terrain_service.get_cell_at(origin)
	var down := Vector2(cell.slope_direction.x, cell.slope_direction.z).normalized() if cell != null else Vector2.DOWN
	if down.length_squared() < 0.01:
		down = Vector2.DOWN
	var across := Vector2(-down.y, down.x)
	for branch in range(3):
		var dir := (across * (1.0 if branch % 2 == 0 else -1.0) + down * _rng.randf_range(-0.4, 0.4)).normalized()
		var p := Vector2(origin.x, origin.z)
		var length := _rng.randf_range(8.0, 18.0)
		var travelled := 0.0
		while travelled < length:
			dir = dir.rotated(_rng.randf_range(-0.35, 0.35)).normalized()
			var q := p + dir * 1.0
			cracks.add_piece(p, q, terrain_service)
			p = q
			travelled += 1.0
	cracks.draw_lines()
	add_child(cracks)
	_cracks.append(cracks)


## The ground has changed: a slab slid off, debris came to rest, a bridge
## fell in. The cracks in that snow are gone with it
func _on_terrain_updated() -> void:
	# (a vertex takes the ground along as far as the next one)
	var changed := terrain_service.changed_area.grow(terrain_service.chunk_size / float(terrain_service.chunk_resolution))
	var left: Array[ShootingCracks] = []
	for cracks in _cracks:
		if not is_instance_valid(cracks):
			continue
		if cracks.area.intersects(changed):
			cracks.follow_ground(terrain_service)
		if cracks.ends.is_empty():
			cracks.queue_free()
		else:
			left.append(cracks)
	_cracks = left


## One of everything an avalanche shows, for BrowserHost.rehearse: a browser would
## stop to make the programs for it when the first slope lets go
func get_drawn_later() -> Array[GeometryInstance3D]:
	var cracks := ShootingCracks.new()
	var crown := MeshInstance3D.new()
	crown.material_override = AvalancheVisual.crown_material()
	var blocks := MultiMeshInstance3D.new()
	blocks.multimesh = MultiMesh.new()
	blocks.multimesh.mesh = AvalancheVisual.block_mesh(false)
	var cloud := CPUParticles3D.new()
	cloud.emitting = false
	cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cloud.mesh = AvalancheVisual.puff_mesh()
	return [cracks, crown, blocks, cloud]


# =============================================================================
# QUERIES
# =============================================================================

func is_caught() -> bool:
	return caught_flow != null or buried


func is_buried() -> bool:
	return buried


func is_running() -> bool:
	return not flows.is_empty()


## HUD activity text ("" when nothing avalanche-related is happening)
func get_activity_text() -> String:
	if buried:
		if burial_depth >= DEEP_BURIAL:
			return "Buried deep"
		var text := "Buried, digging %d%%" % roundi(dig_progress * 100.0)
		if burial_depth >= HEAD_UNDER_DEPTH:
			text += " (air: %d min)" % maxi(0, roundi(air_left))
		return text
	if caught_flow != null:
		return "Caught in an avalanche"
	if pit_timer >= 0.0:
		return "Digging a snow pit %d%%" % roundi((1.0 - pit_timer / PIT_TIME) * 100.0)
	return ""


# =============================================================================
# VISUALS
# =============================================================================

## The cracks of one warning: dark lines on the snow, in pieces of a metre
class ShootingCracks extends MeshInstance3D:
	## How far above the snow the lines lie, and half their width (metres)
	const LIFT := 0.03
	const HALF_WIDTH := 0.04
	## Ground that drops further than this under a piece took the cracked snow
	## with it (metres; the thinnest slabs are a little thicker)
	const DROP := 0.1

	## Where each piece begins and ends, two points a piece
	var ends: PackedVector3Array = PackedVector3Array()
	## The ground they run over, seen from above
	var area: Rect2 = Rect2()

	func _init() -> void:
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(0.22, 0.27, 0.34)
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		material_override = material

	func add_piece(from: Vector2, to: Vector2, terrain: TerrainService) -> void:
		for p in [from, to]:
			ends.append(Vector3(p.x, terrain.get_height_at(Vector3(p.x, 0.0, p.y)) + LIFT, p.y))

	## Drop the pieces whose snow slid off or was buried; where it only
	## settled, they stay on its surface
	func follow_ground(terrain: TerrainService) -> void:
		var left := PackedVector3Array()
		for i in range(0, ends.size(), 2):
			var from := ends[i]
			var to := ends[i + 1]
			var from_ground := terrain.get_height_at(from)
			var to_ground := terrain.get_height_at(to)
			var highest := maxf(from.y - from_ground, to.y - to_ground)
			var lowest := minf(from.y - from_ground, to.y - to_ground)
			if highest > DROP or lowest < 0.0:
				continue
			left.append(Vector3(from.x, from_ground + LIFT, from.z))
			left.append(Vector3(to.x, to_ground + LIFT, to.z))
		if left != ends:
			ends = left
			draw_lines()

	func draw_lines() -> void:
		mesh = null
		if ends.is_empty():
			return
		area = Rect2(ends[0].x, ends[0].z, 0.0, 0.0)
		var verts := PackedVector3Array()
		for i in range(0, ends.size(), 2):
			var a := ends[i]
			var b := ends[i + 1]
			area = area.expand(Vector2(a.x, a.z)).expand(Vector2(b.x, b.z))
			var side := Vector3(a.z - b.z, 0.0, b.x - a.x).normalized() * HALF_WIDTH
			verts.append_array([a - side, b - side, b + side, a - side, b + side, a + side])
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		var lines := ArrayMesh.new()
		lines.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh = lines


## Powder cloud, tumbling blocks and the crown wall of one avalanche (its
## roar belongs to HazardAudioManager, which follows the same flow)
class AvalancheVisual extends Node3D:
	const BLOCKS_PER_PARCEL := 3
	const MAX_BLOCKS := 480

	var cloud: CPUParticles3D = null
	var blocks: MultiMeshInstance3D = null
	## Each block follows a parcel at an offset, with its own size and spin
	var block_parcel: PackedInt32Array = PackedInt32Array()
	var block_offset: PackedVector3Array = PackedVector3Array()
	var block_scale: PackedFloat32Array = PackedFloat32Array()
	var spin: PackedVector3Array = PackedVector3Array()
	var time: float = 0.0
	var _emit_timer: float = 0.0

	func build(flow: AvalancheFlow, terrain: TerrainService) -> void:
		_build_crown(flow, terrain)
		_build_blocks(flow)
		if flow.kind != AvalancheFlow.Kind.ICE:
			_build_cloud(flow)

	## A finished avalanche seen later: crown and settled debris blocks only
	func build_static(flow: AvalancheFlow, terrain: TerrainService) -> void:
		_build_crown(flow, terrain)
		_build_blocks(flow)
		settle(flow, terrain)

	func update(flow: AvalancheFlow, delta: float) -> void:
		time += delta
		var front: Dictionary = flow.front()
		var speed := (front.velocity as Vector3).length()
		if cloud != null:
			_emit_timer -= delta
			var fast := 0
			if _emit_timer <= 0.0:
				_emit_timer = 0.1
				fast = _update_emission(flow)
				cloud.emitting = fast > 0 and speed > 4.0 and not flow.finished
		if blocks != null:
			var mm := blocks.multimesh
			for k in range(block_parcel.size()):
				var i := block_parcel[k]
				if flow.moving[i] == 0:
					continue
				var b := Basis.from_euler(spin[k] * time).scaled(Vector3.ONE * block_scale[k])
				var p := flow.positions[i] + block_offset[k]
				mm.set_instance_transform(k, Transform3D(b, p))

	## Blocks come to rest on the new debris surface
	func settle(flow: AvalancheFlow, terrain: TerrainService) -> void:
		if cloud != null:
			cloud.emitting = false
		if blocks != null:
			var mm := blocks.multimesh
			for k in range(block_parcel.size()):
				var p := flow.positions[block_parcel[k]] + block_offset[k] * 1.6
				p.y = terrain.get_height_at(p) + 0.12 * block_scale[k]
				var b := Basis.from_euler(spin[k] * 3.0).scaled(Vector3.ONE * block_scale[k])
				mm.set_instance_transform(k, Transform3D(b, p))

	## Powder rises off the fast-moving snow, not one point; returns how many
	## places it rises from (0: the cloud stops)
	func _update_emission(flow: AvalancheFlow) -> int:
		var points := PackedVector3Array()
		var origin := cloud.global_position
		var step := maxi(1, flow.positions.size() / 48)
		for i in range(0, flow.positions.size(), step):
			if flow.moving[i] == 1 and flow.velocities[i].length() > 4.0:
				points.append(flow.positions[i] - origin + Vector3(0.0, 1.2, 0.0))
		if not points.is_empty():
			cloud.emission_points = points
		return points.size()

	func _build_blocks(flow: AvalancheFlow) -> void:
		if flow.positions.is_empty():
			return
		var per_parcel := clampi(MAX_BLOCKS / flow.positions.size(), 1, BLOCKS_PER_PARCEL)
		var rng := RandomNumberGenerator.new()
		rng.seed = flow.id * 7919
		var ice := flow.kind == AvalancheFlow.Kind.ICE
		for i in range(flow.positions.size()):
			for _b in range(per_parcel):
				if block_parcel.size() >= MAX_BLOCKS:
					break
				block_parcel.append(i)
				block_offset.append(Vector3(rng.randf_range(-1.3, 1.3), rng.randf_range(-0.2, 0.4), rng.randf_range(-1.3, 1.3)))
				block_scale.append(rng.randf_range(0.6, 1.6) * (1.6 if ice else 1.0))
				spin.append(Vector3(rng.randf_range(-3.0, 3.0), rng.randf_range(-3.0, 3.0), rng.randf_range(-3.0, 3.0)))
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = block_mesh(ice)
		mm.instance_count = block_parcel.size()
		for k in range(block_parcel.size()):
			var b := Basis.from_euler(spin[k]).scaled(Vector3.ONE * block_scale[k])
			mm.set_instance_transform(k, Transform3D(b, flow.positions[block_parcel[k]] + block_offset[k]))
		blocks = MultiMeshInstance3D.new()
		blocks.name = "Blocks"
		DrawnMotion.moves_with_ticks(blocks)
		blocks.multimesh = mm
		add_child(blocks)

	static func block_mesh(ice: bool) -> Mesh:
		var mesh := BoxMesh.new()
		mesh.size = Vector3(0.75, 0.5, 0.6)
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(0.72, 0.84, 0.95) if ice else Color(0.94, 0.96, 0.99)
		material.roughness = 0.4 if ice else 0.95
		mesh.material = material
		return mesh

	func _build_cloud(flow: AvalancheFlow) -> void:
		cloud = CPUParticles3D.new()
		cloud.name = "PowderCloud"
		cloud.amount = 340 if flow.size >= 2 else 140
		cloud.lifetime = 4.0
		cloud.local_coords = false
		cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		cloud.mesh = puff_mesh()
		cloud.emission_shape = CPUParticles3D.EMISSION_SHAPE_POINTS
		cloud.emission_points = PackedVector3Array([Vector3.ZERO])
		cloud.direction = Vector3.UP
		cloud.spread = 60.0
		cloud.initial_velocity_min = 1.5
		cloud.initial_velocity_max = 4.0 + float(flow.size) * 1.5
		cloud.gravity = Vector3(0.0, -0.3, 0.0)
		cloud.damping_min = 0.3
		cloud.damping_max = 1.0
		cloud.scale_amount_min = 1.0
		cloud.scale_amount_max = 2.5 + float(flow.size) * 0.8
		var curve := Curve.new()
		curve.max_value = 1.6  # Newer versions of Godot hold a curve to it
		curve.add_point(Vector2(0.0, 0.5))
		curve.add_point(Vector2(1.0, 1.6))
		cloud.scale_amount_curve = curve
		var ramp := Gradient.new()
		ramp.set_color(0, Color(1.0, 1.0, 1.0, 0.85))
		ramp.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
		cloud.color_ramp = ramp
		# Starts once the snow is moving (update() turns it on). The node sits
		# well under the slope: emission points are relative to it, and the
		# renderer draws a stray quad at the node itself on some drivers
		cloud.emitting = false
		add_child(cloud)
		cloud.global_position = flow.origin - Vector3(0.0, 80.0, 0.0)

	static func puff_mesh() -> Mesh:
		var quad := QuadMesh.new()
		quad.size = Vector2(7.0, 7.0)
		var puff := GradientTexture2D.new()
		puff.fill = GradientTexture2D.FILL_RADIAL
		puff.fill_from = Vector2(0.5, 0.5)
		puff.fill_to = Vector2(1.0, 0.5)
		var soft := Gradient.new()
		soft.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
		soft.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
		puff.gradient = soft
		var material := StandardMaterial3D.new()
		# Particle billboards keep each particle's scale (unspawned ones stay hidden)
		material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.vertex_color_use_as_albedo = true
		material.albedo_texture = puff
		material.albedo_color = EnvironmentVisuals.dim(Color(0.97, 0.98, 1.0, 1.0))
		material.disable_receive_shadows = true
		material.disable_fog = true
		quad.material = material
		return quad

	## The fracture face: a white wall where the slab broke away
	func _build_crown(flow: AvalancheFlow, terrain: TerrainService) -> void:
		if flow.crown_points.is_empty():
			return
		var verts := PackedVector3Array()
		var normals := PackedVector3Array()
		for k in range(flow.crown_points.size()):
			var c := flow.crown_points[k]
			var d := flow.crown_downhill[k]
			if d.length_squared() < 0.01:
				continue
			var at := c - d * (AvalancheField.STEP * 0.5)
			var across := Vector2(-d.y, d.x) * (AvalancheField.STEP * 0.6)
			var a2 := at - across
			var b2 := at + across
			var top_a := terrain.get_height_at(Vector3(a2.x, 0.0, a2.y))
			var top_b := terrain.get_height_at(Vector3(b2.x, 0.0, b2.y))
			var depth := flow.slab_depth
			var a_top := Vector3(a2.x, top_a + 0.02, a2.y)
			var b_top := Vector3(b2.x, top_b + 0.02, b2.y)
			var a_low := Vector3(a2.x, top_a - depth, a2.y)
			var b_low := Vector3(b2.x, top_b - depth, b2.y)
			# Lit like the snow around it (a crown takes the sky's light too)
			var n := Vector3(d.x * 0.6, 1.0, d.y * 0.6).normalized()
			verts.append_array([a_top, b_top, b_low, a_top, b_low, a_low])
			for _v in range(6):
				normals.append(n)
		if verts.is_empty():
			return
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var wall := MeshInstance3D.new()
		wall.name = "Crown"
		wall.mesh = mesh
		wall.material_override = crown_material()
		add_child(wall)

	static func crown_material() -> StandardMaterial3D:
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(0.86, 0.91, 0.97)
		material.roughness = 0.9
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		return material
