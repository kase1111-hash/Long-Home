class_name ClimberGait
extends ClimberActivity
## Standing and walking, on anything from a flat glacier to a slope just short
## of climbing.
##
## The feet lead and the body follows. A foot that is down stays exactly where it
## was put, in the world, until it is lifted; a foot in the air flies to where
## the climber will need it next, on the ground as it is there. The hips ride as
## high as both feet allow. So nothing slides, whichever way the climber moves,
## and the steps come out as long and as quick as the speed asks for.


# =============================================================================
# THE STRIDE
# =============================================================================

## Below this speed (m/s) the climber stands, and only shifts their feet
const WALKS_FROM := 0.22

## Half the width between the feet, walking and standing
const HALF_TRACK := 0.085
const HALF_STANCE := 0.115

## Height of the hips over the ground, standing at ease
const HIP_HEIGHT := 0.952

## Ankle to the ball of the foot: what it rolls over
const BALL := 0.135
const HEEL := 0.055

## Seconds a shuffling step takes when it is not the speed that times it
const SHUFFLE_TIME := 0.36

## Seconds a walking step takes when it comes out of turn
const HURRIED_TIME := 0.20

## How much faster than the ground goes by the stride runs to catch up with a
## foot that is ahead of it (strides/s)
const HURRIED_STRIDE := 2.0

## How fast the feet follow a turn (rad/s)
const COURSE_RATE := 12.0

## The furthest a step goes down (m), and how far above the climber's ground a
## foot can stay behind
const STEP_DOWN := 0.30
const STAYS_ABOVE := 0.25

## How much further than half its stride a foot can be from the climber (m)
const STAYS_BEHIND := 0.14


## One foot's place in the world, and on its way to the next
class Step:
	extends RefCounted
	var down := true
	## Where it stands, or where it was lifted
	var at := Vector3.ZERO
	var yaw := 0.0
	var normal := Vector3.UP
	## In the air: how far through the step it is
	var progress := 0.0
	var next_at := Vector3.ZERO
	var next_yaw := 0.0
	var next_normal := Vector3.UP
	## Down: metres walked since
	var walked := 0.0
	## In the air when the climber set off: its way changes little by little
	var taken_over := false


var steps: Array[Step] = [Step.new(), Step.new()]

## The stride, 0-1 over two steps: the left foot comes down at 0, the right one
## at a half
var stride := 0.0

var _walking := false
var _length := 1.3
var _duty := 0.62
var _hips_y := HIP_HEIGHT
var _pace := 0.0
var _swing_arms := 0.0
var _placed := false
var _stood := 0.0

## The way the feet are heading, as a yaw
var _course := 0.0
## How far the hips have come to rest over the middle of both feet: 0 walking, 1
## standing
var _settled := 1.0

## On a slope the axe is a stick: where its spike stands (world), or where it was
## pulled out and how far it is on its way to the next place
var _spike_at := Vector3.ZERO
var _spike_from := Vector3.ZERO
var _spike_moving := 1.0
var _spike_in := false
## 0 the axe hangs from the hand, 1 it is leaned on
var _leaning := 0.0


func enter(sense: ClimberSense, _shown: ClimberPose) -> void:
	_walking = false
	_placed = false
	_stood = 0.0
	_spike_in = false
	_leaning = 0.0
	_place_feet(sense)


func ease_in(_sense: ClimberSense, before: ClimberSense.Activity) -> float:
	match before:
		ClimberSense.Activity.ARREST:
			return 1.2
		ClimberSense.Activity.TUMBLE, ClimberSense.Activity.CRASHED, \
		ClimberSense.Activity.BURIED, ClimberSense.Activity.LIE:
			return 0.75
		ClimberSense.Activity.GLISSADE, ClimberSense.Activity.GEAR, ClimberSense.Activity.ANCHOR:
			return 0.5
	return 0.3


func pose(sense: ClimberSense, out: ClimberPose) -> void:
	if sense.jumped or not _placed:
		_place_feet(sense)
	var level := Vector3(sense.velocity.x, 0.0, sense.velocity.z)
	var pace := level.length()
	_pace = lerpf(_pace, pace, 1.0 - exp(-sense.delta * 9.0))
	_measure_stride(sense)
	if _walking and _pace < WALKS_FROM * 0.7:
		_walking = false
		_stood = 0.0
	elif not _walking and pace > WALKS_FROM:
		_walking = true
		_set_off(sense, level.normalized())
	if _walking:
		_walk(sense, level)
	else:
		_stood += sense.delta
		_shuffle(sense)
	_pose_feet(sense, out)
	_pose_body(sense, out)
	_pose_arms(sense, out)


# =============================================================================
# FEET ON THE GROUND
# =============================================================================

## Both feet straight under the climber, as if they had always stood here
func _place_feet(sense: ClimberSense) -> void:
	for side in 2:
		var step := steps[side]
		step.down = true
		step.walked = 0.0
		step.at = _home(sense, side)
		step.yaw = _home_yaw(sense, side)
		step.normal = sense.place.basis * sense.normal_at(sense.to_model(step.at))
	_hips_y = HIP_HEIGHT - sense.height
	_placed = true


## Where a foot belongs when standing, on the ground (world)
func _home(sense: ClimberSense, side: int) -> Vector3:
	var model_at := Vector3(HALF_STANCE * ClimberPose.SIDE[side], 0.0, 0.03 * ClimberPose.SIDE[side])
	model_at.y = sense.ground_at(model_at)
	return sense.to_world(model_at)


## Toes a little out; more so going straight up something steep
func _home_yaw(sense: ClimberSense, side: int) -> float:
	var splay := 0.13
	if sense.downhill != Vector3.ZERO:
		splay += clampf(sense.downhill.z, 0.0, 1.0) * ramp(0.30, 0.60, sense.slope) * 0.5
	return sense.place.basis.get_euler().y - splay * ClimberPose.SIDE[side]


func _measure_stride(sense: ClimberSense) -> void:
	var climb := 0.0
	if _pace > 0.05:
		climb = -sense.downhill.dot(sense.local_velocity) / maxf(sense.speed, 0.05) * sin(sense.slope)
	var step := 0.32 + 0.24 * _pace
	step *= 1.0 - 0.60 * maxf(climb, 0.0) - 0.75 * maxf(-climb, 0.0)
	step *= 1.0 - 0.18 * sense.fatigue - 0.25 * sense.unsteady
	_length = maxf(step, 0.24) * 2.0
	# How much of the stride each foot is down for: less than half is running
	_duty = lerpf(0.68, 0.58, ramp(0.4, 1.9, _pace))
	# (a full walk with a pack is a long, quick step that never leaves the ground)
	_duty = lerpf(_duty, 0.40, ramp(2.9, 4.6, _pace))


## The foot that is furthest behind goes first
func _set_off(sense: ClimberSense, ahead: Vector3) -> void:
	_course = atan2(-ahead.x, -ahead.z)
	for side in 2:
		if not steps[side].down:
			steps[side].taken_over = true
			stride = fposmod(_duty + steps[side].progress * (1.0 - _duty) - 0.5 * side, 1.0)
			return
	var left := (steps[0].at - sense.place.origin).dot(ahead)
	var right := (steps[1].at - sense.place.origin).dot(ahead)
	stride = fposmod(_duty - (0.5 if right < left else 0.0), 1.0)


func _walk(sense: ClimberSense, level: Vector3) -> void:
	var gone := Vector2(sense.moved.x, sense.moved.z).length()
	stride = fposmod(stride + gone / _length, 1.0)
	# Quickly, but not at once: a foot in the air would be thrown from one side
	# of the climber to the other when they turn back
	if level.length_squared() > 0.01:
		var off := wrapf(atan2(-level.x, -level.z) - _course, -PI, PI)
		_course += clampf(off, -COURSE_RATE * sense.delta, COURSE_RATE * sense.delta)
	var ahead := Vector3(-sin(_course), 0.0, -cos(_course))
	for side in 2:
		var step := steps[side]
		var phase := fposmod(stride + 0.5 * side, 1.0)
		if step.down:
			step.walked += gone
			var late := phase >= _duty
			if late or _left_behind(sense, step, ahead):
				_lift(step)
		if not step.down:
			# Timed by the stride. Out of turn, by the clock: down before its turn
			# comes, or as far as beside the other leg to wait for the stride there
			var by_stride := (phase - _duty) / (1.0 - _duty)
			if by_stride < step.progress:
				var by_clock := step.progress + sense.delta / HURRIED_TIME
				if by_stride >= 0.0 and step.progress > 0.5:
					# Further on than its turn: the stride hurries after it, so that
					# both come to the end together
					var to_go := maxf((1.0 - by_stride) * (1.0 - _duty), 0.0001)
					var share := minf(sense.delta * HURRIED_STRIDE / to_go, (by_clock - step.progress) / (1.0 - step.progress))
					share = minf(share, 1.0)
					stride = fposmod(stride + to_go * share, 1.0)
					by_stride = lerpf(step.progress, 1.0, share)
				else:
					by_stride = minf(by_clock, 1.0 if by_stride < 0.0 else 0.5)
			step.progress = by_stride
			_aim_ahead(sense, side, ahead, (1.0 - step.progress) * (1.0 - _duty) * _length + _duty * _length * 0.5)
			if step.progress > 0.999:
				_put_down(sense, side)


## By a turn or a jolt: further away than a stride ever leaves a foot. Or up on
## an edge the climber has gone over.
func _left_behind(sense: ClimberSense, step: Step, ahead: Vector3) -> bool:
	var away := step.at - sense.place.origin
	if Vector2(away.x, away.z).length() > _duty * _length * 0.5 + STAYS_BEHIND:
		return true
	return away.dot(ahead) < 0.0 and away.y + sense.height > STAYS_ABOVE


## Standing: bring a foot home when it is out of place, one at a time
func _shuffle(sense: ClimberSense) -> void:
	for side in 2:
		var step := steps[side]
		if not step.down:
			step.progress += sense.delta / SHUFFLE_TIME
			# (one that was nearly down when they stopped comes down there first)
			step.next_at = step.next_at.move_toward(_home(sense, side), sense.delta * 2.5)
			_turn_home(sense, side)
			_feel_ground(sense, step)
			if step.progress >= 1.0:
				_put_down(sense, side)
			return
	var worst := -1
	var error := 0.085
	for side in 2:
		var step := steps[side]
		var off := step.at.distance_to(_home(sense, side)) + absf(wrapf(step.yaw - _home_yaw(sense, side), -PI, PI)) * 0.16
		if off > error:
			error = off
			worst = side
	if worst >= 0:
		_lift(steps[worst])


func _lift(step: Step) -> void:
	step.down = false
	step.taken_over = false
	step.progress = 0.0
	step.next_at = step.at
	step.next_yaw = step.yaw
	step.next_normal = step.normal


func _put_down(sense: ClimberSense, side: int) -> void:
	var step := steps[side]
	step.down = true
	step.progress = 0.0
	step.walked = 0.0
	step.at = step.next_at
	step.yaw = step.next_yaw
	step.normal = step.next_normal
	if sense.delta > 0.0 and planted.is_valid():
		planted.call(side)


## Where the foot in the air will be needed: `lead` metres ahead of the climber
func _aim_ahead(sense: ClimberSense, side: int, ahead: Vector3, lead: float) -> void:
	var step := steps[side]
	var right := sense.place.basis.x
	var track := HALF_TRACK + 0.05 * sense.unsteady + 0.03 * ramp(0.25, 0.55, sense.slope)
	var beside := right * (track * ClimberPose.SIDE[side])
	var under := -sense.height
	var model_at := _ground_by(sense, beside + ahead * lead)
	if under - model_at.y > STEP_DOWN:
		# Over an edge, a shorter step: the other leg can only bend so far. Along
		# one, not as far out to the side either.
		var aside := under - _ground_by(sense, beside).y
		if aside < STEP_DOWN:
			lead *= (STEP_DOWN - aside) / (under - model_at.y - aside)
		else:
			lead = 0.0
			beside *= STEP_DOWN / aside
		model_at = _ground_by(sense, beside + ahead * lead)
	var goal := sense.to_world(model_at)
	if step.taken_over:
		var so_far := (step.next_at + Vector3(sense.moved.x, 0.0, sense.moved.z)).move_toward(goal, sense.delta * 2.5)
		step.taken_over = so_far != goal
		goal = sense.to_world(_ground_by(sense, so_far - sense.place.origin))
	step.next_at = goal
	_turn_home(sense, side)
	_feel_ground(sense, step)


## The ground this far from the climber (`off` as the world has it), in the
## model's space
func _ground_by(sense: ClimberSense, off: Vector3) -> Vector3:
	var model_at := sense.to_model(sense.place.origin + off)
	model_at.y = sense.ground_at(model_at)
	return model_at


## Toes the way the climber faces by now: the shorter way round when the foot was
## lifted, and on round that way, however far they turn meanwhile
func _turn_home(sense: ClimberSense, side: int) -> void:
	var step := steps[side]
	step.next_yaw += wrapf(_home_yaw(sense, side) - step.next_yaw, -PI, PI)


func _feel_ground(sense: ClimberSense, step: Step) -> void:
	step.next_normal = sense.place.basis * sense.normal_at(sense.to_model(step.next_at))


# =============================================================================
# POSING
# =============================================================================

func _pose_feet(sense: ClimberSense, out: ClimberPose) -> void:
	var crampons := sense.footwear == GameEnums.Footwear.CRAMPONS
	# Flat-footed on points and on steep ground, rolling heel to toe elsewhere
	var roll := (0.45 if crampons else 1.0) * (1.0 - 0.6 * ramp(0.2, 0.55, sense.slope)) * ramp(0.3, 1.2, _pace)
	var soft := 1.0 if sense.surface in [GameEnums.SurfaceType.SNOW_SOFT, GameEnums.SurfaceType.SNOW_POWDER] else 0.0
	var to_model := sense.place_inverse
	var yaw_now := sense.place.basis.get_euler().y
	for side in 2:
		var step := steps[side]
		var foot := out.feet[side]
		var at := step.at
		var yaw := step.yaw
		var normal := step.normal
		var pitch := 0.0
		var lift := 0.0
		foot.toes = 0.0
		if step.down:
			if _walking:
				var phase := clampf(fposmod(stride + 0.5 * side, 1.0) / _duty, 0.0, 1.0)
				var strike := 1.0 - ramp(0.0, 0.16, phase)
				var push_off := ramp(0.62, 1.0, phase)
				pitch = roll * (0.30 * strike - 0.62 * push_off)
				foot.toes = roll * 0.50 * push_off
		else:
			var t := step.progress
			at = step.at.lerp(step.next_at, t * t * (3.0 - 2.0 * t))
			yaw = lerpf(step.yaw, step.next_yaw, t)
			normal = step.normal.slerp(step.next_normal, t) if not step.normal.is_equal_approx(step.next_normal) else step.normal
			var reach := Vector2(step.next_at.x - step.at.x, step.next_at.z - step.at.z).length()
			var high := clampf(0.035 + 0.075 * reach + 0.09 * soft + 0.10 * maxf(sense.slope - 0.3, 0.0), 0.03, 0.24)
			high *= 1.0 - 0.35 * sense.fatigue
			lift = high * sin(PI * pow(t, 0.8))
			# Over the lip of a step up, not through it
			lift += maxf(step.next_at.y - step.at.y, 0.0) * sin(PI * t) * 0.35
			pitch = roll * (-0.62 * (1.0 - ramp(0.0, 0.45, t)) + 0.30 * ramp(0.55, 1.0, t))
			foot.toes = roll * 0.50 * (1.0 - ramp(0.0, 0.3, t))
		var up := to_model.basis * normal
		var heading := Quaternion(Vector3.UP, wrapf(yaw - yaw_now, -PI, PI))
		var flat := Quaternion(Vector3.UP, up) * heading if up.y > -0.99 else heading
		foot.turn = flat * Quaternion(Vector3.RIGHT, pitch)
		foot.at = to_model * at + up * lift
		# Rolling: over the ball with the heel up, on the heel with the toes up
		var pivot := Vector3(0.0, 0.0, -BALL if pitch < 0.0 else HEEL)
		foot.at += flat * pivot - foot.turn * pivot


func _pose_body(sense: ClimberSense, out: ClimberPose) -> void:
	var gait := ramp(WALKS_FROM * 0.5, 0.9, _pace) if _walking else 0.0
	var brisk := clampf(_pace / 1.6, 0.0, 1.6) * gait
	var turn := TAU * stride
	var ahead := -sense.local_velocity.z / maxf(sense.speed, 0.3)
	var climb := -sense.downhill.dot(sense.local_velocity) / maxf(sense.speed, 0.3) * sin(sense.slope)
	var steep := ramp(0.15, 0.60, sense.slope)
	# Which way is up the slope, front to back and side to side
	var uphill_ahead := -sense.downhill.z * -1.0

	# Hips: over the feet, as high as they reach, sinking with the knees
	var between := (out.feet[0].at + out.feet[1].at) * 0.5
	var ground := minf(out.feet[0].at.y, out.feet[1].at.y) if not _walking else \
			lerpf(minf(steps_height(sense, 0), steps_height(sense, 1)), between.y, 0.5)
	var crouch := 0.012 * brisk + 0.055 * steep + 0.05 * maxf(-climb, 0.0) * 2.0 \
			+ 0.05 * sense.unsteady + 0.03 * sense.fatigue
	var bob := -0.017 * cos(2.0 * turn) * brisk
	var sway := -sin(turn) * 0.022 * gait * (1.0 + 0.6 * sense.fatigue)
	out.hips_at = Vector3(sway, ground + HIP_HEIGHT - crouch, 0.0)
	var at_rest := 0.0 if _walking else 1.0
	_settled = at_rest if sense.jumped else lerpf(_settled, at_rest, 1.0 - exp(-sense.delta * 8.0))
	out.hips_at.x += between.x * 0.8 * _settled
	out.hips_at.z += between.z * 0.8 * _settled
	if not _walking:
		# Weight on one leg, now and then on the other
		var weight := signf(sin(sense.clock * 0.23 + 0.6)) * ramp(0.0, 1.0, absf(sin(sense.clock * 0.23 + 0.6)) * 2.5)
		weight *= ramp(0.6, 2.4, _stood) * (1.0 - steep)
		out.hips_at.x += 0.030 * weight
		out.hips = ClimberPose.turned(0.0, 0.0, 0.045 * weight)
		out.spine = ClimberPose.turned(0.0, 0.0, -0.055 * weight)
	out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out))
	_hips_y = out.hips_at.y if sense.jumped else lerpf(_hips_y, out.hips_at.y, 1.0 - exp(-sense.delta * 16.0))
	out.hips_at.y = minf(_hips_y, out.hips_at.y + 0.02)

	# The back: forward into a climb, upright and loose going down, into turns
	var lean := -0.03 - 0.045 * brisk - 0.32 * maxf(climb, 0.0) + 0.06 * maxf(-climb, 0.0)
	lean -= clampf(-sense.push.z, -4.0, 4.0) * 0.018 * gait
	lean -= 0.14 * sense.fatigue + 0.10 * sense.unsteady
	if not _walking:
		lean -= uphill_ahead * steep * 0.10
	var into_turn := clampf(sense.turning * _pace * 0.03, -0.12, 0.12)
	var pelvis_yaw := -cos(turn) * 0.11 * brisk
	var drop := sin(turn) * 0.045 * gait
	out.hips = out.hips * ClimberPose.turned(lean * 0.45, pelvis_yaw, drop + into_turn * 0.5)
	out.spine = out.spine * ClimberPose.turned(lean * 0.45, -pelvis_yaw * 0.9, -drop * 1.2 + into_turn * 0.4)
	out.chest = ClimberPose.turned(lean * 0.25, -pelvis_yaw * 1.1, 0.0)
	# The head stays level and looks where the feet will go
	var look_down := -0.10 * gait - 0.16 * steep - 0.10 * sense.fatigue
	out.neck = ClimberPose.turned(-lean * 0.45 + look_down * 0.5, 0.0, 0.0)
	out.head = ClimberPose.turned(-lean * 0.45 + look_down * 0.5, 0.0, -into_turn * 0.6)
	if not _walking:
		var calm := ramp(0.8, 3.0, _stood)
		out.head = out.head * ClimberPose.turned(0.08 * wander(sense.clock * 0.6, 2.0) * calm,
				0.55 * wander(sense.clock * 0.42, 1.0) * calm)
		out.neck = out.neck * ClimberPose.turned(0.0, 0.22 * wander(sense.clock * 0.42, 1.0) * calm)
	out.shrug = 0.05 + 0.15 * sense.unsteady
	if ahead < -0.3:
		out.hips = out.hips * ClimberPose.turned(-0.03)


## Height in the model's space of the ground a foot stands on
func steps_height(sense: ClimberSense, side: int) -> float:
	var step := steps[side]
	var at := step.at if step.down else step.at.lerp(step.next_at, step.progress)
	return at.y - sense.place.origin.y


func _pose_arms(sense: ClimberSense, out: ClimberPose) -> void:
	var target := ramp(WALKS_FROM, 1.4, _pace) if _walking else 0.0
	_swing_arms = lerpf(_swing_arms, target, 1.0 - exp(-sense.delta * 5.0))
	var steep := ramp(0.25, 0.60, sense.slope)
	var out_wide := 0.12 + 0.16 * steep + 0.45 * sense.unsteady
	var swing := (0.34 + 0.10 * _pace) * _swing_arms * (1.0 - 0.4 * steep)
	for side in 2:
		var s := ClimberPose.SIDE[side]
		# Each arm goes with the other side's leg
		var with_leg := cos(TAU * stride) * s
		var forward := 0.05 + swing * with_leg * 0.8 + 0.10 * _swing_arms
		var elbow := 0.30 + 0.28 * _swing_arms + 0.30 * swing * maxf(with_leg, 0.0) + 0.35 * steep
		out.hang_arm(side, forward, out_wide, elbow, 0.30)
	if sense.has_axe:
		_carry_axe(sense, out)


## The axe by its head: on easy ground it hangs from the hand, on a slope its
## spike is set down beside the climber with every second step
func _carry_axe(sense: ClimberSense, out: ClimberPose) -> void:
	var hand := out.hands[ClimberPose.RIGHT]
	# It swings less than the arm does: it is heavy, and the wrist gives
	hand.turn = hand.turn.slerp(Quaternion(Vector3.UP, 0.15), 0.65)
	out.hold(ClimberPose.RIGHT, &"axe", ClimberProps.AXE_BY_HEAD)

	# A little ahead going up, a little behind going down, always on the ground
	var ahead := clampf(sense.downhill.z, -1.0, 1.0)
	var spot := Vector3(0.34, 0.0, -0.16 - 0.16 * ahead)
	if _walking:
		spot.z -= 0.10 * clampf(-sense.local_velocity.z, -1.0, 1.0)
	spot.y = sense.ground_at(spot)
	# Where the hand would like to be over it, and whether the axe reaches down
	var over := Vector3(0.30, minf(hand.at.y, 0.88), spot.z * 0.75)
	var short_by := over.y - spot.y - model.axe_length
	var wants := ramp(0.20, 0.36, sense.slope) * (1.0 - ramp(0.10, 0.22, short_by))
	_leaning = wants if sense.jumped else lerpf(_leaning, wants, 1.0 - exp(-sense.delta * 5.0))
	if _leaning < 0.02:
		_spike_in = false
		return
	_move_spike(sense, spot)
	var spike := sense.to_model(_spike_at)
	if _spike_moving < 1.0:
		var t := ramp(0.0, 1.0, _spike_moving)
		spike = sense.to_model(_spike_from).lerp(spot, t) + Vector3(0.0, 0.13 * sin(PI * _spike_moving), 0.0)
	# The hand sits on the head, wherever the shaft puts it
	var shaft := (over - spike).normalized()
	var on_head := spike + shaft * model.axe_length
	hand.at = model.rig.from_chest(out, hand.at).lerp(on_head, _leaning)
	hand.turn = hand.turn.slerp(Quaternion(Vector3.UP, shaft), _leaning)
	hand.elbow = Vector3(0.5, -0.35, 0.8)
	hand.fixed = 1.0


## Out of the snow and into it again, once in every two steps; standing, only
## when it has been left behind
func _move_spike(sense: ClimberSense, spot: Vector3) -> void:
	if not _spike_in or sense.jumped:
		_spike_in = true
		_spike_moving = 1.0
		_spike_at = sense.to_world(spot)
	if _spike_moving >= 1.0:
		var away := (sense.to_model(_spike_at) - spot).length()
		# With the left foot, so that two of the three are always down
		var due := _walking and fposmod(stride - 0.52, 1.0) < 0.2 and away > 0.10
		if due or away > (0.62 if _walking else 0.20):
			_spike_moving = 0.0
			_spike_from = _spike_at
	else:
		_spike_moving += sense.delta / clampf(0.42 / maxf(_pace, 0.8), 0.22, 0.45)
		if _spike_moving >= 1.0:
			_spike_moving = 1.0
			_spike_at = sense.to_world(spot)
