class_name ClimberSliding
extends ClimberActivity
## Sliding, on purpose and not, stopping with the axe, and falling.
##
## All of it but the fall happens on the snow, whatever way up the climber is, so
## it is worked out in the slope's own frame: y out of the snow, -z straight down
## the line of travel, the origin on the snow under the climber. Two things say
## how the body lies in it, `_lie` (the turn of the hips) and `_at` (their place),
## and both carry over from one activity to the next. That is why a tumble ends
## on the back or the belly as it comes, and why rolling onto the axe starts from
## there.
##
## The pose itself is written as if the climber stood upright, hips at HIPS, and
## `figure` lays them on the slope.


# =============================================================================
# THE BODY AGAINST THE SNOW (metres)
# =============================================================================

## Where the hips are in every pose here: everything turns about them
const HIPS := Vector3(0.0, 0.95, 0.0)
const HIP_JOINT := Vector3(0.095, -0.035, 0.0)
## The joint between the ribs, standing at rest
const RIBS := Vector3(0.0, 1.31, 0.01)

## Places on the outside of the trunk that can touch the snow: round the hips,
## round the ribs (from the joint between them), and the pack (from its own)
const HIPS_TOUCH: Array[Vector3] = [
	Vector3(0.11, -0.08, 0.135), Vector3(-0.11, -0.08, 0.135),
	Vector3(0.175, -0.02, 0.0), Vector3(-0.175, -0.02, 0.0),
	Vector3(0.10, 0.02, -0.115), Vector3(-0.10, 0.02, -0.115),
]
const RIBS_TOUCH: Array[Vector3] = [
	Vector3(0.23, 0.08, 0.0), Vector3(-0.23, 0.08, 0.0),
	Vector3(0.09, 0.0, -0.13), Vector3(-0.09, 0.0, -0.13),
]
const PACK_TOUCH: Array[Vector3] = [
	Vector3(0.12, -0.33, 0.25), Vector3(-0.12, -0.33, 0.25),
	Vector3(0.12, 0.20, 0.26), Vector3(-0.12, 0.20, 0.26),
]
const HEAD_RADIUS := 0.135

## How deep each settles into the snow. A pack is pressed in under the back.
const BODY_SINKS := 0.02
const PACK_SINKS := 0.12

## Axe: from its head to the hand that holds the shaft low down
const LOW_ON_SHAFT := 0.40

## The turns of a climber lying flat, head uphill: on the back, on the belly
const ON_BACK := Quaternion(0.70710678, 0.0, 0.0, 0.70710678)
const ON_BELLY := Quaternion(0.0, 0.70710678, 0.70710678, 0.0)


# =============================================================================
# STATE
# =============================================================================

## How the body lies on the slope, in the slope's frame
var _slope := Transform3D.IDENTITY
var _lie := Quaternion.IDENTITY
var _at := Vector3(0.0, 0.95, 0.0)
## Speed at which the hips are dropping onto the snow (m/s)
var _drop := 0.0

## From the pose's space into the slope's frame, and back
var _to_snow := Transform3D.IDENTITY
var _from_snow := Transform3D.IDENTITY

## Glissade: 0 crouched on the feet, 1 on the seat; braking, tucked, turning
## (+ right), all evened out
var _seat := 1.0
var _brake := 0.0
var _tuck := 0.0
var _turn := 0.0

## Counts on with the bumps under a sliding climber (radians)
var _bumps := 0.0

## Tumbling: how wild it is (0-1), the turning (radians per second, in the
## slope's frame), a count for the limbs, and which side they end on
var _wild := 0.0
var _spin := Vector3.ZERO
var _whirl := 0.0
var _on_belly := false
## Grows from 0 as a tumble dies down
var _calming := 1.0

## Rolling over: how the climber lay when it began, and where the feet and knees
## were a frame ago (in the slope's frame)
var _rolls_from := ON_BACK
var _feet_known := false
var _feet_were: Array[Transform3D] = [Transform3D.IDENTITY, Transform3D.IDENTITY]
var _knees_were: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]

## Seconds since the axe has stopped them
var _still := 0.0

## Falling: the turn and height they left the ground with, and how near they are
## to landing (0-1)
var _left_turn := Quaternion.IDENTITY
var _left_at := 1.0
var _landing := 0.0

## Where _give_way puts a limb: its end, the turn of its lower half, and where the
## joint in its middle points
var _limb_end := Vector3.ZERO
var _limb_turn := Quaternion.IDENTITY
var _limb_joint := Vector3.FORWARD

## For blending within an activity
var _one := ClimberPose.new()
var _two := ClimberPose.new()


# =============================================================================
# CONTRACT
# =============================================================================

func enter(sense: ClimberSense, shown: ClimberPose) -> void:
	_slope = snow_under(sense)
	_still = 0.0
	_drop = 0.0
	_feet_known = false
	if sense.jumped:
		_start_afresh(sense)
		return
	# Take the body over as it is
	var frame := _slope.affine_inverse() * shown.figure
	_lie = (frame.basis.get_rotation_quaternion() * shown.hips).normalized()
	_at = frame * shown.hips_at
	_left_turn = (shown.figure.basis.get_rotation_quaternion() * shown.hips).normalized()
	_left_at = (shown.figure * shown.hips_at).y + 0.05
	_landing = _near_ground(sense)
	if sense.activity == ClimberSense.Activity.FALL:
		_whirl = 0.0
	_rolls_from = _lie
	match sense.activity:
		ClimberSense.Activity.GLISSADE:
			_seat = 0.0 if _at.y > 0.5 else 1.0
			_brake = sense.amount
		ClimberSense.Activity.TUMBLE:
			_calming = 0.0
			_spin = Vector3.ZERO
			_wild = 0.0
			_on_belly = (_lie * Vector3.FORWARD).y < -0.1


## Nothing carries over: how it looks in the middle of the activity
func _start_afresh(sense: ClimberSense) -> void:
	_lie = ON_BACK * ClimberPose.turned(-0.40)
	_at = Vector3(0.0, 0.2, 0.0)
	_seat = 0.0 if _stays_on_feet(sense, 0.0) else 1.0
	_brake = sense.amount
	_tuck = 1.0 if sense.is_set(ClimberSense.TUCKED) else 0.0
	_turn = 0.0
	_wild = _wildness(sense)
	_spin = _tumbling_spin(sense) * _wild
	_calming = 1.0
	_on_belly = false
	_rolls_from = ON_BACK * ClimberPose.turned(-0.40)
	_left_turn = Quaternion.IDENTITY
	_left_at = 1.0
	_landing = _near_ground(sense)


func ease_in(sense: ClimberSense, before: ClimberSense.Activity) -> float:
	var was_sliding := before in [ClimberSense.Activity.GLISSADE, ClimberSense.Activity.TUMBLE,
			ClimberSense.Activity.ROLL_OVER, ClimberSense.Activity.ARREST]
	match sense.activity:
		ClimberSense.Activity.TUMBLE, ClimberSense.Activity.ROLL_OVER:
			return 0.18
		ClimberSense.Activity.ARREST:
			return 0.15 if before == ClimberSense.Activity.ROLL_OVER else 0.45
		ClimberSense.Activity.FALL:
			return 0.16
	return 0.25 if was_sliding else 0.32


func pose(sense: ClimberSense, out: ClimberPose) -> void:
	_slope = snow_under(sense)
	var rate := minf(6.0 + 1.6 * sense.speed, 24.0)
	_bumps = fposmod(_bumps + sense.delta * rate, TAU * 100.0)
	match sense.activity:
		ClimberSense.Activity.GLISSADE:
			_pose_glissade(sense, out)
		ClimberSense.Activity.TUMBLE:
			_pose_tumble(sense, out)
		ClimberSense.Activity.ROLL_OVER:
			_pose_roll_over(sense, out)
		ClimberSense.Activity.ARREST:
			_pose_arrest(sense, out)
		_:
			_pose_fall(sense, out)


# =============================================================================
# GLISSADE
# =============================================================================

## On the seat, knees bent, the boots skimming the snow in front. The axe lies
## across the body, right hand on its head, left hand on the shaft, and its spike
## trails beside the right hip: a light touch steers, leaning on it brakes.
func _pose_glissade(sense: ClimberSense, out: ClimberPose) -> void:
	var delta := sense.delta
	_brake = glide(_brake, clampf(sense.amount, 0.0, 1.0), 9.0, delta)
	_tuck = glide(_tuck, 1.0 if sense.is_set(ClimberSense.TUCKED) else 0.0, 4.5, delta)
	var steer := 0.7 * sense.lean - 0.35 * sense.turning * minf(sense.speed, 10.0)
	_turn = glide(_turn, clampf(steer, -1.0, 1.0), 4.5, delta)
	_seat = move_toward(_seat, 0.0 if _stays_on_feet(sense, _seat) else 1.0, delta * 2.1)

	var seated := ramp(0.0, 1.0, _seat)
	var rough := ramp(1.5, 13.0, sense.speed)
	var jolt := _bump(0.0)
	var jolt_late := _bump(-0.9)
	var tuck := _tuck * seated
	var brake := _brake * (1.0 - 0.7 * tuck)

	# The back, from the hips up: rounded, chin down to see past the knees. The
	# pack keeps anyone from lying flat. Braking straightens it over the axe.
	var hips_back := lerpf(0.02, lerpf(lerpf(0.82, 0.60, brake), 1.00, tuck), seated)
	var spine_back := lerpf(-0.26, lerpf(lerpf(-0.24, -0.14, brake), -0.05, tuck), seated)
	var chest_back := lerpf(-0.06, lerpf(-0.09, -0.02, brake), seated)
	spine_back += 0.030 * rough * jolt - 0.10 * sense.fatigue
	var tip := -0.24 * _turn - 0.20 * brake + 0.12 * sense.unsteady * wander(sense.clock * 1.6, 27.0)
	out.spine = ClimberPose.turned(spine_back, -0.10 * seated, tip * 0.7 + 0.03 * rough * _bump(2.0))
	out.chest = ClimberPose.turned(chest_back + 0.02 * _breath(sense), -0.10 * seated - 0.18 * brake, tip * 0.5)
	var bowed := hips_back + spine_back + chest_back
	var look := -bowed * 0.5 - 0.02 + 0.04 * rough * jolt_late
	out.neck = ClimberPose.turned(look, 0.10 * seated - 0.10 * _turn, -tip * 0.5)
	out.head = ClimberPose.turned(look, 0.10 * seated + 0.18 * brake - 0.16 * _turn, -tip * 0.6)
	out.pack = ClimberPose.turned(-0.03 * rough * jolt_late, 0.0, 0.03 * rough * _bump(1.2))
	out.shrug = 0.18 + 0.30 * brake + 0.12 * tuck

	# The hips: sitting in the snow, jolted off it by a bump at speed
	_lie = ClimberPose.turned(hips_back + 0.02 * rough * jolt, -0.10 * _turn, tip * 0.6)
	var rest := (0.45 + 0.03 * rough * jolt) * (1.0 - seated) - lowest(out, _lie) * seated
	var hop := maxf(jolt - 0.25, 0.0) * 0.06 * rough * seated
	_at = Vector3(0.03 * _turn, rest + hop, lerpf(0.10, 0.12, seated))
	_lay_down(out)

	_glissade_legs(sense, out, seated, brake, tuck, rough)
	if sense.has_axe:
		_rudder(sense, out, seated, brake, tuck, rough)
	else:
		_trailing_hands(sense, out, brake, tuck, rough)


## Slow and not steep: a crouch on the feet will do. `now` keeps it from
## changing its mind at the border.
func _stays_on_feet(sense: ClimberSense, now: float) -> bool:
	var least := 0.03 if now < 0.5 else 0.0
	return sense.slope < 0.42 + least and sense.speed < 2.6 + least * 20.0 and sense.amount < 0.3 \
			and not sense.is_set(ClimberSense.TUCKED)


func _glissade_legs(sense: ClimberSense, out: ClimberPose, seated: float, brake: float, tuck: float, rough: float) -> void:
	# Points on the boots would catch: they are held clear of the snow
	var clear := 0.075 if sense.footwear == GameEnums.Footwear.CRAMPONS else 0.0
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var jolt := _bump(1.7 + 2.6 * side)
		var apart := lerpf(lerpf(0.13, 0.20, brake), 0.062, tuck)
		var ahead := lerpf(lerpf(-0.61, -0.70, brake), -0.74, tuck)
		var high := lerpf(lerpf(0.035 + clear, -0.035, brake), 0.10, tuck)
		high += rough * lerpf(maxf(jolt, -0.2) * 0.035, jolt * 0.018, maxf(brake, tuck))
		# One leg a little longer than the other, and never quite still
		ahead += 0.05 * s + 0.02 * wander(sense.clock * 1.3, 3.0 + side)
		var toes_up := lerpf(lerpf(0.42, 0.95, brake), 0.12, tuck) + 0.10 * rough * jolt
		var at := Vector3(apart * s + 0.11 * _turn, high, ahead)
		var stood := Vector3(0.15 * s, 0.0, -0.10 - 0.09 * s + 0.03 * wander(sense.clock * 2.0, 15.0 + side))
		at = stood.lerp(at, seated)
		var turn := ClimberPose.turned(0.0, -0.10 * s - 0.22 * _turn) * ClimberPose.turned(toes_up * seated)
		_foot_on_snow(out, side, at, turn, Vector3(0.28 * s, 1.0, -0.6))


## Both hands on the axe. All of it in the slope's frame: the spike is in the snow.
func _rudder(sense: ClimberSense, out: ClimberPose, seated: float, brake: float, tuck: float, rough: float) -> void:
	var press := 0.012 * rough * _bump(0.6) + 0.008 * wander(sense.clock * 2.0, 5.0)
	var spike := Vector3(0.35, -0.03 - 0.075 * brake, 0.31).lerp(Vector3(0.33, 0.10, 0.44), tuck)
	var top := Vector3(0.21 + 0.05 * brake, 0.52 - 0.05 * brake, 0.09 + 0.04 * brake).lerp(Vector3(0.12, 0.55, 0.28), tuck)
	spike = Vector3(0.42, -0.02, 0.34).lerp(spike, seated)
	top = Vector3(0.27, 0.54, 0.02).lerp(top, seated)
	spike += Vector3(-0.05 * _turn, press, 0.0)
	top += Vector3(0.05 * _turn, press * 1.5, 0.0)
	var shaft := (spike - top).normalized()
	_hold_axe(out, _from_snow * (spike - shaft * 0.60), _from_snow.basis * shaft,
			_from_snow.basis * Vector3(-0.25, 0.1, -1.0), _from_snow.basis * Vector3(-0.8, -0.1, -0.5),
			0.24, _from_snow.basis * Vector3(0.75, -0.1, -0.55), 1.0)
	out.hands[ClimberPose.RIGHT].elbow = _from_snow.basis * Vector3(0.7, -0.55, 0.65)
	out.hands[ClimberPose.LEFT].elbow = _from_snow.basis * Vector3(-0.75, -0.6, 0.2)


## Without an axe there are only the hands to steer with
func _trailing_hands(sense: ClimberSense, out: ClimberPose, brake: float, tuck: float, rough: float) -> void:
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var jolt := _bump(0.8 + 1.9 * side)
		var trail := 0.05 * wander(sense.clock * 2.2, 8.0 + side)
		var at := Vector3(s * (0.40 - 0.04 * brake), 0.03 - 0.03 * brake + maxf(jolt, 0.0) * 0.03 * rough, 0.36 + trail)
		at = at.lerp(Vector3(s * 0.24, 0.26, 0.10), tuck)
		_palm_on_snow(out, side, at, Vector3(-0.25 * s * tuck, -1.0, 0.0), Vector3(0.5 * s, 0.0, 0.85).lerp(Vector3(0.0, 0.0, -1.0), tuck), 0.25 + 0.2 * brake)
		out.hands[side].elbow = _from_snow.basis * Vector3(0.6 * s, 0.35, 0.7)


# =============================================================================
# OUT OF CONTROL
# =============================================================================

## Thrown over and over while it lasts, then sliding on the back or the belly,
## whichever way round they came to lie, with hands and heels looking for hold
func _pose_tumble(sense: ClimberSense, out: ClimberPose) -> void:
	_turn_over(sense)
	var belly := 1.0 - ramp(-0.35, 0.35, (_lie * Vector3.FORWARD).y)
	_lying_back(sense, out, belly)
	_lying_legs(sense, out, belly)
	if _wild > 0.0:
		_one.copy_from(out)
		_two.stand()
		_flung_about(sense, _two)
		out.blend(_one, _two, _wild)
	_let_drop(sense, out)
	_lay_down(out)
	if _wild < 1.0:
		_two.copy_from(out)
		_clawing_hands(sense, _two, belly)
		for side in 2:
			out.blend_hand(side, _two.hands[side], out.hands[side], _wild)
			if out.hands[side].holds == &"" and _two.hands[side].holds != &"":
				out.hands[side].holds = _two.hands[side].holds
	_keep_limbs_out(out)


## How much of a tumble it is: slowly, a slip is only a fall on the seat
func _wildness(sense: ClimberSense) -> float:
	return clampf(sense.amount, 0.0, 1.0) * ramp(2.6, 6.0, sense.speed)


## The snow holds the side that touches it and the rest goes on over it, so a
## body always rolls the same way, whatever way it lies: long side down the
## slope, head over heels; across it, like a log. A little turning about the
## other axes makes one become the other.
func _tumbling_spin(sense: ClimberSense) -> Vector3:
	var rate := clampf(1.05 * sense.speed, 2.0, 9.0)
	# Quick over the head and the feet, slow where the length of the back lands
	rate *= 0.72 + 0.55 * absf((_lie * Vector3.UP).y)
	return Vector3(-rate, 0.55 * rate * wander(_whirl * 0.55, 1.0), 0.50 * rate * wander(_whirl * 0.62, 4.0))


func _turn_over(sense: ClimberSense) -> void:
	var delta := sense.delta
	var wants := _wildness(sense)
	if wants > 0.5:
		_calming = 0.0
		_on_belly = (_lie * Vector3.FORWARD).y + (_spin.cross(_lie * Vector3.FORWARD)).y * 0.12 < 0.0
	else:
		_calming = minf(_calming + delta * 2.2, 1.0)
		# Slowing down, anyone gets round onto their back and seat
		if sense.speed < 2.5 and _calming >= 1.0:
			_on_belly = false
	_wild = glide(_wild, wants, 9.0 if wants > _wild else 4.0, delta)
	if absf(_wild - wants) < 0.02:
		_wild = wants
	_whirl += delta * (2.6 + 0.22 * minf(sense.speed, 14.0) * (1.0 - _wild) + _spin.length())
	_spin = _spin.lerp(_tumbling_spin(sense) * wants, 1.0 - exp(-delta * (8.0 if wants > 0.5 else 5.0)))
	var turning := _spin
	if wants <= 0.5:
		turning.y += _heading_drift(sense) * _calming
	var angle := turning.length() * delta
	if angle > 0.00001:
		_lie = (Quaternion(turning.normalized(), angle) * _lie).normalized()
	if wants <= 0.5 and delta > 0.0:
		var rest := _lying(_on_belly)
		var off := _lie.angle_to(rest)
		if off > 0.0005:
			var turn := minf(off * (1.0 - exp(-delta * 7.0)), 5.0 * delta) * (0.25 + 0.75 * _calming)
			_lie = _lie.slerp(rest, clampf(turn / off, 0.0, 1.0)).normalized()
	# The middle of the body stays with the climber's own place
	var wanted := Vector3(0.0, _at.y, 0.0)
	_at = _at.lerp(wanted, 1.0 - exp(-delta * 6.0))


## Turning about on the back like a leaf: feet first is where it tends to, the
## more so the slower it gets (radians per second)
func _heading_drift(sense: ClimberSense) -> float:
	var up := _lie * Vector3.UP
	var off := atan2(up.x, up.z)
	var wants := 0.35 * wander(sense.clock * 0.9, 6.0) * ramp(1.0, 5.0, sense.speed)
	return -(off - wants) * lerpf(1.6, 0.35, ramp(2.0, 6.0, sense.speed))


## Lying at rest, pointing the way the body does now. On the back the pack
## holds the shoulders up.
func _lying(on_belly: bool) -> Quaternion:
	var up := _lie * Vector3.UP
	var along := Vector3(up.x, 0.0, up.z)
	along = along.normalized() if along.length_squared() > 0.0025 else Vector3.BACK
	var heading := Quaternion(Vector3.UP, atan2(along.x, along.z))
	if on_belly:
		return heading * ON_BELLY * ClimberPose.turned(-0.02)
	var writhe := sin(_whirl * 0.55 + 0.4) + 0.5 * sin(_whirl * 0.93)
	return heading * ClimberPose.turned(1.17) * Quaternion(Vector3.UP, 0.17 * writhe)


## The back while lying: bent up over the pack, or arched off the snow, twisting
func _lying_back(sense: ClimberSense, out: ClimberPose, belly: float) -> void:
	var rough := ramp(1.0, 12.0, sense.speed)
	var writhe := sin(_whirl * 1.1) * (0.5 + 0.5 * rough)
	var jolt := _bump(0.0)
	out.spine = ClimberPose.turned(lerpf(-0.20, 0.10, belly) + 0.03 * rough * jolt, 0.16 * writhe, 0.12 * sin(_whirl * 0.8 + 1.0))
	out.chest = ClimberPose.turned(lerpf(-0.12, 0.12, belly) + 0.02 * _breath(sense), 0.12 * writhe, 0.0)
	# Looking where they are going, over the chest or past the shoulder
	var feet_first := clampf((_lie * Vector3.UP).z, -1.0, 1.0)
	var chin := lerpf(-0.30 if feet_first > 0.0 else 0.12, 0.28, belly)
	out.neck = ClimberPose.turned(chin + 0.03 * rough * _bump(-0.8), 0.18 * sin(_whirl * 0.45) * (1.0 + belly))
	out.head = ClimberPose.turned(chin, 0.25 * sin(_whirl * 0.45) * (1.0 + belly), 0.06 * _bump(1.0) * rough)
	out.shrug = 0.5


## Legs while lying: one heel (or the toes) after the other is driven at the snow
## and thrown off it again
func _lying_legs(sense: ClimberSense, out: ClimberPose, belly: float) -> void:
	var rough := ramp(1.0, 12.0, sense.speed)
	for side in 2:
		var beat := _whirl * 1.25 + PI * side + 0.7 * sin(_whirl * 0.31)
		var kick := 0.5 + 0.5 * sin(beat)
		var jolt := _bump(2.0 + 1.3 * side) * rough
		var forward := lerpf(lerpf(0.26, 0.90, kick), 0.02 - 0.10 * kick, belly) + 0.04 * jolt
		var bend := lerpf(lerpf(0.20, 1.15, kick), lerpf(0.25, 1.05, kick), belly)
		var apart := 0.22 + 0.10 * sin(beat * 0.5 + 1.0) + 0.10 * belly
		var point := lerpf(0.25, -0.35 - 0.5 * kick, belly)
		swing_leg(out, side, forward, apart, bend, point)


## Hands while lying: put to the snow in front, dragged back past the shoulder
## by it, torn loose and thrown forward again
func _clawing_hands(sense: ClimberSense, out: ClimberPose, belly: float) -> void:
	var rough := ramp(1.0, 12.0, sense.speed)
	var ribs := Transform3D(Basis.IDENTITY, HIPS) * ribs_of(out, Quaternion.IDENTITY)
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var beat := fposmod(_whirl * 0.21 + 0.55 * side + 0.06 * sin(_whirl * 0.37), 1.0)
		var held := beat < 0.62
		var through := beat / 0.62 if held else 1.0 - (beat - 0.62) / 0.38
		through = through if held else through * through * (3.0 - 2.0 * through)
		var shoulder := _to_snow * (ribs * Vector3(0.20 * s, 0.10, 0.0))
		var outward := _to_snow.basis * (ribs.basis * Vector3(s, 0.0, 0.0))
		outward = Vector3(outward.x, 0.0, outward.z)
		outward = outward.normalized() if outward.length_squared() > 0.01 else Vector3(s, 0.0, 0.0)
		var at := shoulder + outward * (0.30 + 0.05 * belly) + Vector3(0.0, 0.0, lerpf(-0.30, 0.26, through))
		var lifted := 0.0 if held else sin(PI * (beat - 0.62) / 0.38) * 0.16
		at.y = 0.02 + lifted + maxf(_bump(3.0 + side), 0.0) * 0.03 * rough
		if side == ClimberPose.RIGHT and sense.has_axe:
			# The pick is stabbed at the snow and ploughs out of it
			at.y += 0.07
			# Head first the shaft trails out to the side, clear of the legs
			var head_first := clampf(-(_lie * Vector3.UP).z, 0.0, 1.0)
			var shaft := (Vector3(0.15 * outward.x, 0.30, 1.0) + outward * 1.3 * head_first).normalized()
			var hand := out.hands[side]
			_grasp_head(hand, _from_snow * at, _from_snow.basis * shaft,
					_from_snow.basis * (Vector3(0.0, -1.0, 0.0) - outward * 0.15), _from_snow.basis * Vector3(-0.5 * outward.x, 0.25, -1.0), 1.0)
			hand.holds = &"axe"
			hand.elbow = _from_snow.basis * (outward * 0.7 + Vector3(0.0, 0.8, 0.25))
		else:
			_palm_on_snow(out, side, at, Vector3(0.0, -1.0, 0.15), outward * 0.45 + Vector3(0.0, -0.15, -0.9), lerpf(0.55, 0.30, through) * (1.0 - 0.5 * sense.numb_hands))
			out.hands[side].elbow = _from_snow.basis * (outward * 0.6 + Vector3(0.0, 0.8, 0.3))


## Thrown over and over: curled up one moment and flung open the next, an arm
## over the head when there is time for it
func _flung_about(sense: ClimberSense, out: ClimberPose) -> void:
	var curl := 0.5 + 0.5 * sin(_whirl * 0.62 + 0.8)
	var twist := wander(_whirl * 0.5, 2.0)
	out.spine = ClimberPose.turned(lerpf(-0.06, -0.62, curl), 0.30 * twist, 0.28 * wander(_whirl * 0.44, 7.0))
	out.chest = ClimberPose.turned(lerpf(0.05, -0.22, curl), 0.20 * twist, 0.0)
	out.neck = ClimberPose.turned(lerpf(0.05, -0.38, curl), 0.20 * twist, 0.14 * wander(_whirl * 0.6, 3.0))
	out.head = ClimberPose.turned(lerpf(0.05, -0.28, curl), 0.22 * twist, 0.10 * wander(_whirl * 0.6, 3.4))
	out.shrug = 0.6
	for side in 2:
		var open := 0.5 + 0.5 * sin(_whirl * (0.62 + 0.13 * side) + 3.6 + 1.1 * side)
		var kick := wander(_whirl * 0.75, 11.0 + 5.0 * side)
		swing_leg(out, side, lerpf(1.35, 0.20, open) + 0.30 * kick, 0.22 + 0.34 * open + 0.12 * kick,
				lerpf(1.75, 0.55, open) + 0.35 * maxf(-kick, 0.0), -0.35)
		_flung_arm(sense, out, side)
	if sense.has_axe:
		out.hold(ClimberPose.RIGHT, &"axe", ClimberProps.AXE_BY_HEAD)


func _flung_arm(sense: ClimberSense, out: ClimberPose, side: int) -> void:
	var s := ClimberPose.SIDE[side]
	var swing := sin(_whirl * (0.80 + 0.11 * side) + 2.2 * side)
	var high := 0.5 + 0.5 * swing
	throw_arm(out, side, lerpf(0.30, 2.60, high), 0.55 + 0.40 * wander(_whirl * 0.7, 20.0 + side),
			lerpf(0.45, 1.05, 0.5 - 0.5 * swing), 0.45)
	# Whoever holds an axe keeps it away from themselves
	var guards := ramp(-0.15, 0.55, sin(_whirl * 0.62 + 0.8 + 0.5 * side))
	if side == ClimberPose.RIGHT and sense.has_axe:
		guards *= 0.25
	if guards <= 0.0:
		return
	var hand := out.hands[side]
	hand.at = hand.at.lerp(Vector3(0.10 * s, 1.72, -0.10), guards)
	hand.turn = hand.turn.slerp(ClimberPose.hand_turn(side, Vector3(-0.2 * s, -0.4, 0.8), Vector3(-0.8 * s, 0.5, 0.2)), guards)
	hand.elbow = hand.elbow.lerp(Vector3(0.75 * s, -0.25, -0.75), guards)


# =============================================================================
# STOPPING
# =============================================================================

## Round onto the belly over the axe: the hands bring it to the chest first,
## then the shoulders go, to the side the head of the axe is on, and the hips
## and legs follow them round
func _pose_roll_over(sense: ClimberSense, out: ClimberPose) -> void:
	var delta := sense.delta
	var amount := clampf(sense.amount, 0.0, 1.0)
	var rolled := ramp(0.10, 0.92, amount)
	_whirl += delta * 4.0
	_still = 0.0
	_lie = _rolling(rolled)
	_at = _at.lerp(Vector3(0.0, _at.y, 0.0), 1.0 - exp(-delta * 8.0))

	_one.stand()
	_lying_back(sense, _one, 0.0)
	_lying_legs(sense, _one, 0.0)
	_two.stand()
	_braced_back(sense, _two, 0.0)
	_braced_legs(sense, _two)
	_axe_to_chest(sense, _two)
	out.blend(_one, _two, ramp(0.20, 0.95, amount))
	# The leg they roll over is stretched out: a bent knee would be in the way
	var under_them := ramp(0.30, 0.58, amount) * (1.0 - ramp(0.80, 1.0, amount))
	swing_leg(_two, ClimberPose.RIGHT, 0.10, 0.08, 0.22, -0.55)
	var foot := out.feet[ClimberPose.RIGHT]
	var stretched := _two.feet[ClimberPose.RIGHT]
	foot.at = foot.at.lerp(stretched.at, under_them)
	foot.turn = foot.turn.slerp(stretched.turn, under_them)
	foot.knee = foot.knee.lerp(stretched.knee, under_them)
	# The shoulders lead
	var ahead := sin(PI * rolled)
	out.spine = out.spine * ClimberPose.turned(-0.10 * ahead, -0.30 * ahead)
	out.chest = out.chest * ClimberPose.turned(0.0, -0.22 * ahead)
	out.neck = out.neck * ClimberPose.turned(0.0, -0.25 * ahead)
	# The arm underneath keeps the ribs off the snow
	_let_drop(sense, out, 0.05 * rolled + 0.07 * ahead)
	_lay_down(out)
	var gather := ramp(0.0, 0.40, amount)
	if gather < 1.0:
		_one.copy_from(out)
		_clawing_hands(sense, _one, 0.0)
		for side in 2:
			out.blend_hand(side, _one.hands[side], _two.hands[side], gather)
	else:
		for side in 2:
			out.blend_hand(side, _two.hands[side], _two.hands[side], 0.0)
	if sense.has_axe:
		out.hands[ClimberPose.RIGHT].holds = &"axe"
	var under := out.hands[ClimberPose.RIGHT]
	under.elbow += Vector3(0.5, -0.9, -0.5) * sin(PI * gather) + Vector3(-0.4, -0.3, -0.9) * ahead * gather
	_keep_limbs_out(out, not sense.has_axe, true)
	_hold_feet_back(delta, out)


## A leg that comes free of the snow springs round, but not from one frame to
## the next
func _hold_feet_back(delta: float, out: ClimberPose) -> void:
	const FASTEST := 7.0
	var to_snow := _to_snow.basis.get_rotation_quaternion()
	for side in 2:
		var foot := out.feet[side]
		var place := _to_snow * Transform3D(Basis(foot.turn), foot.at)
		var knee := to_snow * foot.knee
		if _feet_known:
			var away := place.origin.distance_to(_feet_were[side].origin)
			if away > FASTEST * delta:
				var share := FASTEST * delta / away
				place = _feet_were[side].interpolate_with(place, share)
				knee = _knees_were[side].lerp(knee, share)
				foot.at = _from_snow * place.origin
				foot.turn = to_snow.inverse() * place.basis.get_rotation_quaternion()
				foot.knee = to_snow.inverse() * knee
		_feet_were[side] = place
		_knees_were[side] = knee
	_feet_known = true


## The turn of the body on the way from how it lay to face down over the axe.
## From the back that is by way of the right side.
func _rolling(rolled: float) -> Quaternion:
	var ends := _braced_lie()
	if (_rolls_from * Vector3.FORWARD).y < -0.25:
		return _rolls_from.slerp(ends, rolled)
	var on_side := ON_BACK * Quaternion(Vector3.UP, -PI * 0.5)
	return _rolls_from.slerp(on_side, rolled).slerp(on_side.slerp(ends, rolled), rolled).normalized()


## Face down, head uphill, the hips higher than the shoulders
func _braced_lie() -> Quaternion:
	return ON_BELLY * ClimberPose.turned(-0.36)


## Lying on the axe: all the weight that can be is on the head of it, the hips
## are up, the knees are apart, and the pick ploughs
func _pose_arrest(sense: ClimberSense, out: ClimberPose) -> void:
	var delta := sense.delta
	var pace := maxf(sense.amount, sense.speed)
	_still = 0.0 if pace > 0.35 else _still + delta
	_whirl += delta * (3.0 + pace)
	var shudder := ramp(0.2, 8.0, pace)
	var swing := _bump(0.0) * shudder
	var sway := wander(_whirl * 0.42, 9.0) * ramp(0.5, 9.0, pace)
	_lie = Quaternion(Vector3.UP, 0.16 * sway) * _braced_lie() \
			* ClimberPose.turned(0.045 * swing, 0.10 * _bump(1.4) * shudder + 0.09 * sway)
	_braced_back(sense, out, shudder)
	_braced_legs(sense, out)
	_axe_to_chest(sense, out)
	_at = _at.lerp(Vector3(0.0, _at.y, 0.0), 1.0 - exp(-delta * 8.0))
	var rest := -lowest(out, _lie) - BODY_SINKS + (0.05 if sense.has_axe else 0.03)
	_at.y = glide(_at.y, rest, 18.0, delta) if not sense.jumped else rest
	_drop = 0.0
	var at := _at
	at.y += 0.022 * swing
	var rises := ramp(0.65, 1.45, _still)
	if rises > 0.0:
		_get_up_from(sense, out, at, rises)
	else:
		_lay_down_at(out, at)
	_keep_limbs_out(out, not sense.has_axe, true)


## The back over the axe. At rest it heaves with the breath.
func _braced_back(sense: ClimberSense, out: ClimberPose, shudder: float) -> void:
	var breath := _breath(sense) * (1.0 - shudder)
	out.spine = ClimberPose.turned(0.28 + 0.05 * _bump(0.7) * shudder + 0.015 * breath, 0.07 * _bump(2.2) * shudder, 0.0)
	out.chest = ClimberPose.turned(0.09 + 0.035 * breath, 0.0, 0.06 * _bump(1.1) * shudder)
	# The face is turned away from the adze, and up a little to see
	var lifts := ramp(0.25, 0.8, _still)
	out.neck = ClimberPose.turned(0.10 + 0.16 * lifts, 0.32 - 0.12 * lifts, 0.05 * _bump(1.9) * shudder)
	out.head = ClimberPose.turned(0.05 + 0.20 * lifts, 0.38 - 0.18 * lifts + 0.25 * lifts * wander(sense.clock, 2.0), 0.0)
	out.pack = ClimberPose.turned(0.04 * _bump(-0.6) * shudder, 0.0, 0.06 * _bump(0.9) * shudder)
	out.shrug = 0.35 + 0.35 * shudder + 0.12 * breath


## Knees apart on the snow. Crampons are held up out of it: at speed they would
## catch and throw the climber over. Boots are dug in by the toes.
func _braced_legs(sense: ClimberSense, out: ClimberPose) -> void:
	var pace := maxf(sense.speed, 0.0)
	var loose := ramp(1.0, 9.0, pace)
	var up := ramp(0.8, 2.5, pace) if sense.footwear == GameEnums.Footwear.CRAMPONS else 0.0
	for side in 2:
		var jolt := _bump(1.2 + 2.1 * side) * loose
		var swim := wander(_whirl * 0.55, 13.0 + 4.0 * side) * loose
		var forward := 0.60 + 0.05 * jolt
		var apart := 0.46 + 0.10 * swim + 0.06 * jolt
		var bend := lerpf(0.26, 1.45, up) + 0.22 * swim + 0.10 * jolt
		swing_leg(out, side, forward, apart, bend, lerpf(0.10, -0.35, up))


## The axe across the chest: its head at the right shoulder under the right
## hand, adze up, pick into the snow, the left hand low on the shaft over the
## left hip. Held to the ribs, so it goes round with them.
func _axe_to_chest(sense: ClimberSense, out: ClimberPose) -> void:
	var strain := ramp(0.5, 9.0, maxf(sense.speed, 0.0))
	if sense.has_axe:
		# The pick pulls uphill on the arms
		var top := Vector3(0.185, 1.385 + 0.05 * strain, -0.185) + Vector3(0.008, 0.012, 0.0) * _bump(0.3) * strain
		_hold_axe(out, top, Vector3(-0.74, -0.66, 0.03), Vector3(0.05, 0.0, -1.0), Vector3(-0.75, 0.62, 0.0),
				LOW_ON_SHAFT, Vector3(0.35, 0.10, -1.0), 0.0)
		out.hands[ClimberPose.RIGHT].elbow = Vector3(0.75, -0.65, 0.15)
		out.hands[ClimberPose.LEFT].elbow = Vector3(-0.9, -0.2, 0.35)
		return
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var slips := 0.05 * strain * (1.0 + sense.numb_hands) * _bump(0.4 + 1.7 * side)
		var hand := out.hands[side]
		hand.at = Vector3(0.27 * s, 1.44 + 0.05 * strain + slips, -0.20)
		hand.turn = ClimberPose.hand_turn(side, Vector3(-0.9 * s, 0.35, 0.0), Vector3(0.25 * s, 0.85, -0.45))
		hand.elbow = Vector3(0.95 * s, -0.45, 0.1)
		hand.curl = 0.62
		hand.fixed = 0.0
		hand.holds = &""


## The snow holds. Up on one knee and the axe, facing the slope: from here it is
## only a matter of standing up.
func _get_up_from(sense: ClimberSense, out: ClimberPose, at: Vector3, rises: float) -> void:
	_lay_down_at(out, at)
	_one.copy_from(out)
	out.stand()
	var kneels := Quaternion(Vector3.UP, PI) * ClimberPose.turned(-(sense.slope * 0.75 + 0.28))
	var breath := _breath(sense)
	out.spine = ClimberPose.turned(-0.18 + 0.02 * breath, 0.0, 0.05)
	out.chest = ClimberPose.turned(-0.06 + 0.03 * breath)
	out.neck = ClimberPose.turned(0.22)
	out.head = ClimberPose.turned(0.20, 0.15 * wander(sense.clock, 2.0))
	var lie := _lie
	_lie = lie.slerp(kneels, rises)
	_lay_down_at(out, at.lerp(Vector3(0.0, 0.50, -0.10), rises))
	var turn := Quaternion(Vector3.UP, PI)
	# Left foot flat under them, right knee still down with the toes dug in
	_foot_on_snow(out, ClimberPose.LEFT, Vector3(0.15, 0.0, 0.10), turn * ClimberPose.turned(0.0, 0.15), Vector3(0.35, 0.8, 1.0))
	_foot_on_snow(out, ClimberPose.RIGHT, Vector3(-0.15, 0.085, -0.52), turn * ClimberPose.turned(-1.05), Vector3(-0.35, -0.2, 1.0))
	if sense.has_axe:
		var top := Vector3(-0.24, 0.36, 0.42)
		_grasp_head(out.hands[ClimberPose.RIGHT], _from_snow * top, _from_snow.basis * Vector3(0.0, -0.97, -0.25),
				_from_snow.basis * Vector3(0.0, 0.25, 0.97), _from_snow.basis * Vector3(0.5, -0.8, 0.3), 1.0)
		out.hands[ClimberPose.RIGHT].holds = &"axe"
	else:
		_palm_on_snow(out, ClimberPose.RIGHT, Vector3(-0.26, 0.04, 0.50), Vector3.DOWN, Vector3(-0.2, 0.0, 1.0), 0.4)
	_palm_on_snow(out, ClimberPose.LEFT, Vector3(0.21, 0.51, 0.33), Vector3(-0.2, -1.0, 0.3), Vector3(-0.35, -0.2, 1.0), 0.55)
	out.hands[ClimberPose.RIGHT].elbow = _from_snow.basis * Vector3(-0.8, 0.1, -0.7)
	out.hands[ClimberPose.LEFT].elbow = _from_snow.basis * Vector3(0.8, 0.0, -0.7)
	_two.copy_from(out)
	out.blend(_one, _two, rises)
	_lay_down_at(out, at.lerp(Vector3(0.0, 0.50, -0.10), rises))
	# The left knee comes up round the outside, and so does the elbow
	var round_side := sin(PI * rises)
	out.feet[ClimberPose.LEFT].knee += _from_snow.basis * Vector3(1.6, 0.3, 0.2) * round_side
	out.hands[ClimberPose.LEFT].elbow += _from_snow.basis * Vector3(1.0, 0.4, -0.2) * round_side
	_lie = lie


# =============================================================================
# FALLING
# =============================================================================

## In the air. At first only surprise, arms up and out; a longer fall turns into
## windmilling arms and searching legs while the body tips. With the ground near,
## the feet reach for it.
func _pose_fall(sense: ClimberSense, out: ClimberPose) -> void:
	var delta := sense.delta
	var air := maxf(sense.amount, 0.0)
	_landing = glide(_landing, _near_ground(sense), 12.0, delta)
	# A hop down is over before the arms get anywhere
	var surprised := ramp(0.04, 0.36, air) * (1.0 - 0.6 * _landing)
	var flails := ramp(0.34, 0.75, air) * (1.0 - 0.85 * _landing)
	_whirl += delta * 6.4

	var arch := 0.16 * surprised * (1.0 - flails) + 0.10 * flails * sin(_whirl * 0.7)
	out.spine = ClimberPose.turned(arch - 0.18 * flails - 0.20 * _landing, 0.20 * flails * sin(_whirl * 0.9), 0.16 * flails * sin(_whirl * 0.63 + 1.0))
	out.chest = ClimberPose.turned(0.06 * surprised - 0.08 * _landing, 0.16 * flails * sin(_whirl * 0.9 - 0.5))
	# Eyes on where they will land
	var down := -0.22 * surprised - 0.10 * flails - 0.05 * _landing
	out.neck = ClimberPose.turned(down, 0.12 * flails * sin(_whirl * 0.5))
	out.head = ClimberPose.turned(down - 0.05, 0.18 * flails * sin(_whirl * 0.5 - 0.6))
	out.pack = ClimberPose.turned(0.05 * flails * sin(_whirl * 0.8 - 0.8), 0.0, 0.05 * flails * sin(_whirl - 1.0))
	out.shrug = 0.25 + 0.45 * surprised * (1.0 - _landing)
	for side in 2:
		_falling_leg(out, side, surprised, flails)
		_falling_arm(out, side, surprised, flails)
	if sense.has_axe:
		out.hold(ClimberPose.RIGHT, &"axe", ClimberProps.AXE_BY_HEAD)

	# Tipping, a little to one side: nobody falls straight
	var tips := ramp(0.45, 3.2, air)
	var tipping := ClimberPose.turned(0.95 * tips + 0.10 * flails * sin(_whirl * 0.33), 0.30 * tips * sin(air * 0.9), 0.42 * tips * sin(air * 0.8 + 0.5))
	var turn := _left_turn.slerp(tipping, ramp(0.0, 1.1, sense.time))
	var middle := lerpf(_left_at, 1.0, ramp(0.0, 0.5, sense.time)) - 0.04 * _landing
	out.figure = Transform3D(Basis(turn), Vector3(0.0, middle, 0.0)) * Transform3D(Basis.IDENTITY, Vector3(0.0, -1.0, 0.0))
	out.hips_at = HIPS


## 1 just before the feet touch, 0 with more than a third of a second to go
func _near_ground(sense: ClimberSense) -> float:
	if sense.height < 0.02:
		return 0.0
	var sinks := maxf(-sense.velocity.y, 0.0)
	var left := (sqrt(sinks * sinks + 2.0 * 9.8 * sense.height) - sinks) / 9.8
	return 1.0 - ramp(0.08, 0.34, left)


func _falling_leg(out: ClimberPose, side: int, surprised: float, flails: float) -> void:
	var s := ClimberPose.SIDE[side]
	var pedals := sin(_whirl * 0.92 + PI * side)
	var forward := lerpf(0.12, 0.42 + 0.10 * s, surprised)
	var bend := lerpf(0.28, 0.80 + 0.16 * s, surprised)
	forward = lerpf(forward, 0.42 + 0.46 * pedals, flails)
	bend = lerpf(bend, 0.80 + 0.45 * sin(_whirl * 0.92 + PI * side - 1.1), flails)
	# Long, but never straight: ready to give
	forward = lerpf(forward, 0.30 + 0.05 * s, _landing)
	bend = lerpf(bend, 0.52, _landing)
	swing_leg(out, side, forward, 0.13 + 0.12 * surprised + 0.05 * flails, bend, lerpf(-0.25, 0.10, _landing))


func _falling_arm(out: ClimberPose, side: int, surprised: float, flails: float) -> void:
	var curl := lerpf(0.35, 0.12, surprised)
	throw_arm(_one, side, lerpf(0.30, 2.05 + 0.25 * side, surprised), lerpf(0.25, 0.80, surprised),
			lerpf(0.55, 0.75, surprised), curl)
	# Round and round, over the top and back, never quite together
	var beat := -0.75 - 1.05 * side + _whirl * (1.0 + 0.16 * side)
	throw_arm(_two, side, beat, 0.62 + 0.18 * sin(beat * 0.5), 0.45 + 0.30 * sin(beat + 1.0), curl)
	# From place to place, not from angle to angle: they are turns apart
	out.blend_hand(side, _one.hands[side], _two.hands[side], flails)
	throw_arm(_two, side, 0.80, 1.05, 0.70, curl)
	out.blend_hand(side, out.hands[side], _two.hands[side], _landing)
	out.hands[side].elbow.x += 0.7 * ClimberPose.SIDE[side]


# =============================================================================
# THE BODY ON THE SLOPE
# =============================================================================

## The slope under the climber, in the model's space: y out of the snow, -z ahead
## along it. Felt over the length of a body, so that a lying climber does not
## twitch with every fold of it.
static func snow_under(sense: ClimberSense) -> Transform3D:
	const REACH := 0.55
	var ahead := sense.ground_at(Vector3(0.0, 0.0, -REACH))
	var behind := sense.ground_at(Vector3(0.0, 0.0, REACH))
	var left := sense.ground_at(Vector3(-REACH, 0.0, 0.0))
	var right := sense.ground_at(Vector3(REACH, 0.0, 0.0))
	var up := Vector3(left - right, 2.0 * REACH, ahead - behind).normalized()
	var back := (Vector3.BACK - up * up.z).normalized()
	# Thrown up by a bump, the climber leaves the ground
	var height := maxf((ahead + behind + left + right) * 0.25, -0.30)
	return Transform3D(Basis(up.cross(back), up, back), Vector3(0.0, height, 0.0))


## How far the lowest part of the trunk, head and pack is above the hips' joint
## (so it is negative), with the hips turned like this
static func lowest(pose: ClimberPose, lie: Quaternion) -> float:
	var low := INF
	for touch in HIPS_TOUCH:
		low = minf(low, (lie * touch).y)
	var ribs := ribs_of(pose, lie)
	var at := ribs.origin
	var turn := lie * pose.spine * pose.chest
	for touch in RIBS_TOUCH:
		low = minf(low, (at + turn * touch).y)
	var pack_at := at + turn * Vector3(0.0, -0.01, 0.12)
	var pack_turn := turn * pose.pack
	for touch in PACK_TOUCH:
		low = minf(low, (pack_at + pack_turn * touch).y + PACK_SINKS)
	return minf(low, head_of(pose, ribs).y - HEAD_RADIUS) + BODY_SINKS


## The joint between the ribs, from the hips' joint, with the hips turned like
## this: what is on the chest is at RIBS from there
static func ribs_of(pose: ClimberPose, lie: Quaternion) -> Transform3D:
	var half_spine := Quaternion.IDENTITY.slerp(pose.spine, 0.5)
	var at := Vector3(0.0, 0.10, 0.005) + half_spine * Vector3(0.0, 0.13, 0.005) + pose.spine * Vector3(0.0, 0.13, 0.0)
	return Transform3D(Basis(lie * pose.spine * pose.chest), lie * at)


## The middle of the head, given the frame of the ribs
static func head_of(pose: ClimberPose, ribs: Transform3D) -> Vector3:
	var nape := pose.neck * (Vector3(0.0, 0.09, -0.015) + pose.head * Vector3(0.0, 0.11, -0.01))
	return ribs * (Vector3(0.0, 0.165, 0.005) + nape)


## Drop onto the snow, as fast as falling goes, and lie on it: `padding` is what
## is between it and the body
func _let_drop(sense: ClimberSense, out: ClimberPose, padding := 0.0) -> void:
	var rest := padding - lowest(out, _lie)
	if sense.jumped or _at.y <= rest:
		_at.y = rest if sense.jumped else glide(_at.y, rest, 30.0, sense.delta)
		_drop = 0.0
		return
	_drop += 20.0 * sense.delta
	_at.y = maxf(_at.y - _drop * sense.delta, rest)


## Put the figure where `_lie` and `_at` have it
func _lay_down(out: ClimberPose) -> void:
	_lay_down_at(out, _at)


func _lay_down_at(out: ClimberPose, at: Vector3) -> void:
	out.hips_at = HIPS
	_to_snow = Transform3D(Basis(_lie), at - _lie * HIPS)
	_from_snow = _to_snow.affine_inverse()
	out.figure = _slope * _to_snow


## Arms and legs give way to the snow, not the snow to them. What was put on the
## snow on purpose stays there. Hands that share an axe are only held up out of
## it (`free_arms` false): one of them moved about would let go. `long_legs`: a leg
## that only grazes the snow stays stretched.
func _keep_limbs_out(out: ClimberPose, free_arms := true, long_legs := false) -> void:
	var ribs := Transform3D(Basis.IDENTITY, HIPS) * ribs_of(out, Quaternion.IDENTITY)
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var foot := out.feet[side]
		var to_ankle := foot.turn * Vector3(0.0, ClimberRig.ANKLE, 0.0)
		var hip := HIPS + Vector3(HIP_JOINT.x * s, HIP_JOINT.y, HIP_JOINT.z)
		var knee := foot.knee if foot.knee != Vector3.ZERO else Vector3.FORWARD
		_give_way(hip, foot.at + to_ankle, knee, Vector3(s, 0.0, 0.0), ClimberRig.UPPER_LEG, ClimberRig.LOWER_LEG, 0.08, long_legs)
		foot.at = _limb_end - _limb_turn * to_ankle
		foot.turn = _limb_turn * foot.turn
		foot.knee = _limb_joint
		var hand := out.hands[side]
		if hand.fixed >= 1.0:
			continue
		var turn := ribs.basis.get_rotation_quaternion()
		var at := (ribs * (hand.at - RIBS)).lerp(hand.at, hand.fixed)
		var elbow := hand.elbow if hand.elbow != Vector3.ZERO else Vector3(0.4 * s, -0.5, 0.8)
		hand.elbow = (turn * elbow).lerp(elbow, hand.fixed)
		hand.turn = (turn * hand.turn).slerp(hand.turn, hand.fixed)
		hand.at = at
		hand.fixed = 1.0
		if free_arms:
			var shoulder := ribs * (Vector3(ClimberRig.SHOULDER.x * s, ClimberRig.SHOULDER.y, ClimberRig.SHOULDER.z) - RIBS)
			_give_way(shoulder, at, hand.elbow, ribs.basis.x * s, ClimberRig.UPPER_ARM, ClimberRig.LOWER_ARM + ClimberRig.FIST.y, 0.04)
			hand.at = _limb_end
			hand.turn = _limb_turn * hand.turn
			hand.elbow = _limb_joint
		else:
			var over := _to_snow * at
			hand.at = _from_snow * Vector3(over.x, maxf(over.y, 0.02), over.z)


## Keeps a limb out of the snow: it folds first, and if that is not enough it
## swings up from its `root`, more to its own side (`outward`) than over or under
## the body. `joint` is where the knee or elbow points, `clear` how far over the
## snow the `end` has to stay. `long`: folded only if it points well down, or it
## would snap open again as soon as it is rolled level. All in the pose's space;
## answers in _limb_*.
func _give_way(root: Vector3, end: Vector3, joint: Vector3, outward: Vector3, upper: float, lower: float, clear: float, long := false) -> void:
	_limb_end = end
	_limb_turn = Quaternion.IDENTITY
	_limb_joint = joint
	var from := _to_snow * root
	var reach := _to_snow.basis * (end - root)
	var length := reach.length()
	if length < 0.01:
		return
	var points := _to_snow.basis * joint
	var middle := _bend_at(reach, points, upper, lower)
	var forearm := (reach - middle).normalized()
	if from.y + reach.y < clear:
		var fits := (from.y - clear) / maxf(-reach.y / length, 0.01)
		var folded := clampf(fits, minf(0.36 * (upper + lower), length), length) / length
		reach *= lerpf(1.0, folded, ramp(0.3, 0.7, -reach.y / length)) if long else folded
		middle = _bend_at(reach, points, upper, lower)
	var aside := _to_snow.basis * outward
	aside.y = 0.0
	# A knee that points into the snow is turned out to the side, along it
	var into := maxf(0.05 - from.y - middle.y, 0.0)
	if into > 0.0:
		points += aside * (into * 9.0)
		middle = _bend_at(reach, points, upper, lower)
	var turn := _swing_up(reach, clear - from.y, aside)
	turn = _swing_up(turn * middle, 0.05 - from.y, aside) * turn
	turn = _swing_up(turn * reach, clear - from.y, aside) * turn
	var back := _from_snow.basis.get_rotation_quaternion()
	_limb_end = root + back * (turn * reach)
	_limb_turn = back * Quaternion(forearm, (turn * (reach - middle)).normalized()) * back.inverse()
	_limb_joint = back * (turn * points)


## The place of the knee or elbow of a limb that reaches this far, from its root
static func _bend_at(reach: Vector3, joint: Vector3, upper: float, lower: float) -> Vector3:
	var length := reach.length()
	var along := reach / length
	var near := clampf((length * length + upper * upper - lower * lower) / (2.0 * length), -upper, upper)
	return along * near + (joint - along * joint.dot(along)).normalized() * sqrt(maxf(upper * upper - near * near, 0.0))


## The turn that brings the end of `arm` up to `least`, going a little `aside`
static func _swing_up(arm: Vector3, least: float, aside: Vector3) -> Quaternion:
	if arm.y >= least:
		return Quaternion.IDENTITY
	var length := arm.length()
	var goes := Vector3(arm.x, 0.0, arm.z) + aside * 0.4 * length
	if goes.length_squared() < 0.0001:
		return Quaternion.IDENTITY
	var angle := asin(clampf(least / length, -1.0, 0.95)) - asin(clampf(arm.y / length, -1.0, 1.0))
	return Quaternion(goes.normalized().cross(Vector3.UP), angle)


# =============================================================================
# LIMBS
# =============================================================================

## A leg by its angles (radians): the thigh swung forward and out to the side,
## the bend of the knee, and the toes pulled up
static func swing_leg(out: ClimberPose, side: int, forward: float, apart: float, bend: float, toes_up: float) -> void:
	var s := ClimberPose.SIDE[side]
	var thigh := Quaternion(Vector3.BACK, s * apart) * Quaternion(Vector3.RIGHT, forward)
	var shin := thigh * Quaternion(Vector3.RIGHT, -maxf(bend, 0.05))
	var foot := out.feet[side]
	foot.turn = shin * Quaternion(Vector3.RIGHT, toes_up)
	var ankle := HIPS + Vector3(HIP_JOINT.x * s, HIP_JOINT.y, HIP_JOINT.z) \
			+ thigh * Vector3(0.0, -ClimberRig.UPPER_LEG, 0.0) + shin * Vector3(0.0, -ClimberRig.LOWER_LEG, 0.0)
	foot.at = ankle - foot.turn * Vector3(0.0, ClimberRig.ANKLE, 0.0)
	foot.knee = thigh * Vector3.FORWARD
	foot.toes = 0.0


## An arm by its angles (radians): swung round forward (0 hanging, a quarter turn
## straight ahead, half a turn overhead, on from there behind), spread out to the
## side from that, and the bend of the elbow. It moves with the chest.
static func throw_arm(out: ClimberPose, side: int, swing: float, spread: float, elbow: float, curl: float) -> void:
	var s := ClimberPose.SIDE[side]
	var round_side := Vector3(0.0, sin(swing), -cos(swing))
	var upper := Vector3(s * sin(spread), -cos(swing) * cos(spread), -sin(swing) * cos(spread))
	var lower := upper * cos(elbow) + round_side * sin(elbow)
	var hand := out.hands[side]
	hand.turn = ClimberPose.hand_turn(side, round_side * cos(elbow) - upper * sin(elbow), lower)
	hand.at = Vector3(s * ClimberRig.SHOULDER.x, ClimberRig.SHOULDER.y, ClimberRig.SHOULDER.z) \
			+ upper * ClimberRig.UPPER_ARM + lower * (ClimberRig.LOWER_ARM + ClimberRig.FIST.y)
	hand.elbow = -round_side
	hand.fixed = 0.0
	hand.curl = curl
	hand.holds = &""


## A foot by its place in the slope's frame
func _foot_on_snow(out: ClimberPose, side: int, at: Vector3, turn: Quaternion, knee: Vector3) -> void:
	var foot := out.feet[side]
	foot.at = _from_snow * at
	foot.turn = _from_snow.basis.get_rotation_quaternion() * turn
	foot.knee = _from_snow.basis * knee
	foot.toes = 0.0


## An open hand by its place in the slope's frame, and by where its palm and its
## fingers point
func _palm_on_snow(out: ClimberPose, side: int, at: Vector3, palm: Vector3, fingers: Vector3, curl: float) -> void:
	var thumb := fingers.cross(palm) * ClimberPose.SIDE[side]
	out.grip(side, _from_snow * at, _from_snow.basis * thumb, _from_snow.basis * fingers, curl)
	out.hands[side].holds = &""


## Both hands on the axe, as it is held to stop with: the right one over its
## head, the pick at the little finger's side, the left one `down` metres along
## the shaft. In the pose's space (`fixed` 1), or as on the upright chest (0).
static func _hold_axe(out: ClimberPose, top: Vector3, shaft: Vector3, pick: Vector3, right_fingers: Vector3,
		down: float, left_fingers: Vector3, fixed: float) -> void:
	shaft = shaft.normalized()
	_grasp_head(out.hands[ClimberPose.RIGHT], top, shaft, pick, right_fingers, fixed)
	out.hands[ClimberPose.RIGHT].holds = &"axe"
	var left := out.hands[ClimberPose.LEFT]
	left.at = top + shaft * down
	left.turn = ClimberPose.hand_turn(ClimberPose.LEFT, -shaft, left_fingers)
	left.fixed = fixed
	left.curl = 1.0
	left.elbow = Vector3.ZERO
	left.holds = &""


## The right hand over the head of the axe. The hand may be turned as is good
## for the wrist: the axe lies as told all the same.
static func _grasp_head(hand: ClimberPose.Hand, top: Vector3, shaft: Vector3, pick: Vector3, fingers: Vector3, fixed: float) -> void:
	var y := -shaft.normalized()
	var z := -(pick - y * pick.dot(y)).normalized()
	hand.at = top
	hand.turn = ClimberPose.hand_turn(ClimberPose.RIGHT, z, fingers)
	hand.held_as = Transform3D(Basis(hand.turn.inverse()) * Basis(y.cross(z), y, z), Vector3.ZERO)
	hand.fixed = fixed
	hand.curl = 1.0
	hand.elbow = Vector3.ZERO


# =============================================================================
# SMALL THINGS
# =============================================================================

## The bumps of the snow as they come up through the body, about -1 to 1:
## `later` radians sets one part of the body against another
func _bump(later: float) -> float:
	return 0.55 * sin(_bumps + later) + 0.30 * sin(_bumps * 1.62 + later * 2.3 + 1.0) + 0.25 * sin(_bumps * 0.43 + later * 0.7)


## In and out, -1 to 1: hard after a slide, harder when tired
func _breath(sense: ClimberSense) -> float:
	return sin(sense.clock * (4.2 + 1.2 * sense.fatigue))


## Closer to `to`, the same however long the frames are
static func glide(from: float, to: float, rate: float, delta: float) -> float:
	return lerpf(from, to, 1.0 - exp(-delta * rate))
