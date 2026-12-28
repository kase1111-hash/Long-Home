class_name EasedMotion
extends RefCounted
## Something heavy that comes to rest where it is wanted: it gathers speed, slows
## down again and does not swing past (a critically damped spring).
##
## The step is worked out exactly, so the way it goes does not depend on how many
## pictures or ticks a second there are. Holds up to three numbers at once: a
## place, a speed, or a view's pitch, yaw and roll.

## Where it is, and how fast it is going (per second)
var at: Vector3 = Vector3.ZERO
var speed: Vector3 = Vector3.ZERO


func _init(start: Vector3 = Vector3.ZERO) -> void:
	at = start


## Put it somewhere at one stroke, at rest
func put(where: Vector3) -> void:
	at = where
	speed = Vector3.ZERO


## The next step toward a goal. Nine tenths of the way take 3.9 / rate seconds
func toward(goal: Vector3, rate: float, delta: float) -> Vector3:
	var off := at - goal
	var push := (speed + off * rate) * delta
	var fades := exp(-rate * delta)
	at = goal + (off + push) * fades
	speed = (speed - push * rate) * fades
	return at


## Nowhere to go any more: come to rest softly
func coast(rate: float, delta: float) -> Vector3:
	var fades := exp(-rate * delta)
	if rate > 0.0:
		at += speed * (1.0 - fades) / rate
	speed *= fades
	return at
