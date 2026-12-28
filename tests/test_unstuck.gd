extends SceneTree
## Whoever ends up behind a boulder, a tree or a log gets away from it again, on
## boots, crampons, skis and on a snowboard:
##   1. set down against the uphill side of things, beside them and in the gap
##      between two, one of the keys a player tries leads away
##   2. the same where a slide or a run on skis has ended against them. The body
##      then lies neither in the rock nor under the ground, and is not moved to
##      its place in one jump
##   3. W climbs on skis and on a board, slower the steeper, slower than one walks,
##      and it tires; a face too steep for it stays closed. They turn on the spot
##   4. nobody goes from one state into another and back without moving: held by
##      a rock on scree, or on rock as steep as a wall
##   5. a body that was pressed through the ground comes up again
##   6. on the edge of a rock, neither on it nor off it, one gets off it, and what a
##      corner of it holds up does not count as falling
##   7. a broken leg makes everybody slow, but does not nail them to a slope
##   8. whoever climbs on steep ground is not held by the corner of a rock at their
##      feet: every way but the one into the rock leads on
##
##   godot --headless --audio-driver Dummy --path . -s res://tests/test_unstuck.gd
##
## The ticks of the climber are called from here, thousands in one frame, so ten
## seconds of pushing take a few hundredths of one. Nothing else moves meanwhile.
## Every trial seeds the RNG. Reaches the project's classes dynamically (see
## smoke_goal.gd).

const MOUNTAINS: Array[String] = ["knife_edge", "north_face"]
const TICK := 1.0 / 60.0
## Away is this far from where they started (metres), in this time (seconds)
const AWAY := 2.0
const PATIENCE := 12.0
## Things, and pairs of them, looked at on each mountain; crashes on each
const THINGS := 10
const PAIRS := 6
const CRASHES := 10
## Low rocks somebody is set down on, and on how many sides of each
const LOW_ROCKS := 12
const SIDES := 4
## Rocks on steep ground somebody climbs past, on six sides and in eight directions,
## and the share of these tries that may come to nothing
const STEEP_ROCKS := 14
const IN_VAIN := 0.005
## Where on the way down things and open snow are looked for (shares of the way), and
## how far round (metres)
const PLACES: Array[float] = [0.12, 0.35, 0.6, 0.85]
const ROUND := 130.0
## More states than this one after the other, on the spot, is a flicker
const CALM := 4

const FEET: Array[String] = ["BOOTS", "CRAMPONS", "SKIS", "SNOWBOARD"]
## What a player tries: seconds and keys, one after the other
const ON_FOOT := [
	[[PATIENCE, ["move_forward"]]], [[PATIENCE, ["move_left"]]], [[PATIENCE, ["move_right"]]], [[PATIENCE, ["move_back"]]],
	[[PATIENCE, ["move_back", "move_left"]]], [[PATIENCE, ["move_back", "move_right"]]],
]
const ON_SKIS := [
	[[PATIENCE, ["move_forward"]]],
	[[0.6, ["move_left"]], [PATIENCE, ["move_forward"]]], [[0.6, ["move_right"]], [PATIENCE, ["move_forward"]]],
	[[1.2, ["move_left"]], [PATIENCE, ["move_forward"]]], [[1.2, ["move_right"]], [PATIENCE, ["move_forward"]]],
	[[PATIENCE, ["move_left"]]], [[PATIENCE, ["move_right"]]],
]

var _enums: Node = null
var _locator: Node = null
var _states: Dictionary = {}
var _player: CharacterBody3D = null
var _terrain: Object = null
var _slides: Node = null
## What stands and lies round these places
var _objects: Array = []
var _failures: Array[String] = []
var _changes: Array[String] = []
var _deepest: float = 0.0
var _biggest_step: float = 0.0
## Seconds without a break in which they fell only by their own account
var _hanging: float = 0.0
var _longest_hanging: float = 0.0
var _hanging_where: String = ""


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_enums = root.get_node_or_null("/root/GameEnums")
	_locator = root.get_node_or_null("/root/ServiceLocator")
	if _enums == null or _locator == null or root.get_node_or_null("/root/GameStateManager") == null:
		_finish("autoloads missing; run with --path <project root>")
		return
	_states = _enums.PlayerMovementState
	if not await _start_descent():
		_finish("could not start a descent")
		return
	_player = _locator.get_service("PlayerController") as CharacterBody3D
	_terrain = _locator.get_service("TerrainService")
	_slides = _locator.get_service("SlideSystem") as Node
	if _player == null or _terrain == null or _slides == null:
		_finish("no climber, terrain or slide system")
		return
	_leave_the_world_alone()
	for mountain in MOUNTAINS:
		if String(_terrain.current_mountain) != mountain:
			if not _terrain.load_terrain(mountain):
				_failures.append("no terrain for %s" % mountain)
				continue
			_player.global_position = _terrain.start_position
		await _rest()
		print("[test_unstuck] --- %s" % mountain)
		_gather()
		var things := _pick_things(hash(mountain))
		await _check_beside(things)
		await _check_after_crashes(things)
		await _check_on_rocks()
		await _check_past_corners()
		await _check_steep_rock()
	await _check_climbing()
	await _check_hurt()
	await _check_under_the_ground()
	_finish("")


# =============================================================================
# GETTING AWAY
# =============================================================================

func _check_beside(things: Array) -> void:
	var places := 0
	var stuck: Array[String] = []
	var flickers: Array[String] = []
	for i in range(things.size()):
		var spot := Vector3.INF
		var what := ""
		if things[i] is Array:
			spot = _gap_between(things[i][0], things[i][1])
			what = "between two"
		else:
			var turn: float = [0.0, PI * 0.25, -PI * 0.25, PI * 0.5, -PI * 0.5][i % 5]
			var up: Vector3 = -_terrain.get_slope_direction_at(things[i].position)
			spot = _up_against(things[i].position, up.rotated(Vector3.UP, turn), things[i].footprint + 2.5)
			what = "beside a %s" % things[i].get_kind_name()
		if spot == Vector3.INF:
			continue
		for foot in range(FEET.size()):
			if foot >= 2 and not _is_skiable(spot):
				continue
			places += 1
			var way := _best_way_out(spot, foot, hash([i, foot]))
			if way < AWAY:
				stuck.append("%s %s at %s (%.1f m)" % [FEET[foot], what, spot, way])
			_set_down(spot, foot, hash([i, foot, 1]))
			_leave_be(4.0)
			if _changes.size() > CALM and _player.global_position.distance_to(spot) < 1.0:
				flickers.append("%s %s at %s: %s" % [FEET[foot], what, spot, _changes.slice(0, 6)])
		await _rest()
	_expect(places >= 40, "%d places against things and between them" % places)
	_expect(stuck.is_empty(), "somebody pushing gets away from every one of them %s" % _some_of(stuck))
	_expect(flickers.is_empty(), "somebody waiting there stays what they are %s" % _some_of(flickers))


func _check_after_crashes(things: Array) -> void:
	var places := 0
	var stuck: Array[String] = []
	_deepest = 0.0
	_biggest_step = 0.0
	var inside := 0
	var struggling: Array[String] = []
	var i := 0
	for thing in things:
		if thing is Array:
			continue
		i += 1
		if i > CRASHES:
			break
		for foot in range(FEET.size()):
			if not _crash_into(thing, foot, i):
				continue
			if _seconds_to_rest(20.0) < 0.0:
				# (a slide may well go on for longer, but not on the spot)
				var last := _player.global_position
				if _seconds_to_rest(4.0) < 0.0 and last.distance_to(_player.global_position) < 1.0:
					struggling.append("%s by a %s at %s, %s" % [FEET[foot], thing.get_kind_name(), last, _states.keys()[_player.current_state]])
				continue
			var spot := _player.global_position
			if not _is_beside_something(spot):
				continue
			places += 1
			if _overlaps(spot, 0.22, 4):
				inside += 1
			# (badly hurt, nobody goes anywhere: the next one lies there unhurt)
			var state: int = _player.current_state
			if state == int(_states["INCAPACITATED"]):
				state = int(_states["DOWNCLIMBING"])
			var heading: Vector3 = _player.ski.heading
			var way := _best_way_out(spot, foot, hash([i, foot]), state, heading)
			if way < AWAY:
				stuck.append("%s by a %s at %s (%.1f m)" % [FEET[foot], thing.get_kind_name(), spot, way])
		await _rest()
	_expect(places >= 15, "%d slides and runs ended against something" % places)
	_expect(struggling.is_empty(), "and all of them came to rest %s" % _some_of(struggling))
	_expect(stuck.is_empty(), "and everybody got away again %s" % _some_of(stuck))
	_expect(inside == 0, "nobody lay in a rock (%d)" % inside)
	_expect(_deepest < 0.12, "nor under the ground (%.2f m at most)" % _deepest)
	_expect(_biggest_step < 0.1, "nobody was put anywhere else in one jump (%.2f m at most while at rest)" % _biggest_step)


## Where the body comes to lie on the edge of a low rock from above, and what W, S, A
## and D do for it there
func _check_on_rocks() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 12
	var low := func(thing: Object) -> bool:
		return thing.is_shaped() and thing.collider_radius > 0.0 and thing.collider_height < 2.0 \
			and _terrain.get_slope_at(thing.position) < 45.0
	var rocks: Array = _objects.filter(low)
	var places := 0
	var stuck: Array[String] = []
	for i in range(mini(LOW_ROCKS, rocks.size())):
		var rock: Object = rocks.pop_at(rng.randi_range(0, rocks.size() - 1))
		for side in range(SIDES):
			var out := Vector3.FORWARD.rotated(Vector3.UP, TAU * (float(side) / SIDES + 0.07 * float(i)))
			var spot: Vector3 = rock.position + out * rock.collider_radius * (0.7 + 0.1 * float(i % 5))
			spot.y = _standing_height(spot) + rock.collider_height + 0.5
			var ground := _standing_height(spot)
			while spot.y > ground and not _overlaps(spot, 0.3, 4):
				spot.y -= 0.02
			if spot.y <= ground:
				continue
			var foot := (side + i) % FEET.size()
			places += 1
			_set_down(spot, foot, hash([i, side]))
			_leave_be(3.0)
			var way := _best_way_out(spot, foot, hash([i, side]))
			if way < AWAY:
				stuck.append("%s at %s (%.1f m)" % [FEET[foot], spot, way])
		await _rest()
	_expect(places >= 20, "%d places on the edges of low rocks" % places)
	_expect(stuck.is_empty(), "somebody pushing gets off every one of them %s" % _some_of(stuck))
	_expect(_longest_hanging < 0.3, "nobody gathers speed for a fall while a rock holds them (%.2f s at most: %s)" % [_longest_hanging, _hanging_where])


## Close to rocks on steep ground, on every side of them
func _check_past_corners() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var steep := func(at: Vector3) -> bool:
		return _terrain.get_slope_at(at) >= 36.0 and _terrain.get_slope_at(at) <= 50.0
	var rocks: Array = _objects.filter(func(thing: Object) -> bool:
		return thing.is_shaped() and thing.collider_radius > 0.0 and steep.call(thing.position))
	var tries := 0
	var vain: Array[String] = []
	for i in range(mini(STEEP_ROCKS, rocks.size())):
		var rock: Object = rocks.pop_at(rng.randi_range(0, rocks.size() - 1))
		for side in range(6):
			var out := Vector3.FORWARD.rotated(Vector3.UP, TAU * (float(side) / 6.0 + 0.03 * float(i)))
			var spot: Vector3 = rock.position
			for step in range(300):
				spot += out * 0.02
				spot.y = _standing_height(spot)
				if not _overlaps(spot, 0.3, 4):
					break
			if not steep.call(spot) or _overlaps(spot, 0.3, 4):
				continue
			for direction in range(8):
				var way := Vector3.FORWARD.rotated(Vector3.UP, TAU * float(direction) / 8.0)
				if way.dot(out) < -0.65:
					continue
				tries += 1
				_set_down(spot, 1, i)
				_be(int(_states["DOWNCLIMBING"]))
				_look(spot, way)
				Input.action_press("move_forward")
				var far := 0.0
				var left := 2.0
				while left > 0.0 and far < 0.1:
					_tick()
					left -= TICK
					far = _flat(_player.global_position - spot).length()
				_let_go()
				if far < 0.1:
					vain.append("%s towards %s (%.2f m)" % [spot, way, far])
		await _rest()
	_expect(tries >= 200, "%d tries to climb past a rock on steep ground" % tries)
	_expect(vain.size() <= IN_VAIN * tries, "hardly any of them comes to nothing (%d) %s" % [vain.size(), _some_of(vain)])


## The furthest any of the keys leads from a place (it stops at the first that leads away)
func _best_way_out(spot: Vector3, foot: int, salt: int, state: int = -1, heading: Vector3 = Vector3.INF) -> float:
	var best := 0.0
	for plan: Array in (ON_SKIS if foot >= 2 else ON_FOOT):
		_set_down(spot, foot, salt)
		if foot >= 2 and heading != Vector3.INF:
			_player.ski.heading = heading
		elif foot < 2 and state >= 0:
			_be(state)
		_look_downhill(spot)
		for part: Array in plan:
			for key: String in part[1]:
				Input.action_press(key)
			var left: float = part[0]
			while left > 0.0 and best < AWAY:
				_tick()
				left -= TICK
				best = maxf(best, _flat(_player.global_position - spot).length())
			_let_go()
		if best >= AWAY:
			break
	return best


# =============================================================================
# UPHILL AND ON THE SPOT
# =============================================================================

func _check_climbing() -> void:
	var traction: GDScript = load("res://src/entities/player/traction_model.gd")
	for foot: int in [2, 3]:
		var what: String = ["skis", "a board"][foot - 2]
		var gained: Array[float] = []
		for steep: float in [15.0, 25.0, 35.0]:
			var spot := _open_snow(steep)
			if spot == Vector3.INF:
				_failures.append("no open snow of %.0f degrees" % steep)
				continue
			_set_down(spot, foot, 3)
			_leave_be(0.5)
			# (turned to the hill on the spot)
			var up: Vector3 = -_terrain.get_slope_direction_at(spot)
			var seconds := _turn_to(up, 3.0)
			_expect(seconds < 2.0 and _flat(_player.global_position - spot).length() < 0.6,
				"on %s one turns to the hill on the spot at %.0f degrees (%.1f s, %.2f m)" % [what, steep, seconds, _flat(_player.global_position - spot).length()])
			var from := _player.global_position
			var tired: float = _player.body_state.fatigue
			Input.action_press("move_forward")
			_leave_be(6.0, false)
			_let_go()
			var up_by := _player.global_position.y - from.y
			gained.append(from.distance_to(_player.global_position))
			var cost: float = (_player.body_state.fatigue - tired) / maxf(up_by, 0.01)
			print("[test_unstuck] %s, %.0f degrees: %.2f m in 6 s, %.2f m higher, fatigue %.4f per metre" % [what, steep, gained[-1], up_by, cost])
			_expect(gained[-1] > 1.0 and up_by > 0.3, "W climbs %.0f degrees on %s" % [steep, what])
			# (boots are the way to go up a mountain)
			var walking: float = _player.base_walk_speed * traction.tobler_factor(tan(deg_to_rad(steep)), 0.0, int(_enums.SurfaceType["SNOW_FIRM"]))
			_expect(gained[-1] < walking * 6.0, "slower than one walks up it (%.2f m/s against %.2f)" % [gained[-1] / 6.0, walking])
			_expect(cost > 0.008, "and it tires (%.4f per metre of height)" % cost)
		if gained.size() == 3:
			_expect(gained[0] > gained[1] and gained[1] > gained[2], "the steeper the slower on %s" % what)
		var wall := _open_snow(45.0)
		if wall != Vector3.INF:
			_set_down(wall, foot, 3)
			_turn_to(-_terrain.get_slope_direction_at(wall), 3.0)
			Input.action_press("move_forward")
			_leave_be(6.0, false)
			_let_go()
			_expect(_player.global_position.y - wall.y < 0.3, "nobody climbs 45 degrees on %s (%.2f m in 6 s)" % [what, _player.global_position.y - wall.y])
		await _rest()


## A broken leg, and the slope they lie on after most crashes
func _check_hurt() -> void:
	var injury: GDScript = load("res://src/core/data/injury.gd")
	var spot := _open_snow(30.0)
	for foot in range(FEET.size()):
		_set_down(spot, foot, 5)
		_player.body_state.injuries.append(injury.new(int(_enums.InjuryType["FRACTURE"]), 0.8, int(_enums.BodyPart["LEFT_LEG"]), 0.0))
		_leave_be(0.3)
		if foot >= 2:
			_player.ski.heading = -_terrain.get_slope_direction_at(spot)
		_look_downhill(spot)
		var from := _player.global_position
		Input.action_press("move_forward" if foot >= 2 else "move_back")
		_leave_be(8.0, false)
		_let_go()
		var up_by := _player.global_position.y - from.y
		_expect(up_by > 0.3 and up_by < 1.5, "%s, a leg broken: one still drags oneself up a slope of 30 degrees (%.2f m higher in 8 s)" % [FEET[foot], up_by])
	await _rest()


# =============================================================================
# FALLS
# =============================================================================

func _check_steep_rock() -> void:
	var rock := func(cell: Object) -> bool:
		return cell.slope_angle >= 58.0 and cell.slope_angle <= 68.0 and int(cell.surface_type) != 0
	var cells: Array = _terrain.find_cells(_terrain.start_position, 320.0, rock)
	var rng := RandomNumberGenerator.new()
	rng.seed = 60
	var flickers: Array[String] = []
	var dropped := 0.0
	var count := 0
	for i in range(mini(24, cells.size())):
		var spot: Vector3 = cells[rng.randi_range(0, cells.size() - 1)].position
		spot.y = _standing_height(spot)
		_set_down(spot, i % 2, i)
		_player.trigger_fall()
		_changes.clear()
		count += 1
		for part in range(4):
			var from := _player.global_position
			_changes.clear()
			_leave_be(2.0, false)
			if _changes.size() > CALM and _player.global_position.distance_to(from) < 0.5:
				flickers.append("%s: %s" % [from, _changes.slice(0, 6)])
				break
		dropped += spot.y - _player.global_position.y
		if i % 6 == 5:
			await _rest()
	_expect(count > 0 and flickers.is_empty(), "nobody falls and slides on the spot on steep rock %s" % _some_of(flickers))
	_expect(dropped / maxf(count, 1.0) > 4.0, "a fall there still goes a long way (%.1f m on average, %d falls)" % [dropped / maxf(count, 1.0), count])


func _check_under_the_ground() -> void:
	var spot := _open_snow(20.0)
	for foot in range(FEET.size()):
		_set_down(spot + Vector3.DOWN * 0.45, foot, foot)
		_leave_be(1.0)
		var above: float = _player.global_position.y - _terrain.get_height_at(_player.global_position)
		var way := _best_way_out(_player.global_position, foot, foot)
		_expect(above > -0.05 and way >= AWAY, "%s: pressed 45 cm into the ground one comes up again (%.2f m over it) and walks off" % [FEET[foot], above])
	await _rest()


# =============================================================================
# PLACES
# =============================================================================

## Small stones and all colliders are only there where the ground has its detail, and
## it goes again as soon as frames go by with the climber elsewhere (see _set_down)
func _gather() -> void:
	_objects.clear()
	# (whoever scrapes down a steep face is held by no rock)
	_longest_hanging = 0.0
	for share in PLACES:
		var place: Vector3 = _terrain.corridor[int(share * (_terrain.corridor.size() - 1))]
		_terrain.ensure_area(place, ROUND + 20.0)
		for thing in _terrain.scatter.get_objects_near(place, ROUND):
			if not _objects.has(thing):
				_objects.append(thing)


## Things of every kind on slopes of 5 to 45 degrees, and pairs with a narrow gap
func _pick_things(salt: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = salt
	var groups := {}
	var all: Array = []
	for thing in _objects:
		if thing.collider_radius <= 0.0:
			continue
		var cell: Object = _terrain.get_cell_at(thing.position)
		if cell == null or cell.slope_angle < 5.0 or cell.slope_angle > 45.0 or cell.distance_to_cliff < 6.0:
			continue
		all.append(thing)
		var group := "%s %d" % [thing.get_kind_name(), int(cell.slope_angle / 12.0)]
		if not groups.has(group):
			groups[group] = []
		groups[group].append(thing)
	var picked: Array = []
	var names: Array = groups.keys()
	names.sort()
	while picked.size() < THINGS and not names.is_empty():
		for group: String in names.duplicate():
			if picked.size() >= THINGS:
				break
			var from: Array = groups[group]
			picked.append(from.pop_at(rng.randi_range(0, from.size() - 1)))
			if from.is_empty():
				names.erase(group)
	var pairs := 0
	for attempt in range(4000):
		if pairs >= PAIRS or all.is_empty():
			break
		var one: Object = all[rng.randi_range(0, all.size() - 1)]
		for other in _terrain.scatter.get_objects_near(one.position, 8.0):
			if other == one or other.collider_radius <= 0.0:
				continue
			var apart := _flat(other.position - one.position)
			if apart.length() - one.collider_radius - other.collider_radius < 0.8 \
					and absf(apart.normalized().dot(_terrain.get_slope_direction_at(one.position))) < 0.6:
				picked.append([one, other])
				pairs += 1
				break
	return picked


## The last free place on the way to a point from a direction
func _up_against(to: Vector3, from: Vector3, reach: float) -> Vector3:
	var last := Vector3.INF
	var away := reach
	while away > 0.0:
		var place := to + from * away
		if not _terrain.has_terrain_at(place):
			return Vector3.INF
		place.y = _standing_height(place)
		if _overlaps(place, 0.3, 4):
			return last
		last = place
		away -= 0.04
	return last


func _gap_between(one: Object, other: Object) -> Vector3:
	var apart := _flat(other.position - one.position)
	var middle: Vector3 = one.position + apart.normalized() * 0.5 * (apart.length() + one.collider_radius - other.collider_radius)
	return _up_against(middle, -_terrain.get_slope_direction_at(middle), 3.0)


## Open, even snow of about so many degrees with nothing in the way uphill: the most
## even there is round the places looked at
func _open_snow(steep: float) -> Vector3:
	var even := func(cell: Object) -> bool:
		return absf(cell.slope_angle - steep) < 1.5 and int(cell.surface_type) == int(_enums.SurfaceType["SNOW_FIRM"])
	var best := Vector3.INF
	var least := 3.0
	for share in PLACES:
		for cell in _terrain.find_cells(_terrain.corridor[int(share * (_terrain.corridor.size() - 1))], ROUND, even):
			var astray := 0.0
			for ahead: float in [1.0, 2.0, 3.0, 4.0]:
				for aside: float in [-1.0, 0.0, 1.0]:
					var above: Vector3 = cell.position + (cell.slope_direction.cross(Vector3.UP) * aside - cell.slope_direction * ahead)
					astray = maxf(astray, absf(_terrain.get_slope_at(above) - steep))
			if astray < least and not _is_beside_something(cell.position, 6.0):
				least = astray
				best = cell.position
	if best != Vector3.INF:
		best.y = _standing_height(best)
	return best


## Feet a little over the ground: the round bottom of the body touches it uphill of them
func _standing_height(at: Vector3) -> float:
	return _terrain.get_height_at(at) + 0.3 * (1.0 / cos(deg_to_rad(_terrain.get_slope_at(at))) - 1.0) + 0.02


func _is_skiable(at: Vector3) -> bool:
	var traction: GDScript = load("res://src/entities/player/traction_model.gd")
	return traction.is_skiable(_terrain.get_surface_at(at))


func _is_beside_something(at: Vector3, within: float = 1.0) -> bool:
	for thing in _terrain.scatter.get_objects_near(at, 10.0):
		if thing.collider_radius > 0.0 and thing.distance_to(Vector2(at.x, at.z)) < thing.collider_radius + within:
			return true
	return false


## Does a body of this girth touch something of a physics layer here?
func _overlaps(at: Vector3, girth: float, layer: int) -> bool:
	var body := CapsuleShape3D.new()
	body.radius = girth
	body.height = 1.2 + 2.0 * girth
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = body
	query.transform = Transform3D(Basis.IDENTITY, at + Vector3.UP * 0.9)
	query.collision_mask = layer
	query.exclude = [_player.get_rid()]
	return not _player.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


static func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


# =============================================================================
# THE CLIMBER
# =============================================================================

## On their feet at a place, rested and unhurt
func _set_down(spot: Vector3, foot: int, salt: int, going: Vector3 = Vector3.ZERO) -> void:
	seed(salt)
	_let_go()
	_terrain.ensure_area(spot)
	if _slides.is_sliding:
		_slides.end_slide(int(_enums.SlideOutcome["CLEAN_STOP"]), false)
	_player.global_position = spot
	_player.reset_for_new_run()
	_player.velocity = going
	_player.body_state.injuries.clear()
	_player.body_state.fatigue = 0.1
	_player._obstacle_cooldown = 0.0
	# (nobody is carried off the mountain, which would end the run)
	_player._rescue_called = true
	# (every scrape over rock wears them, and there are many trials)
	var gear: GDScript = load("res://src/core/data/gear_state.gd")
	for kind: String in ["SKIS", "SNOWBOARD"]:
		_player.gear_state.add_item(gear.GearItem.new(int(_enums.GearType[kind]), 1.0, 3.0))
	_player.footwear = int(_enums.Footwear[FEET[foot]])
	_player._update_terrain_cell()
	if foot >= 2:
		_player.change_state(int(_states["SKIING"]))
	_changes.clear()


func _be(state: int) -> void:
	if state != int(_player.current_state):
		_player.current_state = state
		_player.state_machine.transition_to(state)


## Off towards a thing from a few metres above it, sliding or on skis
func _crash_into(thing: Object, foot: int, salt: int) -> bool:
	var up: Vector3 = -_terrain.get_slope_direction_at(thing.position)
	var aside: Vector3 = up.cross(Vector3.UP) * (fmod(salt * 0.37, 1.0) - 0.5) * 0.8 * thing.collider_radius
	var from: Vector3 = thing.position + aside + up * (thing.footprint + 3.0)
	if not _terrain.has_terrain_at(from):
		return false
	from.y = _standing_height(from)
	if _overlaps(from, 0.3, 4):
		return false
	var going := -up * (4.5 + fmod(salt * 0.61, 1.0) * 4.5)
	_set_down(from, foot, hash([salt, foot]), going)
	if foot >= 2:
		_player.ski.heading = -up
	else:
		_player.start_slide(true, "slip")
	return true


## Ticks until the climber has been back up and still for a while; -1 if that
## takes longer. Rescue is no concern here, so whoever is badly hurt counts as well
func _seconds_to_rest(longest: float) -> float:
	var still := 0.0
	var time := 0.0
	while time < longest:
		var before := _player.global_position
		var going := _player.velocity.length()
		var was_up: bool = not int(_player.current_state) in [int(_states["SLIDING"]), int(_states["FALLING"])]
		_tick()
		time += TICK
		_deepest = maxf(_deepest, _terrain.get_height_at(_player.global_position) - _player.global_position.y)
		if was_up and going < 1.0 and _player.velocity.length() < 1.0:
			_biggest_step = maxf(_biggest_step, before.distance_to(_player.global_position))
		if was_up and _player.velocity.length() < 0.25:
			still += TICK
		else:
			still = 0.0
		if still > 1.8:
			return time
	return -1.0


func _leave_be(seconds: float, let_go: bool = true) -> void:
	if let_go:
		_let_go()
	for i in range(int(seconds / TICK)):
		_tick()


## Hold A or D until the skis point that way. Returns how long it took
func _turn_to(way: Vector3, longest: float) -> float:
	var time := 0.0
	while time < longest:
		var angle: float = _player.ski.heading.signed_angle_to(way, Vector3.UP)
		_let_go()
		if absf(angle) < 0.06:
			break
		Input.action_press("move_left" if angle > 0.0 else "move_right")
		_tick()
		time += TICK
	_let_go()
	return time


func _tick() -> void:
	var height := _player.global_position.y
	_player._physics_process(TICK)
	_slides.controller._physics_process(TICK)
	var falling := (height - _player.global_position.y) / TICK
	_hanging = _hanging + TICK if -_player.velocity.y > falling + 2.0 else 0.0
	if _hanging > _longest_hanging:
		_longest_hanging = _hanging
		_hanging_where = "%s at %s, %s" % [_enums.Footwear.keys()[_player.footwear], _player.global_position, _states.keys()[_player.current_state]]


func _let_go() -> void:
	for key: String in ["move_forward", "move_back", "move_left", "move_right"]:
		Input.action_release(key)


## Forward is down the hill
func _look_downhill(spot: Vector3) -> void:
	var down: Vector3 = _terrain.get_slope_direction_at(spot)
	if down.length() < 0.1:
		down = Vector3.FORWARD
	_look(spot, down)


## The camera behind a climber looks this way, which is forward for them
func _look(spot: Vector3, way: Vector3) -> void:
	root.get_camera_3d().global_transform = Transform3D(Basis.looking_at(way, Vector3.UP), spot - way * 4.0 + Vector3.UP * 2.0)


# =============================================================================
# THE GAME ROUND IT
# =============================================================================

func _start_descent() -> bool:
	var manager: Node = root.get_node("/root/GameStateManager")
	root.add_child((load("res://src/scenes/main.tscn") as PackedScene).instantiate())
	await _wait(3)
	var game: Dictionary = _enums.GameState
	var mountains: Object = _locator.get_service("MountainDatabase")
	mountains.select_mountain(MOUNTAINS[0])
	for state: String in ["MOUNTAIN_SELECT", "LOADOUT_CONFIG", "PLANNING"]:
		manager.transition_to(int(game[state]))
		await _wait(1)
	var conditions: Resource = (load("res://src/core/data/start_conditions.gd") as GDScript).create_moderate()
	conditions.mountain_id = MOUNTAINS[0]
	conditions.gear_state = (load("res://src/core/data/gear_state.gd") as GDScript).create_ski_loadout()
	manager.start_run(MOUNTAINS[0], conditions)
	manager.transition_to(int(game["DESCENT"]))
	await _wait(20)
	return manager.current_state == int(game["DESCENT"])


## Nobody but the climber and the slide hears of what happens in the trials: no
## fatal event, no rescue, no recording of half an hour in one frame
func _leave_the_world_alone() -> void:
	var bus: Node = root.get_node("/root/EventBus")
	for told: String in ["player_position_updated", "body_state_updated", "slide_state_updated", "decision_recorded",
			"incident_recorded", "injury_occurred", "slide_started", "slide_ended", "player_movement_changed"]:
		for connection in bus.get_signal_connection_list(told):
			var listener: Callable = connection["callable"]
			if listener.get_object() != _slides:
				bus.disconnect(told, listener)
	var names: Array = _states.keys()
	_player.state_changed.connect(func(_old: int, new_state: int) -> void: _changes.append(String(names[new_state])))
	_player.set_physics_process(false)
	# (nor does the run end where a slide goes through the base camp)
	var main := root.get_child(root.get_child_count() - 1)
	for goal: Node in [main.descent_goal, main.summit_goal]:
		if goal != null:
			goal.set_physics_process(false)


## The physics server puts its lists in order between two frames
func _rest() -> void:
	await physics_frame
	await physics_frame


func _wait(frames: int) -> void:
	for i in range(frames):
		await process_frame


func _some_of(list: Array[String]) -> String:
	if list.is_empty():
		return ""
	return "(%d not: %s)" % [list.size(), "; ".join(list.slice(0, 3))]


func _expect(condition: bool, what: String) -> void:
	if condition:
		print("[test_unstuck] ok: %s" % what)
	else:
		print("[test_unstuck] FAILED: %s" % what)
		_failures.append(what)


func _finish(fatal: String) -> void:
	if fatal != "":
		_failures.append(fatal)
	if _failures.is_empty():
		print("[test_unstuck] PASS")
		quit(0)
	else:
		print("[test_unstuck] FAIL: %s" % "; ".join(_failures))
		quit(1)
