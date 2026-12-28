class_name ResolutionScreen
extends Control
## Resolution screen shown at the end of a run
## Displays outcome in a minimal, atmospheric way, then the logbook line:
## the line climbed, its grade, the style and the score (RouteScorer).
## No medals - just clarity

# =============================================================================
# SIGNALS
# =============================================================================

signal continue_pressed()

# =============================================================================
# REFERENCES
# =============================================================================

@onready var outcome_label: Label = $VBoxContainer/OutcomeLabel
@onready var outcome_subtitle: Label = $VBoxContainer/OutcomeSubtitle
@onready var stats_container: VBoxContainer = $VBoxContainer/StatsContainer

## The table of stats inside stats_container (built for each run)
var _stats_grid: GridContainer
@onready var message_label: Label = $VBoxContainer/MessageLabel
@onready var continue_button: Button = $VBoxContainer/ContinueButton

# =============================================================================
# OUTCOME MESSAGES
# =============================================================================

const OUTCOME_TITLES := {
	GameEnums.ResolutionType.CLEAN_RETURN: "You Made It",
	GameEnums.ResolutionType.INJURED_RETURN: "You Made It",
	GameEnums.ResolutionType.FORCED_BIVY: "You Survived",
	GameEnums.ResolutionType.RESCUE: "You Were Found",
	GameEnums.ResolutionType.FATALITY: "You Did Not Return"
}

const OUTCOME_SUBTITLES := {
	GameEnums.ResolutionType.CLEAN_RETURN: "The mountain let you go",
	GameEnums.ResolutionType.INJURED_RETURN: "But not without cost",
	GameEnums.ResolutionType.FORCED_BIVY: "The night was long",
	GameEnums.ResolutionType.RESCUE: "They came for you",
	GameEnums.ResolutionType.FATALITY: ""
}

# =============================================================================
# STATE
# =============================================================================

var run_context: RunContext
var outcome: GameEnums.ResolutionType

# =============================================================================
# LIFECYCLE
# =============================================================================

func _ready() -> void:
	continue_button.pressed.connect(_on_continue_pressed)
	_apply_theme()
	visible = false


func _apply_theme() -> void:
	# Atmospheric, muted styling
	var text_color := Color(0.9, 0.9, 0.92, 1.0)
	var dim_color := Color(0.6, 0.6, 0.65, 0.8)

	outcome_label.add_theme_font_size_override("font_size", 48)
	outcome_label.add_theme_color_override("font_color", text_color)

	outcome_subtitle.add_theme_font_size_override("font_size", 20)
	outcome_subtitle.add_theme_color_override("font_color", dim_color)

	message_label.add_theme_font_size_override("font_size", 16)
	message_label.add_theme_color_override("font_color", dim_color)


# =============================================================================
# PUBLIC API
# =============================================================================

## Show the resolution screen with run results
func show_resolution(context: RunContext, result: GameEnums.ResolutionType) -> void:
	run_context = context
	outcome = result

	# Set outcome text
	outcome_label.text = OUTCOME_TITLES.get(outcome, "The End")
	outcome_subtitle.text = OUTCOME_SUBTITLES.get(outcome, "")
	var home := outcome == GameEnums.ResolutionType.CLEAN_RETURN or outcome == GameEnums.ResolutionType.INJURED_RETURN
	if context != null and context.is_full_route() and home:
		outcome_subtitle.text = "Up and down: the whole mountain" if context.summit_reached else "The summit will wait"

	# Build stats display
	_build_stats()

	# Generate contextual message
	message_label.text = _generate_message()

	# Show with fade
	visible = true
	modulate.a = 0.0
	var tween := create_tween()
	tween.tween_property(self, "modulate:a", 1.0, 1.5).set_ease(Tween.EASE_OUT)


## Hide the resolution screen
func hide_resolution() -> void:
	UIFocus.leave(self)
	var tween := create_tween()
	tween.tween_property(self, "modulate:a", 0.0, 0.5)
	tween.tween_callback(func(): visible = false)


# =============================================================================
# STATS DISPLAY
# =============================================================================

func _build_stats() -> void:
	# Clear existing stats
	for child in stats_container.get_children():
		child.queue_free()

	if run_context == null:
		return

	# One table for all of them, so the captions and the values line up
	_stats_grid = GridContainer.new()
	_stats_grid.name = "StatsGrid"
	_stats_grid.columns = 2
	_stats_grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_stats_grid.add_theme_constant_override("h_separation", 18)
	_stats_grid.add_theme_constant_override("v_separation", 6)
	stats_container.add_child(_stats_grid)

	# Time elapsed
	_add_stat("Time", _format_time(run_context.game_time_elapsed))

	# The run timer, for players who have turned it on: the time played, and
	# whether a route brought home was the fastest return on this mountain
	var settings := ServiceLocator.get_service("GameSettings") as GameSettings
	if settings != null and bool(settings.get_value("show_timer")):
		var played := SpeedrunTimer.format_clock(run_context.real_time_elapsed)
		var timer := ServiceLocator.get_service("SpeedrunTimer") as SpeedrunTimer
		var home := run_context.outcome == GameEnums.ResolutionType.CLEAN_RETURN \
			or run_context.outcome == GameEnums.ResolutionType.INJURED_RETURN
		if timer != null and home:
			var best := timer.get_personal_best(run_context.mountain_id, run_context.is_full_route())
			if timer.last_was_best:
				played += "  (your fastest return here)"
			elif best > 0.0:
				played += "  (fastest %s)" % SpeedrunTimer.format_clock(best)
			var old_best := timer.get_old_best(run_context.mountain_id, run_context.is_full_route())
			if old_best > 0.0:
				played += "  (old map %s)" % SpeedrunTimer.format_clock(old_best)
		_add_stat("Played", played)
		# The splits on the way, each against the best run's
		if timer != null:
			for split in timer.get_current_splits():
				_add_stat(split.name, DescentHUD.split_text(split, false))

	# Distance traveled
	_add_stat("Distance", "%.0f m" % run_context.distance_traveled)

	# Elevation descended
	var elevation_change := run_context.get_height_descended()
	_add_stat("Descent", "%.0f m" % elevation_change)

	# Injuries (if any)
	var injury_count := run_context.body_state.injuries.size() if run_context.body_state else 0
	if injury_count > 0:
		_add_stat("Injuries", str(injury_count))

	# Full route: the summit, or the turn back
	if run_context.is_full_route():
		_add_stat("Summit", "Reached" if run_context.summit_reached else "Not reached")

	# The logbook line
	var score := run_context.route_score as RouteScorer.RouteScore
	if score != null:
		_add_stat("Line", score.get_title())
		_add_stat("Style", score.style_label)
		var score_text := "%d pts" % score.total
		if run_context.get_meta("score_is_best", false) and score.total > 0:
			score_text += "  (new best)"
		_add_stat("Score", score_text)


func _add_stat(label_text: String, value_text: String) -> void:
	var label := Label.new()
	label.text = label_text + ":"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.add_theme_color_override("font_color", Color(0.5, 0.5, 0.55, 0.8))

	var value := Label.new()
	value.text = value_text
	value.add_theme_color_override("font_color", Color(0.8, 0.8, 0.82, 1.0))

	_stats_grid.add_child(label)
	_stats_grid.add_child(value)


func _format_time(hours: float) -> String:
	var total_minutes := int(hours * 60)
	var h := total_minutes / 60
	var m := total_minutes % 60
	return "%d:%02d" % [h, m]


# =============================================================================
# MESSAGE GENERATION
# =============================================================================

func _generate_message() -> String:
	if run_context == null:
		return ""

	match outcome:
		GameEnums.ResolutionType.CLEAN_RETURN:
			return _generate_clean_message()
		GameEnums.ResolutionType.INJURED_RETURN:
			return _generate_injured_message()
		GameEnums.ResolutionType.FORCED_BIVY:
			return _generate_bivy_message()
		GameEnums.ResolutionType.RESCUE:
			return _generate_rescue_message()
		GameEnums.ResolutionType.FATALITY:
			return _generate_fatality_message()

	return ""


func _generate_clean_message() -> String:
	var messages := [
		"Good decisions compound.",
		"You read the mountain well.",
		"Patience is its own reward.",
		"The margin was earned."
	]
	return messages[randi() % messages.size()]


func _generate_injured_message() -> String:
	var fatigue := run_context.body_state.fatigue if run_context.body_state else 0.0

	if fatigue > 0.8:
		return "You pushed too hard."
	elif run_context.incidents.size() > 3:
		return "Small mistakes add up."
	else:
		return "You made it. That's what matters."


func _generate_bivy_message() -> String:
	return "Sometimes survival is the victory."


func _generate_rescue_message() -> String:
	return "They found you in time."


func _generate_fatality_message() -> String:
	# Check what caused the fatality
	var fatal_incident := run_context.get_fatal_incident()
	if fatal_incident.is_empty():
		return ""

	match fatal_incident.get("type", ""):
		"terminal_slide":
			return "The slope did not forgive."
		"fatal_fall":
			return "Gravity is patient."
		"exposure_death":
			return "The cold takes its time."
		_:
			return "The mountain keeps its own."


# =============================================================================
# INPUT HANDLERS
# =============================================================================

func _on_continue_pressed() -> void:
	continue_pressed.emit()
	# Transition to post-game analysis
	GameStateManager.transition_to(GameEnums.GameState.POST_GAME)
