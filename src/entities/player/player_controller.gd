class_name PlayerController
extends CharacterBody3D
## Main player controller handling movement, states, and interaction with terrain
## Central hub for player-related systems
##
## Physics ownership per movement state:
##   STANDING / WALKING / RESTING   PlayerMovement steers, gravity and ground
##                                  friction act here, move_and_slide collides
##   DOWNCLIMBING / ARRESTED        clinging to the face: no gravity, the
##                                  movement follows the terrain surface
##   SLIDING                        SlideSystem integrates on the slope plane
##   SKIING                         SkiPhysics integrates on the slope plane
##   ROPING                         the rope system places the climber on the
##                                  face each tick (kinematic, no collision)
##   FALLING                        ballistic; landing impact decides the injury
##
## What is on the feet (boots, crampons, skis, splitboard) is a timed choice:
## F straps crampons on or off, T steps into or out of skis.

# =============================================================================
# SIGNALS
# =============================================================================

signal state_changed(old_state: GameEnums.PlayerMovementState, new_state: GameEnums.PlayerMovementState)
signal position_updated(position: Vector3, velocity: Vector3)
signal stability_changed(stability: float, posture: GameEnums.PostureState)
signal micro_slip_occurred(severity: float)
signal footwear_changed(old_footwear: GameEnums.Footwear, new_footwear: GameEnums.Footwear)
## Touched down after being airborne; impact is the cushioned impact speed (m/s)
signal landed(impact: float)

# =============================================================================
# CONSTANTS
# =============================================================================

## Slope (degrees) above which the climber turns to face the slope and downclimbs
const DOWNCLIMB_ENTER_SLOPE := 35.0
## Slope below which downclimbing relaxes back into walking (hysteresis)
const DOWNCLIMB_EXIT_SLOPE := 31.0
## Range of slopes a deliberate glissade can be started on
const GLISSADE_MIN_SLOPE := 20.0
const GLISSADE_MAX_SLOPE := 42.0
## Steepest slope you can step into skis on
const SKI_TRANSITION_MAX_SLOPE := 38.0

## Gear change times (real seconds; game time runs 10x)
const CRAMPONS_ON_TIME := 7.0
const CRAMPONS_OFF_TIME := 4.0
const SKIS_ON_TIME := 9.0
const SKIS_OFF_TIME := 6.0
const BOARD_EXTRA_TIME := 1.5
## Taking crampons off is part of stepping into skis
const CRAMPONS_OFF_FOR_SKIS := 3.0
## Fiddling with gear on a steep slope takes longer
const STEEP_GEAR_FACTOR := 1.5

## Getting up after a slide, a fall or a crash with less than this much room to a
## tree or a rock (metres), the climber first moves clear of it: to the nearest
## free ground within reach, at a shuffle (m/s)
const CLEAR_ROOM := 0.1
const CLEAR_REACH := 1.0
const CLEAR_SPEED := 0.9
## What is lower than this (metres) is stood on, not beside
const CLEAR_ABOVE := 0.45
## A tree or a rock touched counts as within reach for so long (seconds)
const TOUCH_LASTS := 1.5
## Whoever is pushed back has a rock to thank for it that is this near (metres)
const CORNER_WITHIN := 0.03

## Whoever has come to rest after a slide or a fall has found a hold there: they
## do not go down again before they have moved this far from it (metres)
const REST_WITHIN := 0.5

## However hurt or tired, whoever wants to get on drags themselves along at this
## pace (m/s): slower than this, a slope would hold them where they are
const CRAWL_SPEED := 0.15

## Steepest slope that still counts as floor for the character body
const FLOOR_MAX_SLOPE := 60.0

## Floor snap while walking, and while a slide or skis own the motion
const WALK_SNAP_LENGTH := 0.3
const MOTOR_SNAP_LENGTH := 0.6
## A lip lets go of skis and board that come to its edge faster than LIP_SPEED
## (m/s); a body that slides keeps to the snow. It is one where the ground
## LIP_AHEAD metres on lies LIP_STEP metres lower than the slope as a whole falls
## away by (measured from LIP_REACH metres behind to as far in front): more than a
## drift or a roll of snow does.
const LIP_SPEED := 6.0
const LIP_AHEAD := 2.2
const LIP_STEP := 1.1
const LIP_REACH := 11.0
## Off a lip one may be in the air so long (seconds) before it is a fall
const LIP_AIR_TIME := 1.4

## Airborne time and sink rate that turn a hop into a fall
const FALL_START_TIME := 0.35
const FALL_START_SINK := -4.5

## Cushioned impact speeds (m/s) for landing outcomes: ~1 m, ~2.5 m, ~6 m drops
const LANDING_HARD := 4.5
const LANDING_INJURY := 7.0
const LANDING_SEVERE := 11.0

## Meeting a tree or a boulder (m/s into it): harmless at walking pace, a
## knock above OBSTACLE_HARMLESS, an injury above OBSTACLE_INJURY, serious
## above OBSTACLE_SEVERE
const OBSTACLE_HARMLESS := 3.0
const OBSTACLE_INJURY := 6.0
const OBSTACLE_SEVERE := 11.0
## A contact normal pointing up more than this is the top of a thing, not its side
const OBSTACLE_TOP_NORMAL := 0.7

## The ground ends at the edge of the map, although the view goes on. The
## climber keeps this far from it (metres), and may move towards that line only
## so fast for every metre left (1/s): they are slowed down, not stopped dead.
## Within EDGE_SEEN of it they are told, within EDGE_HOLD they lose no foothold
const EDGE_ROOM := 3.0
const EDGE_EASE := 1.5
const EDGE_SEEN := 4.0
const EDGE_HOLD := 1.0

## Held to a slope by its floor snap, the body comes down it in hops of up to
## so much (metres), one every other tick. The picture leaves them out: they are
## evened out at this rate (1/s)
const HOP := 0.03
const HOP_EVENING := 8.0

## Seconds incapacitated before rescuers carry the climber down
const RESCUE_DELAY := 5.0

## Pushing without moving for this long (seconds), a body may be held fast
const BLOCKED_AFTER := 0.1
## Whoever pushes on beside a rock for this long (seconds) and gets no further than
## this share of the way treads on the spot
const TREADING_AFTER := 0.6
const TREADING_SHARE := 0.2
## Without ground under the feet and within this distance (metres) for this long
## (seconds), a body hangs on the corner of a rock
const HELD_UP_WITHIN := 0.1
const HELD_UP_AFTER := 0.3
## Nobody rises further than this (metres) in one tick beyond their own speed
const THROWN_UP := 0.15

## Feet deeper than this under the surface (metres) have gone through it
const GROUND_SUNK := 0.1

## Same diegetic message is not repeated within this many seconds
const MESSAGE_REPEAT_GAP := 4.0

# =============================================================================
# EXPORTS
# =============================================================================

@export_group("Movement")
@export var base_walk_speed: float = 3.2
@export var base_run_speed: float = 4.0
@export var downclimb_speed: float = 1.0
@export var traverse_speed: float = 1.2

@export_group("Physics")
@export var gravity: float = 9.8
@export var fall_acceleration: float = 20.0
@export var ground_friction: float = 8.0
@export var air_friction: float = 0.5

@export_group("Stability")
@export var base_stability: float = 1.0
@export var micro_slip_threshold: float = 0.4
@export var fall_threshold: float = 0.15

# =============================================================================
# COMPONENTS
# =============================================================================

var movement: PlayerMovement
var posture: PostureSystem
var input_handler: PlayerInput
var state_machine: PlayerStateMachine
var ski: SkiPhysics

# =============================================================================
# STATE
# =============================================================================

## Current movement state
var current_state: GameEnums.PlayerMovementState = GameEnums.PlayerMovementState.STANDING

## Reference to terrain service
var terrain_service: TerrainService

## Current terrain cell under player
var current_cell: TerrainCell

## Current body state (from RunContext)
var body_state: BodyState

## Current gear state; assigning it resets what is on the feet
var gear_state: GearState:
	set = _set_gear_state

## What is on the climber's feet
var footwear: GameEnums.Footwear = GameEnums.Footwear.BOOTS

## Timed gear change in progress (&"" when none): &"crampons" or &"skis"
var gear_action: StringName = &""
var gear_action_elapsed: float = 0.0
var gear_action_duration: float = 0.0
var _gear_action_target: GameEnums.Footwear = GameEnums.Footwear.BOOTS

## Is the player grounded (on the floor, or clinging to the face)
var is_grounded: bool = true

## Seconds since the climber last had ground under them
var air_time: float = 0.0

## In the air off a lip, or just about to be
var _left_a_lip: bool = false

## Current stability value (0-1)
var stability: float = 1.0

## Grip left over what the slope demands (PostureSystem keeps it current)
var grip_margin: float = 1.0

## Current posture state
var posture_state: GameEnums.PostureState = GameEnums.PostureState.STABLE

## Latest air temperature (C), for crampon balling
var air_temperature: float = -8.0

## Accumulated input delay from fatigue
var input_delay_buffer: float = 0.0

## Time in current state
var state_time: float = 0.0

## Last position for velocity calculation
var last_position: Vector3 = Vector3.ZERO
## Whether last_position has been initialized with actual player position
var _last_position_initialized: bool = false

## Calculated velocity (smoother than CharacterBody3D.velocity for some uses)
var smooth_velocity: Vector3 = Vector3.ZERO

## Metres the climber is drawn above where they are, to leave the hops out, after
## the last tick and the one before
var _hop_left_out: float = 0.0
var _hop_left_out_before: float = 0.0
var _even_height: float = 0.0

var _slide_system: SlideSystem
var _incapacitated_time: float = 0.0
var _fall_still_time: float = 0.0

## Where the climber last came to rest after a slide or a fall (INF: not there any more)
var _rest_place: Vector3 = Vector3.INF
## Where they are moving clear of a rock to (INF: nowhere)
var _clear_place: Vector3 = Vector3.INF
var _clear_time: float = 0.0
## Held fast there, so that only setting the body down step by step gets it out
var _clear_jammed: bool = false
var _blocked_time: float = 0.0
## Pushing on beside a rock: for how long, from where, and how far that should have led
var _push_time: float = 0.0
var _push_from: Vector3 = Vector3.ZERO
var _push_way: Vector3 = Vector3.ZERO
## Hanging on the corner of a rock: for how long, and where
var _held_up_time: float = 0.0
var _held_up_at: Vector3 = Vector3.ZERO
var _room_shape: CapsuleShape3D = null
## Seconds since the climber last touched a tree or a rock
var _touched_ago: float = INF
var _touched_normal: Vector3 = Vector3.UP

## Seconds before another tree or boulder can hurt (one impact per collision)
var _obstacle_cooldown: float = 0.0

## An outside system moving the climber (climbing out of a crevasse). While
## set, input still updates but posture, states, movement and physics wait.
var held_by: Object = null
var _rescue_called: bool = false
var _last_message: String = ""
var _last_message_time: float = -100.0

# =============================================================================
# CACHED REFERENCES
# =============================================================================

@onready var collision_shape: CollisionShape3D = $CollisionShape3D
@onready var camera_pivot: Node3D = $CameraPivot
@onready var player_mesh: Node3D = $PlayerMesh


# =============================================================================
# LIFECYCLE
# =============================================================================

func _ready() -> void:
	# (the figure is posed for every picture)
	DrawnMotion.moves_with_ticks(self)
	DrawnMotion.moves_with_pictures(player_mesh)

	floor_snap_length = WALK_SNAP_LENGTH
	# Slopes up to 60 degrees are ground a body rests, slides or tumbles on;
	# only faces steeper than that are walls to fall down
	floor_max_angle = deg_to_rad(FLOOR_MAX_SLOPE)

	# Initialize components
	_setup_components()

	# Get services
	ServiceLocator.get_service_async("TerrainService", _on_terrain_service_ready)

	# Register as service
	ServiceLocator.register_service("PlayerController", self)

	# Connect to EventBus
	_connect_signals()

	print("[PlayerController] Initialized")


func _setup_components() -> void:
	movement = PlayerMovement.new(self)
	posture = PostureSystem.new(self)
	input_handler = PlayerInput.new(self)
	state_machine = PlayerStateMachine.new(self)
	ski = SkiPhysics.new(self)

	add_child(movement)
	add_child(ski)
	add_child(posture)
	add_child(input_handler)
	add_child(state_machine)


func _connect_signals() -> void:
	state_changed.connect(_on_state_changed)
	micro_slip_occurred.connect(_on_micro_slip)
	EventBus.temperature_changed.connect(_on_temperature_changed)


func _on_terrain_service_ready(service: Object) -> void:
	terrain_service = service as TerrainService
	print("[PlayerController] Connected to TerrainService")


# =============================================================================
# PHYSICS PROCESS
# =============================================================================

func _physics_process(delta: float) -> void:
	if terrain_service == null:
		return

	# Update terrain cell
	_update_terrain_cell()

	# Process input with delay
	_process_input(delta)

	# Held and moved by another system (climbing out of a crevasse)
	if held_by != null:
		if not is_instance_valid(held_by):
			held_by = null
		else:
			_update_tracking(delta)
			return

	# Crampons and skis
	_handle_gear_input()
	_update_gear_action(delta)

	# Update posture and stability
	posture.update(delta)

	# Update state machine
	state_machine.update(delta)

	# Apply movement based on state
	movement.update(delta)

	# Apply gravity and move
	_apply_physics(delta)

	# Rescue after a disabling injury
	_update_incapacitation(delta)

	# Update tracking
	_update_tracking(delta)


func _update_terrain_cell() -> void:
	if terrain_service:
		current_cell = terrain_service.get_cell_at(global_position)


func _process_input(delta: float) -> void:
	# Get input delay from body state
	var delay := 0.0
	if body_state:
		delay = body_state.get_input_delay()

	input_handler.update(delta, delay)

	# Hands are busy with straps and bindings
	if is_busy_with_gear():
		input_handler.move_input = Vector2.ZERO
		input_handler.raw_move_input = Vector2.ZERO
		for action in input_handler.actions_just_pressed:
			if action != "crampons_toggle" and action != "skis_toggle":
				input_handler.actions_just_pressed[action] = false


func _apply_physics(delta: float) -> void:
	if current_state == GameEnums.PlayerMovementState.ROPING:
		# The rope system places the climber on the face each tick
		is_grounded = true
		air_time = 0.0
		return
	var clearing := _clear_place != Vector3.INF and _walk_clear(delta)

	var clinging := is_clinging() or clearing
	var motor := is_motor_driven()
	var on_floor_before := is_on_floor()

	if not on_floor_before and not clinging:
		velocity.y -= gravity * delta
		if not motor:
			velocity.x *= 1.0 - (air_friction * delta)
			velocity.z *= 1.0 - (air_friction * delta)
	elif on_floor_before and not motor and not clinging:
		# Ground friction when not moving
		if input_handler.move_input.length() < 0.1:
			var friction_force := ground_friction * delta
			velocity.x *= max(0, 1.0 - friction_force)
			velocity.z *= max(0, 1.0 - friction_force)

	floor_snap_length = MOTOR_SNAP_LENGTH if motor else WALK_SNAP_LENGTH
	if current_state == GameEnums.PlayerMovementState.SKIING and is_at_a_lip():
		floor_snap_length = 0.0
		_left_a_lip = true
	# In the groove between a rock and a steep face the only way on leads up it
	floor_block_on_wall = not clinging

	_keep_off_the_edge()
	var pre_velocity := velocity
	var before := global_position
	# Being set down clear of a rock, the body is not pushed back by it
	var solid := collision_mask
	if clearing and _clear_jammed:
		collision_mask = 0
	move_and_slide()
	collision_mask = solid
	var moved := global_position - before
	_note_touched(pre_velocity * delta, moved, delta)
	if is_against_something() and moved.y > velocity.length() * delta + THROWN_UP:
		# The physics throws a body off a corner of a rock that has got into it. It
		# goes that way, but no faster than one steps clear
		global_position = before + moved.limit_length(CLEAR_SPEED * delta)
	_check_held_up(pre_velocity, delta)
	_check_jammed(pre_velocity, delta)
	_check_treading(pre_velocity, delta)
	_recover_from_ground_underside(pre_velocity)
	_obstacle_cooldown = maxf(0.0, _obstacle_cooldown - delta)
	_check_obstacle_impacts(pre_velocity)

	var grounded := is_on_floor()
	if not grounded and (clinging or motor):
		grounded = get_height_above_terrain() < (0.6 if clinging else 0.3)

	if grounded:
		# A fall that started on the ground (an anchor ripping at a ledge) still
		# has to be resolved once the body has settled
		var touched_down := not is_grounded and air_time > 0.12
		var settled_fall := current_state == GameEnums.PlayerMovementState.FALLING and state_time > 0.25
		if touched_down or settled_fall:
			_on_landed(pre_velocity)
		air_time = 0.0
		if is_on_floor() and floor_snap_length > 0.0:
			_left_a_lip = false
	else:
		air_time += delta
		_check_fall_start()
	is_grounded = grounded

	# A falling body wedged where nothing counts as floor (a narrow gully) but
	# no longer moving has landed all the same
	if current_state == GameEnums.PlayerMovementState.FALLING and velocity.length() < 0.3:
		_fall_still_time += delta
		if _fall_still_time > 1.0:
			_fall_still_time = 0.0
			_on_landed(pre_velocity)
	else:
		_fall_still_time = 0.0


func _update_tracking(delta: float) -> void:
	# Calculate smooth velocity (skip first frame to avoid spawn-position spike)
	if _last_position_initialized:
		smooth_velocity = (global_position - last_position) / delta
	else:
		_last_position_initialized = true
	last_position = global_position
	_leave_out_hops(delta)
	if _rest_place != Vector3.INF:
		if _clear_place != Vector3.INF:
			_rest_place = global_position
		elif global_position.distance_to(_rest_place) > REST_WITHIN:
			_rest_place = Vector3.INF

	# Update state time
	state_time += delta

	# Emit position update (throttled)
	if Engine.get_physics_frames() % 3 == 0:
		position_updated.emit(global_position, smooth_velocity)
		EventBus.player_position_updated.emit(global_position, smooth_velocity)


# =============================================================================
# WHERE THE CLIMBER IS DRAWN
# =============================================================================

## Where the climber is in the picture being made: the figure, the ropes on it
## and the camera all go by this one. Everything else goes by global_transform.
func get_drawn_transform() -> Transform3D:
	var drawn := DrawnMotion.transform_of(self)
	drawn.origin.y += get_drawn_lift()
	return drawn


## How far above global_position's own height that is, apart from the ticks
func get_drawn_lift() -> float:
	return lerpf(_hop_left_out_before, _hop_left_out, DrawnMotion.between_ticks(self))


## To be called by whoever puts the climber somewhere, once they are there: they
## are drawn there at once, and not on the way
func jumped() -> void:
	_hop_left_out = 0.0
	_hop_left_out_before = 0.0
	_even_height = get_height_above_terrain()
	DrawnMotion.jumped(self)


func _leave_out_hops(delta: float) -> void:
	_hop_left_out_before = _hop_left_out
	var height := get_height_above_terrain()
	# (more than a hop is a step, a drop, the edge of a wall: that is shown)
	if is_grounded and absf(_even_height - height) < HOP:
		_hop_left_out = _even_height - height
	_hop_left_out *= exp(-HOP_EVENING * delta)
	_even_height = height + _hop_left_out


# =============================================================================
# WHAT STANDS IN THE WAY
# =============================================================================

## Trees, boulders, logs and séracs (TerrainScatter) are walked round at walking
## pace, but meeting one at speed (sliding, skiing, falling) is a collision with
## something that does not give. The owner of a struck shape is the object itself
func _check_obstacle_impacts(pre_velocity: Vector3) -> void:
	if _obstacle_cooldown > 0.0:
		return
	for i in range(get_slide_collision_count()):
		var collision := get_slide_collision(i)
		var struck := collision.get_collider_shape() as TerrainScatter.ScatterObject
		if struck == null:
			continue
		var normal := collision.get_normal()
		# Standing on it, or passing over a log, is not running into it
		if normal.y > OBSTACLE_TOP_NORMAL:
			continue
		normal.y = 0.0
		if normal.length_squared() < 0.0001:
			continue
		var impact := maxf(0.0, -pre_velocity.dot(normal.normalized()))
		if impact >= OBSTACLE_HARMLESS:
			hit_obstacle(struck.get_kind_name(), impact)
		return


## The climber hits something standing or lying on the mountain (a kind name of
## TerrainScatter) at impact m/s
func hit_obstacle(kind: String, impact: float) -> void:
	_obstacle_cooldown = 1.0
	EventBus.record_incident("obstacle_impact", {
		"object": kind,
		"speed": impact,
		"state": GameEnums.PlayerMovementState.keys()[current_state]
	})
	# It stops you
	velocity.x *= 0.15
	velocity.z *= 0.15

	var disabling := false
	if impact >= OBSTACLE_SEVERE:
		var severity := clampf(0.6 + (impact - OBSTACLE_SEVERE) / 15.0, 0.6, 1.0)
		_apply_impact_injury(severity, impact, kind, true)
		set_stability(0.1)
		disabling = severity >= 0.85
	elif impact >= OBSTACLE_INJURY:
		_apply_impact_injury(clampf(0.2 + (impact - OBSTACLE_INJURY) / 12.0, 0.2, 0.6), impact, kind, false)
		set_stability(stability - 0.5)
	else:
		set_stability(stability - 0.3)

	match current_state:
		GameEnums.PlayerMovementState.SKIING:
			if ski != null:
				ski._crash("obstacle")
		GameEnums.PlayerMovementState.SLIDING:
			var slides := get_slide_system()
			if slides != null:
				slides._upset("obstacle")
	if disabling and body_state != null:
		change_state(GameEnums.PlayerMovementState.INCAPACITATED)
	var gives_nothing := kind == "boulder" or kind == "rock" or kind == "serac"
	say("You %s a %s." % ["slam into" if gives_nothing else "hit", TerrainScatter.noun_for(kind)], 2.5)


## Blunt injury from a collision: arms and legs at moderate speed, the body
## (and an unhelmeted head) at high speed. A log is knee-high: it takes the legs
func _apply_impact_injury(severity: float, impact: float, kind: String, serious: bool) -> void:
	if body_state == null:
		return
	var locations: Array = [
		GameEnums.BodyPart.LEFT_ARM, GameEnums.BodyPart.RIGHT_ARM,
		GameEnums.BodyPart.LEFT_LEG, GameEnums.BodyPart.RIGHT_LEG,
	]
	if serious:
		locations = [GameEnums.BodyPart.TORSO, GameEnums.BodyPart.LEFT_LEG, GameEnums.BodyPart.RIGHT_LEG]
		if gear_state == null or not gear_state.has_item(GameEnums.GearType.HELMET):
			locations.append(GameEnums.BodyPart.HEAD)
	if kind == "log":
		locations = [GameEnums.BodyPart.LEFT_LEG, GameEnums.BodyPart.RIGHT_LEG]
	var location: GameEnums.BodyPart = locations[randi() % locations.size()]
	var injury_type := GameEnums.InjuryType.FRACTURE if severity > 0.45 else GameEnums.InjuryType.SPRAIN
	if location == GameEnums.BodyPart.HEAD or location == GameEnums.BodyPart.TORSO:
		injury_type = GameEnums.InjuryType.FRACTURE if severity > 0.6 else GameEnums.InjuryType.LACERATION
	var injury := Injury.new(injury_type, severity, location, 0.0)
	body_state.add_injury(injury)
	EventBus.injury_occurred.emit(injury)
	EventBus.body_state_updated.emit(body_state)
	EventBus.record_incident("injury", {
		"cause": kind,
		"severity": severity,
		"impact_speed": impact,
		"type": GameEnums.InjuryType.keys()[injury_type],
		"location": GameEnums.BodyPart.keys()[location]
	})


## Nobody walks, slides or skis off the edge of the map. Along it and back the
## climber moves freely, and whoever was set down closer to it (by an avalanche)
## stays there until they walk back
func _keep_off_the_edge() -> void:
	var low := terrain_service.terrain_bounds_min
	var high := terrain_service.terrain_bounds_max
	if high.x - low.x < 4.0 * EDGE_ROOM or high.z - low.z < 4.0 * EDGE_ROOM:
		return
	# Pressed against a face the body slips along it: where the ground falls away
	# over the edge, its own weight carries it out
	var normal := get_floor_normal() if is_on_floor() else (get_wall_normal() if is_on_wall() else Vector3.ZERO)
	var motion := velocity.slide(normal) if velocity.dot(normal) < 0.0 else velocity
	var kept := motion
	kept.x = clampf(motion.x, minf((low.x + EDGE_ROOM - global_position.x) * EDGE_EASE, 0.0), maxf((high.x - EDGE_ROOM - global_position.x) * EDGE_EASE, 0.0))
	kept.z = clampf(motion.z, minf((low.z + EDGE_ROOM - global_position.z) * EDGE_EASE, 0.0), maxf((high.z - EDGE_ROOM - global_position.z) * EDGE_EASE, 0.0))
	if kept == motion:
		return
	# It goes down no faster than the rest of its speed takes it along the ground,
	# and up no faster than it was
	var along := TractionModel.onto_slope_plane(kept, normal, motion.length())
	velocity = Vector3(kept.x, maxf(velocity.y, along.y), kept.z)
	if _distance_to_edge(global_position) < EDGE_ROOM + EDGE_SEEN:
		_say_turn_back()


## Whether a step from one place to another goes nearer to the edge of the map
## than the climber may; they are told if it does. For the rope system, which
## moves the climber itself
func is_step_over_the_edge(from: Vector3, to: Vector3) -> bool:
	var left := _distance_to_edge(to)
	if left >= EDGE_ROOM or left >= _distance_to_edge(from):
		return false
	_say_turn_back()
	return true


func _say_turn_back() -> void:
	say("No way down over this side. Turn back to the route.", 3.0)


## Metres to the nearest edge of the map
func _distance_to_edge(at: Vector3) -> float:
	var low := terrain_service.terrain_bounds_min
	var high := terrain_service.terrain_bounds_max
	return minf(minf(at.x - low.x, high.x - at.x), minf(at.z - low.z, high.z - at.z))


## The terrain is a heightfield: it has no overhangs, so feet under its surface,
## or touching a "ceiling" close to it, mean that the body slipped through the
## paper-thin collider: at speed, or squeezed between the ground and something
## lying on it. From below there is no way back. Put it on top again and give back
## the motion the false contact took.
func _recover_from_ground_underside(pre_velocity: Vector3) -> void:
	if terrain_service == null or not terrain_service.has_terrain_at(global_position):
		return
	var ground := terrain_service.get_height_at(global_position)
	if global_position.y < ground - GROUND_SUNK:
		global_position.y = movement.get_contact_height(global_position) + 0.05
	elif is_on_ceiling() and global_position.y < ground + 0.5 and not is_against_something():
		global_position.y = maxf(global_position.y, ground + 0.05)
	else:
		return
	var normal := current_cell.normal if current_cell else Vector3.UP
	velocity = pre_velocity
	# (a fall still has its landing to come)
	if current_state != GameEnums.PlayerMovementState.FALLING:
		velocity -= normal * minf(pre_velocity.dot(normal), 0.0)


# =============================================================================
# GETTING UP BESIDE SOMETHING
# =============================================================================

## Has the climber come to rest here after a slide or a fall, and not moved away
## since? What stopped them still holds them
func is_at_rest_place() -> bool:
	return _rest_place != Vector3.INF


## Move away from a tree or a rock the body lies against, if there is free ground
## near by. The climber shuffles there over the next moments (jammed: held fast, see
## _check_jammed; wanted: a level heading, and nowhere back from it)
func step_clear(jammed: bool = false, wanted: Vector3 = Vector3.ZERO) -> void:
	if terrain_service == null or held_by != null or not is_inside_tree():
		return
	if not jammed and _has_room_at(global_position):
		return
	_clear_jammed = jammed
	for ring in range(1, 7):
		var away := CLEAR_REACH * float(ring) / 6.0
		var best := -INF
		for i in range(12):
			var way := Vector3.FORWARD.rotated(Vector3.UP, TAU * float(i) / 12.0)
			var place := global_position + way * away
			if way.dot(wanted) < 0.0 or not _is_free_ground(place, away):
				continue
			# Level or a little uphill rather than down past it
			var downhill := current_cell.slope_direction if current_cell != null else Vector3.ZERO
			var worth := -absf(way.dot(downhill)) - maxf(way.dot(downhill), 0.0) + 3.0 * way.dot(wanted)
			if worth > best:
				best = worth
				_clear_place = place
				_clear_place.y = movement.get_contact_height(place) + 0.05
		if best > -INF:
			_clear_time = away / CLEAR_SPEED + 0.4
			return


func _is_free_ground(place: Vector3, away: float) -> bool:
	var cell := terrain_service.get_cell_at(place)
	if cell == null or not terrain_service.has_terrain_at(place) or cell.slope_angle >= FLOOR_MAX_SLOPE:
		return false
	var height := terrain_service.get_height_at(place)
	if absf(height - terrain_service.get_height_at(global_position)) > away * 1.2 + 0.1:
		return false
	if _distance_to_edge(place) < EDGE_ROOM:
		return false
	place.y = movement.get_contact_height(place)
	if not _has_room_at(place) or _overlaps(collision_shape.shape, place + collision_shape.position):
		return false
	# (not to the other side of what is in the way)
	return has_room_towards(place - global_position, away)


## Has the climber touched a tree or a rock in the last moments?
func is_against_something() -> bool:
	return _touched_ago < TOUCH_LASTS


## A level heading that leads into the tree or rock touched is turned to go along
## its side, so that whoever climbs against it steps round it
func past_what_is_touched(heading: Vector3) -> Vector3:
	var side := Vector3(_touched_normal.x, 0.0, _touched_normal.z).normalized()
	var into := heading.dot(side)
	if not is_against_something() or into >= 0.0:
		return heading
	var past := heading - side * into
	return past.normalized() if past.length() > 0.1 else heading


## The body was to move by one step and moved by another: was that a tree or a rock?
func _note_touched(asked: Vector3, moved: Vector3, delta: float) -> void:
	_touched_ago += delta
	for i in range(get_slide_collision_count()):
		var touch := get_slide_collision(i)
		if touch.get_collider_shape() is TerrainScatter.ScatterObject:
			_touched_ago = 0.0
			_touched_normal = touch.get_normal()
			return
	# The corner of a rock can push the body back without counting as a collision
	asked.y = 0.0
	if asked.length() < 0.05 * delta or moved.dot(asked) > TREADING_SHARE * asked.length_squared():
		return
	var query := _body_query(collision_shape.shape, collision_shape.global_position)
	query.margin = CORNER_WITHIN
	var corner := get_world_3d().direct_space_state.get_rest_info(query)
	if not corner.is_empty():
		_touched_ago = 0.0
		_touched_normal = corner["normal"]


## Is there room for the body and a little more between trees and rocks here?
func _has_room_at(place: Vector3) -> bool:
	var body := collision_shape.shape as CapsuleShape3D
	if body == null:
		return true
	if _room_shape == null:
		_room_shape = CapsuleShape3D.new()
		_room_shape.radius = body.radius + CLEAR_ROOM
		_room_shape.height = body.height - CLEAR_ABOVE
	return not _overlaps(_room_shape, place + Vector3.UP * (CLEAR_ABOVE + 0.5 * _room_shape.height))


## Is the way free of trees and rocks for so many metres from the climber?
func has_room_towards(way: Vector3, metres: float) -> bool:
	way.y = 0.0
	way = way.normalized() * metres
	if not is_inside_tree():
		return true
	if terrain_service != null:
		way.y = terrain_service.get_height_at(global_position + way) - terrain_service.get_height_at(global_position)
	for height: float in [CLEAR_ABOVE, 1.1]:
		var from := global_position + Vector3.UP * height
		var query := PhysicsRayQueryParameters3D.create(from, from + way, TerrainScatter.OBSTACLE_LAYER, [get_rid()])
		if not get_world_3d().direct_space_state.intersect_ray(query).is_empty():
			return false
	return true


## Walk clear of a rock: the velocity for this tick. False once there, or after a
## while, if something is in the way
func _walk_clear(delta: float) -> bool:
	var left := Vector3(_clear_place.x - global_position.x, 0.0, _clear_place.z - global_position.z)
	_clear_time -= delta
	if _clear_time <= 0.0 and not _clear_jammed and _is_inside_something():
		# Set down in the middle of a rock, there is no walking out of it
		_clear_jammed = true
		_clear_time = left.length() / CLEAR_SPEED + 0.4
	if left.length() < 0.02 or _clear_time <= 0.0:
		_clear_place = Vector3.INF
		return false
	if _clear_jammed:
		var next := global_position + left.limit_length(CLEAR_SPEED * delta)
		var height := move_toward(next.y, movement.get_contact_height(next) + 0.03, CLEAR_SPEED * delta)
		# (over the top of a low rock rather than down into it)
		if height > next.y or not _overlaps(collision_shape.shape, next + collision_shape.position):
			next.y = height
		global_position = next
		velocity = Vector3.ZERO
		return true
	velocity = movement.along_surface(left.normalized(), minf(CLEAR_SPEED, left.length() / delta), delta)
	return true


## Squeezed in between the ground and the edge of a rock, the body is pushed both
## ways at once and the physics lets it go nowhere, not even upwards. Whoever pushes
## there is moved clear of it
func _check_jammed(asked: Vector3, delta: float) -> void:
	if _clear_jammed and _clear_place != Vector3.INF:
		return
	if asked.length() < 0.2 or get_real_velocity().length() > 0.01:
		_blocked_time = 0.0
		return
	_blocked_time += delta
	if _blocked_time < BLOCKED_AFTER:
		return
	_blocked_time = 0.0
	for way: Vector3 in [Vector3.UP, Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
		var hit := KinematicCollision3D.new()
		if not test_move(global_transform, way * 0.05, hit, safe_margin) or hit.get_travel().length() > 0.002:
			return
	step_clear(true)


## Between the edge of a rock and the slope the body can be handed back and forth
## without getting anywhere, or be held by a corner that is easily stepped round.
## Whoever pushes on there is moved on that way, if there is free ground
func _check_treading(asked: Vector3, delta: float) -> void:
	asked.y = 0.0
	if _clear_place != Vector3.INF or not is_against_something() or asked.length() < 0.05 \
			or not input_handler.has_active_input() or not current_state in [
				GameEnums.PlayerMovementState.WALKING,
				GameEnums.PlayerMovementState.DOWNCLIMBING,
				GameEnums.PlayerMovementState.SKIING,
			]:
		_push_time = 0.0
		return
	if _push_time <= 0.0:
		_push_from = global_position
		_push_way = -asked * delta
	_push_time += delta
	_push_way += asked * delta
	if _push_time < TREADING_AFTER:
		return
	_push_time = 0.0
	if _push_from.distance_to(global_position) > TREADING_SHARE * _push_way.length():
		return
	step_clear(true, _push_way.normalized())


## A body held up by the corner of a rock, with nothing under it flat enough to be
## floor, gathers no speed: it would count as a fall from a great height. After a
## moment it is set down beside the rock
func _check_held_up(pre_velocity: Vector3, delta: float) -> void:
	if is_on_floor() or is_clinging() or _touched_ago > BLOCKED_AFTER or _clear_place != Vector3.INF:
		_held_up_time = 0.0
		return
	if velocity.y < 0.0 and get_real_velocity().y > 0.5 * velocity.y:
		velocity.y = minf(velocity.y + gravity * delta, 0.0)
	if _held_up_time <= 0.0 or _held_up_at.distance_to(global_position) > HELD_UP_WITHIN:
		_held_up_time = 0.0
		_held_up_at = global_position
	_held_up_time += delta
	if _held_up_time < HELD_UP_AFTER:
		return
	_held_up_time = 0.0
	if current_state == GameEnums.PlayerMovementState.FALLING:
		_on_landed(pre_velocity)
	step_clear(true)


## Does the body stick in a tree or a rock, rather than touch it?
func _is_inside_something() -> bool:
	var body := collision_shape.shape as CapsuleShape3D
	if body == null:
		return false
	var core := CapsuleShape3D.new()
	core.radius = body.radius * 0.7
	core.height = body.height * 0.8
	return _overlaps(core, collision_shape.global_position)


func _overlaps(shape: Shape3D, middle: Vector3) -> bool:
	return not get_world_3d().direct_space_state.intersect_shape(_body_query(shape, middle), 1).is_empty()


## What asks the physics for the trees and rocks a shape is in
func _body_query(shape: Shape3D, middle: Vector3) -> PhysicsShapeQueryParameters3D:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform = Transform3D(Basis.IDENTITY, middle)
	query.collision_mask = TerrainScatter.OBSTACLE_LAYER
	query.exclude = [get_rid()]
	return query


# =============================================================================
# AIRBORNE AND LANDING
# =============================================================================

func _check_fall_start() -> void:
	if current_state in [
		GameEnums.PlayerMovementState.FALLING,
		GameEnums.PlayerMovementState.ROPING,
		GameEnums.PlayerMovementState.INCAPACITATED,
	]:
		return
	if is_clinging():
		return

	var min_time := FALL_START_TIME
	var min_sink := FALL_START_SINK
	match current_state:
		GameEnums.PlayerMovementState.SKIING:
			# Air is part of skiing; only a real drop is a fall
			min_time = LIP_AIR_TIME if _left_a_lip else 1.0
			min_sink = -9.0
		GameEnums.PlayerMovementState.SLIDING:
			min_time = 0.5
			min_sink = -6.0

	if air_time > min_time and velocity.y < min_sink:
		change_state(GameEnums.PlayerMovementState.FALLING)


func _on_landed(pre_velocity: Vector3) -> void:
	var normal := Vector3.UP
	if is_on_floor():
		normal = get_floor_normal()
	elif is_motor_driven() and terrain_service != null:
		# Skis, board and a slide touch down a hand's breadth before the body does. How
		# hard is told by the slope they come down on: going down with it is no blow
		normal = terrain_service.get_normal_at(global_position)
	var impact := maxf(0.0, -pre_velocity.dot(normal))
	var surface := current_cell.surface_type if current_cell else GameEnums.SurfaceType.ROCK_DRY
	var crevasses := ServiceLocator.get_service("CrevasseSystem") as CrevasseSystem
	if crevasses != null and crevasses.is_on_a_fallen_bridge():
		# (the cell is wider than the slot: it can read as the ice of the wall)
		surface = GameEnums.SurfaceType.SNOW_SOFT
	var cushioned := impact / TractionModel.landing_softness(surface)
	landed.emit(cushioned)

	match current_state:
		GameEnums.PlayerMovementState.SKIING:
			if ski != null:
				ski.on_landed(cushioned)
		GameEnums.PlayerMovementState.SLIDING:
			var slides := get_slide_system()
			if slides != null:
				slides.on_landed(cushioned)
		GameEnums.PlayerMovementState.FALLING:
			_resolve_fall_landing(cushioned, pre_velocity, normal)
		_:
			# A hop off a step; only a real drop hurts
			if cushioned >= LANDING_HARD:
				_resolve_fall_landing(cushioned, pre_velocity, normal)


func _resolve_fall_landing(cushioned: float, pre_velocity: Vector3, normal: Vector3) -> void:
	var tangential := pre_velocity - normal * pre_velocity.dot(normal)

	if cushioned >= LANDING_SEVERE:
		var severity := clampf(0.75 + (cushioned - LANDING_SEVERE) / 12.0, 0.75, 1.0)
		_apply_landing_injury(severity, cushioned)
		set_stability(0.1)
		if severity >= 0.85:
			change_state(GameEnums.PlayerMovementState.INCAPACITATED)
			return
	elif cushioned >= LANDING_INJURY:
		_apply_landing_injury(0.25 + (cushioned - LANDING_INJURY) / 8.0, cushioned)
		set_stability(stability - 0.5)
	elif cushioned >= LANDING_HARD:
		set_stability(stability - 0.35)
		EventBus.record_incident("hard_landing", {"impact_speed": cushioned})
		if randf() < 0.25:
			_apply_landing_injury(randf_range(0.15, 0.3), cushioned)

	_settle_after_landing(tangential.length())


## Where a tumbling body ends up: still sliding if the slope will not hold it,
## clinging if it is steep, otherwise back on its feet
func _settle_after_landing(tangential_speed: float) -> void:
	_update_terrain_cell()
	var slope := current_cell.slope_angle if current_cell else 0.0
	var surface := current_cell.surface_type if current_cell else GameEnums.SurfaceType.ROCK_DRY
	var body_hold := TractionModel.max_holding_slope(TractionModel.body_static_friction(surface))

	if is_on_skis() and slope < body_hold:
		change_state(GameEnums.PlayerMovementState.SKIING)
	elif slope > body_hold and (tangential_speed > 1.5 or (slope > body_hold + 5.0 and not is_at_the_edge())) and not is_in_crevasse():
		start_slide(true, "tumble_after_fall")
	elif is_on_skis():
		change_state(GameEnums.PlayerMovementState.SKIING)
	elif slope > DOWNCLIMB_ENTER_SLOPE:
		change_state(GameEnums.PlayerMovementState.DOWNCLIMBING)
	else:
		change_state(GameEnums.PlayerMovementState.STANDING)


func _apply_landing_injury(severity: float, impact: float) -> void:
	if body_state == null:
		return
	severity = clampf(severity, 0.05, 1.0)

	var injury_type := GameEnums.InjuryType.SPRAIN
	if severity > 0.45:
		injury_type = GameEnums.InjuryType.FRACTURE

	var locations := [
		GameEnums.BodyPart.LEFT_LEG, GameEnums.BodyPart.RIGHT_LEG,
		GameEnums.BodyPart.LEFT_FOOT, GameEnums.BodyPart.RIGHT_FOOT,
	]
	var location: GameEnums.BodyPart = locations[randi() % locations.size()]

	var injury := Injury.new(injury_type, severity, location, 0.0)
	body_state.add_injury(injury)

	EventBus.injury_occurred.emit(injury)
	EventBus.body_state_updated.emit(body_state)
	EventBus.record_incident("fall_injury", {
		"severity": severity,
		"impact_speed": impact,
		"type": GameEnums.InjuryType.keys()[injury_type],
		"location": GameEnums.BodyPart.keys()[location]
	})


func _update_incapacitation(delta: float) -> void:
	if current_state != GameEnums.PlayerMovementState.INCAPACITATED:
		_incapacitated_time = 0.0
		return
	_incapacitated_time += delta
	if _rescue_called or _incapacitated_time < RESCUE_DELAY:
		return

	var fatal := ServiceLocator.get_service("FatalEventManager") as FatalEventManager
	if fatal != null and fatal.is_in_fatal_sequence():
		return
	if not GameStateManager.is_run_active():
		return
	_rescue_called = true
	GameStateManager.complete_run(GameEnums.ResolutionType.RESCUE, "Injured in a fall; carried down by rescuers")


## Knock the climber off their stance (anchor failure, a hold breaking)
func trigger_fall() -> void:
	var push := Vector3.ZERO
	if current_cell != null:
		push = current_cell.slope_direction * 1.5
	velocity = push + Vector3(0.0, -1.0, 0.0)
	air_time = FALL_START_TIME
	is_grounded = false
	change_state(GameEnums.PlayerMovementState.FALLING)

# =============================================================================
# STATE MANAGEMENT
# =============================================================================

## Put the climber back into a fresh standing state for another descent.
## The same player node is reused across runs so every system that cached
## it or connected to its signals keeps working; call this after placing it.
func reset_for_new_run() -> void:
	held_by = null
	velocity = Vector3.ZERO
	smooth_velocity = Vector3.ZERO
	last_position = global_position
	_last_position_initialized = false
	_rest_place = Vector3.INF
	_clear_place = Vector3.INF
	_touched_ago = INF
	_blocked_time = 0.0
	_push_time = 0.0
	_held_up_time = 0.0
	state_time = 0.0
	stability = 1.0
	grip_margin = 1.0
	posture_state = GameEnums.PostureState.STABLE
	is_grounded = true
	air_time = 0.0
	current_cell = null
	input_delay_buffer = 0.0
	gear_action = &""
	gear_action_elapsed = 0.0
	_incapacitated_time = 0.0
	_rescue_called = false
	_last_message = ""

	if input_handler != null:
		input_handler.input_buffer.clear()
		input_handler.move_input = Vector2.ZERO
		input_handler.raw_move_input = Vector2.ZERO
		input_handler.hesitation_time = 0.0
		input_handler.actions_just_pressed.clear()
		input_handler.actions_held.clear()
		input_handler.lean_input = 0.0
		input_handler.is_map_open = false
		input_handler.is_self_checking = false
	if posture != null:
		posture.micro_slip_timer = 0.0
		posture.stability_modifiers.clear()
		posture.recent_slips.clear()
		posture.is_precarious = false
	if movement != null:
		movement.reset()

	if current_state != GameEnums.PlayerMovementState.STANDING:
		change_state(GameEnums.PlayerMovementState.STANDING)
	elif state_machine != null:
		state_machine.transition_to(GameEnums.PlayerMovementState.STANDING)

	var pivot := camera_pivot as PlayerCamera
	if pivot != null:
		pivot.snap_behind_player()
	var body := get_node_or_null("AnimationController") as PlayerAnimationController
	if body != null:
		body.cut()

	print("[PlayerController] Reset for new run")


## Change to a new movement state
func change_state(new_state: GameEnums.PlayerMovementState) -> void:
	if new_state == current_state:
		return

	var old_state := current_state
	current_state = new_state
	state_time = 0.0

	state_machine.transition_to(new_state)
	_note_rest(old_state, new_state)

	state_changed.emit(old_state, new_state)
	EventBus.player_movement_changed.emit(old_state, new_state)


## Off their feet and up again (or hanging on the axe): the climber has a hold here,
## and moves clear of what stopped them
func _note_rest(old_state: GameEnums.PlayerMovementState, new_state: GameEnums.PlayerMovementState) -> void:
	var upright := new_state in [
		GameEnums.PlayerMovementState.STANDING,
		GameEnums.PlayerMovementState.WALKING,
		GameEnums.PlayerMovementState.DOWNCLIMBING,
		GameEnums.PlayerMovementState.TRAVERSING,
		GameEnums.PlayerMovementState.SKIING,
		GameEnums.PlayerMovementState.ARRESTED,
		GameEnums.PlayerMovementState.RESTING,
	]
	if not upright:
		_clear_place = Vector3.INF
	elif old_state in [GameEnums.PlayerMovementState.SLIDING, GameEnums.PlayerMovementState.FALLING]:
		_rest_place = global_position
		step_clear()


## Check if a state transition is valid
func can_transition_to(new_state: GameEnums.PlayerMovementState) -> bool:
	return state_machine.can_transition_to(current_state, new_state)


## Start a slide. uncontrolled: the climber fell into it (a slip, a crash on
## skis, a tumble after a fall) rather than sitting down on purpose
func start_slide(uncontrolled: bool, cause: String) -> void:
	var slides := get_slide_system()
	if slides != null:
		slides.prepare_entry(uncontrolled, cause)
	change_state(GameEnums.PlayerMovementState.SLIDING)


## Ask the rope system to set up a rappel here (it explains if it cannot)
func request_rope() -> void:
	var rope := ServiceLocator.get_service("RopeService") as RopeService
	if rope == null:
		say("You have no rope.")
		return
	if current_state == GameEnums.PlayerMovementState.ROPING:
		rope.on_rope_key()
	else:
		rope.request_rappel(self)


## Holding onto the face: no gravity, movement follows the surface
func is_clinging() -> bool:
	return current_state == GameEnums.PlayerMovementState.DOWNCLIMBING \
		or current_state == GameEnums.PlayerMovementState.ARRESTED


## Down between the walls of a crevasse. There is nowhere to slide off to, however
## steep the terrain cell reads: it is wider than the slot, and takes in the walls
func is_in_crevasse() -> bool:
	var crevasses := ServiceLocator.get_service("CrevasseSystem") as CrevasseSystem
	return crevasses != null and crevasses.in_crevasse != null


## As near to the edge of the map as the climber may go. There is nowhere further
## to fall: who has come to rest here holds on, however steep the face
func is_at_the_edge() -> bool:
	return terrain_service != null and _distance_to_edge(global_position) < EDGE_ROOM + EDGE_HOLD


## A slide or skis integrate the motion themselves
func is_motor_driven() -> bool:
	return current_state == GameEnums.PlayerMovementState.SLIDING \
		or current_state == GameEnums.PlayerMovementState.SKIING


func get_slide_system() -> SlideSystem:
	if not is_instance_valid(_slide_system):
		_slide_system = ServiceLocator.get_service("SlideSystem") as SlideSystem
	return _slide_system


## Height of the feet above the terrain directly below
func get_height_above_terrain() -> float:
	if terrain_service == null or not terrain_service.has_terrain_at(global_position):
		return 0.0
	return global_position.y - terrain_service.get_height_at(global_position)


## Say something in the diegetic message slot (not repeated back to back)
## ({placeholders} in a message name the player's own controls: ControlsMap.fill)
func say(message: String, duration: float = 2.5) -> void:
	message = ControlsMap.fill(message)
	var now := Time.get_ticks_msec() / 1000.0
	if message == _last_message and now - _last_message_time < MESSAGE_REPEAT_GAP:
		return
	_last_message = message
	_last_message_time = now
	EventBus.diegetic_message.emit(message, duration)


# =============================================================================
# FOOTWEAR AND GEAR CHANGES
# =============================================================================

func _set_gear_state(state: GearState) -> void:
	gear_state = state
	gear_action = &""
	# A climber tops out with crampons on; skis ride on the pack
	var start := GameEnums.Footwear.BOOTS
	if state != null and state.has_crampons():
		start = GameEnums.Footwear.CRAMPONS
	if start != footwear:
		_set_footwear(start)


## Riding fast over the edge of a lip, where the ground falls away from skis and board
func is_at_a_lip() -> bool:
	var along := Vector3(velocity.x, 0.0, velocity.z)
	var speed := along.length()
	if speed < LIP_SPEED or not is_on_skis() or terrain_service == null:
		return false
	along /= speed
	var here := terrain_service.get_height_at(global_position)
	var step := here - terrain_service.get_height_at(global_position + along * LIP_AHEAD)
	if step < LIP_STEP:
		return false
	var behind := terrain_service.get_height_at(global_position - along * LIP_REACH)
	var before := terrain_service.get_height_at(global_position + along * LIP_REACH)
	return step - (behind - before) * LIP_AHEAD / (2.0 * LIP_REACH) > LIP_STEP


func is_on_skis() -> bool:
	return footwear == GameEnums.Footwear.SKIS or footwear == GameEnums.Footwear.SNOWBOARD


## The footwear that decides foot traction (skis count as boots for a stance)
func get_traction_footwear() -> GameEnums.Footwear:
	if is_on_skis():
		return GameEnums.Footwear.BOOTS
	return footwear


## Skis or splitboard carried, as the footwear they become (BOOTS if none)
func get_ski_footwear() -> GameEnums.Footwear:
	if gear_state == null:
		return GameEnums.Footwear.BOOTS
	if gear_state.has_item(GameEnums.GearType.SKIS):
		return GameEnums.Footwear.SKIS
	if gear_state.has_item(GameEnums.GearType.SNOWBOARD):
		return GameEnums.Footwear.SNOWBOARD
	return GameEnums.Footwear.BOOTS


func is_busy_with_gear() -> bool:
	return gear_action != &""


func get_gear_action_progress() -> float:
	if gear_action == &"" or gear_action_duration <= 0.0:
		return 0.0
	return clampf(gear_action_elapsed / gear_action_duration, 0.0, 1.0)


func _handle_gear_input() -> void:
	if input_handler.is_action_just_pressed("crampons_toggle"):
		toggle_crampons()
	if input_handler.is_action_just_pressed("skis_toggle"):
		toggle_skis()


func _can_change_gear() -> bool:
	match current_state:
		GameEnums.PlayerMovementState.STANDING, \
		GameEnums.PlayerMovementState.WALKING, \
		GameEnums.PlayerMovementState.DOWNCLIMBING, \
		GameEnums.PlayerMovementState.RESTING:
			return true
		GameEnums.PlayerMovementState.SKIING:
			return smooth_velocity.length() < 1.0
	return false


## Strap crampons on or take them off. Returns true if a change started
func toggle_crampons() -> bool:
	if gear_action == &"crampons":
		_cancel_gear_action()
		return false
	if gear_action != &"":
		return false
	if gear_state == null or not gear_state.has_crampons():
		say("You have no crampons.")
		return false
	if is_on_skis():
		say("Take your skis off first.")
		return false
	if not _can_change_gear():
		say("Not now.")
		return false

	if footwear == GameEnums.Footwear.CRAMPONS:
		_begin_gear_action(&"crampons", GameEnums.Footwear.BOOTS, CRAMPONS_OFF_TIME, "Taking your crampons off...")
	else:
		_begin_gear_action(&"crampons", GameEnums.Footwear.CRAMPONS, CRAMPONS_ON_TIME, "Strapping on your crampons...")
	return true


## Step into skis (or the splitboard) or out of them. Returns true if a change started
func toggle_skis() -> bool:
	if gear_action == &"skis":
		_cancel_gear_action()
		return false
	if gear_action != &"":
		return false
	var ski_kind := get_ski_footwear()
	if ski_kind == GameEnums.Footwear.BOOTS:
		say("You have no skis or board with you.")
		return false
	if not _can_change_gear():
		say("Stop first." if is_on_skis() else "Not now.")
		return false

	var board_extra := BOARD_EXTRA_TIME if ski_kind == GameEnums.Footwear.SNOWBOARD else 0.0
	if is_on_skis():
		_begin_gear_action(&"skis", GameEnums.Footwear.BOOTS, SKIS_OFF_TIME + board_extra,
			"Stepping out of your bindings...")
		return true

	var slope := current_cell.slope_angle if current_cell else 0.0
	if slope > SKI_TRANSITION_MAX_SLOPE:
		say("Too steep to step into your bindings here.")
		return false
	if current_cell != null and not TractionModel.is_snow(current_cell.surface_type):
		say("Nothing to ski on here.")
		return false
	var time := SKIS_ON_TIME + board_extra
	if footwear == GameEnums.Footwear.CRAMPONS:
		time += CRAMPONS_OFF_FOR_SKIS
	var what := "board" if ski_kind == GameEnums.Footwear.SNOWBOARD else "skis"
	_begin_gear_action(&"skis", ski_kind, time, "Clicking into your %s..." % what)
	return true


func _begin_gear_action(action: StringName, target: GameEnums.Footwear, duration: float, message: String) -> void:
	if current_cell != null and current_cell.slope_angle > DOWNCLIMB_ENTER_SLOPE:
		duration *= STEEP_GEAR_FACTOR
	if body_state != null:
		# Cold, clumsy hands fumble straps and bindings
		duration /= maxf(body_state.get_rope_handling_modifier(), 0.4)

	gear_action = action
	gear_action_elapsed = 0.0
	gear_action_duration = duration
	_gear_action_target = target
	if current_state == GameEnums.PlayerMovementState.WALKING:
		change_state(GameEnums.PlayerMovementState.STANDING)
	say(message, minf(duration, 4.0))


func _cancel_gear_action() -> void:
	if gear_action == &"":
		return
	gear_action = &""
	gear_action_elapsed = 0.0
	say("You leave it for now.", 1.5)


func _update_gear_action(delta: float) -> void:
	if gear_action == &"":
		return
	if not _can_change_gear():
		# Swept off your feet mid-change: it never happened
		gear_action = &""
		return
	gear_action_elapsed += delta
	if gear_action_elapsed < gear_action_duration:
		return

	gear_action = &""
	_set_footwear(_gear_action_target)
	match footwear:
		GameEnums.Footwear.CRAMPONS:
			say("Crampons on.", 1.5)
		GameEnums.Footwear.BOOTS:
			say("On your boots.", 1.5)
		GameEnums.Footwear.SKIS:
			say("Skis on. Heels down.", 1.8)
		GameEnums.Footwear.SNOWBOARD:
			say("Strapped in.", 1.8)


## Put something else on the feet right now (gear lost or broken)
func set_footwear(new_footwear: GameEnums.Footwear) -> void:
	gear_action = &""
	_set_footwear(new_footwear)


func _set_footwear(new_footwear: GameEnums.Footwear) -> void:
	var old := footwear
	if old == new_footwear:
		return
	footwear = new_footwear
	footwear_changed.emit(old, new_footwear)
	EventBus.footwear_changed.emit(old, new_footwear)
	if is_inside_tree():
		EventBus.record_decision("footwear_changed", {
			"from": GameEnums.Footwear.keys()[old],
			"to": GameEnums.Footwear.keys()[new_footwear],
			"position": global_position,
			"slope": current_cell.slope_angle if current_cell else 0.0
		})

	if state_machine == null:
		return
	var was_skiing := old == GameEnums.Footwear.SKIS or old == GameEnums.Footwear.SNOWBOARD
	if is_on_skis() and current_state != GameEnums.PlayerMovementState.SKIING:
		change_state(GameEnums.PlayerMovementState.SKIING)
	elif was_skiing and current_state == GameEnums.PlayerMovementState.SKIING:
		var steep := current_cell != null and current_cell.slope_angle > DOWNCLIMB_ENTER_SLOPE
		change_state(GameEnums.PlayerMovementState.DOWNCLIMBING if steep else GameEnums.PlayerMovementState.STANDING)

# =============================================================================
# MOVEMENT QUERIES
# =============================================================================

## Get current movement speed based on state and conditions
func get_current_speed() -> float:
	var base_speed := base_walk_speed

	match current_state:
		GameEnums.PlayerMovementState.WALKING:
			base_speed = base_walk_speed
		GameEnums.PlayerMovementState.DOWNCLIMBING:
			base_speed = downclimb_speed
		GameEnums.PlayerMovementState.TRAVERSING:
			base_speed = traverse_speed
		GameEnums.PlayerMovementState.RESTING:
			base_speed = 0.0
		GameEnums.PlayerMovementState.INCAPACITATED:
			base_speed = 0.0

	# Apply modifiers
	var speed := base_speed

	# Surface underfoot: postholing, shuffling on ice, crampons on rock
	if current_cell:
		speed *= TractionModel.walk_surface_speed(current_cell.surface_type, get_traction_footwear())

	# Body state modifier
	if body_state:
		speed *= body_state.get_movement_modifier()

	# Gear weight modifier
	if gear_state:
		speed *= gear_state.get_weight_modifier()

	# Stability modifier: unsteady footing slows the climber but never
	# roots them to the spot
	speed *= lerpf(0.55, 1.0, clampf(stability, 0.0, 1.0))

	return speed


## A pace (m/s) that injuries and tiredness have slowed down, but to no less than a
## crawl, or than what it was without them if that was less
func at_least_a_crawl(pace: float) -> float:
	var left := body_state.get_movement_modifier() if body_state != null else 1.0
	return maxf(pace, minf(pace / left, CRAWL_SPEED))


## Get the direction the player is facing
func get_facing_direction() -> Vector3:
	return -global_transform.basis.z


## Get the downhill direction at current position
func get_downhill_direction() -> Vector3:
	if current_cell:
		return current_cell.slope_direction
	return Vector3.ZERO


## Check if player can sit down into a glissade from current position
func can_initiate_slide() -> bool:
	if current_cell == null or is_on_skis():
		return false
	if not current_state in [
		GameEnums.PlayerMovementState.STANDING,
		GameEnums.PlayerMovementState.WALKING,
		GameEnums.PlayerMovementState.DOWNCLIMBING,
	]:
		return false
	if not TractionModel.is_glissadable(current_cell.surface_type):
		return false
	return current_cell.slope_angle >= GLISSADE_MIN_SLOPE and current_cell.slope_angle <= GLISSADE_MAX_SLOPE


## Check if rope is required at current position
func needs_rope() -> bool:
	if current_cell == null:
		return false
	return current_cell.requires_rope


## Fatigue (0-1), for systems that scale with tiredness
func get_fatigue() -> float:
	return body_state.fatigue if body_state else 0.0


## How well the hands work (0-1): glove dexterity and cold fingers
func get_hand_dexterity() -> float:
	var dexterity := 0.95
	if gear_state != null and gear_state.has_item(GameEnums.GearType.GLOVES):
		var gloves := gear_state.get_item(GameEnums.GearType.GLOVES)
		dexterity = gloves.properties.get("dexterity", 0.8)
	if body_state != null:
		var hand_cold: float = maxf(
			body_state.extremity_cold.get(GameEnums.BodyPart.LEFT_HAND, 0.0),
			body_state.extremity_cold.get(GameEnums.BodyPart.RIGHT_HAND, 0.0))
		dexterity *= 1.0 - 0.6 * hand_cold
	return clampf(dexterity, 0.1, 1.0)


## How cold the feet are (0-1)
func get_foot_cold() -> float:
	if body_state == null:
		return 0.0
	return maxf(
		body_state.extremity_cold.get(GameEnums.BodyPart.LEFT_FOOT, 0.0),
		body_state.extremity_cold.get(GameEnums.BodyPart.RIGHT_FOOT, 0.0))


func has_ice_axe() -> bool:
	return gear_state != null and gear_state.has_ice_axe()


func get_ice_axe_effectiveness() -> float:
	return gear_state.get_ice_axe_effectiveness() if gear_state else 0.0


func get_crampon_effectiveness() -> float:
	return gear_state.get_crampon_effectiveness() if gear_state else 0.0


# =============================================================================
# STABILITY
# =============================================================================

## Update stability value
func set_stability(value: float) -> void:
	var old_stability := stability
	stability = clampf(value, 0.0, 1.0)

	# Update posture state
	var new_posture := GameEnums.PostureState.STABLE
	if stability < fall_threshold:
		new_posture = GameEnums.PostureState.FALLING
	elif stability < micro_slip_threshold:
		new_posture = GameEnums.PostureState.UNSTABLE
	elif stability < 0.7:
		new_posture = GameEnums.PostureState.MARGINAL

	if new_posture != posture_state:
		posture_state = new_posture
		stability_changed.emit(stability, posture_state)
		EventBus.player_stability_changed.emit(stability, posture_state)


## Trigger a micro-slip
func trigger_micro_slip(severity: float) -> void:
	micro_slip_occurred.emit(severity)
	EventBus.micro_slip_occurred.emit(severity, global_position)


# =============================================================================
# BODY & GEAR STATE
# =============================================================================

## Set body state reference (from RunContext)
func set_body_state(state: BodyState) -> void:
	body_state = state


## Set gear state reference
func set_gear_state(state: GearState) -> void:
	gear_state = state


## Add fatigue from exertion
func add_fatigue(amount: float) -> void:
	if body_state:
		body_state.add_fatigue(amount)
		EventBus.body_state_updated.emit(body_state)


## Check if player is exhausted
func is_exhausted() -> bool:
	if body_state:
		return body_state.fatigue >= GameEnums.FATIGUE_THRESHOLDS.critical
	return false


# =============================================================================
# SIGNAL HANDLERS
# =============================================================================

func _on_state_changed(old_state: GameEnums.PlayerMovementState, new_state: GameEnums.PlayerMovementState) -> void:
	print("[PlayerController] State: %s -> %s" % [
		GameEnums.PlayerMovementState.keys()[old_state],
		GameEnums.PlayerMovementState.keys()[new_state]
	])

	# Emit camera signal for state changes
	match new_state:
		GameEnums.PlayerMovementState.SLIDING:
			EventBus.emit_camera_signal(GameEnums.CameraSignal.SLIDE_ENTRY, 1.0)
		GameEnums.PlayerMovementState.FALLING:
			EventBus.emit_camera_signal(GameEnums.CameraSignal.MICRO_SLIP, 1.0)


func _on_micro_slip(severity: float) -> void:
	# Record incident
	EventBus.record_incident("micro_slip", {
		"severity": severity,
		"stability": stability,
		"slope": current_cell.slope_angle if current_cell else 0.0,
		"surface": GameEnums.SurfaceType.keys()[current_cell.surface_type] if current_cell else "unknown",
		"footwear": GameEnums.Footwear.keys()[footwear]
	})


func _on_temperature_changed(temperature: float, _feels_like: float) -> void:
	air_temperature = temperature


# =============================================================================
# DEBUG
# =============================================================================

func get_debug_info() -> Dictionary:
	return {
		"state": GameEnums.PlayerMovementState.keys()[current_state],
		"position": global_position,
		"velocity": velocity,
		"smooth_velocity": smooth_velocity,
		"speed": smooth_velocity.length(),
		"is_grounded": is_grounded,
		"stability": stability,
		"grip_margin": grip_margin,
		"footwear": GameEnums.Footwear.keys()[footwear],
		"posture": GameEnums.PostureState.keys()[posture_state],
		"terrain_zone": GameEnums.TerrainZone.keys()[current_cell.terrain_zone] if current_cell else "unknown",
		"slope_angle": current_cell.slope_angle if current_cell else 0.0,
		"fatigue": body_state.fatigue if body_state else 0.0
	}
