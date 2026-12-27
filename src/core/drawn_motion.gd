class_name DrawnMotion
extends RefCounted
## Where things are in the picture, as against where they are.
##
## The climber is moved by physics, 60 times a second. The screen shows as many
## pictures as the machine can make, and there may be none, one or three ticks
## between two of them: shown where physics has them, everything would go in
## jerks. Godot can draw what moves with the ticks between its last two places
## instead (physics/common/physics_interpolation in the project settings), and
## this game has it on. Godot has it for 3D from 4.4 on. Before that all of this
## does nothing, and things are drawn where they are.
##
## Two rules keep it right:
##  - Most of the game stands still, or is moved with the pictures (the camera,
##    the climber's limbs, a replay), and Main takes all of it out. What does
##    move with the ticks says so (moves_with_ticks): the climber, the drone, an
##    avalanche, the instructor.
##  - Whoever puts one of these somewhere at one stroke says that too (jumped):
##    it would be drawn on its way there.
##
## What is drawn along with one of them asks transform_of() where it is drawn.
## Everything else (physics, saving, recording, the systems) goes on asking for
## global_transform, which is where it really is.

## Node.PhysicsInterpolationMode, by number: 4.2 does not know the names
const _WITH_TICKS := 1
const _WITH_PICTURES := 2

const _JUMPED_IN := &"jumped_in_picture"


## Is anything in 3D drawn between two ticks at all?
static func is_on(node: Node3D) -> bool:
	return node.has_method(&"get_global_transform_interpolated") \
		and node.is_inside_tree() and node.get_tree().get(&"physics_interpolation") == true


## This node, and what is below it, is moved in _physics_process
static func moves_with_ticks(node: Node) -> void:
	node.set(&"physics_interpolation_mode", _WITH_TICKS)


## This node, and what is below it, stands still or is moved in _process: it is
## drawn just where it is put
static func moves_with_pictures(node: Node) -> void:
	node.set(&"physics_interpolation_mode", _WITH_PICTURES)


## The node was put where it is now, and did not move there
static func jumped(node: Node3D) -> void:
	if not node.has_method(&"reset_physics_interpolation"):
		return
	node.call(&"reset_physics_interpolation")
	if not Engine.is_in_physics_frame():
		# The engine works out what is drawn where before the first _process, and
		# would name the old place until the next picture
		node.set_meta(_JUMPED_IN, Engine.get_process_frames())


## Where a node is in the picture being made
static func transform_of(node: Node3D) -> Transform3D:
	if not _is_in_between(node) or int(node.get_meta(_JUMPED_IN, -1)) == Engine.get_process_frames():
		return node.global_transform
	return node.call(&"get_global_transform_interpolated")


## How far a node is drawn from the last tick but one to the last (1: just where
## the last left it)
static func between_ticks(node: Node3D) -> float:
	return clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0) if _is_in_between(node) else 1.0


## The next place of a camera that comes after something: from `at` toward `goal`,
## at `rate` (1/s). What it comes after moved by `moved` in these `delta` seconds,
## bit by bit and not at the end of them: this way it is as far behind after a
## long wait for a picture as after a short one, and does not swing to and fro when
## they come unevenly.
static func come_after(at: Vector3, goal: Vector3, moved: Vector3, rate: float, delta: float) -> Vector3:
	if delta <= 0.0 or rate <= 0.0:
		return at
	var behind := moved / (rate * delta)
	return goal - behind + (at - goal + moved + behind) * exp(-rate * delta)


static func _is_in_between(node: Node3D) -> bool:
	return is_on(node) and node.call(&"is_physics_interpolated") and not Engine.is_in_physics_frame()
