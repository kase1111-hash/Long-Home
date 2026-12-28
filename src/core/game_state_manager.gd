extends Node
## Central game state manager
## Autoloaded as GameStateManager
##
## Manages game state transitions, run lifecycle, and pause state

# =============================================================================
# STATE
# =============================================================================

## Current game state
var current_state: GameEnums.GameState = GameEnums.GameState.NONE

## Previous game state (for back navigation)
var previous_state: GameEnums.GameState = GameEnums.GameState.NONE

## Current run context (null when not in a run)
var current_run: RunContext = null

## The climber of this run is on the mountain (EventBus.descent_ready). Until then
## the mountain is being got ready, and the run's clock stands still
var is_under_way: bool = false

## Is the game paused
var is_paused: bool = false

## Valid state transitions
var _valid_transitions: Dictionary = {}

# =============================================================================
# INITIALIZATION
# =============================================================================

func _ready() -> void:
	_setup_valid_transitions()
	_connect_signals()
	print("[GameStateManager] Initialized")


func _setup_valid_transitions() -> void:
	# Define valid state transitions
	_valid_transitions = {
		GameEnums.GameState.NONE: [
			GameEnums.GameState.MAIN_MENU
		],
		GameEnums.GameState.MAIN_MENU: [
			GameEnums.GameState.MOUNTAIN_SELECT,
			GameEnums.GameState.DESCENT,  # Continue a run that was set aside
			GameEnums.GameState.NONE  # Exit game
		],
		GameEnums.GameState.MOUNTAIN_SELECT: [
			GameEnums.GameState.LOADOUT_CONFIG,
			GameEnums.GameState.MAIN_MENU
		],
		GameEnums.GameState.LOADOUT_CONFIG: [
			GameEnums.GameState.PLANNING,
			GameEnums.GameState.MOUNTAIN_SELECT
		],
		GameEnums.GameState.PLANNING: [
			GameEnums.GameState.TUTORIAL,
			GameEnums.GameState.DESCENT,
			GameEnums.GameState.LOADOUT_CONFIG
		],
		GameEnums.GameState.TUTORIAL: [
			GameEnums.GameState.DESCENT,
			GameEnums.GameState.PLANNING
		],
		GameEnums.GameState.DESCENT: [
			GameEnums.GameState.PAUSED,
			GameEnums.GameState.MAP_CHECK,
			GameEnums.GameState.RESOLUTION
		],
		GameEnums.GameState.PAUSED: [
			GameEnums.GameState.DESCENT,
			GameEnums.GameState.MAP_CHECK,
			GameEnums.GameState.RESOLUTION,  # Abandon run from the pause menu
			GameEnums.GameState.MAIN_MENU  # Save and quit: the run is set aside
		],
		GameEnums.GameState.MAP_CHECK: [
			GameEnums.GameState.DESCENT,
			GameEnums.GameState.PAUSED,
			GameEnums.GameState.RESOLUTION  # A run can end while the map is open
		],
		GameEnums.GameState.RESOLUTION: [
			GameEnums.GameState.POST_GAME
		],
		GameEnums.GameState.POST_GAME: [
			GameEnums.GameState.MAIN_MENU,
			GameEnums.GameState.PLANNING  # Retry same mountain
		]
	}


func _connect_signals() -> void:
	# Connect to relevant EventBus signals
	EventBus.fatal_event_completed.connect(_on_fatal_event_completed)
	EventBus.descent_ready.connect(func() -> void: is_under_way = true)
	EventBus.player_position_updated.connect(_on_player_position_updated)
	EventBus.player_movement_changed.connect(_on_player_movement_changed)
	EventBus.slide_started.connect(_on_slide_started)
	EventBus.slide_control_changed.connect(_on_slide_control_changed)
	EventBus.incident_recorded.connect(_on_incident_recorded)
	EventBus.decision_recorded.connect(_on_decision_recorded)


# =============================================================================
# RUN HISTORY (incidents and decisions announced on the EventBus)
# =============================================================================

## Camera Director shot bookkeeping, not choices the climber made
const CAMERA_DECISIONS := [
	"anticipate", "commitment_shot", "consequence_shot", "context_shot", "cut",
	"imperfection", "release_shot", "sequence_end", "sequence_start",
	"shot_timeout", "tension_shot",
]


## Systems announce incidents (slips, slides, impacts, injuries, rope trouble)
## through EventBus.record_incident; the active run keeps them for the
## post-game analysis and the route score
func _on_incident_recorded(incident_type: String, context: Dictionary) -> void:
	if not is_run_active() or context.get(RunContext.LOGGED_KEY, false):
		return
	current_run.log_incident(incident_type, context)


func _on_decision_recorded(decision_type: String, context: Dictionary) -> void:
	if not is_run_active() or context.get(RunContext.LOGGED_KEY, false):
		return
	if decision_type in CAMERA_DECISIONS:
		return
	current_run.log_decision(decision_type, context)


# =============================================================================
# TRAVEL MODE (how each stretch of the path was covered, for scoring)
# =============================================================================

var _movement_state: int = GameEnums.PlayerMovementState.STANDING
var _slide_control: int = GameEnums.SlideControlLevel.CONTROLLED


func _on_player_movement_changed(_old_state: GameEnums.PlayerMovementState, new_state: GameEnums.PlayerMovementState) -> void:
	_movement_state = new_state
	_update_travel_mode()


func _on_slide_started(_entry_speed: float, _slope_angle: float) -> void:
	# Each slide starts under control until its control level says otherwise
	_slide_control = GameEnums.SlideControlLevel.CONTROLLED
	_update_travel_mode()


func _on_slide_control_changed(_old_level: GameEnums.SlideControlLevel, new_level: GameEnums.SlideControlLevel) -> void:
	_slide_control = new_level
	_update_travel_mode()


func _update_travel_mode() -> void:
	if current_run != null:
		current_run.travel_mode = RouteMetrics.travel_mode_for(_movement_state, _slide_control)


# =============================================================================
# RUN TRACKING
# =============================================================================

## Advance the active run's clock while the descent is actually running.
## Autoloads are pausable, so this stops on its own while the tree is paused;
## the is_paused check is a guard for callers that pause without the tree.
func _process(delta: float) -> void:
	if current_state != GameEnums.GameState.DESCENT or is_paused:
		return
	if not is_run_active() or not is_under_way:
		return
	current_run.update_time(delta)


## Feed player samples into the run (distance, elevation, path history)
func _on_player_position_updated(position: Vector3, velocity: Vector3) -> void:
	if not is_run_active():
		return
	if current_state != GameEnums.GameState.DESCENT and current_state != GameEnums.GameState.MAP_CHECK:
		return
	# Until Main has placed the climber, samples still describe the old spot
	if current_run.start_elevation <= 0.0:
		return
	current_run.update_position(position, velocity)


# =============================================================================
# STATE TRANSITIONS
# =============================================================================

## Attempt to transition to a new state
func transition_to(new_state: GameEnums.GameState) -> bool:
	if not _can_transition_to(new_state):
		push_warning("[GameStateManager] Invalid transition: %s -> %s" % [
			GameEnums.GameState.keys()[current_state],
			GameEnums.GameState.keys()[new_state]
		])
		return false

	var old_state := current_state
	previous_state = current_state
	current_state = new_state

	_handle_state_exit(old_state)
	_handle_state_enter(new_state)

	EventBus.game_state_changed.emit(old_state, new_state)

	print("[GameStateManager] State: %s -> %s" % [
		GameEnums.GameState.keys()[old_state],
		GameEnums.GameState.keys()[new_state]
	])

	return true


## Check if transition to state is valid
func _can_transition_to(new_state: GameEnums.GameState) -> bool:
	if not _valid_transitions.has(current_state):
		return false
	return new_state in _valid_transitions[current_state]


## Handle exiting a state
func _handle_state_exit(state: GameEnums.GameState) -> void:
	match state:
		GameEnums.GameState.DESCENT:
			# Ensure pause state is cleared
			if is_paused:
				_set_paused(false)
		GameEnums.GameState.PAUSED:
			# Checking the map from the pause menu stays paused
			if current_state != GameEnums.GameState.MAP_CHECK:
				_set_paused(false)
		GameEnums.GameState.MAP_CHECK:
			if current_state != GameEnums.GameState.PAUSED and is_paused:
				_set_paused(false)


## Handle entering a state
func _handle_state_enter(state: GameEnums.GameState) -> void:
	match state:
		GameEnums.GameState.PAUSED:
			_set_paused(true)
		GameEnums.GameState.RESOLUTION:
			_handle_run_end()


# =============================================================================
# RUN MANAGEMENT
# =============================================================================

## Start a new run with given conditions
func start_run(mountain_id: String, conditions: StartConditions) -> RunContext:
	if current_run != null:
		if current_run.is_complete:
			# A finished run (already recorded by run_ended listeners) is just dropped
			current_run = null
		else:
			push_warning("[GameStateManager] Abandoning existing run to start new one")
			_abandon_run()

	current_run = RunContext.create_new_run(mountain_id, conditions)
	current_run.start_elevation = 0.0  # Will be set by terrain system after spawn
	is_under_way = false
	_movement_state = GameEnums.PlayerMovementState.STANDING
	_slide_control = GameEnums.SlideControlLevel.CONTROLLED

	EventBus.run_started.emit(current_run)

	print("[GameStateManager] Run started: %s on %s" % [current_run.run_id, mountain_id])

	return current_run


## Carry on with a run that was set aside (RunContext.from_save). Systems
## hear run_started, as for a new run, and take the run's body and gear.
func resume_run(run: RunContext) -> RunContext:
	if run == null:
		return null
	if current_run != null and not current_run.is_complete:
		push_warning("[GameStateManager] Abandoning existing run to resume another")
		_abandon_run()
	current_run = run
	is_under_way = false
	_movement_state = GameEnums.PlayerMovementState.STANDING
	_slide_control = GameEnums.SlideControlLevel.CONTROLLED

	EventBus.run_started.emit(current_run)

	print("[GameStateManager] Run resumed: %s on %s" % [current_run.run_id, current_run.mountain_id])
	return current_run


## Set the current run aside without ending it (the caller has saved it):
## no outcome, nothing recorded. Returns the run.
func suspend_run() -> RunContext:
	var run := current_run
	if run == null or run.is_complete:
		return null
	current_run = null
	EventBus.run_suspended.emit(run)
	print("[GameStateManager] Run suspended: %s" % run.run_id)
	return run


## Get the current run context
func get_current_run() -> RunContext:
	return current_run


## Check if a run is active
func is_run_active() -> bool:
	return current_run != null and not current_run.is_complete


## Complete the current run
func complete_run(outcome: GameEnums.ResolutionType, cause: String = "") -> void:
	if current_run == null:
		push_warning("[GameStateManager] No run to complete")
		return
	if current_run.is_complete:
		# Already ended (e.g. abandoned after a fatal event): never record twice
		return

	current_run.complete_run(outcome, cause)
	EventBus.run_ended.emit(current_run, outcome)

	print("[GameStateManager] Run completed: %s - %s" % [
		GameEnums.ResolutionType.keys()[outcome],
		cause
	])

	# Transition to resolution state
	transition_to(GameEnums.GameState.RESOLUTION)


## Abandon the current run without completion
func _abandon_run() -> void:
	if current_run != null:
		current_run.complete_run(GameEnums.ResolutionType.FATALITY, RunContext.CAUSE_ABANDONED)
		current_run = null


func _handle_run_end() -> void:
	# The run context remains available for post-game analysis
	# It will be cleared when starting a new run or returning to menu
	pass


# =============================================================================
# PAUSE MANAGEMENT
# =============================================================================

## Toggle pause state
func toggle_pause() -> void:
	if current_state == GameEnums.GameState.DESCENT:
		transition_to(GameEnums.GameState.PAUSED)
	elif current_state == GameEnums.GameState.PAUSED:
		transition_to(GameEnums.GameState.DESCENT)


## Internal pause state setter
func _set_paused(paused: bool) -> void:
	if is_paused == paused:
		return

	is_paused = paused
	get_tree().paused = paused
	EventBus.pause_state_changed.emit(is_paused)


# =============================================================================
# MAP CHECK
# =============================================================================

## Enter map check mode (during descent or pause)
func enter_map_check() -> bool:
	if current_state != GameEnums.GameState.DESCENT and current_state != GameEnums.GameState.PAUSED:
		return false
	return transition_to(GameEnums.GameState.MAP_CHECK)


## Exit map check mode
func exit_map_check() -> bool:
	if current_state != GameEnums.GameState.MAP_CHECK:
		return false
	# Return to previous state (DESCENT or PAUSED)
	if previous_state == GameEnums.GameState.PAUSED:
		return transition_to(GameEnums.GameState.PAUSED)
	return transition_to(GameEnums.GameState.DESCENT)


# =============================================================================
# SIGNAL HANDLERS
# =============================================================================

func _on_fatal_event_completed() -> void:
	# When fatal event sequence finishes, complete the run
	if is_run_active():
		var cause := "Fatal incident"
		var fatal := ServiceLocator.get_service("FatalEventManager")
		if fatal != null and fatal.has_method("get_cause_text"):
			cause = fatal.get_cause_text()
		complete_run(GameEnums.ResolutionType.FATALITY, cause)


# =============================================================================
# INPUT HANDLING
# =============================================================================

func _unhandled_input(event: InputEvent) -> void:
	# Pause has its own control (Esc, or Start on a gamepad; ControlsMap).
	# Backing out of the map is "cancel" (Esc, or B on a gamepad).
	if event.is_action_pressed("pause"):
		match current_state:
			GameEnums.GameState.DESCENT:
				toggle_pause()
			GameEnums.GameState.PAUSED:
				toggle_pause()
			GameEnums.GameState.MAP_CHECK:
				exit_map_check()
	elif event.is_action_pressed("ui_cancel") and current_state == GameEnums.GameState.MAP_CHECK:
		exit_map_check()

	if event.is_action_pressed("open_map"):
		if current_state == GameEnums.GameState.DESCENT:
			enter_map_check()


# =============================================================================
# DEBUG
# =============================================================================

## Get current state as string
func get_state_name() -> String:
	return GameEnums.GameState.keys()[current_state]


## Get a debug summary
func get_debug_info() -> Dictionary:
	return {
		"state": get_state_name(),
		"paused": is_paused,
		"run_active": is_run_active(),
		"run_id": current_run.run_id if current_run else "none"
	}
