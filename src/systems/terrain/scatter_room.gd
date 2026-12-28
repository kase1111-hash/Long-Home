class_name ScatterRoom
extends RefCounted
## Who stands where, seen from above: circles on a grid of squares, to answer
## whether there is room for one more. TerrainScatter keeps the trunks and the
## big blocks of a whole mountain in one, and whatever else has a collider in one
## for each chunk (ScatterChunk).
##
## A circle is entered in every square it touches, so that a question looks at
## the squares under the circle asked about and no others.

const NONE := -1

var _corner: Vector2 = Vector2.ZERO
var _step: float = 8.0
var _wide: int = 0
var _deep: int = 0
## First entry of each square, then chained
var _first: PackedInt32Array = PackedInt32Array()
var _next: PackedInt32Array = PackedInt32Array()
## Which circle an entry is about
var _circle: PackedInt32Array = PackedInt32Array()

## Middle (x, z) and radius of each circle, the room it wants round itself, and
## the heap it belongs to (0 = none)
var _circles: PackedVector3Array = PackedVector3Array()
var _wants: PackedFloat32Array = PackedFloat32Array()
var _heaps: PackedInt32Array = PackedInt32Array()


func _init(corner: Vector2, extent: Vector2, step: float) -> void:
	_corner = corner
	_step = step
	_wide = maxi(ceili(extent.x / step), 1)
	_deep = maxi(ceili(extent.y / step), 1)
	_first.resize(_wide * _deep)
	_first.fill(NONE)


## wants: metres that whatever has a collider is to keep from its edge, where
## that is more than the other wants itself
func add(p: Vector2, radius: float, wants: float = 0.0, heap: int = 0) -> void:
	var number := _circles.size()
	_circles.append(Vector3(p.x, p.y, radius))
	_wants.append(wants)
	_heaps.append(heap)
	var at := (p - _corner) / _step
	var reach := radius / _step
	for z in range(maxi(floori(at.y - reach), 0), mini(floori(at.y + reach), _deep - 1) + 1):
		for x in range(maxi(floori(at.x - reach), 0), mini(floori(at.x + reach), _wide - 1) + 1):
			_circle.append(number)
			_next.append(_first[z * _wide + x])
			_first[z * _wide + x] = _circle.size() - 1


## Is there room for a circle that keeps gap from the edge of every other? (A
## thing without a collider, of radius 0, only keeps out of them.) Pieces of the
## same heap may lean against one another.
func has_room(p: Vector2, radius: float, gap: float, heap: int = 0) -> bool:
	var at := (p - _corner) / _step
	var reach := (radius + maxf(gap, TerrainScatter.SERAC_GAP if radius > 0.0 else 0.0)) / _step
	for z in range(maxi(floori(at.y - reach), 0), mini(floori(at.y + reach), _deep - 1) + 1):
		for x in range(maxi(floori(at.x - reach), 0), mini(floori(at.x + reach), _wide - 1) + 1):
			var entry := _first[z * _wide + x]
			while entry != NONE:
				var number := _circle[entry]
				var other := _circles[number]
				var needed := other.z
				if heap != 0 and _heaps[number] == heap:
					needed = (needed + radius) * 0.8
				else:
					needed += radius + (maxf(gap, _wants[number]) if radius > 0.0 else gap)
				var dx := other.x - p.x
				var dz := other.y - p.y
				if dx * dx + dz * dz < needed * needed:
					return false
				entry = _next[entry]
	return true
