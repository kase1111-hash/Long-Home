class_name ForestMap
extends RefCounted
## How dense the trees stand, anywhere on the mountain: a count for every 4 m,
## made once from the places of all trees (TerrainScatter.get_tree_points).
## Dense forest anchors the snowpack: the guidebook and the avalanches ask here,
## so that both speak of the same trees, near the climber and far away.

const STEP := 4.0
## So many trees round a point (weighted, see trees_round) hold the snow
const DENSE := 3.0

var width: int = 0
var depth: int = 0
var origin: Vector2 = Vector2.ZERO
## The places of the trees themselves
var trees: PackedVector2Array = PackedVector2Array()
var _counts: PackedByteArray = PackedByteArray()

static var _last: ForestMap = null
static var _last_key: String = ""


## The forest of the mountain that is loaded (kept until the next one, or a new
## day on it)
static func of(terrain: TerrainService) -> ForestMap:
	var key := "%d:%d" % [terrain.get_instance_id(), terrain.fresh_serial]
	if _last == null or _last_key != key:
		_last = ForestMap.new()
		_last._count(terrain)
		_last_key = key
	return _last


func _count(terrain: TerrainService) -> void:
	var ground := terrain.get_ground_rect()
	origin = ground.position
	width = int(ground.size.x / STEP) + 1
	depth = int(ground.size.y / STEP) + 1
	_counts.resize(width * depth)
	if terrain.scatter == null:
		return
	var west := origin.x - STEP * 0.5
	var north := origin.y - STEP * 0.5
	trees = terrain.scatter.get_tree_points()
	for tree in trees:
		var x := int((tree.x - west) / STEP)
		var z := int((tree.y - north) / STEP)
		if x >= 0 and z >= 0 and x < width and z < depth:
			_counts[z * width + x] = mini(_counts[z * width + x] + 1, 255)


## Trees round a place (column and row): those in its own 4 m, and half of those
## in the eight round it. That is about what stands within 5 m.
func trees_round(x: int, z: int) -> float:
	if x < 1 or z < 1 or x >= width - 1 or z >= depth - 1:
		return 0.0
	var i := z * width + x
	var beside := _counts[i - 1] + _counts[i + 1]
	beside += _counts[i - width - 1] + _counts[i - width] + _counts[i - width + 1]
	beside += _counts[i + width - 1] + _counts[i + width] + _counts[i + width + 1]
	return float(_counts[i]) + 0.5 * float(beside)


## Is a point in dense forest?
func is_dense(p: Vector3) -> bool:
	return trees_round(roundi((p.x - origin.x) / STEP), roundi((p.z - origin.y) / STEP)) >= DENSE
