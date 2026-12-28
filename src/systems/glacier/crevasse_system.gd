class_name CrevasseSystem
extends Node
## Crevasses during a descent: snow bridges that give way, falls into the
## slot, climbing out, and probing ahead with the axe.
##
## Bridges. Standing on a hidden crevasse's snow bridge has a collapse hazard
## per second that grows steeply as the bridge thins (GlacierField bridge
## strength), doubles in the afternoon warmth and eases in the cold, and is
## far lower on skis (the load is spread) or lying in a glissade. When a
## bridge goes, TerrainService carves that stretch of the crevasse open down
## to the debris it leaves (4-8.5 m), and the climber falls in for real:
## physics, landing on soft debris, an injury likely.
##
## In the slot. With an axe and crampons on, pushing against a wall climbs
## out: front points and pick, about 0.2 m/s, tiring, and a tired climber can
## skate back down. Without them there is no way up the ice; after a long
## wait the run ends in a rescue.
##
## Probing (G). The climber plunges the axe shaft (or a ski pole, or an avalanche probe) into the
## snow ahead: a hollow bridge within reach is found and a dark probe hole
## left in the snow. Nothing on the mountain is labelled; what the climber
## learns is what the shaft tells them, and the faint sag a bridge leaves.

# =============================================================================
# CONSTANTS
# =============================================================================

## Collapse hazard per second: HAZARD_BASE * exp(HAZARD_RISE * (1 - strength))
## A thin bridge (0.2) goes in about a second under a walker; a thick one
## (0.85) holds a crossing nearly always
const HAZARD_BASE := 0.012
const HAZARD_RISE := 5.5
## Load spread: on skis, lying in a slide
const SKI_LOAD := 0.35
const SLIDE_LOAD := 0.5
## Depth of the debris a fallen bridge leaves (metres below the surface)
const DEBRIS_DEPTH_MIN := 4.0
const DEBRIS_DEPTH_MAX := 8.5
## Below the lip by this much counts as down in the slot (metres)
const IN_SLOT_DEPTH := 1.8
## Farther than this over the snow, a climber in there is holding on to nothing (metres)
const CLING_REACH := 1.0
## Front-pointing up an ice wall (m/s real), fatigue per metre climbed
const CLIMB_SPEED := 0.22
const CLIMB_FATIGUE_PER_METRE := 0.012
## Back down the wall when the points of a spent climber skate (m/s)
const SKATE_SPEED := 4.0
## Share of climb_progress that is the wall, before the walk up over the lip
const WALL_SHARE := 0.85
## A metre along the snow is as much work as this many metres up the wall
const ALONG_THE_SNOW := 0.35
## The wall ends where the way on is flatter than this (rise over run)
const LIP_GRADIENT := 0.99
## Where the climber is set down, in metres from the slot's edge: no nearer than
## the first, no farther than the second, and looked for in steps of the third
const SET_DOWN_NEAREST := 1.4
const SET_DOWN_FARTHEST := 6.0
const SET_DOWN_STEP := 0.6
## Steeper than this (degrees) and the climber soon comes off
const FACE_SLOPE := 45.0
## A face is worth going farther across only for one this much gentler (degrees):
## the next spot may be down a cliff
const WORTH_GOING_ON := 5.0
## Getting up on the lip takes at least this much work (metres of wall)
const LIP_WORK := 0.8
## Clear of the snow on the way over it, and when set down (metres)
const CLEARANCE := 0.1
## Probing: how long it takes, how far ahead the shaft reaches (metres)
const PROBE_TIME := 1.2
const PROBE_REACH := 3.0
## A probe hole lies this far above the snow (metres, clear of its surface)
const PROBE_HOLE_LIFT := 0.01
## Ground that drops further than this under a probe hole took the hole with it (metres)
const PROBE_HOLE_DROP := 0.3

# =============================================================================
# SIGNALS
# =============================================================================

signal crevasse_fall(crevasse: GlacierField.Crevasse)
signal climbed_out(crevasse: GlacierField.Crevasse)
signal probed(found: bool)

# =============================================================================
# STATE
# =============================================================================

## Real seconds trapped without the means to climb before the run ends in a rescue
@export var trapped_rescue_time: float = 150.0

## Climbing speed up the ice (m/s real; CLIMB_SPEED unless tuned)
@export var climb_speed: float = CLIMB_SPEED

var terrain_service: TerrainService = null
var player: PlayerController = null

## The crevasse the climber is down in (null when not in one)
var in_crevasse: GlacierField.Crevasse = null
## Climbing out (the climber is held and moved up the wall)
var climbing: bool = false
var climb_progress: float = 0.0
## Off the points, on the way back down the wall
var skating: bool = false
## Probing ahead (seconds left, -1 when not)
var probe_timer: float = -1.0
var trapped_time: float = 0.0

## The way out, corner by corner, and the work done at each (metres of wall)
var _way: PackedVector3Array = []
var _work: PackedFloat32Array = []
## The work done where the wall ends and the lip begins
var _wall_work: float = 1.0
var _climb_crevasse: GlacierField.Crevasse = null
var _told_trapped: bool = false
var _probe_holes: Array[Node3D] = []
var _rng := RandomNumberGenerator.new()


# =============================================================================
# LIFECYCLE
# =============================================================================

func _ready() -> void:
	ServiceLocator.register_service("CrevasseSystem", self)
	_rng.randomize()
	EventBus.run_started.connect(_on_run_started)
	EventBus.run_ended.connect(_on_run_ended)
	# After the climber's own physics step, so a climb places them last
	process_physics_priority = 10


func _on_run_started(_run: RunContext) -> void:
	_reset()


func _on_run_ended(_run: RunContext, _outcome: GameEnums.ResolutionType) -> void:
	_release_climb()
	probe_timer = -1.0


func _reset() -> void:
	_release_climb()
	_out_of_the_slot()
	probe_timer = -1.0
	for hole in _probe_holes:
		if is_instance_valid(hole):
			hole.queue_free()
	_probe_holes.clear()


func _out_of_the_slot() -> void:
	in_crevasse = null
	trapped_time = 0.0
	_told_trapped = false


func _resolve() -> bool:
	if not is_instance_valid(terrain_service):
		terrain_service = ServiceLocator.get_service("TerrainService") as TerrainService
		if terrain_service != null:
			terrain_service.terrain_updated.connect(_on_terrain_updated)
	if not is_instance_valid(player):
		player = ServiceLocator.get_service("PlayerController") as PlayerController
	return terrain_service != null and player != null and player.is_inside_tree()


func _physics_process(delta: float) -> void:
	if GameStateManager.current_state != GameEnums.GameState.DESCENT or not GameStateManager.is_run_active():
		return
	if not _resolve():
		return
	var glacier := terrain_service.glacier
	if glacier == null:
		# (they may have been down a slot of the mountain before this one)
		_out_of_the_slot()
		return

	if climbing:
		_update_climb(delta)
		return

	var pos := player.global_position
	var flat := Vector2(pos.x, pos.z)
	_update_probe(delta, flat, glacier)

	var slot := glacier.crevasse_at(flat, 0.6)
	if slot != null and not slot.is_bridged_at(flat) and pos.y < slot.lip_height_at(flat) - IN_SLOT_DEPTH:
		_update_in_slot(slot, flat, delta)
		return
	_out_of_the_slot()

	if slot != null and slot.is_bridged_at(flat) and player.is_on_floor():
		_check_bridge(slot, flat, delta)


# =============================================================================
# BRIDGES
# =============================================================================

## Collapse hazard per second for the climber standing on this bridge now
func collapse_hazard(slot: GlacierField.Crevasse) -> float:
	var hazard := HAZARD_BASE * exp(HAZARD_RISE * (1.0 - clampf(slot.bridge_strength, 0.0, 1.0)))
	return hazard * _temperature_factor() * _load_factor()


func _check_bridge(slot: GlacierField.Crevasse, flat: Vector2, delta: float) -> void:
	if player.current_state == GameEnums.PlayerMovementState.ROPING or player.held_by != null:
		return
	var chance := 1.0 - exp(-collapse_hazard(slot) * delta)
	if _rng.randf() < chance:
		collapse_bridge(slot, flat)


## The bridge under the climber gives way: carve the slot open, fall in
func collapse_bridge(slot: GlacierField.Crevasse, flat: Vector2) -> void:
	var where := slot.locate(flat)
	var seg := int(where.z)
	var centre := slot.points[seg].lerp(slot.points[seg + 1], where.y)
	var depth := minf(_rng.randf_range(DEBRIS_DEPTH_MIN, DEBRIS_DEPTH_MAX), slot.depth)
	EventBus.diegetic_message.emit("The snow drops away beneath you.", 3.0)
	EventBus.record_incident("crevasse_fall", {
		"width": slot.width,
		"depth": depth,
		"bridge_strength": slot.bridge_strength,
		"kind": GlacierField.CrevasseKind.keys()[slot.kind]
	})
	terrain_service.carve_crevasse_section(slot, centre, depth)
	# The ground is gone: let the body drop. (It is steep all of a sudden where they
	# stand, and they would cling to the air as if they were climbing down.)
	if player.current_state != GameEnums.PlayerMovementState.INCAPACITATED:
		player.change_state(GameEnums.PlayerMovementState.FALLING)
	player.velocity = Vector3(player.velocity.x * 0.3, -1.0, player.velocity.z * 0.3)
	crevasse_fall.emit(slot)


## Warm snow is weak: afternoon sun on a bridge doubles the hazard, deep cold
## nearly halves it
func _temperature_factor() -> float:
	var temperature := -8.0
	var system := ServiceLocator.get_service("TemperatureSystem") as TemperatureSystem
	if system != null:
		temperature = system.get_air_temperature()
	return clampf(1.0 + (temperature + 5.0) / 10.0, 0.6, 2.2)


## Load on the bridge: skis and a sliding body spread it; a heavy pack adds
func _load_factor() -> float:
	var factor := 1.0
	if player.is_on_skis():
		factor = SKI_LOAD
	elif player.current_state == GameEnums.PlayerMovementState.SLIDING:
		factor = SLIDE_LOAD
	if player.gear_state != null:
		factor *= 0.8 + player.gear_state.total_weight / 40.0
	return factor


# =============================================================================
# IN THE SLOT
# =============================================================================

func _update_in_slot(slot: GlacierField.Crevasse, flat: Vector2, delta: float) -> void:
	if in_crevasse != slot:
		in_crevasse = slot
		trapped_time = 0.0
		_told_trapped = false
		EventBus.record_decision("in_crevasse", {"depth": slot.lip_height_at(flat) - player.global_position.y})
	# Too badly hurt, or in the grip of an avalanche: there is nothing they can do
	if player.current_state == GameEnums.PlayerMovementState.INCAPACITATED or player.held_by != null:
		return
	# Between the walls there is nothing to hold on to
	if player.is_clinging() and player.get_height_above_terrain() > CLING_REACH \
			and not player.test_move(player.global_transform, Vector3.DOWN * 0.3):
		player.change_state(GameEnums.PlayerMovementState.FALLING)
		return

	var has_axe := player.gear_state != null and player.gear_state.has_ice_axe()
	var points_on := player.footwear == GameEnums.Footwear.CRAMPONS
	if not (has_axe and points_on):
		if not _told_trapped:
			_told_trapped = true
			if has_axe and player.gear_state.has_crampons() and player.is_on_skis():
				player.say("Blue ice on every side. Out of your bindings ({skis_toggle}), crampons on ({crampons_toggle}), then climb.", 5.0)
			elif has_axe and player.gear_state.has_crampons():
				player.say("Blue ice on every side. Crampons on ({crampons_toggle}), then climb.", 4.0)
			else:
				player.say("Blue ice on every side, and nothing to climb it with. You shout.", 4.0)
		if not has_axe or not player.gear_state.has_crampons():
			trapped_time += delta
			if trapped_time >= trapped_rescue_time:
				GameStateManager.complete_run(GameEnums.ResolutionType.RESCUE, "Trapped in a crevasse")
		return

	# Push against a wall to climb it
	# (is_on_floor() is not enough: on a steep floor the climber clings just off it)
	if not (player.is_grounded or player.is_clinging()) or player.input_handler.move_input.length() < 0.5:
		return
	var push := player.movement.get_input_direction_world()
	if push == Vector3.ZERO:
		return
	var along := slot.direction_at(flat)
	var across := Vector2(-along.y, along.x)
	var side := signf(across.dot(Vector2(push.x, push.z)))
	if absf(across.dot(Vector2(push.x, push.z))) < 0.5:
		return
	var out := across * side
	if _leads_onto_a_face(slot, flat, out) and not _leads_onto_a_face(slot, flat, -out):
		player.say("Nothing but steep ice above this wall. Try the other side.", 3.0)
		return
	start_climb(slot, flat, out)


## Start climbing the wall on one side of the slot (side: unit xz, out of the slot)
func start_climb(slot: GlacierField.Crevasse, flat: Vector2, side: Vector2) -> void:
	var centre := _middle_of(slot, flat)
	var wall := centre + side * maxf(slot.width * 0.5 - 0.3, 0.2)
	_climb_crevasse = slot
	_plan_climb(wall, _find_footing(slot, centre, side), slot.lip_height_at(flat) - 0.2)
	climb_progress = 0.0
	climbing = true
	player.held_by = self
	player.velocity = Vector3.ZERO
	player.change_state(GameEnums.PlayerMovementState.DOWNCLIMBING)
	player.rotation.y = PlayerMovement.yaw_facing(Vector3(side.x, 0.0, side.y))
	player.say("Front points in, pick in. Up.", 2.5)
	EventBus.record_decision("crevasse_climb", {"height": _way[-1].y - _way[0].y})


func _middle_of(slot: GlacierField.Crevasse, flat: Vector2) -> Vector2:
	var where := slot.locate(flat)
	var seg := int(where.z)
	return slot.points[seg].lerp(slot.points[seg + 1], where.y)


## Is there nothing up on that side that a climber could hold on to?
func _leads_onto_a_face(slot: GlacierField.Crevasse, flat: Vector2, side: Vector2) -> bool:
	return terrain_service.get_slope_at(_find_footing(slot, _middle_of(slot, flat), side)) > FACE_SLOPE


## Where the climber is set down on that side of the slot. The snow is rounded off
## at the edge: anyone put down on that still counts as on a face, and goes back in.
## With no gentle ground in reach, somewhere to hold on.
func _find_footing(slot: GlacierField.Crevasse, centre: Vector2, side: Vector2) -> Vector3:
	var best := Vector3.INF
	var gentlest := INF
	var past := SET_DOWN_NEAREST
	while past <= SET_DOWN_FARTHEST:
		var flat := centre + side * (slot.width * 0.5 + past)
		var at := Vector3(flat.x, 0.0, flat.y)
		var other := terrain_service.glacier.crevasse_at(flat, 0.6) if terrain_service.glacier != null else null
		if best != Vector3.INF and (not terrain_service.has_terrain_at(at) or (other != null and other != slot)):
			break
		# (a step back too: for half a metre TerrainService still gives the last cell)
		var back := terrain_service.get_slope_at(at - Vector3(side.x, 0.0, side.y) * SET_DOWN_STEP)
		var slope := maxf(_slope_underfoot(at), back)
		var gentler := gentlest - slope
		if slope > PlayerController.DOWNCLIMB_ENTER_SLOPE and (slope > FACE_SLOPE or gentlest <= FACE_SLOPE):
			gentler -= WORTH_GOING_ON
		if gentler > 0.0:
			gentlest = slope
			best = Vector3(at.x, terrain_service.get_height_at(at) + CLEARANCE, at.z)
		if slope < PlayerController.DOWNCLIMB_EXIT_SLOPE:
			break
		past += SET_DOWN_STEP
	return best


## The steepest it is within half a pace (degrees). The slope of a terrain cell is
## an average over four metres, and next to a slot it hides the drop.
func _slope_underfoot(at: Vector3) -> float:
	var steepest := terrain_service.get_slope_at(at)
	var here := terrain_service.get_height_at(at)
	for i in 8:
		var beside := at + Vector3(0.4, 0.0, 0.0).rotated(Vector3.UP, TAU * i / 8.0)
		if terrain_service.has_terrain_at(beside):
			steepest = maxf(steepest, rad_to_deg(atan(absf(terrain_service.get_height_at(beside) - here) / 0.4)))
	return steepest


## The way from where the climber is to where they are set down: to the wall and
## straight up it, no higher than the slot's lip, then like a string pulled tight
## over the snow
func _plan_climb(wall: Vector2, footing: Vector3, lip: float) -> void:
	var foot := Vector3(wall.x, 0.0, wall.y)
	foot.y = maxf(player.global_position.y, terrain_service.get_height_at(foot))
	var over := Vector3(footing.x - foot.x, 0.0, footing.z - foot.z)
	var length := over.length()
	var snow: Array[Vector2] = []
	var steps := ceili(length / 0.4)
	for i in range(1, steps + 1):
		var at := foot + over * (float(i) / steps)
		snow.append(Vector2(length * i / steps, terrain_service.get_height_at(at) + CLEARANCE))
	snow[-1].y = footing.y

	# Off the wall where the rest can be done at 45 degrees
	var top := foot.y
	for point in snow:
		top = maxf(top, point.y - point.x)
	var here := Vector2(0.0, maxf(minf(top, lip), foot.y))

	_way = [player.global_position]
	_work = [0.0]
	_wall_work = INF
	_go_on_to(foot)
	_go_on_to(foot + Vector3.UP * (here.y - foot.y))
	var next := 0
	while next < steps:
		var corner := next
		for i in range(next, steps):
			if (snow[i].y - here.y) / (snow[i].x - here.x) >= (snow[corner].y - here.y) / (snow[corner].x - here.x):
				corner = i
		var gradient := (snow[corner].y - here.y) / (snow[corner].x - here.x)
		if gradient < LIP_GRADIENT:
			_wall_work = minf(_wall_work, _work[-1])
		here = snow[corner]
		_go_on_to(foot + over * (here.x / length) + Vector3.UP * (here.y - foot.y))
		next = corner + 1
	_wall_work = maxf(minf(_wall_work, _work[-1] - LIP_WORK), _work[-1] * 0.5)


## (the more the way leans back, the less work it is)
func _go_on_to(corner: Vector3) -> void:
	var step := corner - _way[-1]
	_work.append(_work[-1] + lerpf(ALONG_THE_SNOW * step.length(), step.length(), maxf(step.normalized().y, 0.0)))
	_way.append(corner)


## The climber's place on the way at climb_progress
func _place_on_the_way() -> Vector3:
	var done := climb_progress / WALL_SHARE * _wall_work
	if climb_progress >= WALL_SHARE:
		done = lerpf(_wall_work, _work[-1], (climb_progress - WALL_SHARE) / (1.0 - WALL_SHARE))
	var corner := 1
	while corner < _way.size() - 1 and _work[corner] < done:
		corner += 1
	var share := clampf((done - _work[corner - 1]) / maxf(_work[corner] - _work[corner - 1], 0.001), 0.0, 1.0)
	return _way[corner - 1].lerp(_way[corner], share)


func _update_climb(delta: float) -> void:
	if skating:
		_skate_down(delta)
		return
	if player.input_handler.move_input.length() > 0.3:
		var speed := climb_speed
		if player.body_state != null:
			speed = player.at_least_a_crawl(speed * player.body_state.get_movement_modifier())
		var on_wall := climb_progress < WALL_SHARE
		if on_wall:
			climb_progress = minf(WALL_SHARE, climb_progress + WALL_SHARE * speed * delta / _wall_work)
		else:
			climb_progress = minf(1.0, climb_progress + (1.0 - WALL_SHARE) * speed * delta / (_work[-1] - _wall_work))
		player.add_fatigue(CLIMB_FATIGUE_PER_METRE * speed * delta)
		# A spent climber's points skate
		var fatigue := player.get_fatigue()
		if on_wall and fatigue > 0.85 and _rng.randf() < 0.15 * delta:
			_slip_back()
			return

	player.global_position = _place_on_the_way()
	player.velocity = Vector3.ZERO

	if climb_progress >= 1.0:
		# An avalanche may have left its debris there since the climb was planned
		_set_down_over(terrain_service.get_height_at(player.global_position))
		var slot := _climb_crevasse
		_release_climb()
		player.change_state(GameEnums.PlayerMovementState.STANDING)
		player.say("You haul yourself over the lip.", 3.0)
		EventBus.record_decision("crevasse_climbed_out", {})
		in_crevasse = null
		climbed_out.emit(slot)


func _slip_back() -> void:
	skating = true
	player.say("A front point skates off the ice. You're back at the bottom.", 3.0)
	EventBus.record_incident("crevasse_slip", {})


## Down the wall again, the way they came
func _skate_down(delta: float) -> void:
	climb_progress = maxf(0.0, climb_progress - WALL_SHARE * SKATE_SPEED * delta / _wall_work)
	player.global_position = _place_on_the_way()
	player.velocity = Vector3.ZERO
	if climb_progress <= 0.0:
		# (onto whatever an avalanche has left there meanwhile)
		_set_down_over(terrain_service.get_height_at(player.global_position) + CLEARANCE)
		_release_climb()
		player.change_state(GameEnums.PlayerMovementState.STANDING)


## The climber is at this height at least
func _set_down_over(height: float) -> void:
	if player.global_position.y < height:
		player.global_position.y = height
		player.jumped()


func _release_climb() -> void:
	if climbing and is_instance_valid(player) and player.held_by == self:
		player.held_by = null
	climbing = false
	skating = false
	_climb_crevasse = null


# =============================================================================
# PROBING
# =============================================================================

func _update_probe(delta: float, flat: Vector2, glacier: GlacierField) -> void:
	if probe_timer >= 0.0:
		probe_timer -= delta
		if probe_timer < 0.0:
			probe_ahead(glacier)
		return
	if player.input_handler.is_action_just_pressed("probe"):
		start_probe()


## Begin plunging the shaft into the snow ahead (finishes after PROBE_TIME)
func start_probe() -> void:
	var state := player.current_state
	if state != GameEnums.PlayerMovementState.STANDING and state != GameEnums.PlayerMovementState.WALKING and state != GameEnums.PlayerMovementState.SKIING:
		return
	var has_axe := player.gear_state != null and player.gear_state.has_ice_axe()
	var has_probe := player.gear_state != null and player.gear_state.has_item(GameEnums.GearType.SHOVEL_PROBE)
	if not has_axe and not has_probe and not player.is_on_skis():
		player.say("Nothing to probe with.", 2.0)
		return
	probe_timer = PROBE_TIME
	player.say("You probe the snow ahead.", 1.5)


## What the shaft finds ahead: true when it plunges into a hollow bridge
func probe_ahead(glacier: GlacierField) -> bool:
	probe_timer = -1.0
	var pos := player.global_position
	var flat := Vector2(pos.x, pos.z)
	var facing3 := -player.global_transform.basis.z
	var facing := Vector2(facing3.x, facing3.z)
	if facing.length_squared() < 0.0001:
		facing = Vector2.UP
	facing = facing.normalized()
	var distance := 0.6
	while distance <= PROBE_REACH:
		var point := flat + facing * distance
		var slot := glacier.crevasse_at(point, 0.2)
		if slot != null and slot.is_bridged_at(point):
			slot.probed = true
			_leave_probe_hole(point)
			player.say("The shaft plunges through into nothing. Hollow.", 3.0)
			EventBus.record_decision("probe", {"hollow": true, "distance": distance})
			probed.emit(true)
			return true
		distance += 0.3
	if glacier.is_on_glacier(flat):
		player.say("Firm. The shaft stops in solid snow.", 2.0)
	else:
		player.say("Solid ground.", 1.5)
	EventBus.record_decision("probe", {"hollow": false})
	probed.emit(false)
	return false


## The climber's marks on the glacier as plain data, for a suspended run's
## save file (which bridges have fallen is the terrain's to keep)
func to_save() -> Dictionary:
	# An avalanche changes the heights at once, but says so only a square of
	# ground at a time over the next frames
	if is_instance_valid(terrain_service):
		_on_terrain_updated()
	var holes := PackedVector2Array()
	for hole in _probe_holes:
		if is_instance_valid(hole):
			holes.append(Vector2(hole.global_position.x, hole.global_position.z))
	return {"probe_holes": holes}


## Put to_save() data back on the mountain
func restore(data: Dictionary) -> void:
	if not _resolve():
		return
	if data.get("probe_holes") is PackedVector2Array:
		for point in data["probe_holes"]:
			_leave_probe_hole(point)


## A dark hole where the shaft broke through: the climber's own mark
func _leave_probe_hole(point: Vector2) -> void:
	var hole := MeshInstance3D.new()
	hole.name = "ProbeHole"
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.07
	mesh.bottom_radius = 0.05
	mesh.height = 0.04
	mesh.radial_segments = 8
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.08, 0.14, 0.26)
	material.roughness = 1.0
	mesh.material = material
	hole.mesh = mesh
	var y := terrain_service.get_height_at(Vector3(point.x, 0.0, point.y))
	var parent: Node = terrain_service
	parent.add_child(hole)
	hole.global_position = Vector3(point.x, y + PROBE_HOLE_LIFT, point.y)
	_probe_holes.append(hole)


## The ground has changed: a bridge fell in, a slab slid off, debris came to
## rest. A probe hole goes with the snow it was in, or under the snow that
## covers it, and so out of the save; where the snow only settled, it stays
## on the surface. (All of them each time, not only those in changed_area: they
## are few)
func _on_terrain_updated() -> void:
	var left: Array[Node3D] = []
	for hole in _probe_holes:
		if not is_instance_valid(hole):
			continue
		var ground := terrain_service.get_height_at(hole.global_position)
		var gap := hole.global_position.y - ground
		if gap > PROBE_HOLE_DROP or gap < 0.0:
			hole.queue_free()
			continue
		hole.global_position.y = ground + PROBE_HOLE_LIFT
		left.append(hole)
	_probe_holes = left


# =============================================================================
# QUERIES
# =============================================================================

## Is the climber down in a crevasse?
func is_in_crevasse() -> bool:
	return in_crevasse != null or climbing


## Down where a bridge has given way? Its snow lies at the bottom, under the climber
func is_on_a_fallen_bridge() -> bool:
	return in_crevasse != null and in_crevasse.bridged


## HUD activity text ("" when nothing crevasse-related is happening)
func get_activity_text() -> String:
	if climbing:
		return "Climbing out of a crevasse %d%%" % roundi(climb_progress * 100.0)
	if in_crevasse != null:
		return "In a crevasse"
	if probe_timer >= 0.0:
		return "Probing"
	return ""
