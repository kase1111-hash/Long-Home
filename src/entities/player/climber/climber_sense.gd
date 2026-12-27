class_name ClimberSense
extends RefCounted
## What the climber is doing this moment, for the animation to show: read once a
## frame from the controller and from the systems that move the body, so that no
## pose has to know them.
##
## In a replay the climber is a puppet (ReplayStage): the systems sleep and hold
## whatever the run ended with. What the animation needs of them was recorded
## with every frame (`to_record()`), and is taken from there instead.
##
## Lengths are metres, angles radians. "Model space" is the climber's own: the
## player's origin and heading, y up, facing -z, right hand at +x.


# =============================================================================
# WHAT A CLIMBER CAN BE DOING
# =============================================================================

## Only ever add at the end: recordings hold these numbers
enum Activity {
	ON_FOOT,        ## Standing and walking, whatever the slope
	CLIMB,          ## On a face with hands and feet (downclimbing, up and across too)
	CREVASSE,       ## Up a crevasse's wall and over the lip; amount: how far, 0-1
	GLISSADE,       ## Sliding on purpose; amount: braking, 0-1
	TUMBLE,         ## Sliding out of control; amount: 1 rolling over and over, 0 on the back
	ROLL_OVER,      ## Turning onto the axe to stop; amount: how far round, 0-1
	ARREST,         ## The pick is in (or the boots, with no axe); amount: speed m/s
	FALL,           ## In the air; amount: seconds of it
	SKI,            ## On skis, standing still too
	BOARD,          ## On a snowboard, standing still too
	CRASHED,        ## Down on the spot after a crash on skis; amount: seconds left
	ANCHOR,         ## Building an anchor; amount: 0-1, divided by ANCHOR_MADE and
					## ANCHOR_TESTED. Taking it apart again: from -1 to 0
	RAPPEL,         ## On the rope; amount: speed down it, m/s (negative: up)
	PULL_ROPE,      ## Pulling the rope down after a rappel; amount: 0-1
	REST,           ## Stopped to check on themselves
	GEAR,           ## Bent over their boots: crampons, skis on or off; amount: 0-1
	DIG_PIT,        ## Digging a snow pit; amount: 0-1
	LIE,            ## Down and not getting up
	CARRIED,        ## In a moving avalanche; amount: metres under its surface
	BURIED,         ## Under the debris; amount: metres, sole to surface... see `burial`
}

## Things done on top of any of these
const MAP := 1
const PROBING := 2
const AIRBAG := 4
const AIR_POCKET := 8
const BODY_RAPPEL := 16
const TUCKED := 32
const BRAKING := 64
const JAMMED := 128
const TAKING_OFF := 256
const ONTO_SKIS := 512

## With both feet on the ground, or as good as
const ON_THE_GROUND := [Activity.ON_FOOT, Activity.REST, Activity.GEAR, Activity.DIG_PIT]

## ANCHOR's amount up to here: the anchor is set; and up to here: it is tested.
## After that the rope is threaded.
const ANCHOR_MADE := 0.55
const ANCHOR_TESTED := 0.68

## Metres a downclimber comes for half a round of `climb_phase` (the controller
## moves them in pulses: this is what is left of its 0.45)
const CLIMB_PULSE := 0.29

## A move further than this in one go (m, plus this much per second at a run)
## was not made by moving: the climber was put somewhere else
const JUMP := 1.2
const JUMP_SPEED := 70.0


# =============================================================================
# THIS FRAME
# =============================================================================

var player: PlayerController

## Seconds since the last frame (0 while a replay is paused)
var delta := 0.0
## Seconds of animation so far: for swaying, shivering, breathing
var clock := 0.0
## True while a replay moves the climber
var puppet := false

var activity: Activity = Activity.ON_FOOT
## What `amount` means depends on the activity (see there)
var amount := 0.0
## Seconds in this activity
var time := 0.0
## MAP | PROBING ...
var flags := 0

## Model space to world and back. This is where the climber is drawn: between two
## places physics had them in, mostly.
var place := Transform3D.IDENTITY
var place_inverse := Transform3D.IDENTITY

## How far the climber came this frame (world). Zero after a jump.
var moved := Vector3.ZERO
## True on the first frame, and when the climber was put somewhere else: forget
## where the feet were
var jumped := true
## Velocity as it was really moved, evened out over about a tenth of a second
var velocity := Vector3.ZERO
## The same in model space: -z ahead, +x to the right
var local_velocity := Vector3.ZERO
## Metres per second over the ground, and along it
var speed := 0.0
## Change of `velocity` in model space, m/s2, evened out
var push := Vector3.ZERO
## Radians per second, positive to the left
var turning := 0.0

## The slope the climber is on: its angle, its normal, and the level direction
## straight down it (zero on the flat). The last two in model space.
var slope := 0.0
var normal := Vector3.UP
var downhill := Vector3.ZERO
var surface: GameEnums.SurfaceType = GameEnums.SurfaceType.SNOW_FIRM
## Metres the origin (which is where the soles would be) is above the ground
var height := 0.0
## In a replay: the ground they stood on then is gone or buried by now (a snow
## bridge that broke later, an avalanche's debris)
var ground_changed := false

var footwear: GameEnums.Footwear = GameEnums.Footwear.BOOTS
## What is carried and not broken: one bit for every GameEnums.GearType, see
## carries(). `gear` is for the details (which rope, how heavy a jacket).
var carried := 0
var gear: GearState = null
## There is an axe, ready to be held
var has_axe := false

## How the climber is. All 0-1, evened out.
var fatigue := 0.0
var unsteady := 0.0
var shiver := 0.0
var numb_hands := 0.0
## A hurt left leg is negative, a hurt right one positive; how badly
var limp := 0.0

## Player's wishes: strafe and lean, + to the right; and - forward + back
var lean := 0.0
var steer := 0.0
var drive := 0.0

## A slip of the foot: 0-1, dying away
var slip := 0.0

## Where along the face the hands and feet are, for CLIMB: turns by PI for every
## placement of a hand or foot, stands still when the climber does
var climb_phase := 0.0

## In a replay: the recorded frame's own account (see to_record), and the gear
## the run set out with
var recorded := Vector3i.ZERO
var has_record := false
## and of how the climber was (condition_to_record; 0: it says nothing)
var recorded_condition := 0
var recorded_gear: GearState = null

var _velocity_before := Vector3.ZERO
var _yaw_before := 0.0
var _started := false
var _cell_normal := Vector3.UP


# =============================================================================
# READING IT
# =============================================================================

## Look at the world. `seconds` is the time to show passing (not necessarily the
## time that passed: replays run at other speeds, or stand still).
func update(seconds: float) -> void:
	delta = seconds
	clock += seconds
	puppet = player.process_mode == Node.PROCESS_MODE_DISABLED
	_read_motion()
	_read_ground()
	_read_condition()
	var was := activity
	if puppet:
		_read_record()
	else:
		_read_activity()
	_read_gear()
	time = 0.0 if activity != was else time + seconds
	slip = move_toward(slip, 0.0, seconds * 2.2)


## The next frame shows someone else's moment (a new run, a replay): nothing
## carries over from this one
func reset() -> void:
	_started = false
	jumped = true
	velocity = Vector3.ZERO
	push = Vector3.ZERO
	slip = 0.0
	time = 0.0
	activity = Activity.ON_FOOT


func is_set(flag: int) -> bool:
	return flags & flag != 0


func carries(type: GameEnums.GearType) -> bool:
	return carried & (1 << int(type)) != 0


func to_model(world: Vector3) -> Vector3:
	return place_inverse * world


func to_world(model: Vector3) -> Vector3:
	return place * model


## The ground under (or over) a place of the model's space, as a height in it
func ground_at(model: Vector3) -> float:
	var world := place * model
	var terrain := player.terrain_service
	if not ground_changed and is_instance_valid(terrain) and terrain.has_terrain_at(world):
		return terrain.get_height_at(world) - place.origin.y
	# No such ground here (any more; or a test, a picture): the slope as last seen
	return -height - (normal.x * model.x + normal.z * model.z) / maxf(normal.y, 0.1)


## The ground's normal there, in the model's space
func normal_at(model: Vector3) -> Vector3:
	const STEP := 0.12
	var dx := ground_at(model + Vector3(STEP, 0.0, 0.0)) - ground_at(model - Vector3(STEP, 0.0, 0.0))
	var dz := ground_at(model + Vector3(0.0, 0.0, STEP)) - ground_at(model - Vector3(0.0, 0.0, STEP))
	return Vector3(-dx, 2.0 * STEP, -dz).normalized()


func _read_motion() -> void:
	var transform := player.global_transform if puppet else player.get_drawn_transform()
	var yaw := transform.basis.get_euler().y
	var came := transform.origin - place.origin
	jumped = not _started or came.length() > JUMP + JUMP_SPEED * delta
	place = transform
	place_inverse = transform.affine_inverse()
	if jumped:
		_started = true
		moved = Vector3.ZERO
		velocity = _moving_at().limit_length(6.0)
		_velocity_before = velocity
		_yaw_before = yaw
		turning = 0.0
		push = Vector3.ZERO
	elif delta > 0.0:
		moved = came
		velocity = velocity.lerp(_moving_at(), 1.0 - exp(-delta * 14.0))
		turning = lerpf(turning, wrapf(yaw - _yaw_before, -PI, PI) / delta, 1.0 - exp(-delta * 10.0))
		var change := place_inverse.basis * (velocity - _velocity_before) / delta
		push = push.lerp(change.limit_length(30.0), 1.0 - exp(-delta * 8.0))
		_velocity_before = velocity
		_yaw_before = yaw
	else:
		moved = Vector3.ZERO
	local_velocity = place_inverse.basis * velocity
	speed = velocity.length()


## The controller's own account of how it moved: the place itself changes only
## with the physics ticks, of which there can be none or several in a frame
func _moving_at() -> Vector3:
	var now := player.smooth_velocity
	if not now.is_finite():
		return Vector3.ZERO
	# Being put somewhere (onto a rope, over a lip) looks like a burst of speed
	match activity:
		Activity.ON_FOOT, Activity.CLIMB, Activity.CREVASSE, Activity.ANCHOR, Activity.RAPPEL, \
		Activity.PULL_ROPE, Activity.REST, Activity.GEAR, Activity.DIG_PIT:
			return now.limit_length(6.0)
	return now


func _read_ground() -> void:
	var terrain := player.terrain_service
	height = 0.0
	if is_instance_valid(terrain) and terrain.has_terrain_at(place.origin):
		height = place.origin.y - terrain.get_height_at(place.origin)
	# A replay runs on the mountain as the run left it
	ground_changed = puppet and has_record and (recorded.x & 0xFF) in ON_THE_GROUND and absf(height) > 0.5
	if ground_changed:
		height = 0.0
	var cell := player.current_cell
	var up := Vector3.UP
	if ground_changed:
		up = Vector3.UP if jumped else _cell_normal
	elif cell != null:
		surface = cell.surface_type
		if cell.normal.y > 0.05:
			up = cell.normal.normalized()
	# A cell's slope jumps at its border: ease over it
	_cell_normal = up if jumped else _cell_normal.lerp(up, 1.0 - exp(-delta * 7.0)).normalized()
	normal = (place_inverse.basis * _cell_normal).normalized()
	slope = acos(clampf(_cell_normal.y, -1.0, 1.0))
	downhill = Vector3(normal.x, 0.0, normal.z)
	downhill = downhill.normalized() if downhill.length_squared() > 0.0004 else Vector3.ZERO


func _read_condition() -> void:
	footwear = player.footwear
	var ease_in := 1.0 if jumped else 1.0 - exp(-delta * 2.0)
	var tired := 0.0
	var hurt := 0.0
	var cold := 0.0
	var numb := 0.0
	var body := player.body_state
	if puppet:
		# (the body's own state is that of the end of the run by now)
		if recorded_condition != 0:
			tired = (recorded_condition & 0xFF) / 255.0
			hurt = ((recorded_condition >> 8 & 0xFF) - 128) / 127.0
			cold = (recorded_condition >> 16 & 0xFF) / 255.0
			numb = (recorded_condition >> 24 & 0x7F) / 127.0
	elif body != null:
		tired = body.fatigue
		cold = clampf((body.cold_exposure - 0.35) / 0.4, 0.0, 1.0)
		numb = clampf(1.0 - player.get_hand_dexterity(), 0.0, 1.0)
		for injury in body.injuries:
			match injury.location:
				GameEnums.BodyPart.LEFT_LEG, GameEnums.BodyPart.LEFT_FOOT:
					hurt = minf(hurt, -injury.severity)
				GameEnums.BodyPart.RIGHT_LEG, GameEnums.BodyPart.RIGHT_FOOT:
					hurt = maxf(hurt, injury.severity)
	fatigue = lerpf(fatigue, tired, ease_in)
	limp = lerpf(limp, hurt, ease_in)
	shiver = lerpf(shiver, cold, ease_in)
	numb_hands = lerpf(numb_hands, numb, ease_in)
	var wobble := 0.0 if puppet else clampf((0.7 - player.stability) / 0.55, 0.0, 1.0)
	unsteady = lerpf(unsteady, wobble, 1.0 if jumped else 1.0 - exp(-delta * 4.0))
	var input := player.input_handler
	if puppet or input == null:
		lean = 0.0
		steer = 0.0
		drive = 0.0
	else:
		lean = input.lean_input
		steer = clampf(input.move_input.x + input.lean_input, -1.0, 1.0)
		drive = input.move_input.y


func _read_gear() -> void:
	gear = recorded_gear if puppet and recorded_gear != null else player.gear_state
	if puppet and has_record and recorded.z != 0:
		carried = recorded.z
	else:
		carried = gear_carried(gear)
	has_axe = carries(GameEnums.GearType.ICE_AXE)


## What of this gear is there and not broken, one bit for each GearType
static func gear_carried(state: GearState) -> int:
	var bits := 0
	if state != null:
		for type: int in state.items:
			if state.has_item(type):
				bits |= 1 << type
	return bits


# =============================================================================
# WHICH ACTIVITY
# =============================================================================

func _read_activity() -> void:
	flags = 0
	amount = 0.0
	var state := player.current_state
	var avalanches := ServiceLocator.get_service("AvalancheSystem") as AvalancheSystem
	var crevasses := ServiceLocator.get_service("CrevasseSystem") as CrevasseSystem
	if avalanches != null and avalanches.airbag_deployed:
		flags |= AIRBAG
	if crevasses != null and crevasses.probe_timer >= 0.0:
		flags |= PROBING
	if map_open:
		flags |= MAP
	if player.movement != null:
		climb_phase = fposmod(player.movement.climb_phase \
			- player.movement.climb_step * (1.0 - DrawnMotion.between_ticks(player)), TAU)

	match state:
		GameEnums.PlayerMovementState.CAUGHT:
			_read_avalanche(avalanches)
			return
		GameEnums.PlayerMovementState.SLIDING:
			_read_slide()
			return
		GameEnums.PlayerMovementState.ARRESTED:
			activity = Activity.ARREST
			return
		GameEnums.PlayerMovementState.INCAPACITATED:
			activity = Activity.LIE
			return
		GameEnums.PlayerMovementState.FALLING:
			activity = Activity.FALL
			amount = player.air_time
			return
		GameEnums.PlayerMovementState.ROPING:
			_read_rope()
			return
	if player.is_busy_with_gear():
		activity = Activity.GEAR
		amount = player.get_gear_action_progress()
		if player.footwear != GameEnums.Footwear.BOOTS:
			flags |= TAKING_OFF
		if player.gear_action == &"skis":
			flags |= ONTO_SKIS
		return
	if crevasses != null and crevasses.climbing:
		activity = Activity.FALL if crevasses.skating else Activity.CREVASSE
		amount = 0.0 if crevasses.skating else crevasses.climb_progress
		return
	if avalanches != null and avalanches.pit_timer >= 0.0:
		activity = Activity.DIG_PIT
		amount = 1.0 - avalanches.pit_timer / AvalancheSystem.PIT_TIME
		return
	match state:
		GameEnums.PlayerMovementState.DOWNCLIMBING, GameEnums.PlayerMovementState.TRAVERSING:
			activity = Activity.CLIMB
		GameEnums.PlayerMovementState.RESTING:
			activity = Activity.REST
		GameEnums.PlayerMovementState.SKIING:
			_read_skis()
		_:
			# The first moments of a drop are still "walking" to the controller. Close
			# over the ground it is only a step down (every descent begins with one).
			var drops := activity == Activity.FALL or height > 0.45
			if drops and not player.is_grounded and player.air_time > 0.14 and player.velocity.y < -1.0:
				activity = Activity.FALL
				amount = player.air_time
			else:
				activity = Activity.ON_FOOT


func _read_slide() -> void:
	var slide := player.get_slide_system()
	activity = Activity.GLISSADE
	if slide == null:
		return
	if slide.arrest_engaged:
		activity = Activity.ARREST
		amount = speed
	elif slide.is_arresting:
		activity = Activity.ROLL_OVER
		amount = clampf(slide.arrest_timer / maxf(slide.arrest_delay, 0.05), 0.0, 1.0)
	elif slide.is_uncontrolled:
		activity = Activity.TUMBLE
		amount = 1.0 if slide.tumble_time < SlideSystem.TUMBLE_DURATION else 0.0
	elif slide.controller != null:
		amount = slide.controller.get_brake_level()
		if slide.controller.is_tucked():
			flags |= TUCKED


func _read_skis() -> void:
	var ski := player.ski
	activity = Activity.BOARD if footwear == GameEnums.Footwear.SNOWBOARD else Activity.SKI
	if ski == null:
		return
	if ski.is_down():
		amount = ski.get_recovery_left()
		activity = Activity.CRASHED
		return
	if ski.tucked:
		flags |= TUCKED
	if ski.braking:
		flags |= BRAKING
	amount = ski.skid


func _read_rope() -> void:
	var ropes := ServiceLocator.get_service("RopeService") as RopeService
	activity = Activity.ANCHOR
	if ropes == null:
		return
	match ropes.phase:
		RopeService.RopePhase.RAPPELLING:
			activity = Activity.RAPPEL
			if ropes.rappel_controller != null:
				amount = ropes.rappel_controller.current_speed
				if ropes.rappel_controller.is_body_rappel:
					flags |= BODY_RAPPEL
				if ropes.rappel_controller.is_jammed:
					flags |= JAMMED
		RopeService.RopePhase.PULLING:
			activity = Activity.PULL_ROPE
			amount = ropes.get_state().get("pull_progress", 0.0)
			if ropes.pull_will_stick:
				flags |= JAMMED
		_:
			if ropes.deployment_system != null:
				amount = _anchor_progress(ropes.deployment_system)


## How far the whole of it is: the system counts every stage from 0 again
func _anchor_progress(system: RopeDeploymentSystem) -> float:
	match system.current_state:
		RopeDeploymentSystem.DeploymentState.PLACING:
			return system.state_progress * ANCHOR_MADE
		RopeDeploymentSystem.DeploymentState.TESTING:
			return lerpf(ANCHOR_MADE, ANCHOR_TESTED, system.state_progress)
		RopeDeploymentSystem.DeploymentState.THREADING:
			return lerpf(ANCHOR_TESTED, 1.0, system.state_progress)
		RopeDeploymentSystem.DeploymentState.READY:
			return 1.0
		RopeDeploymentSystem.DeploymentState.ABORTING:
			return system.state_progress - 1.0
	return 0.0


func _read_avalanche(avalanches: AvalancheSystem) -> void:
	# The system calls a buried climber caught as well, and neither of the two
	# once the air has run out: under the snow they stay
	var is_carried := avalanches != null and avalanches.is_caught() and not avalanches.is_buried()
	activity = Activity.CARRIED if is_carried else Activity.BURIED
	if avalanches != null:
		amount = avalanches.burial_depth
		if avalanches.air_pocket:
			flags |= AIR_POCKET


# =============================================================================
# REPLAYS
# =============================================================================

## Set by the animation controller when the map is opened and put away
var map_open := false


## What a recording keeps of this frame, so that a replay can show it: the
## activity and its flags, the activity's amount, and the gear carried
func to_record() -> Vector3i:
	return Vector3i(int(activity) | flags << 8, roundi(amount * 1000.0), carried)


## And how the climber is, in one number: tired, hurt, cold and numb. Never 0.
func condition_to_record() -> int:
	return roundi(clampf(fatigue, 0.0, 1.0) * 255.0) | (roundi(clampf(limp, -1.0, 1.0) * 127.0) + 128) << 8 \
			| roundi(clampf(shiver, 0.0, 1.0) * 255.0) << 16 | roundi(clampf(numb_hands, 0.0, 1.0) * 127.0) << 24


func _read_record() -> void:
	if has_record:
		var number := recorded.x & 0xFF
		activity = (number if number < Activity.size() else 0) as Activity
		flags = recorded.x >> 8
		amount = recorded.y / 1000.0
		if activity == Activity.CLIMB:
			climb_phase += moved.length() / CLIMB_PULSE * PI
		return
	# An old recording: the movement state and the motion have to do
	flags = 0
	amount = 0.0
	match player.current_state:
		GameEnums.PlayerMovementState.DOWNCLIMBING, GameEnums.PlayerMovementState.TRAVERSING:
			activity = Activity.CLIMB
			climb_phase += moved.length() / CLIMB_PULSE * PI
		GameEnums.PlayerMovementState.SLIDING:
			activity = Activity.GLISSADE
		GameEnums.PlayerMovementState.ARRESTED:
			activity = Activity.ARREST
		GameEnums.PlayerMovementState.FALLING:
			activity = Activity.FALL
			amount = time
		GameEnums.PlayerMovementState.ROPING:
			activity = Activity.RAPPEL if velocity.y < -0.2 else Activity.ANCHOR
			amount = -velocity.y
		GameEnums.PlayerMovementState.RESTING:
			activity = Activity.REST
		GameEnums.PlayerMovementState.INCAPACITATED:
			activity = Activity.LIE
		GameEnums.PlayerMovementState.CAUGHT:
			activity = Activity.CARRIED if speed > 0.6 else Activity.BURIED
			amount = 0.8
		GameEnums.PlayerMovementState.SKIING:
			activity = Activity.BOARD if footwear == GameEnums.Footwear.SNOWBOARD else Activity.SKI
		_:
			activity = Activity.ON_FOOT
