class_name ClimberRig
extends RefCounted
## Bends the climber's skeleton into a ClimberPose: the back joint by joint, the
## arms and legs so that the hands and feet end up where the pose has them.
##
## The skeleton comes from tools/climber (rig.py has the joints). Its bones are
## found by name; a turn here is always about the model's axes, never a bone's
## own, so nothing in this file depends on how the bones are rolled.


# =============================================================================
# MEASURES (metres, the skeleton at rest; ready() reads the real ones)
# =============================================================================

## Shoulder joint of the right arm
const SHOULDER := Vector3(0.185, 1.415, 0.015)
const UPPER_ARM := 0.285
const LOWER_ARM := 0.255
const UPPER_LEG := 0.415
const LOWER_LEG := 0.396

## From the wrist to the middle of the closed fist, in an unturned hand: toward
## the palm's side, and down the fingers
const FIST := Vector2(0.026, 0.082)

## From the sole to the ankle
const ANKLE := 0.105

## A limb never quite straightens: a locked joint pops
const REACH := 0.995

const _BODY: Array[StringName] = [&"Hips", &"Spine", &"Chest", &"UpperChest", &"Neck", &"Head", &"Pack"]
const _LIMB: Array[StringName] = [
	&"Shoulder", &"UpperArm", &"LowerArm", &"Hand", &"Fingers", &"FingerTips", &"Thumb",
	&"UpperLeg", &"LowerLeg", &"Foot", &"Toes",
]
const _SIDES: Array[String] = ["Left", "Right"]

enum { HIPS, SPINE, CHEST, UPPER_CHEST, NECK, HEAD, PACK, FIRST_LIMB }
enum { COLLAR, ARM, FOREARM, HAND, FINGERS, FINGER_TIPS, THUMB, THIGH, SHIN, FOOT, TOES, LIMB_BONES }


# =============================================================================
# STATE
# =============================================================================

var skeleton: Skeleton3D

## Bone index in the skeleton, parent (an index into these arrays), rest
var _bone := PackedInt32Array()
var _parent := PackedInt32Array()
var _rest_at := PackedVector3Array()
var _rest_turn: Array[Quaternion] = []
var _rest_turn_inverse: Array[Quaternion] = []

## This frame: where each joint is, and how far it is turned from rest
var _at := PackedVector3Array()
var _turn: Array[Quaternion] = []

## Per side: rest frames of the arm's and leg's segments (across, along, front)
var _arm_rest: Array[Quaternion] = [Quaternion.IDENTITY, Quaternion.IDENTITY]
var _forearm_rest: Array[Quaternion] = [Quaternion.IDENTITY, Quaternion.IDENTITY]
var _thigh_rest: Array[Quaternion] = [Quaternion.IDENTITY, Quaternion.IDENTITY]
var _shin_rest: Array[Quaternion] = [Quaternion.IDENTITY, Quaternion.IDENTITY]
## Turn from an unturned (hanging) hand to the hand at rest, inverted
var _hang_from_rest: Array[Quaternion] = [Quaternion.IDENTITY, Quaternion.IDENTITY]

var _upper_arm := UPPER_ARM
var _lower_arm := LOWER_ARM
var _upper_leg := UPPER_LEG
var _lower_leg := LOWER_LEG


## Take over a skeleton. False if it is not the climber's.
func setup(target: Skeleton3D) -> bool:
	skeleton = target
	var names: Array[StringName] = _BODY.duplicate()
	for side in _SIDES:
		for limb in _LIMB:
			names.append(StringName(side + limb))
	var count := names.size()
	_bone.resize(count)
	_parent.resize(count)
	_rest_at.resize(count)
	_at.resize(count)
	_rest_turn.resize(count)
	_rest_turn_inverse.resize(count)
	_turn.resize(count)
	for i in count:
		var index := skeleton.find_bone(names[i])
		if index < 0:
			push_error("[ClimberRig] The skeleton has no bone %s" % names[i])
			return false
		_bone[i] = index
		var rest := skeleton.get_bone_global_rest(index)
		_rest_at[i] = rest.origin
		_rest_turn[i] = rest.basis.get_rotation_quaternion()
		_rest_turn_inverse[i] = _rest_turn[i].inverse()
		_turn[i] = Quaternion.IDENTITY
		_at[i] = rest.origin
		var parent := skeleton.get_bone_parent(index)
		_parent[i] = -1 if parent < 0 else names.find(StringName(skeleton.get_bone_name(parent)))
	for side in 2:
		var arm := _of(side, ARM)
		var elbow := _of(side, FOREARM)
		var wrist := _of(side, HAND)
		var thigh := _of(side, THIGH)
		var knee := _of(side, SHIN)
		var ankle := _of(side, FOOT)
		_arm_rest[side] = _segment(_rest_at[elbow] - _rest_at[arm], Vector3.BACK)
		_forearm_rest[side] = _segment(_rest_at[wrist] - _rest_at[elbow], Vector3.BACK)
		_thigh_rest[side] = _segment(_rest_at[knee] - _rest_at[thigh], Vector3.FORWARD)
		_shin_rest[side] = _segment(_rest_at[ankle] - _rest_at[knee], Vector3.FORWARD)
		var along := _rest_at[_of(side, FINGERS)] - _rest_at[wrist]
		_hang_from_rest[side] = Quaternion(Vector3.BACK, atan2(along.x, -along.y)).inverse()
	_upper_arm = _rest_at[_of(1, ARM)].distance_to(_rest_at[_of(1, FOREARM)])
	_lower_arm = _rest_at[_of(1, FOREARM)].distance_to(_rest_at[_of(1, HAND)])
	_upper_leg = _rest_at[_of(1, THIGH)].distance_to(_rest_at[_of(1, SHIN)])
	_lower_leg = _rest_at[_of(1, SHIN)].distance_to(_rest_at[_of(1, FOOT)])
	return true


# =============================================================================
# POSING
# =============================================================================

## Bend the skeleton into the pose
func apply(pose: ClimberPose) -> void:
	_at[HIPS] = pose.hips_at
	_turn[HIPS] = pose.hips
	var half_spine := Quaternion.IDENTITY.slerp(pose.spine, 0.5)
	_follow(SPINE, pose.hips * half_spine)
	_follow(CHEST, _turn[SPINE] * half_spine)
	_follow(UPPER_CHEST, _turn[CHEST] * pose.chest)
	_follow(NECK, _turn[UPPER_CHEST] * pose.neck)
	_follow(HEAD, _turn[NECK] * pose.head)
	_follow(PACK, _turn[UPPER_CHEST] * pose.pack)
	for side in 2:
		_solve_leg(side, pose.feet[side])
		_solve_arm(side, pose.hands[side], pose.shrug)
	_write()


## The height at which the hips have to be for both feet to be reached, given
## that they would like to be at `hips_at`: that height or lower
func reachable_hips(pose: ClimberPose) -> float:
	var highest := pose.hips_at.y
	for side in 2:
		var foot := pose.feet[side]
		var ankle := foot.at + foot.turn * Vector3(0.0, ANKLE, 0.0)
		var socket := pose.hips * (_rest_at[_of(side, THIGH)] - _rest_at[HIPS])
		var flat := Vector2(pose.hips_at.x + socket.x - ankle.x, pose.hips_at.z + socket.z - ankle.z)
		var leg := (_upper_leg + _lower_leg) * REACH
		var up := sqrt(maxf(leg * leg - flat.length_squared(), 0.04))
		highest = minf(highest, ankle.y + up - socket.y)
	return highest


## A joint's place in the model's space, after apply()
func joint(bone_name: StringName) -> Vector3:
	return _at[_find(bone_name)]


## Where a hand's fist is and how it is turned, after apply(): what it holds is
## put there (the shaft along z)
func fist(side: int) -> Transform3D:
	var hand := _of(side, HAND)
	var turn := _turn[hand] * _hang_from_rest[side].inverse()
	var s := ClimberPose.SIDE[side]
	return Transform3D(Basis(turn), _at[hand] + turn * Vector3(-s * FIST.x, -FIST.y, 0.0))


## The sole under a foot, after apply(): skis and what else is stood on go there
func sole(side: int) -> Transform3D:
	var foot := _of(side, FOOT)
	return Transform3D(Basis(_turn[foot]), _at[foot] - _turn[foot] * Vector3(0.0, ANKLE, 0.0))


## The point of the sole under a foot at rest: what is modelled on a boot there is
## with sole() as far as it is from this
func rest_sole(side: int) -> Vector3:
	return _rest_at[_of(side, FOOT)] - Vector3(0.0, ANKLE, 0.0)


## Where things fixed to the pack have gone, after apply(): multiply their place
## at rest by this
func on_pack() -> Transform3D:
	var turn := Basis(_turn[PACK])
	return Transform3D(turn, _at[PACK] - turn * _rest_at[PACK])


## Where a place given for the upright chest is with the chest of this pose, before
## apply(): for a hand that is half held by the body and half by something else
func from_chest(pose: ClimberPose, value: Vector3) -> Vector3:
	var half_spine := Quaternion.IDENTITY.slerp(pose.spine, 0.5)
	var lower := pose.hips * half_spine
	var ribs := lower * half_spine
	var at := pose.hips_at + pose.hips * (_rest_at[SPINE] - _rest_at[HIPS])
	at += lower * (_rest_at[CHEST] - _rest_at[SPINE])
	at += ribs * (_rest_at[UPPER_CHEST] - _rest_at[CHEST])
	return at + ribs * pose.chest * (value - _rest_at[UPPER_CHEST])


## Carry a place (or, with `is_direction`, a direction) given for the upright
## chest along with the chest as it is now
func with_chest(value: Vector3, is_direction := false) -> Vector3:
	if is_direction:
		return _turn[UPPER_CHEST] * value
	return _at[UPPER_CHEST] + _turn[UPPER_CHEST] * (value - _rest_at[UPPER_CHEST])


# =============================================================================
# SOLVING
# =============================================================================

func _of(side: int, bone: int) -> int:
	return FIRST_LIMB + side * LIMB_BONES + bone


func _find(bone_name: StringName) -> int:
	for i in _bone.size():
		if skeleton.get_bone_name(_bone[i]) == bone_name:
			return i
	return 0


## A joint moves with its parent and is turned like this
func _follow(bone: int, turn: Quaternion) -> void:
	var parent := _parent[bone]
	_at[bone] = _at[parent] + _turn[parent] * (_rest_at[bone] - _rest_at[parent])
	_turn[bone] = turn


## The frame of a limb's segment: y along it, z square to that on the side the
## joint points to
static func _segment(along: Vector3, joint_side: Vector3) -> Quaternion:
	var y := along.normalized()
	var z := joint_side - y * joint_side.dot(y)
	if z.length_squared() < 1e-8:
		z = Vector3.UP if absf(y.y) < 0.9 else Vector3.RIGHT
		z -= y * z.dot(y)
	z = z.normalized()
	return Basis(y.cross(z), y, z).get_rotation_quaternion()


## The side of the line from `root` to `tip` on which a limb's elbow or knee is:
## toward `toward`, square to the line. A limb's two segments are turned by this
## one: an upper arm that comes to point just along `toward` has no side of its own
## there, and would roll over as it passes.
static func _joint_side(root: Vector3, tip: Vector3, toward: Vector3) -> Vector3:
	var along := (tip - root).normalized()
	var side := toward - along * toward.dot(along)
	if side.length_squared() < 1e-6:
		side = Vector3.UP - along * along.y
	return side.normalized()


## Where the elbow or knee is, for a limb from `root` that ends at `tip`
static func _bend(root: Vector3, tip: Vector3, upper: float, lower: float, side: Vector3) -> Vector3:
	var line := tip - root
	var length := maxf(line.length(), 1e-4)
	var a := clampf((upper * upper + length * length - lower * lower) / (2.0 * upper * length), -1.0, 1.0)
	return root + line / length * (upper * a) + side * (upper * sqrt(1.0 - a * a))


## The end of a limb, no further away than it can reach nor closer than it folds
static func _within_reach(root: Vector3, tip: Vector3, upper: float, lower: float) -> Vector3:
	var line := tip - root
	var length := line.length()
	var longest := (upper + lower) * REACH
	var shortest := absf(upper - lower) + 0.12
	if length < 1e-4:
		return root + Vector3.DOWN * shortest
	return root + line / length * clampf(length, shortest, longest)


func _solve_leg(side: int, foot: ClimberPose.Foot) -> void:
	var thigh := _of(side, THIGH)
	var shin := _of(side, SHIN)
	var ankle_bone := _of(side, FOOT)
	var toes := _of(side, TOES)
	_at[thigh] = _at[HIPS] + _turn[HIPS] * (_rest_at[thigh] - _rest_at[HIPS])
	var ankle := _within_reach(_at[thigh], foot.at + foot.turn * Vector3(0.0, ANKLE, 0.0), _upper_leg, _lower_leg)
	var toward := foot.knee
	if toward == Vector3.ZERO:
		# Over the toes, and never out behind them when the foot points down
		toward = foot.turn * Vector3(0.10 * ClimberPose.SIDE[side], 0.35, -1.0) + _turn[HIPS] * Vector3(0.0, 0.0, -0.8)
	toward = _joint_side(_at[thigh], ankle, toward)
	var knee := _bend(_at[thigh], ankle, _upper_leg, _lower_leg, toward)
	_turn[thigh] = _segment(knee - _at[thigh], toward) * _thigh_rest[side].inverse()
	_at[shin] = knee
	_turn[shin] = _segment(ankle - knee, toward) * _shin_rest[side].inverse()
	_at[ankle_bone] = ankle
	_turn[ankle_bone] = foot.turn
	_at[toes] = ankle + foot.turn * (_rest_at[toes] - _rest_at[ankle_bone])
	_turn[toes] = foot.turn * Quaternion(Vector3.RIGHT, foot.toes)


func _solve_arm(side: int, hand: ClimberPose.Hand, shrug: float) -> void:
	var s := ClimberPose.SIDE[side]
	var collar := _of(side, COLLAR)
	var arm := _of(side, ARM)
	var forearm := _of(side, FOREARM)
	var wrist_bone := _of(side, HAND)
	var chest_turn := _turn[UPPER_CHEST]

	# What the chest carries along, and what stays where it is
	var fist_at := with_chest(hand.at).lerp(hand.at, hand.fixed)
	var hand_turn := (chest_turn * hand.turn).slerp(hand.turn, hand.fixed)
	var elbow_side := hand.elbow
	if elbow_side == Vector3.ZERO:
		elbow_side = chest_turn * Vector3(0.45 * s, -0.75, 0.55)
	else:
		elbow_side = (chest_turn * elbow_side).lerp(elbow_side, hand.fixed)
	var wrist := fist_at - hand_turn * Vector3(-s * FIST.x, -FIST.y, 0.0)

	# The collarbone gives: up with a raised hand, forward with a far one
	_follow(collar, chest_turn)
	var rest_shoulder := _at[collar] + chest_turn * (_rest_at[arm] - _rest_at[collar])
	var to_hand := chest_turn.inverse() * (wrist - rest_shoulder)
	var far := clampf(to_hand.length() / (_upper_arm + _lower_arm), 0.0, 1.0)
	var lift := clampf(to_hand.y / 0.5 + 0.35, 0.0, 1.0) * 0.42 * far + shrug * 0.30
	var forward := clampf(-to_hand.z / 0.5, -0.4, 1.0) * 0.28 * far
	_turn[collar] = chest_turn * Quaternion.from_euler(Vector3(0.0, forward * s, lift * s))
	_at[arm] = _at[collar] + _turn[collar] * (_rest_at[arm] - _rest_at[collar])

	wrist = _within_reach(_at[arm], wrist, _upper_arm, _lower_arm)
	elbow_side = _joint_side(_at[arm], wrist, elbow_side)
	var elbow := _bend(_at[arm], wrist, _upper_arm, _lower_arm, elbow_side)
	_turn[arm] = _segment(elbow - _at[arm], elbow_side) * _arm_rest[side].inverse()
	_at[forearm] = elbow
	var forearm_turn := _segment(wrist - elbow, elbow_side) * _forearm_rest[side].inverse()
	_at[wrist_bone] = wrist
	_turn[wrist_bone] = hand_turn * _hang_from_rest[side]

	# Half of the hand's twist is in the forearm. Right round there are two ways to
	# it, so toward there it stays out of it
	var along := (wrist - elbow).normalized()
	var between := _turn[wrist_bone] * forearm_turn.inverse()
	var twist := wrapf(2.0 * atan2(Vector3(between.x, between.y, between.z).dot(along), between.w), -PI, PI)
	_turn[forearm] = Quaternion(along, twist * 0.5 * (1.0 - smoothstep(2.4, PI, absf(twist)))) * forearm_turn

	# Fingers close toward the palm, about the thumb's direction
	var fingers := _of(side, FINGERS)
	var finger_tips := _of(side, FINGER_TIPS)
	var thumb := _of(side, THUMB)
	var close := hand_turn * Quaternion(Vector3.BACK, -s * hand.curl * 1.45) * _hang_from_rest[side]
	_follow(fingers, close)
	close = hand_turn * Quaternion(Vector3.BACK, -s * hand.curl * 2.95) * _hang_from_rest[side]
	_follow(finger_tips, close)
	close = hand_turn * Quaternion(Vector3.UP, s * hand.curl * 0.9) * Quaternion(Vector3.BACK, -s * hand.curl * 0.5)
	_follow(thumb, close * _hang_from_rest[side])


func _write() -> void:
	skeleton.set_bone_pose_position(_bone[HIPS], _at[HIPS])
	for i in _bone.size():
		var parent := _parent[i]
		var pose := _turn[i] * _rest_turn[i]
		if parent >= 0:
			pose = _rest_turn_inverse[parent] * _turn[parent].inverse() * pose
		skeleton.set_bone_pose_rotation(_bone[i], pose.normalized())
