class_name DroneController
extends Node
## Controls drone movement and positioning
## Provides foundation for Camera Director AI to command
##
## Design Philosophy:
## - Slow, heavy movement: a big stabilised camera drone, in still air and in a storm
## - A station moves smoothly even when its subject does not: the drone goes along
##   with the subject's evened-out way, and glides to a new station over seconds
## - Human-like imperfection in positioning
## - Responds to shot intent from director

# =============================================================================
# SIGNALS
# =============================================================================

signal target_reached(position: Vector3)
signal position_planned(from: Vector3, to: Vector3)

# =============================================================================
# CONFIGURATION
# =============================================================================

@export_group("Movement")
## Approach speed factor (0-1, lower = smoother)
@export var approach_smoothing: float = 0.7
## How fast the drone closes on where it is going, for each metre it is away (1/s)
@export var approach_rate: float = 0.45
## Minimum distance to consider target reached
@export var arrival_threshold: float = 1.0
## Orbit speed when circling subject
@export var orbit_speed: float = 0.3
## Vertical offset preference
@export var preferred_altitude_offset: float = 5.0

@export_group("Behavior")
## Enable human-like imperfection
@export var imperfection_enabled: bool = true
## How far the drone drifts about its station, as a share of its distance from the
## subject: too little to see as a movement, near or far
@export var position_drift: float = 0.002
## Reaction delay range (seconds)
@export var reaction_delay_range: Vector2 = Vector2(0.1, 0.4)

# =============================================================================
# STATE
# =============================================================================

## Reference to parent drone
var drone: DroneEntity

## Current target position
var target_position: Vector3 = Vector3.ZERO

## Is actively moving to target
var has_target: bool = false

## Current speed factor (0-1)
var speed_factor: float = 1.0

## Current orbit angle (for orbiting shots)
var orbit_angle: float = 0.0

## Is orbiting
var is_orbiting: bool = false

## Orbit radius
var orbit_radius: float = 10.0

## Orbit center (usually subject position)
var orbit_center: Vector3 = Vector3.ZERO

## Position drift offset (metres)
var drift_offset: Vector3 = Vector3.ZERO

## Drift time accumulator
var drift_time: float = 0.0

## Pending movement (for reaction delay)
var pending_move: Dictionary = {}

## Keeping station on the subject: the offset held from them, in the frame of
## the slope they are on (x across it to their right when facing downhill,
## y up, z back up the fall line). A shot is a station kept, not a spot flown
## to once: the climber keeps moving.
var is_following: bool = false
var follow_offset: Vector3 = Vector3.ZERO
var follow_speed: float = 1.0

## The subject without the bumps, steps and stumbles: where they are about and how
## fast they go
var _even_at: Vector3 = Vector3.ZERO
var _even_speed: Vector3 = Vector3.ZERO
## and the point the drone goes along with, which trails that a little, and how it moves
var _track: Vector3 = Vector3.ZERO
var _track_motion: Vector3 = Vector3.ZERO
var _subject_was: Vector3 = Vector3.ZERO
var _has_track: bool = false
## How much of that the drone still goes along with once it lets them go (in x): less and
## less. Where they stop dead it stops behind them, and does not run on over their heads
var _along := EasedMotion.new()

## Horizontal unit vector pointing back up the fall line from the subject
## (behind them on flat ground), and its bearing about the vertical. It swings
## round slowly and only when the slope really faces another way: crossing a
## ripple or a gully does not send the drone round the climber.
var _back: Vector3 = Vector3.ZERO
var _bearing := EasedMotion.new()
var _bearing_wanted: float = 0.0

## How closely the evened-out way follows the real one (1/s): along it, and to the
## sides and up and down when the subject is fast. Turns that swing to and fro, and
## jumps and dips, are theirs to make: the drone goes down the middle of them
const TRACK_RATE := 1.2
const TRACK_RATE_ASIDE := 0.8
const FAST := 12.0
## How closely the drone's point follows that (1/s): what is left of a jolt is spread out
const TRAIL_RATE := 4.0
## How soon the drone lets a subject go (1/s): at 25 m/s it runs on for about 30 m
const LET_GO_RATE := 1.6
## Further than this in one tick (m), the subject was put there and did not move
const JUMP := 3.0
## Below this slope there is no fall line worth following
const FLAT_SLOPE := 8.0
## Metres to each side the fall line is read over: the slope, not its ripples
const FALL_LINE_REACH := 12.0
## The fall line may be this far off (radians) before the drone swings round to it
const BEARING_SLACK := 0.35
## How the drone swings round (1/s), and how much of the way it looks ahead
## (radians): together about 7 degrees a second at most
const BEARING_RATE := 0.45
const BEARING_REACH := 0.55
## The faster the subject, the more room the drone leaves (seconds of their speed):
## they stay in the frame through a turn, and it does not run into their stop
const ROOM_AT_REST := 5.0
const ROOM_FOR_SPEED := 0.8
## Metres a station is kept above the ground under it
const STATION_CLEARANCE := 4.0
## A station with something between it and the subject (a tree, a roll in the
## slope) is raised by these amounts in turn until it can see them
const SIGHT_LIFTS: Array[float] = [0.0, 6.0, 12.0, 20.0]
## and drawn back to be at least this far to the side for each metre above them, so
## that it does not end up looking straight down on them
const LEAST_ASIDE := 0.6
## It is looked at now and where it will be in these many seconds
const SIGHT_AHEAD := 1.2
## Once raised it stays up until the lower station has been clear for this long
## (s): not up and down again for every tree that is passed
const LOWER_AFTER := 2.5
## Where on the subject the drone needs to see (metres above their feet)
const SIGHT_HEIGHT := 1.0
## In a fatal sequence the drone stays at least this far to the side for each
## metre it is above the climber (about 40 degrees off the vertical)
const OVERHEAD_RATIO := 0.85
## Seconds between looks at whether the drone can still see them: one time from the
## station being kept, the next from where it is on its way there
const SIGHT_CHECK_INTERVAL := 0.15

## How far the station being kept is raised to see the subject, when that is next
## looked at, and what the last two looks said
var _follow_lift: float = 0.0
var _sight_check_in: float = 0.0
var _looks_from_station: bool = true
var _lift_for_station: float = 0.0
var _lift_on_the_way: float = 0.0
## Seconds a lower station would have done, and the highest needed in that time
var _lower_for: float = 0.0
var _lower_to: float = 0.0


# =============================================================================
# UPDATE
# =============================================================================

func _physics_process(delta: float) -> void:
	if drone == null:
		return

	_process_pending_moves()
	_update_track(delta)
	if is_following or is_orbiting:
		_along.put(Vector3.RIGHT)
	else:
		_along.toward(Vector3.ZERO, LET_GO_RATE, delta)
	_update_drift(delta)

	if is_orbiting:
		_update_orbit(delta)
	elif is_following:
		_update_follow(delta)


func _update_drift(delta: float) -> void:
	if not imperfection_enabled:
		drift_offset = Vector3.ZERO
		return

	drift_time += delta

	# Slow, organic drift
	var far := position_drift * drone.subject_distance
	drift_offset = Vector3(
		sin(drift_time * 0.3) * far,
		sin(drift_time * 0.2) * far * 0.5,
		cos(drift_time * 0.25) * far
	)


## Go along with the subject. What comes out of this moves the drone, so it has
## none of the jolts of a body on a bumpy slope
func _update_track(delta: float) -> void:
	if not is_instance_valid(drone.subject):
		_has_track = false
		_even_speed = Vector3.ZERO
		_track_motion = Vector3.ZERO
		return
	var at := drone.subject.global_position
	if not _has_track:
		_has_track = true
		_even_at = at
		_even_speed = _subject_velocity()
		_track_motion = _even_speed
		_track = at - _even_speed / TRAIL_RATE
	elif at.distance_to(_subject_was) > JUMP:
		_even_at += at - _subject_was
		_track += at - _subject_was
	_subject_was = at

	var off := at - _even_at
	var way := Vector3(_even_speed.x, 0.0, _even_speed.z)
	var aside := Vector3.ZERO
	if way.length() > 0.1:
		aside = off - way.normalized() * way.normalized().dot(off)
	var rate := lerpf(TRACK_RATE, TRACK_RATE_ASIDE, smoothstep(0.0, 1.0, way.length() / FAST))
	off -= aside
	_even_speed += (off * TRACK_RATE * TRACK_RATE + aside * rate * rate) * delta
	_even_at += (_even_speed + off * 2.0 * TRACK_RATE + aside * 2.0 * rate) * delta
	if delta > 0.0:
		_track_motion = (_even_at - _track) * TRAIL_RATE
		_track += _track_motion * delta


func _subject_velocity() -> Vector3:
	var body := drone.subject as CharacterBody3D
	return body.velocity if body != null else Vector3.ZERO


## The subject was put where they are now, or is a new one: nothing of the way
## they went before counts any more
func start_afresh() -> void:
	_has_track = false
	_back = Vector3.ZERO
	_follow_lift = 0.0
	_lift_for_station = 0.0
	_lift_on_the_way = 0.0
	_looks_from_station = true
	_lower_for = 0.0
	_sight_check_in = 0.0
	_update_track(0.0)
	_update_back(0.0)


func _update_orbit(delta: float) -> void:
	if drone.subject == null:
		is_orbiting = false
		return

	orbit_angle += orbit_speed * delta
	orbit_center = drone.subject.global_position

	# Calculate orbit position
	var orbit_pos := orbit_center + Vector3(
		cos(orbit_angle) * orbit_radius,
		preferred_altitude_offset,
		sin(orbit_angle) * orbit_radius
	)

	target_position = orbit_pos
	speed_factor = 1.0
	has_target = true


func _process_pending_moves() -> void:
	if pending_move.is_empty():
		return

	var current_time := Time.get_ticks_msec() / 1000.0
	if current_time >= pending_move.get("execute_time", 0):
		target_position = pending_move.get("position", Vector3.ZERO)
		speed_factor = pending_move.get("speed_factor", 1.0)
		has_target = true
		pending_move.clear()


# =============================================================================
# MOVEMENT INPUT
# =============================================================================

## How fast the drone should go of its own accord (m/s), over and above going
## along with its subject (see get_carried_velocity)
func get_movement_input() -> Vector3:
	if not has_target:
		return Vector3.ZERO

	var way := target_position - drone.global_position
	var distance := way.length()

	# Arrived. A station being kept has no such moment: the drone comes to rest
	# on it and stays with it
	if not is_following and not is_orbiting and distance < arrival_threshold:
		has_target = false
		target_reached.emit(target_position)
		return Vector3.ZERO

	# The nearer the slower, all the way down to nothing. A subject who got away
	# is caught up with in good time, whatever the pace of the shot
	var pace := speed_factor * approach_smoothing * drone.max_speed
	if is_following or is_orbiting:
		pace = maxf(pace, distance * approach_rate * 0.6)
	return (way * approach_rate).limit_length(pace)


## The part of the drone's speed that is its subject's: it is taken along with
## them, however fast they go, and lets them go softly
func get_carried_velocity() -> Vector3:
	return _track_motion if is_following or is_orbiting else _track_motion * _along.at.x


## How fast the subject is going, without the bumps
func get_subject_velocity() -> Vector3:
	return _even_speed


# =============================================================================
# POSITION COMMANDS
# =============================================================================

## Move to a specific position (a single move: it takes over from any station
## being kept)
func set_target_position(position: Vector3, speed: float = 1.0) -> void:
	is_following = false
	position = _permitted(position)
	if imperfection_enabled:
		# Add reaction delay
		var delay := randf_range(reaction_delay_range.x, reaction_delay_range.y)
		pending_move = {
			"position": position,
			"speed_factor": speed,
			"execute_time": Time.get_ticks_msec() / 1000.0 + delay
		}
	else:
		target_position = position
		speed_factor = speed
		has_target = true

	position_planned.emit(drone.global_position if drone else Vector3.ZERO, position)


## A place the drone may be sent: clear of the ground, and during a fatal
## sequence never over the climber. ("The drone must never hover directly
## overhead": SPECTATOR rules for fatal events.)
func _permitted(position: Vector3) -> Vector3:
	if drone == null:
		return position
	if drone.terrain_service != null:
		position.y = maxf(position.y, drone.terrain_service.get_height_at(position) + STATION_CLEARANCE)
	if drone.let_subject_go and is_instance_valid(drone.subject):
		var from_subject: Vector3 = position - drone.subject.global_position
		var height := maxf(from_subject.y, 0.0)
		var aside := Vector2(from_subject.x, from_subject.z)
		var needed := height * OVERHEAD_RATIO
		if aside.length() < needed:
			var away := aside.normalized() if aside.length() > 0.5 else Vector2(_back.x, _back.z)
			if away.length() < 0.5:
				away = Vector2(0.0, 1.0)
			aside = away.normalized() * needed
			position.x = drone.subject.global_position.x + aside.x
			position.z = drone.subject.global_position.z + aside.y
	return position


## Move to offset from subject
func move_to_subject_offset(offset: Vector3, speed: float = 1.0) -> void:
	if drone == null or drone.subject == null:
		return

	var target := drone.subject.global_position + offset
	set_target_position(target, speed)


## Keep station on the subject at an offset in the slope's frame (x across,
## y up, z back up the fall line) until told otherwise
func follow_subject(offset: Vector3, speed: float = 1.0) -> void:
	if drone == null or not is_instance_valid(drone.subject):
		return
	follow_offset = offset
	follow_speed = speed
	is_following = true
	is_orbiting = false
	pending_move.clear()
	if not _has_track or _back == Vector3.ZERO:
		start_afresh()
	_lift_for_station = _lift_to_see_from(offset)
	_lift_on_the_way = 0.0
	_follow_lift = _lift_for_station
	_lower_for = 0.0
	_lower_to = 0.0
	_update_follow(0.0)


## Where an offset from the subject is in the world, kept clear of the ground
func station_for(offset: Vector3) -> Vector3:
	if drone == null or not is_instance_valid(drone.subject):
		return target_position
	if _back == Vector3.ZERO or not _has_track:
		start_afresh()
	return _raised(offset, _lift_to_see_from(offset))


## The offset itself, in the world, kept clear of the ground under it and under
## where the subject is taking it
func _station_at_offset(offset: Vector3) -> Vector3:
	var room := ROOM_AT_REST + ROOM_FOR_SPEED * _even_speed.length()
	if offset.length() < room and offset.length() > 0.1:
		offset *= room / offset.length()
	var across := Vector3.UP.cross(_back)
	var station: Vector3 = _track + across * offset.x + Vector3.UP * offset.y + _back * offset.z
	return _clear_of_ground(station)


func _clear_of_ground(station: Vector3) -> Vector3:
	var terrain := drone.terrain_service
	if terrain == null:
		return station
	var lowest := station.y
	for ahead: float in [0.0, 0.5, 1.0]:
		var gone: Vector3 = _even_speed * ahead
		if ahead > 0.0 and not terrain.has_terrain_at(station + gone):
			continue
		lowest = maxf(lowest, terrain.get_height_at(station + gone) + STATION_CLEARANCE - gone.y)
	station.y = lowest
	return station


## A station raised to see over what is in the way
func _raised(offset: Vector3, lift: float) -> Vector3:
	var station := _station_at_offset(offset) + Vector3.UP * lift
	var over := station - _track
	var short := over.y * LEAST_ASIDE - Vector2(over.x, over.z).length()
	return _clear_of_ground(station + _back * short) if short > 0.0 else station


## How far a station has to be raised to see the subject: a camera behind a
## tree films the tree
func _lift_to_see_from(offset: Vector3) -> float:
	var gone := _even_speed * SIGHT_AHEAD
	for lift in SIGHT_LIFTS:
		var station := _raised(offset, lift)
		if _can_see_subject_from(station) and (gone.length() < 1.0 or _can_see_subject_from(station + gone, gone)):
			return lift
	return SIGHT_LIFTS[-1]


## True when neither ground, rock nor a tree lies between a point and the subject
## (`gone`: when they have gone this much further)
func _can_see_subject_from(point: Vector3, gone: Vector3 = Vector3.ZERO) -> bool:
	var eye := drone.subject.global_position + gone
	# (straight on is not always over the ground: where the slope eases off they go
	# along it)
	if gone != Vector3.ZERO and drone.terrain_service != null:
		eye.y = maxf(eye.y, drone.terrain_service.get_height_at(eye))
	eye.y += SIGHT_HEIGHT
	if drone.is_inside_tree():
		var space := drone.get_world_3d().direct_space_state
		if space != null:
			var query := PhysicsRayQueryParameters3D.create(point, eye)
			var excluded: Array[RID] = [drone.get_rid()]
			if drone.subject is CollisionObject3D:
				excluded.append((drone.subject as CollisionObject3D).get_rid())
			query.exclude = excluded
			if not space.intersect_ray(query).is_empty():
				return false
	return _sight_clear_of_trees(point, eye)


## A tree's collider is its trunk; what hides the climber is its foliage. (Boulders
## and séracs stop the ray: they are as wide as their colliders)
func _sight_clear_of_trees(from: Vector3, to: Vector3) -> bool:
	var scatter: TerrainScatter = drone.terrain_service.scatter if drone.terrain_service != null else null
	if scatter == null:
		return true
	var steps := clampi(int(from.distance_to(to) / 3.0), 2, 12)
	for i in range(steps):
		var point := from.lerp(to, float(i) / float(steps))
		# The climber may be standing under a tree: that is not the drone's doing
		if point.distance_to(to) < 3.0:
			break
		if scatter.is_in_branches(point, 0.75):
			return false
	return true


func _update_follow(delta: float) -> void:
	if not is_instance_valid(drone.subject):
		is_following = false
		return
	_update_back(delta)
	# Looking for a clear view and for the fall line costs rays and lookups: not
	# every tick
	_sight_check_in -= delta
	if _sight_check_in <= 0.0:
		_sight_check_in = SIGHT_CHECK_INTERVAL
		if _looks_from_station:
			_bearing_wanted = _uphill_bearing()
			_lift_for_station = _lift_to_see_from(follow_offset)
		else:
			_lift_on_the_way = _lift_to_see_on_the_way()
		_looks_from_station = not _looks_from_station
		_settle_lift(maxf(_lift_for_station, _lift_on_the_way))
	target_position = _raised(follow_offset, _follow_lift) + drift_offset
	has_target = true
	speed_factor = follow_speed


## On the way to a station the drone passes trees and rocks as well: how much higher
## it has to be to see over those, here and where it will be in a moment
func _lift_to_see_on_the_way() -> float:
	var here := drone.global_position
	if here.distance_to(target_position) < 3.0:
		return 0.0
	for lift in SIGHT_LIFTS:
		var up := Vector3.UP * lift
		if _can_see_subject_from(here + up) \
				and _can_see_subject_from(here + up + drone.velocity * SIGHT_AHEAD, _even_speed * SIGHT_AHEAD):
			return lift
	return 0.0


## Up as soon as something is in the way, down again when nothing has been for a while
func _settle_lift(needed: float) -> void:
	if needed >= _follow_lift:
		_follow_lift = needed
		_lower_for = 0.0
		_lower_to = 0.0
		return
	_lower_to = maxf(_lower_to, needed)
	_lower_for += SIGHT_CHECK_INTERVAL
	if _lower_for >= LOWER_AFTER:
		_follow_lift = _lower_to
		_lower_for = 0.0
		_lower_to = 0.0


## Turn "back" toward the uphill side of the slope the subject is on
func _update_back(delta: float) -> void:
	if _back == Vector3.ZERO:
		_bearing_wanted = _uphill_bearing()
		_bearing.put(Vector3(_bearing_wanted, 0.0, 0.0))
	else:
		var turn := wrapf(_bearing_wanted - _bearing.at.x, -PI, PI)
		# Right behind there is no shorter way round: go on the way it is going
		if absf(turn) > 2.6 and _bearing.speed.x * turn < 0.0:
			turn -= signf(turn) * TAU
		turn = signf(turn) * minf(maxf(absf(turn) - BEARING_SLACK, 0.0), BEARING_REACH)
		_bearing.toward(Vector3(_bearing.at.x + turn, 0.0, 0.0), BEARING_RATE, delta)
	_back = Vector3.BACK.rotated(Vector3.UP, _bearing.at.x)


## Which way is up the slope the subject is on, as a bearing about the vertical.
## Where there is no slope to speak of, whichever way the drone is already, or
## behind where the subject faces
func _uphill_bearing() -> float:
	var up := Vector3.ZERO
	var terrain := drone.terrain_service
	if terrain != null:
		for side: Vector3 in [Vector3.RIGHT, Vector3.BACK]:
			var reach := side * FALL_LINE_REACH
			if terrain.has_terrain_at(_track + reach) and terrain.has_terrain_at(_track - reach):
				up += side * (terrain.get_height_at(_track + reach) - terrain.get_height_at(_track - reach))
	if up.length() < 2.0 * FALL_LINE_REACH * tan(deg_to_rad(FLAT_SLOPE)):
		if _back != Vector3.ZERO:
			return _bearing_wanted
		up = drone.subject.global_transform.basis.z
		up.y = 0.0
		if up.length_squared() < 0.0001:
			up = Vector3.BACK
	return atan2(up.x, up.z)


## Start orbiting the subject
func start_orbit(radius: float = 10.0, speed: float = 0.3) -> void:
	orbit_radius = radius
	orbit_speed = speed
	is_orbiting = true

	# Start from current angle
	if drone and drone.subject:
		var to_drone := drone.global_position - drone.subject.global_position
		orbit_angle = atan2(to_drone.z, to_drone.x)


## Stop orbiting
func stop_orbit() -> void:
	is_orbiting = false


## Track subject with offset
func track_subject(offset: Vector3) -> void:
	if drone == null or drone.subject == null:
		return

	# Continuously update target to follow subject
	target_position = drone.subject.global_position + offset
	has_target = true


# =============================================================================
# SHOT POSITIONING
# =============================================================================

## Position for a context shot (wide, establishing)
func position_for_context() -> void:
	follow_subject(Vector3(0, 15, 25), 0.5)


## Position for a tension shot (medium, close)
func position_for_tension() -> void:
	follow_subject(Vector3(3, 3, 8), 0.7)


## Position for a commitment shot (close, forward)
func position_for_commitment() -> void:
	follow_subject(Vector3(1, 2, 5), 0.8)


## Position for a consequence shot (neutral observation)
func position_for_consequence() -> void:
	follow_subject(Vector3(0, 5, 12), 0.4)


## Position for a release shot (pull back, breathe)
func position_for_release() -> void:
	follow_subject(Vector3(0, 12, 30), 0.3)


## Position based on shot intent
func position_for_intent(intent: GameEnums.ShotIntent) -> void:
	match intent:
		GameEnums.ShotIntent.CONTEXT:
			position_for_context()
		GameEnums.ShotIntent.TENSION:
			position_for_tension()
		GameEnums.ShotIntent.COMMITMENT:
			position_for_commitment()
		GameEnums.ShotIntent.CONSEQUENCE:
			position_for_consequence()
		GameEnums.ShotIntent.RELEASE:
			position_for_release()


# =============================================================================
# ADVANCED MOVEMENTS
# =============================================================================

## Dolly in (move closer while maintaining framing)
func dolly_in(distance: float, duration: float) -> void:
	if drone == null or drone.subject == null:
		return

	var direction := (drone.global_position - drone.subject.global_position).normalized()
	var target := drone.global_position - direction * distance

	set_target_position(target, distance / duration / drone.max_speed)


## Dolly out (move away while maintaining framing)
func dolly_out(distance: float, duration: float) -> void:
	if drone == null or drone.subject == null:
		return

	var direction := (drone.global_position - drone.subject.global_position).normalized()
	var target := drone.global_position + direction * distance

	set_target_position(target, distance / duration / drone.max_speed)


## Crane up (vertical rise)
func crane_up(height: float, duration: float) -> void:
	var target := drone.global_position + Vector3(0, height, 0)
	set_target_position(target, height / duration / drone.climb_rate)


## Crane down
func crane_down(height: float, duration: float) -> void:
	var target := drone.global_position - Vector3(0, height, 0)
	set_target_position(target, height / duration / drone.climb_rate)


## Arc move (curved path around subject)
func arc_move(start_angle: float, end_angle: float, duration: float) -> void:
	orbit_angle = start_angle
	orbit_speed = (end_angle - start_angle) / duration
	is_orbiting = true

	# Stop after duration
	get_tree().create_timer(duration).timeout.connect(func(): is_orbiting = false)


# =============================================================================
# FATAL EVENT SUPPORT
# =============================================================================

## Hold current position (stop all movement)
func hold_position() -> void:
	has_target = false
	is_orbiting = false
	is_following = false
	pending_move.clear()
	if drone:
		target_position = drone.global_position


## Pull back from current position
func pull_back(distance: float, duration: float) -> void:
	if drone == null:
		return

	# Calculate pullback direction (away from subject or backward)
	var pullback_dir := -drone.global_transform.basis.z
	if drone.subject:
		pullback_dir = (drone.global_position - drone.subject.global_position).normalized()

	var target := drone.global_position + pullback_dir * distance
	set_target_position(target, distance / duration)


# =============================================================================
# QUERIES
# =============================================================================

func is_moving() -> bool:
	return has_target


func is_at_target() -> bool:
	if not has_target or drone == null:
		return true

	return drone.global_position.distance_to(target_position) < arrival_threshold


func get_target_position() -> Vector3:
	return target_position


func get_summary() -> Dictionary:
	return {
		"has_target": has_target,
		"target_position": target_position,
		"is_orbiting": is_orbiting,
		"is_following": is_following,
		"follow_offset": follow_offset,
		"orbit_angle": orbit_angle,
		"speed_factor": speed_factor
	}
