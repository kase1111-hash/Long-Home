class_name ClimberSkiing
extends ClimberActivity
## On skis and on a snowboard, and down after a crash on them.
##
## The node's heading is where the skis point, which is not always where they are
## going: in a skidded turn and a hockey stop they slide sideways. What the body
## does follows from the forces. It leans until it stands in line with what the
## snow pushes it with (into a turn, back against a stop), the edges go over
## first, then the hips, and the shoulders last and least. Above the hips the
## skier faces down the hill, whatever the skis are doing under them.
##
## Everything stands on the snow as it is under the skis, so the same pose does
## for every slope: `_read_snow` measures it, `_fold` bends the legs over it.


# =============================================================================
# MEASURES
# =============================================================================

## Metres from the sole to the base of a ski, and of the board under its bindings
const SKI_UNDER_SOLE := 0.025
const BOARD_UNDER_SOLE := 0.024
## Half the width of what is stood on, where its edge meets the snow
const SKI_HALF_WIDTH := 0.046
const BOARD_HALF_WIDTH := 0.132
## How deep they press into the snow, firm and soft
const SINK := 0.008
const SINK_SOFT := 0.035
## The snow is felt this far ahead of and behind the feet
const FEEL_ALONG := 0.62
const FEEL_ACROSS := 0.24
## With more air than this under the climber, the legs hang instead of reaching
const HANG := 0.22

## Half the width between the skis: standing, and at speed
const HALF_STANCE := 0.115
const HALF_STANCE_FAST := 0.15

## Middle of the grip to the tip, and how far the tip goes into the snow
const POLE := 1.20
const POLE_STUCK := 0.05

## The leg's own lengths over the sole, for folding it (the rig has the joints)
const HIP_SOCKET := 0.035

## The furthest a turn tips the body over, in radians
const LEAN_MOST := 0.74
const GRAVITY := 9.81

## Bindings on the board: half the distance between them, how far the ankle is
## behind the middle line, and where the toes point (front, back)
const HALF_BINDINGS := 0.26
const ANKLE_BACK := 0.055
## From the top of the board to the sole
const PLATE := 0.012
const BINDING_TURN: Array[float] = [-1.31, -1.78]

## Metres that one push of the poles, one double step uphill, and one push of the
## foot beside the board carry the climber
const PUSH_LENGTH := 1.25
const STRIDE_LENGTH := 0.56
const SKATE_LENGTH := 1.25


# =============================================================================
# THINGS THAT TAKE TIME
# =============================================================================

## A value that follows another like something with weight: slow to start, and a
## little too far at the end
class Spring:
	extends RefCounted
	var value := 0.0
	var rate := 0.0

	func put(at: float) -> void:
		value = at
		rate = 0.0

	func follow(target: float, delta: float, quickness: float, damping := 0.85) -> void:
		var parts := mini(ceili(delta / 0.017), 10)
		for i in parts:
			var part := delta / parts
			rate += ((target - value) * quickness * quickness - rate * 2.0 * damping * quickness) * part
			value += rate * part


## A ski pole. `reach` 0: trailing from the hand; 1: its tip is at a spot on the
## snow, which stays where it is in the world for as long as the pole is `stuck`
class Pole:
	extends RefCounted
	var reach := 0.0
	var stuck := false
	var in_world := Vector3.ZERO
	var spot := Vector3.ZERO
	## Planted for a turn: seconds since the swing began, or -1
	var turn_time := -1.0


# =============================================================================
# STATE
# =============================================================================

## The snow under the skis (model space): its fall along them (down ahead is
## negative) and across them (up to the right is positive), in radians
var _along := 0.0
var _across := 0.0
var _middle := Vector3.ZERO
## Turns a flat thing so that it lies on that snow
var _snow := Quaternion.IDENTITY

## The body over the skis: tipped to the left (radians), first the edges (against
## the snow), then the hips, then the shoulders
var _edge := Spring.new()
var _lean := Spring.new()
var _shoulders := Spring.new()
## How far the legs are folded: 0 nearly straight, 1 sitting on the heels
var _crouch := Spring.new()
## Which way the chest and the head look, from straight along the skis (left +)
var _chest_yaw := Spring.new()
var _head_yaw := Spring.new()
## Arms thrown up and out by a jolt
var _arms := Spring.new()

## Where the climber is heading as a whole, down the hill (world, level)
var _course := Vector3.FORWARD
## 0-1: gliding, turning one way and the other, skidding, braking, in the air
var _glide := 0.0
var _busy := 0.0
var _skid := 0.0
var _brake := 0.0
var _air := 0.0
## 0-1: what is being done
var _still := 0.0
var _tuck := 0.0
var _poling := 0.0
var _climb := 0.0

## Metres gone, for the shaking of the snow
var _gone := 0.0
## Double steps uphill, or pushes beside the board, so far
var _stride := 0.0
var _stride_before := 0.0
## Pushing along with both poles: how far through the push, and back again
var _push := 0.0
var _pushing := false
## Treading the skis round on the spot
var _tread := 0.0
var _turn_side := 0.0
## The side a crash throws the climber to
var _fall_side := 1.0

var _poles: Array[Pole] = [Pole.new(), Pole.new()]
var _lying := ClimberPose.new()
var _gathered := ClimberPose.new()

## Skiing already: what follows carries on from it
var _riding := false
## Nothing to carry on from: be there at once
var _at_once := true

## Where the back's joints are at rest
var _hips_rest := Vector3(0.0, 0.95, 0.0)
var _spine_rest := Vector3(0.0, 1.05, 0.005)
var _ribs_rest := Vector3(0.0, 1.18, 0.01)
var _chest_rest := Vector3(0.0, 1.31, 0.01)


func setup(climber: ClimberModel, on_planted: Callable) -> void:
	super.setup(climber, on_planted)
	_hips_rest = _rest_of(&"Hips", _hips_rest)
	_spine_rest = _rest_of(&"Spine", _spine_rest)
	_ribs_rest = _rest_of(&"Chest", _ribs_rest)
	_chest_rest = _rest_of(&"UpperChest", _chest_rest)


func _rest_of(bone: StringName, otherwise: Vector3) -> Vector3:
	var index := model.skeleton.find_bone(bone)
	return model.skeleton.get_bone_global_rest(index).origin if index >= 0 else otherwise


func enter(sense: ClimberSense, _shown: ClimberPose) -> void:
	if sense.jumped or not _riding:
		_at_once = true
		_push = 0.0
		_pushing = false
		_turn_side = 0.0
		for pole in _poles:
			pole.reach = 0.0
			pole.stuck = false
			pole.turn_time = -1.0
	_riding = true
	if sense.activity == ClimberSense.Activity.CRASHED:
		_choose_fall_side(sense)


func leave() -> void:
	_riding = false


func ease_in(sense: ClimberSense, before: ClimberSense.Activity) -> float:
	if sense.activity == ClimberSense.Activity.CRASHED:
		return 0.22
	match before:
		ClimberSense.Activity.CRASHED:
			return 0.35
		ClimberSense.Activity.GEAR, ClimberSense.Activity.REST:
			return 0.6
		ClimberSense.Activity.TUMBLE, ClimberSense.Activity.ARREST, ClimberSense.Activity.ROLL_OVER:
			return 0.8
	return 0.35


func pose(sense: ClimberSense, out: ClimberPose) -> void:
	var on_board := sense.footwear == GameEnums.Footwear.SNOWBOARD or sense.activity == ClimberSense.Activity.BOARD
	_read_snow(sense)
	_read_ride(sense, on_board)
	if on_board:
		_ride_board(sense, out)
	else:
		_ski(sense, out)
	if sense.activity == ClimberSense.Activity.CRASHED:
		if on_board:
			_fall_off_board(sense, out)
		else:
			_fall_on_skis(sense, out)
	_at_once = false


# =============================================================================
# READING THE SNOW AND THE RIDE
# =============================================================================

func _ground(sense: ClimberSense, at: Vector3) -> float:
	return sense.ground_at(at) + maxf(sense.height - HANG, 0.0)


func _read_snow(sense: ClimberSense) -> void:
	var ahead := sense.ground_at(Vector3(0.0, 0.0, -FEEL_ALONG))
	var behind := sense.ground_at(Vector3(0.0, 0.0, FEEL_ALONG))
	var right := sense.ground_at(Vector3(FEEL_ACROSS, 0.0, 0.0))
	var left := sense.ground_at(Vector3(-FEEL_ACROSS, 0.0, 0.0))
	var along := atan((ahead - behind) / (2.0 * FEEL_ALONG))
	var across := atan((right - left) / (2.0 * FEEL_ACROSS) * cos(along))
	# A crease in the snow does not tip the skis over in one frame
	_along = _near(_along, clampf(along, -1.0, 1.0), sense.delta, 45.0)
	_across = _near(_across, clampf(across, -1.0, 1.0), sense.delta, 45.0)
	_snow = Quaternion(Vector3.RIGHT, _along) * Quaternion(Vector3.BACK, _across)


## What the climber is doing, and what pushes them
func _read_ride(sense: ClimberSense, on_board: bool) -> void:
	var delta := sense.delta
	var crashed := sense.activity == ClimberSense.Activity.CRASHED
	var ahead := -sense.local_velocity.z
	var aside := sense.local_velocity.x
	var tucked := sense.is_set(ClimberSense.TUCKED) and not crashed
	var sideways := absf(aside) / maxf(sense.speed, 1.0)
	var skid := 0.0 if crashed else maxf(sense.amount, ramp(0.25, 0.95, sideways))
	_skid = _near(_skid, skid, delta, 9.0)
	_glide = _near(_glide, ramp(0.3, 3.0, sense.speed), delta, 6.0)
	_brake = _near(_brake, 1.0 if sense.is_set(ClimberSense.BRAKING) else 0.7 * ramp(0.7, 1.0, skid), delta, 7.0)
	_air = _near(_air, ramp(0.25, 0.6, sense.height), delta, 9.0)
	_gone += sense.speed * delta

	# W does three things: a tuck, poling along the flat, stepping uphill
	# (and the last gets nowhere when it is too steep: then they stand)
	var stuck := sense.speed < 0.08 and _along > 0.14
	var uphill := tucked and not stuck and sense.speed < 1.4 and _along > 0.09
	var flat := tucked and not uphill and sense.speed < 4.5 and absf(_along) < 0.14
	_climb = _near(_climb, 1.0 if uphill else 0.0, delta, 6.0)
	_poling = _near(_poling, 1.0 if flat else 0.0, delta, 6.0)
	_tuck = _near(_tuck, ramp(4.5, 10.0, sense.speed) if tucked and not flat and not uphill else 0.0, delta, 4.0)
	var standing := sense.speed < 0.35 and absf(sense.turning) < 0.3 and (stuck or not tucked)
	_still = _near(_still, 1.0 if standing else 0.0, delta, 3.0 if standing else 8.0)

	var swinging := ramp(0.25, 1.1, absf(sense.turning)) * _glide
	_busy = _near(_busy, swinging, delta, 3.5 if swinging > _busy else 0.8)

	_read_lean(sense, ahead, aside, on_board)
	_read_course(sense)


## The way the snow pushes the climber sideways, and the lean that answers it
func _read_lean(sense: ClimberSense, ahead: float, aside: float, on_board: bool) -> void:
	var delta := sense.delta
	# The turn of the skis tells of the push before it is felt; no edge gives
	# more than about this much
	var pull := 0.55 * clampf(sense.turning * ahead, -8.5, 8.5) - 0.45 * clampf(sense.push.x, -10.0, 10.0)
	var lean := LEAN_MOST * tanh(atan(pull / GRAVITY) / LEAN_MOST)
	lean *= 1.0 - _air
	_time_pole_plant(sense, lean)
	# Tired legs and bad balance come late and go over too far
	var quick := 1.0 - 0.25 * sense.fatigue - 0.2 * sense.unsteady
	_spring(_lean, lean, delta, 8.0 * quick, 0.80)
	_spring(_shoulders, lean, delta, 5.5 * quick, 0.80)

	# Edges: flat to the resultant and a little more, on the uphill side when
	# the snow slopes across; when sliding sideways only so much that the
	# leading edge does not catch
	var edge := lean * 1.15 - _across * 1.15
	var against := signf(aside) if absf(aside) > 0.15 else -signf(_across)
	var skidding := against * (0.20 + 0.30 * _brake)
	edge = lerpf(edge, skidding, 0.75 * ramp(0.15, 0.7, _skid) * ramp(0.2, 1.0, sense.speed))
	edge *= 1.0 - _air
	var steepest := 1.0 if on_board else 0.85
	_spring(_edge, clampf(edge, -steepest, steepest), delta, 13.0, 0.9)

	# Loaded through the turn, light between two
	var loaded := clampf(absf(lean) / 0.5, 0.0, 1.0)
	var crouch := lerpf(0.05, 0.30, _glide) + 0.12 * ramp(8.0, 20.0, sense.speed)
	crouch += _busy * (0.24 * loaded * loaded - 0.17 * (1.0 - loaded))
	crouch += 0.24 * _brake * _glide + 0.10 * ramp(0.35, 0.65, sense.slope) + 0.08 * sense.unsteady
	crouch += 0.15 * _air
	crouch = lerpf(crouch, 0.95 - 0.12 * sense.fatigue, _tuck)
	# A hollow presses the climber down, a crest lifts them
	crouch += clampf(sense.push.dot(sense.normal) * 0.035, -0.16, 0.45)
	_spring(_crouch, clampf(crouch, 0.02, 1.0), delta, 10.0, 0.6)
	_spring(_arms, clampf(absf(sense.push.y) * 0.03 + sense.unsteady + sense.slip, 0.0, 1.0) + 0.6 * _air, delta, 8.0, 0.6)


## Down the hill, and where the climber is going: what the chest turns to
func _read_course(sense: ClimberSense) -> void:
	var level := Vector3(sense.local_velocity.x, 0.0, sense.local_velocity.z)
	var course := sense.downhill * ramp(0.08, 0.28, sense.slope)
	course += level / maxf(sense.speed, 1.0) * (0.3 + 1.2 * _skid)
	course += Vector3.FORWARD * (0.35 + 1.2 * (1.0 - _glide) * (1.0 - ramp(0.08, 0.28, sense.slope)))
	if course.length_squared() < 0.01:
		course = Vector3.FORWARD
	var world := (sense.place.basis * course.normalized())
	_course = world if _at_once else _course.lerp(world, 1.0 - exp(-sense.delta * 3.0))
	var here := sense.place_inverse.basis * _course
	var off := atan2(-here.x, -here.z)
	# Skis pointing back up the hill: nobody turns that far
	off *= ramp(PI, 2.0, absf(off))
	var share := maxf(lerpf(0.32, 0.80, _busy), 0.62 * maxf(_brake, _skid))
	share *= 1.0 - 0.85 * maxf(_tuck, maxf(_poling, _climb))
	_spring(_chest_yaw, clampf(off * share, -0.82, 0.82), sense.delta, 6.5)
	_spring(_head_yaw, clampf(off * lerpf(0.75, 0.95, _glide), -1.25, 1.25), sense.delta, 7.5)


# =============================================================================
# ON SKIS
# =============================================================================

func _ski(sense: ClimberSense, out: ClimberPose) -> void:
	_time_steps(sense)
	_lay_skis(sense, out)
	_stand_on_skis(sense, out)
	_hold_poles(sense, out)


## Steps uphill go with the way, treading round with the turn
func _time_steps(sense: ClimberSense) -> void:
	_step_on(sense, STRIDE_LENGTH)
	if _climb > 0.5:
		_hear_step(ClimberPose.LEFT, 0.0)
		_hear_step(ClimberPose.RIGHT, 0.5)
	_tread = fposmod(_tread + minf(absf(sense.turning) * 1.6, 2.4) * 0.5 * sense.delta, 1.0)


## The double steps go with the way
func _step_on(sense: ClimberSense, length: float) -> void:
	_stride_before = _stride
	_stride = fposmod(_stride + maxf(-sense.local_velocity.z, 0.0) * sense.delta / length, 1.0)


## Tell of a foot that has just come down, if it does so at this point of the
## stride
func _hear_step(side: int, down_at: float) -> void:
	if planted.is_valid() and fposmod(_stride - down_at, 1.0) < fposmod(_stride_before - down_at, 1.0):
		planted.call(side)


## Both skis on the snow, on their edges, side by side or in a V
func _lay_skis(sense: ClimberSense, out: ClimberPose) -> void:
	var half := lerpf(HALF_STANCE, HALF_STANCE_FAST, _glide) + 0.02 * ramp(0.3, 0.6, sense.slope) + 0.02 * sense.unsteady
	# The skis part to a V going straight up, or they would slip back
	var splay := 0.24 * _climb * ramp(0.09, 0.30, _along)
	half = lerpf(half, 0.14 + splay * 0.55, _climb)
	# The uphill ski, and the one on the inside of a turn, is a little ahead
	var lead := clampf(0.16 * _across - 0.13 * _lean.value, -0.09, 0.09)
	var treading := ramp(0.35, 1.0, absf(sense.turning)) * (1.0 - _glide)
	_middle = Vector3.ZERO
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var foot := out.feet[side]
		var stepped := _step_of(side)
		var at := Vector3(s * half * cos(_across), 0.0, -s * lead + stepped.x * _climb + _slide_idly(sense, side))
		at.y = _ground(sense, at)
		_middle += at * 0.5
		var tread := maxf(sin(TAU * (_tread + 0.5 * side)), 0.0) * treading
		var edge := _edge.value - s * splay * 0.7
		foot.turn = _snow * Quaternion(Vector3.UP, -s * splay) \
				* Quaternion(Vector3.RIGHT, 0.06 * tread) * Quaternion(Vector3.BACK, edge)
		foot.at = at + _snow * Vector3(0.0, _over_snow(sense, edge, SKI_UNDER_SOLE, SKI_HALF_WIDTH) \
				+ 0.06 * tread + stepped.y * _climb, 0.0)
		# The boot holds shin and ski in one line: the knee goes where they point
		foot.knee = foot.turn * Vector3(0.10 * s * _tuck, 0.55, -1.0)
		foot.toes = 0.0


## Standing about, a skier slides a ski forward and back now and then
func _slide_idly(sense: ClimberSense, side: int) -> float:
	var turns := sense.clock / 13.0 + 0.5 * side + 0.3
	var t := fposmod(turns, 1.0) / 0.17
	if t > 1.0:
		return 0.0
	return -0.11 * sin(TAU * t) * sin(PI * t) * _still * (1.0 - ramp(0.10, 0.30, absf(_across) + absf(_along)))


## One ski's place in the step uphill: ahead of the climber (x, metres, back is
## positive) and off the snow (y). On the snow it stays where it is.
func _step_of(side: int) -> Vector2:
	const DOWN := 0.64
	var reach := 0.5 * DOWN * STRIDE_LENGTH
	var phase := fposmod(_stride + 0.5 * side, 1.0)
	if phase < DOWN:
		return Vector2(-reach + 2.0 * reach * phase / DOWN, 0.0)
	var t := (phase - DOWN) / (1.0 - DOWN)
	return Vector2(reach - 2.0 * reach * ramp(0.0, 1.0, t), 0.055 * sin(PI * t))


## How high the middle of the sole is over the snow, with a ski on this edge
func _over_snow(sense: ClimberSense, edge: float, under: float, half_width: float) -> float:
	var soft := sense.surface in [GameEnums.SurfaceType.SNOW_SOFT, GameEnums.SurfaceType.SNOW_POWDER]
	return under * cos(edge) + half_width * absf(sin(edge)) - (SINK_SOFT if soft else SINK)


## Hips over a folded leg: x how far behind the ankle, y how far above the sole
static func _fold(crouch: float) -> Vector2:
	var shin := lerpf(0.16, 0.50, crouch)
	var thigh := lerpf(0.20, 1.33, crouch)
	return Vector2(ClimberRig.UPPER_LEG * sin(thigh) - ClimberRig.LOWER_LEG * sin(shin),
			ClimberRig.ANKLE + ClimberRig.LOWER_LEG * cos(shin) + ClimberRig.UPPER_LEG * cos(thigh) + HIP_SOCKET)


## The snow's own trembling through the legs, more the faster it goes by
func _rattle(sense: ClimberSense) -> float:
	var along := _gone * 1.9
	var strength := 0.035 * ramp(3.0, 14.0, sense.speed) * (1.0 - _air)
	return strength * (0.5 * sin(along) + 0.3 * sin(along * 1.73 + 1.0) + 0.2 * sin(along * 2.9 + 2.0))


func _stand_on_skis(sense: ClimberSense, out: ClimberPose) -> void:
	var breath := sin(sense.clock * (1.4 + 1.8 * sense.fatigue + 0.8 * _glide))
	var push := _crunch() * _poling
	var crouch := _crouch.value + _rattle(sense) + 0.12 * _climb
	crouch = clampf(lerpf(crouch, 0.02 + 0.45 * push, _poling), 0.0, 1.0)
	var fold := _fold(crouch)
	var lean := _lean.value
	# Gliding, one stands square to the snow; standing still, upright
	var forward := _along * (0.75 * _glide if _along < 0.0 else 0.0) - 0.10 * _climb * ramp(0.05, 0.3, _along)
	forward -= 0.15 * _poling * (1.0 - _crunch())
	# Tired skiers end up sitting back
	var back := fold.x + 0.045 * sense.fatigue * _glide
	var stance := Quaternion(Vector3.BACK, lean) * Quaternion(Vector3.RIGHT, forward)
	out.hips_at = _middle + stance * Vector3(0.0, fold.y, back)
	# The weight is on the outside ski, and across a slope on the lower one
	out.hips_at.x += 0.10 * _across * (1.0 - 0.5 * _still) - 0.05 * sense.limp * _still
	out.hips_at.x += _shift_weight(sense)
	out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out) - 0.004)

	# The back folds over the thighs so that the weight stays over the boots
	var bend := asin(clampf((0.07 + back) / 0.42, 0.0, 0.95)) - forward * 0.45
	bend = lerpf(bend, 1.22 - 0.12 * sense.fatigue, _tuck)
	bend = lerpf(bend, 0.16 + 0.95 * push, _poling)
	bend += 0.10 * sense.fatigue + 0.16 * _climb * ramp(0.05, 0.3, _along) + 0.012 * breath
	var yaw := _chest_yaw.value + 0.16 * wander(sense.clock * 0.6 - 0.5, 3.0) * _still
	var hips := _turned(lean * 0.70 + 0.05 * _across, yaw * 0.42, -bend * 0.62)
	var chest := _turned(_shoulders.value * 0.28 + 0.24 * _across, yaw, -bend)
	_stack(out, hips, chest, _look(sense, breath))
	out.shrug = 0.08 + 0.05 * breath + 0.25 * _tuck + 0.15 * sense.unsteady


## Standing, the weight goes from one leg to the other; stepping, it must
func _shift_weight(sense: ClimberSense) -> float:
	var idle := wander(sense.clock * 0.55, 6.0)
	var stepping := cos(TAU * (_stride - 0.32)) * -0.06
	return idle * lerpf(0.050, 0.015, ramp(0.1, 0.4, absf(_across))) * _still + stepping * _climb


## Which way the head is turned: level, down the hill, and round about when there
## is time for it
func _look(sense: ClimberSense, breath: float) -> Quaternion:
	var yaw := _head_yaw.value
	yaw += 0.75 * wander(sense.clock * 0.6, 3.0) * _still + 0.10 * wander(sense.clock * 0.9, 5.0) * (1.0 - _still)
	var down := 0.12 + 0.35 * sense.slope * maxf(-sense.downhill.z, 0.0) - 0.10 * _tuck
	down += 0.25 * _crunch() * _poling + 0.10 * sense.fatigue + 0.10 * _climb + 0.02 * breath
	down += 0.10 * wander(sense.clock * 0.5, 7.0) * _still
	return _turned(_shoulders.value * 0.12, yaw, -down)


## Bend the back and neck so that hips, chest and head are turned like this
func _stack(out: ClimberPose, hips: Quaternion, chest: Quaternion, head: Quaternion) -> void:
	out.hips = hips
	var back := hips.inverse() * chest
	out.spine = Quaternion.IDENTITY.slerp(back, 0.62)
	out.chest = Quaternion.IDENTITY.slerp(back, 0.38)
	var neck := chest.inverse() * head
	# No further than a neck goes
	var angle := neck.get_angle()
	angle = minf(angle, TAU - angle)
	if angle > 1.25:
		neck = Quaternion.IDENTITY.slerp(neck, 1.25 / angle)
	out.neck = Quaternion.IDENTITY.slerp(neck, 0.42)
	out.head = Quaternion.IDENTITY.slerp(neck, 0.58)


# =============================================================================
# POLES
# =============================================================================

## Both hands on their poles, and the poles where they are of use
func _hold_poles(sense: ClimberSense, out: ClimberPose) -> void:
	var chest := _chest_place(out)
	_push_along(sense)
	for side in 2:
		var pole := _poles[side]
		var wish := _hand_wish(sense, chest, side)
		var trail := _trail(sense, side)
		_plant(sense, side, wish)
		var spot := sense.to_model(pole.in_world) if pole.stuck else pole.spot
		var reach := pole.reach * pole.reach * (3.0 - 2.0 * pole.reach)
		if _climb > 0.01:
			spot = spot.lerp(_climbing_spot(sense, side), _climb)
			reach = lerpf(reach, 1.0, _climb)
		var fist := wish
		var way := trail
		if reach > 0.0:
			var down := spot - wish
			down = down.normalized() if down.length_squared() > 0.01 else Vector3.DOWN
			# It is longer than the hand is high: it swings round by the outside
			var halfway := sin(PI * reach)
			fist = wish.lerp(spot - down * POLE, reach) + Vector3(0.0, 0.08 * halfway, 0.0)
			way = (trail.lerp(down, reach) + Vector3(0.55 * ClimberPose.SIDE[side] * halfway, 0.0, 0.0)).normalized()
		if reach < 1.0:
			way = _over_the_snow(sense, fist, way, 0.03 - (POLE_STUCK + 0.03) * reach)
		_put_hand(out, chest, side, fist, way)


## The way of a pole from the fist, raised if its tip would go through the snow
func _over_the_snow(sense: ClimberSense, fist: Vector3, way: Vector3, above: float) -> Vector3:
	for attempt in 2:
		var tip := fist + way * POLE
		var lowest := sense.ground_at(tip) + above
		if tip.y >= lowest:
			break
		var down := clampf((lowest - fist.y) / POLE, -1.0, 0.6)
		var level := Vector3(way.x, 0.0, way.z)
		level = level.normalized() if level.length_squared() > 0.0001 else Vector3.BACK
		way = level * sqrt(1.0 - down * down) + Vector3(0.0, down, 0.0)
	return way


## Between two poses a pole can end up in the snow: out of it again
func _lift_poles(sense: ClimberSense, out: ClimberPose) -> void:
	var chest := _chest_place(out)
	var turn := chest.basis.get_rotation_quaternion()
	for hand in out.hands:
		var fist := chest.origin + chest.basis * (hand.at - _chest_rest)
		var way := turn * hand.turn * Vector3.BACK
		var clear := _over_the_snow(sense, fist, way, -POLE_STUCK)
		if not clear.is_equal_approx(way):
			hand.turn = (turn.inverse() * Quaternion(way, clear) * turn * hand.turn).normalized()


## Where a hand wants to be: in front and apart, whatever the back does
func _hand_wish(sense: ClimberSense, chest: Transform3D, side: int) -> Vector3:
	var s := ClimberPose.SIDE[side]
	var level := Basis(Vector3.UP, _chest_yaw.value * 0.9)
	var loose := _arms.value
	var at := Vector3(s * (0.33 + 0.10 * loose), -0.23 - 0.05 * sense.fatigue + 0.12 * loose, -0.38 + 0.05 * sense.fatigue)
	# In a turn the inside hand is held up, or the slope would be in its way
	at.y -= 0.05 * s * _lean.value
	at += Vector3(0.0, 0.02 * wander(sense.clock * 1.3 + side, 2.0 + side), 0.02 * wander(sense.clock * 1.1, 4.0 + side)) * (0.5 + loose)
	at = at.lerp(Vector3(s * 0.27, -0.16, -0.27), _still)
	at -= (level.inverse() * sense.push).limit_length(12.0) * 0.004
	var pole := _poles[side]
	if pole.turn_time >= 0.0:
		at += Vector3(s * 0.03, 0.05, -0.12) * pole.reach
	if _tuck > 0.0:
		at = at.lerp(Vector3(s * 0.045, 0.03, -0.47), _tuck)
	if _climb > 0.0:
		var swing := _step_of(1 - side).x
		at = at.lerp(Vector3(s * 0.27, -0.24, -0.26 + swing * 0.8), _climb)
	var place := chest.origin + level * at
	if _poling > 0.0:
		place = place.lerp(_poling_hand(side), _poling)
	place.y = maxf(place.y, sense.ground_at(place) + 0.34)
	return place


## The way a pole points when nothing is done with it: down and back
func _trail(sense: ClimberSense, side: int) -> Vector3:
	var s := ClimberPose.SIDE[side]
	var way := Vector3(s * 0.20, -0.85, 0.42).lerp(Vector3(s * 0.17, -0.55, 0.82), _glide)
	# With the chest, but not in between the skis
	var yaw := _chest_yaw.value * 0.6
	way = Basis(Vector3.UP, yaw if yaw * s < 0.0 else yaw * 0.2) * way
	# Under the arms, past the hips
	way = way.lerp(Vector3(s * 0.235, -0.10, 0.97), _tuck)
	way.z -= 0.25 * _air
	way += Vector3(s * 0.05 * wander(sense.clock * 1.7, 1.0 + side), 0.0, 0.0)
	return way.normalized()


## Stick a pole in and take it out again: to stand, or to turn round it
func _plant(sense: ClimberSense, side: int, wish: Vector3) -> void:
	var pole := _poles[side]
	if _poling > 0.5:
		return
	var s := ClimberPose.SIDE[side]
	if pole.turn_time >= 0.0:
		_plant_for_turn(sense, pole, s, wish)
		return
	var home := Vector3(s * 0.40, 0.0, -0.17 - 0.05 * s)
	home.y = sense.ground_at(home) - POLE_STUCK
	if pole.stuck and (_still < 0.5 or sense.to_model(pole.in_world).distance_to(home) > 0.30):
		_let_go(sense, pole)
	if pole.stuck:
		return
	if _still > 0.6:
		pole.spot = home
		pole.reach = _go(pole.reach, 1.0, sense.delta / 0.5)
		if pole.reach >= 1.0:
			_stick(sense, pole)
	else:
		pole.reach = _go(pole.reach, 0.0, sense.delta / 0.35)


## The inside pole, touched to the snow as the edges change
func _plant_for_turn(sense: ClimberSense, pole: Pole, s: float, wish: Vector3) -> void:
	const SWING := 0.17
	pole.turn_time += sense.delta
	if pole.stuck:
		var off := sense.to_model(pole.in_world) - wish
		if off.z > 0.45 or off.length() > POLE + 0.50 or pole.turn_time > 0.6:
			_let_go(sense, pole)
	elif pole.turn_time < SWING + 0.1 and pole.reach < 1.0:
		var ahead := Vector3(wish.x + s * 0.03, 0.0, wish.z - 0.40)
		ahead.y = sense.ground_at(ahead) - POLE_STUCK
		# As far off as the pole is long
		var down := wish.y - ahead.y
		ahead.z = wish.z - sqrt(clampf(POLE * POLE - down * down - 0.015, 0.03, 0.55))
		pole.spot = ahead
		pole.reach = _go(pole.reach, 1.0, sense.delta / SWING)
		if pole.reach >= 1.0:
			_stick(sense, pole)
	else:
		pole.reach = _go(pole.reach, 0.0, sense.delta / 0.32)
		if pole.reach <= 0.0:
			pole.turn_time = -1.0


## A new turn: the pole on its inside goes in
func _time_pole_plant(sense: ClimberSense, lean: float) -> void:
	if absf(lean) < 0.09 or signf(lean) == _turn_side:
		return
	_turn_side = signf(lean)
	if _at_once or _tuck > 0.3 or sense.is_set(ClimberSense.BRAKING) or _air > 0.3 or sense.speed < 2.0 or sense.speed > 17.0:
		return
	var pole := _poles[ClimberPose.LEFT if lean > 0.0 else ClimberPose.RIGHT]
	if pole.turn_time < 0.0:
		pole.turn_time = 0.0
		pole.stuck = false


func _stick(sense: ClimberSense, pole: Pole) -> void:
	pole.stuck = true
	pole.reach = 1.0
	pole.in_world = sense.to_world(pole.spot)


func _let_go(sense: ClimberSense, pole: Pole) -> void:
	pole.stuck = false
	pole.spot = sense.to_model(pole.in_world)


# =============================================================================
# POLING ALONG, STEPPING UP
# =============================================================================

## Both poles at once: reach, fall onto them, push through to behind the hips,
## and swing up again
func _push_along(sense: ClimberSense) -> void:
	if _poling < 0.5:
		if _pushing:
			_pushing = false
			for pole in _poles:
				_let_go(sense, pole)
		_push = _go(_push, 0.0, sense.delta / 0.4)
		return
	if _pushing:
		var way := maxf(-sense.local_velocity.z, 0.0) * sense.delta
		_push = minf(_push + maxf(way / PUSH_LENGTH, sense.delta * 0.85), 1.0)
		if _push >= 1.0:
			_pushing = false
			for pole in _poles:
				_let_go(sense, pole)
		return
	_push = _go(_push, 0.0, sense.delta / (0.62 + 0.25 * sense.fatigue))
	for side in 2:
		var pole := _poles[side]
		pole.turn_time = -1.0
		if _push > 0.35:
			pole.reach = _go(pole.reach, 0.0, sense.delta / 0.22)
			continue
		var spot := Vector3(ClimberPose.SIDE[side] * 0.31, 0.0, -0.06)
		spot.y = sense.ground_at(spot) - POLE_STUCK
		pole.spot = spot
		pole.reach = 1.0 - _push / 0.35
		if _push <= 0.0:
			_stick(sense, pole)
	if _push <= 0.0:
		_pushing = true


## How far the back is folded onto the poles: it goes first, the arms follow
func _crunch() -> float:
	return ramp(0.0, 0.62, _push) if _pushing else ramp(0.05, 0.95, _push)


func _poling_hand(side: int) -> Vector3:
	var s := ClimberPose.SIDE[side]
	var up := Vector3(s * 0.23, 1.22, -0.50)
	var through := Vector3(s * 0.27, 0.70 if _pushing else 0.62, -0.10)
	var behind := Vector3(s * 0.31, 0.74, 0.36)
	var t := _push if _pushing else ramp(0.0, 1.0, _push)
	return _middle + up.lerp(through, t).lerp(through.lerp(behind, t), t)


## Going up, each pole goes with the other side's ski, and stays where it is in
## the snow while that one does
func _climbing_spot(sense: ClimberSense, side: int) -> Vector3:
	var stepped := _step_of(1 - side)
	var spot := Vector3(ClimberPose.SIDE[side] * 0.40, 0.0, stepped.x + 0.10)
	spot.y = sense.ground_at(spot) - POLE_STUCK + stepped.y * 2.0
	return spot


# =============================================================================
# HANDS
# =============================================================================

## Where the chest will be, as the rig works it out
func _chest_place(out: ClimberPose) -> Transform3D:
	var half := Quaternion.IDENTITY.slerp(out.spine, 0.5)
	var at := out.hips_at + out.hips * (_spine_rest - _hips_rest)
	var turn := out.hips * half
	at += turn * (_ribs_rest - _spine_rest)
	turn = turn * half
	at += turn * (_chest_rest - _ribs_rest)
	return Transform3D(Basis((turn * out.chest).normalized()), at)


## A fist round a pole that points along `way`, at a place of the model's space:
## written down as the chest carries it, so that it goes along with a jolt
func _put_hand(out: ClimberPose, chest: Transform3D, side: int, at: Vector3, way: Vector3) -> void:
	var s := ClimberPose.SIDE[side]
	var from_chest := chest.basis.inverse()
	var hand := out.hands[side]
	var fingers := Vector3(-s * 0.15, -0.2, -1.0)
	hand.at = _chest_rest + from_chest * (at - chest.origin)
	hand.turn = (from_chest.get_rotation_quaternion() * ClimberPose.hand_turn(side, -way, fingers)).normalized()
	hand.elbow = from_chest * Vector3(s * lerpf(0.75, 0.25, maxf(_tuck, _poling)), -0.8, 0.45 + 0.4 * _poling)
	hand.fixed = 0.0
	out.hold(side, &"pole", ClimberProps.UPRIGHT)


## An open hand out in the air or on the snow
func _put_open_hand(out: ClimberPose, chest: Transform3D, side: int, at: Vector3, thumb: Vector3, fingers: Vector3,
		elbow: Vector3) -> void:
	var from_chest := chest.basis.inverse()
	var hand := out.hands[side]
	hand.at = _chest_rest + from_chest * (at - chest.origin)
	hand.turn = (from_chest.get_rotation_quaternion() * ClimberPose.hand_turn(side, thumb, fingers)).normalized()
	hand.elbow = from_chest * elbow
	hand.fixed = 0.0
	hand.curl = 0.22
	hand.holds = &""


# =============================================================================
# ON THE BOARD
# =============================================================================

## Regular stance: the left foot in front, the toes to the right. So a turn to
## the left is made on the heels, sitting into it, and one to the right on the
## toes, kneeling into it.
func _ride_board(sense: ClimberSense, out: ClimberPose) -> void:
	var skating := maxf(_poling, _climb)
	_step_on(sense, _skate_length(sense))
	if skating > 0.5:
		_hear_step(ClimberPose.RIGHT, 0.0)
	var edge := _edge.value
	var turn := _snow * Quaternion(Vector3.BACK, edge)
	_middle = Vector3(0.0, _ground(sense, Vector3.ZERO), 0.0)
	# It stands on its edge: the middle moves away from that
	var centre := _middle + _snow * Vector3(BOARD_HALF_WIDTH * 0.6 * sin(edge),
			_over_snow(sense, edge, BOARD_UNDER_SOLE - PLATE, BOARD_HALF_WIDTH), 0.0)
	_strap_in(out, centre, turn)
	if skating > 0.0:
		_skate(sense, out, centre, turn, skating)
	_stand_on_board(sense, out, centre, skating)
	_balance(sense, out, skating)


## Both feet into the bindings of a board that lies like this
func _strap_in(out: ClimberPose, centre: Vector3, turn: Quaternion) -> void:
	for side in 2:
		var foot := out.feet[side]
		foot.at = centre + turn * Vector3(-ANKLE_BACK, PLATE, HALF_BINDINGS * ClimberPose.SIDE[side])
		foot.turn = turn * Quaternion(Vector3.UP, BINDING_TURN[side])
		foot.knee = foot.turn * Vector3(0.0, 0.55, -1.0)
		foot.toes = 0.0
	# The outfit lays the board under the ankles; the bindings are not there
	out.feet[ClimberPose.LEFT].ski = Transform3D(Basis.IDENTITY, Vector3(ANKLE_BACK, -PLATE, 0.0))


func _skate_length(sense: ClimberSense) -> float:
	return lerpf(0.5, SKATE_LENGTH, ramp(0.3, 1.5, sense.speed))


## The back foot out of its binding, pushing along beside the board
func _skate(sense: ClimberSense, out: ClimberPose, centre: Vector3, turn: Quaternion, amount: float) -> void:
	const DOWN := 0.42
	var at := Vector3(0.27, 0.0, 0.0)
	var lift := 0.0
	var reach := DOWN * _skate_length(sense)
	if _stride < DOWN:
		at.z = -0.10 + reach * _stride / DOWN
	else:
		var t := (_stride - DOWN) / (1.0 - DOWN)
		at.z = -0.10 + reach * (1.0 - ramp(0.0, 0.8, t))
		lift = 0.08 * sin(PI * t)
	at.y = _ground(sense, at) + lift
	var foot := out.feet[ClimberPose.RIGHT]
	foot.at = foot.at.lerp(at, amount)
	foot.turn = foot.turn.slerp(_snow * Quaternion(Vector3.UP, -0.75) * Quaternion(Vector3.RIGHT, -4.0 * lift), amount)
	foot.knee = foot.turn * Vector3(0.0, 0.55, -1.0)
	# The board stays where it was, whatever the outfit makes of that foot
	var front := out.feet[ClimberPose.LEFT]
	var along := (foot.at - front.at).normalized()
	var up := front.turn * Vector3.UP + foot.turn * Vector3.UP
	up = (up - along * up.dot(along)).normalized()
	var drawn := Transform3D(Basis(up.cross(along), up, along), (front.at + foot.at) * 0.5)
	front.ski = drawn.affine_inverse() * Transform3D(Basis(turn), centre)


func _stand_on_board(sense: ClimberSense, out: ClimberPose, centre: Vector3, skating: float) -> void:
	var breath := sin(sense.clock * (1.4 + 1.8 * sense.fatigue + 0.8 * _glide))
	var lean := _lean.value
	var heels := clampf(maxf(lean, _edge.value * 0.5 * (1.0 - _still)) / 0.5, 0.0, 1.2)
	var toes := clampf(maxf(-lean, -_edge.value * 0.5 * (1.0 - _still)) / 0.5, 0.0, 1.2)
	var push := sin(TAU * _stride) * skating
	var crouch := clampf(_crouch.value + 0.10 * _glide + _rattle(sense) + 0.06 * push - 0.15 * _tuck, 0.0, 0.92)
	var fold := _fold(crouch)
	var forward := _along * (0.7 * _glide if _along < 0.0 else 0.0)
	var back := fold.x + 0.05 * heels - 0.12 * toes
	var stance := Quaternion(Vector3.RIGHT, forward) * Quaternion(Vector3.BACK, lean)
	out.hips_at = centre + stance * Vector3(-ANKLE_BACK - back, fold.y + PLATE, -0.02 * _glide)
	# Pushing along, all the weight is on the front foot
	var one_legged := out.feet[ClimberPose.LEFT].at + Vector3(0.04 + 0.03 * push, fold.y, 0.10)
	out.hips_at = out.hips_at.lerp(one_legged, skating)
	out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out) - 0.004)

	# Sitting into a heel turn the back folds forward; over the toes it is straight
	var bend := asin(clampf((0.06 + back) / 0.42, 0.0, 0.95)) + 0.42 * heels - 0.10 * toes
	bend = lerpf(bend, 0.95, _tuck * 0.8)
	bend += 0.10 * sense.fatigue + 0.012 * breath
	bend = lerpf(bend, 0.36 + 0.10 * push, skating)
	# The front shoulder opens to where the board is going, or on the edge across
	# the slope, to where it slides
	var off := _head_yaw.value
	var chest_yaw := lerpf(-0.78, -1.10, maxf(_still, ramp(0.5, 1.2, -off))) + 0.35 * lean + 0.18 * ramp(0.3, 1.2, off)
	var hips_yaw := lerpf(-1.22, -0.80, skating)
	chest_yaw = lerpf(chest_yaw, -0.45, skating)
	var head_yaw := clampf(off, -1.35, 0.55) + 0.15 * lean
	head_yaw += 0.45 * wander(sense.clock * 0.45, 3.0) * _still + 0.08 * wander(sense.clock * 0.9, 5.0)
	var down := 0.12 + 0.25 * sense.slope * maxf(-sense.downhill.z, 0.0) + 0.10 * sense.fatigue + 0.02 * breath
	_stack(out, _turned(lean * 0.55, hips_yaw, -bend * 0.6), _turned(_shoulders.value * 0.25, chest_yaw, -bend),
			_turned(_shoulders.value * 0.10, head_yaw, -down))
	out.shrug = 0.08 + 0.05 * breath + 0.15 * sense.unsteady


## Arms out over the board's nose and tail; hanging when there is no need
func _balance(sense: ClimberSense, out: ClimberPose, skating: float) -> void:
	var chest := _chest_place(out)
	var lean := _lean.value
	var loose := clampf(_arms.value + 0.5 * _busy, 0.0, 1.0)
	var riding := _glide * (1.0 - skating)
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var wave := Vector3(0.03 * wander(sense.clock * 1.2, 2.0 + side), 0.05 * wander(sense.clock * 1.5, 5.0 + side), 0.0)
		var at := Vector3(0.10, -0.50, 0.27 * s)
		var out_wide := Vector3(0.10, -0.27 + 0.13 * loose, (0.40 + 0.09 * loose) * s)
		# Forward over the toes when sitting on the heels, and the other way round
		out_wide += Vector3(0.30 * maxf(lean, 0.0) + 0.22 * minf(lean, 0.0) * (1.0 if side == ClimberPose.RIGHT else 0.2), 0.0, 0.0)
		out_wide = out_wide.lerp(Vector3(0.24, -0.34, 0.30 * s), _tuck)
		at = at.lerp(out_wide, maxf(riding, 0.5 * loose))
		at = at.lerp(Vector3(0.16 + 0.10 * s, -0.36, -0.22 - 0.14 * s * sin(TAU * _stride)), skating)
		at += wave * (0.4 + loose) - (sense.push.limit_length(12.0)) * 0.005
		var place := chest.origin + at
		place.y = maxf(place.y, sense.ground_at(place) + 0.10)
		var fingers := Vector3(0.15, -0.9, 0.4 * s).lerp(Vector3(0.15, -0.30, s), maxf(riding, 0.5 * loose))
		_put_open_hand(out, chest, side, place, Vector3(1.0, 0.1, 0.0), fingers, Vector3(-0.35, -0.8, 0.25 * s))


# =============================================================================
# DOWN
# =============================================================================

## Uphill if there is an uphill, else the way the climber was leaning
func _choose_fall_side(sense: ClimberSense) -> void:
	if absf(sense.normal.x) > 0.06:
		_fall_side = -signf(sense.normal.x)
	elif absf(_lean.value) > 0.05 and not _at_once:
		_fall_side = -signf(_lean.value)
	else:
		_fall_side = -1.0


## A place given along the snow: metres to the right, off it, and back
func _off_snow(sense: ClimberSense, at: Vector3) -> Vector3:
	var level := _middle + _snow * Vector3(at.x, 0.0, at.z)
	level.y = _ground(sense, level)
	return level + _snow * Vector3(0.0, at.y, 0.0)


## The turn of a part of the body whose top points along `up` and whose front
## faces `front`, both given along the snow
func _facing(up: Vector3, front: Vector3) -> Quaternion:
	var y := up.normalized()
	var z := -(front - y * front.dot(y)).normalized()
	return _snow * Basis(y.cross(z), y, z).get_rotation_quaternion()


## Down on the hip, propped on an elbow, the skis lying as they came; then the
## knees come in, the skis go side by side, and up
func _fall_on_skis(sense: ClimberSense, out: ClimberPose) -> void:
	var gone := SkiPhysics.CRASH_RECOVERY - sense.amount
	var d := _fall_side
	_gathered.copy_from(out)
	_gather_on_skis(sense, _gathered, d)
	_lying.copy_from(out)
	_lie_on_skis(sense, _lying, d, clampf(gone / 0.30, 0.0, 1.0), ramp(0.32, 0.75, gone))
	out.blend(_gathered, out, ramp(1.10, 1.50, gone))
	out.blend(_lying, out, ramp(0.78, 1.18, gone))
	_lift_poles(sense, out)


func _lie_on_skis(sense: ClimberSense, out: ClimberPose, d: float, falling: float, settled: float) -> void:
	var low := ClimberPose.RIGHT if d > 0.0 else ClimberPose.LEFT
	var fall := falling * falling
	var bounce := 0.05 * sin(PI * clampf(settled * 1.6, 0.0, 1.0))
	var gasp := 0.05 * sin(sense.clock * 7.0) * settled
	out.hips_at = _off_snow(sense, Vector3(d * 0.22, 0.60, -0.02).lerp(Vector3(d * 0.43, 0.15 + bounce, 0.08), fall))
	# The head comes down last and goes up first
	var hips := _facing(Vector3(d * 0.6, 1.0, -0.25).lerp(Vector3(d, 0.16, 0.10), fall), Vector3(-d * 0.25, 0.35, -1.0))
	var chest := _facing(Vector3(d * 0.55, 0.9, -0.5).lerp(Vector3(d * 0.92, lerpf(0.05, 0.52, settled) + gasp, -0.10), fall),
			Vector3(-d * 0.20, lerpf(0.05, 0.25, settled), -1.0))
	var head := _facing(Vector3(d * lerpf(0.9, 0.42, settled), 0.75, -0.2), Vector3(-d * 0.35, -0.25, -1.0))
	_stack(out, hips, chest, head)
	out.shrug = 0.5 - 0.3 * settled
	# The lower ski on its edge under the leg, the other one flung out over it
	_throw_ski(sense, out.feet[low], Vector3(-d * 0.05, 0.0, 0.04), d * 0.03 * fall, 0.02, -d * 1.20 * fall)
	_throw_ski(sense, out.feet[1 - low], Vector3(-d * 0.41, 0.09 * fall + bounce, -0.18 * fall), d * 0.19 * fall,
			0.13 * fall, -d * 0.80 * fall)
	var place := _chest_place(out)
	var up_in_air := 1.0 - fall
	_put_hand(out, place, low, _off_snow(sense, Vector3(d * 0.80, 0.07 + 0.5 * up_in_air, -0.36)),
			_snow * Vector3(-d * 0.30, -0.04, -1.0).normalized())
	_put_hand(out, place, 1 - low, _off_snow(sense, Vector3(d * 0.42, lerpf(0.10, 0.17, settled) + 0.8 * up_in_air, -0.52)),
			_snow * Vector3(-d * 1.0, -0.10 + 0.5 * up_in_air, -0.35).normalized())


## A ski left lying: where its boot is, and how it is turned, tipped up and
## rolled over
func _throw_ski(sense: ClimberSense, foot: ClimberPose.Foot, at: Vector3, left: float, tip_up: float, roll: float) -> void:
	foot.at = _off_snow(sense, at + Vector3(0.0, _over_snow(sense, roll, SKI_UNDER_SOLE, SKI_HALF_WIDTH), 0.0))
	foot.turn = _snow * Quaternion(Vector3.UP, left) * Quaternion(Vector3.RIGHT, tip_up) * Quaternion(Vector3.BACK, roll)
	foot.knee = _snow * Vector3(0.0, 0.7, -1.0)


## Crouching beside the skis, a hand on the snow to push off with
func _gather_on_skis(sense: ClimberSense, out: ClimberPose, d: float) -> void:
	var low := ClimberPose.RIGHT if d > 0.0 else ClimberPose.LEFT
	out.hips_at = _off_snow(sense, Vector3(d * 0.24, 0.40, 0.17))
	out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out))
	_stack(out, _facing(Vector3(d * 0.10, 0.8, -0.55), Vector3(-d * 0.1, -0.6, -1.0)),
			_facing(Vector3(d * 0.18, 0.55, -0.85), Vector3(-d * 0.1, -0.8, -0.8)),
			_facing(Vector3(0.0, 1.0, -0.35), Vector3(-d * 0.15, -0.35, -1.0)))
	var place := _chest_place(out)
	_put_hand(out, place, low, _off_snow(sense, Vector3(d * 0.50, 0.08, -0.12)), _snow * Vector3(-d * 0.15, -0.04, -1.0).normalized())
	_put_hand(out, place, 1 - low, _off_snow(sense, Vector3(-d * 0.24, 0.55, -0.42)), _snow * Vector3(-d * 0.25, -0.45, 0.85).normalized())


## Thrown back onto the seat by the heel edge, or down onto knees and hands by
## the toe edge, whichever is uphill
func _fall_off_board(sense: ClimberSense, out: ClimberPose) -> void:
	var gone := SkiPhysics.CRASH_RECOVERY - sense.amount
	var falling := clampf(gone / 0.30, 0.0, 1.0)
	var settled := ramp(0.32, 0.75, gone)
	_gathered.copy_from(out)
	_lying.copy_from(out)
	if _fall_side < 0.0:
		_sit(sense, _lying, falling * falling, settled, 0.0)
		_sit(sense, _gathered, 1.0, 1.0, 1.0)
	else:
		_kneel(sense, _lying, falling * falling, settled, 0.0)
		_kneel(sense, _gathered, 1.0, 1.0, 1.0)
	out.blend(_gathered, out, ramp(1.10, 1.50, gone))
	out.blend(_lying, out, ramp(0.78, 1.18, gone))


## On the seat uphill of the board, `rising` 1 when about to get up from there
func _sit(sense: ClimberSense, out: ClimberPose, fall: float, settled: float, rising: float) -> void:
	var edge := lerpf(lerpf(0.35, 0.95, fall), 0.45, rising)
	_strap_in(out, _off_snow(sense, Vector3(0.06, _over_snow(sense, edge, BOARD_UNDER_SOLE - PLATE, BOARD_HALF_WIDTH), 0.0)),
			_snow * Quaternion(Vector3.BACK, edge))
	for foot in out.feet:
		foot.knee = _snow * Vector3(0.5, 1.0, 0.0)
	var seat := Vector3(-0.30, 0.60, 0.0).lerp(Vector3(-0.50, 0.14, 0.03), fall)
	out.hips_at = _off_snow(sense, seat.lerp(Vector3(-0.30, 0.36, 0.0), rising))
	var back := lerpf(lerpf(-0.1, -1.0, fall), -0.32, settled)
	back = lerpf(back, 0.75, rising)
	_stack(out, _facing(Vector3(back * 0.6, 1.0, 0.0), Vector3(1.0, 0.1, -0.15)),
			_facing(Vector3(back, 1.0, -0.05), Vector3(1.0, 0.0, -0.35)),
			_facing(Vector3(maxf(back, -0.2) * 0.5, 1.0, 0.0), Vector3(1.0, -0.15, -0.5)))
	var place := _chest_place(out)
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var hand := Vector3(0.1, 0.9, 0.55 * s).lerp(Vector3(-0.72, 0.04, 0.36 * s), fall)
		if side == ClimberPose.LEFT:
			hand = hand.lerp(Vector3(0.18, 0.62, -0.32), rising)
		else:
			hand = hand.lerp(Vector3(-0.50, 0.04, 0.34), rising)
		_put_open_hand(out, place, side, _off_snow(sense, hand), _snow * Vector3(1.0, 0.0, 0.0),
				_snow * Vector3(-0.3, -0.25, s), _snow * Vector3(-0.8, 0.3, 0.4 * s))


## On knees and hands uphill of the board
func _kneel(sense: ClimberSense, out: ClimberPose, fall: float, settled: float, rising: float) -> void:
	var edge := lerpf(lerpf(-0.4, -1.15, fall), -0.65, rising)
	_strap_in(out, _off_snow(sense, Vector3(-0.10, _over_snow(sense, edge, BOARD_UNDER_SOLE - PLATE, BOARD_HALF_WIDTH), 0.0)),
			_snow * Quaternion(Vector3.BACK, edge))
	for foot in out.feet:
		foot.knee = _snow * Vector3(1.0, -0.6 + 0.9 * rising, 0.0)
	var seat := Vector3(0.10, 0.75, 0.0).lerp(Vector3(0.33, lerpf(0.36, 0.45, settled), 0.0), fall)
	out.hips_at = _off_snow(sense, seat.lerp(Vector3(0.14, 0.52, 0.0), rising))
	var up := lerpf(lerpf(1.0, 0.02, fall), 0.42, settled)
	up = lerpf(up, 0.85, rising)
	_stack(out, _facing(Vector3(1.0, up * 1.1, 0.0), Vector3(0.6, -1.0, 0.0)),
			_facing(Vector3(1.0, up * 0.9, -0.05), Vector3(0.6, -1.0, -0.1)),
			_facing(Vector3(0.75, 1.0, 0.0), Vector3(1.0, -0.6, -0.3)))
	var place := _chest_place(out)
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var hand := Vector3(0.70, 0.80, 0.32 * s).lerp(Vector3(lerpf(0.98, 0.84, settled), 0.04, 0.26 * s), fall)
		hand = hand.lerp(Vector3(0.62, 0.10, 0.24 * s), rising)
		_put_open_hand(out, place, side, _off_snow(sense, hand), _snow * Vector3(0.2, 0.0, -s),
				_snow * Vector3(1.0, -0.2, 0.2 * s), _snow * Vector3(-0.5, 0.3, 0.8 * s))


# =============================================================================
# SMALL HELPERS
# =============================================================================

## Tipped to the left, turned to the left, leaning back: in that order from the
## outside in, so that the lean is about the body's own hips
static func _turned(tip_left: float, left: float, back: float) -> Quaternion:
	return Quaternion(Vector3.BACK, tip_left) * Quaternion(Vector3.UP, left) * Quaternion(Vector3.RIGHT, back)


func _spring(spring: Spring, target: float, delta: float, quickness: float, damping := 0.85) -> void:
	if _at_once:
		spring.put(target)
	else:
		spring.follow(target, delta, quickness, damping)


## Closer to a target, by a share of what is left (`rate` per second)
func _near(value: float, target: float, delta: float, rate: float) -> float:
	return target if _at_once else lerpf(value, target, 1.0 - exp(-delta * rate))


## Toward a target by no more than `by`
func _go(value: float, target: float, by: float) -> float:
	return target if _at_once else move_toward(value, target, by)
