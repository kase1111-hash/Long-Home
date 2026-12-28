class_name OldGround
extends RefCounted
## A run set aside on ground of another shape, brought over to the ground there
## is now.
##
## The climber stands as far down the new line as they were down the old one
## (as far up, before the summit of a full route), with the body, the pack, the
## clock and the weather they had. What was a place on the old ground is left
## behind: the way come, the plan, the recording, the marks on the glacier, what
## slid and what opened.
##
##   if not terrain.is_same_ground(saved_terrain):
##       EventBus.diegetic_message.emit(OldGround.bring_over(run, world, terrain), 10.0)

# =============================================================================
# CONSTANTS
# =============================================================================

const SAYS := "Saved on the old map. You are as far along on the new one; your path, plan and replay start here."

## Never set down closer than this to base camp or to the summit, on the way to
## them (metres of line): arriving is still to do
const KEEP_FROM_GOAL := 60.0

## What a run notes about itself that is a place on the ground, or drawn from one
const PLACES := ["planned_route", "planned_ascent", "guide_route"]


## The shape of the ground a saved world was on (Main._capture_suspended_run):
## the first when it does not say
static func shape_of(world: Variant) -> int:
	var part: Variant = world
	for key in ["mountain", "terrain", "shape"]:
		if not (part is Dictionary) or not part.has(key):
			return 1
		part = part[key]
	return int(part) if part is int or part is float else 1


## Set a run and the world saved with it (Main._capture_suspended_run) to rights
## on the ground that is loaded. Returns the line that tells the player.
static func bring_over(run: RunContext, world: Dictionary, terrain: TerrainService) -> String:
	var spot := _new_place(run, terrain)
	leave_behind(run)

	# The day's avalanche clocks and dice go on. (Without them the last day's
	# avalanches would run once more, over whoever stands there.)
	var mountain: Variant = world.get("mountain")
	if mountain is Dictionary:
		mountain.erase("terrain")
		mountain.erase("crevasses")
		if mountain.get("avalanches") is Dictionary:
			mountain["avalanches"]["settled"] = []

	var player: Dictionary = world["player"] if world.get("player") is Dictionary else {}
	player["position"] = spot[0] + Vector3.UP * 0.3
	var ahead: Vector3 = spot[1] - spot[0]
	if Vector2(ahead.x, ahead.z).length_squared() > 0.01:
		player["yaw"] = atan2(-ahead.x, -ahead.z)
	world["player"] = player
	run.position = player["position"]
	run.current_elevation = run.position.y
	print("[OldGround] Run %s brought over to %s" % [run.run_id, run.position])
	return SAYS


## Forget all that is a place on ground that is not there any more: the way
## come, what happened where, and the plan. The climber, their pack, the clock
## and the marks the timer has noted stay as they are.
static func leave_behind(run: RunContext) -> void:
	run.path_history = PackedVector3Array()
	run.path_timestamps = PackedFloat64Array()
	run.path_modes = PackedByteArray()
	run.summit_path_index = 0 if run.summit_reached else -1
	run.decisions.clear()
	run.incidents.clear()
	for key in PLACES:
		if run.has_meta(key):
			run.remove_meta(key)


## Where the climber stands on the new ground, and the point of the line they
## have in front of them. Sets the heights the run is measured by.
static func _new_place(run: RunContext, terrain: TerrainService) -> Array[Vector3]:
	var summit := terrain.start_position
	var goal := terrain.goal_position
	var line := terrain.corridor if terrain.corridor.size() >= 2 else PackedVector3Array([summit, goal])
	var climbing := run.is_full_route() and not run.summit_reached
	var share := 0.0
	var top := summit
	var bottom := goal
	if climbing:
		var old_top := _old_summit_height(run)
		if old_top - run.target_elevation > 1.0:
			share = 1.0 - clampf((run.current_elevation - run.target_elevation) / (old_top - run.target_elevation), 0.0, 1.0)
		else:
			share = 1.0
		bottom = HighCamp.place_on(terrain)
		run.high_camp = bottom
		run.start_elevation = bottom.y
		line = HighCamp.climb_along(line, bottom)
		line.reverse()
	else:
		# (from the top, when the save does not know how far they had come)
		share = run.get_descent_progress() if run.start_elevation > run.target_elevation else 0.0
		if run.is_full_route():
			run.high_camp = HighCamp.place_on(terrain)
		run.start_elevation = summit.y
	run.target_elevation = goal.y

	var down := HighCamp.metres_to_height(line, lerpf(top.y, bottom.y, share))
	var whole := HighCamp.metres_to_height(line, -INF)
	if climbing:
		down = maxf(down, minf(KEEP_FROM_GOAL, whole))
	else:
		down = minf(down, maxf(whole - KEEP_FROM_GOAL, 0.0))
	var on_line := HighCamp.point_below(line, down)
	var ahead := HighCamp.point_below(line, down + (-12.0 if climbing else 12.0))
	# (the line itself says nothing about feet: from well above it, so that
	# ground too steep to stand on is never taken for where they were)
	var spot := terrain.find_footing(on_line + Vector3.UP * 50.0)
	terrain.ensure_area(spot)
	spot.y = terrain.get_height_at(spot)
	if climbing and spot.distance_to(ahead) < 1.0:
		ahead = summit
	return [spot, ahead]


## The height of the summit the run was on its way to: the mountain's own, on
## every shape the ground has had
static func _old_summit_height(run: RunContext) -> float:
	var mountains := ServiceLocator.get_service("MountainDatabase") as MountainDatabase
	var mountain: MountainDatabase.MountainData = mountains.get_mountain(run.mountain_id) if mountains != null else null
	return mountain.summit_elevation if mountain != null else 0.0
