class_name TerrainCell
extends RefCounted
## All that is known about the ground at one vertex, put together when somebody
## asks for it (TerrainService.get_cell_at). It is an answer, not the ground
## itself: writing to it changes nothing, and one kept over an avalanche tells of
## the ground from before. Whoever asks thousands of times takes
## TerrainService.read_ground instead.

# =============================================================================
# POSITION & GEOMETRY
# =============================================================================

## World position of this vertex, and its height again
var position: Vector3 = Vector3.ZERO
var elevation: float = 0.0

## Column and row in its chunk
var grid_coords: Vector2i = Vector2i.ZERO

## Slope angle in degrees (0 = flat, 90 = vertical)
var slope_angle: float = 0.0

## Slope direction as normalized vector (downhill direction)
var slope_direction: Vector3 = Vector3.ZERO

## Aspect angle in degrees (0-360, compass direction the slope faces)
## 0 = North, 90 = East, 180 = South, 270 = West
var aspect: float = 0.0

## Surface normal
var normal: Vector3 = Vector3.UP

## How the ground bends (TerrainGrid.curvature), and how much water gathers
## there for it (0 = none, 1 = all that comes by)
var curvature: float = 0.0
var drainage: float = 0.0

# =============================================================================
# WHAT IT IS MADE OF
# =============================================================================

## The surface type, and the friction coefficient on it
var surface_type: GameEnums.SurfaceType = GameEnums.SurfaceType.SNOW_FIRM
var friction: float = 0.5

## On a glacier (ice or snow over ice, crevasses possible)
var is_glacier: bool = false

## Avalanche debris lying here (metres) and the bed a slab slid off
var debris_depth: float = 0.0
var avalanche_bed: bool = false

## How bare the wind keeps this ground: 1 = always clear rock (the crests and
## shoulders of ribs and crags, outcrops, patches blown clear beside the route;
## see ProceduralMountainGenerator), a little = the wind keeps it dry, so that
## no water freezes on it, but snow lies there, 0 = neither. In hundredths.
var bareness: float = 0.0

## Loose stones lying here (0-1): off the rock above, or broken by the frost
## where the wind keeps the snow away
var rubble: float = 0.0

# =============================================================================
# WHAT IT MEANS FOR A CLIMBER
# =============================================================================

## The terrain zone based on slope angle
var terrain_zone: GameEnums.TerrainZone = GameEnums.TerrainZone.WALKABLE

## Is this vertex part of a cliff/vertical face
var is_cliff: bool = false

## Distance to the nearest cliff in metres, and the direction to it. Beyond
## 50 m it only says that none is near (TerrainChunk.CLIFF_REACH)
var distance_to_cliff: float = 1000.0
var cliff_direction: Vector3 = Vector3.ZERO

## Requires rope to safely traverse
var requires_rope: bool = false

## Can initiate a slide here
var is_slideable: bool = false

## Slide risk if sliding through here (0 = safe, 1 = terminal)
var slide_risk: float = 0.0

## Is this a potential exit zone for sliding, and how good a one (0-1)
var is_exit_zone: bool = false
var exit_zone_quality: float = 0.0


# =============================================================================
# INITIALIZATION
# =============================================================================

## A vertex of the grid, given its gradient and curvature (TerrainGrid)
func _init(grid: TerrainGrid, vertex: int, gradient: Vector2, bend: float) -> void:
	position = grid.position_of(vertex)
	elevation = position.y
	grid_coords = Vector2i(vertex % grid.width, vertex / grid.width) % grid.chunk_resolution

	var steepness := gradient.length()
	slope_angle = rad_to_deg(atan(steepness))
	normal = Vector3(-gradient.x, 1.0, -gradient.y).normalized()
	if steepness > 0.001:
		slope_direction = Vector3(-gradient.x, 0.0, -gradient.y) / steepness
		aspect = rad_to_deg(atan2(gradient.x, -gradient.y))
		if aspect < 0.0:
			aspect += 360.0
	curvature = bend
	drainage = clampf(-bend * 10.0, 0.0, 1.0)

	bareness = grid.bareness[vertex] / 100.0
	rubble = grid.rubble[vertex] / 100.0
	debris_depth = grid.debris.get(vertex, 0.0)
	avalanche_bed = grid.beds.has(vertex)
	surface_type = grid.surfaces[vertex] as GameEnums.SurfaceType
	friction = GameEnums.get_surface_friction(surface_type)

	terrain_zone = GameEnums.get_terrain_zone(slope_angle)
	is_cliff = terrain_zone == GameEnums.TerrainZone.CLIFF
	requires_rope = is_cliff or terrain_zone == GameEnums.TerrainZone.RAPPEL_REQUIRED
	is_slideable = GameEnums.is_slideable_terrain(slope_angle) and (
		surface_type <= GameEnums.SurfaceType.SNOW_POWDER or surface_type == GameEnums.SurfaceType.SCREE)


## Where the nearest cliff is, and what follows from that. exit_quality below
## zero: not a place to come to rest
func set_hazards(cliff_distance: float, nearest_cliff: Vector3, exit_quality: float) -> void:
	distance_to_cliff = cliff_distance
	var away := nearest_cliff - position
	cliff_direction = away.normalized() if cliff_distance > 0.001 and cliff_distance < TerrainChunk.NO_CLIFF_DISTANCE else Vector3.ZERO
	is_exit_zone = exit_quality >= 0.0
	exit_zone_quality = maxf(exit_quality, 0.0)
	if is_slideable:
		# Steeper = more risk, and so is a cliff close by
		slide_risk = (slope_angle - GameEnums.SLOPE_THRESHOLDS.slide_min) / 15.0 * 0.3
		if distance_to_cliff < 50.0:
			slide_risk += (1.0 - distance_to_cliff / 50.0) * 0.5
		slide_risk = clampf(slide_risk, 0.0, 1.0)
