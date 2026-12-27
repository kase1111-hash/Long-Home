class_name PlayerAnimationController
extends Node
## Moves the climber's body: every frame it asks what the climber is doing
## (ClimberSense), lets that activity strike its pose (ClimberActivity and its
## kinds), eases from one activity's movement into the next, lays the state of
## the body over it (breath, shivers, a limp, a map in the hands) and bends the
## model into the result (ClimberModel).
##
## Design Philosophy:
## - Animation reflects physical state, not just input
## - Fatigue and injury visibly affect movement
## - Nothing slides: the feet stay where they are put and the body follows them
##
## It only ever looks at the player: nothing here moves the climber or changes
## what happens to them, and it draws no global random numbers. That is also what
## makes replays work: ReplayStage puts the climber through the recording with
## the controller asleep, and this node goes on animating whatever it sees.

# =============================================================================
# SIGNALS
# =============================================================================

signal animation_state_changed(old_state: StringName, new_state: StringName)

## A foot came down
signal footstep_triggered(foot: StringName, surface: GameEnums.SurfaceType)

# =============================================================================
# STATE
# =============================================================================

## Reference to player controller
var player: PlayerController

## The climber's model (null when it could not be loaded: nothing is drawn then,
## but the game goes on)
var model: ClimberModel
## Holds it, under the player
var _holder: Node3D

## What the climber is doing
var sense := ClimberSense.new()

## What they are wearing and carrying
var outfit: ClimberOutfit

## Name of the movement shown, and of the one being eased into
var current_anim_state: StringName = &"idle"
var target_anim_state: StringName = &"idle"

## How far the easing has come (0-1)
var state_blend: float = 1.0

## How fast time passes for the body: a replay sets its own speed here, and 0
## while it is paused
var time_scale: float = 1.0

## Seconds the easing takes
var _ease_time: float = 0.25

## Activity -> ClimberActivity. Kinds that belong together share one.
var _activities: Dictionary = {}
var _activity: ClimberActivity = null
var _shown_activity: ClimberSense.Activity = ClimberSense.Activity.ON_FOOT

## The pose the activity wants, the one shown when it began, and the one shown now
var _wanted := ClimberPose.new()
var _before := ClimberPose.new()
var _shown := ClimberPose.new()

## How deep in the snow each sole was when the easing began
var _sunk: Array[float] = [0.0, 0.0]

var _overlays: ClimberOverlays
var _asleep: bool = true

## Winding a replay goes through the seconds before the moment shown: nobody is
## to hear the steps in them
var _silent: bool = false


# =============================================================================
# LIFECYCLE
# =============================================================================

func _ready() -> void:
	# After everything that moves the climber: the controller, an avalanche that
	# carries them, a replay
	process_priority = 100
	player = get_parent() as PlayerController
	if player == null:
		push_error("[AnimationController] Must be child of PlayerController")
		return
	sense.player = player
	_build_climber()

	player.state_changed.connect(_on_player_state_changed)
	EventBus.micro_slip_occurred.connect(_on_micro_slip)
	EventBus.map_opened.connect(_on_map_opened)
	EventBus.map_closed.connect(_on_map_closed)
	print("[AnimationController] Initialized")


func _build_climber() -> void:
	_holder = player.get_node_or_null("PlayerMesh") as Node3D
	if _holder == null:
		return
	model = ClimberModel.new()
	model.name = "Climber"
	_holder.add_child(model)
	if not model.build():
		model.queue_free()
		model = null
		return
	outfit = ClimberOutfit.new(model)
	_overlays = ClimberOverlays.new()
	_overlays.setup(model, _on_foot_planted)
	for activity: ClimberSense.Activity in ClimberSense.Activity.values():
		_activities[activity] = _kind_for(activity)


## Who animates an activity (one of each kind, made when first asked for)
func _kind_for(activity: ClimberSense.Activity) -> ClimberActivity:
	var kind: GDScript = ClimberGait
	match activity:
		ClimberSense.Activity.CLIMB, ClimberSense.Activity.CREVASSE:
			kind = ClimberClimbing
		ClimberSense.Activity.GLISSADE, ClimberSense.Activity.TUMBLE, ClimberSense.Activity.ROLL_OVER, \
		ClimberSense.Activity.ARREST, ClimberSense.Activity.FALL:
			kind = ClimberSliding
		ClimberSense.Activity.SKI, ClimberSense.Activity.BOARD, ClimberSense.Activity.CRASHED:
			kind = ClimberSkiing
		ClimberSense.Activity.ANCHOR, ClimberSense.Activity.RAPPEL, ClimberSense.Activity.PULL_ROPE:
			kind = ClimberRopeWork
		ClimberSense.Activity.REST, ClimberSense.Activity.GEAR, ClimberSense.Activity.DIG_PIT, \
		ClimberSense.Activity.LIE:
			kind = ClimberStopped
		ClimberSense.Activity.CARRIED, ClimberSense.Activity.BURIED:
			kind = ClimberAvalanche
	for made: ClimberActivity in _activities.values():
		if is_instance_of(made, kind):
			return made
	var animator: ClimberActivity = kind.new()
	animator.setup(model, _on_foot_planted)
	return animator


func _process(delta: float) -> void:
	if player == null or model == null:
		return
	if not player.is_visible_in_tree():
		_asleep = true
		return
	if _asleep:
		# Seen again: a new run, or a replay. Nothing carries over.
		_asleep = false
		sense.reset()
	_animate(delta * time_scale)


## Move the body on by this many seconds
func _animate(seconds: float) -> void:
	sense.update(seconds)
	_holder.position.y = 0.0 if sense.puppet else player.get_drawn_lift()
	outfit.update(sense)
	_choose_activity()
	_wanted.stand()
	_activity.pose(sense, _wanted)
	_overlays.lay_over(sense, _wanted)
	_ease(sense.delta)
	model.show_pose(_shown)
	outfit.place(sense, _shown)


# =============================================================================
# EASING BETWEEN ACTIVITIES
# =============================================================================

func _choose_activity() -> void:
	var next: ClimberActivity = _activities[sense.activity]
	if sense.jumped:
		if _activity != null and _activity != next:
			_activity.leave()
		_activity = next
		_shown_activity = sense.activity
		_activity.enter(sense, _shown)
		state_blend = 1.0
		return
	if sense.activity == _shown_activity and _activity == next:
		return
	var was := _shown_activity
	_shown_activity = sense.activity
	if _activity != next:
		if _activity != null:
			_activity.leave()
		_activity = next
	_before.copy_from(_shown)
	# Under the snow the climber's node stands higher than anywhere else: what is
	# shown stays where it was while the node goes there and back
	if sense.activity == ClimberSense.Activity.BURIED or was == ClimberSense.Activity.BURIED:
		_before.figure.origin.y -= sense.moved.y
	for side in 2:
		var sole := _before.figure * _before.feet[side].at
		_sunk[side] = maxf(sense.ground_at(sole) - sole.y, 0.0) if was == ClimberSense.Activity.BURIED else 0.0
	_ease_time = maxf(_activity.ease_in(sense, was), 0.01)
	state_blend = 0.0
	_activity.enter(sense, _shown)


func _ease(delta: float) -> void:
	if state_blend < 1.0:
		state_blend = minf(state_blend + delta / _ease_time, 1.0)
	if state_blend >= 1.0:
		_shown.copy_from(_wanted)
		current_anim_state = target_anim_state
	else:
		_shown.blend(_before, _wanted, state_blend * state_blend * (3.0 - 2.0 * state_blend))
	var falls := sense.activity == ClimberSense.Activity.FALL
	if falls or state_blend < 1.0:
		_keep_soles_up(falls)


## The ground comes up under hanging legs, and a pose eased out of is kept as it
## was around a climber who may have dropped since (off a rope, off a ledge) or
## been turned round: the soles do not go through the snow for that. They may be
## as deep in it as the pose eased into has them.
func _keep_soles_up(falls: bool) -> void:
	for side in 2:
		var at := _shown.figure * _shown.feet[side].at
		var goal := _wanted.figure * _wanted.feet[side].at
		var depth := 0.0 if falls else minf(goal.y - sense.ground_at(goal), 0.0)
		depth = minf(depth, -_sunk[side] * (1.0 - state_blend))
		var under := sense.ground_at(at) + depth - at.y
		if under > 0.0:
			# (straight out of the slope: up would be a long way on a steep one)
			_shown.feet[side].at = _shown.figure.affine_inverse() * (at + sense.normal * under * sense.normal.y)


# =============================================================================
# SIGNAL HANDLERS
# =============================================================================

## Also called by ReplayStage, for the recording's states
func _on_player_state_changed(_old_state: GameEnums.PlayerMovementState, new_state: GameEnums.PlayerMovementState) -> void:
	var name_now := _name_of(new_state)
	if name_now == target_anim_state:
		return
	var name_before := target_anim_state
	target_anim_state = name_now
	animation_state_changed.emit(name_before, name_now)


# =============================================================================
# REPLAYS (ReplayStage)
# =============================================================================

## The climber is about to be a puppet, in this gear (null: what they have on)
func begin_replay(gear: GearState) -> void:
	sense.recorded_gear = gear
	sense.has_record = false
	sense.recorded_condition = 0
	_asleep = true


## What the recording says the body was doing at the moment shown and how it
## was, and how fast the moments go by
func show_recorded(body: Vector3i, condition: int, speed: float) -> void:
	sense.recorded = body
	sense.has_record = body != Vector3i.ZERO
	sense.recorded_condition = condition
	time_scale = speed


## A new run, or a replay wound to another moment: nothing carries over to it
func cut() -> void:
	_asleep = true


## Go on by this many seconds at once, without a sound: the moments before the
## one a replay is wound to, so that the body is in the middle of what it does
func run_up(seconds: float) -> void:
	if model == null:
		return
	if _asleep:
		_asleep = false
		sense.reset()
	_silent = true
	_animate(seconds)
	_silent = false


func end_replay() -> void:
	sense.recorded_gear = null
	sense.has_record = false
	sense.recorded_condition = 0
	time_scale = 1.0
	_asleep = true


func _name_of(state: GameEnums.PlayerMovementState) -> StringName:
	match state:
		GameEnums.PlayerMovementState.STANDING:
			return &"idle"
		GameEnums.PlayerMovementState.WALKING:
			return &"walking"
		GameEnums.PlayerMovementState.DOWNCLIMBING:
			return &"downclimbing"
		GameEnums.PlayerMovementState.TRAVERSING:
			return &"traversing"
		GameEnums.PlayerMovementState.SLIDING:
			return &"sliding"
		GameEnums.PlayerMovementState.ROPING:
			return &"roping"
		GameEnums.PlayerMovementState.ARRESTED:
			return &"arrested"
		GameEnums.PlayerMovementState.RESTING:
			return &"resting"
		GameEnums.PlayerMovementState.INCAPACITATED:
			return &"incapacitated"
		GameEnums.PlayerMovementState.SKIING:
			return &"skiing"
		GameEnums.PlayerMovementState.CAUGHT:
			return &"caught"
	return &"falling"


func _on_foot_planted(side: int) -> void:
	if _silent:
		return
	footstep_triggered.emit(&"left" if side == ClimberPose.LEFT else &"right", sense.surface)


func _on_micro_slip(severity: float, _position: Vector3) -> void:
	sense.slip = maxf(sense.slip, clampf(severity, 0.0, 1.0))


func _on_map_opened() -> void:
	sense.map_open = true


func _on_map_closed() -> void:
	sense.map_open = false


# =============================================================================
# QUERIES
# =============================================================================

## Animation state for debugging
func get_debug_info() -> Dictionary:
	return {
		"state": current_anim_state,
		"target": target_anim_state,
		"blend": state_blend,
		"activity": ClimberSense.Activity.keys()[sense.activity],
		"amount": sense.amount,
		"speed": sense.speed,
		"fatigue": sense.fatigue,
	}
