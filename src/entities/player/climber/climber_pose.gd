class_name ClimberPose
extends RefCounted
## One moment of the climber's body: where the hips, hands and feet are and how
## the back and head are turned. Activities (ClimberGait and the rest) write one
## every frame, poses are blended with each other, and ClimberRig bends the
## skeleton until it looks like that.
##
## Everything is in the model's own space: metres from the point between the
## soles, y up, the climber facing -z with their right hand at +x. Turns are
## about those same axes, and a positive turn about x tips the top back (or
## swings a hanging arm or leg forward), about y turns to the left, about z tips
## the top to the left.


# =============================================================================
# PARTS OF A POSE
# =============================================================================

## A foot. `at` is the point of the sole under the ankle.
class Foot:
	extends RefCounted
	var at := Vector3.ZERO
	## Unturned, the sole is level and the toes point to -z
	var turn := Quaternion.IDENTITY
	## Which way the knee points. Zero: over the toes.
	var knee := Vector3.ZERO
	## Bend of the toes in radians, up is positive (a heel leaving the ground)
	var toes := 0.0
	## With skis on: how the ski lies under the sole, when not straight under it
	var ski := Transform3D.IDENTITY
	## Where this foot's crampon is, when not where the footwear says
	var crampon := Crampon.AS_WORN


## A hand. `at` is the middle of the closed fist: where a shaft it holds passes.
class Hand:
	extends RefCounted
	var at := Vector3.ZERO
	## Unturned, the hand hangs: fingers down, palm to the thigh, thumb forward.
	## A shaft held in it lies along z, so it points forward and back.
	var turn := Quaternion.IDENTITY
	## Which way the elbow points. Zero: down, back and a little out.
	var elbow := Vector3.ZERO
	## 0 a flat hand, 1 a fist
	var curl := 0.35
	## 0: `at`, `turn` and `elbow` are carried along by the chest (given as if it
	## were upright in its place at rest). 1: they stay where they are in the
	## model's space, whatever the chest does (an axe in the snow, a rope).
	var fixed := 0.0
	## What is in the hand: a prop of ClimberModel, or nothing
	var holds: StringName = &""
	## How it lies in the fist (the ClimberProps constants)
	var held_as := Transform3D.IDENTITY


## While crampons are put on or taken off, one boot after the other: on the boot,
## off it and not on the pack either, or on the pack with the other one
enum Crampon { AS_WORN, ON, OUT, STOWED }

const LEFT := 0
const RIGHT := 1

## Which side of the model a hand or foot is on: x is multiplied by this
const SIDE: Array[float] = [-1.0, 1.0]


# =============================================================================
# THE POSE
# =============================================================================

## The whole figure, turned and moved as one after everything else (tumbling)
var figure := Transform3D.IDENTITY

## Middle of the hips
var hips_at := Vector3(0.0, 0.95, 0.0)
var hips := Quaternion.IDENTITY

## Turns on top of what is below them: the lower back, the ribs, the neck, the
## head. `spine` is spread over two joints.
var spine := Quaternion.IDENTITY
var chest := Quaternion.IDENTITY
var neck := Quaternion.IDENTITY
var head := Quaternion.IDENTITY

## The pack, as it lags behind the back
var pack := Quaternion.IDENTITY

var feet: Array[Foot] = [Foot.new(), Foot.new()]
var hands: Array[Hand] = [Hand.new(), Hand.new()]

## Raised shoulders: 0 relaxed, 1 up to the ears
var shrug := 0.0


func _init() -> void:
	stand()


## Upright with the arms hanging: what every activity starts from
func stand() -> void:
	figure = Transform3D.IDENTITY
	hips_at = Vector3(0.0, 0.94, 0.0)
	hips = Quaternion.IDENTITY
	spine = Quaternion.IDENTITY
	chest = Quaternion.IDENTITY
	neck = Quaternion.IDENTITY
	head = Quaternion.IDENTITY
	pack = Quaternion.IDENTITY
	shrug = 0.0
	for side in 2:
		var foot := feet[side]
		foot.at = Vector3(0.115 * SIDE[side], 0.0, 0.0)
		foot.turn = Quaternion(Vector3.UP, -0.12 * SIDE[side])
		foot.knee = Vector3.ZERO
		foot.toes = 0.0
		foot.ski = Transform3D.IDENTITY
		foot.crampon = Crampon.AS_WORN
		hang_arm(side)


func copy_from(other: ClimberPose) -> void:
	blend(other, other, 0.0)


## Becomes `from` at 0, `to` at 1, and something between them in between
func blend(from: ClimberPose, to: ClimberPose, amount: float) -> void:
	figure = from.figure if amount <= 0.0 else from.figure.interpolate_with(to.figure, amount)
	hips_at = from.hips_at.lerp(to.hips_at, amount)
	hips = from.hips.slerp(to.hips, amount)
	spine = from.spine.slerp(to.spine, amount)
	chest = from.chest.slerp(to.chest, amount)
	neck = from.neck.slerp(to.neck, amount)
	head = from.head.slerp(to.head, amount)
	pack = from.pack.slerp(to.pack, amount)
	shrug = lerpf(from.shrug, to.shrug, amount)
	for side in 2:
		var foot := feet[side]
		var foot_a := from.feet[side]
		var foot_b := to.feet[side]
		foot.at = foot_a.at.lerp(foot_b.at, amount)
		foot.turn = foot_a.turn.slerp(foot_b.turn, amount)
		if foot_a.knee == Vector3.ZERO and foot_b.knee == Vector3.ZERO:
			foot.knee = Vector3.ZERO
		else:
			foot.knee = from._knee_way(side).lerp(to._knee_way(side), amount)
		foot.toes = lerpf(foot_a.toes, foot_b.toes, amount)
		foot.ski = foot_a.ski if foot_a.ski == foot_b.ski else foot_a.ski.interpolate_with(foot_b.ski, amount)
		foot.crampon = foot_b.crampon if amount >= 0.5 else foot_a.crampon
		blend_hand(side, from.hands[side], to.hands[side], amount)


## Which way a knee points, said or over the toes as ClimberRig has it
func _knee_way(side: int) -> Vector3:
	var foot := feet[side]
	if foot.knee != Vector3.ZERO:
		return foot.knee.normalized()
	return (foot.turn * Vector3(0.10 * SIDE[side], 0.35, -1.0) + hips * Vector3(0.0, 0.0, -0.8)).normalized()


func blend_hand(side: int, from: Hand, to: Hand, amount: float) -> void:
	var hand := hands[side]
	hand.at = from.at.lerp(to.at, amount)
	hand.turn = from.turn.slerp(to.turn, amount)
	hand.elbow = from.elbow.lerp(to.elbow, amount)
	hand.curl = lerpf(from.curl, to.curl, amount)
	hand.fixed = lerpf(from.fixed, to.fixed, amount)
	var late := amount >= 0.5
	hand.holds = to.holds if late else from.holds
	if from.holds == to.holds and from.holds != &"" and amount > 0.0:
		hand.held_as = from.held_as.interpolate_with(to.held_as, amount)
	else:
		hand.held_as = to.held_as if late else from.held_as


# =============================================================================
# HELPERS FOR WRITING POSES
# =============================================================================

## An arm by its angles instead of the hand's place (radians): how far the upper
## arm swings forward and out to the side, the bend of the elbow, and how far
## the palm turns to face back. It moves with the chest.
func hang_arm(side: int, forward := 0.04, out := 0.10, elbow := 0.28, palm_back := 0.25) -> void:
	var s := SIDE[side]
	var upper := Quaternion(Vector3.BACK, s * out) * Quaternion(Vector3.RIGHT, forward)
	var lower := upper * Quaternion(Vector3.RIGHT, elbow)
	var hand := hands[side]
	hand.turn = lower * Quaternion(Vector3.UP, s * palm_back)
	var shoulder := Vector3(s * ClimberRig.SHOULDER.x, ClimberRig.SHOULDER.y, ClimberRig.SHOULDER.z)
	hand.at = shoulder + upper * Vector3(0.0, -ClimberRig.UPPER_ARM, 0.0) \
			+ lower * Vector3(0.0, -ClimberRig.LOWER_ARM, 0.0) \
			+ hand.turn * Vector3(-s * ClimberRig.FIST.x, -ClimberRig.FIST.y, 0.0)
	hand.elbow = upper * Vector3(0.0, 0.0, 1.0)
	hand.fixed = 0.0
	hand.curl = 0.35
	hand.holds = &""


## Put a prop into a hand
func hold(side: int, prop: StringName, held_as: Transform3D) -> void:
	hands[side].holds = prop
	hands[side].held_as = held_as
	hands[side].curl = 1.0


## Whether this is in either hand
func holds(prop: StringName) -> bool:
	return hands[LEFT].holds == prop or hands[RIGHT].holds == prop


## Put a hand somewhere in the model's space and leave it there while the body
## moves: `shaft` is the direction in which the thumb's side of the fist points
## along what it holds, `fingers` roughly where the knuckles point.
func grip(side: int, at: Vector3, shaft: Vector3, fingers: Vector3, curl := 1.0) -> void:
	var hand := hands[side]
	hand.at = at
	hand.turn = hand_turn(side, shaft, fingers)
	hand.fixed = 1.0
	hand.curl = curl
	hand.elbow = Vector3.ZERO


## The turn of a hand whose thumb side points along `thumb` and whose fingers
## point along `fingers` (made square to it)
static func hand_turn(_side: int, thumb: Vector3, fingers: Vector3) -> Quaternion:
	var z := -thumb.normalized()
	var y := -(fingers - z * fingers.dot(z))
	if y.length_squared() < 1e-6:
		y = Vector3.UP if absf(z.y) < 0.9 else Vector3.BACK
		y -= z * y.dot(z)
	y = y.normalized()
	return Basis(y.cross(z), y, z).get_rotation_quaternion()


## A turn by angles in radians: lean back (x), to the left (y), tip left (z)
static func turned(lean_back: float, left := 0.0, tip_left := 0.0) -> Quaternion:
	return Quaternion.from_euler(Vector3(lean_back, left, tip_left))
