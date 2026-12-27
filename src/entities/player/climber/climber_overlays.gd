class_name ClimberOverlays
extends ClimberActivity
## What lies over whatever the climber is doing: breath, cold, tiredness, a hurt
## leg, a foot that slips, the weight of the pack, a map in the hands, a probe
## pushed into the snow.
##
## Called every frame after the activity has written its pose. A hand that has
## hold of something (`fixed`) is left alone by all but the map and the probe,
## so that an axe in the ice stays there however hard its owner shivers.


# =============================================================================
# MEASURES (seconds, metres, radians)
# =============================================================================

## Getting the map out and open, and away again
const MAP_OUT := 1.5
const MAP_AWAY := 1.0
## Its near edge before the chest (for the climber upright), and how it is tilted
const MAP_AT := Vector3(0.0, 1.17, -0.26)
const MAP_TILT := 0.62
const MAP_HALF_WIDTH := 0.30

## A probing lasts CrevasseSystem.PROBE_TIME (1.2 s): seconds for each stab, with
## the probe (three of them) and bent down with the axe (two)
const STAB_WITH_PROBE := 0.36
const STAB_WITH_AXE := 0.52
const STAB_DEPTH := 0.34
## Between the hands on the probe
const HANDS_APART := 0.24
## From the tip of the probe to the middle of the prop
const PROBE_MIDDLE := 1.10

## Standing still for this long, a cold climber wraps their arms round themselves
const HUDDLES_AFTER := 3.0

## The pack swings this far at the most
const PACK_SWING := 0.06


## Something that hangs on something else and overshoots. Solved exactly, so that
## it is the same at any frame rate.
class Spring:
	extends RefCounted
	var at := Vector3.ZERO
	var speed := Vector3.ZERO

	## `quick`: swings per second, `damping`: below 1 it overshoots
	func follow(target: Vector3, delta: float, quick: float, damping: float) -> void:
		var pull := TAU * quick
		var turns := pull * sqrt(1.0 - damping * damping)
		var fades := exp(-damping * pull * delta)
		var off := at - target
		var side := (speed + off * damping * pull) / turns
		var c := cos(turns * delta)
		var s := sin(turns * delta)
		at = target + (off * c + side * s) * fades
		speed = ((side * turns - off * damping * pull) * c - (off * turns + side * damping * pull) * s) * fades

	func rest_at(place: Vector3) -> void:
		at = place
		speed = Vector3.ZERO


# =============================================================================
# STATE
# =============================================================================

var _breath := 0.0
var _still := 0.0
var _huddle := 0.0
var _hurt_loaded := 0.0
var _jerk := Spring.new()
var _slips_with := ClimberPose.RIGHT
var _slipping := false

## The pack: the height of the hips, which it follows late, and its swing
var _bounce := Spring.new()
var _swing := Spring.new()

## 0 the map is in its pocket, 1 open in the hands
var _map := 0.0

## How far the probe is in the hands (0-1), seconds of this probing, the stab
## it is at and where that goes in (world)
var _probe := 0.0
var _probe_time := 0.0
var _stab := -1
var _stab_at := Vector3.ZERO


# =============================================================================
# EVERY FRAME
# =============================================================================

func lay_over(sense: ClimberSense, out: ClimberPose) -> void:
	_keep_time(sense)
	_breathe(sense, out)
	if sense.activity == ClimberSense.Activity.ON_FOOT:
		_limp(sense, out)
	_slip(sense, out)
	_shiver(sense, out)
	if _huddle > 0.0:
		_hug(sense, out)
	if _probe > 0.0:
		_push_probe(sense, out)
	if _map > 0.0:
		_read_map(sense, out)
	_swing_pack(sense, out)


## What is going on, and since when
func _keep_time(sense: ClimberSense) -> void:
	var on_foot := sense.activity == ClimberSense.Activity.ON_FOOT
	var wants_map := sense.is_set(ClimberSense.MAP) and sense.carries(GameEnums.GearType.TOPO_MAP) \
			and (on_foot or sense.activity == ClimberSense.Activity.REST)
	var probes := sense.is_set(ClimberSense.PROBING) and on_foot
	if sense.jumped:
		_map = 1.0 if wants_map else 0.0
		_probe = 1.0 if probes else 0.0
		_probe_time = 0.0
		_stab = -1
		_still = 0.0
		_huddle = 0.0
		_jerk.rest_at(Vector3.ZERO)
		return
	_map = move_toward(_map, 1.0 if wants_map else 0.0, sense.delta / (MAP_OUT if wants_map else MAP_AWAY))
	if probes and _probe <= 0.0:
		_probe_time = 0.0
		_stab = -1
	_probe_time += sense.delta
	_probe = move_toward(_probe, 1.0 if probes else 0.0, sense.delta / (0.28 if probes else 0.40))
	var idle := on_foot and sense.speed < 0.10 and not wants_map and not probes and _map <= 0.0
	_still = _still + sense.delta if idle else 0.0
	var cold := idle and _still > HUDDLES_AFTER and sense.shiver > 0.35
	_huddle = move_toward(_huddle, 1.0 if cold else 0.0, sense.delta / (1.1 if cold else 0.30))


## Whether the activity breathes by itself, deeper than this would
static func _breathes_itself(activity: ClimberSense.Activity) -> bool:
	return activity in [ClimberSense.Activity.REST, ClimberSense.Activity.GEAR, ClimberSense.Activity.DIG_PIT,
			ClimberSense.Activity.LIE, ClimberSense.Activity.BURIED]


## Whether the body is thrown about, and its head with it
static func _is_thrown(activity: ClimberSense.Activity) -> bool:
	return activity in [ClimberSense.Activity.TUMBLE, ClimberSense.Activity.FALL, ClimberSense.Activity.CARRIED,
			ClimberSense.Activity.BURIED, ClimberSense.Activity.LIE, ClimberSense.Activity.CRASHED]


# =============================================================================
# BREATH AND TIREDNESS
# =============================================================================

func _breathe(sense: ClimberSense, out: ClimberPose) -> void:
	if _breathes_itself(sense.activity):
		return
	var tired := sense.fatigue
	_breath = fposmod(_breath + sense.delta * lerpf(1.7, 4.6, tired), TAU)
	var air := (sin(_breath) + 0.25 * sin(2.0 * _breath + 0.6)) * lerpf(0.005, 0.034, tired)
	out.spine = out.spine * ClimberPose.turned(0.5 * air)
	out.chest = out.chest * ClimberPose.turned(air)
	out.neck = out.neck * ClimberPose.turned(-0.9 * air)
	out.shrug += maxf(5.0 * air, 0.0) + 0.05 * tired
	if _is_thrown(sense.activity):
		return
	# The head hangs, and is pulled up again now and then
	var hangs := tired * tired * (0.85 + 0.35 * wander(sense.clock * 0.7, 6.0))
	out.spine = out.spine * ClimberPose.turned(-0.10 * hangs)
	out.neck = out.neck * ClimberPose.turned(-0.20 * hangs)
	out.head = out.head * ClimberPose.turned(-0.10 * hangs)


# =============================================================================
# A HURT LEG
# =============================================================================

## Onto the hurt leg as if onto something hot: the hip gives, the trunk goes over
## it to spare it, and it is over quickly. Standing, the weight is on the other.
func _limp(sense: ClimberSense, out: ClimberPose) -> void:
	var bad := absf(sense.limp)
	if bad < 0.03:
		_hurt_loaded = 0.0
		return
	var hurt := ClimberPose.RIGHT if sense.limp > 0.0 else ClimberPose.LEFT
	var s := ClimberPose.SIDE[hurt]
	var good := out.feet[1 - hurt]
	var walking := ramp(0.10, 0.35, sense.speed)
	# With the good foot in the air there is only the hurt one
	var loaded := ramp(0.008, 0.045, good.at.y - sense.ground_at(good.at)) * walking
	_hurt_loaded = loaded if sense.jumped else lerpf(_hurt_loaded, loaded, 1.0 - exp(-sense.delta * 13.0))
	var over := bad * _hurt_loaded
	var spares := bad * (1.0 - walking)
	out.hips_at.y -= 0.050 * over + 0.012 * spares
	out.hips_at.x += s * (0.030 * over - 0.045 * spares)
	out.hips = out.hips * ClimberPose.turned(-0.05 * over, 0.0, s * (0.07 * over + 0.06 * spares))
	out.spine = out.spine * ClimberPose.turned(-0.10 * over - 0.04 * bad, -0.05 * s * over, -s * (0.20 * over + 0.03 * spares))
	out.neck = out.neck * ClimberPose.turned(0.05 * over, 0.0, 0.08 * s * over)
	out.shrug += 0.25 * over
	out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out))
	var holds_it := ramp(0.45, 0.70, bad) * (1.0 - _map) * (1.0 - _probe)
	if holds_it > 0.0:
		out.spine = out.spine * ClimberPose.turned(-0.14 * holds_it, 0.0, -0.05 * s * holds_it)
		_take_off_chest(out, hurt)
		ClimberStopped.hand_on_thigh(out, hurt, holds_it, 0.52)


# =============================================================================
# A SLIP
# =============================================================================

## A foot goes: the hips drop, the trunk is thrown the other way, the arms fly
## out, and it all swings back a little too far
func _slip(sense: ClimberSense, out: ClimberPose) -> void:
	_jerk.follow(Vector3(sense.slip, 0.0, 0.0), sense.delta, 2.6, 0.45)
	var jerk := clampf(_jerk.at.x, -0.25, 1.0)
	if absf(jerk) < 0.004:
		_slipping = false
		return
	var climbing := sense.activity == ClimberSense.Activity.CLIMB
	if not climbing and sense.activity != ClimberSense.Activity.ON_FOOT:
		return
	if not _slipping:
		_slipping = true
		_slips_with = ClimberPose.LEFT if out.feet[0].at.z < out.feet[1].at.z else ClimberPose.RIGHT
	if climbing:
		out.hips_at.y -= 0.06 * jerk
		out.spine = out.spine * ClimberPose.turned(0.10 * jerk)
		out.head = out.head * ClimberPose.turned(-0.12 * jerk)
		return
	# Down the slope goes the foot; on the flat it goes ahead
	var steep := ramp(0.08, 0.20, sense.slope)
	var way := Vector3.FORWARD.lerp(sense.downhill, steep)
	var back := -way.z
	var foot := out.feet[_slips_with]
	if jerk > 0.0:
		foot.at += way * (0.15 * jerk)
		foot.at.y += sense.ground_at(foot.at) - sense.ground_at(foot.at - way * (0.15 * jerk))
	out.hips_at += Vector3(0.0, -0.13 * maxf(jerk, 0.0), 0.0) - way * (0.05 * jerk)
	out.hips = out.hips * ClimberPose.turned(0.12 * back * jerk, 0.0, 0.10 * way.x * jerk)
	out.spine = out.spine * ClimberPose.turned(0.34 * back * jerk, 0.0, 0.14 * way.x * jerk)
	out.neck = out.neck * ClimberPose.turned(-0.32 * back * jerk)
	out.shrug += 0.5 * maxf(jerk, 0.0)
	out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out))
	if jerk <= 0.0:
		return
	for side in 2:
		if out.hands[side].fixed > 0.5:
			continue
		var s := ClimberPose.SIDE[side]
		var hand := out.hands[side]
		# The arm over the foot that goes is flung up, the other reaches down for
		# the snow
		var flung := side == _slips_with
		var up := Quaternion(Vector3.BACK, s * (1.25 if flung else 0.75)) * Quaternion(Vector3.RIGHT, 0.75 if flung else 0.15)
		var high := Vector3(0.50 * s, 1.47, -0.30) if flung else Vector3(0.58 * s, 1.06, -0.04)
		var share := minf(jerk * (1.1 if flung else 0.9), 0.9)
		hand.at = hand.at.lerp(high, share)
		hand.turn = hand.turn.slerp(up, share)


# =============================================================================
# COLD
# =============================================================================

## Small, fast and never even: it comes in bouts. Shoulders up, elbows in.
func _shiver(sense: ClimberSense, out: ClimberPose) -> void:
	var cold := sense.shiver
	if cold < 0.02:
		return
	var bout := cold * clampf(0.60 + 0.55 * wander(sense.clock * 1.4, 5.0), 0.1, 1.0)
	var t := sense.clock
	var shakes := Vector3(sin(t * 58.0) + 0.6 * sin(t * 83.0 + 1.0), sin(t * 67.0 + 2.0) + 0.5 * sin(t * 49.0),
			sin(t * 62.0 + 4.0) + 0.5 * sin(t * 91.0 + 3.0)) * (0.62 * bout)
	out.chest = out.chest * ClimberPose.turned(0.012 * shakes.x, 0.010 * shakes.y, 0.008 * shakes.z)
	out.head = out.head * ClimberPose.turned(0.012 * shakes.z, 0.014 * shakes.x, 0.008 * shakes.y)
	out.shrug += 0.50 * cold + 0.05 * shakes.y
	if _is_thrown(sense.activity):
		return
	out.spine = out.spine * ClimberPose.turned(-0.07 * cold)
	out.neck = out.neck * ClimberPose.turned(-0.06 * cold)
	for side in 2:
		var hand := out.hands[side]
		if hand.fixed > 0.5:
			continue
		var s := ClimberPose.SIDE[side]
		hand.at += Vector3(-0.045 * s * cold, 0.05 * cold, -0.03 * cold) + shakes * 0.005
		hand.curl = maxf(hand.curl, 0.75 * cold)


## Standing about in the cold: arms crossed with the hands under them, and now and
## then rubbing the upper arms
func _hug(sense: ClimberSense, out: ClimberPose) -> void:
	var share := ramp(0.0, 1.0, _huddle)
	var rubs := ClimberStopped.spell(fposmod(_still, 11.0), 6.5, 10.5, 0.6)
	var stroke := sin(sense.clock * 9.5) * rubs
	out.spine = out.spine * ClimberPose.turned(-0.10 * share, 0.05 * stroke)
	out.neck = out.neck * ClimberPose.turned(-0.10 * share)
	out.shrug += 0.15 * share
	# Shifting from foot to foot
	out.hips_at.x += 0.018 * sin(sense.clock * 2.1) * share
	var chest := ClimberStopped.chest_of(out)
	var turned := chest.basis.get_rotation_quaternion()
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var outer := 1.0 if side == ClimberPose.LEFT else 0.0
		var tucked := Vector3(-0.095 * s, 1.250 - 0.070 * outer, -0.225 - 0.045 * outer)
		var on_arm := Vector3(-0.165 * s, 1.250 + 0.050 * stroke * s, -0.225 - 0.050 * outer)
		var hand := out.hands[side]
		var axe_before := hand.held_as
		_take_off_chest(out, side)
		ClimberStopped.bring(hand, share, chest * tucked.lerp(on_arm, rubs),
				turned * ClimberPose.hand_turn(side, Vector3(0.0, 1.0, -0.1), Vector3(-s, 0.1, 0.45)),
				chest.basis * Vector3(0.80 * s, -0.55, -1.25), lerpf(0.75, 0.40, rubs))
		if hand.holds == &"axe":
			# Clamped under the arm, the shaft down across the front
			var shaft := Vector3(0.42, 1.0, 0.10).normalized()
			var across := Basis(shaft.cross(Vector3.BACK).normalized(), shaft, shaft.cross(Vector3.BACK).normalized().cross(shaft))
			var clamped := Transform3D(chest.basis * across, chest * Vector3(-0.075, 1.21, -0.315))
			ClimberStopped.set_down(out, side, &"axe", clamped)
			hand.held_as = axe_before.interpolate_with(hand.held_as, share)


# =============================================================================
# THE MAP
# =============================================================================

## Out of the pocket on the right thigh, open it with both hands, read; and back
func _read_map(sense: ClimberSense, out: ClimberPose) -> void:
	var to_pocket := ramp(0.0, 0.30, _map)
	var brings_up := ramp(0.34, 0.70, _map)
	var opens := ramp(0.68, 1.0, _map)
	# Whoever hangs over their knees straightens up for it
	if sense.activity == ClimberSense.Activity.REST:
		out.hips = out.hips.slerp(Quaternion.IDENTITY, 0.8 * brings_up)
		out.spine = out.spine.slerp(Quaternion.IDENTITY, 0.8 * brings_up)
		out.chest = out.chest.slerp(Quaternion.IDENTITY, 0.8 * brings_up)
		var over_feet := (out.feet[0].at + out.feet[1].at) * 0.5 + Vector3(0.0, ClimberStopped.STANDING - 0.01, 0.0)
		out.hips_at = out.hips_at.lerp(over_feet, 0.85 * brings_up)
		out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out))
	out.spine = out.spine * ClimberPose.turned(-0.05 * brings_up)
	# Head over it, and up to the mountain now and then to compare
	var at := fposmod(sense.clock, 8.5)
	var looks_up := ClimberStopped.spell(at, 5.4, 7.7, 0.45) * opens
	var chest := ClimberStopped.chest_of(out)
	var flutter := ClimberPose.turned(0.018 * sin(sense.clock * 5.3) + 0.012 * sin(sense.clock * 8.9), 0.0, 0.02 * wander(sense.clock * 1.8, 3.0))
	var sheet := chest * Transform3D(Basis(Quaternion(Vector3.RIGHT, MAP_TILT) * flutter), MAP_AT)
	var reading := sheet * Vector3(0.10 * wander(sense.clock * 0.8, 1.0), 0.0, -0.20)
	ClimberStopped.look_at(out, reading, brings_up * (1.0 - 0.9 * looks_up))
	if looks_up > 0.0:
		var left := 0.45 * wander(floorf(sense.clock / 8.5) * 2.7, 3.0)
		out.neck = out.neck.slerp(ClimberPose.turned(0.05, 0.4 * left), looks_up)
		out.head = out.head.slerp(ClimberPose.turned(0.04, 0.6 * left), looks_up)

	# A folded map is a third as wide and half as deep
	var folded := Vector3(lerpf(0.34, 1.0, opens), 1.0, lerpf(0.52, 1.0, opens))
	var keeps_axe := sense.activity == ClimberSense.Activity.REST and out.hands[ClimberPose.RIGHT].holds == &"axe"
	for side in 2:
		var s := ClimberPose.SIDE[side]
		var hand := out.hands[side]
		_take_off_chest(out, side)
		var stands := Transform3D(Basis(hand.turn), hand.at) * hand.held_as
		if side == ClimberPose.RIGHT:
			var thigh := ClimberStopped.hip_joint_of(out, side) + out.hips * Vector3(0.105, -0.20, -0.03)
			ClimberStopped.bring(hand, to_pocket, thigh, out.hips * ClimberPose.hand_turn(side, Vector3(-0.2, 0.0, -1.0), Vector3(-0.1, -1.0, -0.2)),
					chest.basis * Vector3(0.7, -0.1, 0.8), 0.6)
		var edge := sheet * Vector3((MAP_HALF_WIDTH * folded.x - 0.012) * s, -0.004, -0.16 * folded.z)
		var turn := sheet.basis.get_rotation_quaternion() * ClimberPose.hand_turn(side, Vector3(-0.35 * s, 0.25, -1.0), Vector3(-s, -0.12, -0.35))
		ClimberStopped.bring(hand, brings_up, edge, turn, chest.basis * Vector3(0.55 * s, -1.0, 0.15), 0.62)
		if side == ClimberPose.RIGHT and keeps_axe:
			ClimberStopped.set_down(out, side, &"axe", stands)
		elif to_pocket > 0.6:
			hand.holds = &""
	if to_pocket > 0.9:
		_hold_sheet(out, ClimberPose.LEFT if keeps_axe else ClimberPose.RIGHT, sheet, folded, brings_up)


## The sheet between the hands; on its way there, folded in the one that has it
func _hold_sheet(out: ClimberPose, side: int, sheet: Transform3D, folded: Vector3, brings_up: float) -> void:
	if side == ClimberPose.LEFT and brings_up < 0.4:
		return
	var hand := out.hands[side]
	var s := ClimberPose.SIDE[side]
	var fist := Transform3D(Basis(hand.turn), hand.at)
	var spread := sheet * Transform3D(Basis.from_scale(folded), Vector3.ZERO)
	# As it lies in the hand once it is up
	var edge := Vector3((MAP_HALF_WIDTH * folded.x - 0.012) * s, -0.004, -0.16 * folded.z)
	var turn := ClimberPose.hand_turn(side, Vector3(-0.35 * s, 0.25, -1.0), Vector3(-s, -0.12, -0.35))
	var lies := Transform3D(Basis(turn), edge).affine_inverse() * Transform3D(Basis.from_scale(folded), Vector3.ZERO)
	hand.holds = &"map"
	hand.held_as = lies if brings_up < 1.0 else fist.affine_inverse() * spread


# =============================================================================
# PROBING
# =============================================================================

## Two or three stabs into the snow ahead, each at its own spot: with the probe
## in both hands, or bent down with the axe
func _push_probe(sense: ClimberSense, out: ClimberPose) -> void:
	var long := sense.carries(GameEnums.GearType.SHOVEL_PROBE)
	if not long and not sense.has_axe:
		return
	var now := (_probe_time - 0.12) / (STAB_WITH_PROBE if long else STAB_WITH_AXE)
	var number := clampi(int(floorf(now)), 0, 2 if long else 1)
	if number != _stab:
		_stab = number
		var ahead := (0.88 if long else 0.66) + 0.10 * float(number % 2) + 0.25 * maxf(-sense.local_velocity.z, 0.0)
		var spot := Vector3((float(number) - 1.0) * -0.17, 0.0, -ahead)
		spot.y = sense.ground_at(spot)
		_stab_at = sense.to_world(spot)
	var t := clampf(now - float(number), 0.0, 1.0)
	# Quick down, feel, slower up
	var deep := ramp(0.10, 0.42, t) * (1.0 - ramp(0.60, 1.0, t))
	var into := sense.to_model(_stab_at)
	var share := ramp(0.0, 1.0, _probe)

	var hips := out.hips
	var spine := out.spine
	var chest := out.chest
	out.hips_at.y -= share * (0.05 + 0.05 * deep if long else 0.21 + 0.04 * deep)
	out.hips_at.z += share * (0.03 if long else 0.12)
	var reach := 0.0
	var top := Vector3(0.10, into.y * 0.4 + 1.27, -0.40) if long else Vector3.ZERO
	var up := into.direction_to(top) if long else Vector3(0.12, 1.0, 0.30).normalized()
	if long:
		reach = into.distance_to(top) - 0.05
	else:
		reach = model.axe_length
		top = into + up * (reach + 0.05)
	top -= up * STAB_DEPTH * (1.0 if long else 0.75) * deep
	var least := 0.30 + 0.10 * deep
	if long:
		# Far enough down for the lower hand to stay on the shaft
		ClimberStopped.bow_to(out, top - up * HANDS_APART, ClimberStopped.ARMS_REACH - 0.02, least, 0.0, 0.0, ClimberStopped.LEFT_SHOULDER)
	else:
		ClimberStopped.bow_to(out, top, 0.61, least, 0.0, 0.0, Vector3(0.12, 1.40, 0.0))
	out.hips = hips.slerp(out.hips, share)
	out.spine = spine.slerp(out.spine, share)
	out.chest = chest.slerp(out.chest, share)
	out.hips_at.y = minf(out.hips_at.y, model.rig.reachable_hips(out))
	ClimberStopped.look_at(out, into, share)

	for side in 2:
		_take_off_chest(out, side)
	var right := out.hands[ClimberPose.RIGHT]
	var left := out.hands[ClimberPose.LEFT]
	if long:
		for side in 2:
			var s := ClimberPose.SIDE[side]
			var lower := HANDS_APART if side == ClimberPose.LEFT else 0.0
			var turn := ClimberPose.hand_turn(side, up, Vector3(-0.8 * s, 0.0, -0.6))
			ClimberStopped.bring(out.hands[side], share, top - up * lower, turn, Vector3(0.9 * s, -0.5, 0.3), 1.0)
		if share > 0.5:
			left.holds = &""
			ClimberStopped.set_down(out, ClimberPose.RIGHT, &"probe", _along(up, top + up * (PROBE_MIDDLE - reach)))
	else:
		# One hand over the head of the axe, the other on top of it to push
		var place := _along(up, top)
		var on_top := ClimberPose.hand_turn(ClimberPose.LEFT, Vector3(0.8, 0.1, -0.5), Vector3(0.4, -0.5, -0.7))
		ClimberStopped.bring(right, share, top, place.basis.get_rotation_quaternion(), Vector3(0.8, 0.1, 0.5), 1.0)
		ClimberStopped.bring(left, share, top + up * 0.055, on_top, Vector3(-0.8, 0.1, 0.5), 0.7)
		out.hold(ClimberPose.RIGHT, &"axe", ClimberProps.AXE_BY_HEAD)


## Something with its shaft along `up`, its front ahead
static func _along(up: Vector3, at: Vector3) -> Transform3D:
	var right := up.cross(Vector3.BACK).normalized()
	return Transform3D(Basis(right, up, right.cross(up)), at)


# =============================================================================
# THE PACK
# =============================================================================

## Ten kilos on two straps: late into every turn and every bounce, and on a bit
## after it
func _swing_pack(sense: ClimberSense, out: ClimberPose) -> void:
	# Over the feet, not over the sea: on a long steady descent it hangs still
	var height := Vector3(0.0, out.hips_at.y, 0.0)
	if sense.jumped:
		_bounce.rest_at(height)
		_swing.rest_at(Vector3.ZERO)
	_bounce.follow(height, sense.delta, 2.6, 0.38)
	var pushed := Vector3(-0.006 * sense.push.z - 0.004 * sense.push.y, -0.030 * sense.turning, 0.006 * sense.push.x).limit_length(PACK_SWING)
	_swing.follow(pushed, sense.delta, 1.9, 0.35)
	var late := clampf(_bounce.at.y - height.y, -0.05, 0.05)
	var swing := (_swing.at + Vector3(1.3 * late, 0.0, 0.0)).limit_length(PACK_SWING)
	out.pack = out.pack * ClimberPose.turned(swing.x, swing.y, swing.z)


# =============================================================================
# HANDS
# =============================================================================

## A hand that the chest carries along, given where it is in the model's space
## instead: then it can go anywhere from there
static func _take_off_chest(out: ClimberPose, side: int) -> void:
	var hand := out.hands[side]
	if hand.fixed > 0.5:
		return
	var chest := ClimberStopped.chest_of(out)
	hand.at = chest * hand.at
	hand.turn = chest.basis.get_rotation_quaternion() * hand.turn
	var elbow := hand.elbow if hand.elbow != Vector3.ZERO else Vector3(0.45 * ClimberPose.SIDE[side], -0.75, 0.55)
	hand.elbow = chest.basis * elbow
	hand.fixed = 1.0
