class_name ClimberClimbing
extends ClimberActivity
## On a face with hands and feet: down it, up it and across it.
##
## From 45 degrees the climber faces into the slope and goes like on a ladder:
## hand, foot, other hand, other foot, one thing at a time while the other three
## hold. On easier ground they stand sideways to it, the uphill hand on the axe,
## and side-step.
##
## Whatever holds stays where it was put, in the world, until its turn comes.
## The body hangs between the four: it goes where the controller takes it, as
## high as the feet reach and as close to the snow as the hands need.
##
## Out of a crevasse it is the same ladder on ice, with the axe swung overhead.
## CrevasseSystem lifts the climber straight up beside the wall, and the wall
## leans back: here they are put on it, wherever it is, and over its edge.


# =============================================================================
# MEASURES
# =============================================================================

## Metres the climber covers while every hand and foot is moved once. The
## controller pulses twice in it (PlayerMovement.climb_phase: 0.45 m of phase
## for every half turn, at 0.65 of the speed on average): a foot goes with each
## pulse, a hand in each pause between them.
const CYCLE := 0.585
const ICE_CYCLE := 0.50

## Below this speed (m/s) the climber hangs where they are
const MOVES_FROM := 0.008

## Half the width between the feet, facing in; and half of how far one foot is
## above the other (level metres), side-on
const HALF_STANCE := 0.135
const HALF_STEP := 0.105

## Facing in, from under the ankle to where the front of the sole meets the snow:
## what is beyond that is kicked in
const TOE_REACH := 0.170

## Half the width between the hands, facing in
const HALF_GRASP := 0.235

## A limb further than this (m) from where it belongs is brought along, whoever's
## turn it is; and one that is further off than this when nothing moves
const LEFT_BEHIND := 0.50
const OUT_OF_PLACE := 0.17
## From the shoulder to the wrist, all but straight (m)
const ARM := 0.545

## Seconds the axe takes from one hand to the other
const PASS_TIME := 0.7

## Slope (radians) from which the axe is held by its head and pushed in with the
## pick, and below which its shaft goes in like a stake
const DAGGER_FROM := 0.89
const STAKE_BELOW := 0.85

## The axe held by its shaft: head at the thumb, pick over the knuckles. How far
## under the head (m), held as a dagger, and from the spike for a swing.
const ROUND_THE_SHAFT := Basis(Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, -1.0), Vector3(0.0, 1.0, 0.0))
const DAGGER_GRIP := 0.045
const SWING_GRIP := 0.15

## A crevasse's wall is looked for from this far behind the climber on, at so
## many places so far apart (m)
const WALL_BEHIND := 1.2
const WALL_POINTS := 30
const WALL_STEP := 0.15

## Level metres from the feet to the ground in front of the chest
const CHEST_AT := 0.7

const LEFT := ClimberPose.LEFT
const RIGHT := ClimberPose.RIGHT

## A joint's height over the one below it in the back (ClimberRig, at rest)
const LOW_BACK := 0.10
const MID_BACK := 0.13
const HIGH_BACK := 0.12


## Where a hand or foot is, or where it could go
class Spot:
	extends RefCounted
	var at := Vector3.ZERO
	var turn := Quaternion.IDENTITY
	## Away from the snow: how it is pulled out, and the other way driven in
	var out := Vector3.UP
	## Metres it has to come out before it can go anywhere
	var clear := 0.1
	## A hand with the axe: on top of its head (0), or so far down its shaft (m)
	var grip := 0.0

	func copy(other: Spot) -> void:
		at = other.at
		turn = other.turn
		out = other.out
		clear = other.clear
		grip = other.grip


## A hand or foot on the face, and on its way to its next place (all in the world)
class Hold:
	extends RefCounted
	var here := Spot.new()
	var next := Spot.new()
	var down := true
	## Hands: held in the air, taking part in nothing
	var loose := false
	## In the air: how far through the movement, and the seconds it takes
	var progress := 0.0
	var seconds := 0.5
	## Down: seconds since
	var rested := 1.0
	## Hands: metres the arm is too short for the hold
	var short_by := 0.0
	## Hands: where it is right now, on its way too
	var now := Spot.new()


# =============================================================================
# STATE
# =============================================================================

var feet: Array[Hold] = [Hold.new(), Hold.new()]
var hands: Array[Hold] = [Hold.new(), Hold.new()]

## Where in the cycle the climber is, 0-1, and how many cycles they do a second
var beat := 0.0
var _beats := 0.5

var _spot := Spot.new()
var _placed := false
var _still := 0.0
var _unmoved := 0.0
var _going := 0.0
## Which way they go, in the model's space: metres over the ground for every
## metre along it
var _course := Vector3.ZERO
var _pace := 0.0

## The face, in the model's space: level and up it, across it to the right of
## someone facing it, its normal, up along it, its angle
var _uphill := Vector3.FORWARD
var _across := Vector3.RIGHT
var _normal := Vector3.UP
var _along := Vector3.UP
var _angle := 0.8
## The point of it nearest to the climber's origin
var _base := Vector3.ZERO
## 0 side-on, 1 facing it
var _into := 1.0
## The side of the climber the slope rises on, when side-on
var _uphill_side := RIGHT
var _daggers := false
## Facing in: how far along the slope from the feet the shoulders are over it
var _shoulders_at := 1.1

var _axe_side := RIGHT
var _passing := 1.0

## In a crevasse: the wall ahead, as metres ahead of the climber and height in
## their space, and how far ahead their feet are on it
var _on_ice := false
var _wall := PackedVector2Array()
var _wall_feet := 0.0
## Facing in, at the top: how far they have got up from hands and knees
var _risen := 0.0

## The hips where they would like to be, and where the legs let them be
var _hips := Vector3(0.0, 0.8, 0.0)
var _belt := Vector3(0.0, 0.8, 0.0)
var _pull := Vector3.ZERO
var _elbows: Array[Vector3] = [Vector3.DOWN, Vector3.DOWN]
var _kept_at: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _kept_turn: Array[Quaternion] = [Quaternion.IDENTITY, Quaternion.IDENTITY]
var _weight := 0.0
var _tilt := 0.0
var _shoulder_tilt := 0.0
var _shoulder_turn := 0.0
var _gaze := Vector2.ZERO


# =============================================================================
# THE ACTIVITY
# =============================================================================

func enter(sense: ClimberSense, shown: ClimberPose) -> void:
	_placed = false
	_still = 0.0
	_going = 0.0
	_passing = 1.0
	if sense.jumped:
		return
	_on_ice = sense.activity == ClimberSense.Activity.CREVASSE
	if _on_ice:
		_read_wall(sense, true)
	else:
		_read_face(sense)
	_axe_side = LEFT if shown.hands[LEFT].holds == &"axe" else RIGHT
	_pull = Vector3.ZERO
	for side in 2:
		_elbows[side] = shown.hands[side].elbow
	_take_over(sense, shown)


func ease_in(_sense: ClimberSense, before: ClimberSense.Activity) -> float:
	match before:
		ClimberSense.Activity.ARREST, ClimberSense.Activity.TUMBLE, ClimberSense.Activity.CRASHED, \
		ClimberSense.Activity.BURIED, ClimberSense.Activity.LIE:
			return 0.8
		ClimberSense.Activity.GEAR, ClimberSense.Activity.REST, ClimberSense.Activity.ANCHOR:
			return 0.55
	return 0.35


func pose(sense: ClimberSense, out: ClimberPose) -> void:
	_on_ice = sense.activity == ClimberSense.Activity.CREVASSE
	if _on_ice:
		_read_wall(sense, sense.jumped or not _placed)
	else:
		_read_face(sense)
	if sense.jumped or not _placed:
		_place_all(sense)
	_read_going(sense)
	_choose_axe_hand(sense)
	_move_limbs(sense)
	_pose_feet(sense, out)
	_pose_body(sense, out)
	_pose_hands(sense, out)


# =============================================================================
# THE FACE AND THE WAY OVER IT
# =============================================================================

func _read_face(sense: ClimberSense) -> void:
	_normal = sense.normal
	if sense.downhill != Vector3.ZERO:
		_uphill = -sense.downhill
	# A cell's slope is an average: at the upper edge of a face there is less of it
	# in front of the climber, and in the end nothing for the hands to hold
	var ahead := atan2(sense.ground_at(_uphill * CHEST_AT) - sense.ground_at(Vector3.ZERO), CHEST_AT)
	_angle = clampf(minf(sense.slope, ahead), 0.45, 1.2)
	_risen = 1.0 - ramp(0.40, 0.56, ahead)
	_across = Vector3(-_uphill.z, 0.0, _uphill.x)
	_along = (_uphill * cos(_angle) + Vector3.UP * sin(_angle)).normalized()
	_base = -_normal * (sense.height * _normal.y)
	_into = ramp(0.30, 0.85, -_uphill.z)
	if absf(_uphill.x) > 0.25:
		_uphill_side = RIGHT if _uphill.x > 0.0 else LEFT
	if sense.slope > DAGGER_FROM:
		_daggers = true
	elif sense.slope < STAKE_BELOW:
		_daggers = false
	_find_shoulders()


func _find_shoulders() -> void:
	var hips := _hips_facing_in()
	var lean := _lean_facing_in()
	var up := hips.y + 0.465 * cos(lean)
	var ahead := hips.x + 0.465 * sin(lean)
	_shoulders_at = up * sin(_angle) + ahead * cos(_angle)


func _read_going(sense: ClimberSense) -> void:
	# The game's own beat, or, where there is none, the way that was made
	var before := beat
	if _on_ice or sense.puppet:
		beat = fposmod(beat + sense.moved.length() / (ICE_CYCLE if _on_ice else CYCLE), 1.0)
	else:
		beat = fposmod(sense.climb_phase / TAU, 1.0)
	if sense.delta <= 0.0:
		return
	# There can be several pictures to one step of the game
	_unmoved += sense.delta
	var gone := wrapf(beat - before, -0.5, 0.5)
	if gone != 0.0:
		_beats = lerpf(_beats, clampf(gone / _unmoved, 0.02, 1.6), 1.0 - exp(-_unmoved * 5.0))
		_unmoved = 0.0
	var moves := sense.speed > MOVES_FROM and _unmoved < 0.09
	# The speed comes in pulses: this is about their middle
	_pace = lerpf(_pace, sense.speed, 1.0 - exp(-sense.delta * 2.5))
	if moves:
		_still = 0.0
		var course := Vector3.FORWARD if _on_ice else sense.local_velocity / maxf(sense.speed, 0.001)
		course.y = 0.0
		_course = _course.lerp(course, 1.0 - exp(-sense.delta * 7.0))
	else:
		_still += sense.delta
	_going = move_toward(_going, 1.0 if moves else 0.0, sense.delta * 5.0)


## How much of the way is straight up the face: 1 up, -1 down
func _climbing() -> float:
	if _on_ice:
		return _going * (1.0 - _risen)
	return clampf(_course.dot(_uphill) / maxf(cos(_angle), 0.2), -1.0, 1.0) * _going


## Side-on, straight up or down: both feet with every pulse, one after the other,
## instead of a foot with each
func _side_steps() -> bool:
	return _into < 0.5 and absf(_course.dot(_uphill)) > absf(_course.dot(_across)) * 0.6


# =============================================================================
# WHOSE TURN IT IS
# =============================================================================

## How far through its turn a hand or foot is (0-1), below zero when it has none
func _turn_of(is_hand: bool, side: int) -> float:
	var middle := 0.0
	var width := 0.22
	var at := beat
	if is_hand:
		middle = 0.0 if side == _axe_side else 0.5
	elif _side_steps():
		# The foot that leads goes first, the other one closes up to it
		var leads := (side == _uphill_side) == (_course.dot(_uphill) > 0.0)
		middle = 0.31 if leads else 0.70
		width = 0.38
		at = beat * 2.0
	else:
		middle = 0.25 if side != _axe_side else 0.75
		width = 0.22 if _into > 0.5 else 0.32
	var into_turn := fposmod(at - middle + width * 0.5, 1.0) / width
	return into_turn if into_turn < 1.0 else -1.0


## Seconds a turn lasts at the present pace. Someone who goes slowly does not
## move their hands slowly: they rest between two moves.
func _turn_seconds(sense: ClimberSense, is_hand: bool) -> float:
	var width := 0.22
	if not is_hand and _into < 0.5:
		width = 0.19 if _side_steps() else 0.32
	var slowest := 0.62 + 0.25 * sense.fatigue + (0.25 * sense.numb_hands if is_hand else 0.0)
	# Over the edge the body goes faster than anyone climbs: no hurry there
	return clampf(width / maxf(_beats, 0.02), 0.48 if _on_ice else 0.28, slowest)


func _move_limbs(sense: ClimberSense) -> void:
	for i in 4:
		var is_hand := i >= 2
		var side := i % 2
		var hold := hands[side] if is_hand else feet[side]
		if hold.loose:
			continue
		if not hold.down:
			_fly(sense, hold, is_hand, side)
			continue
		hold.rested += sense.delta
		if _wants_to_move(sense, hold, is_hand, side):
			hold.down = false
			hold.progress = 0.0
			hold.seconds = _turn_seconds(sense, is_hand)


func _wants_to_move(sense: ClimberSense, hold: Hold, is_hand: bool, side: int) -> bool:
	if sense.delta <= 0.0:
		return false
	var other := hands[1 - side] if is_hand else feet[1 - side]
	var in_air := _count_in_air()
	var turn := _turn_of(is_hand, side)
	# Three points always still, unless the slope hurries them more than that allows
	var at_once := 1 if _into > 0.5 and _beats < 0.95 else 2
	if _still <= 0.0 and turn >= 0.0 and turn < 0.6 and hold.rested > 0.12 and in_air < at_once:
		if other.down or other.loose or other.progress > 0.8:
			return true
	# Pulled off its hold by a slope that goes faster than hands do
	if is_hand and hold.short_by > 0.18 and hold.rested > 0.3:
		return true
	if not other.down and not other.loose:
		return false
	# Not its turn: is it where it should not be?
	_find_place(sense, is_hand, side, 0.0)
	var off := sense.to_model(hold.here.at).distance_to(_spot.at)
	var turned := (sense.place_inverse.basis * Basis(hold.here.turn)).get_rotation_quaternion().angle_to(_spot.turn)
	off += maxf(turned - 0.25, 0.0) * 0.18
	if is_hand:
		off *= 0.85
	if off > LEFT_BEHIND:
		return true
	if is_hand and hold.rested > 0.3 and hold.short_by > (0.03 if in_air == 0 else 0.09):
		return true
	return _still > 0.35 and in_air == 0 and off > OUT_OF_PLACE


func _count_in_air() -> int:
	var count := 0
	for side in 2:
		if not feet[side].down:
			count += 1
		if not hands[side].down and not hands[side].loose:
			count += 1
	return count


## On the way: aim at where the limb will be needed, until it is driven in
func _fly(sense: ClimberSense, hold: Hold, is_hand: bool, side: int) -> void:
	hold.progress += sense.delta / hold.seconds
	if hold.progress < 0.72 or sense.jumped:
		var left := maxf(1.0 - hold.progress, 0.0) * hold.seconds * _pace
		# Down in the middle of its way past the body
		var cycle := ICE_CYCLE if _on_ice else CYCLE * (0.5 if not is_hand and _side_steps() else 1.0)
		var stays := (cycle - hold.seconds * _pace) * 0.5
		var far := (left + maxf(stays, 0.0)) * _going
		if not is_hand:
			# Going up, a step higher rather than a leg left behind
			far += 0.06 * maxf(_climbing(), 0.0) * _into
		_find_place(sense, is_hand, side, far)
		_to_world(sense, _spot, hold.next)
	if hold.progress >= 1.0:
		hold.down = true
		hold.rested = 0.0
		hold.here.copy(hold.next)
		# On the ice GearAudioManager plays the axe and the points
		if not is_hand and not _on_ice and planted.is_valid():
			planted.call(side)


func _to_world(sense: ClimberSense, from: Spot, to: Spot) -> void:
	var turn := sense.place.basis.get_rotation_quaternion()
	to.at = sense.to_world(from.at)
	to.turn = turn * from.turn
	to.out = turn * from.out
	to.clear = from.clear
	to.grip = from.grip


## Everything where it belongs, as if the climber had always been here
func _place_all(sense: ClimberSense) -> void:
	_placed = true
	_passing = 1.0
	_pace = sense.speed
	if sense.jumped:
		_axe_side = _uphill_side if _into < 0.5 else _axe_side
		_course = sense.local_velocity / maxf(sense.speed, 0.001)
		_course.y = 0.0
	for i in 4:
		var side := i % 2
		var hold := hands[side] if i >= 2 else feet[side]
		hold.down = true
		hold.rested = 1.0
		_find_place(sense, i >= 2, side, 0.0)
		_to_world(sense, _spot, hold.here)
		hold.next.copy(hold.here)
		hold.loose = i >= 2 and _is_loose(sense, side)


## Coming from something else: the feet stay where they are and are brought into
## place one by one, the hands go straight to the snow
func _take_over(sense: ClimberSense, shown: ClimberPose) -> void:
	_place_all(sense)
	for side in 2:
		var foot := shown.feet[side]
		var ground := sense.ground_at(foot.at)
		if absf(foot.at.y - ground) < 0.12 and foot.at.distance_to(sense.to_model(feet[side].here.at)) < LEFT_BEHIND:
			feet[side].here.at = sense.to_world(foot.at)
			feet[side].here.turn = sense.place.basis.get_rotation_quaternion() * foot.turn
			feet[side].here.out = sense.place.basis * _normal
		var hand := hands[side]
		var fist := model.rig.fist(side)
		hand.here.at = sense.to_world(fist.origin)
		hand.here.turn = sense.place.basis.get_rotation_quaternion() * fist.basis.get_rotation_quaternion()
		hand.here.grip = 0.0
		hand.now.copy(hand.here)
		if not hand.loose:
			hand.down = false
			hand.progress = 0.15
			hand.seconds = 0.55
	_hips = shown.hips_at
	_belt = shown.hips_at


# =============================================================================
# WHERE A HAND OR FOOT GOES
# =============================================================================

## Into _spot, in the model's space, for a climber who is `far` metres further on
func _find_place(sense: ClimberSense, is_hand: bool, side: int, far: float) -> void:
	if _on_ice:
		_find_place_on_ice(sense, is_hand, side, far)
		return
	var lead := _course * far
	if not is_hand:
		_find_foothold(sense, side, lead)
	elif sense.has_axe and side == _axe_side:
		_find_axe_place(sense, side, lead)
	else:
		_find_handhold(sense, side, lead)


func _find_foothold(sense: ClimberSense, side: int, lead: Vector3) -> void:
	var s := ClimberPose.SIDE[side]
	# Side-on: one foot above the other, flat on their points as far as an ankle
	# gives, the uphill edge in the snow. Toes a little down the slope.
	var above := s * clampf(_uphill.x * 3.0, -1.0, 1.0)
	var side_at := _base + lead + _uphill * (HALF_STEP * above) + Vector3(0.0, 0.0, 0.045 * above)
	var points := _into * (1.0 - _risen)
	var facing_at := _base + lead + _across * (HALF_STANCE * s) + _uphill * (TOE_REACH * 0.62 * points)
	var at := side_at.lerp(facing_at, _into)
	at.y = sense.ground_at(at)
	var normal := sense.normal_at(at)
	var flat := Quaternion.IDENTITY.slerp(Quaternion(Vector3.UP, normal), 0.62)
	var toes_down := (0.16 if above > 0.0 else 0.34) * signf(_uphill.x)
	var side_turn := flat * Quaternion(Vector3.UP, toes_down)
	# Facing it: straight in, heels a little low; flat again on the top of it
	var heading := atan2(-_uphill.x, -_uphill.z) - 0.10 * s
	var toes_up := 0.08 + 0.22 * (1.0 - ramp(0.70, 0.95, _angle))
	var facing_turn := Quaternion(Vector3.UP, heading) * Quaternion(Vector3.RIGHT, toes_up)
	facing_turn = facing_turn.slerp(flat * Quaternion(Vector3.UP, heading), _risen)
	_spot.turn = side_turn.slerp(facing_turn, _into)
	_spot.at = at + _spot.turn * Vector3(0.0, 0.0, TOE_REACH * points) - normal * 0.012 * (1.0 - points)
	_spot.out = normal.lerp(_spot.turn * Vector3(0.0, 0.30, 1.0), points).normalized()
	_spot.clear = lerpf(0.085, 0.10 if sense.footwear == GameEnums.Footwear.CRAMPONS else 0.17, points)
	_spot.grip = 0.0


## The axe: side-on a stick to lean on, in the uphill hand. Facing in, its shaft
## goes into the snow like a stake, or on steeper ground its pick, pushed in at
## the height of the chest.
func _find_axe_place(sense: ClimberSense, side: int, lead: Vector3) -> void:
	var s := ClimberPose.SIDE[side]
	var length := model.axe_length
	# Going down it is planted low, or it would soon be up at the shoulder
	var ahead := 0.7 + 0.45 * maxf(-_climbing(), 0.0)
	var side_hand := _base + lead * ahead + _uphill * 0.37 + Vector3(0.0, 0.70, -0.10)
	var shaft := (Vector3.UP + _normal * 0.12).normalized()
	var ground := sense.ground_at(side_hand)
	side_hand.y = ground + clampf(side_hand.y - ground, length * 0.45, length - 0.07)
	_spot.clear = lerpf((length - side_hand.y + ground) * 0.75, 0.13 if _daggers else length * 0.38, _into) + 0.04
	var side_turn := ClimberPose.hand_turn(side, Vector3(0.0, 0.0, -1.0), -shaft)

	var reach := lerpf(0.02, 0.16, ramp(0.80, 1.08, _angle))
	var at := _base + lead + _uphill * ((_shoulders_at + reach) * cos(_angle)) + _across * (HALF_GRASP * s)
	at.y = sense.ground_at(at)
	var facing_turn: Quaternion
	if _daggers:
		at += _normal * 0.095
		facing_turn = ClimberPose.hand_turn(side, _along - _normal * 0.22, -_normal)
		shaft = _normal
	else:
		# Pushed down on, so lower than a hand that only holds
		at = _base + lead + _uphill * ((_shoulders_at - 0.14) * cos(_angle)) + _across * (HALF_GRASP * 1.15 * s)
		at.y = sense.ground_at(at)
		shaft = (_normal * 0.35 + Vector3.UP * 0.65).normalized()
		at += shaft * length * 0.54
		facing_turn = ClimberPose.hand_turn(side, _along, -shaft)
	_spot.at = side_hand.lerp(at, _into)
	_spot.turn = side_turn.slerp(facing_turn, _into)
	_spot.out = shaft
	_spot.grip = DAGGER_GRIP * _into if _daggers else 0.0


## A bare hand: the fingers dug in, the palm on the snow
func _find_handhold(sense: ClimberSense, side: int, lead: Vector3) -> void:
	var s := ClimberPose.SIDE[side]
	var reach := lerpf(-0.02, 0.10, ramp(0.80, 1.08, _angle))
	var at := _base + lead + _uphill * ((_shoulders_at + reach) * cos(_angle)) + _across * (HALF_GRASP * s)
	at.y = sense.ground_at(at)
	_spot.at = at + _normal * 0.012
	_spot.turn = ClimberPose.hand_turn(side, _across * -s + _along * 0.25, _along - _normal * 0.40)
	_spot.out = _normal
	_spot.clear = 0.07
	_spot.grip = 0.0


# =============================================================================
# THE AXE FROM HAND TO HAND
# =============================================================================

## Side-on, and on top of the face, a hand that has nothing to hold is in the air
func _is_loose(sense: ClimberSense, side: int) -> bool:
	if _into >= 0.5:
		return _risen > 0.35
	return not (sense.has_axe and side == _axe_side)


## Side-on the axe belongs in the uphill hand
func _choose_axe_hand(sense: ClimberSense) -> void:
	if _passing >= 1.0 and sense.has_axe and _into < 0.5 and _axe_side != _uphill_side and absf(_uphill.x) > 0.7:
		_passing = 0.0
	if _passing < 1.0:
		var before := _passing
		_passing = minf(_passing + sense.delta / PASS_TIME, 1.0)
		if before < 0.5 and _passing >= 0.5:
			_axe_side = 1 - _axe_side
	for side in 2:
		var hand := hands[side]
		var loose := _is_loose(sense, side) or _passing < (0.5 if side != _axe_side else 0.62)
		if hand.loose and not loose:
			hand.down = false
			hand.progress = 0.2
			hand.seconds = 0.55
		elif loose and not hand.loose and not hand.down:
			# Called off on its way: on from where it has got to
			hand.here.copy(hand.now)
			hand.down = true
		hand.loose = loose


## A hand in the air: out for balance on the downhill side, or at the belt where
## the axe changes hands
func _pose_loose_hand(sense: ClimberSense, side: int) -> void:
	var s := ClimberPose.SIDE[side]
	var sway := 0.05 * sin(TAU * beat * 2.0) * _going
	var at := _belt + Vector3(s * (0.42 + 0.10 * sense.unsteady), 0.03 + 0.08 * sense.unsteady, -0.16 + sway)
	var turn := ClimberPose.hand_turn(side, Vector3(-s * 0.35, 0.25, -1.0), Vector3(s * 0.75, -0.55, -0.35))
	if _risen > 0.35 and sense.has_axe and side == _axe_side:
		# Up on the snow again: the axe hangs like a stick
		at = _belt + Vector3(s * 0.30, -0.08, -0.06)
		turn = Quaternion(Vector3.UP, 0.15)
	if _passing < 1.0:
		var meet := ramp(0.0, 0.42, _passing) * (1.0 - ramp(0.55, 0.95, _passing))
		var from := 1.0 if side == _axe_side else -1.0
		at = at.lerp(_belt + Vector3(s * 0.035, 0.16 + 0.035 * from, -0.33), meet)
		turn = turn.slerp(ClimberPose.hand_turn(side, Vector3(-s * 0.3, 0.1, -1.0), Vector3(-s * 0.6, -0.8, 0.0)), meet)
	var hand := hands[side].here
	var quick := 1.0 if sense.jumped else 1.0 - exp(-sense.delta * 11.0)
	hand.at = hand.at.lerp(sense.to_world(at), quick)
	hand.turn = hand.turn.slerp(sense.place.basis.get_rotation_quaternion() * turn, quick)
	hand.out = Vector3.UP
	hand.clear = 0.02
	hand.grip = lerpf(hand.grip, 0.0, quick)


# =============================================================================
# POSING
# =============================================================================

func _pose_feet(sense: ClimberSense, out: ClimberPose) -> void:
	var to_model := sense.place_inverse
	var turn_back := to_model.basis.get_rotation_quaternion()
	for side in 2:
		var hold := feet[side]
		var foot := out.feet[side]
		var at := hold.here.at
		var turn := hold.here.turn
		var pitch := 0.10 * _into * ramp(0.0, 0.30, hold.rested)
		if not hold.down:
			var t := hold.progress
			at = at.lerp(hold.next.at, ramp(0.10, 0.76, t))
			turn = turn.slerp(hold.next.turn, ramp(0.15, 0.75, t))
			var high := lerpf(hold.here.clear, hold.next.clear, ramp(0.2, 0.7, t)) * _off_the_snow(t)
			at += hold.here.out.slerp(hold.next.out, ramp(0.1, 0.7, t)) * high
			pitch = -0.30 * _into * sin(PI * clampf(t * 1.15, 0.0, 1.0))
		foot.turn = turn_back * turn
		foot.at = to_model * at
		# About the toes: they are what is in the snow
		var toe := foot.at + foot.turn * Vector3(0.0, 0.0, -TOE_REACH)
		foot.turn = foot.turn * Quaternion(Vector3.RIGHT, pitch)
		foot.at = foot.at.lerp(toe - foot.turn * Vector3(0.0, 0.0, -TOE_REACH), _into)
		foot.knee = (_uphill * lerpf(1.0, 0.7, ramp(1.05, 1.4, _angle)) + Vector3(0.0, 0.35, 0.0) \
				+ _across * (ClimberPose.SIDE[side] * lerpf(0.25, 0.60, ramp(0.85, 1.2, _angle)))) * _into
		foot.knee += (foot.turn * Vector3(0.10 * ClimberPose.SIDE[side], 0.35, -1.0) + Vector3(0.0, 0.0, -0.8)) * (1.0 - _into)


## How far off the snow something on its way is: out, back a little further, and
## in with a blow
static func _off_the_snow(t: float) -> float:
	var blow := clampf((t - 0.74) / 0.26, 0.0, 1.0)
	return ramp(0.0, 0.22, t) * (0.75 + 0.25 * ramp(0.45, 0.74, t)) * (1.0 - blow * blow)


## Facing in: the hips over the feet, as (level metres toward the slope, height)
func _hips_facing_in() -> Vector2:
	var steep := ramp(0.78, 1.08, _angle)
	var hips := Vector2(lerpf(0.11, 0.04, steep), lerpf(0.76, 0.83, steep))
	if _on_ice:
		# Off a wall that stands upright; bent double over the edge at its top
		hips = hips.lerp(Vector2(-0.13, 0.85), ramp(1.10, 1.55, _angle))
		hips = hips.lerp(Vector2(0.10, 0.64), ramp(0.80, 0.35, _angle))
	return hips.lerp(Vector2(0.0, 0.94), _risen)


## Facing in: how far the back leans toward the slope (radians)
func _lean_facing_in() -> float:
	var lean := lerpf(0.63, 0.24, clampf((_angle - 0.78) / 0.30, 0.0, 1.2))
	if _on_ice:
		lean = lerpf(lean, 0.03, ramp(1.10, 1.55, _angle))
		lean = lerpf(lean, 1.12, ramp(0.80, 0.35, _angle))
	return lerpf(lean, 0.20, _risen)


func _pose_body(sense: ClimberSense, out: ClimberPose) -> void:
	var soon := 1.0 if sense.jumped else 1.0 - exp(-sense.delta * 7.0)
	var up := _climbing()
	var breath := sin(sense.clock * (1.6 + 2.0 * sense.fatigue + 0.8 * _going))
	var facing := _hips_facing_in()

	# The weight goes over the foot that stands while the other one moves
	var weight := 0.0
	var tilt := 0.0
	for side in 2:
		if not feet[side].down:
			weight -= ClimberPose.SIDE[side] * sin(PI * clampf(feet[side].progress, 0.0, 1.0))
	tilt = clampf((out.feet[LEFT].at.y - out.feet[RIGHT].at.y) * 0.45, -0.22, 0.22)
	_weight = lerpf(_weight, weight, soon)
	_tilt = lerpf(_tilt, -tilt, soon)

	var side_hips := _base + _uphill * 0.015 + Vector3(0.0, 0.845 - 0.06 * ramp(0.5, 0.8, _angle), 0.0)
	var facing_hips := _base + _uphill * facing.x + Vector3(0.0, facing.y, 0.0)
	var hips := side_hips.lerp(facing_hips, _into)
	hips += _across * (0.055 * _weight * _into) + Vector3(0.045 * _weight * (1.0 - _into), 0.0, 0.0)
	var feet_y := (out.feet[LEFT].at.y + out.feet[RIGHT].at.y) * 0.5
	hips.y += clampf(feet_y - _base.y, -0.15, 0.15) * 0.5 - 0.03 * sense.fatigue - 0.03 * sense.unsteady
	hips.y += 0.004 * breath
	hips += Vector3(wander(sense.clock * 1.3, 7.0), 0.0, 0.5 * wander(sense.clock * 1.1, 8.0)) * (0.045 * sense.unsteady)
	if _on_ice:
		# On their knees on the edge, not on their heels
		hips.y = maxf(hips.y, maxf(out.feet[LEFT].at.y, out.feet[RIGHT].at.y) + 0.64)

	# Side-on: turned a little down the slope, where they are going
	var down_side := -signf(_uphill.x)
	var lean := lerpf(0.17 + 0.10 * sense.fatigue - 0.05 * up, _lean_facing_in() + 0.05 * sense.fatigue, _into)
	var open_up := -down_side * (0.16 + 0.14 * maxf(-up, 0.0)) * (1.0 - _into)
	_pose_back(sense, out, lean, open_up, soon, breath)

	out.hips_at = hips
	_reach_for_holds(sense, out)
	if _on_ice:
		out.hips_at = _clear_of_the_wall(out.hips_at, 0.27)
	_hips = out.hips_at if sense.jumped else _hips.lerp(out.hips_at, 1.0 - exp(-sense.delta * 9.0))
	out.hips_at = _hips
	out.hips_at.y = _within_step(sense, out)
	_belt = out.hips_at
	_pose_head(sense, out, up)
	out.shrug = 0.06 + 0.05 * breath * (0.5 + sense.fatigue) + 0.12 * _into


## The height the hips can have: no higher than both feet reach, and sinking in
## good time toward a foothold that is still being reached for
func _within_step(sense: ClimberSense, out: ClimberPose) -> float:
	var high := out.hips_at.y
	# Asked from higher up, or it would only ever say where they are
	out.hips_at.y += 0.3
	var highest := _within_reach_of(sense, out, false)
	for side in 2:
		if not feet[side].down:
			highest = lerpf(highest, _within_reach_of(sense, out, true), ramp(0.0, 0.85, feet[side].progress))
			break
	return _lower_of(high, highest)


## The same for the feet where they are, or where those in the air will come down
func _within_reach_of(sense: ClimberSense, out: ClimberPose, soon: bool) -> float:
	var turn_back := sense.place_inverse.basis.get_rotation_quaternion()
	for side in 2:
		var foot := out.feet[side]
		var hold := feet[side]
		var spot := hold.next if soon and not hold.down else hold.here
		_kept_at[side] = foot.at
		_kept_turn[side] = foot.turn
		foot.at = sense.to_model(spot.at)
		foot.turn = turn_back * spot.turn
	var highest := model.rig.reachable_hips(out)
	for side in 2:
		out.feet[side].at = _kept_at[side]
		out.feet[side].turn = _kept_turn[side]
	return highest


## The lower of two heights, without a corner where they cross
static func _lower_of(a: float, b: float) -> float:
	const SOFT := 0.06
	var h := clampf(0.5 + 0.5 * (b - a) / SOFT, 0.0, 1.0)
	return lerpf(b, a, h) - SOFT * h * (1.0 - h)


func _pose_back(sense: ClimberSense, out: ClimberPose, lean: float, open_up: float, soon: float, breath: float) -> void:
	# The shoulders follow the hands: up with the higher one, round to the further
	var left := _model_at(sense, hands[LEFT])
	var right := _model_at(sense, hands[RIGHT])
	var tilt := clampf((right.y - left.y) * 0.32, -0.16, 0.16) * _into
	var turning := clampf((left.z - right.z) * -0.45, -0.20, 0.20) * _into
	_shoulder_tilt = lerpf(_shoulder_tilt, tilt, soon)
	_shoulder_turn = lerpf(_shoulder_turn, turning, soon)
	var yaw := lerpf(0.0, atan2(-_uphill.x, -_uphill.z), _into)
	out.hips = ClimberPose.turned(-lean * 0.50, yaw + open_up * 0.6, _tilt * 0.55 - 0.05 * _weight)
	out.spine = ClimberPose.turned(-lean * 0.38, open_up * 0.5 + _shoulder_turn * 0.4, -_tilt * 0.45 + _shoulder_tilt * 0.4)
	out.chest = ClimberPose.turned(-lean * 0.12 + 0.012 * breath, _shoulder_turn * 0.6, _shoulder_tilt * 0.6)


func _model_at(sense: ClimberSense, hold: Hold) -> Vector3:
	if hold.down or hold.loose:
		return sense.to_model(hold.here.at)
	return sense.to_model(hold.here.at.lerp(hold.next.at, ramp(0.1, 0.76, hold.progress)))


## Where the shoulder joint is, with the back as it is posed
static func _shoulder(out: ClimberPose, side: int) -> Vector3:
	var ribs := out.hips * out.spine
	return out.hips_at + out.hips * Vector3(0.0, LOW_BACK, 0.0) \
			+ out.hips * Quaternion.IDENTITY.slerp(out.spine, 0.5) * Vector3(0.0, MID_BACK, 0.0) \
			+ ribs * Vector3(0.0, HIGH_BACK, 0.0) \
			+ ribs * out.chest * Vector3(ClimberPose.SIDE[side] * ClimberRig.SHOULDER.x, 0.115, 0.0)


static func _wrist(hand: ClimberPose.Hand, side: int) -> Vector3:
	return hand.at - hand.turn * Vector3(-ClimberPose.SIDE[side] * ClimberRig.FIST.x, -ClimberRig.FIST.y, 0.0)


## Which way the elbow points: back on a hanging arm, and turned along with the
## arm wherever it goes, so down when it reaches ahead; when it reaches up, out
## and down, or just down beside a slope. It never flips over.
func _elbow_side(out: ClimberPose, side: int, hand: ClimberPose.Hand) -> Vector3:
	var s := ClimberPose.SIDE[side]
	var chest := out.hips * out.spine * out.chest
	var arm := (chest.inverse() * (_wrist(hand, side) - _shoulder(out, side))).normalized()
	var reaching := Vector3(s * 0.10, -0.85, 0.50).lerp(Vector3(s * 0.85, -0.50, 0.10), _into)
	var high := ramp(-0.45, 0.25, arm.y)
	if arm.length_squared() < 0.5 or high >= 1.0:
		return chest * reaching
	return chest * (Quaternion(Vector3.DOWN, arm) * Vector3(s * 0.50, 0.0, 1.0)).lerp(reaching, high)


## The arms are only so long: closer to the snow when a hold is out of reach
func _reach_for_holds(sense: ClimberSense, out: ClimberPose) -> void:
	var pull := Vector3.ZERO
	for side in 2:
		var hand := hands[side]
		if hand.loose:
			continue
		var s := ClimberPose.SIDE[side]
		var turn := sense.place_inverse.basis.get_rotation_quaternion() * hand.here.turn
		var wrist := _model_at(sense, hand) - turn * Vector3(-s * ClimberRig.FIST.x, -ClimberRig.FIST.y, 0.0)
		var far := wrist - _shoulder(out, side)
		var short_by := far.length() - ARM
		if short_by > 0.0:
			pull += far.normalized() * minf(short_by, 0.25) * (1.0 if hand.down else 1.0 - 0.6 * sin(PI * hand.progress))
	_pull = pull if sense.jumped else _pull.lerp(pull, 1.0 - exp(-sense.delta * 8.0))
	out.hips_at += _pull * 0.75


## Down past the hip at the next foothold, up to where the axe will go, along
## the way across; hanging still, at the snow and now and then down
func _pose_head(sense: ClimberSense, out: ClimberPose, up: float) -> void:
	var down := maxf(-up, 0.0)
	var foot_side := RIGHT if fposmod(beat + (0.0 if _axe_side == RIGHT else 0.5), 1.0) > 0.42 else LEFT
	var s := ClimberPose.SIDE[foot_side]
	var facing := Vector2(-0.12, 0.0)
	facing += Vector2(-0.72, -0.75 * s) * down
	facing += Vector2(0.45, -0.10 * ClimberPose.SIDE[_axe_side]) * maxf(up, 0.0)
	facing.y += -0.75 * _course.dot(_across) * _going
	var side_on := Vector2(-0.32 - 0.18 * down, -(-signf(_uphill.x)) * (0.25 + 0.55 * down))
	var idle := ramp(0.8, 2.5, _still)
	if idle > 0.0:
		var glance := ramp(0.30, 0.55, wander(sense.clock * 0.5, 3.0)) * idle
		var where := signf(wander(sense.clock * 0.11, 5.0) + 0.01)
		facing = facing.lerp(Vector2(-0.80, -0.85 * where), glance)
		facing += Vector2(0.10 * wander(sense.clock * 0.7, 1.0) - 0.25 * sense.fatigue, 0.35 * wander(sense.clock * 0.4, 2.0)) * idle
		side_on.y += 0.5 * wander(sense.clock * 0.4, 2.0) * idle
	var target := side_on.lerp(facing, _into)
	_gaze = target if sense.jumped else _gaze.lerp(target, 1.0 - exp(-sense.delta * 4.0))
	var yaw := lerpf(0.0, atan2(-_uphill.x, -_uphill.z), _into)
	var looks := ClimberPose.turned(_gaze.x, _gaze.y + yaw)
	var chest := out.hips * out.spine * out.chest
	var turn := chest.inverse() * looks
	# A neck turns so far and no further
	var angle := turn.get_angle()
	angle = minf(angle, TAU - angle)
	if angle > 1.25:
		turn = Quaternion.IDENTITY.slerp(turn, 1.25 / angle)
	out.neck = Quaternion.IDENTITY.slerp(turn, 0.45)
	out.head = out.neck.inverse() * turn


func _pose_hands(sense: ClimberSense, out: ClimberPose) -> void:
	var turn_back := sense.place_inverse.basis.get_rotation_quaternion()
	var elbows_follow := 1.0 if sense.jumped else 1.0 - exp(-sense.delta * 9.0)
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var hold := hands[side]
		var hand := out.hands[side]
		var has_axe := sense.has_axe and side == _axe_side
		if hold.loose:
			_pose_loose_hand(sense, side)
		var at := hold.here.at
		var turn := hold.here.turn
		var grip := hold.here.grip
		hand.curl = 1.0 if has_axe else (0.40 if hold.loose else 0.30)
		if not hold.down and not hold.loose:
			var t := hold.progress
			var go := ramp(0.12, 0.76, t)
			at = at.lerp(hold.next.at, go)
			turn = turn.slerp(hold.next.turn, go)
			grip = lerpf(grip, hold.next.grip, go)
			at += hold.here.out.slerp(hold.next.out, go) * lerpf(hold.here.clear, hold.next.clear, go) * _off_the_snow(t)
			# Round the shoulder, not through it
			if has_axe and not _on_ice:
				at += sense.place.basis * _across * (0.05 * s * _into * sin(PI * clampf(t, 0.0, 1.0)))
			# Swung from the wrist and elbow: the head goes back furthest
			if grip > DAGGER_GRIP * 2.0:
				turn = turn * Quaternion(Vector3.RIGHT, 0.95 * ramp(0.30, 0.68, t) * _off_the_snow(t))
		hold.now.at = at
		hold.now.turn = turn
		hold.now.grip = grip
		hand.at = sense.to_model(at)
		hand.turn = turn_back * turn
		hand.fixed = 1.0
		# Past the shoulder at an arm's width, not through it: round the front
		var from_shoulder := _wrist(hand, side) - _shoulder(out, side)
		var room := 0.21 if hold.down else lerpf(0.21, 0.27, _off_the_snow(hold.progress))
		var inside := room - from_shoulder.length()
		if inside > 0.0:
			var ahead := out.hips * out.spine * out.chest * Vector3(0.0, 0.0, -inside)
			hand.at += (from_shoulder + ahead).normalized() * room - from_shoulder
		hold.short_by = from_shoulder.length() - ARM
		_elbows[side] = _elbows[side].lerp(_elbow_side(out, side, hand), elbows_follow)
		hand.elbow = _elbows[side]
		if has_axe:
			hand.holds = &"axe"
			hand.held_as = _held_by(grip)


## The axe in the hand, so far down its shaft (m); on top of its head at 0
static func _held_by(grip: float) -> Transform3D:
	var held := Transform3D(ROUND_THE_SHAFT, Vector3(0.0, 0.0, -maxf(grip, DAGGER_GRIP)))
	return held if grip >= DAGGER_GRIP else ClimberProps.AXE_BY_HEAD.interpolate_with(held, grip / DAGGER_GRIP)


# =============================================================================
# THE WALL OF A CREVASSE
# =============================================================================

## Where the wall is, and how far up it the climber's feet are: at the height
## CrevasseSystem has them, or on its edge if that is lower
func _read_wall(sense: ClimberSense, at_once: bool) -> void:
	_uphill = Vector3.FORWARD
	_across = Vector3.RIGHT
	_into = 1.0
	_uphill_side = _axe_side
	_risen = lerpf(ramp(0.87, 0.99, sense.amount), clampf((sense.amount - 0.87) / 0.12, 0.0, 1.0), 0.5)
	if _wall.size() != WALL_POINTS:
		_wall.resize(WALL_POINTS)
	var terrain := sense.player.terrain_service
	var is_there := is_instance_valid(terrain) and terrain.has_terrain_at(sense.place.origin)
	var edge := 0.0
	for i in WALL_POINTS:
		var ahead := i * WALL_STEP - WALL_BEHIND
		# No mountain (a picture): a wall in front of the climber, without an end
		var up := sense.ground_at(Vector3(0.0, 0.0, -ahead)) if is_there else (ahead - 0.44) * 8.0
		_wall[i] = Vector2(ahead, up)
		if i >= 2 and up - _wall[i - 2].y > WALL_STEP * 2.0:
			edge = ahead
	var feet := edge
	for i in WALL_POINTS:
		if _wall[i].y >= 0.0:
			feet = _wall[i].x
			if i > 0:
				feet -= WALL_STEP * _wall[i].y / maxf(_wall[i].y - _wall[i - 1].y, 0.001)
			break
	feet = maxf(minf(feet, edge), 0.0)
	_wall_feet = feet if at_once else lerpf(_wall_feet, feet, 1.0 - exp(-sense.delta * 6.0))
	var low := _up_the_wall(0.0)
	var high := _up_the_wall(1.1)
	_angle = clampf(atan2(high.y - low.y, high.x - low.x), 0.0, 1.53)
	_base = Vector3(0.0, low.y, -low.x)
	_normal = Vector3(0.0, cos(_angle), sin(_angle))
	_along = Vector3(0.0, sin(_angle), -cos(_angle))
	_find_shoulders()


## The place `far` metres up the wall from the feet, over its edge too, as metres
## ahead of the climber and height
func _up_the_wall(far: float) -> Vector2:
	var at := (_wall_feet + WALL_BEHIND) / WALL_STEP
	var i := clampi(floori(at), 0, WALL_POINTS - 2)
	var here := _wall[i].lerp(_wall[i + 1], clampf(at - i, 0.0, 1.0))
	var onward := 1 if far >= 0.0 else -1
	var left := absf(far)
	var next := i + 1 if onward > 0 else i
	while next >= 0 and next < WALL_POINTS:
		var to_next := _wall[next] - here
		var length := to_next.length()
		if length >= left and length > 0.0:
			return here + to_next * (left / length)
		left -= length
		here = _wall[next]
		next += onward
	return here


## Away from the wall there
func _off_the_wall(far: float) -> Vector3:
	var along := (_up_the_wall(far + 0.10) - _up_the_wall(far - 0.10)).normalized()
	return Vector3(0.0, along.x, along.y)


## A place at least so far (m) from the wall and its edge
func _clear_of_the_wall(at: Vector3, distance: float) -> Vector3:
	var least := INF
	var away := Vector3.UP
	var point := Vector2(-at.z, at.y)
	for i in WALL_POINTS - 1:
		var from := _wall[i]
		if absf(from.x - point.x) > 1.2:
			continue
		var along := _wall[i + 1] - from
		var nearest := from + along * clampf((point - from).dot(along) / along.length_squared(), 0.0, 1.0)
		var off := point - nearest
		# Under the snow: out the same way, but further
		var inside := off.x * along.y - off.y * along.x > 0.0
		var gap := -off.length() if inside else off.length()
		if absf(gap) < absf(least):
			least = gap
			var normal := Vector2(-along.y, along.x).normalized()
			if off.length_squared() > 0.0001:
				normal = off.normalized() * (-1.0 if inside else 1.0)
			away = Vector3(0.0, normal.y, -normal.x)
	return at + away * maxf(distance - least, 0.0) if least < distance else at


func _find_place_on_ice(sense: ClimberSense, is_hand: bool, side: int, far: float) -> void:
	var s := ClimberPose.SIDE[side]
	var in_ice := ramp(0.45, 0.85, _angle)
	if not is_hand:
		var at := _up_the_wall(far + 0.10 * in_ice)
		var off := _off_the_wall(far + 0.10 * in_ice)
		var steep := acos(clampf(off.y, -1.0, 1.0))
		# Front points in the ice; flat on the snow once over the edge
		var points := ramp(0.45, 0.85, steep)
		var flat := Quaternion(Vector3.UP, off) if off.y > -0.9 else Quaternion.IDENTITY
		_spot.turn = Quaternion(Vector3.UP, -0.10 * s) * flat.slerp(Quaternion(Vector3.RIGHT, 0.06), points)
		_spot.at = Vector3(s * HALF_STANCE, at.y, -at.x) + _spot.turn * Vector3(0.0, 0.0, TOE_REACH * points)
		_spot.out = off.lerp(_spot.turn * Vector3(0.0, 0.25, 1.0), points).normalized()
		_spot.clear = lerpf(0.05, 0.15, points)
		_spot.grip = 0.0
		return
	var holds_axe := sense.has_axe and side == _axe_side
	var reach := _shoulders_at + far + lerpf(0.0, 0.26 if holds_axe else 0.14, in_ice)
	var place := _up_the_wall(reach)
	# Where the shoulders will be then: over the edge a hold can be too far off
	var hips := _hips_facing_in()
	var lean := _lean_facing_in()
	var belt := _clear_of_the_wall(_base + Vector3(0.0, hips.y, -hips.x), 0.27) + _along * far * 0.6
	var shoulders := Vector2(-belt.z + 0.465 * sin(lean), belt.y + 0.465 * cos(lean))
	for _i in 6:
		if place.distance_to(shoulders) < 0.52:
			break
		reach -= 0.08
		place = _up_the_wall(reach)
	var out := _off_the_wall(reach)
	_spot.at = Vector3(s * HALF_GRASP * 0.9, place.y, -place.x)
	_spot.out = out
	if holds_axe:
		# The pick goes in a shaft's length further up, over the edge if need be
		var grip := model.axe_length - SWING_GRIP
		var tip := _up_the_wall(reach + grip)
		var head := Vector3(_spot.at.x, tip.y, -tip.x) + _off_the_wall(reach + grip) * 0.10
		_spot.at += out * 0.095
		_spot.turn = ClimberPose.hand_turn(side, head - _spot.at, -out)
		_spot.clear = 0.20
		_spot.grip = grip
	else:
		var up := Vector3(0.0, out.z, -out.y)
		_spot.at += out * 0.02
		_spot.turn = ClimberPose.hand_turn(side, Vector3(-s, 0.0, 0.0) + up * 0.35, up - out * 0.35)
		_spot.clear = 0.08
		_spot.grip = 0.0
