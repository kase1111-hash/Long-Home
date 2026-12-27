class_name ClimberRopeWork
extends ClimberActivity
## Building an anchor, going down the rope, and pulling it down after. Also
## draws the rope, which nothing else in the game does.
##
## At an anchor the climber turns to it and goes a step toward it (the node they
## hang under does neither): `out.figure` turns the lot, and the feet step round
## on the ground meanwhile. On the rope the face is what the feet stand on, not
## the ground below: they are kept on it as ClimberGait keeps feet on the snow,
## and the hips hang out from it. The rope is drawn last of all, through the
## fists as they really came out.


# =============================================================================
# MEASURES
# =============================================================================

## From the middle of the hips to where the harness takes the rope
const TIE_IN := Vector3(0.0, -0.01, -0.165)
## The device hangs off that by a carabiner (m)
const DEVICE_OUT := 0.11

## Hips to shoulders, and a comfortable reach of the arms from there (m)
const TRUNK := 0.465
const EASY_REACH := 0.45

## Middle of the hips to the right hip joint
const SOCKET := Vector3(0.095, -0.035, 0.0)

## Height of a knee's middle over the ground it kneels on
const KNEE := 0.065

## Standing: hips over the ground, and half the width between the feet
const HIP_HEIGHT := 0.93
const HALF_STANCE := 0.14
## On the rope: half the width between the feet
const HALF_BRACE := 0.175
## On the rope: soles to hips with the legs as good as straight
const LEG := 0.895

## The furthest a climber goes from where they stand to an anchor, and how far
## in front of them they work on it (m)
const LONGEST_WAY := 1.0
const WORKS_AT := 0.46

## Seconds a step takes when it is not the speed that times it
const STEP_TIME := 0.27

## How building an anchor is shared out over 0-1: made, tested, and from there
## to 1 the rope threaded and thrown. Below 0 it is being taken apart again.
const MADE := ClimberSense.ANCHOR_MADE
const TESTED := ClimberSense.ANCHOR_TESTED

## Making it, 0-1: the snow is swept off; the piece is in its place; it is in
const SWEPT := 0.27
const SET := 0.39
const IN := 0.74

## Threading the rope and throwing it, 0-1: up on the feet; the arm comes
## through and the rope flies; round to the slope again; the axe back on the pack
const GETS_UP := 0.44
const THROWS := 0.63
const TURNS_BACK := 0.68
const STOWS_AXE := 0.89

## Taking it apart, 0-1: an axe still in the hand stands in the snow; the hand
## is back on it
const PUTS_AXE := 0.12
const TAKES_AXE := 0.57

## The rope hangs down this far below the climber, if it is as long (m)
const TAIL := 15.0

## Its last piece is flicked when it is jammed: points in the wave
const WAVE := 10


# =============================================================================
# STATE
# =============================================================================

## How an anchor is made
enum Build {
	DRIVE,  ## A piton or a stake, hammered in with the axe
	SCREW,  ## An ice screw, turned in by hand
	CUT,    ## A trench round a block of snow
	LOOP,   ## A sling over a horn, a boulder, a tree
}

## What the hands are at when they build one
enum Job { NONE, PLACE, TEST, THREAD, THROW, STRIP }


## A foot's place in the world, and on its way to the next
class Step:
	extends RefCounted
	var down := true
	var at := Vector3.ZERO
	var turn := Quaternion.IDENTITY
	var progress := 0.0
	var next_at := Vector3.ZERO
	var next_turn := Quaternion.IDENTITY


var steps: Array[Step] = [Step.new(), Step.new()]

## The stride down the face, 0-1 over two steps
var stride := 0.0

var _rope: ClimberRope
## The other strand, and what lies in a heap
var _other_strand: ClimberRope
var _heap: ClimberRope
var _heap_coils := -1
var _heap_at := Vector3.ZERO
## and how far from the camera: that says how thick it is drawn
var _heap_seen_from := 0.0
var _sling: ClimberRope
var _peg: ClimberRope

## Where the rope hangs from (world), and which way the pull on it goes
var _top := Vector3.ZERO
var _has_top := false
## The last edge it runs over before it gets to the climber, as last drawn
var _edge := Vector3.ZERO
var _has_edge := false

## The climber's figure: turned by this (radians, to the left), and moved
var _yaw := 0.0
var _shift := Vector3.ZERO
## 0 standing, 1 down on a knee
var _down := 0.0
## The anchor in the making: how, where (in the space of the figure turned to it)
var _build := Build.DRIVE
var _work := Vector3.ZERO
var _want_yaw := 0.0
var _want_shift := Vector3.ZERO
## 1 worked at on a knee, 0 standing
var _kneels := 1.0
var _job := Job.NONE
## How far it was made, 0-1, before it was given up
var _reached := 1.0
## It is being taken apart
var _strips := false
## The one just tried did not hold: up again and on to the next. How many did not.
var _moves_on := false
var _failed := 0
## The axe stands in the snow
var _axe_stands_there := false

## The face the climber hangs on: normal (world), and metres from it to the
## origin
var _face := Vector3.UP
var _off := 0.0
var _pace := 0.0
var _apart := 0.5
var _look := 0.0
var _jam := 0.0

## Easing from one kind of rope work into another is done here: the game turns
## the climber round at once when they go onto the rope, and what they looked
## like before has to be turned back by as much
var _in_use := false
var _last_place := Transform3D.IDENTITY
var _from := ClimberPose.new()
var _mixed := ClimberPose.new()
var _eased := 1.0
var _ease_time := 1.0
## Only the body above the feet is eased, from one job at the anchor to the next
var _on_the_spot := false
var _last := ClimberPose.new()

## How far the fists and the harness came out from where the last pose had them
var _drift: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _hips_drift := Vector3.ZERO
var _last_hands: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _last_hips := Vector3.ZERO


# =============================================================================
# COMING AND GOING
# =============================================================================

func setup(climber: ClimberModel, on_planted: Callable) -> void:
	super(climber, on_planted)
	_rope = _new_rope("Rope", &"rope_main", ClimberRope.RADIUS)
	_other_strand = _new_rope("RopeOther", &"rope_main", ClimberRope.RADIUS)
	_heap = _new_rope("RopeHeap", &"rope_main", ClimberRope.RADIUS)
	_sling = _new_rope("Sling", &"sling_a", 0.007)
	_peg = _new_rope("Peg", &"alloy", 0.011)


func _new_rope(rope_name: String, colour: StringName, thick: float) -> ClimberRope:
	var rope := ClimberRope.new(colour, thick)
	rope.name = rope_name
	model.add_child(rope)
	return rope


func enter(sense: ClimberSense, shown: ClimberPose) -> void:
	var going_on := _in_use and not sense.jumped
	_eased = 1.0
	_on_the_spot = false
	_job = Job.NONE
	if going_on:
		_from.copy_from(shown)
		_from.figure = sense.place_inverse * _last_place * shown.figure
		_eased = 0.0
		_ease_time = 0.9 if sense.activity == ClimberSense.Activity.RAPPEL else 0.6
	else:
		_yaw = 0.0
		_shift = Vector3.ZERO
		_has_top = false
		_heap_coils = -1
	_hide_ropes()
	_has_edge = false
	match sense.activity:
		ClimberSense.Activity.ANCHOR:
			_begin_anchor(sense)
		ClimberSense.Activity.RAPPEL:
			_begin_rappel(sense)
		ClimberSense.Activity.PULL_ROPE:
			_begin_pull(sense)
	_in_use = true


func leave() -> void:
	_in_use = false
	_hide_ropes()


func _hide_ropes() -> void:
	for rope: ClimberRope in [_rope, _other_strand, _heap, _sling, _peg]:
		rope.hide_rope()
	_heap_coils = -1


func ease_in(_sense: ClimberSense, before: ClimberSense.Activity) -> float:
	match before:
		ClimberSense.Activity.ANCHOR, ClimberSense.Activity.RAPPEL, ClimberSense.Activity.PULL_ROPE:
			# See _ease_over
			return 0.01
	return 0.45


func pose(sense: ClimberSense, out: ClimberPose) -> void:
	_read_drift(sense)
	match sense.activity:
		ClimberSense.Activity.ANCHOR:
			_make_anchor(sense, out)
		ClimberSense.Activity.RAPPEL:
			_go_down(sense, out)
		ClimberSense.Activity.PULL_ROPE:
			_pull_down(sense, out)
	_ease_over(sense, out)
	if sense.activity == ClimberSense.Activity.ANCHOR:
		_last.copy_from(out)
		if _axe_stands_there:
			_leave_axe(sense, out, Transform3D(Basis(Vector3.UP, _want_yaw), _want_shift))
	_remember(sense, out)
	match sense.activity:
		ClimberSense.Activity.ANCHOR:
			_draw_anchor_work(sense, out)
		ClimberSense.Activity.RAPPEL:
			_draw_rappel(sense, out)
		ClimberSense.Activity.PULL_ROPE:
			_draw_pull(sense, out)


## From the pose shown when this began into this one's
func _ease_over(sense: ClimberSense, out: ClimberPose) -> void:
	if _eased >= 1.0:
		return
	_eased = minf(_eased + sense.delta / _ease_time, 1.0)
	if _on_the_spot:
		_from.figure = out.figure
		for side in 2:
			_from.feet[side].at = out.feet[side].at
			_from.feet[side].turn = out.feet[side].turn
	_mixed.blend(_from, out, ramp(0.0, 1.0, _eased))
	out.copy_from(_mixed)


## The hands go over to another job at the anchor
func _take_up(sense: ClimberSense, job: Job) -> void:
	if job == _job:
		return
	if _job != Job.NONE and not sense.jumped:
		_on_the_spot = _on_the_spot or _eased >= 1.0
		_from.copy_from(_last)
		_eased = 0.0
		# Up from the ground with the loops they mean to throw
		_ease_time = 0.8 if job == Job.THROW else 0.4
	_job = job


## The rope has to go through the fists as they are shown, not as they were
## asked for: an arm can be too short, a pose half eased into. That is only
## known when the skeleton has been bent, so what was missing last time is added.
func _read_drift(sense: ClimberSense) -> void:
	if sense.jumped or not _in_use or _last_hips == Vector3.ZERO:
		_drift[0] = Vector3.ZERO
		_drift[1] = Vector3.ZERO
		_hips_drift = Vector3.ZERO
		return
	for side in 2:
		_drift[side] = model.transform * model.rig.fist(side).origin - _last_hands[side]
	_hips_drift = model.transform * model.rig.joint(&"Hips") - _last_hips


func _remember(sense: ClimberSense, out: ClimberPose) -> void:
	_last_place = sense.place
	for side in 2:
		_last_hands[side] = out.figure * out.hands[side].at
	_last_hips = out.figure * out.hips_at


func _fist(sense: ClimberSense, out: ClimberPose, side: int) -> Vector3:
	return sense.place * (out.figure * out.hands[side].at + _drift[side])


## A place carried by the hips (world)
func _at_hips(sense: ClimberSense, out: ClimberPose, offset: Vector3) -> Vector3:
	return sense.place * (out.figure * (out.hips_at + out.hips * offset) + _hips_drift)


# =============================================================================
# SERVICES
# =============================================================================

## The rope systems, when what they say is about this moment
func _live(sense: ClimberSense) -> RopeService:
	if sense.puppet:
		return null
	return ServiceLocator.get_service("RopeService") as RopeService


# =============================================================================
# FEET
# =============================================================================

func _place_steps(homes: Array[Transform3D]) -> void:
	for side in 2:
		var step := steps[side]
		step.down = true
		step.progress = 0.0
		step.at = homes[side].origin
		step.turn = homes[side].basis.get_rotation_quaternion()


func _lift(step: Step) -> void:
	step.down = false
	step.progress = 0.0
	step.next_at = step.at
	step.next_turn = step.turn


func _aim(step: Step, home: Transform3D) -> void:
	step.next_at = home.origin
	step.next_turn = home.basis.get_rotation_quaternion()


func _put_down(sense: ClimberSense, side: int) -> void:
	var step := steps[side]
	step.down = true
	step.progress = 0.0
	step.at = step.next_at
	step.turn = step.next_turn
	# On the rope GearAudioManager makes the sound of the steps, but not in a replay
	if sense.activity == ClimberSense.Activity.RAPPEL and not sense.puppet:
		return
	if sense.delta > 0.0 and planted.is_valid():
		planted.call(side)


## Standing: bring a foot home (world) when it is out of place, one at a time
func _shuffle(sense: ClimberSense, homes: Array[Transform3D], loose := 0.07) -> void:
	for side in 2:
		var step := steps[side]
		if not step.down:
			step.progress += sense.delta / STEP_TIME
			_aim(step, homes[side])
			if step.progress >= 1.0:
				_put_down(sense, side)
			return
	var worst := -1
	var error := loose
	for side in 2:
		var step := steps[side]
		var home := homes[side]
		var off := step.at.distance_to(home.origin) \
				+ step.turn.angle_to(home.basis.get_rotation_quaternion()) * 0.16
		if off > error:
			error = off
			worst = side
	if worst >= 0:
		_lift(steps[worst])


## The feet as they are in the world, into a pose whose figure is already set.
## In the air they swing out along `away` (world).
func _pose_feet(sense: ClimberSense, out: ClimberPose, away: Vector3, high: float) -> void:
	var into := (sense.place * out.figure).affine_inverse()
	var turned_in := into.basis.get_rotation_quaternion()
	for side in 2:
		var step := steps[side]
		var foot := out.feet[side]
		var at := step.at
		var turn := step.turn
		if not step.down:
			var t := step.progress
			at = step.at.lerp(step.next_at, ramp(0.0, 1.0, t))
			at += away * high * sin(PI * pow(t, 0.8)) * clampf(step.at.distance_to(step.next_at) / 0.2, 0.4, 1.3)
			turn = step.turn.slerp(step.next_turn, t)
		foot.at = into * at
		foot.turn = turned_in * turn
		# On the ball of the foot with the heel up: the toes stay on the ground
		foot.toes = 0.85 * asin(clampf(-(foot.turn * Vector3.FORWARD).y, 0.0, 1.0))


## Move the hips toward a foot that is further away than its leg is long
func _keep_hold(out: ClimberPose) -> void:
	for pass_number in 2:
		for side in 2:
			var foot := out.feet[side]
			var socket := out.hips_at + out.hips * Vector3(SOCKET.x * ClimberPose.SIDE[side], SOCKET.y, 0.0)
			var leg := foot.at + foot.turn * Vector3(0.0, ClimberRig.ANKLE, 0.0) - socket
			var longest := (ClimberRig.UPPER_LEG + ClimberRig.LOWER_LEG) * 0.985
			if leg.length() > longest:
				out.hips_at += leg.normalized() * (leg.length() - longest)


# =============================================================================
# HANDS AND EYES
# =============================================================================

## Bring a hand toward a place in the figure's space, by `weight` of the way.
## `thumb` and `fingers` as in ClimberPose.grip().
func _reach(out: ClimberPose, side: int, at: Vector3, thumb: Vector3, fingers: Vector3, weight := 1.0,
		curl := 1.0, elbow := Vector3.ZERO) -> void:
	if weight <= 0.0:
		return
	var hand := out.hands[side]
	hand.at = hand.at.lerp(at, weight)
	hand.turn = hand.turn.slerp(ClimberPose.hand_turn(side, thumb, fingers), weight)
	hand.fixed = lerpf(hand.fixed, 1.0, weight)
	hand.curl = lerpf(hand.curl, curl, weight)
	hand.elbow = hand.elbow.lerp(elbow, weight)


## Turn neck and head to a place in the figure's space, as far as they go
func _look_at(out: ClimberPose, target: Vector3, weight := 1.0) -> void:
	var back := out.hips * out.spine
	var ribs := back * out.chest
	var eyes := out.hips_at + back * Vector3(0.0, 0.38, 0.0) + ribs * Vector3(0.0, 0.30, -0.08)
	var toward := ribs.inverse() * (target - eyes)
	var left := clampf(atan2(-toward.x, -toward.z), -1.15, 1.15) * weight
	var up := clampf(atan2(toward.y, Vector2(toward.x, toward.z).length()), -1.0, 0.85) * weight
	out.neck = ClimberPose.turned(up * 0.45, left * 0.4)
	out.head = ClimberPose.turned(up * 0.55, left * 0.6)


## How far cold fingers miss what they reach for (m)
func _fumble(sense: ClimberSense, side: int) -> Vector3:
	var t := sense.clock * 2.7
	return Vector3(wander(t, 11.0 + side), wander(t, 17.0 + side), wander(t, 23.0 + side)) * 0.028 * sense.numb_hands


## 0 outside `from`-`to`, 1 inside, and `soft` wide between
static func _during(x: float, from: float, to: float, soft: float) -> float:
	return ramp(from - soft * 0.5, from + soft * 0.5, x) * (1.0 - ramp(to - soft * 0.5, to + soft * 0.5, x))


# =============================================================================
# THE ANCHOR: WHERE AND HOW
# =============================================================================

func _begin_anchor(sense: ClimberSense) -> void:
	_moves_on = false
	_failed = 0
	_strips = false
	_reached = 1.0 if sense.amount < 0.0 else 0.0
	_axe_stands_there = false
	_find_work(sense)
	_down = 0.0
	if sense.jumped:
		_yaw = _want_yaw
		_shift = _want_shift
		_down = 1.0
	_place_steps(_standing_homes(sense, _figure()))


## The anchor may be anywhere within 3.5 m, or right under the feet. Turn to it,
## go up to a step nearer, and work on it there; what is out of reach even then
## is worked on where the climber gets to.
func _find_work(sense: ClimberSense) -> void:
	var uphill := -sense.downhill if sense.slope > 0.09 else Vector3.FORWARD
	# Further up a steep one, or it would be at the knees of who stands there
	var before_them := lerpf(WORKS_AT, 0.64, ramp(0.6, 0.9, sense.slope))
	var toward := uphill
	var away := before_them
	var height := 0.12
	_build = _usual_build(sense)
	var ropes := _live(sense)
	var anchor: AnchorPoint = null
	if ropes != null and ropes.deployment_system != null:
		anchor = ropes.deployment_system.selected_anchor
	if anchor != null:
		_build = _build_for(anchor, sense)
		var at := sense.to_model(anchor.position)
		var flat := Vector3(at.x, 0.0, at.z)
		if flat.length() > 0.3:
			toward = flat.normalized()
			away = flat.length()
			height = clampf(at.y - sense.ground_at(at), 0.0, 0.9) + 0.12
	elif _failed > 0:
		# Nobody says where the next one is: a step to the side of the last
		toward = uphill.rotated(Vector3.UP, 0.8 if _failed % 2 == 1 else -0.8)
		away += 0.4
	# Nobody kneels head down on a steep slope: across it at the most
	var left := atan2(-toward.x, -toward.z)
	var straight_up := atan2(-uphill.x, -uphill.z)
	var most := lerpf(PI, 1.2, ramp(0.35, 0.70, sense.slope))
	left = straight_up + clampf(wrapf(left - straight_up, -PI, PI), -most, most)
	_want_yaw = wrapf(left, -PI, PI)
	toward = Vector3(-sin(left), 0.0, -cos(left))
	_want_shift = toward * clampf(away - before_them, 0.0, LONGEST_WAY)
	var figure := Transform3D(Basis(Vector3.UP, _want_yaw), _want_shift)
	_work = Vector3(0.0, 0.0, -minf(away, before_them) if away > 0.38 else -before_them)
	_work.y = sense.ground_at(figure * _work) + height
	# On a steep slope, or at something at chest height, they stand
	var incline := atan((_ground(sense, figure, 0.0, -0.20) - _ground(sense, figure, 0.0, 0.30)) / 0.5)
	var high := _work.y - _ground(sense, figure, 0.0, 0.0)
	_kneels = (1.0 - ramp(0.62, 0.82, incline)) * (1.0 - ramp(0.62, 0.85, high))


func _usual_build(sense: ClimberSense) -> Build:
	var kit := sense.carries(GameEnums.GearType.ANCHOR_KIT)
	match sense.surface:
		GameEnums.SurfaceType.ICE:
			return Build.SCREW
		GameEnums.SurfaceType.ROCK, GameEnums.SurfaceType.ROCK_DRY, GameEnums.SurfaceType.ROCK_WET, \
		GameEnums.SurfaceType.MIXED, GameEnums.SurfaceType.SCREE:
			return Build.DRIVE if kit and sense.has_axe else Build.LOOP
	return Build.DRIVE if kit and sense.has_axe else Build.CUT


func _build_for(anchor: AnchorPoint, sense: ClimberSense) -> Build:
	match anchor.anchor_type:
		AnchorPoint.AnchorType.ICE_SCREW, AnchorPoint.AnchorType.V_THREAD:
			return Build.SCREW
		AnchorPoint.AnchorType.SNOW_BOLLARD:
			return Build.CUT
		AnchorPoint.AnchorType.ROCK_CRACK:
			return Build.DRIVE if sense.has_axe else Build.LOOP
		AnchorPoint.AnchorType.SNOW_STAKE:
			return Build.DRIVE if sense.has_axe else Build.CUT
	return Build.LOOP


func _figure() -> Transform3D:
	return Transform3D(Basis(Vector3.UP, _yaw), _shift)


## Turn and move the figure, no faster than the feet can follow. True once there.
func _turn_to(sense: ClimberSense, yaw: float, shift: Vector3) -> bool:
	var left := wrapf(yaw - _yaw, -PI, PI)
	var way := shift - _shift
	_yaw = wrapf(_yaw + move_toward(0.0, left, sense.delta * 2.1 * clampf(absf(left) * 2.0 + 0.15, 0.0, 1.0)), -PI, PI)
	_shift = _shift.move_toward(shift, sense.delta * 0.75 * clampf(way.length() * 3.0 + 0.1, 0.0, 1.0))
	return absf(left) < 0.25 and way.length() < 0.15


## The ground at a place of the figure's space
func _ground(sense: ClimberSense, figure: Transform3D, x: float, z: float) -> float:
	return sense.ground_at(figure * Vector3(x, 0.0, z))


func _standing_homes(sense: ClimberSense, figure: Transform3D) -> Array[Transform3D]:
	var homes: Array[Transform3D] = []
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var at := figure * Vector3(HALF_STANCE * s, 0.0, 0.04 * s)
		at.y = sense.ground_at(at)
		var flat := Quaternion(Vector3.UP, sense.normal_at(at)) * figure.basis.get_rotation_quaternion()
		homes.append(sense.place * Transform3D(Basis(flat * Quaternion(Vector3.UP, -0.16 * s)), at))
	return homes


## Down on the right knee, the left foot in front. `incline` is the slope ahead.
func _kneeling_homes(sense: ClimberSense, figure: Transform3D, incline: float) -> Array[Transform3D]:
	var front := Vector3(-0.15, 0.0, lerpf(-0.30, -0.05, ramp(0.3, 0.75, incline)))
	var at := figure * front
	at.y = sense.ground_at(at)
	var turn := figure.basis.get_rotation_quaternion()
	var homes: Array[Transform3D] = [
		sense.place * Transform3D(Basis(Quaternion(Vector3.UP, sense.normal_at(at)) * turn * Quaternion(Vector3.UP, 0.12)), at),
	]
	# The shin lies along the ground behind the knee, the foot on its toes
	var knee := Vector3(0.13, _ground(sense, figure, 0.13, 0.04) + KNEE, 0.04)
	var tilt := Quaternion(Vector3.RIGHT, -1.25 + maxf(incline, 0.0) * 0.9)
	var ball := tilt * Vector3(0.0, -ClimberRig.ANKLE, -0.135)
	var back := ClimberRig.LOWER_LEG * cos(incline)
	var ankle := Vector3(0.12, _ground(sense, figure, 0.12, knee.z + back + ball.z) + 0.025 - ball.y, 0.0)
	var drop := clampf(knee.y - ankle.y, -0.38, 0.38)
	ankle.z = knee.z + sqrt(ClimberRig.LOWER_LEG * ClimberRig.LOWER_LEG - drop * drop)
	homes.append(sense.place * figure * Transform3D(Basis(tilt), ankle - tilt * Vector3(0.0, ClimberRig.ANKLE, 0.0)))
	return homes


# =============================================================================
# THE ANCHOR: THE BODY
# =============================================================================

func _make_anchor(sense: ClimberSense, out: ClimberPose) -> void:
	var far := sense.amount
	_strips = far < 0.0 or (_strips and far == 0.0)
	if not _strips:
		var now := clampf(far / MADE, 0.0, 1.0)
		if now < _reached - 0.5:
			_moves_on = true
			_failed += 1
		_reached = now
	if _moves_on and _down <= 0.0:
		_moves_on = false
		_find_work(sense)
	var made := _reached
	var tested := clampf((far - MADE) / (TESTED - MADE), 0.0, 1.0)
	var threaded := clampf((far - TESTED) / (1.0 - TESTED), 0.0, 1.0)
	var stripped := 1.0 + far if _strips else 0.0

	# Up again to throw the rope, facing down; then back to face the slope
	var yaw := _want_yaw
	var shift := _want_shift
	var kneels := threaded < GETS_UP and not _moves_on
	var bare := _strips and _nothing_set()
	if _strips:
		kneels = stripped < 0.62 and not bare
		if stripped > 0.68 or (bare and _down <= 0.0):
			yaw = 0.0
			shift = Vector3.ZERO
	elif threaded > GETS_UP:
		var uphill := atan2(sense.downhill.x, sense.downhill.z) if sense.slope > 0.09 else 0.0
		yaw = uphill + 2.2 if threaded < TURNS_BACK else uphill
		shift = _want_shift * 0.5 if threaded < TURNS_BACK else Vector3.ZERO
	var there := _turn_to(sense, yaw, shift)
	if sense.jumped:
		_yaw = wrapf(yaw, -PI, PI)
		_shift = shift
		_down = 1.0 if kneels else 0.0
	_down = move_toward(_down, 1.0 if kneels and there else 0.0, sense.delta / (1.15 + 0.5 * sense.fatigue))
	out.figure = _figure()

	var pulls := _during(tested, 0.12, 0.30, 0.10) * 0.5 + _during(tested, 0.42, 0.94, 0.10)
	var work := out.figure.affine_inverse() * (Transform3D(Basis(Vector3.UP, _want_yaw), _want_shift) * _work)
	_get_down(sense, out, work, made, threaded, pulls)
	var axe_left := _axe_is_left(made) and threaded <= 0.80
	if _strips:
		_take_up(sense, Job.STRIP)
	if bare:
		# Nothing to take apart: up again the way they got down
		_place_anchor(sense, out, work, 0.0)
		axe_left = false
	elif _strips:
		_strip(sense, out, work, stripped)
		axe_left = stripped < TAKES_AXE and (axe_left or stripped >= PUTS_AXE)
	elif tested <= 0.0:
		_take_up(sense, Job.PLACE)
		_place_anchor(sense, out, work, made)
	elif threaded <= 0.0:
		_take_up(sense, Job.TEST)
		_test_anchor(sense, out, work, pulls)
	elif threaded < GETS_UP + 0.02:
		_take_up(sense, Job.THREAD)
		_thread_rope(sense, out, work, threaded)
	else:
		_take_up(sense, Job.THROW)
		_throw_rope(sense, out, threaded, Transform3D(Basis(Vector3.UP, _want_yaw), _want_shift))
	# It stands until the hand has come back to it
	_axe_stands_there = axe_left or (_axe_stands_there and _eased < 1.0)


## Whether there would be nothing to take apart again
func _nothing_set() -> bool:
	return _reached <= (SWEPT + 0.02 if _build == Build.DRIVE or _build == Build.SCREW else IN + 0.06)


## The body between standing and kneeling, bent toward the work
func _get_down(sense: ClimberSense, out: ClimberPose, work: Vector3, made: float, threaded: float,
		pulls: float) -> void:
	var down := ramp(0.0, 1.0, _down)
	var incline := atan((_ground(sense, out.figure, 0.0, -0.20) - _ground(sense, out.figure, 0.0, 0.30)) / 0.5)
	var high := work.y - _ground(sense, out.figure, 0.0, 0.0)
	var kneel := down * _kneels

	# Where the feet will have to be by the time a step is done
	var ahead := out.figure
	var left := wrapf(_want_yaw - _yaw, -PI, PI)
	if _down <= 0.0 and threaded <= 0.0:
		ahead = Transform3D(Basis(Vector3.UP, _yaw + clampf(left, -0.35, 0.35)), _shift + (_want_shift - _shift).limit_length(0.12))
	var homes := _kneeling_homes(sense, ahead, incline) if kneel > 0.25 else _standing_homes(sense, ahead)
	if sense.jumped:
		_place_steps(homes)
	else:
		_shuffle(sense, homes)
	_pose_feet(sense, out, Vector3.UP, 0.07)

	# Sitting back on the heel to look and to use both hands, up on the knee to
	# reach and to strike
	var low := clampf((0.42 - high) / 0.35, 0.0, 1.0)
	var sit := low * (0.62 + 0.30 * _during(made, IN, 1.0, 0.08) - 0.25 * _during(made, 0.05, SWEPT, 0.06))
	sit = lerpf(sit, 0.25, pulls)
	sit += 0.05 * wander(sense.clock, 4.0)
	var breath := sin(sense.clock * (1.7 + 2.0 * sense.fatigue))
	var sway := wander(sense.clock * 0.7, 1.0)

	var thigh := lerpf(0.10, 1.0, sit)
	var knee := Vector3(0.13, _ground(sense, out.figure, 0.13, 0.04) + KNEE, 0.04)
	var ground := minf(_ground(sense, out.figure, -HALF_STANCE, 0.0), _ground(sense, out.figure, HALF_STANCE, 0.0))
	var upright := Vector3(0.0, ground + HIP_HEIGHT - 0.03 * sense.fatigue, 0.0)
	# How far down the shoulders have to be, and the knees with them
	var need := work.y + EASY_REACH - upright.y
	upright.y -= maxf(0.62 * TRUNK - need, 0.0) * 0.75 * down
	out.hips_at = upright.lerp(_over_knee(knee, thigh), kneel)
	var shoulders := clampf((work.y + EASY_REACH - out.hips_at.y) / TRUNK, 0.30, 0.995)
	var lean := acos(shoulders) * down
	upright.z += 0.24 * sin(lean)
	# Too far for the arms still: further over the knee, and down with the back
	for guess in 4:
		out.hips_at = upright.lerp(_over_knee(knee, thigh), kneel)
		var from := out.hips_at + TRUNK * Vector3(0.0, cos(lean), -sin(lean))
		var short := maxf(from.distance_to(work) - 0.50, 0.0) * down
		thigh = maxf(thigh - 0.8 * short, -0.30)
		lean = minf(lean + 0.9 * short, 1.40)
	lean = lerpf(lean, 0.10, pulls)
	out.hips_at.z += 0.06 * pulls
	out.hips_at.x += (0.02 * down + 0.03 * sense.unsteady) * sway
	out.hips_at.y += 0.004 * breath

	out.hips = ClimberPose.turned(-lean * 0.42, -0.10 * kneel, 0.02 * sway)
	out.spine = ClimberPose.turned(-lean * 0.36, 0.05 * sway, -0.02 * sway)
	out.chest = ClimberPose.turned(-lean * 0.22 + 0.012 * breath, 0.08 * kneel)
	_keep_hold(out)
	# The knee that is down points at the ground, the other one over its toes
	out.feet[1].knee = Vector3(0.10, 0.35, -1.0).lerp(Vector3(0.05, -0.9, -0.8), ramp(0.1, 0.6, kneel))
	_look_at(out, work.lerp(Vector3(0.0, 1.3, -3.0), 1.0 - down), 1.0)

	# Hands that have nothing to do: hanging, and on the thighs
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var rest := Vector3(0.26 * s, -0.10, -0.08).lerp(Vector3(0.17 * s, lerpf(-0.02, 0.06, kneel), lerpf(-0.16, -0.24, kneel)), down)
		_reach(out, side, out.hips_at + rest, Vector3(-0.3 * s, 0.1, -1.0), Vector3(-0.1 * s, -1.0, -0.7 * down), 1.0, 0.35)


## The hips over the right knee, the thigh tipped back by an angle
static func _over_knee(knee: Vector3, back: float) -> Vector3:
	return knee + ClimberRig.UPPER_LEG * Vector3(0.0, cos(back), sin(back)) - SOCKET


# =============================================================================
# THE ANCHOR: MAKING IT
# =============================================================================

func _place_anchor(sense: ClimberSense, out: ClimberPose, work: Vector3, made: float) -> void:
	# The rope comes off the back first, and is laid down beside
	var with_rope := 1.0 - ramp(0.55, 0.95, _down)
	var beside := _rope_place(sense, out)
	if with_rope > 0.0:
		var low := ramp(0.2, 0.8, _down)
		_reach(out, 0, Vector3(-0.27, 0.95, -0.18).lerp(beside + Vector3(0.0, 0.38, 0.0), low), Vector3(0.3, 0.2, -1.0),
				Vector3(0.0, -1.0, -0.2), with_rope)
		_hold_hank(out, 0)
	if sense.has_axe:
		_lean_on_axe(sense, out, ramp(0.1, 0.7, _down))
	var down := ramp(0.7, 1.0, _down)
	_clear_snow(sense, out, work, down * _during(made, -0.1, SWEPT, 0.05))
	_set_piece(out, work, down * _during(made, SWEPT, SET, 0.04), made)
	var weight := down * _during(made, SET, IN, 0.04)
	match _build:
		Build.DRIVE:
			_hammer(sense, out, work, weight, made)
		Build.SCREW:
			_screw_in(sense, out, work, weight)
		Build.CUT:
			_cut_round(sense, out, work, weight)
		Build.LOOP:
			_lay_loop(sense, out, work, weight)
	_rig_sling(sense, out, work, down * _during(made, IN, 1.1, 0.04), made)
	if _axe_is_left(made):
		out.hands[1].holds = &""


## Loops of rope hanging from a fist
func _hold_hank(out: ClimberPose, side: int) -> void:
	out.hold(side, &"rope_hank", Transform3D(Basis(out.hands[side].turn.inverse() * Quaternion(Vector3.UP, 0.4)), Vector3.ZERO))


## The rope lies to the left while the anchor is made
func _rope_place(sense: ClimberSense, out: ClimberPose) -> Vector3:
	return Vector3(-0.46, _ground(sense, out.figure, -0.46, -0.12), -0.12)


## The spike in the snow on the right, the hand on the head
func _lean_on_axe(sense: ClimberSense, out: ClimberPose, weight: float) -> void:
	_hand_to_axe(sense, out, weight)
	# Like a stick on the way there, upright once it stands
	var upright := Quaternion.IDENTITY.slerp(out.hands[1].turn.inverse(), weight)
	out.hold(1, &"axe", Transform3D(Basis(upright), Vector3.ZERO))


func _hand_to_axe(sense: ClimberSense, out: ClimberPose, weight: float) -> void:
	_reach(out, 1, out.figure.affine_inverse() * _axe_stands(sense, out.figure), Vector3(-0.2, 0.0, -1.0),
			Vector3(-0.1, -1.0, -0.2), weight, 0.8)


## Where the head of the axe is when it stands in the snow, within reach of who
## kneels in this frame of the model's space
func _axe_stands(sense: ClimberSense, frame: Transform3D) -> Vector3:
	var at := frame * Vector3(0.36, 0.0, -0.20)
	at.y = sense.ground_at(at) + 0.46
	return at


## Whether it is out of the hand again
func _axe_is_left(made: float) -> bool:
	return made > (IN if _build == Build.DRIVE or _build == Build.CUT else SET) + 0.01


## It goes on standing there while both hands are needed. A prop can only be
## shown in a hand or on the pack: so it is in a hand, but a long way out of it.
func _leave_axe(sense: ClimberSense, out: ClimberPose, to_work: Transform3D) -> void:
	if not sense.has_axe:
		return
	for held in out.hands:
		if held.holds == &"axe":
			held.holds = &""
	var side := 0 if out.hands[1].holds != &"" else 1
	var hand := out.hands[side]
	if hand.holds != &"":
		return
	var into := out.figure.affine_inverse()
	var stands := Transform3D(into.basis * to_work.basis, into * _axe_stands(sense, to_work))
	var fist := Transform3D(Basis(hand.turn), hand.at + out.figure.basis.inverse() * _drift[side])
	hand.holds = &"axe"
	hand.held_as = fist.affine_inverse() * stands


## The left hand sweeps the loose snow off, and off, and off
func _clear_snow(sense: ClimberSense, out: ClimberPose, work: Vector3, weight: float) -> void:
	var t := fposmod(sense.clock / 0.85 + 0.25 * wander(sense.clock * 0.5, 3.0), 1.0)
	var sweep := ramp(0.0, 0.45, t) - ramp(0.45, 1.0, t)
	var lift := 0.09 * _during(t, 0.55, 0.95, 0.25)
	var at := work + Vector3(lerpf(0.12, -0.24, sweep), lift - 0.05, 0.05 * sin(sense.clock * 1.3))
	_reach(out, 0, at, Vector3(0.1, 1.0, -0.1), Vector3(0.45, -0.35, -1.0), weight, 0.1)
	out.chest = out.chest * ClimberPose.turned(0.0, 0.12 * (sweep - 0.5) * weight)


## A piece comes off the harness, goes to its place, and is held there
func _set_piece(out: ClimberPose, work: Vector3, weight: float, made: float) -> void:
	var fetch := 1.0 - ramp(SWEPT + 0.03, SWEPT + 0.07, made)
	var hip := out.hips_at + out.hips * Vector3(-0.20, 0.0, -0.06)
	_reach(out, 0, _beside_peg(work, made).lerp(hip, fetch), Vector3(0.2, 1.0, -0.3), Vector3(0.5, -0.3, -1.0), weight, 0.9)


## The fist round the piece, before it is in
func _beside_peg(work: Vector3, made: float) -> Vector3:
	return work + Vector3(-0.015, 0.02 - 0.05 * ramp(SET, IN, made), 0.02)


## Blows with the axe's hammer side: three or four, a look, and again
func _hammer(sense: ClimberSense, out: ClimberPose, work: Vector3, weight: float, made: float) -> void:
	if weight <= 0.0:
		return
	const BLOW := 0.70
	var beat := sense.clock / BLOW
	var bout := fposmod(beat, 5.5)
	var t := fposmod(bout, 1.0)
	var hits := 1.0 if bout < 4.0 else 0.0
	# Up slowly, down fast, and a moment's rest on the head of it
	var up := (ramp(0.18, 0.68, t) - pow(ramp(0.70, 0.86, t), 2.0)) * hits
	up *= 0.85 + 0.15 * sin((beat - t) * 2.3)
	var off := ramp(4.0, 4.4, bout) * (1.0 - ramp(5.1, 5.5, bout))
	var head := work + Vector3(0.0, 0.01 - 0.075 * ramp(SET, IN, made), 0.0)
	var at := head + Vector3(0.07 + 0.09 * up, 0.035 + 0.34 * up, 0.21 + 0.05 * up) + Vector3(0.05, 0.10, 0.04) * off
	var thumb := (head - at + Vector3(0.0, 0.035, 0.0)).normalized().lerp(Vector3(0.15, 1.0, 0.15), up * 0.75)
	_reach(out, 1, at, thumb, Vector3(-0.05, -1.0, -0.35).lerp(Vector3(-0.1, -0.4, -1.0), up), weight)
	var held := Transform3D(Vector3(-1.0, 0.0, 0.0), Vector3(0.0, 0.0, -1.0), Vector3(0.0, -1.0, 0.0), Vector3(0.0, 0.0, -0.21))
	out.hold(1, &"axe", held)
	# The left hand steadies the piece until it stands by itself, and tries it
	# between two bouts
	var steadies := maxf(1.0 - ramp(SET + 0.12, SET + 0.16, made), 0.8 * off)
	_reach(out, 0, _beside_peg(work, made) + Vector3(-0.01, -0.02, 0.0), Vector3(0.2, 1.0, -0.3), Vector3(0.5, -0.3, -1.0),
			weight * steadies, 0.9)
	out.chest = out.chest * ClimberPose.turned(0.10 * up * weight, -0.16 * up * weight)
	out.spine = out.spine * ClimberPose.turned(0.05 * up * weight)


## Turned in by the wrist, half a turn at a time, the other palm on its head
func _screw_in(sense: ClimberSense, out: ClimberPose, work: Vector3, weight: float) -> void:
	if weight <= 0.0:
		return
	var turn := sense.clock * 4.6 + 1.2 * wander(sense.clock * 0.6, 5.0)
	var crank := Vector3(cos(turn), 0.25 * sin(turn * 0.5), sin(turn)) * 0.075
	_reach(out, 1, work + crank + Vector3(0.0, 0.035, 0.0), Vector3(-1.0, 0.2, 0.3), Vector3(-0.2, -0.9, -0.7), weight, 0.75)
	_reach(out, 0, work + Vector3(-0.07, -0.05, 0.05), Vector3(0.5, 0.8, -0.4), Vector3(0.8, -0.3, -0.8), weight, 0.6)
	out.spine = out.spine * ClimberPose.turned(0.015 * sin(turn) * weight, 0.03 * cos(turn) * weight)


## A trench round a block of snow: with the axe, or scooped out by hand
func _cut_round(sense: ClimberSense, out: ClimberPose, work: Vector3, weight: float) -> void:
	if weight <= 0.0:
		return
	var beat := sense.clock / 0.95
	var t := fposmod(beat, 1.0)
	var round_it := 1.3 * sin(sense.clock * 0.23)
	var spot := work + Vector3(0.26 * sin(round_it), -0.13, -0.10 * cos(round_it) + 0.06)
	var up := ramp(0.10, 0.60, t) - pow(ramp(0.62, 0.82, t), 2.0)
	if sense.has_axe:
		var at := spot + Vector3(0.09 + 0.08 * up, 0.17 + 0.36 * up, 0.26 + 0.04 * up)
		var thumb := (spot + Vector3(0.0, 0.12, 0.0) - at).normalized().lerp(Vector3(0.1, 1.0, 0.0), up * 0.7)
		_reach(out, 1, at, thumb, Vector3(-0.05, -1.0, -0.5).lerp(Vector3(-0.1, -0.3, -1.0), up), weight)
		out.hold(1, &"axe", Transform3D(ClimberProps.UPRIGHT.basis, Vector3(0.0, 0.0, -0.28)))
	else:
		_reach(out, 1, spot + Vector3(0.05, 0.05 + 0.16 * up, 0.10 * (1.0 - up)), Vector3(-0.6, 0.6, -0.2),
				Vector3(-0.3, -0.8, -0.8), weight, 0.45)
	out.chest = out.chest * ClimberPose.turned(0.10 * up * weight, -0.12 * up * weight)


## A sling worked round something that stands there by itself
func _lay_loop(sense: ClimberSense, out: ClimberPose, work: Vector3, weight: float) -> void:
	if weight <= 0.0:
		return
	var t := fposmod(sense.clock / 2.6, 1.0)
	var behind := ramp(0.05, 0.40, t) - ramp(0.62, 0.92, t)
	var saw := 0.03 * sin(sense.clock * 5.5) * _during(t, 0.40, 0.62, 0.08)
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var at := work + Vector3(s * (0.15 - 0.05 * behind), 0.05 + 0.06 * behind + saw * s, lerpf(0.16, -0.06, behind))
		_reach(out, side, at, Vector3(-0.3 * s, 0.9, -0.3), Vector3(-0.35 * s, -0.2, -1.0), weight, 0.8)


## Slings clipped and evened out: small, close work for both hands
func _rig_sling(sense: ClimberSense, out: ClimberPose, work: Vector3, weight: float, made: float) -> void:
	if weight <= 0.0:
		return
	var ring := _ring(work)
	var busy := sense.clock
	var fetch := 1.0 - ramp(IN + 0.04, IN + 0.07, made)
	var hip := out.hips_at + out.hips * Vector3(0.20, 0.0, -0.06)
	var near := ring + Vector3(0.05 + 0.02 * sin(busy * 2.1), 0.05 + 0.03 * sin(busy * 3.3), 0.03 + 0.03 * wander(busy * 1.6, 2.0))
	_reach(out, 1, near.lerp(hip, fetch) + _fumble(sense, 1), Vector3(-0.8, 0.5, -0.2), Vector3(-0.4, -0.5, -1.0), weight, 0.8)
	var other := ring.lerp(work, 0.5 + 0.35 * sin(busy * 1.4)) + Vector3(-0.05, 0.04 + 0.02 * sin(busy * 2.7), 0.02)
	_reach(out, 0, other + _fumble(sense, 0), Vector3(0.8, 0.5, -0.2), Vector3(0.4, -0.5, -1.0), weight, 0.8)


## Where the sling ends and the rope goes through: towards the climber
func _ring(work: Vector3) -> Vector3:
	return work + Vector3(0.0, -0.05, 0.19)


# =============================================================================
# THE ANCHOR: TRYING IT, AND THE ROPE
# =============================================================================

## Two hands on the sling and the weight on it: a tug, a harder one, and hang
func _test_anchor(sense: ClimberSense, out: ClimberPose, work: Vector3, pulls: float) -> void:
	var chest := out.hips_at + Vector3(0.0, 0.30, 0.0)
	var taut := (chest - work).normalized()
	var strain := 0.005 * sin(sense.clock * 21.0) * pulls
	var ring := _ring(work).lerp(work + taut * 0.30, ramp(0.0, 0.35, pulls)) + taut * strain
	for side in 2:
		var s := ClimberPose.SIDE[side]
		_reach(out, side, ring + taut * (0.09 * side - 0.02) + Vector3(0.012 * s, 0.0, 0.0), -taut, Vector3(-0.5 * s, 0.3, -1.0))
	out.shrug = 0.25 * pulls


## Pulled through the ring hand over hand, from the heap on one side to a heap
## on the other
func _thread_rope(sense: ClimberSense, out: ClimberPose, work: Vector3, threaded: float) -> void:
	var ring := _ring(work)
	var heap := _rope_place(sense, out) + Vector3(0.04, 0.10, 0.0)
	# The end first: found in the heap, and poked through
	var find := 1.0 - ramp(0.08, 0.16, threaded)
	var t := sense.clock * 3.6
	var feed := 0.5 - 0.5 * cos(t)
	var draw := ramp(0.0, 1.0, 0.5 - 0.5 * cos(t + 0.9))
	var pulling := ramp(0.18, 0.24, threaded)
	var left := heap.lerp(ring + Vector3(-0.07, 0.03, 0.06), lerpf(1.0 - find, 0.45 + 0.55 * feed, pulling))
	_reach(out, 0, left + _fumble(sense, 0), Vector3(0.4, 0.8, -0.3), Vector3(0.4, -0.7, -0.8))
	var out_there := Vector3(0.36, out.hips_at.y + 0.10, -0.02)
	var right := (ring + Vector3(0.05, 0.03, 0.03)).lerp(out_there, draw * pulling)
	_reach(out, 1, right, (ring - right + Vector3(-0.02, 0.0, 0.0)).normalized(), Vector3(-0.3, -0.7, -0.8), 1.0, 0.9)
	out.chest = out.chest * ClimberPose.turned(0.0, -0.18 * draw * pulling)
	_look_at(out, ring.lerp(heap, 0.75 * find + 0.35 * _during(fposmod(sense.clock / 4.0, 1.0), 0.6, 0.9, 0.1) * pulling))


## Up on the feet, a few loops in the right hand, and down the face with them;
## then back round, the axe away and the device on the rope
func _throw_rope(sense: ClimberSense, out: ClimberPose, threaded: float, to_work: Transform3D) -> void:
	var back := _during(threaded, THROWS - 0.09, THROWS - 0.02, 0.04)
	var through := ramp(THROWS - 0.03, THROWS + 0.01, threaded)
	var after := ramp(TURNS_BACK, TURNS_BACK + 0.06, threaded)
	# The arm swings back low, comes through under the shoulder, and stays out
	var held := Vector3(0.24, 0.92, -0.26).lerp(Vector3(0.36, 0.78, 0.30), back)
	held = held.lerp(Vector3(0.16, 1.34, -0.56), through)
	_reach(out, 1, held, Vector3(0.0, 0.5, -1.0), Vector3(0.0, -0.8, -0.8), 1.0 - after)
	if through < 0.6:
		_hold_hank(out, 1)
	_reach(out, 0, Vector3(-0.20, 0.98, -0.28), Vector3(0.4, 0.6, -0.6), Vector3(0.3, -0.5, -1.0), 1.0 - after)
	var twist := (-0.45 * back + 0.40 * through) * (1.0 - after)
	out.hips = out.hips * ClimberPose.turned(0.0, twist * 0.3)
	out.spine = out.spine * ClimberPose.turned((0.05 * back - 0.22 * through * (1.0 - after)), twist * 0.35)
	out.chest = out.chest * ClimberPose.turned(0.0, twist * 0.35)
	_look_at(out, Vector3(0.0, 0.2, -1.4) if threaded > GETS_UP + 0.08 else Vector3(0.2, 0.7, -0.4), 0.9)
	if after <= 0.0:
		return
	if sense.has_axe:
		_stow_axe(out, threaded, out.figure.affine_inverse() * _axe_stands(sense, to_work))
	# The rope into the device: eyes on the hands
	var clips := ramp(STOWS_AXE, STOWS_AXE + 0.04, threaded)
	var tie := out.hips_at + out.hips * (TIE_IN + Vector3(0.0, 0.05, -0.09))
	var busy := 0.02 * sin(sense.clock * 4.1)
	_reach(out, 0, tie + Vector3(-0.03, 0.10 + busy, -0.05), Vector3(0.2, 0.9, -0.5), Vector3(0.5, -0.2, -1.0), after)
	# The elbow comes down with the hand, to where ClimberRig puts it by itself
	var elbow := out.hips * out.spine * out.chest * Vector3(0.45, -0.75, 0.55)
	_reach(out, 1, tie + Vector3(0.05, 0.01 - busy, 0.0), Vector3(-0.8, 0.4, -0.3), Vector3(-0.3, -0.7, -0.8), clips, 1.0, elbow)
	_look_at(out, tie, after)


## Out of the snow, and over the shoulder onto the pack
func _stow_axe(out: ClimberPose, threaded: float, stands: Vector3) -> void:
	var takes := _during(threaded, 0.77, 0.90, 0.05)
	var lifts := ramp(0.82, 0.87, threaded)
	var near := 1.0 - ramp(0.55, 0.85, Vector2(stands.x, stands.z).length())
	var at := stands.lerp(Vector3(0.24, 1.0, -0.30), 1.0 - near).lerp(Vector3(0.21, 1.50, 0.12), lifts)
	at += Vector3(0.10, 0.0, -0.12) * sin(PI * lifts)
	var thumb := Vector3(-0.2, 0.0, -1.0).lerp(Vector3(-0.2, 0.9, 0.5), lifts)
	var fingers := Vector3(-0.1, -1.0, -0.2).lerp(Vector3(0.0, 0.5, 1.0), lifts)
	_reach(out, 1, at, thumb, fingers, takes, 1.0, Vector3(0.6, -0.2, -0.6) * lifts)
	if lifts >= 1.0:
		# Down again round the shoulder, not through it
		out.hands[1].at += Vector3(0.14, 0.0, -0.22) * sin(PI * takes)
	var bend := takes * (1.0 - lifts) * near
	out.hips_at.y -= 0.16 * bend
	out.spine = out.spine * ClimberPose.turned(-0.45 * bend, 0.0, -0.15 * bend)
	if threaded > 0.80 and threaded < STOWS_AXE:
		var upright := out.hands[1].turn.inverse().slerp(Quaternion.IDENTITY, lifts)
		out.hold(1, &"axe", Transform3D(Basis(upright), Vector3.ZERO))


## The same hands take it apart again: the sling, the piece, the axe
func _strip(sense: ClimberSense, out: ClimberPose, work: Vector3, stripped: float) -> void:
	var slung := _reached >= IN + 0.06
	if slung:
		_rig_sling(sense, out, work, _during(stripped, -0.1, 0.42, 0.06) * ramp(0.4, 1.0, _down), 1.0)
	var tug := 0.05 * sin(sense.clock * 9.0)
	_reach(out, 0, work + Vector3(-0.02, 0.05 + tug, 0.06 + tug), Vector3(0.1, 1.0, -0.2), Vector3(0.4, -0.3, -1.0),
			_during(stripped, 0.42 if slung else PUTS_AXE, 0.60, 0.06))
	var hip := out.hips_at + out.hips * Vector3(-0.21, -0.02, -0.04)
	_reach(out, 0, hip, Vector3(0.6, 0.6, -0.4), Vector3(0.3, -0.9, -0.3), _during(stripped, 0.60, 0.78, 0.08), 0.7)
	if not sense.has_axe:
		return
	if stripped >= TAKES_AXE:
		_lean_on_axe(sense, out, 1.0 - ramp(0.62, 0.72, stripped))
	elif stripped > TAKES_AXE - 0.10:
		_hand_to_axe(sense, out, ramp(TAKES_AXE - 0.09, TAKES_AXE, stripped))
	elif not _axe_is_left(_reached):
		if stripped < PUTS_AXE:
			_lean_on_axe(sense, out, 1.0)
		else:
			_hand_to_axe(sense, out, 1.0 - ramp(PUTS_AXE, PUTS_AXE + 0.07, stripped))


# =============================================================================
# THE ANCHOR: WHAT LIES THERE
# =============================================================================

func _draw_anchor_work(sense: ClimberSense, out: ClimberPose) -> void:
	var far := sense.amount
	var threaded := (far - TESTED) / (1.0 - TESTED)
	var stripped := 1.0 + far if _strips else 0.0
	var to_world := sense.place * Transform3D(Basis(Vector3.UP, _want_yaw), _want_shift)
	var here := sense.place * out.figure
	var spot := Transform3D(Basis(Vector3.UP, _want_yaw), _want_shift) * _rope_place(sense, out)
	spot.y = sense.ground_at(spot)
	var up := (sense.place.basis * sense.normal_at(spot)).normalized()

	_draw_piece(sense, out, to_world, _reached, stripped)
	# The rope beside the climber, less of it the more has gone through. Whoever
	# gets up with nothing made takes it along.
	var takes_it := _moves_on or (_strips and _nothing_set())
	var laid := _down > 0.75 or (_heap_coils > 0 and not takes_it) or far > MADE
	var coils := roundi(7.0 * (1.0 - 0.9 * ramp(0.18, GETS_UP - 0.02, threaded))) if laid and stripped < 0.66 else 0
	_draw_heap(sense.place * spot, up, coils if threaded < GETS_UP + 0.04 else 0)
	var ring := to_world * _ring(_work)
	if far > MADE and far < TESTED:
		# In the hands that try it
		ring = _fist(sense, out, 0)
		_draw_sling(to_world * (_work + Vector3(0.0, -0.075, 0.0)), ring, to_world.basis)
	_top = ring
	_has_top = true
	if threaded <= 0.12 or _strips:
		_rope.hide_rope()
	elif threaded < GETS_UP + 0.04:
		_draw_threading(sense, out, ring, here, up, threaded)
	else:
		_draw_thrown(sense, out, ring, threaded)


## The piece in the hand, in its place, and the sling on it
func _draw_piece(sense: ClimberSense, out: ClimberPose, to_world: Transform3D, made: float, stripped: float) -> void:
	var head := _work + Vector3(0.0, -0.075 * ramp(SET, IN, made), 0.0)
	var shows := made > SWEPT + 0.02 and stripped < 0.52 and _build != Build.LOOP and _build != Build.CUT
	if shows and made < SWEPT + 0.08:
		var fist := _fist(sense, out, 0)
		var into := (to_world.basis * Vector3(0.0, -1.0, -0.25)).normalized()
		_peg.through(PackedVector3Array([fist - into * 0.05, fist + into * 0.10]))
	elif shows:
		_peg.through(PackedVector3Array([to_world * head, to_world * (head + Vector3(0.0, -0.16, -0.04))]))
	else:
		_peg.hide_rope()
	if made < IN + 0.06 or stripped > 0.46:
		_sling.hide_rope()
		return
	_draw_sling(to_world * head, to_world * _ring(_work), to_world.basis)


## From the ring round the piece and back
func _draw_sling(head: Vector3, ring: Vector3, basis: Basis) -> void:
	var points := PackedVector3Array()
	var wide := 0.028
	var round_it := Vector3(0.0, 0.0, -0.02)
	if _build == Build.CUT or _build == Build.LOOP:
		wide = 0.13
		round_it = Vector3(0.0, 0.02, -0.12)
	points.append(ring)
	points.append(head + basis * Vector3(-wide * 0.9, -0.02, 0.02))
	points.append(head + basis * (round_it + Vector3(-wide * 0.7, -0.01, 0.0)))
	points.append(head + basis * (round_it + Vector3(wide * 0.7, -0.01, 0.0)))
	points.append(head + basis * Vector3(wide * 0.9, -0.02, 0.02))
	points.append(ring)
	_sling.through(points)


func _draw_heap(at: Vector3, normal: Vector3, coils: int) -> void:
	var camera := _heap.get_viewport().get_camera_3d() if _heap.is_inside_tree() else null
	var seen_from := camera.global_position.distance_to(at) if camera != null else 0.0
	if coils == _heap_coils and at.distance_squared_to(_heap_at) < 0.0004 \
			and absf(seen_from - _heap_seen_from) <= 0.15 * _heap_seen_from:
		return
	_heap_coils = coils
	_heap_at = at
	_heap_seen_from = seen_from
	if coils <= 0:
		_heap.hide_rope()
		return
	_heap.through(ClimberRope.heap(at, normal, coils))


## Heap, left hand, ring, right hand, and down to where it piles up
func _draw_threading(sense: ClimberSense, out: ClimberPose, ring: Vector3, here: Transform3D, up: Vector3,
		threaded: float) -> void:
	var left := _fist(sense, out, 0)
	var points := ClimberRope.hanging(_heap_at + up * 0.05, left, 0.03, 5)
	points.append(ring)
	if threaded > 0.17:
		var right := _fist(sense, out, 1)
		points.append(right)
		var pile := here * Vector3(0.40, _ground(sense, out.figure, 0.40, 0.05), 0.05)
		points.append(right.lerp(pile, 0.5) + here.basis.x * 0.05)
		points.append_array(ClimberRope.heap(pile, up, 5.0 * ramp(0.2, GETS_UP, threaded) + 0.5, 0.15))
	_rope.through(points)


## Out of the hand, through the air and down the face
func _draw_thrown(sense: ClimberSense, out: ClimberPose, ring: Vector3, threaded: float) -> void:
	var flying := (threaded - THROWS) / 0.09
	var down := sense.place.basis * (sense.downhill if sense.slope > 0.09 else Vector3.BACK)
	if flying <= 0.0:
		_rope.through(ClimberRope.hanging(ring, _fist(sense, out, 1), 0.5, 10))
		return
	var let_go := ring + down * 0.7 + Vector3.UP * 1.1
	var t := minf(flying, 1.0) * 1.1
	var end := let_go + down * 5.5 * t + Vector3.UP * (1.8 * t - 4.9 * t * t)
	end.y = maxf(end.y, _ground_under(sense, end) + 0.03)
	var points := ClimberRope.hanging(ring, end, 0.5 * (1.0 - minf(flying, 1.0)), 12)
	for i in points.size():
		points[i].y = maxf(points[i].y, _ground_under(sense, points[i]) + 0.015)
	if threaded > STOWS_AXE:
		# Taken up from the ground, into the device, and then the brake hand's
		var up := ramp(STOWS_AXE, STOWS_AXE + 0.03, threaded)
		var left := _fist(sense, out, 0)
		var right := _at_hips(sense, out, TIE_IN).lerp(_fist(sense, out, 1), ramp(STOWS_AXE + 0.03, STOWS_AXE + 0.05, threaded))
		left.y = lerpf(_ground_under(sense, left) + 0.02, left.y, up)
		right.y = lerpf(_ground_under(sense, right) + 0.02, right.y, up)
		points = PackedVector3Array([ring, ring.lerp(left, 0.5) + Vector3.DOWN * 0.10 * up, left, right])
		points.append_array(_hang_down(sense, right, sense.normal_at(Vector3.ZERO), 8.0, sense.place_inverse.basis * -down))
	_rope.through(points)


## Height of the ground under a place in the world (as its y)
func _ground_under(sense: ClimberSense, at: Vector3) -> float:
	return sense.ground_at(sense.to_model(at)) + sense.place.origin.y


# =============================================================================
# DOWN THE ROPE: THE FACE
# =============================================================================

func _begin_rappel(sense: ClimberSense) -> void:
	_find_top(sense)
	_read_face(sense, true)
	_yaw = 0.0
	_shift = Vector3.ZERO
	_pace = 0.0
	_apart = 0.5
	_jam = 0.0
	stride = 0.0
	for side in 2:
		var home := _on_face(sense, side, Vector3.ZERO)
		steps[side].down = true
		steps[side].at = home.origin
		steps[side].turn = home.basis.get_rotation_quaternion()


## Where the rope comes from: the anchor that was seen being built, the one the
## game says, or else (a replay entered half way) the first gentle ground above
func _find_top(sense: ClimberSense) -> void:
	if _has_top:
		return
	_has_top = true
	var ropes := _live(sense)
	if ropes != null and ropes.rappel_controller != null and ropes.rappel_controller.active_anchor != null:
		_top = ropes.rappel_controller.active_anchor.position + Vector3.UP * 0.06
		return
	var up := -sense.downhill if sense.downhill != Vector3.ZERO else Vector3.FORWARD
	var at := Vector3(0.0, sense.ground_at(Vector3.ZERO), 0.0)
	var steep := cos(maxf(sense.slope, 0.2))
	var walked := 0.0
	var climbed := 0.0
	while climbed < 16.0 and walked < 9.0:
		var next := at + up * clampf(steep, 0.05, 0.8)
		next.y = sense.ground_at(next)
		var level := Vector2(next.x - at.x, next.z - at.z).length()
		var far := at.distance_to(next)
		if next.y - at.y >= 0.7 * level:
			climbed += far
		elif climbed > 0.0 or sense.activity == ClimberSense.Activity.RAPPEL:
			break
		else:
			# Pulling it down they stand a way off from the foot of the face
			walked += far
		steep = 0.8 * level / far
		at = next
	at += up * 0.9
	at.y = sense.ground_at(at) + 0.06
	if climbed <= 0.0 and sense.activity == ClimberSense.Activity.PULL_ROPE:
		# No face to be seen: it comes from somewhere up there
		at = up * 4.5 + Vector3.UP * 9.0
	_top = sense.to_world(at)


## The face as a plane: between the game's idea of the slope here, which it hangs
## the climber out from, and what the ground really does around them
func _read_face(sense: ClimberSense, at_once: bool) -> void:
	const WIDE := 0.5
	var across := sense.ground_at(Vector3(WIDE, 0.0, 0.0)) - sense.ground_at(Vector3(-WIDE, 0.0, 0.0))
	var along := sense.ground_at(Vector3(0.0, 0.0, WIDE)) - sense.ground_at(Vector3(0.0, 0.0, -WIDE))
	var measured := Vector3(-across, 2.0 * WIDE, -along).normalized()
	var wanted := sense.place.basis * (measured + sense.normal).normalized()
	_face = wanted if at_once else _face.lerp(wanted, 1.0 - exp(-sense.delta * 7.0)).normalized()
	var off := _down_to_face(sense, Vector3.ZERO, _out_of_face(sense))
	_off = off if at_once else lerpf(_off, off, 1.0 - exp(-sense.delta * 12.0))


## The face's normal in the model's space
func _out_of_face(sense: ClimberSense) -> Vector3:
	return sense.place_inverse.basis * _face


## Up along the face (where there is no up: `ahead`, which on the rope is where
## the climber faces)
func _up_the_face(out_of: Vector3, ahead := Vector3.FORWARD) -> Vector3:
	var up := Vector3.UP * ramp(0.10, 0.35, 1.0 - out_of.y * out_of.y) + ahead * 0.15
	return (up - out_of * up.dot(out_of)).normalized()


## Metres from a place of the model's space to the ground along the normal. The
## ground is only known as a height, which on a steep face says little: feel for
## it with a few guesses.
func _down_to_face(sense: ClimberSense, from: Vector3, out_of: Vector3) -> float:
	var near := 0.0
	var over := from.y - sense.ground_at(from)
	var guess := clampf(over * out_of.y, -1.0, 1.0)
	for i in 4:
		var at := from - out_of * guess
		var still := at.y - sense.ground_at(at)
		if absf(still) < 0.01 or is_equal_approx(still, over):
			break
		var next := clampf(guess - still * (guess - near) / (still - over), -1.2, 1.2)
		near = guess
		over = still
		guess = next
	return guess


## A foot's place on the face (world), `ahead` metres (model) from where it is
## when nothing moves: sole flat against it, toes up it and a little out
func _on_face(sense: ClimberSense, side: int, ahead: Vector3) -> Transform3D:
	var s := ClimberPose.SIDE[side]
	var out_of := _out_of_face(sense)
	var up := _up_the_face(out_of)
	var right := up.cross(out_of)
	var at := _feet_middle(out_of, up) + right * (HALF_BRACE * s) - up * (0.05 * s) + ahead + out_of * 0.25
	at -= out_of * _down_to_face(sense, at, out_of)
	# The ground under the boot, as far as it can be trusted
	var local := (sense.normal_at(at) + out_of * 1.5).normalized()
	var toes := (up + right * 0.14 * s)
	toes = (toes - local * toes.dot(local)).normalized()
	return sense.place * Transform3D(Basis(toes.cross(local), local, -toes), at)


## The middle between the feet at rest: straight under the climber on the flat,
## and up from there to where the camera expects them on a wall
func _feet_middle(out_of: Vector3, up: Vector3) -> Vector3:
	var steep := acos(clampf(out_of.y, -1.0, 1.0))
	return -out_of * _off + up * 0.52 * ramp(0.55, 1.65, steep)


# =============================================================================
# DOWN THE ROPE: THE BODY
# =============================================================================

func _go_down(sense: ClimberSense, out: ClimberPose) -> void:
	_read_face(sense, sense.jumped)
	var jammed := sense.is_set(ClimberSense.JAMMED)
	_jam = float(jammed) if sense.jumped else move_toward(_jam, float(jammed), sense.delta * 2.5)
	_walk_down(sense)
	_hang(sense, out)
	_pose_feet(sense, out, _face, 0.075)
	for side in 2:
		out.feet[side].toes = 0.0
	_keep_hold(out)
	_look_down(sense, out)
	if sense.is_set(ClimberSense.BODY_RAPPEL):
		_hands_round_body(sense, out)
	else:
		_hands_on_rope(sense, out)


## Backwards down the face, a foot at a time; when it goes fast, both feet leave
## it together and the climber drops from one touch to the next
func _walk_down(sense: ClimberSense) -> void:
	var out_of := _out_of_face(sense)
	var gone := sense.place_inverse.basis * sense.moved
	gone -= out_of * gone.dot(out_of)
	var going := sense.local_velocity - out_of * sense.local_velocity.dot(out_of)
	_pace = lerpf(_pace, going.length(), 1.0 - exp(-sense.delta * 6.0))
	if _pace < 0.05:
		var homes: Array[Transform3D] = [_on_face(sense, 0, Vector3.ZERO), _on_face(sense, 1, Vector3.ZERO)]
		_shuffle(sense, homes, 0.09)
		return
	var fast := ramp(1.5, 2.6, _pace)
	_apart = lerpf(0.5, 0.12, fast)
	var length := 0.38 + 0.28 * minf(_pace, 1.6) + 0.75 * maxf(_pace - 1.6, 0.0)
	length *= 1.0 - 0.15 * sense.fatigue
	var on_it := lerpf(0.64, 0.27, ramp(0.7, 2.6, _pace))
	stride = fposmod(stride + gone.length() / length, 1.0)
	var way := going.normalized()
	for side in 2:
		var step := steps[side]
		var phase := fposmod(stride + _apart * side, 1.0)
		if step.down:
			var stretched := step.at.distance_to(_on_face_quick(sense, side)) > 0.42
			if phase >= on_it or (stretched and steps[1 - side].down):
				_lift(step)
		if not step.down:
			step.progress = maxf(step.progress, (phase - on_it) / (1.0 - on_it)) if phase >= on_it else 1.0
			var lead := (1.0 - step.progress) * (1.0 - on_it) * length + minf(on_it * length * 0.5, 0.30)
			_aim(step, _on_face(sense, side, way * lead))
			if step.progress >= 1.0:
				_put_down(sense, side)


## Roughly where a foot rests (world), without feeling for the ground
func _on_face_quick(sense: ClimberSense, side: int) -> Vector3:
	var out_of := _out_of_face(sense)
	var up := _up_the_face(out_of)
	return sense.to_world(_feet_middle(out_of, up) + up.cross(out_of) * (HALF_BRACE * ClimberPose.SIDE[side]))


## The weight in the harness: hips low and out from the feet, back nearly upright
func _hang(sense: ClimberSense, out: ClimberPose) -> void:
	var out_of := _out_of_face(sense)
	var up := _up_the_face(out_of)
	var steep := acos(clampf(out_of.y, -1.0, 1.0))
	var level := Vector3(out_of.x, 0.0, out_of.z)
	level = level.normalized() if level.length_squared() > 0.0001 else Vector3.BACK
	var around := sense.is_set(ClimberSense.BODY_RAPPEL)

	# The legs stand off the face by a little less than a right angle
	var tilt := 0.78 * steep
	var leg := Vector3.UP * cos(tilt) + level * sin(tilt)
	var breath := sin(sense.clock * (1.6 + 2.0 * sense.fatigue))
	var walk := ramp(0.05, 0.6, _pace)
	var fast := ramp(1.5, 2.6, _pace)
	var turn := TAU * stride
	var long := LEG - 0.02 * walk - 0.05 * sense.fatigue * walk - (0.10 if around else 0.0)
	out.hips_at = _feet_middle(out_of, up) + leg * long
	# Out from the face between touches, and into the knees at each
	var air := clampf((fposmod(stride + _apart * 0.5, 1.0) - 0.38) / 0.62, 0.0, 1.0)
	out.hips_at += out_of * fast * (0.21 * sin(PI * air) - 0.05)
	out.hips_at.x += (-0.028 * sin(turn) * walk * (1.0 - fast)) \
			+ (0.012 + 0.03 * sense.unsteady) * wander(sense.clock * 0.6, 1.0)
	out.hips_at.y += 0.004 * breath

	# Tugging: the whole body bounces on it
	var tug := _jam * _tugs(sense)
	out.hips_at += Vector3(0.0, -0.05, 0.05) * tug

	# Leaning back most in between: upright on a wall, and on easy ground
	var back := 0.29 * sin(steep * 1.22) - 0.05 * sense.fatigue + 0.10 * tug
	var seat := 0.16 * ramp(0.6, 1.4, steep)
	var side_on := -0.42 if around else 0.0
	out.hips = ClimberPose.turned(back * 0.85 + seat, side_on * 0.6 + 0.05 * sin(turn) * walk, 0.045 * cos(turn) * walk * (1.0 - fast))
	out.spine = ClimberPose.turned(back * 0.15 - seat * 0.9, side_on * 0.25 - 0.04 * sin(turn) * walk, -0.05 * cos(turn) * walk * (1.0 - fast))
	out.chest = ClimberPose.turned(-seat * 0.35 - 0.05 + 0.012 * breath, side_on * 0.15)
	out.shrug = 0.08 + 0.04 * breath + 0.10 * fast


## 0-1: how hard the climber pulls at a jammed rope: a few flicks, then a wait
func _tugs(sense: ClimberSense) -> float:
	var bout := fposmod(sense.clock, 3.1)
	return maxf(sin(sense.clock * 8.6), 0.0) * _during(bout, 0.2, 1.9, 0.3)


## Over the right shoulder to see what comes, and at the rope and the rock else
func _look_down(sense: ClimberSense, out: ClimberPose) -> void:
	var often := 0.35 + 0.45 * ramp(0.1, 1.2, _pace)
	var wants := 1.0 if 0.5 + 0.5 * sin(sense.clock * 1.15 + 1.4 * sin(sense.clock * 0.37)) < often else 0.0
	wants *= 1.0 - _jam
	_look = wants if sense.jumped else lerpf(_look, wants, 1.0 - exp(-sense.delta * 4.5))
	out.spine = out.spine * ClimberPose.turned(-0.05 * _look, -0.10 * _look)
	out.chest = out.chest * ClimberPose.turned(-0.10 * _look, -0.22 * _look, 0.03 * _look)
	var up := lerpf(0.02, 0.42, _jam) + 0.05 * wander(sense.clock, 2.0)
	var left := 0.10 * wander(sense.clock * 0.8, 6.0) * (1.0 - _look)
	out.neck = ClimberPose.turned(lerpf(up * 0.5, -0.26, _look), lerpf(left, -0.42, _look))
	out.head = ClimberPose.turned(lerpf(up * 0.5, -0.42, _look), lerpf(left, -0.62, _look), -0.10 * _look)


## Where the rope comes from (the model's space), as the climber at `to` (too)
## sees it: the last edge it runs over
func _edge_from(sense: ClimberSense, to: Vector3) -> Vector3:
	if not _has_edge or sense.jumped:
		_note_edge(_taut(sense, _top, sense.to_world(to)))
	return sense.to_model(_edge)


func _note_edge(way: PackedVector3Array) -> void:
	_edge = way[way.size() - 2]
	_has_edge = true


## The left hand on the rope above the device, the right one holds the brake
func _hands_on_rope(sense: ClimberSense, out: ClimberPose) -> void:
	var tie := out.hips_at + out.hips * TIE_IN
	var along := (_edge_from(sense, tie) - tie).normalized()
	var device := tie + along * DEVICE_OUT
	var tug := _jam * _tugs(sense)
	var runs := ramp(0.05, 1.0, _pace)

	var high := 0.33 + 0.02 * wander(sense.clock * 0.7, 3.0) + _jam * (0.10 - 0.09 * tug)
	var side := along.cross(Vector3.BACK).normalized() * (0.05 * tug)
	_reach(out, 0, device + along * high + side, along, Vector3(0.45, 0.0, -1.0), 1.0, 1.0, Vector3(-0.35, -1.0, 0.15))

	# Low behind the hip it holds; eased forward and up, it lets the rope run.
	# The hand slides along with it and back, a little at a time.
	var feeds := 0.035 * sin(sense.clock * 2.6 + 0.8 * sin(sense.clock * 0.9)) * runs
	var brake := Vector3(0.265, -0.17, 0.05).lerp(Vector3(0.250, -0.055, -0.045), runs)
	brake += Vector3(0.0, feeds, -0.6 * feeds) + Vector3(0.0, -0.05, 0.05) * tug
	var at := out.hips_at + out.hips * brake
	_reach(out, 1, at, (device - at).normalized(), Vector3(0.05, -1.0, 0.0), 1.0, 1.0, Vector3(0.55, 0.05, 0.9))


## No harness: the rope goes between the legs, round the right hip, up over the
## left shoulder and down the back into the right hand
func _hands_round_body(sense: ClimberSense, out: ClimberPose) -> void:
	var crotch := out.hips_at + out.hips * Vector3(0.0, -0.10, -0.16)
	var along := (_edge_from(sense, crotch) - crotch).normalized()
	var tug := _jam * _tugs(sense)
	_reach(out, 0, crotch + along * (0.50 - 0.08 * tug + 0.02 * wander(sense.clock * 0.7, 3.0)), along,
			Vector3(0.45, 0.0, -1.0), 1.0, 1.0, Vector3(-0.35, -1.0, 0.15))
	var feeds := 0.03 * sin(sense.clock * 2.3) * ramp(0.05, 0.6, _pace)
	var at := out.hips_at + out.hips * Vector3(0.33, -0.14 + feeds, 0.12)
	_reach(out, 1, at, Vector3(-0.5, 0.75, 0.45), Vector3(0.2, -0.9, -0.5), 1.0, 1.0, Vector3(0.8, 0.0, 0.6))


# =============================================================================
# THE ROPE ON THE FACE
# =============================================================================

func _draw_rappel(sense: ClimberSense, out: ClimberPose) -> void:
	var left := _fist(sense, out, 0)
	var right := _fist(sense, out, 1)
	var points := _taut(sense, _top, left)
	_note_edge(points)
	if _jam > 0.0:
		_flick(sense, points)
	var tie := _at_hips(sense, out, TIE_IN)
	if sense.is_set(ClimberSense.BODY_RAPPEL):
		_round_body(sense, out, points)
	else:
		points.append(tie + (left - tie).normalized() * DEVICE_OUT)
		points.append(tie + (left - tie).normalized() * DEVICE_OUT * 0.75 + (right - tie) * 0.12)
	points.append(right)
	points.append_array(_hang_down(sense, right, _out_of_face(sense), _rope_left(sense)))
	_rope.through(points)
	_draw_top(sense, (points[1] - points[0]).normalized())


## The sling the rope hangs from, pulled the way the rope goes
func _draw_top(sense: ClimberSense, to_edge: Vector3) -> void:
	var level := Vector3(to_edge.x, 0.0, to_edge.z)
	level = level.normalized() if level.length_squared() > 0.01 else sense.place.basis.z
	var basis := Basis(Vector3.UP.cross(level), Vector3.UP, level)
	var head := _top - to_edge * 0.19 + Vector3.UP * 0.02
	_draw_sling(head, _top, basis)
	if _build == Build.DRIVE or _build == Build.SCREW:
		_peg.through(PackedVector3Array([head + Vector3.UP * 0.03, head - Vector3.UP * 0.14 - level * 0.03]))


func _rope_left(sense: ClimberSense) -> float:
	var ropes := _live(sense)
	if ropes != null and ropes.rappel_controller != null and ropes.rappel_controller.is_rappelling:
		return clampf(ropes.rappel_controller.rope_remaining + 0.8, 0.8, TAIL)
	return TAIL


## The way a taut rope takes between two places in the world: straight, but over
## the ground and not through it
func _taut(sense: ClimberSense, from: Vector3, to: Vector3) -> PackedVector3Array:
	var points := PackedVector3Array([from])
	var level := Vector3(to.x - from.x, 0.0, to.z - from.z)
	var far := level.length()
	if far > 0.3:
		level /= far
		# Always felt for at the same places, so that the edge does not creep
		var spacing := 0.25
		while far / spacing > 28.0:
			spacing *= 2.0
		var x := spacing
		while x < far - 0.10:
			var at := from + level * x
			at.y = _ground_under(sense, at) + 0.02
			while points.size() > 1 and _sags(points[points.size() - 2], points[points.size() - 1], at):
				points.remove_at(points.size() - 1)
			points.append(at)
			x += spacing
	while points.size() > 1 and _sags(points[points.size() - 2], points[points.size() - 1], to):
		points.remove_at(points.size() - 1)
	points.append(to)
	return points


## Whether `b` lies under the line from `a` to `c`: a taut rope does not go there
static func _sags(a: Vector3, b: Vector3, c: Vector3) -> bool:
	var far := Vector2(c.x - a.x, c.z - a.z).length()
	var t := Vector2(b.x - a.x, b.z - a.z).length() / maxf(far, 0.001)
	return b.y <= lerpf(a.y, c.y, t) + 0.001


## A wave runs up the rope from the hand that flicks it
func _flick(sense: ClimberSense, points: PackedVector3Array) -> void:
	var hand := points[points.size() - 1]
	var edge := points[points.size() - 2]
	points.remove_at(points.size() - 1)
	var long := edge.distance_to(hand)
	var side := sense.place.basis.x
	for i in range(1, WAVE):
		var t := float(i) / WAVE
		# Closer together near the hand, where it is seen
		var up := long * pow(1.0 - t, 1.6)
		var wave := sin(up * 3.2 - sense.clock * 8.6) * _jam * _during(fposmod(sense.clock, 3.1), 0.25, 2.3, 0.4)
		var fade := (1.0 - exp(-up * 3.0)) * exp(-up * 0.22) * clampf((long - up) * 1.5, 0.0, 1.0)
		points.append(hand.lerp(edge, up / maxf(long, 0.01)) + side * wave * fade * 0.07)
	points.append(hand)


## Down from the brake hand: free where the face falls away under it, along the
## face further down. It sways, but where it lies on the rock it lies still.
func _hang_down(sense: ClimberSense, from: Vector3, out_of: Vector3, length: float,
		uphill := Vector3.FORWARD) -> PackedVector3Array:
	var points := PackedVector3Array()
	var normal := sense.place.basis * out_of
	var right := sense.place.basis.x
	var along := -(sense.place.basis * _up_the_face(out_of, uphill))
	var at := from
	var hung := 0.0
	var touches := false
	var piece := 0.10
	while hung < length and points.size() < 26:
		var part := minf(piece, length - hung)
		hung += part
		piece = minf(piece * 1.28, 1.1)
		# From the hand it leaves the way it came through it, then falls
		at += (along if touches else Vector3.DOWN) * part
		var under := (_ground_under(sense, at) + 0.02 - at.y) * maxf(normal.y, 0.05)
		if under > 0.0:
			at += normal * minf(under, 0.6)
			touches = true
		elif under < -0.12:
			touches = false
		var shown := at
		if not touches:
			shown += right * 0.028 * minf(hung, 2.0) * sin(sense.clock * 1.9 - hung * 0.8)
			shown += normal * 0.015 * minf(hung, 2.0) * sin(sense.clock * 1.3 - hung * 0.6 + 1.0)
		else:
			shown += right * 0.05 * sin(at.y * 1.7) * minf(hung * 0.3, 1.0)
		points.append(shown)
		if part < 0.02:
			break
	return points


## The rope round the body, from the left hand to the right one
func _round_body(sense: ClimberSense, out: ClimberPose, points: PackedVector3Array) -> void:
	for at: Vector3 in [Vector3(0.0, -0.10, -0.17), Vector3(0.02, -0.20, -0.02), Vector3(0.10, -0.15, 0.17),
			Vector3(0.21, -0.04, 0.06), Vector3(0.19, 0.03, -0.10)]:
		points.append(_at_hips(sense, out, at))
	# Over the chest, the left shoulder, and down across the pack
	for at: Vector3 in [Vector3(0.08, 1.12, -0.17), Vector3(-0.04, 1.28, -0.16), Vector3(-0.11, 1.44, -0.10),
			Vector3(-0.12, 1.54, 0.04), Vector3(-0.11, 1.57, 0.26), Vector3(-0.05, 1.40, 0.43), Vector3(0.08, 1.15, 0.43),
			Vector3(0.20, 0.97, 0.36), Vector3(0.28, 0.88, 0.22)]:
		points.append(sense.place * (model.transform * model.rig.with_chest(at)))


# =============================================================================
# PULLING THE ROPE DOWN
# =============================================================================

## How it is shared out over 0-1: pulled hand over hand (as far as it comes, when
## it sticks), the end comes free and falls, it is coiled
const STICKS := 0.60
const PULLED := 0.74
const FALLEN := 0.80
const COILS := 0.86


func _begin_pull(sense: ClimberSense) -> void:
	_find_top(sense)
	_yaw = 0.0
	_shift = Vector3.ZERO
	_down = 0.0
	if sense.jumped or not _in_use:
		_place_steps(_standing_homes(sense, _figure()))


## A rope that sticks comes no further than this
func _pulled(sense: ClimberSense) -> float:
	return clampf(sense.amount, 0.0, STICKS if sense.is_set(ClimberSense.JAMMED) else 1.0)


func _pull_down(sense: ClimberSense, out: ClimberPose) -> void:
	var done := _pulled(sense)
	var aside := _during(done, PULLED + 0.005, COILS, 0.025)
	var coils := ramp(COILS - 0.015, COILS + 0.02, done)
	var pulls := ramp(0.02, 0.06, done) * (1.0 - ramp(PULLED - 0.01, PULLED + 0.01, done))
	var want := Vector3(0.30, 0.0, 0.10) * ramp(PULLED, PULLED + 0.03, done)
	_turn_to(sense, 0.0, want)
	if sense.jumped:
		_shift = want
	out.figure = _figure()
	var homes := _standing_homes(sense, Transform3D(out.figure.basis, want))
	if sense.jumped:
		_place_steps(homes)
	else:
		_shuffle(sense, homes)
	_pose_feet(sense, out, Vector3.UP, 0.07)

	# Each arm takes its turn; now and then a longer look up between two pulls
	var beat := sense.clock * 0.92 + 0.35 * sin(sense.clock * 0.61)
	var heave := pulls * absf(sin(PI * beat))
	var breath := sin(sense.clock * (1.7 + 2.0 * sense.fatigue))
	var ground := minf(_ground(sense, out.figure, -HALF_STANCE, 0.0), _ground(sense, out.figure, HALF_STANCE, 0.0))
	out.hips_at = Vector3(0.02 * sin(PI * beat) * pulls, ground + HIP_HEIGHT - 0.035 * heave - 0.05 * aside + 0.003 * breath,
			0.02 + 0.03 * heave)
	out.hips = ClimberPose.turned(0.04 + 0.05 * heave - 0.10 * aside, 0.07 * sin(PI * beat) * pulls)
	out.spine = ClimberPose.turned(0.03 * pulls - 0.12 * aside - 0.12 * coils, 0.10 * sin(PI * beat) * pulls)
	out.chest = ClimberPose.turned(0.02 * pulls - 0.10 * aside - 0.06 * coils + 0.012 * breath, 0.14 * sin(PI * beat) * pulls)
	_keep_hold(out)
	var way := _way_up(sense, out)
	_haul(sense, out, way, beat, pulls)
	_shield(out, aside)
	_coil(sense, out, coils, done)
	_look_up(sense, out, way, pulls, aside, coils)


## Which way the rope goes from the hands (the figure's space): to the last edge
func _way_up(sense: ClimberSense, out: ClimberPose) -> Vector3:
	var hands := Vector3(0.0, 1.15, -0.30)
	var up := (out.figure.affine_inverse() * _edge_from(sense, out.figure * hands) - hands).normalized()
	# Never flatter than one can pull at, nor over the head
	up.y = maxf(up.y, 0.75)
	up.z = minf(up.z, -0.10)
	return up.normalized()


## Hand over hand: down with one, the other already up for the next
func _haul(sense: ClimberSense, out: ClimberPose, way: Vector3, beat: float, weight: float) -> void:
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var t := fposmod(beat * 0.5 + 0.5 * side, 1.0)
		var low := ramp(0.02, 0.52, t) - ramp(0.56, 0.98, t)
		var off := _during(t, 0.55, 0.96, 0.10)
		var middle := out.hips_at + Vector3(0.02 * s, 0.24, -0.27)
		var at := middle + way * lerpf(0.42, -0.22, low) + Vector3(0.09 * s, 0.0, 0.05) * off
		at += _fumble(sense, side) * off
		_reach(out, side, at, way, Vector3(-0.5 * s, 0.1, -1.0), weight, 1.0 - 0.6 * off, Vector3(0.8 * s, -0.7, 0.1))


## Something comes down from above: turned away, an arm before the face
func _shield(out: ClimberPose, weight: float) -> void:
	_reach(out, 0, out.hips_at + Vector3(0.02, 0.66, -0.30), Vector3(1.0, 0.25, 0.0), Vector3(0.3, 0.8, -0.3), weight, 0.7,
			Vector3(-0.9, 0.1, -0.5))
	_reach(out, 1, out.hips_at + Vector3(0.27, 0.12, -0.12), Vector3(-0.3, 0.3, -1.0), Vector3(-0.2, -0.8, -0.5), weight, 0.4)


## Arm's lengths of it laid into the left hand
func _coil(sense: ClimberSense, out: ClimberPose, weight: float, done: float) -> void:
	if weight <= 0.0:
		return
	var t := fposmod(sense.clock / 0.80, 1.0)
	var lay := ramp(0.0, 0.42, t) - ramp(0.50, 0.95, t)
	var left := out.hips_at + Vector3(-0.17, 0.14 + 0.02 * lay, -0.28)
	var far := out.hips_at + Vector3(0.36, -0.12, -0.22)
	var right := far.lerp(left + Vector3(0.06, 0.05, 0.0), lay) + Vector3(0.0, 0.10 * sin(PI * lay), 0.0)
	_reach(out, 0, left, Vector3(0.7, 0.3, -0.7), Vector3(0.4, -0.7, -0.7), weight)
	_reach(out, 1, right + _fumble(sense, 1), Vector3(-0.8, 0.3, -0.4), Vector3(-0.3, -0.7, -0.8), weight, 0.9)
	if done > COILS + 0.03:
		_hold_hank(out, 0)
	out.chest = out.chest * ClimberPose.turned(0.0, (-0.10 + 0.22 * lay) * weight)


func _look_up(sense: ClimberSense, out: ClimberPose, way: Vector3, pulls: float, aside: float, coils: float) -> void:
	# Up the face for the end of the rope, and at the feet where it gathers
	var glance := ramp(0.35, 0.75, sin(sense.clock * 0.9)) * pulls
	var above := out.hips_at + Vector3(0.0, 0.7, 0.0) + way * 3.0
	_look_at(out, above.lerp(Vector3(-0.1, 0.0, -0.8), glance), 1.0 - coils)
	if aside > 0.0:
		out.neck = out.neck.slerp(ClimberPose.turned(-0.30, -0.30, -0.05), aside)
		out.head = out.head.slerp(ClimberPose.turned(-0.32, -0.25, -0.08), aside)
	if coils > 0.0:
		out.neck = out.neck.slerp(ClimberPose.turned(-0.20, 0.10), coils)
		out.head = out.head.slerp(ClimberPose.turned(-0.28, 0.14 * wander(sense.clock, 3.0)), coils)


func _draw_pull(sense: ClimberSense, out: ClimberPose) -> void:
	var done := _pulled(sense)
	var here := sense.place * Vector3(-0.16, sense.ground_at(Vector3(-0.16, 0.0, -0.38)), -0.38)
	var up := (sense.place.basis * sense.normal_at(Vector3(-0.16, 0.0, -0.38))).normalized()
	var gathered := 9.0 * ramp(0.03, PULLED, done) + 3.0 * ramp(PULLED, FALLEN, done)
	gathered *= 1.0 - 0.85 * ramp(COILS + 0.02, 1.0, done)
	_draw_heap(here, up, roundi(gathered))
	var top := _heap_at + up * (0.02 + ClimberRope.COIL_RISE * gathered)

	var left := _fist(sense, out, 0)
	var right := _fist(sense, out, 1)
	if done < PULLED:
		var higher := left if left.y > right.y else right
		var lower := right if left.y > right.y else left
		var strand := _taut(sense, _top, higher)
		_note_edge(strand)
		_other_end(sense, strand, done)
		if done > 0.05:
			# The hand on its way up lets go of it
			strand.append(lower.lerp(higher, 0.5) if lower.distance_to(higher) > 0.75 else lower)
			strand.append_array(ClimberRope.hanging(lower, top, 0.12, 7))
		_rope.through(strand)
	elif done < FALLEN:
		# Let go above, it comes down the face all at once
		var falls := (done - PULLED) / (FALLEN - PULLED)
		var middle := sense.place * Vector3(0.0, 1.0, -0.30)
		var way := _taut(sense, _top, middle)
		way.reverse()
		var long := 0.0
		for i in way.size() - 1:
			long += way[i].distance_to(way[i + 1])
		var strand := ClimberRope.cut(way, long * (1.0 - falls * falls))
		strand.reverse()
		strand.append_array(ClimberRope.hanging(middle.lerp(top, falls), top, 0.10, 5))
		_rope.through(strand)
		_other_strand.hide_rope()
	elif done > COILS:
		_rope.through(_coiling(left, right, top))
		_other_strand.hide_rope()
	else:
		_rope.hide_rope()
		_other_strand.hide_rope()


## Left hand, right hand, and down to the heap
func _coiling(left: Vector3, right: Vector3, heap: Vector3) -> PackedVector3Array:
	var points := ClimberRope.hanging(left, right, 0.25, 7)
	points.append_array(ClimberRope.hanging(right, heap, 0.10, 6))
	return points


## The strand that goes up as the other one comes down: its end climbs the face
func _other_end(sense: ClimberSense, strand: PackedVector3Array, done: float) -> void:
	var long := 0.0
	for i in strand.size() - 1:
		long += strand[i].distance_to(strand[i + 1])
	var left := 1.0 - done / PULLED
	if left <= 0.02:
		_other_strand.hide_rope()
		return
	var beside := ClimberRope.cut(strand, long * left)
	var aside := sense.place.basis.x * 0.10
	for i in range(1, beside.size()):
		beside[i] += aside
	_other_strand.through(beside)
