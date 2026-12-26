class_name ClimberActivity
extends RefCounted
## One thing a climber can be doing, as movement: writes the pose of every frame
## while it lasts. PlayerAnimationController picks the activity ClimberSense
## reports, and eases from whatever was shown before into it.
##
## What every activity keeps to:
## - The pose is written in the model's space (ClimberPose: metres, facing -z).
##   The climber's node only ever moves and turns about the vertical, so lying,
##   leaning and rolling over are all in the pose: `figure` turns the lot.
## - What touches the mountain stays where it touched it. Keep such places in
##   the world (`sense.to_world`, `sense.to_model`), find the ground with
##   `sense.ground_at`, and lower the hips until both feet reach
##   (`model.rig.reachable_hips`).
## - Everything follows from ClimberSense: no reading of input, no random numbers
##   but `wander` and sines of `sense.clock`, so that a replay, which knows no more
##   than the record, looks like the run did.
## - `sense.delta` is 0 while a replay is paused, and can be 0.13 s on a slow
##   machine: ease with 1 - exp(-delta * rate), never with delta * rate.
## - `sense.jumped` means nothing carries over: be in the pose at once.


## The climber being moved: for its rig's measures, and for hanging something of
## one's own in the world (a rope)
var model: ClimberModel

## Call with a side (ClimberPose.LEFT or RIGHT) when a foot comes down: this is
## what is heard, and throws up snow
var planted: Callable


## Once, before anything else
func setup(climber: ClimberModel, on_planted: Callable) -> void:
	model = climber
	planted = on_planted


## The activity begins (or begins again after a jump). `shown` is the pose the
## climber is in: a starting point for what should carry on from there.
func enter(_sense: ClimberSense, _shown: ClimberPose) -> void:
	pass


## The pose of this frame. `out` starts out standing up, arms hanging.
func pose(_sense: ClimberSense, _out: ClimberPose) -> void:
	pass


## Something else begins
func leave() -> void:
	pass


## Seconds over which the last activity's pose turns into this one's
func ease_in(_sense: ClimberSense, _before: ClimberSense.Activity) -> float:
	return 0.28


# =============================================================================
# SHARED BY MANY
# =============================================================================

## 0 at `a`, 1 at `b`, smoothly
static func ramp(a: float, b: float, x: float) -> float:
	var t := clampf((x - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## A slow wandering between -1 and 1, different for every `seed_value`
static func wander(clock: float, seed_value: float) -> float:
	return 0.5 * sin(clock * 0.83 + seed_value * 7.1) + 0.3 * sin(clock * 1.71 + seed_value * 3.7) \
			+ 0.2 * sin(clock * 2.93 + seed_value * 1.3)
