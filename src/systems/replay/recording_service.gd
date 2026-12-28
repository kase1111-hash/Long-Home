class_name RecordingService
extends Node
## Records gameplay for replay and analysis
## Captures player state, events, decisions, and camera data
##
## Design Philosophy:
## - Record everything needed to understand the descent
## - Event-based recording for discrete changes
## - Frames for the climber and the camera: many a second for a rider or a
##   fall, fewer for someone on foot
## - Packed arrays, a few dozen bytes a frame: a day of hours fits
##
## A recording never stops before its run does. When it is full, half of the
## frames of its older half go (RecordingData.thin_out), so the finish is always
## in it as it was.
##
## Times are on the run's own clock (RunContext.real_time_elapsed: seconds
## played, pauses not counted), the same clock as the run's path and timer.
## The recording of the run just finished stays in memory for the replay
## (ReplayPlayer, ReplayStage); nothing is written to disk at the end of a
## run. A run set aside takes its recording with it (to_save / pending_restore),
## so the replay of a run that was continued is whole.

# =============================================================================
# SIGNALS
# =============================================================================

signal recording_started()
signal recording_stopped()
signal event_recorded(event_type: String, data: Dictionary)
signal recording_saved(path: String)

# =============================================================================
# CONFIGURATION
# =============================================================================

@export_group("Recording Rate")
## Frames per second for a climber who slides, rides, falls or works with rope
## and gear
@export var recording_fps: float = 30.0
## Frames per second for one who stands, walks or climbs on their feet
@export var foot_fps: float = 10.0
## Speed (m/s) above which even a climber on their feet is recorded at full rate
@export var fast_speed: float = 3.5
## Seconds between looks at the weather
@export var weather_interval: float = 1.0
## Frames kept before the older half is thinned out: two hours at the full rate
@export var max_frames: int = 216000

@export_group("Data Options")
## Record player position/velocity
@export var record_player_state: bool = true
## Record camera position/rotation
@export var record_camera_state: bool = true
## Record weather conditions
@export var record_weather: bool = true
## Record input commands
@export var record_inputs: bool = false  # Privacy consideration

## What a climber does on their feet: seldom enough is often enough
const ON_THEIR_FEET := [ClimberSense.Activity.ON_FOOT, ClimberSense.Activity.CLIMB, ClimberSense.Activity.REST]

## How much the wind (m/s) has to change to be written down again
const WIND_CHANGE := 0.5

# =============================================================================
# DATA STRUCTURES
# =============================================================================

class RecordedFrame:
	var timestamp: float
	var player_position: Vector3
	var player_velocity: Vector3
	var player_rotation: float
	var movement_state: GameEnums.PlayerMovementState
	## What was on the climber's feet (GameEnums.Footwear)
	var footwear: int = 0
	## What the climber's body was doing, for the animation to show again
	## (ClimberSense.to_record()). Zero in recordings from before it was kept.
	var body := Vector3i.ZERO
	## and how it was: tired, hurt, cold (ClimberSense.condition_to_record())
	var condition: int = 0
	## The film crew's drone camera: where it was, which way it looked
	## (global rotation, radians) and its field of view (0: no camera)
	var camera_position: Vector3
	var camera_rotation: Vector3
	var camera_fov: float = 0.0

	func to_dict() -> Dictionary:
		return {
			"t": timestamp,
			"pp": [player_position.x, player_position.y, player_position.z],
			"pv": [player_velocity.x, player_velocity.y, player_velocity.z],
			"pr": player_rotation,
			"ms": movement_state,
			"fw": footwear,
			"bd": [body.x, body.y, body.z],
			"bc": condition,
			"cp": [camera_position.x, camera_position.y, camera_position.z],
			"cr": [camera_rotation.x, camera_rotation.y, camera_rotation.z],
			"cf": camera_fov
		}

	static func from_dict(data: Dictionary) -> RecordedFrame:
		var frame := RecordedFrame.new()
		frame.timestamp = data.get("t", 0.0)
		var pp: Array = data.get("pp", [0, 0, 0])
		frame.player_position = Vector3(pp[0], pp[1], pp[2])
		var pv: Array = data.get("pv", [0, 0, 0])
		frame.player_velocity = Vector3(pv[0], pv[1], pv[2])
		frame.player_rotation = data.get("pr", 0.0)
		frame.movement_state = data.get("ms", 0)
		var cp: Array = data.get("cp", [0, 0, 0])
		frame.camera_position = Vector3(cp[0], cp[1], cp[2])
		var cr: Array = data.get("cr", [0, 0, 0])
		frame.camera_rotation = Vector3(cr[0], cr[1], cr[2])
		frame.camera_fov = data.get("cf", 0.0)
		frame.footwear = data.get("fw", 0)
		var bd: Array = data.get("bd", [0, 0, 0])
		frame.body = Vector3i(bd[0], bd[1], bd[2])
		frame.condition = data.get("bc", 0)
		return frame


class RecordedEvent:
	var timestamp: float
	var event_type: String
	var data: Dictionary

	func to_dict() -> Dictionary:
		return {
			"t": timestamp,
			"type": event_type,
			"data": data
		}

	static func from_dict(d: Dictionary) -> RecordedEvent:
		var event := RecordedEvent.new()
		event.timestamp = d.get("t", 0.0)
		event.event_type = d.get("type", "")
		event.data = d.get("data", {})
		return event


class RecordingData:
	## Seconds before the end of a fatal run with no fatal event recorded
	## that count as its fatal moments
	const UNSEEN_LOSS := 10.0
	## Everything in a frame added up is less than this (metres, seconds, radians)
	const MOST_OF_ALL := 200000.0

	var run_id: String
	var mountain_id: String
	var start_time: float
	var end_time: float
	var outcome: GameEnums.ResolutionType
	var events: Array[RecordedEvent] = []
	var weather_snapshots: Array[Dictionary] = []
	var metadata: Dictionary = {}

	# The frames, one entry a frame in each (three in _bodies), in order of time:
	# see frame_count(), get_frame() and add_frame()
	var _times := PackedFloat32Array()
	var _positions := PackedVector3Array()
	var _velocities := PackedVector3Array()
	var _yaws := PackedFloat32Array()
	var _states := PackedByteArray()
	var _feet := PackedByteArray()
	var _bodies := PackedInt32Array()
	var _conditions := PackedInt32Array()
	var _camera_positions := PackedVector3Array()
	var _camera_rotations := PackedVector3Array()
	var _camera_fovs := PackedFloat32Array()

	func frame_count() -> int:
		return _times.size()

	## A frame (0 is the first). A new object each time: a copy to look at.
	func get_frame(index: int) -> RecordedFrame:
		var frame := RecordedFrame.new()
		frame.timestamp = _times[index]
		frame.player_position = _positions[index]
		frame.player_velocity = _velocities[index]
		frame.player_rotation = _yaws[index]
		var state := int(_states[index])
		frame.movement_state = (state if state < GameEnums.PlayerMovementState.size() else 0) as GameEnums.PlayerMovementState
		frame.footwear = _feet[index]
		frame.body = Vector3i(_bodies[index * 3], _bodies[index * 3 + 1], _bodies[index * 3 + 2])
		frame.condition = _conditions[index]
		frame.camera_position = _camera_positions[index]
		frame.camera_rotation = _camera_rotations[index]
		frame.camera_fov = _camera_fovs[index]
		return frame

	## Put a frame at the end
	func add_frame(frame: RecordedFrame) -> void:
		_times.append(frame.timestamp)
		_positions.append(frame.player_position)
		_velocities.append(frame.player_velocity)
		_yaws.append(frame.player_rotation)
		_states.append(int(frame.movement_state))
		_feet.append(frame.footwear)
		_bodies.append(frame.body.x)
		_bodies.append(frame.body.y)
		_bodies.append(frame.body.z)
		_conditions.append(frame.condition)
		_camera_positions.append(frame.camera_position)
		_camera_rotations.append(frame.camera_rotation)
		_camera_fovs.append(frame.camera_fov)

	func time_at(index: int) -> float:
		return _times[index]

	func position_at(index: int) -> Vector3:
		return _positions[index]

	## When the first and the last frame were (0 when there are none)
	func first_time() -> float:
		return _times[0] if not _times.is_empty() else 0.0

	func last_time() -> float:
		return _times[-1] if not _times.is_empty() else 0.0

	## Index of the last frame at or before a time (the first when it is before
	## them all)
	func find_frame(timestamp: float) -> int:
		var low := 0
		var high := _times.size() - 1
		while low < high:
			var mid := (low + high + 1) / 2
			if _times[mid] <= timestamp:
				low = mid
			else:
				high = mid - 1
		return low

	## Make room: every other frame of the older half goes
	func thin_out() -> void:
		var half := frame_count() / 2
		var kept := PackedInt32Array()
		for i in range(0, half, 2):
			kept.append(i)
		var bodies := PackedInt32Array()
		for i in kept:
			bodies.append(_bodies[i * 3])
			bodies.append(_bodies[i * 3 + 1])
			bodies.append(_bodies[i * 3 + 2])
		bodies.append_array(_bodies.slice(half * 3))
		_bodies = bodies
		var times := PackedFloat32Array()
		var yaws := PackedFloat32Array()
		var fovs := PackedFloat32Array()
		var conditions := PackedInt32Array()
		var states := PackedByteArray()
		var feet := PackedByteArray()
		for i in kept:
			times.append(_times[i])
			yaws.append(_yaws[i])
			fovs.append(_camera_fovs[i])
			conditions.append(_conditions[i])
			states.append(_states[i])
			feet.append(_feet[i])
		times.append_array(_times.slice(half))
		yaws.append_array(_yaws.slice(half))
		fovs.append_array(_camera_fovs.slice(half))
		conditions.append_array(_conditions.slice(half))
		states.append_array(_states.slice(half))
		feet.append_array(_feet.slice(half))
		_times = times
		_yaws = yaws
		_camera_fovs = fovs
		_conditions = conditions
		_states = states
		_feet = feet
		_positions = _thinned(_positions, kept, half)
		_velocities = _thinned(_velocities, kept, half)
		_camera_positions = _thinned(_camera_positions, kept, half)
		_camera_rotations = _thinned(_camera_rotations, kept, half)

	static func _thinned(all: PackedVector3Array, kept: PackedInt32Array, half: int) -> PackedVector3Array:
		var out := PackedVector3Array()
		for i in kept:
			out.append(all[i])
		out.append_array(all.slice(half))
		return out

	func to_dict() -> Dictionary:
		var frame_dicts: Array[Dictionary] = []
		for i in range(frame_count()):
			frame_dicts.append(get_frame(i).to_dict())

		var event_dicts: Array[Dictionary] = []
		for event in events:
			event_dicts.append(event.to_dict())

		return {
			"run_id": run_id,
			"mountain_id": mountain_id,
			"start_time": start_time,
			"end_time": end_time,
			"outcome": outcome,
			"frames": frame_dicts,
			"events": event_dicts,
			"weather": weather_snapshots,
			"metadata": metadata
		}

	## Seconds of play the recording covers
	func get_duration() -> float:
		return maxf(end_time - start_time, 0.0)

	## The first event of a type, or null
	func first_event(event_type: String) -> RecordedEvent:
		for event in events:
			if event.event_type == event_type:
				return event
		return null

	## When control was lost for good, on the run's clock: the start of the
	## fatal event. A run filed as a fatality with none recorded (a fall off
	## the edge of the world) lost it a little before its end. INF for a run
	## that came home, and for one its player gave up: nothing fatal is in it.
	## Replays and highlights keep clear of everything from here on.
	func loss_time() -> float:
		var fatal := first_event("fatal_event")
		if fatal != null:
			return fatal.timestamp
		if outcome != GameEnums.ResolutionType.FATALITY:
			return INF
		var ended := first_event("run_ended")
		if ended != null and str(ended.data.get("cause", "")) == RunContext.CAUSE_ABANDONED:
			return INF
		var last := last_time() if frame_count() > 0 else end_time
		return maxf(last - UNSEEN_LOSS, start_time)

	## The recording as plain data (a suspended run's save file): the packed
	## arrays as they are, a few dozen bytes a frame
	func to_save() -> Dictionary:
		var event_dicts: Array = []
		for event in events:
			event_dicts.append({"t": event.timestamp, "type": event.event_type, "data": RunContext._plain(event.data)})
		return {
			"run_id": run_id,
			"mountain_id": mountain_id,
			"start_time": start_time,
			"end_time": end_time,
			"times": _times.duplicate(),
			"positions": _positions.duplicate(),
			"velocities": _velocities.duplicate(),
			"yaws": _yaws.duplicate(),
			"states": _states.duplicate(),
			"feet": _feet.duplicate(),
			"bodies": _bodies.duplicate(),
			"conditions": _conditions.duplicate(),
			"camera_positions": _camera_positions.duplicate(),
			"camera_rotations": _camera_rotations.duplicate(),
			"camera_fovs": _camera_fovs.duplicate(),
			"events": event_dicts,
			"weather": weather_snapshots.duplicate(true),
			"metadata": RunContext._plain(metadata),
		}

	## A recording from to_save() data (null when the data is not one). What an
	## older file does not have is zero in every frame.
	static func from_save(d: Dictionary) -> RecordingData:
		if not (d.get("times") is PackedFloat32Array) or not (d.get("positions") is PackedVector3Array):
			return null
		var recording := RecordingData.new()
		recording.run_id = str(d.get("run_id", ""))
		recording.mountain_id = str(d.get("mountain_id", ""))
		recording.start_time = float(d.get("start_time", 0.0))
		recording.end_time = float(d.get("end_time", 0.0))
		recording._times = (d["times"] as PackedFloat32Array).duplicate()
		recording._positions = (d["positions"] as PackedVector3Array).duplicate()
		if d.get("velocities") is PackedVector3Array:
			recording._velocities = (d["velocities"] as PackedVector3Array).duplicate()
		if d.get("yaws") is PackedFloat32Array:
			recording._yaws = (d["yaws"] as PackedFloat32Array).duplicate()
		if d.get("states") is PackedByteArray:
			recording._states = (d["states"] as PackedByteArray).duplicate()
		if d.get("feet") is PackedByteArray:
			recording._feet = (d["feet"] as PackedByteArray).duplicate()
		if d.get("bodies") is PackedInt32Array:
			recording._bodies = (d["bodies"] as PackedInt32Array).duplicate()
		if d.get("conditions") is PackedInt32Array:
			recording._conditions = (d["conditions"] as PackedInt32Array).duplicate()
		if d.get("camera_positions") is PackedVector3Array:
			recording._camera_positions = (d["camera_positions"] as PackedVector3Array).duplicate()
		if d.get("camera_rotations") is PackedVector3Array:
			recording._camera_rotations = (d["camera_rotations"] as PackedVector3Array).duplicate()
		if d.get("camera_fovs") is PackedFloat32Array:
			recording._camera_fovs = (d["camera_fovs"] as PackedFloat32Array).duplicate()
		recording._set_frame_count(mini(recording._times.size(), recording._positions.size()))
		if not recording._is_sound():
			return null
		if d.get("events") is Array:
			for entry in d["events"]:
				if entry is Dictionary and entry.get("type") is String and entry.get("data") is Dictionary \
						and entry.get("t") is float and is_finite(entry["t"]):
					recording.events.append(RecordedEvent.from_dict(entry))
		if d.get("weather") is Array:
			for snapshot in d["weather"]:
				if snapshot is Dictionary:
					recording.weather_snapshots.append(snapshot)
		if d.get("metadata") is Dictionary:
			recording.metadata = d["metadata"]
		return recording

	## Can it be shown? Frame after frame, none of them nowhere: the engine never
	## comes back from drawing somebody at a place that is no number.
	func _is_sound() -> bool:
		var before := -INF
		for i in range(frame_count()):
			var sizes := absf(_times[i]) + _positions[i].length() + _velocities[i].length() + absf(_yaws[i]) \
				+ _camera_positions[i].length() + _camera_rotations[i].length() + absf(_camera_fovs[i])
			if not (sizes < MOST_OF_ALL) or not (_times[i] >= before):
				return false
			before = _times[i]
		return is_finite(start_time)

	## All the arrays as long as each other (what is added is zero)
	func _set_frame_count(count: int) -> void:
		_times.resize(count)
		_positions.resize(count)
		_velocities.resize(count)
		_yaws.resize(count)
		_states.resize(count)
		_feet.resize(count)
		_bodies.resize(count * 3)
		_conditions.resize(count)
		_camera_positions.resize(count)
		_camera_rotations.resize(count)
		_camera_fovs.resize(count)

	static func from_dict(d: Dictionary) -> RecordingData:
		var recording := RecordingData.new()
		recording.run_id = d.get("run_id", "")
		recording.mountain_id = d.get("mountain_id", "")
		recording.start_time = d.get("start_time", 0.0)
		recording.end_time = d.get("end_time", 0.0)
		recording.outcome = d.get("outcome", 0)

		for frame_dict in d.get("frames", []):
			recording.add_frame(RecordedFrame.from_dict(frame_dict))

		for event_dict in d.get("events", []):
			recording.events.append(RecordedEvent.from_dict(event_dict))

		recording.weather_snapshots.assign(d.get("weather", []))
		recording.metadata = d.get("metadata", {})
		return recording

# =============================================================================
# STATE
# =============================================================================

## Is recording active
var is_recording: bool = false

## Current recording data
var current_recording: RecordingData

## Recording start time
var recording_start_time: float = 0.0

## Time since last frame
var frame_accumulator: float = 0.0

## Time since the weather was looked at last
var weather_accumulator: float = 0.0

## Player reference
var player: PlayerController

## Camera reference
var drone_camera: DroneCamera

## Weather service reference
var weather_service: WeatherService

## RecordingData.to_save() data to take up when the next run starts (Main
## sets it when a run that was set aside is picked up again)
var pending_restore: Dictionary = {}


# =============================================================================
# INITIALIZATION
# =============================================================================

func _ready() -> void:
	# After the climber's animation (100): the frame a run begins with would
	# otherwise have the body of the last one
	process_priority = 200
	ServiceLocator.register_service("RecordingService", self)

	ServiceLocator.get_service_async("PlayerController", func(p): player = p)
	ServiceLocator.get_service_async("DroneCamera", func(c): drone_camera = c)
	ServiceLocator.get_service_async("WeatherService", func(w): weather_service = w)

	_connect_events()
	print("[RecordingService] Initialized")


func _connect_events() -> void:
	EventBus.run_started.connect(_on_run_started)
	EventBus.run_ended.connect(_on_run_ended)
	EventBus.run_suspended.connect(_on_run_suspended)

	# Events to record
	EventBus.slide_started.connect(_on_slide_started)
	EventBus.slide_ended.connect(_on_slide_ended)
	EventBus.rope_deployment_started.connect(_on_rope_deployed)
	EventBus.injury_occurred.connect(_on_injury)
	EventBus.fatigue_threshold_crossed.connect(_on_fatigue_threshold)
	EventBus.weather_changed.connect(_on_weather_changed)
	EventBus.fatal_event_started.connect(_on_fatal_event)
	EventBus.decision_recorded.connect(_on_decision_recorded)
	EventBus.incident_recorded.connect(_on_incident_recorded)


# =============================================================================
# UPDATE
# =============================================================================

func _process(delta: float) -> void:
	if not is_recording:
		return
	# Only while the descent is on: the run's clock stands still in the map
	# and in menus, and so does the recording
	if GameStateManager.current_state != GameEnums.GameState.DESCENT:
		return
	# and only once the climber is on the mountain. The state changes a moment
	# before Main places them: until then they are nowhere (a first run) or
	# still where the last run left them.
	if not _climber_is_out():
		return

	weather_accumulator += delta
	if weather_accumulator >= weather_interval:
		weather_accumulator = 0.0
		_record_weather()

	frame_accumulator += delta
	var frame_interval := 1.0 / _frames_a_second()
	if frame_accumulator < frame_interval:
		return
	# One frame a tick at most: after a long tick there is still only the one
	# moment to record
	frame_accumulator = fmod(frame_accumulator, frame_interval)
	if current_recording.frame_count() >= max_frames:
		current_recording.thin_out()
	_record_frame()


## How often the climber is recorded now: on their feet, few frames say it all
## (the replay fills in between them); sliding, riding, falling or at work with
## their hands, every moment counts
func _frames_a_second() -> float:
	if player.smooth_velocity.length() > fast_speed:
		return recording_fps
	var animation := player.get_node_or_null("AnimationController") as PlayerAnimationController
	if animation == null or animation.sense.activity in ON_THEIR_FEET:
		return foot_fps
	return recording_fps


## The climber is in the world, to be seen, and being simulated
func _climber_is_out() -> bool:
	return is_instance_valid(player) and player.is_inside_tree() and player.visible \
		and player.process_mode != Node.PROCESS_MODE_DISABLED


## The time on the run's clock (seconds played)
func _now() -> float:
	var run := GameStateManager.current_run
	return run.real_time_elapsed if run != null else 0.0


## Who moves with the physics ticks is, in any picture, where the last tick left
## them: some time ago, now less, now more. Kept with the time of the picture, a
## steady run would be a jerky one in the replay.
func _time_of_last_tick() -> float:
	var ago := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0) * get_physics_process_delta_time()
	var earliest := current_recording.start_time if current_recording.frame_count() == 0 else current_recording.last_time() + 0.001
	return maxf(_now() - ago, earliest)


func _record_frame() -> void:
	var frame := RecordedFrame.new()
	frame.timestamp = _time_of_last_tick()

	# Player state
	if is_instance_valid(player) and record_player_state:
		frame.player_position = player.global_position
		frame.player_velocity = player.smooth_velocity
		frame.player_rotation = player.rotation.y
		frame.movement_state = player.current_state
		frame.footwear = int(player.footwear)
		var animation := player.get_node_or_null("AnimationController") as PlayerAnimationController
		if animation != null:
			frame.body = animation.sense.to_record()
			frame.condition = animation.sense.condition_to_record()

	# Camera state: the film crew's drone, as it was looking
	if is_instance_valid(drone_camera) and drone_camera.is_inside_tree() and record_camera_state:
		frame.camera_position = drone_camera.global_position
		frame.camera_rotation = drone_camera.global_rotation
		frame.camera_fov = drone_camera.fov

	current_recording.add_frame(frame)


## The weather, when it is not what it was: hours of the same sky are one entry
func _record_weather() -> void:
	if not is_instance_valid(weather_service) or not record_weather:
		return
	var conditions := weather_service.get_conditions_summary()
	if not current_recording.weather_snapshots.is_empty():
		var last: Dictionary = current_recording.weather_snapshots[-1].get("conditions", {})
		if last.get("weather") == conditions["weather"] and last.get("wind_strength") == conditions["wind_strength"] \
				and absf(float(last.get("wind_speed", INF)) - float(conditions["wind_speed"])) < WIND_CHANGE:
			return
	current_recording.weather_snapshots.append({"timestamp": _now(), "conditions": conditions})


# =============================================================================
# RECORDING CONTROL
# =============================================================================

func start_recording(run_context: RunContext = null) -> void:
	if is_recording:
		return

	is_recording = true
	recording_start_time = Time.get_ticks_msec() / 1000.0
	frame_accumulator = 0.0
	# (the run's first look at the weather is not a second into it)
	weather_accumulator = weather_interval

	# A run picked up again goes on with the recording it was set aside with
	var earlier: RecordingData = RecordingData.from_save(pending_restore) if not pending_restore.is_empty() else null
	pending_restore = {}
	if earlier != null and run_context != null and earlier.run_id == run_context.run_id:
		current_recording = earlier
	else:
		current_recording = RecordingData.new()
		current_recording.start_time = run_context.real_time_elapsed if run_context else 0.0
	current_recording.end_time = current_recording.start_time

	if run_context:
		current_recording.run_id = run_context.run_id
		current_recording.mountain_id = run_context.mountain_id
		if run_context.start_conditions:
			current_recording.metadata["difficulty"] = run_context.start_conditions.get_difficulty_score()
		current_recording.metadata["run_id"] = run_context.run_id
		# What the climber set out with: a run picked up again keeps the first
		if run_context.gear_state != null and not current_recording.metadata.has("gear"):
			current_recording.metadata["gear"] = run_context.gear_state.to_save()

	recording_started.emit()
	print("[RecordingService] Recording started")


func stop_recording() -> void:
	if not is_recording:
		return

	is_recording = false
	current_recording.end_time = maxf(_now(), current_recording.last_time() if current_recording.frame_count() > 0 else current_recording.start_time)

	recording_stopped.emit()
	print("[RecordingService] Recording stopped - %d frames, %d events" % [
		current_recording.frame_count(),
		current_recording.events.size()
	])


func save_recording(path: String = "") -> String:
	if current_recording == null:
		return ""

	if path.is_empty():
		var timestamp := Time.get_datetime_string_from_system().replace(":", "-")
		path = "user://replays/%s_%s.replay" % [
			current_recording.mountain_id,
			timestamp
		]

	# Ensure directory exists
	var dir := DirAccess.open("user://")
	if dir:
		dir.make_dir_recursive("replays")

	# Save as JSON
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(current_recording.to_dict()))
		file.close()
		recording_saved.emit(path)
		print("[RecordingService] Saved to %s" % path)
		return path

	return ""


func load_recording(path: String) -> RecordingData:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null

	var json := JSON.new()
	var error := json.parse(file.get_as_text())
	file.close()

	if error != OK:
		return null

	return RecordingData.from_dict(json.data)


# =============================================================================
# EVENT RECORDING
# =============================================================================

func _record_event(event_type: String, data: Dictionary = {}) -> void:
	if not is_recording:
		return

	var event := RecordedEvent.new()
	event.timestamp = _now()
	event.event_type = event_type
	event.data = data

	current_recording.events.append(event)
	event_recorded.emit(event_type, data)


func _on_run_started(run_context: RunContext) -> void:
	start_recording(run_context)
	_record_event("run_started", {
		"mountain": run_context.mountain_id if run_context else "unknown"
	})


## A run set aside is not a finished recording: stop (Main has already taken
## it, with to_save(), for the save file)
func _on_run_suspended(_run_context: RunContext) -> void:
	stop_recording()


## The recording so far as plain data, for a suspended run's save file
func to_save() -> Dictionary:
	if current_recording == null:
		return {}
	current_recording.end_time = _now()
	return current_recording.to_save()


func _on_run_ended(run_context: RunContext, outcome: GameEnums.ResolutionType) -> void:
	if current_recording == null:
		return
	_record_event("run_ended", {
		"outcome": GameEnums.ResolutionType.keys()[outcome],
		"cause": run_context.end_cause if run_context != null else ""
	})
	current_recording.outcome = outcome
	# The very end, however long ago the last frame was
	if is_recording and _climber_is_out():
		_record_frame()
	stop_recording()
	# (Kept in memory for the replay, and not written to disk)


func _on_slide_started(entry_speed: float, slope_angle: float) -> void:
	_record_event("slide_started", {
		"speed": entry_speed,
		"slope": slope_angle,
		"position": _get_player_position()
	})


func _on_slide_ended(outcome: GameEnums.SlideOutcome, final_speed: float) -> void:
	_record_event("slide_ended", {
		"outcome": GameEnums.SlideOutcome.keys()[outcome],
		"speed": final_speed,
		"position": _get_player_position()
	})


func _on_rope_deployed(anchor_quality: GameEnums.AnchorQuality) -> void:
	_record_event("rope_deployed", {
		"quality": GameEnums.AnchorQuality.keys()[anchor_quality],
		"position": _get_player_position()
	})


func _on_injury(injury: Injury) -> void:
	_record_event("injury", {
		"type": GameEnums.InjuryType.keys()[injury.type],
		"severity": injury.severity,
		"body_part": GameEnums.BodyPart.keys()[injury.location]
	})


func _on_fatigue_threshold(fatigue: float, threshold_name: String) -> void:
	_record_event("fatigue_threshold", {
		"fatigue": fatigue,
		"threshold": threshold_name
	})


func _on_weather_changed(old_weather: GameEnums.WeatherState, new_weather: GameEnums.WeatherState) -> void:
	_record_event("weather_changed", {
		"from": GameEnums.WeatherState.keys()[old_weather],
		"to": GameEnums.WeatherState.keys()[new_weather]
	})


func _on_fatal_event(phase: GameEnums.FatalPhase) -> void:
	_record_event("fatal_event", {
		"phase": GameEnums.FatalPhase.keys()[phase],
		"position": _get_player_position()
	})


func _on_decision_recorded(decision_type: String, context: Dictionary) -> void:
	_record_event("decision", {
		"type": decision_type,
		"context": context
	})


func _on_incident_recorded(incident_type: String, context: Dictionary) -> void:
	_record_event("incident", {
		"type": incident_type,
		"context": context
	})


func _get_player_position() -> Array:
	if player:
		return [player.global_position.x, player.global_position.y, player.global_position.z]
	return [0, 0, 0]


# =============================================================================
# KEY MOMENT DETECTION
# =============================================================================

## Get key moments for highlight generation
func get_key_moments() -> Array[Dictionary]:
	if current_recording == null:
		return []

	var moments: Array[Dictionary] = []

	for event in current_recording.events:
		var importance := 0.0

		match event.event_type:
			"slide_started":
				importance = 0.7
			"slide_ended":
				if event.data.get("outcome") == "TERMINAL_RUNOUT":
					importance = 1.0
				elif event.data.get("outcome") == "TUMBLE_STOP":
					importance = 0.8
				else:
					importance = 0.5
			"rope_deployed":
				importance = 0.6
			"injury":
				importance = 0.7 + event.data.get("severity", 0) * 0.3
			"fatal_event":
				importance = 1.0
			"decision":
				importance = 0.5

		if importance >= 0.5:
			moments.append({
				"timestamp": event.timestamp,
				"type": event.event_type,
				"importance": importance,
				"data": event.data
			})

	# Sort by importance
	moments.sort_custom(func(a, b): return a["importance"] > b["importance"])

	return moments


# =============================================================================
# QUERIES
# =============================================================================

func get_current_recording() -> RecordingData:
	return current_recording


func get_recording_duration() -> float:
	if current_recording == null:
		return 0.0
	return (_now() if is_recording else current_recording.end_time) - current_recording.start_time


func get_frame_count() -> int:
	if current_recording == null:
		return 0
	return current_recording.frame_count()


func get_summary() -> Dictionary:
	return {
		"is_recording": is_recording,
		"duration": get_recording_duration(),
		"frame_count": get_frame_count(),
		"event_count": current_recording.events.size() if current_recording else 0
	}
