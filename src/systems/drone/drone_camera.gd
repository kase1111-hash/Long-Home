class_name DroneCamera
extends Camera3D
## Cinematic camera attached to drone
## Provides documentary-style footage with imperfections
##
## Design Philosophy:
## - The camera hangs in a heavy gimbal: it turns slowly, starts and stops softly and
##   never trembles. The motors do not show in the picture, and of a storm there is
##   only a slow lean
## - Camera has character - it's not a perfect tracking shot: it responds late now and
##   then, and frames a little off
## - Signal degradation affects visual quality
## - Different shot intents change camera behavior
##
## It flies with the drone, which moves with the physics ticks, and turns with the
## pictures: so it aims from where the drone is drawn at where the climber is
## drawn (DrawnMotion).

# =============================================================================
# SIGNALS
# =============================================================================

signal shot_framed(subject_in_frame: bool)
signal focus_changed(focus_distance: float)
signal exposure_changed(exposure: float)

# =============================================================================
# CONFIGURATION
# =============================================================================

@export_group("Lens")
## Default field of view
@export var default_fov: float = 60.0
## Wide shot FOV
@export var wide_fov: float = 85.0
## Tight/close shot FOV. Still a wide lens: "wide lenses only, no sniper zoom"
## (SPEC-SHEET, camera language rules). It was 35, a telephoto.
@export var tight_fov: float = 55.0
## How soon the lens is at a new width (1/s, see EasedMotion)
@export var zoom_rate: float = 0.9

@export_group("Movement")
## How soon the view comes round to the subject (1/s, see EasedMotion). Each shot has
## its own
@export var turn_rate: float = 1.4
## The same when the subject is about to leave the picture
@export var hurried_turn_rate: float = 5.0
## Look-ahead when tracking movement (seconds of the subject's way)
@export var look_ahead_factor: float = 0.5
## and the most of it, as a share of the distance to them: they stay in the middle
## part of the picture
@export var look_ahead_limit: float = 0.1

@export_group("Wind")
## How far the picture leans in the strongest wind, blowing across the view (degrees)
@export var wind_lean: float = 1.0
## How soon it does (1/s): over many seconds, so that gusts do not show
@export var lean_rate: float = 0.25

@export_group("Signal Effects")
## Enable signal degradation effects
@export var signal_effects_enabled: bool = true
## Noise intensity at zero signal
@export var max_noise_intensity: float = 0.3
## Dropout probability at low signal
@export var dropout_chance: float = 0.1

# =============================================================================
# STATE
# =============================================================================

## Current target to track
var target: Node3D

## Current shot intent
var shot_intent: GameEnums.ShotIntent = GameEnums.ShotIntent.CONTEXT

## Target FOV based on intent
var target_fov: float = 60.0

## Which way the camera looks (radians: pitch, yaw), the lean of the picture (roll)
## and the lens (degrees, in x), each on its way to where it should be
var _view := EasedMotion.new()
var _lean := EasedMotion.new()
var _lens := EasedMotion.new()

## Seconds for which the operator is slow to respond (see hesitate)
var _slow_for: float = 0.0

## How far off the subject the picture is framed (radians: pitch, yaw), and for how long
var _framing := Vector3.ZERO
var _framing_for: float = 0.0

## Metres above the subject's feet the camera looks at
const AIM_HEIGHT := 1.0
## Where in the picture (0 the middle, 1 the edge) the subject starts to be about to
## leave it, and where they are as good as gone
const HURRY_FROM := 0.35
const HURRY_FULLY := 0.9
## What is left of the turn rate while the operator is slow
const SLOW_SHARE := 0.4
## The steepest the camera looks up or down (radians): straight down there is no "up"
const STEEPEST := 1.48
## Seconds a framing that is a little off is kept
const FRAMING_HOLD := 3.0

## Is subject currently in frame
var subject_in_frame: bool = true

## Current signal strength (affects quality)
var signal_strength: float = 1.0

## Is experiencing signal dropout
var in_dropout: bool = false

## Dropout timer
var dropout_timer: float = 0.0

## Current wind strength
var wind_strength: float = 0.0

## Parent drone entity
var drone: DroneEntity


# =============================================================================
# INITIALIZATION
# =============================================================================

func _ready() -> void:
	DrawnMotion.moves_with_pictures(self)
	fov = default_fov
	target_fov = default_fov
	_lens.put(Vector3(fov, 0.0, 0.0))
	_take_view_from(global_transform.basis)

	# Get parent drone
	var parent := get_parent()
	if parent is DroneEntity:
		drone = parent


# =============================================================================
# UPDATE
# =============================================================================

func _process(delta: float) -> void:
	_update_view(delta)
	_update_fov(delta)
	_update_signal_effects(delta)


## Turn the view a step further. It depends on the time that passed only, not on
## how many pictures that made.
func _update_view(delta: float) -> void:
	_slow_for = maxf(_slow_for - delta, 0.0)
	_framing_for = maxf(_framing_for - delta, 0.0)
	if is_instance_valid(target):
		_turn_to_target(delta)
	else:
		# Nobody to look at: the view comes to rest where it is
		_view.coast(turn_rate, delta)

	# The wind from one side, as a lean to the other
	var across := 0.0
	if drone != null and drone.wind_effect.length_squared() > 0.01:
		across = drone.wind_effect.normalized().dot(global_transform.basis.x)
	_lean.toward(Vector3(-deg_to_rad(wind_lean) * wind_strength * across, 0.0, 0.0), lean_rate, delta)

	global_transform.basis = Basis.from_euler(Vector3(_view.at.x, _view.at.y, _lean.at.x))
	_check_framing()


func _turn_to_target(delta: float) -> void:
	var here := DrawnMotion.transform_of(drone) * position if drone != null else global_position
	var there := DrawnMotion.transform_of(target).origin + Vector3.UP * AIM_HEIGHT

	# How near the edge of the picture they are, and so how much of a hurry it is
	var off := _angles_to(there - here) - _view.at
	var half := deg_to_rad(fov) * 0.5
	var out := maxf(absf(off.x), absf(off.y) * cos(_view.at.x)) / maxf(half, 0.01)
	var calm := turn_rate * (SLOW_SHARE if _slow_for > 0.0 else 1.0)
	var rate := lerpf(calm, hurried_turn_rate, smoothstep(HURRY_FROM, HURRY_FULLY, out))

	# Look a little ahead of them, along the way they go once its bumps are evened out
	if drone != null and drone.controller != null and target == drone.subject:
		there += (drone.controller.get_subject_velocity() * look_ahead_factor) \
			.limit_length(here.distance_to(there) * look_ahead_limit)
	var goal := _angles_to(there - here)
	if _framing_for > 0.0:
		goal += _framing
	goal.x = clampf(goal.x, -STEEPEST, STEEPEST)
	_view.toward(goal, rate, delta)


## A direction as pitch and yaw, the yaw on the same turn as the view's
func _angles_to(direction: Vector3) -> Vector3:
	var flat := Vector2(direction.x, direction.z).length()
	if flat < 0.01:
		return Vector3(signf(direction.y) * STEEPEST, _view.at.y, 0.0)
	var yaw := atan2(-direction.x, -direction.z)
	return Vector3(atan2(direction.y, flat), _view.at.y + wrapf(yaw - _view.at.y, -PI, PI), 0.0)


## Look where a basis does, at rest
func _take_view_from(basis_now: Basis) -> void:
	_view.put(Vector3.ZERO)
	_view.put(_angles_to(-basis_now.z))


func _check_framing() -> void:
	if target == null:
		subject_in_frame = false
		return

	# Project subject position to screen
	var screen_pos := unproject_position(target.global_position)
	var viewport_size := get_viewport().get_visible_rect().size

	# Check if in center area (with margin)
	var margin := 0.2
	var in_x := screen_pos.x > viewport_size.x * margin and screen_pos.x < viewport_size.x * (1.0 - margin)
	var in_y := screen_pos.y > viewport_size.y * margin and screen_pos.y < viewport_size.y * (1.0 - margin)

	var was_in_frame := subject_in_frame
	subject_in_frame = in_x and in_y

	if was_in_frame != subject_in_frame:
		shot_framed.emit(subject_in_frame)


func _update_fov(delta: float) -> void:
	fov = _lens.toward(Vector3(target_fov, 0.0, 0.0), zoom_rate, delta).x


func _update_signal_effects(delta: float) -> void:
	if not signal_effects_enabled:
		return

	# Handle signal dropouts
	if in_dropout:
		dropout_timer -= delta
		if dropout_timer <= 0:
			in_dropout = false
	else:
		# Check for new dropout
		if signal_strength < 0.5:
			var dropout_prob := dropout_chance * (1.0 - signal_strength) * delta
			if randf() < dropout_prob:
				in_dropout = true
				dropout_timer = randf_range(0.1, 0.5)


# =============================================================================
# SHOT INTENT
# =============================================================================

## Set current shot intent (from Camera Director)
func set_shot_intent(intent: GameEnums.ShotIntent) -> void:
	var old_intent := shot_intent
	shot_intent = intent

	# Adjust camera parameters based on intent
	match intent:
		GameEnums.ShotIntent.CONTEXT:
			# Wide shot, show environment
			target_fov = wide_fov
			turn_rate = 1.0  # Slower, more stable

		GameEnums.ShotIntent.TENSION:
			# Medium shot, stay close
			target_fov = default_fov
			turn_rate = 1.4

		GameEnums.ShotIntent.COMMITMENT:
			# Close, forward-tracking
			target_fov = tight_fov
			turn_rate = 1.8  # Tighter tracking

		GameEnums.ShotIntent.CONSEQUENCE:
			# Hold shot, let it play out
			target_fov = default_fov
			turn_rate = 1.0  # Slower response

		GameEnums.ShotIntent.RELEASE:
			# Pull back, breathe
			target_fov = wide_fov
			turn_rate = 0.8  # Very slow

	EventBus.shot_intent_changed.emit(old_intent, intent)


## Get framing offset for current intent
func get_intent_offset() -> Vector3:
	match shot_intent:
		GameEnums.ShotIntent.CONTEXT:
			return Vector3(0, 5, 15)  # High and far
		GameEnums.ShotIntent.TENSION:
			return Vector3(2, 2, 8)  # Medium distance, slight offset
		GameEnums.ShotIntent.COMMITMENT:
			return Vector3(1, 1, 4)  # Close, forward
		GameEnums.ShotIntent.CONSEQUENCE:
			return Vector3(0, 3, 10)  # Neutral, medium
		GameEnums.ShotIntent.RELEASE:
			return Vector3(0, 8, 20)  # High and very far
		_:
			return Vector3(0, 3, 10)


# =============================================================================
# CONTROL
# =============================================================================

## Set the target to track
func set_target(new_target: Node3D) -> void:
	target = new_target


## Look at a specific position, at one stroke and at rest: for a drone that was put
## somewhere, not for one in the middle of a shot
func look_at_position(pos: Vector3) -> void:
	if pos.distance_to(global_position) < 0.01:
		return
	_view.put(_angles_to(pos - global_position))
	global_transform.basis = Basis.from_euler(Vector3(_view.at.x, _view.at.y, _lean.at.x))


## Stay as it is: whatever was still turning comes to rest
func hold_view() -> void:
	target = null
	_framing_for = 0.0


## Set signal strength (affects visual quality)
func set_signal_strength(strength: float) -> void:
	signal_strength = clampf(strength, 0.0, 1.0)


## Set wind strength (0-1: how far the picture leans)
func set_wind_strength(strength: float) -> void:
	wind_strength = clampf(strength, 0.0, 1.0)


# =============================================================================
# CINEMATIC HELPERS
# =============================================================================

## Execute a slow reveal (gradual FOV change)
func slow_reveal(target_fov_value: float, duration: float) -> void:
	var tween := create_tween()
	tween.tween_property(self, "target_fov", target_fov_value, duration)


# =============================================================================
# IMPERFECTION (Human-like Camera Work)
# =============================================================================

## Miss a shot (intentionally lag behind subject)
func miss_shot(duration: float = 0.5) -> void:
	hesitate(duration * 2.0)


## Arrive late to a moment
func arrive_late(delay: float = 0.3) -> void:
	hesitate(delay * 2.0)


## Hesitate: for a moment the view follows the subject more slowly. It does not stop,
## and somebody about to leave the picture is still kept in it
func hesitate(duration: float = 0.2) -> void:
	_slow_for = maxf(_slow_for, duration)


# =============================================================================
# QUERIES
# =============================================================================

func is_subject_framed() -> bool:
	return subject_in_frame


## Stop tracking subject (for fatal events)
func lose_subject() -> void:
	hold_view()
	subject_in_frame = false


## Frame the subject a little off for a while. The view drifts there and back
func add_framing_offset(offset: Vector2) -> void:
	_framing = Vector3(deg_to_rad(offset.y * 5.0), deg_to_rad(offset.x * 5.0), 0.0)
	_framing_for = FRAMING_HOLD


## Frame using rule of thirds
func frame_thirds(direction: Vector3) -> void:
	# Adjust framing to put subject off-center
	var offset := direction.normalized() * 0.15
	add_framing_offset(Vector2(offset.x, offset.z))


func is_in_dropout() -> bool:
	return in_dropout


func get_current_intent() -> GameEnums.ShotIntent:
	return shot_intent


func get_summary() -> Dictionary:
	return {
		"fov": fov,
		"target_fov": target_fov,
		"intent": GameEnums.ShotIntent.keys()[shot_intent],
		"subject_in_frame": subject_in_frame,
		"signal_strength": signal_strength,
		"in_dropout": in_dropout,
		"lean": rad_to_deg(_lean.at.x)
	}
