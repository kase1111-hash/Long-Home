class_name ClimberStopped
extends ClimberActivity
## Stopped for something: getting the breath back, changing what is on the feet,
## digging a snow pit, or down and not getting up.
##
## The climber's node stands still in all of these, so the model's space is as
## good as the world here: a foot or an axe that is written at the same place
## every frame stays where it is. How far each of them has come follows from
## `sense.time` or `sense.amount` alone, so that a replay can start anywhere.
##
## Things that are put down are still "held" as far as the outfit is concerned
## (it hangs everything on the pack that no hand holds): the hand lets go, and
## the thing stays behind at its place in the snow. See set_down().


# =============================================================================
# MEASURES (metres and seconds)
# =============================================================================

## The joints of the back at rest: hips, lower back, middle, ribs, neck, head
const HIPS := Vector3(0.0, 0.95, 0.0)
const LOINS := Vector3(0.0, 1.05, 0.005)
const MIDDLE := Vector3(0.0, 1.18, 0.01)
const RIBS := Vector3(0.0, 1.31, 0.01)
const NECK := Vector3(0.0, 1.475, 0.015)
const HEAD := Vector3(0.0, 1.565, 0.0)
const BETWEEN_SHOULDERS := Vector3(0.0, 1.40, -0.02)
const LEFT_SHOULDER := Vector3(-0.185, 1.415, 0.015)

## Hip joint, seen from the middle of the hips (right side)
const HIP_JOINT := Vector3(0.095, -0.035, 0.0)

## Height of the hips standing at ease, and of the middle of a knee in the snow
const STANDING := 0.945
const KNEE_IN_SNOW := 0.05

## Shoulder to the middle of the fist with the elbow still a little bent, and
## shoulder to wrist at the most
const ARMS_REACH := 0.56
const ARM := 0.535

## How deep the axe's shaft goes into the snow, and how thick a ski is
const AXE_DEPTH := 0.10
const SKI_THICK := 0.022
const POLE_LENGTH := 1.20

## A sole tips with the slope up to this much (radians), then the edge is kicked in
const SOLE_TIPS := 0.52


# =============================================================================
# STATE
# =============================================================================

## The pose the climber was in when they stopped: where the feet stand
var _stood := ClimberPose.new()

## Poses to go from and to within a frame
var _one := ClimberPose.new()
var _two := ClimberPose.new()

## Runs on by 2 PI with every breath
var _breath := 0.0

## Whether the axe is put down for this stop, and where it stands (model space)
var _axe_stands := false
var _axe_place := Transform3D.IDENTITY

## Whether each foot is down again from the stamp it is at
var _stamped: Array[bool] = [false, false]


# =============================================================================
# WHAT IS GOING ON
# =============================================================================

func enter(sense: ClimberSense, shown: ClimberPose) -> void:
	_put_away()
	_remember_stance(sense, shown)
	_plan_axe(sense)


func leave() -> void:
	_put_away()


func ease_in(sense: ClimberSense, before: ClimberSense.Activity) -> float:
	match before:
		ClimberSense.Activity.TUMBLE, ClimberSense.Activity.ARREST, ClimberSense.Activity.CRASHED, \
		ClimberSense.Activity.CLIMB, ClimberSense.Activity.CARRIED, ClimberSense.Activity.BURIED:
			return 0.7
		ClimberSense.Activity.FALL:
			return 0.35
	return 0.4 if sense.activity != ClimberSense.Activity.LIE else 0.5


func pose(sense: ClimberSense, out: ClimberPose) -> void:
	match sense.activity:
		ClimberSense.Activity.GEAR:
			_change_gear(sense, out)
		ClimberSense.Activity.DIG_PIT:
			_dig(sense, out)
		ClimberSense.Activity.LIE:
			_lie(sense, out)
		_:
			_rest(sense, out)


## Things shown by this class alone
func _put_away() -> void:
	model.show_prop(&"gear_ski", &"")
	model.show_prop(&"gear_crampon_left", &"")
	model.show_prop(&"gear_crampon_right", &"")


## Where the feet are when the climber stops: that is where they stay until they
## are lifted. A foot that was in the air comes down below.
func _remember_stance(sense: ClimberSense, shown: ClimberPose) -> void:
	_stood.copy_from(shown)
	var upright := shown.figure.is_equal_approx(Transform3D.IDENTITY) and not sense.jumped
	for side in 2:
		var foot := _stood.feet[side]
		var home := Vector3(0.12 * ClimberPose.SIDE[side], 0.0, 0.0)
		var near := Vector2(foot.at.x - home.x, foot.at.z - home.z).length() < 0.5
		if not upright or not near:
			_put_foot(sense, _stood, side, home.x, home.z, 0.13)
			if _on_boards(sense):
				var binding := _binding(sense, side, sense.footwear == GameEnums.Footwear.SKIS)
				foot.at = binding.origin
				foot.turn = binding.basis.get_rotation_quaternion()
		else:
			var on_ski := SKI_THICK if _on_boards(sense) else 0.0
			var ground := sense.ground_at(foot.at) + on_ski
			if foot.at.y > ground + 0.03 or foot.toes > 0.05:
				_put_foot(sense, _stood, side, foot.at.x, foot.at.z, 0.13)
				foot.at.y += on_ski


# =============================================================================
# THE BODY AS GEOMETRY
# =============================================================================

## Where the ribcage of a pose is: what is given for the climber standing upright
## (a shoulder, a pocket) times this is where it is now
static func chest_of(out: ClimberPose) -> Transform3D:
	var half := Quaternion.IDENTITY.slerp(out.spine, 0.5)
	var low := out.hips * half
	var middle := low * half
	var ribs := middle * out.chest
	var at := out.hips_at + out.hips * (LOINS - HIPS) + low * (MIDDLE - LOINS) + middle * (RIBS - MIDDLE)
	return Transform3D(Basis(ribs), at - ribs * RIBS)


## The head joint, turned as the head is
static func head_of(out: ClimberPose) -> Transform3D:
	var chest := chest_of(out)
	var ribs := chest.basis.get_rotation_quaternion()
	var at := chest * NECK + (ribs * out.neck) * (HEAD - NECK)
	return Transform3D(Basis(ribs * out.neck * out.head), at)


static func shoulder_of(out: ClimberPose, side: int) -> Vector3:
	var shoulder := ClimberRig.SHOULDER
	shoulder.x *= ClimberPose.SIDE[side]
	return chest_of(out) * shoulder


static func hip_joint_of(out: ClimberPose, side: int) -> Vector3:
	var joint := HIP_JOINT
	joint.x *= ClimberPose.SIDE[side]
	return out.hips_at + out.hips * joint


## Where the knee will be once the leg is bent (as ClimberRig bends it)
static func knee_of(out: ClimberPose, side: int) -> Vector3:
	var foot := out.feet[side]
	var hip := hip_joint_of(out, side)
	var ankle := foot.at + foot.turn * Vector3(0.0, ClimberRig.ANKLE, 0.0)
	var line := ankle - hip
	var length := clampf(line.length(), 0.14, (ClimberRig.UPPER_LEG + ClimberRig.LOWER_LEG) * ClimberRig.REACH)
	var along := line.normalized()
	var toward := foot.knee if foot.knee != Vector3.ZERO else _over_toes(out, side)
	toward = (toward - along * toward.dot(along)).normalized()
	var upper := ClimberRig.UPPER_LEG
	var lower := ClimberRig.LOWER_LEG
	var share := clampf((upper * upper + length * length - lower * lower) / (2.0 * upper * length), -1.0, 1.0)
	return hip + (along * share + toward * sqrt(1.0 - share * share)) * upper


static func _over_toes(out: ClimberPose, side: int) -> Vector3:
	return out.feet[side].turn * Vector3(0.10 * ClimberPose.SIDE[side], 0.35, -1.0) \
			+ out.hips * Vector3(0.0, 0.0, -0.8)


## Bend the back forward by `forward` radians in all, turned to the left and
## tipped to the left, spread over the hips, the lower back and the ribs
static func bow(out: ClimberPose, forward: float, left := 0.0, tip_left := 0.0, facing := Quaternion.IDENTITY) -> void:
	out.hips = facing * ClimberPose.turned(-forward * 0.52, left * 0.25, tip_left * 0.35)
	out.spine = ClimberPose.turned(-forward * 0.30, left * 0.45, tip_left * 0.40)
	out.chest = ClimberPose.turned(-forward * 0.18, left * 0.30, tip_left * 0.25)


## Bend the back until the shoulders come within `reach` of a place: at least
## `least`, and no further than a back goes. Returns how far that was. `shoulder`:
## the point of the chest that is to come near (both shoulders, or one)
static func bow_to(out: ClimberPose, place: Vector3, reach: float, least: float, left := 0.0, tip_left := 0.0,
		shoulder := BETWEEN_SHOULDERS) -> float:
	const DEEPEST := 1.95
	bow(out, least, left, tip_left)
	if (chest_of(out) * shoulder).distance_to(place) <= reach:
		return least
	var low := least
	var high := DEEPEST
	for i in 7:
		var middle := (low + high) * 0.5
		bow(out, middle, left, tip_left)
		if (chest_of(out) * shoulder).distance_to(place) > reach:
			low = middle
		else:
			high = middle
	bow(out, high, left, tip_left)
	return high


## Turn the head towards a place, as far as a neck goes. The eyes do the last
## part of looking down by themselves.
static func look_at(out: ClimberPose, place: Vector3, share := 1.0) -> void:
	var chest := chest_of(out)
	var way := (chest * HEAD).direction_to(place)
	way = chest.basis.inverse() * way
	var level := Vector2(way.x, way.z).length()
	var left := clampf(atan2(-way.x, -way.z), -1.15, 1.15) if level > 0.05 else 0.0
	var up := atan2(way.y, maxf(level, 0.05))
	up = clampf(up + 0.35 * ramp(-0.2, -0.9, up), -0.95, 0.75)
	out.neck = out.neck.slerp(ClimberPose.turned(up * 0.5, left * 0.4), share)
	out.head = out.head.slerp(ClimberPose.turned(up * 0.5, left * 0.6), share)


# =============================================================================
# FEET AND KNEES ON THE SNOW
# =============================================================================

static func _on_boards(sense: ClimberSense) -> bool:
	return sense.footwear == GameEnums.Footwear.SKIS or sense.footwear == GameEnums.Footwear.SNOWBOARD


static func _on_ground(sense: ClimberSense, x: float, z: float) -> Vector3:
	var at := Vector3(x, 0.0, z)
	at.y = sense.ground_at(at)
	return at


## How a sole lies there: along the slope, but on a steep one kicked in level
static func _sole_turn(sense: ClimberSense, at: Vector3, left: float) -> Quaternion:
	var normal := sense.normal_at(at)
	var tips := acos(clampf(normal.y, -1.0, 1.0))
	if tips > SOLE_TIPS:
		normal = Vector3.UP.slerp(normal, SOLE_TIPS / tips)
	return Quaternion(Vector3.UP, normal) * Quaternion(Vector3.UP, left)


static func _put_foot(sense: ClimberSense, out: ClimberPose, side: int, x: float, z: float, toes_out: float) -> void:
	var foot := out.feet[side]
	foot.at = _on_ground(sense, x, z)
	foot.turn = _sole_turn(sense, foot.at, -toes_out * ClimberPose.SIDE[side])
	foot.toes = 0.0
	foot.knee = Vector3.ZERO
	foot.ski = Transform3D.IDENTITY


## A foot just as it was when the climber stopped, with the ski under it
func _foot_stays(out: ClimberPose, side: int) -> void:
	_carry_foot(_stood.feet[side], _stood.feet[side], out.feet[side], 0.0, 0.0)
	out.feet[side].ski = _stood.feet[side].ski


## A foot where it was when the climber stopped, on its way to another place
func _step(sense: ClimberSense, out: ClimberPose, side: int, to: Vector3, toes_out: float, through: float) -> void:
	_put_foot(sense, out, side, to.x, to.z, toes_out)
	_carry_foot(_stood.feet[side], out.feet[side], out.feet[side], through, 0.07)


## `foot` becomes something between two others, lifted over the snow between them
static func _carry_foot(from: ClimberPose.Foot, to: ClimberPose.Foot, foot: ClimberPose.Foot, through: float, high: float) -> void:
	var go := ramp(0.0, 1.0, through)
	var away := from.at.distance_to(to.at)
	foot.toes = lerpf(from.toes, to.toes, go)
	foot.knee = from.knee.lerp(to.knee, go)
	foot.turn = from.turn.slerp(to.turn, go)
	foot.at = from.at.lerp(to.at, go)
	foot.at.y += high * sin(PI * go) * clampf(away / 0.12, 0.0, 1.0)


## From one pose into another, the feet one after the other
static func _move_over(out: ClimberPose, from: ClimberPose, to: ClimberPose, through: float, first: int, high := 0.09) -> void:
	for side in 2:
		# An unsaid knee is over the toes: say so, for there is no way between
		# that and a direction
		if from.feet[side].knee == Vector3.ZERO:
			from.feet[side].knee = _over_toes(from, side)
		if to.feet[side].knee == Vector3.ZERO:
			to.feet[side].knee = _over_toes(to, side)
	out.blend(from, to, ramp(0.0, 1.0, through))
	for side in 2:
		var turn := through / 0.58 if side == first else (through - 0.42) / 0.58
		_carry_foot(from.feet[side], to.feet[side], out.feet[side], clampf(turn, 0.0, 1.0), high)


## Down on one knee: `down` is the side of the knee in the snow. Call once the
## back is bent (the hips are hung from the knee), and again if that changes.
func _kneel_legs(sense: ClimberSense, out: ClimberPose, down: int, sit_back: float) -> void:
	var up := 1 - down
	var below := maxf(-sense.downhill.z, 0.0) * sense.slope
	_put_foot(sense, out, up, 0.125 * ClimberPose.SIDE[up], -lerpf(0.33, 0.20, ramp(0.1, 0.6, below)), 0.10)
	_kneel_on(sense, out, down, Vector3(0.11 * ClimberPose.SIDE[down], 0.0, 0.09), true, sit_back - 0.45 * ramp(0.1, 0.6, below))


## Put a knee into the snow at a place, the shin lying back from it and the toes
## dug in. With `hangs_hips`, the hips go on top of its thigh, `sit_back` (tangent
## of the angle) behind the knee.
func _kneel_on(sense: ClimberSense, out: ClimberPose, side: int, place: Vector3, hangs_hips: bool, sit_back := 0.0) -> void:
	var foot := out.feet[side]
	var knee := _on_ground(sense, place.x, place.z)
	knee.y += KNEE_IN_SNOW
	if hangs_hips:
		var hip := knee + Vector3(-0.02 * ClimberPose.SIDE[side], 1.0, sit_back).normalized() * ClimberRig.UPPER_LEG
		out.hips_at += hip - hip_joint_of(out, side)
	var ankle := _ankle_behind(sense, knee, 0.01 * ClimberPose.SIDE[side])
	foot.turn = _sole_turn(sense, ankle, 0.0) * Quaternion(Vector3.RIGHT, -1.10)
	foot.at = ankle - foot.turn * Vector3(0.0, ClimberRig.ANKLE, 0.0)
	foot.toes = 0.75
	foot.knee = knee - (hip_joint_of(out, side) + ankle) * 0.5


## The ankle of someone who kneels, up on their toes
static func _ankle_behind(sense: ClimberSense, knee: Vector3, out_by: float) -> Vector3:
	var ankle := _on_ground(sense, knee.x + out_by, knee.z + 0.365)
	ankle.y += 0.17
	return knee + knee.direction_to(ankle) * ClimberRig.LOWER_LEG


## Where the hips are when somebody sits back over their heels with the knees
## there: as low as the knees fold. Facing down a slope that is hardly at all.
static func _sat_back(sense: ClimberSense, knee: Vector3) -> Vector3:
	const FOLDED := 0.24
	var ankle := _ankle_behind(sense, knee, 0.0)
	var back := 0.85
	var hip := knee
	while back > 0.0:
		hip = knee + Vector3(0.0, cos(back), sin(back)) * ClimberRig.UPPER_LEG
		if hip.distance_to(ankle) >= FOLDED:
			break
		back -= 0.05
	return hip


# =============================================================================
# HANDS AND WHAT THEY PUT DOWN
# =============================================================================
#
# Here every hand is written in the model's space (fixed = 1), also one that
# hangs from the shoulder: then hands can go from any place to any other, and
# what they have let go of stays where it is.

## An arm that hangs from the shoulder, by its angles (see ClimberPose.hang_arm)
static func hang(out: ClimberPose, side: int, forward := 0.04, wide := 0.10, bend := 0.28, palm_back := 0.25) -> void:
	out.hang_arm(side, forward, wide, bend, palm_back)
	var hand := out.hands[side]
	var chest := chest_of(out)
	hand.at = chest * hand.at
	hand.turn = chest.basis.get_rotation_quaternion() * hand.turn
	hand.elbow = chest.basis * hand.elbow
	hand.fixed = 1.0


## Bring a hand part of the way from where it is to somewhere else
static func bring(hand: ClimberPose.Hand, share: float, at: Vector3, turn: Quaternion, elbow: Vector3, curl: float) -> void:
	if share <= 0.0:
		return
	hand.at = hand.at.lerp(at, share)
	hand.turn = hand.turn.slerp(turn, share)
	hand.elbow = hand.elbow.normalized().lerp(elbow.normalized(), share)
	hand.curl = lerpf(hand.curl, curl, share)


## A hand on the thigh, the elbow out: the shoulders rest on it. Just above the
## knee, or higher up (`along`: from the hip to the knee)
static func hand_on_thigh(out: ClimberPose, side: int, share: float, along := 0.80) -> void:
	if share <= 0.0:
		return
	var s := ClimberPose.SIDE[side]
	var hip := hip_joint_of(out, side)
	var knee := knee_of(out, side)
	var down := hip.direction_to(knee)
	var over := (Vector3(0.0, 0.8, -0.35) - down * Vector3(0.0, 0.8, -0.35).dot(down)).normalized()
	var at := hip.lerp(knee, along) + over * 0.085
	var inward := Vector3(-s, 0.1, -0.35)
	bring(out.hands[side], share, at, ClimberPose.hand_turn(side, inward, down + Vector3(0.0, -0.3, 0.0)),
			Vector3(0.95 * s, 0.25, 0.35), 0.55)


## Leave something at a place in the model's space, whatever the hand that has it
## does next
static func set_down(out: ClimberPose, side: int, prop: StringName, place: Transform3D) -> void:
	var hand := out.hands[side]
	# A hand sent further than the arm goes would stop short, and the thing with
	# it: ask only for what it can do
	var wrist := hand.at - hand.turn * Vector3(-ClimberPose.SIDE[side] * ClimberRig.FIST.x, -ClimberRig.FIST.y, 0.0)
	var arm := wrist - shoulder_of(out, side)
	hand.at -= arm.normalized() * maxf(arm.length() - ARM, 0.0)
	hand.holds = prop
	hand.held_as = (out.figure * Transform3D(Basis(hand.turn), hand.at)).affine_inverse() * place


## The axe standing in the snow at a place, its pick pointing ahead. On rock and
## ice it cannot stand: there it is laid down.
func axe_in_ground(sense: ClimberSense, x: float, z: float) -> Transform3D:
	var at := _on_ground(sense, x, z)
	if not TractionModel.is_snow(sense.surface):
		var along := Quaternion(Vector3.UP, sense.normal_at(at)) * Quaternion(Vector3.UP, 0.5)
		return Transform3D(Basis(along * Quaternion(Vector3.RIGHT, -PI * 0.5) * Quaternion(Vector3.UP, 0.3)), at + Vector3(0.0, 0.03, 0.0))
	var shaft := Quaternion(Vector3.UP, 0.25) * Quaternion.from_euler(Vector3(0.10, 0.0, 0.06))
	return Transform3D(Basis(shaft), at + shaft * Vector3(0.0, model.axe_length - AXE_DEPTH, 0.0))


## Where the axe goes while the climber is stopped, if it goes anywhere
func _plan_axe(sense: ClimberSense) -> void:
	_axe_stands = false
	if not sense.has_axe:
		return
	match sense.activity:
		ClimberSense.Activity.REST:
			var uphill := maxf(sense.downhill.z, 0.0) * ramp(0.12, 0.40, sense.slope)
			_axe_place = axe_in_ground(sense, lerpf(0.30, 0.10, uphill), lerpf(-0.30, -0.42, uphill))
			_axe_stands = not _on_boards(sense) and TractionModel.is_snow(sense.surface)
		ClimberSense.Activity.GEAR:
			_axe_place = axe_in_ground(sense, 0.46, -0.02)
			_axe_stands = true
		ClimberSense.Activity.LIE:
			# (on boards it is on the pack, and there it stays)
			_axe_stands = not _on_boards(sense)


# =============================================================================
# REST
# =============================================================================

## Seconds of looking after themselves before it begins again
const LAP := 25.0

## Getting the breath back, then straightening up and seeing to themselves, over
## and over with a sag in between. A fresh climber only leans on a knee for a
## moment, an exhausted one hangs over the axe and can hardly get up again.
func _rest(sense: ClimberSense, out: ClimberPose) -> void:
	var tired := sense.fatigue
	var panting := lerpf(2.6, 11.0, tired)
	var since := sense.time - panting - 2.4
	var at := fposmod(since, LAP) if since > 0.0 else 0.0
	var lap := int(since / LAP) if since > 0.0 else 0
	var cold := ramp(0.25, 0.45, maxf(sense.numb_hands, sense.shiver))

	var brow := spell(at, 0.8, 3.7, 0.8)
	var hands := spell(at, 5.0, 11.5, 0.9) * cold
	var straps := spell(at, 5.4, 8.6, 0.8) * (1.0 - cold)
	var looks := spell(at, 12.0, 17.0, 0.9)
	var sag := spell(at, 17.2, 24.4, 1.8) * lerpf(0.25, 0.92, tired)
	var sunk := maxf(ramp(0.1, 1.5, sense.time) * (1.0 - ramp(panting, panting + 2.4, sense.time)), sag)

	var winded := lerpf(1.0, 0.35, ramp(0.0, panting * 1.5, sense.time))
	var air := _breathe(sense, lerpf(1.7, 4.4, tired * winded), lerpf(0.010, 0.050, tired * winded))

	_stand_to_rest(sense, out)
	_lean_on_knees(sense, out, sunk, air)
	_free_hands(sense, out, sunk, lap)
	if looks > 0.0:
		_look_round(out, at - 12.0, looks, lap)
	if _on_boards(sense) and sense.footwear == GameEnums.Footwear.SKIS:
		_rest_on_poles(sense, out, 1.0 - maxf(maxf(brow, hands), straps))
	else:
		_rest_on_axe(sense, out, sunk)
	_wipe_brow(out, brow, at - 0.8)
	_see_to_hands(sense, out, hands, at - 5.0)
	_heave_pack(out, straps, at - 5.4)
	_leave_axe(sense, out)


## Comes and goes: 1 between `from` and `to`, with this long to get there and back
static func spell(at: float, from: float, to: float, edge: float) -> float:
	return ramp(from, from + edge, at) * (1.0 - ramp(to - edge, to, at))


## A breath: quicker in than out. Returns how full the chest is, times `deep`
func _breathe(sense: ClimberSense, quick: float, deep: float) -> float:
	_breath = fposmod(_breath + sense.delta * quick, TAU)
	return (sin(_breath) + 0.28 * sin(2.0 * _breath + 0.6)) * deep


## Two short steps into a stance that needs no thought. Not with boards on.
func _stand_to_rest(sense: ClimberSense, out: ClimberPose) -> void:
	for side in 2:
		if _on_boards(sense):
			_foot_stays(out, side)
			continue
		var s := ClimberPose.SIDE[side]
		var through := (sense.time - (0.15 if side == ClimberPose.LEFT else 0.65)) / 0.45
		_step(sense, out, side, Vector3(0.165 * s, 0.0, 0.055 * s), 0.20, clampf(through, 0.0, 1.0))
	var between := (out.feet[0].at + out.feet[1].at) * 0.5
	var lowest := minf(out.feet[0].at.y, out.feet[1].at.y)
	out.hips_at = Vector3(between.x, lerpf(lowest, between.y, 0.5) + STANDING, between.z)


## The back and the hips: `sunk` from upright (0) to hanging over the knees (1)
func _lean_on_knees(sense: ClimberSense, out: ClimberPose, sunk: float, air: float) -> void:
	var tired := sense.fatigue
	var facing := _facing_of_feet(sense, out)
	var forward := lerpf(0.05 + 0.13 * tired, lerpf(0.62, 1.12, tired), sunk) - air * lerpf(0.5, 1.0, sunk)
	# Never quite still: the weight goes slowly from one leg to the other
	var sway := wander(sense.clock * 0.55, 4.0)
	bow(out, forward, 0.05 * sway * sunk, 0.05 * sway * (1.0 - sunk), facing)
	var hips := Vector3(0.028 * sway, 0.0, 0.0) + Vector3(0.0, 0.0, 0.02 + 0.17 * sunk)
	out.hips_at += facing * hips
	out.hips_at.y -= 0.012 + 0.02 * tired + sunk * lerpf(0.06, 0.13, tired) - 0.10 * air * sunk
	out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out))
	# The head hangs while it lasts, and comes up last
	var hangs := lerpf(-0.10 - 0.12 * tired, lerpf(0.10, -0.34, tired), sunk) + 0.8 * air
	out.neck = ClimberPose.turned(hangs * 0.6)
	out.head = ClimberPose.turned(hangs * 0.6, 0.12 * wander(sense.clock * 0.5, 9.0))
	out.shrug = clampf(0.05 + 0.30 * sunk + 4.5 * air, 0.0, 1.0)


## A snowboarder stands sideways: where the toes point, there the climber faces
func _facing_of_feet(sense: ClimberSense, out: ClimberPose) -> Quaternion:
	if sense.footwear != GameEnums.Footwear.SNOWBOARD:
		return Quaternion.IDENTITY
	var ahead := out.feet[0].turn * Vector3.FORWARD + out.feet[1].turn * Vector3.FORWARD
	return Quaternion(Vector3.UP, atan2(-ahead.x, -ahead.z))


## Both arms: on the knees when bent over, else hanging, now and then a hand on
## the hip
func _free_hands(sense: ClimberSense, out: ClimberPose, sunk: float, lap: int) -> void:
	for side in 2:
		var s := ClimberPose.SIDE[side]
		hang(out, side, 0.08, 0.13, 0.34, 0.35)
		var akimbo := ramp(0.55, 0.0, sunk) * (1.0 - sense.shiver) * float((lap + side) % 2)
		akimbo *= 1.0 - ramp(0.5, 0.8, sense.fatigue)
		if akimbo > 0.0 and side == ClimberPose.LEFT:
			var at := out.hips_at + out.hips * Vector3(0.205 * s, 0.085, -0.035)
			var turn := out.hips * ClimberPose.hand_turn(side, Vector3(0.1 * s, 0.35, 1.0), Vector3(-0.55 * s, -0.55, -0.6))
			bring(out.hands[side], akimbo, at, turn, out.hips * Vector3(s, 0.05, 0.55), 0.45)
		hand_on_thigh(out, side, ramp(0.10, 0.85, sunk))


func _look_round(out: ClimberPose, at: float, share: float, lap: int) -> void:
	# One way, a while on something there, then the other
	var first := 1.0 if lap % 2 == 0 else -1.0
	var left := first * (ramp(0.0, 1.0, at) - 1.75 * ramp(2.1, 3.3, at))
	var up := 0.10 * ramp(0.4, 1.4, at) - 0.16 * ramp(2.2, 3.2, at)
	out.spine = out.spine * ClimberPose.turned(0.0, 0.16 * left * share)
	out.chest = out.chest * ClimberPose.turned(0.0, 0.12 * left * share)
	out.neck = out.neck * ClimberPose.turned(up * 0.5 * share, 0.32 * left * share)
	out.head = out.head * ClimberPose.turned(up * 0.5 * share, 0.50 * left * share)


## The hand on the axe that stands in the snow, bent down to it as far as needed
func _rest_on_axe(sense: ClimberSense, out: ClimberPose, sunk: float) -> void:
	if not _axe_stands:
		return
	var hand := out.hands[ClimberPose.RIGHT]
	var plants := ramp(0.35, 0.95, sense.time) * (1.0 - ramp(1.25, 1.9, sense.time))
	var share := maxf(plants, ramp(0.25, 0.8, sunk) * _axe_in_reach(out))
	var turn := _axe_place.basis.get_rotation_quaternion()
	bring(hand, share, _axe_place.origin + Vector3(0.0, 0.10 * sin(PI * ramp(0.35, 0.95, sense.time)), 0.0), turn,
			Vector3(0.75, 0.05, 0.6), 1.0)
	# Facing up the slope its head is high enough for both hands
	var both := ramp(0.35, 0.9, sunk) * maxf(sense.downhill.z, 0.0) * ramp(0.25, 0.45, sense.slope)
	var over := ClimberPose.hand_turn(ClimberPose.LEFT, Vector3(0.75, 0.1, -0.6), Vector3(0.45, -0.45, -0.75))
	bring(out.hands[ClimberPose.LEFT], both, _axe_place.origin + Vector3(-0.015, 0.062, 0.012), over,
			Vector3(-0.8, -0.1, 0.5), 0.75)


## 1 while the standing axe can be reached with the back as it is
func _axe_in_reach(out: ClimberPose) -> float:
	var away := shoulder_of(out, ClimberPose.RIGHT).distance_to(_axe_place.origin)
	return 1.0 - ramp(ARMS_REACH + 0.01, ARMS_REACH + 0.09, away)


## Once planted, the axe stands there; before that it is in the hand
func _leave_axe(sense: ClimberSense, out: ClimberPose) -> void:
	if not sense.has_axe or _on_boards(sense):
		return
	if _axe_stands and sense.time > 0.95:
		set_down(out, ClimberPose.RIGHT, &"axe", _axe_place)
	else:
		out.hold(ClimberPose.RIGHT, &"axe", ClimberProps.AXE_BY_HEAD)


## On skis: over the poles, which stand either side
func _rest_on_poles(sense: ClimberSense, out: ClimberPose, share: float) -> void:
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var tip := _on_ground(sense, 0.36 * s, -0.30)
		var up := Vector3(-0.10 * s, 1.0, 0.10).normalized()
		var top := tip + up * (POLE_LENGTH - 0.06)
		var turn := ClimberPose.hand_turn(side, up, Vector3(-0.35 * s, 0.0, -1.0))
		var place := Transform3D(Basis(turn), top) * ClimberProps.UPRIGHT
		bring(out.hands[side], share, top, turn, Vector3(0.8 * s, -0.6, 0.4), 1.0)
		set_down(out, side, &"pole", place)


## The back of the left glove across the forehead
func _wipe_brow(out: ClimberPose, share: float, at: float) -> void:
	if share <= 0.0:
		return
	var across := ramp(0.7, 1.35, at) - ramp(1.45, 1.95, at) * 0.75
	out.neck = out.neck * ClimberPose.turned(0.07 * share, 0.0)
	out.head = out.head * ClimberPose.turned(0.05 * share, (0.10 - 0.24 * across) * share, 0.05 * share)
	var head := head_of(out)
	var turn := head.basis.get_rotation_quaternion() * ClimberPose.hand_turn(ClimberPose.LEFT,
			Vector3(0.05, -1.0, 0.1), Vector3(1.0, 0.10, -0.25 + 0.35 * across))
	bring(out.hands[ClimberPose.LEFT], share, head * Vector3(0.075 - 0.15 * across, 0.135, -0.150),
			turn, Vector3(-1.0, 0.15 + 0.25 * across, -0.35), 0.35)


## Both hands before the face: turned over, the fingers worked, breathed on
func _see_to_hands(sense: ClimberSense, out: ClimberPose, share: float, at: float) -> void:
	if share <= 0.0:
		return
	var blow := spell(at, 3.4, 6.2, 0.7)
	out.neck = out.neck * ClimberPose.turned(-0.30 * share, 0.0)
	out.head = out.head * ClimberPose.turned((-0.24 + 0.10 * blow) * share, 0.10 * sin(at * 1.3) * (1.0 - blow) * share)
	out.shrug = maxf(out.shrug, share * (0.25 + 0.35 * blow))
	var chest := chest_of(out)
	var head := head_of(out)
	var over := ramp(1.5, 2.3, at)
	for side in 2:
		var s := ClimberPose.SIDE[side]
		# Palms up, then the backs: the thumbs go over the top
		var roll := PI * (0.12 + 0.76 * over)
		var thumb := Vector3(cos(roll) * s, sin(roll), 0.0)
		var turn := ClimberPose.hand_turn(side, thumb, Vector3(-0.30 * s, 0.25, -1.0))
		var stiff := lerpf(1.0, 0.45, sense.numb_hands)
		var bend := 0.42 + 0.38 * stiff * sin(at * lerpf(6.5, 3.6, sense.numb_hands) + 0.9 * side)
		var place := chest * Vector3(0.095 * s, 1.215 + 0.012 * sin(at * 2.1 + side), -0.33)
		var to_mouth := head * Vector3(0.042 * s, 0.015, -0.165)
		var cupped := ClimberPose.hand_turn(side, Vector3(-0.25 * s, 0.35, 1.0), Vector3(-0.35 * s, 1.0, 0.0))
		place = place.lerp(to_mouth, blow)
		turn = (chest.basis.get_rotation_quaternion() * turn).slerp(head.basis.get_rotation_quaternion() * cupped, blow)
		bring(out.hands[side], share, place, turn, chest.basis * Vector3(0.55 * s, -1.0, 0.25), lerpf(bend, 0.55, blow))


## Thumbs under the straps: shoulder the pack higher, and let it settle
func _heave_pack(out: ClimberPose, share: float, at: float) -> void:
	if share <= 0.0:
		return
	var heave := spell(at, 0.9, 1.7, 0.32)
	out.hips_at.y -= 0.035 * spell(at, 0.55, 1.15, 0.3) * share
	out.chest = out.chest * ClimberPose.turned((-0.10 * heave + 0.05) * share, 0.0, 0.05 * sin(at * 2.6) * share)
	out.shrug = maxf(out.shrug, heave * share)
	out.pack = ClimberPose.turned(0.06 * heave * share)
	var chest := chest_of(out)
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var turn := chest.basis.get_rotation_quaternion() * ClimberPose.hand_turn(side,
				Vector3(0.15 * s, 1.0, 0.05), Vector3(-0.8 * s, 0.1, 0.35))
		bring(out.hands[side], share, chest * Vector3(0.120 * s, 1.305 + 0.035 * heave, -0.150), turn,
				chest.basis * Vector3(0.45 * s, -1.0, 0.15), 0.8)


# =============================================================================
# CRAMPONS, SKIS, BOARD
# =============================================================================

enum Change { CRAMPONS_ON, CRAMPONS_OFF, BOARDS_ON, BOARDS_OFF }


func _change_gear(sense: ClimberSense, out: ClimberPose) -> void:
	var air := _breathe(sense, lerpf(1.8, 3.4, sense.fatigue), lerpf(0.008, 0.028, sense.fatigue))
	match _which_change(sense):
		Change.CRAMPONS_ON:
			_strap_crampons(sense, out, true, air)
		Change.CRAMPONS_OFF:
			_strap_crampons(sense, out, false, air)
		Change.BOARDS_ON:
			_step_into_boards(sense, out, air)
		Change.BOARDS_OFF:
			_step_out_of_boards(sense, out, air)


## What is being done to the feet
func _which_change(sense: ClimberSense) -> Change:
	if _on_boards(sense):
		return Change.BOARDS_OFF
	if sense.is_set(ClimberSense.ONTO_SKIS):
		return Change.BOARDS_ON
	return Change.CRAMPONS_OFF if sense.footwear == GameEnums.Footwear.CRAMPONS else Change.CRAMPONS_ON


## Down on one knee over the front boot, change knees at the middle, up and stamp
func _strap_crampons(sense: ClimberSense, out: ClimberPose, on: bool, air: float) -> void:
	var through := sense.amount
	# The first knee down is the one that has the snow nearest
	var first_down := ClimberPose.LEFT if sense.downhill.x > 0.35 else ClimberPose.RIGHT
	var front := 1 - first_down
	if through < 0.10:
		_stand_ready(sense, _one, air)
		_kneel_at_boot(sense, _two, first_down, 0.0, on, air)
		_move_over(out, _one, _two, through / 0.10, front)
	elif through < 0.47:
		# There is nothing to strap on until it has come off the pack
		var works := (through - 0.20) / 0.27 if on else (through - 0.10) / 0.37
		_kneel_at_boot(sense, out, first_down, maxf(works, 0.0), on, air)
	elif through < 0.56:
		_kneel_at_boot(sense, _one, first_down, 1.0, on, air)
		_kneel_at_boot(sense, _two, front, 0.0, on, air)
		var change := (through - 0.47) / 0.09
		_move_over(out, _one, _two, change, first_down)
		out.hips_at.y += 0.13 * sin(PI * change)
	elif through < 0.87:
		# Nor anything left to do with both on the snow, to be packed away
		_kneel_at_boot(sense, out, front, minf((through - 0.56) / (0.31 if on else 0.20), 1.0), on, air)
	else:
		_kneel_at_boot(sense, _one, front, 1.0, on, air)
		_stand_ready(sense, _two, air)
		_move_over(out, _one, _two, clampf((through - 0.87) / 0.075, 0.0, 1.0), front)
		_stamp(sense, out, (through - 0.945) / 0.055)
	out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out))
	_carry_crampons(sense, out, through, front, on)
	_leave_axe_beside(sense, out, through)


## On both feet, as before and after
func _stand_ready(sense: ClimberSense, out: ClimberPose, air: float) -> void:
	out.stand()
	for side in 2:
		if _on_boards(sense):
			_foot_stays(out, side)
		else:
			_put_foot(sense, out, side, _stood.feet[side].at.x, _stood.feet[side].at.z, 0.13)
	bow(out, 0.10 + 0.14 * sense.fatigue - air)
	var between := (out.feet[0].at + out.feet[1].at) * 0.5
	out.hips_at = Vector3(between.x, minf(out.feet[0].at.y, out.feet[1].at.y) + STANDING - 0.015, between.z)
	out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out))
	out.neck = ClimberPose.turned(-0.16)
	out.head = ClimberPose.turned(-0.16)
	for side in 2:
		hang(out, side, 0.10, 0.14, 0.36, 0.3)


## Two stamps to feel whether it all sits
func _stamp(sense: ClimberSense, out: ClimberPose, through: float) -> void:
	if through <= 0.0:
		return
	for side in 2:
		var turn := clampf(through * 2.0 - side, 0.0, 1.0)
		var up := sin(PI * minf(turn * 1.25, 1.0))
		out.feet[side].at.y += 0.11 * up
		out.hips_at.x -= 0.03 * ClimberPose.SIDE[side] * up
		if turn >= 0.8 and not _stamped[side]:
			_stamped[side] = true
			if sense.delta > 0.0 and planted.is_valid():
				planted.call(side)
		elif turn < 0.8:
			_stamped[side] = false



## On one knee with both hands at the boot in front. `through` 0-1: the work
func _kneel_at_boot(sense: ClimberSense, out: ClimberPose, down: int, through: float, on: bool, air: float) -> void:
	out.stand()
	var front := 1 - down
	var s := ClimberPose.SIDE[front]
	bow(out, 0.9)
	_kneel_legs(sense, out, down, 0.16)
	var boot := out.feet[front]
	var place := boot.at + boot.turn * Vector3(0.0, 0.10, -0.04)
	bow_to(out, place, ARMS_REACH, 0.55 - air, -0.10 * s, 0.22 * s)
	_kneel_legs(sense, out, down, 0.16)
	look_at(out, place)
	out.shrug = 0.15 + 2.0 * air
	_work_at_boot(sense, out, front, through, on)


## Where the outer and the inner hand are at the boot, in the boot's own space
## (x outwards, toes at -z): one line for every thing done, with when it is done
const BOOT_WORK := [
	[0.00, Vector3(0.070, 0.10, -0.17), Vector3(-0.060, 0.10, -0.16)],
	[0.22, Vector3(0.062, 0.065, -0.205), Vector3(-0.052, 0.065, -0.205)],  # the bail over the toe
	[0.36, Vector3(0.066, 0.075, -0.185), Vector3(-0.056, 0.070, -0.190)],
	[0.48, Vector3(0.068, 0.075, 0.085), Vector3(-0.060, 0.120, -0.040)],   # the lever at the heel
	[0.60, Vector3(0.060, 0.150, 0.095), Vector3(-0.056, 0.120, -0.030)],   # and up with it
	[0.72, Vector3(0.056, 0.150, -0.030), Vector3(-0.046, 0.155, -0.050)],  # the strap through its rings
	[0.84, Vector3(0.150, 0.215, -0.060), Vector3(-0.040, 0.150, -0.050)],  # pulled tight
	[0.92, Vector3(0.070, 0.150, -0.040), Vector3(-0.046, 0.150, -0.050)],
	[1.00, Vector3(0.075, 0.130, -0.100), Vector3(-0.060, 0.130, -0.100)],
]


func _work_at_boot(sense: ClimberSense, out: ClimberPose, boot_side: int, through: float, on: bool) -> void:
	# Taking them off is the same backwards
	var at := through if on else 1.0 - through
	var i := 0
	while i < BOOT_WORK.size() - 2 and at > BOOT_WORK[i + 1][0]:
		i += 1
	var share := ramp(BOOT_WORK[i][0], BOOT_WORK[i + 1][0], at)
	var boot := out.feet[boot_side]
	var chest := chest_of(out)
	# Fingers that cannot feel fumble, and more slowly
	var clumsy := sense.numb_hands
	var quick := lerpf(9.0, 4.5, clumsy)
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var outer := side == boot_side
		var spot: Vector3 = (BOOT_WORK[i][1 if outer else 2] as Vector3).lerp(BOOT_WORK[i + 1][1 if outer else 2], share)
		spot.x *= ClimberPose.SIDE[boot_side]
		var busy := Vector3(sin(sense.clock * quick + side), sin(sense.clock * quick * 0.73 + 2.0 * side),
				sin(sense.clock * quick * 0.57 + 4.0)) * lerpf(0.006, 0.012, clumsy)
		var at_boot := boot.at + boot.turn * (spot + busy + Vector3(0.0, 0.025, 0.0))
		var turn := chest.basis.get_rotation_quaternion().slerp(boot.turn, 0.55) \
				* ClimberPose.hand_turn(side, Vector3(-0.35 * s, 0.35, -1.0), Vector3(-0.45 * s, -1.0, -0.35))
		var hand := out.hands[side]
		hand.at = at_boot
		hand.turn = turn
		hand.elbow = Vector3(0.9 * s, 0.35, 0.35)
		hand.fixed = 1.0
		hand.curl = 0.62 + 0.22 * sin(sense.clock * quick * 0.61 + 1.7 * side)


## The pair comes off the pack and down on the snow between the boots. From there
## each crampon goes under its boot, and off again the same way back.
func _carry_crampons(sense: ClimberSense, out: ClimberPose, through: float, front: int, on: bool) -> void:
	const TAKES := 0.05
	var between := _crampon_between(sense)
	for side in 2:
		var first := side == front
		var goes := (through - (0.215 if first else 0.585)) / TAKES if on \
				else 1.0 - (through - (0.39 if first else 0.715)) / TAKES
		_crampon_to_boot(out, side, clampf(goes, 0.0, 1.0), between)
	# When it is as far with the pair as in putting them on: laid down at 0.215
	var at := through if on else 0.215 - (through - 0.765) * 0.96
	if at > 0.245:
		return
	var bundle := between * Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(0.0, 0.035, -0.06))
	var hand := out.hands[ClimberPose.LEFT]
	# Back to the pack, round the side, and to the front
	var chest := chest_of(out)
	var back := ramp(0.02, 0.09, at) * (1.0 - ramp(0.12, 0.20, at))
	var turn := chest.basis.get_rotation_quaternion()
	bring(hand, back, chest * Vector3(-0.30, 1.13, 0.22), turn * ClimberPose.hand_turn(ClimberPose.LEFT,
			Vector3(0.0, 0.3, -1.0), Vector3(0.7, -0.5, 0.4)), chest.basis * Vector3(-0.6, 0.3, 1.0), 0.8)
	bring(hand, spell(at, 0.13, 0.245, 0.05), bundle.origin + Vector3(0.0, 0.07, 0.0),
			ClimberPose.hand_turn(ClimberPose.LEFT, Vector3(0.2, 0.0, -1.0), Vector3(0.1, -1.0, 0.0)),
			Vector3(-0.9, 0.3, 0.4), 0.8)
	if at > 0.215:
		return
	model.show_prop(&"gear_crampon_left", &"")
	model.show_prop(&"gear_crampon_right", &"")
	if at < 0.10:
		for foot in out.feet:
			foot.crampon = ClimberPose.Crampon.STOWED
		return
	var carried := Transform3D(Basis(hand.turn), hand.at) * Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0.0, -0.05, 0.0))
	set_down(out, ClimberPose.LEFT, &"crampons_stowed", carried.interpolate_with(bundle, ramp(0.17, 0.205, at)))


## A crampon on its way from the snow (0) to the boot (1), which is lifted for it
func _crampon_to_boot(out: ClimberPose, side: int, goes: float, between: Transform3D) -> void:
	var foot := out.feet[side]
	var key: StringName = &"gear_crampon_left" if side == ClimberPose.LEFT else &"gear_crampon_right"
	if goes >= 1.0:
		foot.crampon = ClimberPose.Crampon.ON
		model.show_prop(key, &"")
		return
	foot.crampon = ClimberPose.Crampon.OUT
	var under := Transform3D(Basis(foot.turn), foot.at)
	model.show_prop(key, &"crampon_left" if side == ClimberPose.LEFT else &"crampon_right",
			between.interpolate_with(under, ramp(0.15, 0.80, goes)))
	foot.at.y += 0.06 * spell(goes, 0.0, 1.0, 0.25)


## Where a crampon lies: between the boots, its points in the snow
func _crampon_between(sense: ClimberSense) -> Transform3D:
	var at := _on_ground(sense, 0.0, -0.30)
	return Transform3D(Basis(Quaternion(Vector3.UP, sense.normal_at(at))), at)


## Into the snow on the way down, out of it on the way up
func _leave_axe_beside(sense: ClimberSense, out: ClimberPose, through: float) -> void:
	if not _axe_stands:
		return
	var hand := out.hands[ClimberPose.RIGHT]
	var grips := maxf(spell(through, -0.02, 0.13, 0.05), spell(through, 0.86, 1.2, 0.035) * (1.0 - ramp(0.905, 0.945, through)))
	bring(hand, grips, _axe_place.origin, _axe_place.basis.get_rotation_quaternion(), Vector3(0.8, 0.0, 0.6), 1.0)
	if through > 0.075 and through < 0.905:
		set_down(out, ClimberPose.RIGHT, &"axe", _axe_place)
	else:
		out.hold(ClimberPose.RIGHT, &"axe", ClimberProps.AXE_BY_HEAD)


## Skis or board off the pack and onto the snow, then one boot after the other:
## step in, stamp the heel down, bend to the binding
func _step_into_boards(sense: ClimberSense, out: ClimberPose, air: float) -> void:
	var through := sense.amount
	var skis := sense.carries(GameEnums.GearType.SKIS)
	for side in 2:
		var spot := _binding(sense, side, skis)
		var steps_in := (through - (0.21 if side == ClimberPose.LEFT else 0.53)) / 0.09
		var foot := out.feet[side]
		# First out of the way of what is laid down, then in from there
		_put_foot(sense, _one, side, 0.34 * ClimberPose.SIDE[side] if skis else -0.36, 0.0 if skis else spot.origin.z, 0.1)
		if not skis:
			_one.feet[side].turn = _one.feet[side].turn * Quaternion(Vector3.UP, -PI * 0.42)
		_carry_foot(_stood.feet[side], _one.feet[side], foot, (through - 0.03 - 0.06 * side) / 0.07, 0.08)
		if steps_in > 0.0:
			_two.feet[side].at = spot.origin
			_two.feet[side].turn = spot.basis.get_rotation_quaternion()
			_two.feet[side].knee = Vector3.ZERO
			_two.feet[side].toes = 0.0
			_carry_foot(_one.feet[side], _two.feet[side], foot, minf(steps_in, 1.0), 0.12)
			# Toe first, then the heel down onto the pin
			var heel := (1.0 - ramp(1.05, 1.35, steps_in)) * ramp(0.5, 0.9, steps_in)
			_lift_heel(foot, 0.30 * heel)
	var bends_left := spell(through, 0.31, 0.50, 0.065)
	var bends_right := spell(through, 0.63, 0.84, 0.065)
	var facing := Quaternion.IDENTITY if skis else Quaternion(Vector3.UP, -PI * 0.42 * ramp(0.03, 0.16, through))
	var stands_on := ramp(0.19, 0.23, through) * (1.0 - ramp(0.29, 0.33, through)) - ramp(0.51, 0.55, through) * (1.0 - ramp(0.61, 0.65, through))
	_bend_to_bindings(sense, out, bends_left, bends_right, stands_on, facing, air)
	var lays := spell(through, 0.125, 0.245, 0.05)
	if lays > 0.0:
		_bend_to_snow(sense, out, lays, facing)
	_lay_down_boards(sense, out, through, skis)


## Out of the bindings one boot after the other. The skis stay where they were.
func _step_out_of_boards(sense: ClimberSense, out: ClimberPose, air: float) -> void:
	var through := sense.amount
	var skis := sense.footwear == GameEnums.Footwear.SKIS
	var bends_left := spell(through, 0.03, 0.36, 0.09)
	var bends_right := spell(through, 0.46, 0.76, 0.09)
	for side in 2:
		var foot := out.feet[side]
		var stood := _stood.feet[side]
		_carry_foot(stood, stood, foot, 0.0, 0.0)
		foot.ski = stood.ski
		if not skis:
			continue
		var ski := Transform3D(Basis(stood.turn), stood.at) * stood.ski
		var steps_out := (through - (0.34 if side == ClimberPose.LEFT else 0.75)) / 0.12
		_put_foot(sense, _one, side, stood.at.x + 0.24 * ClimberPose.SIDE[side], stood.at.z, 0.15)
		_carry_foot(stood, _one.feet[side], foot, clampf(steps_out, 0.0, 1.0), 0.10)
		foot.ski = Transform3D(Basis(foot.turn), foot.at).affine_inverse() * ski
	var stands_on := ramp(0.32, 0.36, through) * (1.0 - ramp(0.44, 0.48, through)) - ramp(0.73, 0.77, through) * (1.0 - ramp(0.85, 0.90, through))
	_bend_to_bindings(sense, out, bends_left, bends_right, stands_on, _facing_of_feet(sense, out), air)
	if skis:
		_stand_poles(sense, out, 0, 1.0 - bends_left)
		_stand_poles(sense, out, 1, 1.0 - bends_right)


## Where a boot belongs on its ski or on the board: the sole on the top sheet
func _binding(sense: ClimberSense, side: int, skis: bool) -> Transform3D:
	var s := ClimberPose.SIDE[side]
	var at := _on_ground(sense, 0.12 * s if skis else 0.0, 0.0 if skis else 0.26 * s)
	var normal := sense.normal_at(at)
	var left := 0.0 if skis else -PI * 0.5 - 0.20 * s
	return Transform3D(Basis(Quaternion(Vector3.UP, normal) * Quaternion(Vector3.UP, left)), at + normal * SKI_THICK)


## Up on the toes by this angle, the ball of the foot staying where it is
static func _lift_heel(foot: ClimberPose.Foot, angle: float) -> void:
	const BALL := Vector3(0.0, 0.0, -0.135)
	var flat := foot.turn
	foot.turn = flat * Quaternion(Vector3.RIGHT, -angle)
	foot.at += flat * BALL - foot.turn * BALL


## On both feet, bent to the left or the right boot, or upright. `stands_on`: all
## the weight on the right foot (1) or the left one (-1), while the other moves
func _bend_to_bindings(sense: ClimberSense, out: ClimberPose, left: float, right: float, stands_on: float, facing: Quaternion, air: float) -> void:
	var bends := maxf(left, right)
	var side := ClimberPose.LEFT if left >= right else ClimberPose.RIGHT
	var s := ClimberPose.SIDE[side]
	var boot := out.feet[side]
	var place := boot.at + boot.turn * Vector3(0.05 * s, 0.13, 0.03)
	var between := (out.feet[0].at + out.feet[1].at) * 0.5
	var weight := (out.feet[1].at - out.feet[0].at) * (0.36 * stands_on - 0.16 * s * bends)
	out.hips_at = between + weight + Vector3(0.0, STANDING - 0.02 - (0.44 if absf(facing.get_euler().y) > 0.5 else 0.34) * bends, 0.0) + facing * Vector3(0.0, 0.0, 0.16 * bends)
	var upright := 0.12 + 0.12 * sense.fatigue - air
	bow(out, upright, 0.0, 0.0, facing)
	if bends > 0.0:
		# As deep as it takes to get there, found upright as if facing ahead
		var working := Vector3(-s * LEFT_SHOULDER.x, LEFT_SHOULDER.y, LEFT_SHOULDER.z)
		var deep := _bow_facing(out, place, facing, upright, working)
		bow(out, lerpf(upright, deep, bends), -0.12 * s * bends, 0.12 * s * bends, facing)
		look_at(out, place, bends)
	else:
		out.neck = ClimberPose.turned(-0.14)
		out.head = ClimberPose.turned(-0.14)
	out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out))
	var quick := lerpf(8.0, 4.0, sense.numb_hands)
	for arm in 2:
		var a := ClimberPose.SIDE[arm]
		hang(out, arm, 0.12, 0.16, 0.36, 0.3)
		var at_work := left if arm == ClimberPose.LEFT else right
		hand_on_thigh(out, arm, maxf(bends - at_work, 0.0))
		if at_work > 0.0:
			# Pushing the lever down and pulling at the strap
			var tug := sin(sense.clock * quick)
			var hold_at := out.feet[arm].at + out.feet[arm].turn * Vector3(0.055 * a, 0.15 + 0.025 * tug, 0.06 - 0.02 * tug)
			var chest_turn := chest_of(out).basis.get_rotation_quaternion()
			var turn := chest_turn.slerp(out.feet[arm].turn, 0.6) * ClimberPose.hand_turn(arm, Vector3(-0.3 * a, 0.3, -1.0), Vector3(-0.35 * a, -1.0, -0.2))
			bring(out.hands[arm], at_work, hold_at, turn, facing * Vector3(0.9 * a, 0.3, 0.4), 0.75)


## Bent down in front with both hands, to lay something on the snow
func _bend_to_snow(sense: ClimberSense, out: ClimberPose, share: float, facing: Quaternion) -> void:
	out.hips_at += Vector3(0.0, -0.30 * share, 0.0) + facing * Vector3(0.0, 0.0, 0.16 * share)
	var ahead := facing * Vector3(0.0, 0.0, -0.22)
	var place := _on_ground(sense, ahead.x, ahead.z) + Vector3(0.0, 0.06, 0.0)
	var deep := _bow_facing(out, place, facing, 0.12)
	bow(out, lerpf(0.12, deep, share), 0.0, 0.0, facing)
	out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out))
	look_at(out, place, share)


## How far to bow, facing this way, until the hands get to a place
static func _bow_facing(out: ClimberPose, place: Vector3, facing: Quaternion, least: float, shoulder := BETWEEN_SHOULDERS) -> float:
	var hips := out.hips_at
	out.hips_at = Vector3.ZERO
	var deep := bow_to(out, facing.inverse() * (place - hips), ARMS_REACH - 0.02, least, 0.0, 0.0, shoulder)
	out.hips_at = hips
	return deep


## The skis (or the board) come round from the pack in both hands and go down
func _lay_down_boards(sense: ClimberSense, out: ClimberPose, through: float, skis: bool) -> void:
	var chest := chest_of(out)
	var comes := ramp(0.05, 0.12, through)
	var goes_down := ramp(0.12, 0.20, through)
	var in_hand := spell(through, 0.0, 0.225, 0.05)
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var spot := _binding(sense, side, skis)
		if not skis:
			var middle := _on_ground(sense, 0.0, 0.0)
			spot = Transform3D(Basis(Quaternion(Vector3.UP, sense.normal_at(middle))), middle + sense.normal_at(middle) * SKI_THICK)
		var apart := s * (1.0 if skis else 0.0)
		# Tips up on the pack, over the shoulder, tips up in front of the chest
		var over := Vector3(0.14 * apart, 1.22, 0.30).lerp(Vector3(0.14 * apart + 0.55 * s * float(skis), 1.35, 0.0), comes) \
				.lerp(Vector3(0.14 * apart + 0.55 * s * float(skis), 1.35, 0.0).lerp(Vector3(0.12 * apart, 0.98, -0.50), comes), comes)
		var upright := Transform3D(chest.basis * Basis(Vector3.RIGHT, PI * 0.5), chest * over)
		var place := upright.interpolate_with(spot, goes_down)
		var hand := out.hands[side]
		if in_hand > 0.0:
			var grip_at := place * Vector3(0.05 * s if skis else 0.15 * s, 0.03, -0.22)
			var turn := place.basis.get_rotation_quaternion() * ClimberPose.hand_turn(side, Vector3(0.0, 0.2, -1.0), Vector3(-0.8 * s, -0.6, 0.0))
			bring(hand, in_hand, grip_at, turn, chest.basis * Vector3(0.9 * s, -0.3, 0.4), 0.85)
		if through < 0.04:
			continue
		if side == ClimberPose.LEFT:
			set_down(out, side, &"ski" if skis else &"board", place)
		elif skis:
			model.show_prop(&"gear_ski", &"ski", place)
			if through > 0.20:
				_stand_poles(sense, out, side, spell(through, 0.20, 0.66, 0.05) + ramp(0.82, 0.88, through))


## A pole standing in the snow beside the climber, with the hand on it or not
func _stand_poles(sense: ClimberSense, out: ClimberPose, side: int, share: float) -> void:
	var s := ClimberPose.SIDE[side]
	var up := Vector3(-0.08 * s, 1.0, 0.10).normalized()
	var top := _on_ground(sense, 0.48 * s, -0.24) + up * (POLE_LENGTH - 0.06)
	var turn := ClimberPose.hand_turn(side, up, Vector3(-0.35 * s, 0.0, -1.0))
	bring(out.hands[side], share, top, turn, Vector3(0.8 * s, -0.7, 0.4), 1.0)
	set_down(out, side, &"pole", Transform3D(Basis(turn), top) * ClimberProps.UPRIGHT)


# =============================================================================
# SNOW PIT
# =============================================================================

## Length of the shovel from the middle of its grip to the edge of the blade, and
## how far down the shaft the other hand is
const SHOVEL := 0.95
const LOWER_HAND := 0.46

## Shovelfuls, over this part of the time
const SHOVELFULS := 8
const DIGS_FROM := 0.05
const DIGS_TO := 0.80

## One shovelful, as moments of equal length: ready, in, pried loose, up, round
## and thrown, on the way back.
## Where the blade's edge is: to the right, over the snow, ahead of the feet
const BLADE_AT: Array[Vector3] = [
	Vector3(0.0, 0.16, -0.66), Vector3(0.0, -0.17, -0.72), Vector3(0.03, -0.03, -0.92),
	Vector3(-0.03, 0.42, -0.98), Vector3(-0.80, 0.64, -0.76), Vector3(-0.42, 0.38, -0.86),
]
## The shaft: steepness, how far the grip is to the right of the blade, and how far
## the blade is tipped over to the left (all radians)
const SHAFT: Array[Vector3] = [
	Vector3(0.96, 0.30, 0.0), Vector3(1.02, 0.22, 0.0), Vector3(0.56, 0.30, 0.0),
	Vector3(0.34, 0.30, 0.0), Vector3(0.22, 1.05, 0.95), Vector3(0.55, 0.65, 0.25),
]
## The body: bent forward, turned to the left (radians), and the hips sunk (m)
const DIG_BODY: Array[Vector3] = [
	Vector3(0.66, 0.0, 0.10), Vector3(0.86, -0.05, 0.15), Vector3(0.88, -0.03, 0.17),
	Vector3(0.58, 0.12, 0.09), Vector3(0.42, 0.80, 0.05), Vector3(0.52, 0.40, 0.07),
]


## Digging ahead and throwing to the left, then down on a knee before the wall
func _dig(sense: ClimberSense, out: ClimberPose) -> void:
	var through := sense.amount
	var air := _breathe(sense, lerpf(2.4, 4.0, sense.fatigue), lerpf(0.010, 0.030, sense.fatigue))
	if through <= DIGS_TO:
		_shovel_snow(sense, out, clampf((through - DIGS_FROM) / (DIGS_TO - DIGS_FROM), 0.0, 1.0), air)
	elif through < 0.86:
		_shovel_snow(sense, _one, 1.0, air)
		_look_at_layers(sense, _two, 0.0, air)
		_move_over(out, _one, _two, (through - DIGS_TO) / (0.86 - DIGS_TO), ClimberPose.LEFT)
	else:
		_look_at_layers(sense, out, (through - 0.86) / 0.14, air)
	out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out))


## A moment between two of a round of them, without stopping at any
static func _round(moments: Array[Vector3], at: float) -> Vector3:
	var count := moments.size()
	var i := int(at) % count
	return moments[i].cubic_interpolate(moments[(i + 1) % count], moments[(i + count - 1) % count],
			moments[(i + 2) % count], at - floorf(at))


func _shovel_snow(sense: ClimberSense, out: ClimberPose, through: float, air: float) -> void:
	out.stand()
	var round_now := through * SHOVELFULS
	var number := floorf(minf(round_now, SHOVELFULS - 0.001))
	var at := minf(round_now, SHOVELFULS - 0.0001) - number
	# In and up take effort, the throw is quick, coming back is not
	var moment := (at + 0.055 * sin(TAU * at)) * BLADE_AT.size()
	var spread := 0.13 * sin(number * 2.4 + 0.6) * (1.0 - ramp(0.6, 0.8, at)) if through < 1.0 else 0.0

	_put_foot(sense, out, ClimberPose.LEFT, -0.17, -0.20, 0.15)
	_put_foot(sense, out, ClimberPose.RIGHT, 0.17, 0.17, 0.35)
	var body := _round(DIG_BODY, moment)
	var between := (out.feet[0].at + out.feet[1].at) * 0.5
	var pushes := spell(at, 0.03, 0.40, 0.12)
	var throws := spell(at, 0.52, 0.86, 0.13)
	out.hips_at = Vector3(-0.045 * throws + 0.02 * pushes, minf(between.y, out.feet[0].at.y + 0.10) + STANDING - body.z,
			0.10 - 0.07 * pushes)
	bow(out, body.x - air, body.y, 0.10 * throws)
	out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out))
	_hold_shovel(sense, out, _round(BLADE_AT, moment) + Vector3(spread, 0.0, 0.0), _round(SHAFT, moment), body)
	# Eyes on the blade, and after the snow for a moment
	look_at(out, _on_ground(sense, -0.7 * throws, -0.75) + Vector3(0.0, 0.3 * throws, 0.0), 0.85)


## The shovel by its two ends: the blade is where the snow is, the right hand on
## the grip and the left one round the shaft follow from that, and the back bends
## as far as they need
func _hold_shovel(sense: ClimberSense, out: ClimberPose, blade: Vector3, shaft: Vector3, body: Vector3) -> void:
	var at := blade
	# Where it goes in is on the snow, wherever that is; the throw is not
	at.y += lerpf(sense.ground_at(Vector3(blade.x, 0.0, blade.z)), out.feet[0].at.y, ramp(0.25, 0.75, absf(blade.x)))
	var back := Quaternion(Vector3.UP, shaft.y) * Vector3(0.0, sin(shaft.x), cos(shaft.x))
	var grip := at + back * SHOVEL
	# The hollow of the blade is up
	var hollow := (Vector3.UP - back * back.y).normalized()
	hollow = Quaternion(back, shaft.z) * hollow
	var turn := Basis(back.cross(-hollow), back, -hollow)
	var lower := at + back * (SHOVEL - LOWER_HAND)
	if (chest_of(out) * LEFT_SHOULDER).distance_to(lower) > ARMS_REACH:
		bow_to(out, lower, ARMS_REACH, body.x, body.y, 0.0, LEFT_SHOULDER)
	var right := out.hands[ClimberPose.RIGHT]
	out.grip(ClimberPose.RIGHT, grip, -turn.x, -back)
	right.elbow = Vector3(0.9, 0.15, 0.7)
	right.holds = &"shovel"
	right.held_as = Transform3D(Basis(right.turn), grip).affine_inverse() * Transform3D(turn, grip)
	var from_shoulder := shoulder_of(out, ClimberPose.LEFT).direction_to(lower)
	out.grip(ClimberPose.LEFT, lower, -back, from_shoulder)
	out.hands[ClimberPose.LEFT].elbow = Vector3(-0.9, -0.35, 0.25)


## Kneeling at what has been dug: the left hand goes over the layers, the shovel
## stands beside with the right hand on it
func _look_at_layers(sense: ClimberSense, out: ClimberPose, through: float, air: float) -> void:
	out.stand()
	bow(out, 0.5)
	_kneel_legs(sense, out, ClimberPose.RIGHT, 0.10)
	# Down the wall, and across where something gave
	var down := ramp(0.10, 0.45, through)
	var feels := ramp(0.45, 0.55, through) * sin(sense.clock * 3.1)
	var wall := _on_ground(sense, -0.02 + 0.05 * feels, lerpf(-0.60, -0.46, down))
	var out_of_wall := sense.normal_at(wall)
	bow_to(out, wall, ARMS_REACH, 0.42 - air, -0.10, -0.08)
	_kneel_legs(sense, out, ClimberPose.RIGHT, 0.10)
	look_at(out, wall)
	out.head = out.head * ClimberPose.turned(0.0, 0.0, 0.10 * ramp(0.5, 0.7, through))
	hang(out, ClimberPose.LEFT, 0.5, 0.1, 0.3, 0.2)
	var fingers := Vector3(0.30, 0.0, -1.0).slide(out_of_wall)
	var flat := ClimberPose.hand_turn(ClimberPose.LEFT, Vector3(1.0, 0.1, 0.25), fingers)
	bring(out.hands[ClimberPose.LEFT], 1.0, wall + out_of_wall * 0.03, flat, Vector3(-0.9, 0.2, 0.3), 0.12)
	var foot_of_it := _on_ground(sense, 0.42, -0.30)
	var up := Vector3(-0.05, 1.0, 0.08).normalized()
	var top := foot_of_it + up * (SHOVEL - 0.20)
	var aside := up.cross(Vector3.BACK).normalized()
	var turn := Basis(aside, up, aside.cross(up))
	var right := out.hands[ClimberPose.RIGHT]
	out.grip(ClimberPose.RIGHT, top, -turn.x, -up)
	right.elbow = Vector3(0.8, -0.2, 0.6)
	right.holds = &"shovel"
	right.held_as = Transform3D(Basis(right.turn), top).affine_inverse() * Transform3D(turn, top)


# =============================================================================
# DOWN
# =============================================================================

## Not getting up: the knees give, then an arm, and they lie on their side
## across the slope or with the head up it, whichever way they were facing
func _lie(sense: ClimberSense, out: ClimberPose) -> void:
	var t := sense.time
	var air := _breathe(sense, lerpf(2.6, 1.35, ramp(2.0, 12.0, t)), lerpf(0.030, 0.013, ramp(2.0, 12.0, t)))
	# Toward the hill, if it is to one side: that is the shorter way down
	var side := ClimberPose.LEFT if sense.downhill.x > 0.3 else ClimberPose.RIGHT
	if t < 1.25:
		_stand_ready(sense, _one, air)
		_slump(sense, _two, 0.0, side, air)
		out.blend(_one, _two, ramp(0.0, 1.25, t))
		# The feet stay: only the heels come up
		for foot in 2:
			_carry_foot(_one.feet[foot], _two.feet[foot], out.feet[foot], t / 1.25, 0.0)
	elif t < 2.5:
		_slump(sense, out, ramp(1.45, 2.5, t), side, air)
	elif t < 3.7:
		_slump(sense, _one, 1.0, side, air)
		_lie_on_side(sense, _two, side, air, t)
		out.blend(_one, _two, ramp(2.5, 3.7, t))
	else:
		_lie_on_side(sense, out, side, air, t)
	if _axe_stands:
		_drop_axe(sense, out, t)
	elif sense.footwear == GameEnums.Footwear.SKIS:
		for hand in 2:
			_drop_pole(sense, out, hand, side, t)


## Sitting back on the heels, the head down; `gives` 0-1: over onto one arm
func _slump(sense: ClimberSense, out: ClimberPose, gives: float, side: int, air: float) -> void:
	if _on_boards(sense):
		_sink_on_boards(sense, out, gives, side, air)
		return
	out.stand()
	var s := ClimberPose.SIDE[side]
	# Across a slope the hips tip with it and the knees go together, so that both
	# are in the snow; the back makes up for it
	var across := atan2(sense.ground_at(Vector3(0.13, 0.0, -0.36)) - sense.ground_at(Vector3(-0.13, 0.0, -0.36)), 0.26)
	var level := 1.0 - clampf(absf(across) / 0.6, 0.0, 1.0)
	var over := -0.30 * s * gives * level
	bow(out, 0.62 + 0.18 * gives - air, -0.25 * s * gives, -0.85 * s * gives - over - 0.70 * across)
	out.hips = ClimberPose.turned(-0.20, 0.0, over + 0.70 * across)
	var knees := _on_ground(sense, 0.0, -0.36) + Vector3(0.0, KNEE_IN_SNOW, 0.0)
	out.hips_at = _sat_back(sense, knees) + Vector3(0.04 * s * gives, -HIP_JOINT.y - 0.02 * gives, 0.0)
	for leg in 2:
		_kneel_on(sense, out, leg, Vector3(lerpf(0.065, 0.13, level) * ClimberPose.SIDE[leg], 0.0, -0.36), false)
	out.neck = ClimberPose.turned(-0.30, 0.0, 0.10 * s * gives)
	out.head = ClimberPose.turned(-0.30, 0.0, 0.10 * s * gives)
	for arm in 2:
		hang(out, arm, 0.35, 0.08, 0.30, 0.4)
	var under := _on_ground(sense, 0.50 * s, -0.42)
	var flat := ClimberPose.hand_turn(side, Vector3(-0.8 * s, 0.0, -0.6), Vector3(0.7 * s, -0.2, -0.7))
	bring(out.hands[side], ramp(0.1, 0.8, gives), under + Vector3(0.0, 0.03, 0.0), flat, Vector3(0.5 * s, 0.3, 0.7), 0.15)


## Nobody kneels on skis: down into a crouch, and over onto the hand beside them
func _sink_on_boards(sense: ClimberSense, out: ClimberPose, gives: float, side: int, air: float) -> void:
	_stand_ready(sense, out, air)
	var s := ClimberPose.SIDE[side]
	var between := (out.feet[0].at + out.feet[1].at) * 0.5
	bow(out, 0.80 - air, -0.15 * s * gives, -0.60 * s * gives)
	out.hips = ClimberPose.turned(-0.25, 0.0, -0.35 * s * gives)
	out.hips_at = between + Vector3(0.24 * s * gives, lerpf(0.52, 0.36, gives), 0.20)
	out.neck = ClimberPose.turned(-0.25, 0.0, 0.10 * s * gives)
	out.head = ClimberPose.turned(-0.25, 0.0, 0.10 * s * gives)
	for arm in 2:
		hang(out, arm, 0.30, 0.10, 0.30, 0.4)
	var under := _on_ground(sense, 0.62 * s, -0.34)
	var flat := ClimberPose.hand_turn(side, Vector3(-0.8 * s, 0.0, -0.6), Vector3(0.7 * s, -0.2, -0.7))
	bring(out.hands[side], ramp(0.1, 0.8, gives), under + Vector3(0.0, 0.03, 0.0), flat, Vector3(0.5 * s, 0.3, 0.7), 0.15)


## On the side, knees drawn up, an arm under the head. Written as if on level
## ground: `figure` lays the whole of it onto the slope.
func _lie_on_side(sense: ClimberSense, out: ClimberPose, side: int, air: float, t: float) -> void:
	out.stand()
	var s := ClimberPose.SIDE[side]
	out.figure = _onto_slope(sense)
	# Not quite on the side: the pack behind, the chest a little toward the snow
	var on_side := Quaternion(Vector3.RIGHT, -0.16) * Quaternion(Vector3.BACK, -s * 1.50)
	out.hips_at = Vector3(-0.12 * s, 0.170, 0.02)
	out.hips = on_side
	out.spine = ClimberPose.turned(-0.20 + air, 0.0, 0.05 * s)
	out.chest = ClimberPose.turned(-0.14 + air, 0.0, -0.02 * s)
	var settles := ramp(3.3, 4.6, t)
	out.neck = ClimberPose.turned(-0.16, 0.0, -s * lerpf(0.02, 0.38, settles))
	out.head = ClimberPose.turned(-0.14, 0.05 * s, -s * lerpf(0.0, 0.30, settles))
	out.shrug = 0.12 + 1.5 * air
	# Slack ankles; skis hold the feet square, side by side on their edges
	var slack := 0.10 if _on_boards(sense) else 0.42
	_lay_leg(out, side, Vector3(-0.72 * s, 0.075, -0.10), Vector3(0.1 * s, 0.0, -1.0), on_side * Quaternion(Vector3.RIGHT, -slack))
	_lay_leg(out, 1 - side, Vector3(-0.60 * s, 0.105, -0.36), Vector3(0.2 * s, -0.25, -1.0), on_side * Quaternion(Vector3.RIGHT, -slack))
	out.grip(side, Vector3(0.62 * s, 0.075, -0.40), Vector3(0.9 * s, 0.1, 0.35), Vector3(0.25 * s, 0.05, -1.0), 0.45)
	out.hands[side].elbow = Vector3(-0.5 * s, 0.06, -0.6)
	out.grip(1 - side, Vector3(0.20 * s, 0.045, -0.36), Vector3(0.85 * s, 0.0, -0.45), Vector3(-0.3 * s, -0.12, -1.0), 0.30 + 0.12 * settles)
	out.hands[1 - side].elbow = Vector3(-0.35 * s, 0.9, -0.2)


## A leg by where its ankle is
static func _lay_leg(out: ClimberPose, side: int, ankle: Vector3, knee: Vector3, turn: Quaternion) -> void:
	var foot := out.feet[side]
	foot.turn = turn
	foot.at = ankle - turn * Vector3(0.0, ClimberRig.ANKLE, 0.0)
	foot.knee = knee
	foot.toes = 0.0


## Level ground onto the slope under the climber, as wide as a body is long
func _onto_slope(sense: ClimberSense) -> Transform3D:
	const HALF := 0.55
	var dx := sense.ground_at(Vector3(HALF, 0.0, 0.0)) - sense.ground_at(Vector3(-HALF, 0.0, 0.0))
	var dz := sense.ground_at(Vector3(0.0, 0.0, HALF)) - sense.ground_at(Vector3(0.0, 0.0, -HALF))
	var normal := Vector3(-dx, 2.0 * HALF, -dz).normalized()
	return Transform3D(Basis(Quaternion(Vector3.UP, normal)), _on_ground(sense, 0.0, 0.0))


## A pole slips out of its hand: ahead of the climber on the side they go down on,
## behind them on the other, clear of the skis
func _drop_pole(sense: ClimberSense, out: ClimberPose, hand_side: int, down: int, t: float) -> void:
	var s := ClimberPose.SIDE[down]
	var grip := _on_ground(sense, 0.50 * s, -0.74) if hand_side == down else _on_ground(sense, -0.22 * s, 0.62)
	var tip := _on_ground(sense, 1.62 * s, -0.60) if hand_side == down else _on_ground(sense, -0.96 * s, 1.52)
	var up := tip.direction_to(grip)
	var side_on := up.cross(sense.normal_at(grip)).normalized()
	var lies := Transform3D(Basis(side_on, up, side_on.cross(up)), grip + Vector3(0.0, 0.03, 0.0))
	var hand := out.hands[hand_side]
	var held := out.figure * Transform3D(Basis(hand.turn), hand.at) * ClimberProps.UPRIGHT
	var late := 0.15 * float(hand_side)
	set_down(out, hand_side, &"pole", held.interpolate_with(lies, ramp(0.30 + late, 0.85 + late, t)))


## The axe slips out of the hand and lies in the snow
func _drop_axe(sense: ClimberSense, out: ClimberPose, t: float) -> void:
	var at := _on_ground(sense, 0.40, -0.30)
	var normal := sense.normal_at(at)
	var flat := Quaternion(Vector3.UP, normal) * Quaternion(Vector3.UP, 0.9) * Quaternion(Vector3.RIGHT, PI * 0.5) * Quaternion(Vector3.UP, 1.45)
	var lies := Transform3D(Basis(flat), at + normal * 0.02)
	var hand := out.hands[ClimberPose.RIGHT]
	var held := out.figure * Transform3D(Basis(hand.turn), hand.at)
	set_down(out, ClimberPose.RIGHT, &"axe", held.interpolate_with(lies, ramp(0.75, 1.35, t)))
