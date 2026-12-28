class_name MountainRockwork
extends RefCounted
## What those who put rock and drifts on a mountain have in common: the sheet they
## work on (MountainGround), and what they ask of it.

const Landform := ProceduralMountainGenerator.Landform

## Bareness of ground that stands out in the wind though snow lies on it
const WINDSWEPT := 0.05
## Clear of the summit and of base camp (radius, and the blend beyond it)
const SUMMIT_CLEAR := 20.0
const CAMP_CLEAR := 26.0
const PLATEAU_FADE := 10.0
## Clear of the ice: moraines reach this far from its edge (metres)
const ICE_CLEAR := 12.0
const ICE_FADE := 5.0
## The way down is worked on in pieces of this length (metres)
const PIECE := 64.0

var ground: MountainGround
var plan: MountainPlan
var ice: MountainIce

## The arrays of the sheet, as MountainGround has them
var columns: int = 0
var rows: int = 0
var cell: float = 2.0
var corner: Vector2 = Vector2.ZERO
var heights: PackedFloat32Array
var route: PackedFloat32Array
var free: PackedFloat32Array
var rock: PackedFloat32Array
var soft: PackedFloat32Array
var bareness: PackedFloat32Array
var rubble: PackedFloat32Array
var outline: FastNoiseLite
var facets: FastNoiseLite

var _rng: RandomNumberGenerator
var _at: int = 0


## Take up the sheet. Its heights and distances must be there
func take_up(sheet: MountainGround, glacier: MountainIce, seed_value: int) -> void:
	ground = sheet
	plan = sheet.plan
	ice = glacier
	columns = ground.width
	rows = ground.depth
	cell = ground.cell
	corner = ground.corner
	heights = ground.heights
	route = ground.line_distance
	free = ground.free
	rock = ground.rock
	soft = ground.soft
	bareness = ground.bareness
	rubble = ground.rubble
	outline = ground.outline
	facets = ground.facets
	_rng = RandomNumberGenerator.new()
	_rng.seed = seed_value
	_at = 0


## How many pieces of PIECE metres the way down has
func pieces() -> int:
	return int(ceil(plan.length / PIECE))


## A point beside the line: so far down the mountain, so far off to one side
func beside_line(s: float, side: float, off: float) -> Vector2:
	var at := clampf(s, 0.0, plan.length)
	return plan.line_point(at) + across_line(at) * side * off


## Square to the line at s, towards +v
func across_line(s: float) -> Vector2:
	var along := plan.line_direction(s)
	return Vector2(along.y, -along.x)


## Metres across the mountain to the line, however far that is
func far_from_line(p: Vector2) -> float:
	return absf(p.x - plan.line_v[clampi(int(p.y), 0, plan.line_v.size() - 1)])


## The column of samples nearest to v
func _column(v: float) -> int:
	return clampi(roundi((v - corner.x) / cell), 0, columns - 1)


## Rock or stones show here, or will when the landforms are raised
func is_covered(index: int) -> bool:
	return bareness[index] >= 0.45 or rubble[index] >= 0.45 or rock[index] > 0.3


## Too steep for snow to stay (about 44 degrees)
func is_steep(index: int) -> bool:
	var gx := heights[index + 1] - heights[index - 1]
	var gz := heights[index + columns] - heights[index - columns]
	var limit := 2.0 * cell * 0.96
	return gx * gx + gz * gz > limit * limit


## Off the ice and its moraines with reach metres to spare
func is_off_the_ice(p: Vector2, reach: float) -> bool:
	return ice.part == null or ice.distance(p) > ICE_CLEAR + reach


static func _zeros(count: int) -> PackedFloat32Array:
	return MountainGround.filled(count, 0.0)
