class_name ClimberAvalanche
extends ClimberActivity
## Carried along by an avalanche, and buried in it.
##
## In the moving snow the climber is one more thing it carries: it throws them up
## and draws them down, rolls them over now and then, and they swim to stay on
## top. When it stops it sets like concrete, and what still moves is small.
##
## The snow has no surface of its own in the game while it moves, so the depth is
## shown against the ground: in it to the waist, to the chest, to the reaching
## hand.


# =============================================================================
# MEASURES
# =============================================================================

## A buried climber's node stands this much higher over the place of their soles
## than anywhere else (AvalancheSystem): the surface is `depth` less this above it
const BURIED_ORIGIN := 0.9

## How high the crown of the head is over the snow (y) at a depth of burial (x):
## free from the waist up, from the chest up, just under it
const CROWN_OVER_SNOW: Array[Vector2] = [Vector2(0.12, 0.90), Vector2(0.35, 0.44), Vector2(0.50, -0.03)]

## Deeper than this the snow leaves no room to move at all (metres)
const HELD_FAST := 1.0

## Seconds until the air is used up, without and with a hollow before the face
const AIR := 90.0
const AIR_WITH_POCKET := 210.0

## The middle of the body from the hips: it is rolled over about this
const MIDDLE := Vector3(0.0, 0.18, 0.0)


# =============================================================================
# STATE
# =============================================================================

## How the body lies, in the slope's frame: the turn of the hips and the place of
## the middle of the body
var _lie := Quaternion.IDENTITY
var _middle := Vector3(0.0, 1.1, 0.0)

## Metres under, evened out; how far the airbag and the hands before the face are
## up (0-1)
var _depth := 0.0
var _lifted := 0.0
var _cupped := 0.0

## Being rolled over: radians per second, and a count for the swimming arms
var _spin := Vector3.ZERO
var _stroke := 0.0

## For blending
var _paddling := ClimberPose.new()


# =============================================================================
# CONTRACT
# =============================================================================

func enter(sense: ClimberSense, shown: ClimberPose) -> void:
	_depth = maxf(sense.amount, 0.0)
	_spin = Vector3.ZERO
	if sense.jumped:
		_lie = _riding(sense)
		_middle = Vector3(0.0, _riding_height(sense), 0.0)
		_lifted = 1.0 if sense.is_set(ClimberSense.AIRBAG) else 0.0
		_cupped = 1.0 if sense.is_set(ClimberSense.AIR_POCKET) else 0.0
		return
	var frame := ClimberSliding.snow_under(sense).affine_inverse() * shown.figure
	_lie = (frame.basis.get_rotation_quaternion() * shown.hips).normalized()
	_middle = frame * shown.hips_at + _lie * MIDDLE


func ease_in(sense: ClimberSense, _before: ClimberSense.Activity) -> float:
	return 0.7 if sense.activity == ClimberSense.Activity.BURIED else 0.22


func pose(sense: ClimberSense, out: ClimberPose) -> void:
	var delta := sense.delta
	_depth = ClimberSliding.glide(_depth, maxf(sense.amount, 0.0), 5.0, delta)
	_lifted = ClimberSliding.glide(_lifted, 1.0 if sense.is_set(ClimberSense.AIRBAG) else 0.0, 4.0, delta)
	_cupped = ClimberSliding.glide(_cupped, 1.0 if sense.is_set(ClimberSense.AIR_POCKET) else 0.0, 5.0, delta)
	if sense.activity == ClimberSense.Activity.BURIED:
		_pose_buried(sense, out)
	else:
		_pose_carried(sense, out)


# =============================================================================
# CARRIED
# =============================================================================

func _pose_carried(sense: ClimberSense, out: ClimberPose) -> void:
	var delta := sense.delta
	var force := ramp(0.6, 9.0, sense.speed)
	_stroke += delta * lerpf(1.6, 5.2, force) * (1.0 + 0.35 * wander(sense.clock * 1.4, 5.0)) * (1.0 - 0.25 * sense.fatigue)
	_drift(sense, force)
	_middle = _middle.lerp(Vector3(0.10 * wander(sense.clock * 1.1, 8.0) * force, _riding_height(sense), 0.0),
			1.0 - exp(-delta * 5.0))

	# Bent and wrung by the snow round the legs
	var clock := sense.clock
	var wrung := wander(clock * 1.9, 3.0) * force
	var folds := wander(clock * 2.3, 6.0) * force
	out.spine = ClimberPose.turned(-0.16 + 0.26 * folds - 0.10 * _lifted, 0.34 * wrung, 0.26 * wander(clock * 1.7, 9.0) * force)
	out.chest = ClimberPose.turned(-0.02 + 0.12 * folds, 0.22 * wrung + 0.16 * sin(_stroke) * (1.0 - _lifted), 0.0)
	# The face is kept up and out of it
	out.neck = ClimberPose.turned(0.16 - 0.20 * folds - 0.22 * _lifted, -0.25 * wrung, 0.10 * wander(clock * 2.1, 2.0) * force)
	out.head = ClimberPose.turned(0.12 - 0.12 * _lifted, -0.25 * wrung + 0.20 * wander(clock * 1.3, 7.0), 0.0)
	out.pack = ClimberPose.turned(0.05 * wander(clock * 4.0, 1.0) * force, 0.0, 0.07 * wander(clock * 3.6, 4.0) * force)
	out.shrug = 0.55
	for side in 2:
		_dragged_leg(sense, out, side, force)
		_swimming_arm(sense, out, side, force)
	if _cupped > 0.0:
		_hand_before_face(out, ClimberPose.LEFT, _cupped, 0.0)
		_hand_up(out, ClimberPose.RIGHT, _cupped, 0.0)
	var slope := ClimberSliding.snow_under(sense)
	out.hips_at = ClimberSliding.HIPS
	out.figure = slope * Transform3D(Basis(_lie), _middle - _lie * (MIDDLE + ClimberSliding.HIPS))


## The middle of the body over the ground (metres): it surges up and is drawn
## down again. The balloon holds it at the top.
func _riding_height(sense: ClimberSense) -> float:
	var force := ramp(0.6, 9.0, sense.speed)
	var surge := 0.15 * wander(sense.clock * 2.6, 1.0) + 0.07 * wander(sense.clock * 5.1, 4.0)
	return lerpf(0.30, 0.38, _lifted) - 0.78 * minf(_depth, 1.3) + surge * force * (1.0 - 0.45 * _lifted)


## How the climber would like to ride: on the back, feet first, head up, heaved
## about by what is under them
func _riding(sense: ClimberSense) -> Quaternion:
	var force := ramp(0.6, 9.0, sense.speed) * (1.0 - 0.5 * _lifted)
	var clock := sense.clock
	return ClimberPose.turned(0.0, 0.75 * wander(clock * 1.0, 11.0) * force) \
			* ClimberPose.turned(0.62 + 0.16 * _lifted + 0.45 * wander(clock * 1.8, 12.0) * force, 0.0, 0.50 * wander(clock * 1.5, 13.0) * force)


## Every few seconds the snow has its way and rolls them right over; then they
## struggle back
func _drift(sense: ClimberSense, force: float) -> void:
	var delta := sense.delta
	var thrown := ramp(0.28, 0.62, wander(sense.clock * 1.25, 17.0)) * ramp(4.0, 9.0, sense.speed) * (1.0 - _lifted)
	var rate := 6.4 * thrown
	var wants := Vector3(-rate, 0.45 * rate * wander(sense.clock * 0.8, 21.0), 0.75 * rate * wander(sense.clock * 0.9, 25.0))
	_spin = _spin.lerp(wants, 1.0 - exp(-delta * 6.0))
	var angle := _spin.length() * delta
	if angle > 0.00001:
		_lie = (Quaternion(_spin.normalized(), angle) * _lie).normalized()
	var back := (1.0 - thrown) * lerpf(1.6, 3.2, 1.0 - force)
	_lie = _lie.slerp(_riding(sense), 1.0 - exp(-delta * back)).normalized()


func _dragged_leg(sense: ClimberSense, out: ClimberPose, side: int, force: float) -> void:
	var kick := sin(_stroke * 1.3 + PI * side) * 0.6 + 0.6 * wander(sense.clock * 2.2, 31.0 + 6.0 * side)
	ClimberSliding.swing_leg(out, side, 0.42 + 0.50 * kick * force + 0.25 * _lifted,
			0.22 + 0.16 * wander(sense.clock * 1.9, 41.0 + 3.0 * side) * force, 0.75 + 0.55 * kick * force, -0.35)


## Over the head and back through the snow, one arm and then the other. Under a
## balloon it is more of a paddling, to stay upright.
func _swimming_arm(sense: ClimberSense, out: ClimberPose, side: int, force: float) -> void:
	var beat := _stroke + PI * side + 0.5 * wander(sense.clock * 1.6, 51.0 + side)
	# Quick through the air, slow against the snow
	var swing := beat + 0.55 * sin(beat + 0.6)
	var spread := 0.50 + 0.22 * sin(beat * 0.5 + side) * force
	var elbow := 0.55 + 0.40 * sin(beat - 0.8)
	ClimberSliding.throw_arm(out, side, swing, spread, elbow, 0.25)
	if _lifted > 0.0:
		ClimberSliding.throw_arm(_paddling, side, 0.80 + 0.50 * sin(beat), 0.85, 0.75, 0.25)
		out.blend_hand(side, out.hands[side], _paddling.hands[side], _lifted)


# =============================================================================
# BURIED
# =============================================================================

func _pose_buried(sense: ClimberSense, out: ClimberPose) -> void:
	var under := ramp(0.36, 0.52, _depth)
	var held := ramp(0.85, HELD_FAST + 0.1, _depth)
	var air := AIR_WITH_POCKET if sense.is_set(ClimberSense.AIR_POCKET) else AIR
	# With the face free there is air enough, and only tiredness
	var fading := lerpf(0.25 * ramp(10.0, 60.0, sense.time), ramp(0.12, 0.95, sense.time / air), under)
	var fight := (1.0 - fading) * (1.0 - 0.88 * held) * lerpf(1.0, 0.42, under)
	fight *= 0.35 + 0.65 * ramp(-0.25, 0.35, wander(sense.clock * 1.3, 3.0))
	var clock := sense.clock
	var breath := sin(clock * lerpf(3.6, 2.2, fading)) * (1.0 - ramp(0.70, 1.0, fading))
	var pull := wander(clock * 3.1, 8.0) * fight

	# Curled up as the snow left them, the more so the deeper
	var curl := lerpf(0.35, 1.0, under)
	out.spine = ClimberPose.turned(-0.42 * curl + 0.10 * pull, 0.16 + 0.12 * wander(clock * 2.4, 5.0) * fight, 0.10)
	out.chest = ClimberPose.turned(-0.20 * curl + 0.05 * breath + 0.05 * pull, 0.10 * pull, 0.0)
	out.neck = ClimberPose.turned(lerpf(0.10, -0.16, under) + 0.06 * pull, 0.10 * wander(clock * 1.7, 6.0) * fight, 0.06)
	out.head = ClimberPose.turned(lerpf(0.10, -0.12, under), 0.10 + 0.30 * wander(clock * 1.2, 2.0) * fight, 0.05)
	out.shrug = 0.45 + 0.18 * breath
	for side in 2:
		var s := ClimberPose.SIDE[side]
		ClimberSliding.swing_leg(out, side, lerpf(0.70, 1.35, curl) + 0.12 * s + 0.05 * pull, 0.20,
				lerpf(1.05, 1.80, curl) + 0.20 * s, -0.30)

	# Down until the right amount of them shows. The surface is where the depth
	# says it is, whatever the ground under the node looks like.
	var lie := ClimberPose.turned(0.34, 0.12, 0.10 + 0.04 * pull)
	var surface := -sense.height if absf(sense.height) > 0.01 else _depth - BURIED_ORIGIN
	var crown := ClimberSliding.head_of(out, ClimberSliding.ribs_of(out, lie)).y + 0.12
	var hips_y := surface + _crown_over_snow(_depth) - crown + 0.02 * maxf(pull, 0.0)
	out.hips_at = ClimberSliding.HIPS
	out.figure = Transform3D(Basis(lie), Vector3(0.0, hips_y, 0.10) - lie * ClimberSliding.HIPS)
	_buried_arms(sense, out, under, held, fight, surface)


static func _crown_over_snow(depth: float) -> float:
	var last := CROWN_OVER_SNOW.size() - 1
	if depth >= CROWN_OVER_SNOW[last].x:
		return CROWN_OVER_SNOW[last].y - (depth - CROWN_OVER_SNOW[last].x)
	for i in last:
		var a := CROWN_OVER_SNOW[i]
		var b := CROWN_OVER_SNOW[i + 1]
		if depth < b.x:
			return lerpf(a.y, b.y, clampf((depth - a.x) / (b.x - a.x), 0.0, 1.0))
	return CROWN_OVER_SNOW[last].y


## Head under: one hand hollows out the snow before the face, the other is
## pushed up, for as long as it could reach the air. Head free: both dig.
func _buried_arms(sense: ClimberSense, out: ClimberPose, under: float, held: float, fight: float, surface: float) -> void:
	var into_pose := out.figure.affine_inverse()
	for side in 2:
		_digging_hand(sense, out, side, fight, surface, into_pose)
	if under > 0.0:
		var twitch := 0.05 * wander(sense.clock * 4.2, 14.0) * fight
		_hand_before_face(out, ClimberPose.LEFT, under, twitch)
		if held < 0.5:
			_hand_up(out, ClimberPose.RIGHT, under, 0.10 * wander(sense.clock * 3.4, 15.0) * fight)
		else:
			_hand_before_face(out, ClimberPose.RIGHT, under, -twitch)


## Scrape the snow away in front and push it aside, the hands by turns
func _digging_hand(sense: ClimberSense, out: ClimberPose, side: int, fight: float, surface: float, into_pose: Transform3D) -> void:
	var s := ClimberPose.SIDE[side]
	var beat := sin(sense.clock * 4.6 + PI * side + 0.8 * wander(sense.clock, 9.0))
	var aside := 0.5 + 0.5 * beat
	var lifts := maxf(cos(sense.clock * 4.6 + PI * side), 0.0) * 0.16 * fight
	var at := Vector3(s * lerpf(0.14, 0.14 + 0.32 * maxf(fight, 0.25), aside), surface + 0.03 + lifts, lerpf(-0.44, -0.26, aside))
	var palm := Vector3(0.5 * s, -0.8, 0.45)
	var fingers := Vector3(-0.35 * s, -0.25, -1.0)
	out.grip(side, into_pose * at, into_pose.basis * (fingers.cross(palm) * s), into_pose.basis * fingers, 0.4)
	out.hands[side].elbow = into_pose.basis * Vector3(0.8 * s, 0.1, 0.5)


## A hand cupped over the mouth, holding the snow off it
func _hand_before_face(out: ClimberPose, side: int, amount: float, twitch: float) -> void:
	var s := ClimberPose.SIDE[side]
	var hand := out.hands[side]
	hand.at = hand.at.lerp(Vector3(0.045 * s, 1.645 + twitch, -0.235 - 0.4 * absf(twitch)), amount)
	hand.turn = hand.turn.slerp(ClimberPose.hand_turn(side, Vector3(0.35 * s, 0.75, 0.35), Vector3(-0.75 * s, 0.55, -0.05)), amount)
	hand.elbow = hand.elbow.lerp(Vector3(0.45 * s, -1.0, -0.25), amount)
	hand.curl = lerpf(hand.curl, 0.35, amount)
	hand.fixed = lerpf(hand.fixed, 0.0, amount)


## An arm pushed straight up through the snow
func _hand_up(out: ClimberPose, side: int, amount: float, sway: float) -> void:
	var s := ClimberPose.SIDE[side]
	var hand := out.hands[side]
	hand.at = hand.at.lerp(Vector3(0.13 * s + sway, 1.985 - absf(sway) * 0.3, -0.10 + 0.5 * sway), amount)
	hand.turn = hand.turn.slerp(ClimberPose.hand_turn(side, Vector3(0.2 * s, -0.1, 1.0), Vector3(sway, 1.0, -0.15)), amount)
	hand.elbow = hand.elbow.lerp(Vector3(0.9 * s, 0.0, -0.4), amount)
	hand.curl = lerpf(hand.curl, 0.25 + 1.6 * absf(sway), amount)
	hand.fixed = lerpf(hand.fixed, 0.0, amount)
