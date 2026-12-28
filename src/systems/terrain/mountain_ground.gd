class_name MountainGround
extends RefCounted
## The ground of a mountain while it is built: one array of samples for the
## heights and one for everything else that is known about a sample, shared by
## those who lay the face, the line, the ice and the rock.
##
## It lies in the mountain's own frame (see MountainPlan): a point is
## Vector2(v, s), columns run across and rows down from behind the summit.

## No height, no place (line_distance starts here)
const FAR := ProceduralMountainGenerator.LINE_DISTANCE_MAX

var plan: MountainPlan
var width: int = 0
var depth: int = 0
var cell: float = 2.0
## Where sample 0 lies (v, s)
var corner: Vector2 = Vector2.ZERO
## Height of the summit, of base camp, and the lowest sample there is
var top: float = 0.0
var base: float = 0.0
var lowest: float = INF
## Below this elevation the snow gives way to rock and scree
var snow_line: float = 0.0
## Base camp and the summit (v, s)
var summit: Vector2 = Vector2.ZERO
var camp: Vector2 = Vector2.ZERO

var heights: PackedFloat32Array = PackedFloat32Array()
## Metres to the line that is sure to go, up to FAR
var line_distance: PackedFloat32Array = PackedFloat32Array()
## How much of a landform a sample may take (0: it must stay as it is, 1: all)
var free: PackedFloat32Array = PackedFloat32Array()
## What the landforms add: rock above the face, and snow heaped up or cut away
var rock: PackedFloat32Array = PackedFloat32Array()
var soft: PackedFloat32Array = PackedFloat32Array()
## See ProceduralMountainGenerator.Result
var bareness: PackedFloat32Array = PackedFloat32Array()
var rubble: PackedFloat32Array = PackedFloat32Array()
var cover: PackedByteArray = PackedByteArray()

## Outline and surface of rock
var outline: FastNoiseLite
var facets: FastNoiseLite
## Which parts of the face are rocky and which are open snow
var rocky: FastNoiseLite


func setup(layout: MountainPlan, columns: int, rows: int, cell_size: float, seed_value: int) -> void:
	plan = layout
	width = columns
	depth = rows
	cell = cell_size
	corner = Vector2(-0.5 * float(columns - 1) * cell, -MountainPlan.BEHIND)
	summit = plan.line_point(0.0)
	camp = plan.line_point(plan.length)
	var count := width * depth
	line_distance = filled(count, FAR)
	free = filled(count, 1.0)
	rock = filled(count, 0.0)
	soft = filled(count, 0.0)
	bareness = filled(count, 0.0)
	rubble = filled(count, 0.0)
	cover.resize(count)
	cover.fill(0)
	outline = noise(seed_value + 505, 17.0, 2)
	facets = noise(seed_value + 606, 6.5, 0)
	facets.noise_type = FastNoiseLite.TYPE_SIMPLEX
	rocky = noise(seed_value + 707, 150.0, 0)


## Smooth noise with bumps so many metres long (octaves 0: one layer)
static func noise(seed_value: int, wave: float, octaves: int) -> FastNoiseLite:
	var out := FastNoiseLite.new()
	out.seed = seed_value
	out.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	out.fractal_type = FastNoiseLite.FRACTAL_NONE
	if octaves > 0:
		out.fractal_type = FastNoiseLite.FRACTAL_FBM
		out.fractal_octaves = octaves
		out.fractal_gain = 0.45
	out.frequency = 1.0 / wave
	return out


static func filled(count: int, value: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(count)
	out.fill(value)
	return out


## Index of the sample nearest a point, -1 at the edge and beyond it
func index_at(p: Vector2) -> int:
	var x := roundi((p.x - corner.x) / cell)
	var z := roundi((p.y - corner.y) / cell)
	if x < 1 or z < 1 or x >= width - 1 or z >= depth - 1:
		return -1
	return z * width + x


func point_of(index: int) -> Vector2:
	return corner + Vector2(index % width, index / width) * cell


## Nearest sample of one of the arrays to a point (0 beyond the edge)
func sample(values: PackedFloat32Array, p: Vector2) -> float:
	var x := roundi((p.x - corner.x) / cell)
	var z := roundi((p.y - corner.y) / cell)
	if x < 0 or z < 0 or x >= width or z >= depth:
		return 0.0
	return values[z * width + x]


## Height at a point between the samples
func height_at(p: Vector2) -> float:
	var fx := clampf((p.x - corner.x) / cell, 0.0, float(width - 1))
	var fz := clampf((p.y - corner.y) / cell, 0.0, float(depth - 1))
	var x := mini(int(fx), width - 2)
	var z := mini(int(fz), depth - 2)
	fx -= float(x)
	fz -= float(z)
	var i := z * width + x
	return lerpf(lerpf(heights[i], heights[i + 1], fx), lerpf(heights[i + width], heights[i + width + 1], fx), fz)


## Straight down the mountain at a point, taken over a wide enough stretch that
## a hollow in the snow does not turn it
func fall_line(p: Vector2) -> Vector2:
	var reach := 18.0
	var down := Vector2(
		height_at(p - Vector2(reach, 0.0)) - height_at(p + Vector2(reach, 0.0)),
		height_at(p - Vector2(0.0, reach)) - height_at(p + Vector2(0.0, reach)))
	if down.length() < 1.0:
		return Vector2.DOWN
	return down.normalized()


## Steepness of the ground, taken over eight metres (rise over run)
func grade(p: Vector2) -> float:
	return Vector2(
		sample(heights, p + Vector2(4.0, 0.0)) - sample(heights, p - Vector2(4.0, 0.0)),
		sample(heights, p + Vector2(0.0, 4.0)) - sample(heights, p - Vector2(0.0, 4.0))).length() / 8.0


## How far a place stands out over the ground round it (metres)
func exposure(p: Vector2) -> float:
	var sum := sample(heights, p + Vector2(7.0, 0.0)) + sample(heights, p - Vector2(7.0, 0.0))
	sum += sample(heights, p + Vector2(0.0, 7.0)) + sample(heights, p - Vector2(0.0, 7.0))
	return sample(heights, p) - 0.25 * sum


## A smaller grid of samples blown up to a larger one, with nothing to be seen
## of its own grid. times: samples of the large one to each of the small one;
## sample i of the small one lies in the middle of its own. (Not with
## INTERPOLATE_CUBIC, which Godot 4.2 lays half a sample beside where later
## versions do: a mountain has to be the same in all of them.)
static func enlarge(small: PackedFloat32Array, columns: int, times: int) -> Image:
	var rows := small.size() / columns
	var image := Image.create_from_data(columns, rows, false, Image.FORMAT_RF, small.to_byte_array())
	image.resize(columns * times, rows * times, Image.INTERPOLATE_LANCZOS)
	return image
