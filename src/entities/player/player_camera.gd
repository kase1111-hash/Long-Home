class_name PlayerCamera
extends Node3D
## Third-person chase camera with terrain collision and stability effects.
## Provides diegetic feedback through camera behaviour (sway, shake, distance).
##
## The pivot is top_level: its transform is global, so the parent body's
## motion is never applied twice. The Camera3D child keeps an identity local
## transform, so this node's global position IS the camera position and its
## orientation IS the view direction.
##
## It is moved with every picture that is drawn, and goes by where the climber is
## drawn in it (PlayerController.get_drawn_transform). So the view turns as soon
## as it can be seen to, the climber does not tremble in it, and the smoothing
## comes to the same however far apart the pictures are. Where nothing is drawn
## between two physics ticks (Godot 4.2, see DrawnMotion) it moves with those.
##
## Mouse mode is owned by main.gd (captured during DESCENT, visible elsewhere).
## This node only reads the mode to decide whether mouse motion should look.

# =============================================================================
# CONFIGURATION
# =============================================================================

@export_group("Distance")
@export var default_distance: float = 5.0
@export var min_distance: float = 2.0
@export var max_distance: float = 10.0
@export var distance_lerp_speed: float = 3.0

@export_group("Rotation")
@export var mouse_sensitivity: float = 0.003
## How fast the right stick turns the view at full deflection (radians/second)
@export var stick_yaw_speed: float = 2.6
@export var stick_pitch_speed: float = 1.6
## Negative pitch looks down on the climber; positive puts the camera low
@export var min_pitch: float = -75.0
@export var max_pitch: float = 25.0
## Position smoothing rate (1/s). Higher = tighter follow, less lag
@export var position_lerp_speed: float = 14.0

@export_group("Offset")
## x = over-the-shoulder offset along camera right, y = height above feet
@export var shoulder_offset: Vector3 = Vector3(0.45, 1.45, 0)
@export var look_ahead_distance: float = 2.0
@export var look_ahead_lerp: float = 2.0

@export_group("Effects")
@export var sway_enabled: bool = true

## From the player's settings (GameSettings): mouse speed, which way the
## mouse tilts the view, and how much of the sway and shake is shown
var sensitivity_scale: float = 1.0
## The same for looking with a gamepad's right stick
var stick_scale: float = 1.0
var invert_y: bool = false
var motion_scale: float = 1.0
@export var sway_amount: float = 0.02
@export var sway_speed: float = 2.0
@export var shake_decay: float = 5.0

## Minimum distance kept from any surface the collision ray hits, measured
## back along the ray. On a slope nearly parallel to the ray that is next to
## nothing off the ground, hence GROUND_CLEARANCE
const COLLISION_MARGIN := 0.3

## Height kept over the terrain. Any lower and the bottom of the near plane
## dips into the slope, which shows the void under it
const GROUND_CLEARANCE := 0.35

## The most the camera is raised to get that clearance. Needing more means a
## ridge or a cliff is in the way: it then comes in toward the climber
## instead of popping up on top
const MAX_GROUND_LIFT := 0.6

## Open air kept to every side, for walls too steep for GROUND_CLEARANCE to
## say anything (from about 55 degrees). The corners of the near plane are
## 0.17 m out, 0.21 on a very wide screen
const WALL_CLEARANCE := 0.25
## All round, for looking for them
const COMPASS: Array[Vector3] = [
	Vector3(1, 0, 0), Vector3(0.7071, 0, 0.7071), Vector3(0, 0, 1), Vector3(-0.7071, 0, 0.7071),
	Vector3(-1, 0, 0), Vector3(-0.7071, 0, -0.7071), Vector3(0, 0, -1), Vector3(0.7071, 0, -0.7071),
]

## Height over the feet at which the camera passes over the helmet, where it
## would otherwise be in the climber
const OVER_THE_HELMET := 2.0

## Closer to the point it looks at than this, the camera looks past it: a
## hand's breadth to the side would otherwise swing the view right round
const MIN_AIM_DISTANCE := 1.5

## With less room than this behind the climber, the camera looks over the
## other shoulder if that has SHOULDER_GAIN more. Over the first one it would
## be up against the climber's back, or in it
const CRAMPED_DISTANCE := 1.2
const SHOULDER_GAIN := 0.3
## Room enough to go back
const ROOMY_DISTANCE := 1.8
## Rate of changing over (1/s)
const SHOULDER_LERP_SPEED := 10.0

## Rate at which the camera goes down for a slide, and comes back up (1/s)
const LOWERING_SPEED := 6.0

## Seconds a jolt of the shake lasts
const SHAKE_STEP := 1.0 / 60.0

# =============================================================================
# STATE
# =============================================================================

## Reference to player controller
var player: PlayerController

## Where the climber is drawn, and how far that has moved since the camera last
## did
var _climber := Transform3D.IDENTITY
var _climber_moved := Vector3.ZERO

## Current camera (actual)
@onready var camera: Camera3D = $Camera3D

## Current yaw (horizontal orbit, radians). Initialised from the player facing
var yaw: float = 0.0

## Current pitch (vertical orbit, radians)
var pitch: float = deg_to_rad(-18.0)

## Current distance from player
var current_distance: float = 5.0

## Target distance
var target_distance: float = 5.0

## Look ahead offset (based on velocity)
var look_ahead_offset: Vector3 = Vector3.ZERO

## Current sway offset
var sway_offset: Vector3 = Vector3.ZERO

## Sway time accumulator
var sway_time: float = 0.0

## Current shake intensity
var shake_intensity: float = 0.0

## Shake offset
var shake_offset: Vector3 = Vector3.ZERO
var _shake_time: float = 0.0
## (its own: how many pictures are drawn is not to change what the climber meets)
var _rng := RandomNumberGenerator.new()

## Metres the camera is lower for the speed of a slide
var _lowered: float = 0.0

## Which shoulder the camera looks over: 1 is the one in shoulder_offset, -1
## the other, and in between on the way
var shoulder_side: float = 1.0
var _wanted_side: float = 1.0

## Is camera collision enabled
var collision_enabled: bool = true

## Collision raycast (terrain layer only)
var collision_ray: RayCast3D

## False until the camera has snapped behind the player once
var _initialised: bool = false


# =============================================================================
# LIFECYCLE
# =============================================================================

func _ready() -> void:
	# Enforce the global-space contract even if the scene forgets it
	top_level = true
	DrawnMotion.moves_with_pictures(self)
	# Before everything that looks at the climber through it
	process_priority = -10
	if camera != null:
		camera.transform = Transform3D.IDENTITY

	# Setup collision ray. It is top_level too, so its target_position can be
	# given in world axes regardless of how this pivot is rotated
	collision_ray = RayCast3D.new()
	collision_ray.name = "CollisionRay"
	collision_ray.top_level = true
	collision_ray.enabled = false  # Updated manually with force_raycast_update()
	collision_ray.collision_mask = 1  # Terrain layer
	collision_ray.hit_from_inside = false
	add_child(collision_ray)

	# The pivot lives inside the player scene, so the parent is the controller.
	# Prefer it over the service registry (which may still hold a previous run's
	# freed player until the new one registers)
	player = get_parent() as PlayerController
	if player != null:
		_connect_player()
	else:
		ServiceLocator.get_service_async("PlayerController", _on_player_ready)

	# The player's camera settings, now and whenever they change
	var settings := ServiceLocator.get_service("GameSettings") as GameSettings
	if settings != null:
		settings.changed.connect(_on_setting_changed)
		for key in ["mouse_sensitivity", "stick_sensitivity", "invert_y", "camera_sway"]:
			_on_setting_changed(key, settings.get_value(key))


func _on_setting_changed(key: String, value: Variant) -> void:
	match key:
		"mouse_sensitivity":
			sensitivity_scale = float(value)
		"stick_sensitivity":
			stick_scale = float(value)
		"invert_y":
			invert_y = bool(value)
		"camera_sway":
			motion_scale = float(value)


func _on_player_ready(service: Object) -> void:
	if not is_instance_valid(service):
		return
	player = service as PlayerController
	if player != null:
		_connect_player()


func _connect_player() -> void:
	if not player.stability_changed.is_connected(_on_stability_changed):
		player.stability_changed.connect(_on_stability_changed)
	if not player.micro_slip_occurred.is_connected(_on_micro_slip):
		player.micro_slip_occurred.connect(_on_micro_slip)
	print("[PlayerCamera] Connected to PlayerController")


# =============================================================================
# INPUT
# =============================================================================

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			var motion := event as InputEventMouseMotion
			var speed := mouse_sensitivity * sensitivity_scale
			var moved := motion.relative
			if OS.has_feature("web"):
				# As far as the mouse went. The other grows as the picture on the
				# page shrinks, and full screen would turn at another speed
				moved = motion.get("screen_relative")  # (Godot 4.2 has none)
			yaw -= moved.x * speed
			pitch -= moved.y * speed * (-1.0 if invert_y else 1.0)
			pitch = clampf(pitch, deg_to_rad(min_pitch), deg_to_rad(max_pitch))


## Looking with the right stick: it turns the view at a rate, where the mouse
## moves it by a distance. A little past the deadzone turns slowly, the
## rim turns fast.
func _update_stick_look(delta: float) -> void:
	if GameStateManager.current_state != GameEnums.GameState.DESCENT or not InputMap.has_action("look_left"):
		return
	var look := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	if look == Vector2.ZERO:
		return
	var turn := look * look.length() * stick_scale
	yaw -= turn.x * stick_yaw_speed * delta
	pitch -= turn.y * stick_pitch_speed * delta * (-1.0 if invert_y else 1.0)
	pitch = clampf(pitch, deg_to_rad(min_pitch), deg_to_rad(max_pitch))


# =============================================================================
# UPDATE
# =============================================================================

func _process(delta: float) -> void:
	if DrawnMotion.is_on(self):
		_follow(delta)


func _physics_process(delta: float) -> void:
	if not DrawnMotion.is_on(self):
		_follow(delta)


func _follow(delta: float) -> void:
	if player == null or not is_instance_valid(player):
		return

	var was := _climber.origin
	_climber = player.get_drawn_transform()
	_climber_moved = _climber.origin - was if _initialised else Vector3.ZERO

	_update_stick_look(delta)

	# Update sway
	_update_sway(delta)

	# Update shake
	_update_shake(delta)

	# Update look ahead
	_update_look_ahead(delta)

	# Update distance
	_update_distance(delta)
	_lowered = lerpf(_lowered, _wanted_lowering(), 1.0 - exp(-LOWERING_SPEED * delta))

	# Calculate camera position
	_update_camera_position(delta)


func _update_sway(delta: float) -> void:
	if not sway_enabled:
		sway_offset = Vector3.ZERO
		return

	sway_time += delta * sway_speed

	# Get sway amount from player body state
	var sway_factor := 0.0
	if player.body_state:
		sway_factor = player.body_state.get_camera_sway()

	# Additional sway from stability
	sway_factor += (1.0 - player.stability) * 0.5

	# Calculate sway
	var sway_x := sin(sway_time * 1.3) * sway_amount * sway_factor
	var sway_y := sin(sway_time * 1.7) * sway_amount * sway_factor * 0.5

	sway_offset = Vector3(sway_x, sway_y, 0) * motion_scale


func _update_shake(delta: float) -> void:
	if shake_intensity > 0.01:
		# Random shake offset, as often as it takes to be the same shake however
		# many pictures there are
		_shake_time += delta
		if _shake_time >= SHAKE_STEP:
			_shake_time = fmod(_shake_time, SHAKE_STEP)
			shake_offset = Vector3(
				_rng.randf_range(-1, 1) * shake_intensity,
				_rng.randf_range(-1, 1) * shake_intensity * 0.5,
				_rng.randf_range(-1, 1) * shake_intensity * 0.3
			) * motion_scale

		# Decay shake
		shake_intensity *= exp(-shake_decay * delta)
	else:
		shake_intensity = 0.0
		shake_offset = Vector3.ZERO
		_shake_time = 0.0


func _update_look_ahead(delta: float) -> void:
	# Look ahead in movement direction
	var velocity_horizontal := Vector3(player.velocity.x, 0, player.velocity.z)
	var speed := velocity_horizontal.length()

	var t := 1.0 - exp(-look_ahead_lerp * delta)
	if speed > 0.5:
		var target_offset := velocity_horizontal.normalized() * minf(speed, look_ahead_distance)
		look_ahead_offset = look_ahead_offset.lerp(target_offset, t)
	else:
		look_ahead_offset = look_ahead_offset.lerp(Vector3.ZERO, t)


func _update_distance(delta: float) -> void:
	# Adjust distance based on state
	match player.current_state:
		GameEnums.PlayerMovementState.SLIDING:
			target_distance = default_distance * 1.3  # Pull back during slide
		GameEnums.PlayerMovementState.SKIING:
			# Further back the faster you go, to see the line ahead
			var speed := player.smooth_velocity.length()
			target_distance = default_distance * lerpf(1.1, 1.6, clampf(speed / 20.0, 0.0, 1.0))
		GameEnums.PlayerMovementState.ROPING:
			target_distance = default_distance * 1.25  # Room to see the face below
		GameEnums.PlayerMovementState.DOWNCLIMBING:
			target_distance = default_distance * 0.8  # Closer during downclimb
		_:
			target_distance = default_distance

	target_distance = clampf(target_distance, min_distance, max_distance)
	current_distance = lerpf(current_distance, target_distance, 1.0 - exp(-distance_lerp_speed * delta))


func _update_camera_position(delta: float) -> void:
	# First update: sit behind the climber, looking the way they face
	if not _initialised:
		yaw = _climber.basis.get_euler().y
		current_distance = default_distance
		target_distance = default_distance
		_lowered = _wanted_lowering()

	var orbit_basis := Basis.from_euler(Vector3(pitch, yaw, 0))
	_update_shoulder(orbit_basis, delta)

	var target_point := _target_point(shoulder_side)
	var ideal_position := _orbit_position(target_point, orbit_basis)

	# Apply sway and shake
	ideal_position += sway_offset + shake_offset

	# Smooth camera movement (frame-rate independent; snaps on first update)
	if _initialised:
		global_position = DrawnMotion.come_after(global_position, ideal_position, _climber_moved, position_lerp_speed, delta)
	else:
		global_position = ideal_position
		_initialised = true

	# Sway, shake and the lag of the smoothing can all take it back down
	if collision_enabled:
		# (nor go up into a block that leans over the climber)
		var in_view := _check_collision(_above_feet(), _over_the_climber(global_position))
		global_position = _clear_of_terrain(target_point, in_view, MAX_GROUND_LIFT)

	# Up close, aim past the target, the way the player looks
	var too_close := MIN_AIM_DISTANCE - global_position.distance_to(target_point)
	if too_close > 0.0:
		target_point -= orbit_basis.z * too_close

	# Aim this pivot (and therefore the identity-transform camera) at the target.
	# When the climber drops straight down (a fall, or the spawn settling onto
	# the ground) the camera can end up directly above them; look_at rejects
	# an up vector parallel to the view, so fall back to a horizontal up
	var to_target := target_point - global_position
	if to_target.length_squared() > 0.0001:
		var up := Vector3.UP
		if absf(to_target.normalized().dot(Vector3.UP)) > 0.995:
			up = Basis(Vector3.UP, yaw).z
		look_at(target_point, up)


## What the camera looks at: above the feet, offset over the shoulder along
## camera right
func _target_point(side: float) -> Vector3:
	var shoulder := _above_feet() + Basis(Vector3.UP, yaw).x * shoulder_offset.x * side
	var ahead := look_ahead_offset + get_slide_camera_offset()
	# Beside a boulder or a steep wall that can be inside it, and a ray from there
	# hits nothing
	if collision_enabled:
		return _clear_of_terrain(_above_feet(), _check_collision(_above_feet(), shoulder) + ahead, 0.0)
	return shoulder + ahead


## Where the orbit's pitch, yaw and distance put the camera, short of the
## terrain and of a corner that would hide the climber from it
func _orbit_position(target: Vector3, orbit_basis: Basis) -> Vector3:
	var ideal_position := target + orbit_basis * Vector3(0, 0, current_distance)
	if collision_enabled:
		var in_view := _check_collision(_above_feet(), _check_collision(target, ideal_position))
		return _clear_of_terrain(target, in_view, MAX_GROUND_LIFT)
	return ideal_position


## Change shoulders where a wall leaves no room behind this one
func _update_shoulder(orbit_basis: Basis, delta: float) -> void:
	if not _initialised or not collision_enabled:
		_wanted_side = 1.0
	# With room behind the climber there is nothing to weigh up
	if collision_enabled and not (_initialised and _wanted_side > 0.0 \
			and global_position.distance_to(_above_feet()) > ROOMY_DISTANCE):
		var room := _room_over(1.0, orbit_basis)
		if _wanted_side > 0.0:
			if room < CRAMPED_DISTANCE and _room_over(-1.0, orbit_basis) > room + SHOULDER_GAIN:
				_wanted_side = -1.0
		elif room > ROOMY_DISTANCE or room > _room_over(-1.0, orbit_basis):
			_wanted_side = 1.0
	if _initialised:
		shoulder_side = lerpf(shoulder_side, _wanted_side, 1.0 - exp(-SHOULDER_LERP_SPEED * delta))
	else:
		shoulder_side = _wanted_side


## How far from the climber the camera gets, looking over that shoulder
func _room_over(side: float, orbit_basis: Basis) -> float:
	return _orbit_position(_target_point(side), orbit_basis).distance_to(_above_feet())


## At shoulder height over the climber's feet: open air, whatever is beside them.
## Deep in an avalanche's debris it is over the snow: a ray from under it would
## hit the ground from below
func _above_feet() -> Vector3:
	var above := _climber.origin + Vector3(0, shoulder_offset.y, 0)
	return above + Vector3(0, _lift_needed(above), 0)


func _check_collision(target: Vector3, ideal_pos: Vector3) -> Vector3:
	if collision_ray == null or not collision_ray.is_inside_tree():
		return ideal_pos

	collision_ray.global_transform = Transform3D(Basis.IDENTITY, target)
	collision_ray.target_position = ideal_pos - target
	collision_ray.force_raycast_update()

	if collision_ray.is_colliding():
		var collision_point := collision_ray.get_collision_point()
		var back_toward_target := target - collision_point
		# Keep a margin in front of the surface, always on the target's side
		return collision_point + back_toward_target.limit_length(
			minf(COLLISION_MARGIN, back_toward_target.length() * 0.5))

	return ideal_pos


## The nearest place to [param point] that is clear of the terrain: straight
## up, or, where that takes more than [param max_lift] (a jump onto a ridge or
## a cliff), back toward [param open], a place known to be clear, as far as
## it takes. Then out from any wall beside it
func _clear_of_terrain(open: Vector3, point: Vector3, max_lift: float) -> Vector3:
	var lift := _lift_needed(point)
	if lift > max_lift:
		# Out from the open to the last place before the ground gets too high.
		# Closed in on by halves: whole steps would show as jitter
		var steps := ceili(open.distance_to(point) / 0.25)
		var blocked := point
		for i in range(1, steps):
			var probe := open.lerp(point, float(i) / steps)
			if _lift_needed(probe) > max_lift:
				blocked = probe
				break
			open = probe
		for i in range(5):
			var middle := open.lerp(blocked, 0.5)
			if _lift_needed(middle) > max_lift:
				blocked = middle
			else:
				open = middle
		point = open
		lift = minf(_lift_needed(point), max_lift)
	return _off_the_wall(point + Vector3(0, lift, 0))


## Sideways out of reach of ground that rises above [param point] within
## WALL_CLEARANCE. Between two walls it stays where it is
func _off_the_wall(point: Vector3) -> Vector3:
	var terrain := player.terrain_service
	if terrain == null or not terrain.has_terrain_at(point):
		return point
	var ground := terrain.get_height_at(point)
	var headroom := point.y - ground
	if headroom <= 0.0:
		return point
	var away := Vector3.ZERO
	var furthest := 0.0
	for direction in COMPASS:
		var toward := direction * WALL_CLEARANCE
		var rise := terrain.get_height_at(point + toward) - ground
		if rise > headroom:
			# The wall is as high as the point part of the way there: that part
			# is what there is, the rest is what is missing
			var missing := 1.0 - headroom / rise
			away -= toward * missing
			furthest = maxf(furthest, WALL_CLEARANCE * missing)
	return point + away.normalized() * furthest


## Up over the helmet if [param point] is in the climber or the pack on their
## back: when walls leave no room beside them, or on the way from one shoulder
## to the other. Eases in from all sides, so that nothing jumps
func _over_the_climber(point: Vector3) -> Vector3:
	var top := _climber.origin.y + OVER_THE_HELMET
	# Nowhere near them (nor on the slope below, beside their feet)
	if point.y >= top or point.distance_squared_to(_above_feet()) > 1.5:
		return point
	var from_climber := _climber.basis.inverse() * (point - _climber.origin)
	var within := (1.0 - smoothstep(0.27, 0.43, absf(from_climber.x))) \
		* (1.0 - smoothstep(0.55, 0.85, from_climber.z)) \
		* smoothstep(-0.55, -0.35, from_climber.z)
	return Vector3(point.x, lerpf(point.y, top, within), point.z)


## How far a point has to go up to have GROUND_CLEARANCE under it (0 if it
## has, or if there is no terrain there)
func _lift_needed(point: Vector3) -> float:
	var terrain := player.terrain_service
	if terrain == null or not terrain.has_terrain_at(point):
		return 0.0
	return maxf(terrain.get_height_at(point) + GROUND_CLEARANCE - point.y, 0.0)


# =============================================================================
# CONTROL
# =============================================================================

## Re-seat the camera behind the climber right away (e.g. after a respawn or
## teleport) so the next rendered frame is already correct, with the climber
## where they were put
func snap_behind_player() -> void:
	_initialised = false
	if is_inside_tree() and player != null and is_instance_valid(player) and player.is_inside_tree():
		player.jumped()
		_climber = player.get_drawn_transform()
		_climber_moved = Vector3.ZERO
		_update_camera_position(0.0)
		# Re-seat once more on the next update in case the climber is turned
		# after this call
		_initialised = false


# =============================================================================
# EFFECTS
# =============================================================================

## Add camera shake
func add_shake(intensity: float) -> void:
	shake_intensity = maxf(shake_intensity, intensity)


## Trigger micro-slip camera effect
func _on_micro_slip(severity: float) -> void:
	add_shake(severity * 0.3)


## Adjust camera for stability changes
func _on_stability_changed(stability: float, _posture: GameEnums.PostureState) -> void:
	if stability < 0.3:
		add_shake(0.1)


# =============================================================================
# SLIDING CAMERA BEHAVIOR
# =============================================================================

## Get slide camera adjustments
func get_slide_camera_offset() -> Vector3:
	return Vector3(0, -_lowered, 0)


## Lower camera during slide
func _wanted_lowering() -> float:
	if player.current_state != GameEnums.PlayerMovementState.SLIDING \
			and player.current_state != GameEnums.PlayerMovementState.SKIING:
		return 0.0
	return minf(player.smooth_velocity.length() / 20.0, 0.5)


# =============================================================================
# DEBUG
# =============================================================================

func get_debug_info() -> Dictionary:
	return {
		"yaw": rad_to_deg(yaw),
		"pitch": rad_to_deg(pitch),
		"distance": current_distance,
		"shake": shake_intensity,
		"sway": sway_offset.length()
	}
