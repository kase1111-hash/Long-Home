class_name HighCamp
extends Node3D
## The high camp: where a full route sets out from, and where turning back
## before the summit ends it.
##
## The climb from base camp to here was the days before. It stands on the
## flattest ground about 600 metres of line below the summit; the way down
## goes past it, all the way to base camp.
##
##   HighCamp.place_on(terrain)            where it is on a mountain
##   HighCamp.climb_along(line, camp)      the part of a line above it, going up
##   HighCamp.share_climbed(run, terrain)  how much of the climb is done
##
## A run keeps the place it began from (RunContext.high_camp): snow that slides
## over the camp later does not move it.

# =============================================================================
# CONSTANTS
# =============================================================================

## Metres of line from the summit down to it
const LINE_BELOW_SUMMIT := 600.0

## How far from there it is looked for, along the line and to either side (m)
const LOOK_ALONG := 160.0
const LOOK_ASIDE := 24.0
const LOOK_STEP := 4.0

## Metres of flat ground a camp wants on every side of it
const PAD_RADIUS := 5.0

## What it is worth to be nearer: degrees of slope a metre along the line, and
## a metre off it, count for
const COST_ALONG := 0.03
const COST_ASIDE := 0.06

## Steeper than this is no place for a tent (degrees), and closer to an edge
## than this neither (m)
const MAX_SLOPE := 22.0
const MIN_CLIFF_DISTANCE := 20.0

## The camp ends here, as far as coming back to it goes (m)
const RADIUS := 12.0

## The climber starts this far from its middle, on the way up (m)
const START_OFFSET := 6.0

const TENT_COLOR := Color(0.95, 0.62, 0.12)
const SNOW_COLOR := Color(0.93, 0.95, 0.98)
const PACK_COLOR := Color(0.2, 0.3, 0.42)

## The last place worked out, and for which mountain (as it was loaded)
static var _place := Vector3.ZERO
static var _place_key := ""


# =============================================================================
# WHERE IT IS
# =============================================================================

## Where the high camp stands on the mountain that is loaded, on the ground.
## Base camp when the mountain has no line to look along.
static func place_on(terrain: TerrainService) -> Vector3:
	if terrain == null or not terrain.is_loaded():
		return Vector3.ZERO
	if terrain.corridor.size() < 2:
		return terrain.goal_position
	var key := "%d:%s:%d" % [terrain.get_instance_id(), terrain.current_mountain, terrain.fresh_serial]
	if key != _place_key:
		_place = _look_for_it(terrain)
		_place_key = key
	return _place


static func _look_for_it(terrain: TerrainService) -> Vector3:
	var best := _best_place(terrain)
	# (Small boulders are known only where the ground has its detail: where one turns
	# up in the camp, the next best place is looked at)
	while best != Vector3.INF:
		terrain.look_closely(best, PAD_RADIUS)
		if _is_free(terrain, best):
			break
		best = _best_place(terrain)
	if best == Vector3.INF:
		# Nowhere flat: on the line itself, where someone can stand
		best = terrain.find_footing(point_below(terrain.corridor, LINE_BELOW_SUMMIT))
	best.y = terrain.get_height_at(best)
	return best


## The best place there is, as far as is known (Vector3.INF: none)
static func _best_place(terrain: TerrainService) -> Vector3:
	var line := terrain.corridor
	var best := Vector3.INF
	var least := INF
	var walked := 0.0
	var looked_at := -LOOK_STEP
	for i in range(1, line.size()):
		walked += line[i - 1].distance_to(line[i])
		if walked < LINE_BELOW_SUMMIT - LOOK_ALONG or walked - looked_at < LOOK_STEP:
			continue
		if walked > LINE_BELOW_SUMMIT + LOOK_ALONG:
			break
		looked_at = walked
		var along := Vector3(line[i].x - line[i - 1].x, 0.0, line[i].z - line[i - 1].z).normalized()
		var side := Vector3(-along.z, 0.0, along.x)
		for step in range(-int(LOOK_ASIDE / LOOK_STEP), int(LOOK_ASIDE / LOOK_STEP) + 1):
			var aside := step * LOOK_STEP
			var cost := absf(walked - LINE_BELOW_SUMMIT) * COST_ALONG + absf(aside) * COST_ASIDE
			if cost >= least:
				continue
			var at := line[i] + side * aside
			var steepness := _slope_of_pad(terrain, at)
			if steepness > MAX_SLOPE or cost + steepness >= least or not _is_free(terrain, at):
				continue
			least = cost + steepness
			best = at
	return best


## The steepest way across a camp's ground, over its whole width (degrees; more
## than MAX_SLOPE where some of it is off the mountain)
static func _slope_of_pad(terrain: TerrainService, at: Vector3) -> float:
	var steepest := 0.0
	var middle := terrain.get_height_at(at)
	for i in range(4):
		var out := Vector3.FORWARD.rotated(Vector3.UP, i * PI / 4.0) * PAD_RADIUS
		if not terrain.has_terrain_at(at + out) or not terrain.has_terrain_at(at - out):
			return INF
		var a := terrain.get_height_at(at + out)
		var b := terrain.get_height_at(at - out)
		# (a hump or a hollow is not flat either)
		var rise := maxf(absf(a - b) * 0.5, maxf(absf(a - middle), absf(b - middle)))
		steepest = maxf(steepest, rad_to_deg(atan(rise / PAD_RADIUS)))
	return steepest


## Nothing in the way of a tent: no ice with holes in it, no edge near, no
## boulder or tree to walk into
static func _is_free(terrain: TerrainService, at: Vector3) -> bool:
	var cell := terrain.get_cell_at(at)
	if cell == null or cell.is_glacier or cell.requires_rope or cell.distance_to_cliff < MIN_CLIFF_DISTANCE:
		return false
	if terrain.scatter != null:
		for object in terrain.scatter.get_objects_near(at, PAD_RADIUS):
			if object.collider_radius > 0.0:
				return false
	return true


# =============================================================================
# PLACES ON A LINE
# =============================================================================

## The point so many metres down a line from its first point
static func point_below(line: PackedVector3Array, metres: float) -> Vector3:
	var left := metres
	for i in range(1, line.size()):
		var length := line[i - 1].distance_to(line[i])
		if length >= left:
			return line[i - 1].lerp(line[i], left / maxf(length, 0.001))
		left -= length
	return line[-1]


## Metres down a line from its first point to where it is first at this height
## (all of it when it never is)
static func metres_to_height(line: PackedVector3Array, height: float) -> float:
	var metres := 0.0
	for i in range(1, line.size()):
		var length := line[i - 1].distance_to(line[i])
		if line[i].y <= height:
			var drop := line[i - 1].y - line[i].y
			return metres + length * clampf((line[i - 1].y - height) / maxf(drop, 0.001), 0.0, 1.0)
		metres += length
	return metres


## The part of a line (summit to base camp) that a climb from the high camp
## uses, on the way up: from the point beside the camp, or the first above it,
## to the summit
static func climb_along(line: PackedVector3Array, camp: Vector3) -> PackedVector3Array:
	var beside := 0
	var nearest := INF
	for i in range(line.size()):
		var away := Vector2(line[i].x - camp.x, line[i].z - camp.z).length_squared()
		if away < nearest:
			nearest = away
			beside = i
	while beside > 0 and line[beside].y < camp.y:
		beside -= 1
	var climb := line.slice(0, beside + 1)
	climb.reverse()
	return climb


## Full route, on the way up: the share of the climb done, 0 at the high camp
## and 1 on the summit
static func share_climbed(run: RunContext, terrain: TerrainService) -> float:
	var bottom := run.start_elevation
	var top := terrain.start_position.y
	# (the run has no heights before the climber is set down)
	if bottom <= 0.0 or top - bottom < 1.0:
		return 0.0
	return clampf((run.current_elevation - bottom) / (top - bottom), 0.0, 1.0)


# =============================================================================
# THE CAMP ITSELF (primitives only)
# =============================================================================

func _ready() -> void:
	name = "HighCamp"
	var terrain := ServiceLocator.get_service("TerrainService") as TerrainService
	var highest := 0.0
	var lowest := 0.0
	if terrain != null:
		for i in range(8):
			var ground := terrain.get_height_at(global_position + Vector3.FORWARD.rotated(Vector3.UP, i * PI / 4.0) * 2.4)
			highest = maxf(highest, ground - global_position.y)
			lowest = minf(lowest, ground - global_position.y)

	# A platform stamped in the snow, level whatever the slope does: dug in on
	# the side of the mountain, banked up on the other
	var top := highest * 0.5 + 0.04
	var platform := MeshInstance3D.new()
	platform.name = "Platform"
	var disc := CylinderMesh.new()
	disc.top_radius = 2.2
	disc.height = top - lowest + 0.3
	disc.bottom_radius = disc.top_radius + disc.height * 1.4
	disc.radial_segments = 28
	disc.rings = 1
	disc.material = DescentGoal.make_material(SNOW_COLOR, 0.95)
	platform.mesh = disc
	platform.position.y = top - disc.height * 0.5
	add_child(platform)

	var tent := DescentGoal.make_tent(2.6, 1.9, 1.35, TENT_COLOR)
	tent.position.y = top
	add_child(tent)
	var pack := DescentGoal.make_box(Vector3(0.42, 0.62, 0.34), PACK_COLOR)
	pack.position = Vector3(1.35, top + 0.29, -1.0)
	pack.rotation.y = 0.5
	add_child(pack)
	print("[HighCamp] At %s" % global_position)


## Horizontal distance from a place to the middle of a camp
static func distance_from(camp: Vector3, place: Vector3) -> float:
	return Vector2(place.x - camp.x, place.z - camp.z).length()
