class_name DroneEntity
extends CharacterBody3D
## Physical drone entity with environmental constraints
## The spectator eye that documents the descent
##
## Design Philosophy:
## - Drone is non-diegetic in spectator mode (player doesn't see it)
## - Has real physics constraints: wind, battery, signal range
## - Cannot go everywhere - terrain and weather limit it
## - Imperfect by design - misses shots, loses subject

# =============================================================================
# SIGNALS
# =============================================================================

signal position_updated(position: Vector3, velocity: Vector3)
signal altitude_changed(altitude: float)
signal constraint_hit(constraint_type: String)
signal drone_grounded(reason: String)

# =============================================================================
# CONFIGURATION
# =============================================================================

@export_group("Movement")
## Flight speed on its own account (m/s): all a scout drone has
@export var max_speed: float = 15.0
## What the film crew's drone can do to stay with a climber on skis (m/s), against
## the wind as well
@export var chase_speed: float = 40.0
## Acceleration (m/s²). Low: a heavy machine gathers speed over seconds
@export var acceleration: float = 2.5
## Deceleration when it is to stop, or to go somewhere else than with its subject
@export var deceleration: float = 12.0
## How soon it flies as it is told to (1/s). Four times the controller's approach
## rate brings it to its station without going past
@export var response: float = 1.8
## Vertical climb rate (m/s)
@export var climb_rate: float = 8.0
## Vertical descent rate (m/s): dropping costs nothing, and a sliding climber
## loses height fast
@export var descent_rate: float = 22.0

@export_group("Constraints")
## Minimum altitude above terrain (m)
@export var min_altitude: float = 2.0
## Maximum altitude above terrain (m)
@export var max_altitude: float = 100.0
## Maximum distance from subject (m)
@export var max_subject_distance: float = 150.0
## Minimum distance from subject (m)
@export var min_subject_distance: float = 3.0

@export_group("Environmental")
## Wind resistance factor (0 = no effect, 1 = full effect)
@export var wind_resistance: float = 0.8
## Cold sensitivity (affects battery at low temps)
@export var cold_sensitivity: float = 0.5
## Maximum safe wind speed (m/s)
@export var max_safe_wind: float = 20.0

# =============================================================================
# COMPONENTS
# =============================================================================

var drone_camera: DroneCamera
var battery: DroneBattery
var controller: DroneController

# =============================================================================
# STATE
# =============================================================================

## Current drone mode
var mode: GameEnums.DroneMode = GameEnums.DroneMode.SPECTATOR

## Subject being tracked (usually player)
var subject: Node3D

## Is drone active/flying
var is_active: bool = false

## Is drone grounded (not flying)
var is_grounded: bool = true

## Current altitude above terrain
var altitude_above_terrain: float = 0.0

## Distance to subject
var subject_distance: float = 0.0

## Current wind effect on drone. It is a heavy machine: it feels the weight of the
## wind, not each of its gusts
var wind_effect: Vector3 = Vector3.ZERO
var _wind := EasedMotion.new()

## Is drone fighting constraints
var is_constrained: bool = false

## How much of its speed the drone uses to go where it is told (1 = all).
## Holding against the wind is not slowed by this: a drone told to move
## slowly is still flying.
var speed_scale: float = 1.0

## While true the drone neither closes on a subject that has gone out of range
## nor is brought back to them. Set for a fatal sequence: the drone does not
## follow the climber into the void.
var let_subject_go: bool = false

## Current target position
var target_position: Vector3 = Vector3.ZERO

## What the drone does of its own accord, over and above being taken along with
## its subject (m/s)
var _own_velocity: Vector3 = Vector3.ZERO
var _was_carried: bool = false

## Where the drone takes off from, relative to its subject (slope frame:
## see DroneController.follow_offset)
const TAKE_OFF_OFFSET := Vector3(5.0, 8.0, 10.0)
## Beyond this many times the leash, the drone is brought back to its subject
const REACQUIRE_FACTOR := 2.0
## The most the wind can take of the spectator drone's speed
const SPECTATOR_WIND_SHARE := 0.6
## How soon the drone feels a change in the wind (1/s)
const WIND_RATE := 0.4
## How firmly it keeps off the ground and off its subject (1/s for each metre it is
## too near), and draws in on one it has lost touch with
const KEEP_CLEAR_RATE := 2.0
const REJOIN_RATE := 0.5

## Terrain service reference
var terrain_service: TerrainService

## Weather service reference
var weather_service: WeatherService


# =============================================================================
# INITIALIZATION
# =============================================================================

func _ready() -> void:
	DrawnMotion.moves_with_ticks(self)
	_setup_components()
	_connect_services()

	ServiceLocator.register_service("DroneEntity", self)
	print("[DroneEntity] Initialized")


func _setup_components() -> void:
	# Create battery system
	battery = DroneBattery.new()
	add_child(battery)

	# Create controller
	controller = DroneController.new()
	controller.drone = self
	add_child(controller)

	# Camera is added as child node in scene


func _connect_services() -> void:
	ServiceLocator.get_service_async("TerrainService", func(s): terrain_service = s)
	ServiceLocator.get_service_async("WeatherService", func(s): weather_service = s)
	ServiceLocator.get_service_async("PlayerController", func(s):
		set_subject(s)
		print("[DroneEntity] Tracking player")
	)


# =============================================================================
# ACTIVATION
# =============================================================================

## Activate the drone
func activate(start_mode: GameEnums.DroneMode = GameEnums.DroneMode.SPECTATOR) -> void:
	mode = start_mode
	is_active = true
	is_grounded = false

	# Take off beside the subject, if there is one yet
	reposition_to_subject()
	_set_battery_for_mode()

	EventBus.drone_mode_changed.emit(GameEnums.DroneMode.DISABLED, mode)
	print("[DroneEntity] Activated in %s mode" % GameEnums.DroneMode.keys()[mode])


## Deactivate/ground the drone
func deactivate(reason: String = "manual") -> void:
	is_active = false
	is_grounded = true
	velocity = Vector3.ZERO

	battery.stop_drain()

	drone_grounded.emit(reason)
	print("[DroneEntity] Grounded: %s" % reason)


## Switch drone mode
func set_mode(new_mode: GameEnums.DroneMode) -> void:
	var old_mode := mode
	mode = new_mode

	EventBus.drone_mode_changed.emit(old_mode, new_mode)

	# Adjust behavior based on mode
	match new_mode:
		GameEnums.DroneMode.SPECTATOR:
			# Full freedom, non-diegetic
			max_subject_distance = 150.0
		GameEnums.DroneMode.SCOUT:
			# Limited, player-controlled, costs battery
			max_subject_distance = 80.0
			battery.set_drain_multiplier(2.0)  # Scout mode drains faster
		GameEnums.DroneMode.DISABLED:
			deactivate("mode_disabled")
	if is_active:
		_set_battery_for_mode()


# =============================================================================
# PHYSICS
# =============================================================================

func _physics_process(delta: float) -> void:
	if not is_active or is_grounded:
		return

	# Update environmental effects
	_update_wind_effect(delta)

	# Update altitude
	_update_altitude()

	# Update distance to subject
	_update_subject_distance()

	# Check constraints
	_check_constraints()

	# Apply movement
	_apply_movement(delta)

	# Emit updates
	if Engine.get_physics_frames() % 3 == 0:
		position_updated.emit(global_position, velocity)


func _update_wind_effect(delta: float) -> void:
	if weather_service == null:
		wind_effect = Vector3.ZERO
		return

	var wind := _wind.toward(weather_service.get_wind_vector(), WIND_RATE, delta)
	var wind_strength := wind.length()

	# Wind is stronger clear of the ground. (This ran from x0.5 to x2: a drone
	# holding station beside a ridge, high above the slope below, met twice
	# the wind the climber did and could not stay.)
	var altitude_factor := clampf(0.7 + altitude_above_terrain / 100.0, 0.7, 1.3)

	# How hard the air is carrying the drone (see _apply_movement for what it
	# does about it)
	wind_effect = wind * wind_resistance * altitude_factor
	# The film crew's drone is flown by people whose job is to stay with the
	# climber: it makes headway in a storm. The climber's own scout drone has no
	# such help.
	if mode != GameEnums.DroneMode.SCOUT:
		wind_effect = wind_effect.limit_length(max_speed * SPECTATOR_WIND_SHARE)

	# Check if wind is too strong
	if wind_strength > max_safe_wind:
		# Drone struggles in high wind
		is_constrained = true
		constraint_hit.emit("high_wind")

		# Battery drains faster fighting wind
		if mode == GameEnums.DroneMode.SCOUT:
			battery.set_drain_multiplier(1.5)


func _update_altitude() -> void:
	if terrain_service == null:
		altitude_above_terrain = global_position.y
		return

	var terrain_height := terrain_service.get_height_at(global_position)
	altitude_above_terrain = global_position.y - terrain_height

	altitude_changed.emit(altitude_above_terrain)


func _update_subject_distance() -> void:
	if not is_instance_valid(subject):
		subject = null
		subject_distance = 0.0
		return

	subject_distance = global_position.distance_to(subject.global_position)
	# Hopelessly out of touch (the climber was moved, or a new run began
	# elsewhere): be flown back to them rather than chase for minutes
	if subject_distance > max_subject_distance * REACQUIRE_FACTOR and not let_subject_go:
		reposition_to_subject()


func _check_constraints() -> void:
	is_constrained = false

	# (_apply_movement does something about them)
	if altitude_above_terrain < min_altitude:
		is_constrained = true
		constraint_hit.emit("min_altitude")
	elif altitude_above_terrain > max_altitude:
		is_constrained = true
		constraint_hit.emit("max_altitude")

	if subject and not let_subject_go:
		if subject_distance > max_subject_distance:
			is_constrained = true
			constraint_hit.emit("max_distance")
		elif subject_distance < min_subject_distance:
			is_constrained = true
			constraint_hit.emit("min_distance")

	# Battery constraint
	if battery.is_critical():
		constraint_hit.emit("low_battery")
		EventBus.drone_battery_low.emit(battery.get_level())

	if battery.is_dead():
		deactivate("battery_dead")


func _apply_movement(delta: float) -> void:
	# Taken along with a subject it follows, the drone has only the difference to
	# fly. Told to go somewhere else, or to stop, it has all its speed itself.
	var carried := controller.get_carried_velocity()
	var is_carried := controller.is_following or controller.is_orbiting
	if is_carried != _was_carried:
		_was_carried = is_carried
		_own_velocity = velocity - carried

	var wanted := controller.get_movement_input() * speed_scale
	# (what it takes to come to rest on its station grows with its speed)
	var most := maxf(acceleration, _own_velocity.length() * response * 0.3)
	if not is_carried and wanted.length() < _own_velocity.length():
		most = deceleration
	_own_velocity += ((wanted - _own_velocity) * (1.0 - exp(-response * delta))).limit_length(most * delta)
	var asked := carried + _own_velocity
	asked += _keep_clear(asked)

	# The drone flies through moving air. To make the ground speed it wants it
	# has to fly that minus the wind, and it can only fly so fast: wind it can
	# out-fly costs it nothing but effort, and anything stronger carries it
	# off.
	var top := max_speed if mode == GameEnums.DroneMode.SCOUT else chase_speed
	velocity = (asked - wind_effect).limit_length(top) + wind_effect

	# Clamp speed
	var over_ground := Vector2(velocity.x, velocity.z).limit_length(top)
	velocity = Vector3(over_ground.x, clampf(velocity.y, -descent_rate, climb_rate), over_ground.y)

	# Move
	move_and_slide()


## What it takes to stay off the ground, here and where the drone is going, and
## neither on top of its subject nor out of touch with them. Nothing at the edge
## and more the further beyond it: no jolt where one of these begins.
func _keep_clear(asked: Vector3) -> Vector3:
	var push := Vector3.ZERO
	if terrain_service != null:
		var short := 0.0
		for ahead: float in [0.0, 0.5, 1.0]:
			var there := global_position + asked * ahead
			if terrain_service.has_terrain_at(there):
				short = maxf(short, terrain_service.get_height_at(there) + min_altitude - there.y)
		push.y += short * KEEP_CLEAR_RATE
	if altitude_above_terrain > max_altitude:
		push.y -= (altitude_above_terrain - max_altitude) * REJOIN_RATE
	if subject != null and not let_subject_go and subject_distance > 0.1:
		var away := (global_position - subject.global_position) / subject_distance
		push += away * maxf(min_subject_distance - subject_distance, 0.0) * KEEP_CLEAR_RATE
		push -= away * minf(maxf(subject_distance - max_subject_distance, 0.0) * REJOIN_RATE, max_speed)
	return push


# =============================================================================
# TARGETING
# =============================================================================

## Set the subject to track
func set_subject(new_subject: Node3D) -> void:
	var changed := new_subject != subject
	subject = new_subject
	if not is_instance_valid(subject):
		return
	# The subject often arrives after the drone has been activated (the
	# climber registers late): without this the drone stayed where it was
	# created, at the world's origin, kilometres below the summit
	if is_active and (changed or global_position.distance_to(subject.global_position) > max_subject_distance):
		reposition_to_subject()


## The battery is the scout drone's limit (the climber's own, in the pack).
## The spectator drone is the film crew's: it is there for the whole day, or
## it would have landed long before the moments it exists to film.
func _set_battery_for_mode() -> void:
	if mode == GameEnums.DroneMode.SCOUT:
		battery.start_drain()
	else:
		battery.stop_drain()
		battery.set_level(1.0)


## Put the drone beside its subject, at a station clear of the ground, going along
## with them and looking at them
func reposition_to_subject(offset: Vector3 = TAKE_OFF_OFFSET) -> void:
	if not is_instance_valid(subject) or controller == null:
		return
	controller.start_afresh()
	# (in the middle of a shot, where that shot is taken from)
	global_position = controller.station_for(controller.follow_offset if controller.is_following else offset)
	velocity = controller.get_carried_velocity()
	_own_velocity = Vector3.ZERO
	subject_distance = global_position.distance_to(subject.global_position)
	if subject_distance > 0.1:
		look_at(subject.global_position, Vector3.UP)
	DrawnMotion.jumped(self)
	if drone_camera != null:
		drone_camera.look_at_position(subject.global_position)


## Move toward a target position
func move_to(position: Vector3, speed_factor: float = 1.0) -> void:
	target_position = position
	controller.set_target_position(position, speed_factor)


## Look at a position
func look_at_target(target: Vector3) -> void:
	if drone_camera:
		drone_camera.look_at_position(target)
	else:
		look_at(target, Vector3.UP)


## Get current look direction
func get_look_direction() -> Vector3:
	return -global_transform.basis.z


# =============================================================================
# QUERIES
# =============================================================================

func is_flying() -> bool:
	return is_active and not is_grounded


func get_battery_level() -> float:
	return battery.get_level()


func get_signal_strength() -> float:
	return battery.get_signal_strength(subject_distance)


func is_in_constraints() -> bool:
	return is_constrained


func get_mode() -> GameEnums.DroneMode:
	return mode


func get_subject() -> Node3D:
	return subject


func get_summary() -> Dictionary:
	return {
		"mode": GameEnums.DroneMode.keys()[mode],
		"active": is_active,
		"grounded": is_grounded,
		"altitude": altitude_above_terrain,
		"subject_distance": subject_distance,
		"battery": battery.get_level(),
		"signal": get_signal_strength(),
		"constrained": is_constrained,
		"wind_effect": wind_effect.length()
	}
