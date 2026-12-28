class_name CliffDistanceField
extends RefCounted
## Two-pass chamfer distance transform over a grid of cliff flags.
## O(cells) instead of O(cells x cliff cells). Instead of propagating a
## distance alone, it propagates the index of the nearest cliff cell, so the
## caller can derive both the Euclidean distance and the direction to the
## nearest cliff from the result.
##
## The work can stop after any row and go on later: begin(), add_cliff() for
## every cliff, step() until it says done, then nearest_to().

## Marker for "no cliff anywhere on the grid"
const NO_CLIFF := -1

## Chamfer weight for diagonal steps (in cell units)
const DIAGONAL_COST := 1.41421356

const FAR := 1.0e9

var width: int = 0
var depth: int = 0

## Steps to the nearest cliff cell and which one it is, with a border of one cell
## round the grid that no cliff comes near: so no cell has to ask for the edge
var _away: PackedFloat32Array = PackedFloat32Array()
var _nearest: PackedInt32Array = PackedInt32Array()
var _stride: int = 0
var _first_row: int = 0
## Next row; the way back north begins below the last one
var _row: int = 0
var _going_back: bool = false


## All in one go: the nearest cliff cell (z * width + x) of every cell of a grid,
## NO_CLIFF everywhere when it has none. cliff_mask[z * width + x] != 0 marks a
## cliff cell.
static func compute_nearest(new_width: int, new_depth: int, cliff_mask: PackedByteArray) -> PackedInt32Array:
	var field := CliffDistanceField.new()
	field.begin(new_width, new_depth)
	for i in range(new_width * new_depth):
		if cliff_mask[i] != 0:
			field.add_cliff(i % new_width, i / new_width)
	field.step(1 << 62)
	var nearest := PackedInt32Array()
	for z in range(new_depth):
		for x in range(new_width):
			nearest.append(field.nearest_to(x, z))
	return nearest


## Start on a grid of width x depth cells without any cliff
func begin(new_width: int, new_depth: int) -> void:
	width = new_width
	depth = new_depth
	_stride = width + 2
	var count := _stride * (depth + 2)
	_away.resize(count)
	_away.fill(FAR)
	_nearest.resize(count)
	_nearest.fill(NO_CLIFF)
	_first_row = depth
	_going_back = false


## (before the first step)
func add_cliff(x: int, z: int) -> void:
	var i := (z + 1) * _stride + x + 1
	_away[i] = 0.0
	_nearest[i] = z * width + x
	if z < _first_row:
		_first_row = z
		_row = z


func has_cliffs() -> bool:
	return _first_row < depth


## Go on until this time (Time.get_ticks_usec). True when every cell knows its
## nearest cliff.
func step(until_usec: int) -> bool:
	if not has_cliffs():
		return true
	# From the north-western corner, looking west, north, north-west and north-east
	while not _going_back:
		if _row >= depth:
			_going_back = true
			_row = depth - 1
			break
		_sweep(range((_row + 1) * _stride + 1, (_row + 1) * _stride + 1 + width), -1)
		_row += 1
		if Time.get_ticks_usec() >= until_usec:
			return false
	# And back, looking east, south, south-east and south-west
	while _row >= 0:
		_sweep(range((_row + 1) * _stride + width, (_row + 1) * _stride, -1), 1)
		_row -= 1
		if Time.get_ticks_usec() >= until_usec and _row >= 0:
			return false
	return true


func _sweep(row: Array, side: int) -> void:
	var away := _away
	var nearest := _nearest
	var beyond := side * _stride
	for i: int in row:
		var best := away[i]
		if best == 0.0:
			continue
		var source := i
		var d := away[i + side] + 1.0
		if d < best:
			best = d
			source = i + side
		d = away[i + beyond] + 1.0
		if d < best:
			best = d
			source = i + beyond
		d = away[i + beyond + side] + DIAGONAL_COST
		if d < best:
			best = d
			source = i + beyond + side
		d = away[i + beyond - side] + DIAGONAL_COST
		if d < best:
			best = d
			source = i + beyond - side
		if source != i:
			away[i] = best
			nearest[i] = nearest[source]


## The nearest cliff cell (z * width + x), or NO_CLIFF
func nearest_to(x: int, z: int) -> int:
	return _nearest[(z + 1) * _stride + x + 1]
