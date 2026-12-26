class_name ClimberOutfit
extends RefCounted
## Dresses the climber in what they are carrying: which clothes, which helmet,
## which pack, what hangs on the harness and on the pack, and what of it is in
## use at the moment and so is not hanging there (an axe in the hand, skis on the
## feet, the rope while it is up).
##
## Nothing tells the climber that their gear has changed, and it does change
## during a run (a rope left hanging, an axe torn out of the hand): this looks
## at what ClimberSense says is carried, and dresses anew when that is different.


# =============================================================================
# WHICH GEAR LOOKS LIKE WHAT
# =============================================================================

## The kinds of one piece of gear differ in their weight (GearDatabase): the
## first of these that is at least as heavy (kg) is the one
const CLOTHES := [[1.65, &"light"], [2.25, &"shell"], [INF, &"down"]]
const GLOVES := [[0.175, &"gloves_light"], [0.25, &"gloves_insulated"], [INF, &"mittens"]]
const HELMETS := [[0.45, &"helmet_light"], [INF, &"helmet_hard"]]
const CRAMPONS := [[0.9, &"crampons_light"], [1.1, &"crampons_hybrid"], [INF, &"crampons_steel"]]
const AXES := [[0.45, &"axe_50"], [0.55, &"axe_60"], [INF, &"axe_70"]]
const ROPES := [[4.0, &"rope_coil_short"], [INF, &"rope_coil_long"]]

## Gloves whose cuffs reach over the place of the watch on this set of clothes
const WATCH_COVERED_BY := {
	&"light": [&"gloves_insulated", &"mittens"],
	&"shell": [&"mittens"],
	&"down": [],
}

## With no more than this to carry (kg), and nothing bulky, a small pack will do
const SMALL_PACK_WEIGHT := 5.0

## The colours of the three sets of clothes, where they are not the palette's own
const COLOURS := {
	&"light": {
		&"jacket_main": Color("ee7d25"), &"jacket_yoke": Color("cf5f17"), &"jacket_side": Color("33373f"),
		&"trousers_main": Color("5a6069"), &"trousers_panel": Color("33373e"), &"trousers_trim": Color("ee7d25"),
	},
	&"shell": {},
	&"down": {
		&"jacket_main": Color("d24a14"), &"jacket_yoke": Color("30333a"), &"jacket_lining": Color("b9400f"),
		&"trousers_main": Color("3f444d"), &"trousers_panel": Color("26292f"),
	},
}

## A mat and a sack for one night are smaller than those for a storm: size of the
## roll at the lightest and the heaviest bivy kit there is
const BIVY_WEIGHT := [1.5, 3.5]
const BIVY_SIZE := [0.84, 1.14]

## The airbag fills in this time (s), out of this point of the pack (at rest)
const AIRBAG_TIME := 0.35
const AIRBAG_FROM := Vector3(0.0, 1.565, 0.27)

## Weather in which the goggles are pulled down
const GOGGLE_WEATHER: Array[GameEnums.WeatherState] = [
	GameEnums.WeatherState.STORM, GameEnums.WeatherState.WHITEOUT,
]


# =============================================================================
# STATE
# =============================================================================

var model: ClimberModel

## The pack worn, for the places on it (ClimberPlaces)
var pack: StringName = &"pack_standard"

## What hangs on the pack: place -> prop
var stowed: Dictionary = {}

var _gear: GearState = null
var _carried := -1
var _layer: StringName = &"shell"
var _has_helmet := true
var _bivy_size := 1.0
var _goggles_down := false
var _blown_up := 0.0


func _init(climber: ClimberModel) -> void:
	model = climber


# =============================================================================
# DRESSING
# =============================================================================

## Every frame: dress anew if anything has changed
func update(sense: ClimberSense) -> void:
	if sense.gear != _gear or sense.carried != _carried:
		# A pack is chosen for all that goes into it, and stays when some is lost
		if sense.gear != _gear or _carried < 0 or sense.jumped:
			pack = _choose_pack(sense)
		_gear = sense.gear
		_carried = sense.carried
		_dress(sense)
	# What comes and goes by itself is not worth dressing anew for
	_read_goggles(sense)
	# Pushed up they need a helmet to sit on; over a hat they stay in the pocket
	var eyes: StringName = &"glasses"
	if sense.carries(GameEnums.GearType.GOGGLES):
		if _goggles_down:
			eyes = &"goggles_on"
		elif _has_helmet:
			eyes = &"goggles_up"
	model.wear_extra(&"eyes", eyes)
	var map_out := sense.is_set(ClimberSense.MAP) or not sense.carries(GameEnums.GearType.TOPO_MAP)
	model.wear_extra(&"map", &"" if map_out else StringName("map_pocket_%s" % _layer))
	var spikes: StringName = &""
	if sense.footwear == GameEnums.Footwear.CRAMPONS:
		spikes = _kind(sense, GameEnums.GearType.CRAMPONS, CRAMPONS, &"crampons_hybrid")
	model.wear_extra(&"crampons", spikes)
	_blow_up_airbag(sense)


func _dress(sense: ClimberSense) -> void:
	var layer := _kind(sense, GameEnums.GearType.LAYERS, CLOTHES, &"light")
	var helmet := _kind(sense, GameEnums.GearType.HELMET, HELMETS, &"")
	var harness := sense.carries(GameEnums.GearType.HARNESS)
	var gloves := _kind(sense, GameEnums.GearType.GLOVES, GLOVES, &"hands")
	_layer = layer
	_has_helmet = helmet != &""

	var wears: Array[StringName] = [
		&"head", &"buff",
		StringName("jacket_%s" % layer), StringName("trousers_%s" % layer),
		gloves,
		&"boots_ski" if sense.carries(GameEnums.GearType.SKIS) else &"boots",
		helmet if helmet != &"" else &"hat",
		pack, StringName("straps_%s" % layer),
	]
	var over: Array[StringName] = []
	if harness:
		over.append(&"harness")
		if sense.carries(GameEnums.GearType.CARABINERS):
			over.append(&"rack")
		if sense.carries(GameEnums.GearType.ANCHOR_KIT):
			over.append(&"anchor_kit")
	if sense.carries(GameEnums.GearType.TRANSCEIVER):
		over.append(&"transceiver")
	if sense.carries(GameEnums.GearType.COMPASS):
		over.append(&"compass")
	if sense.carries(GameEnums.GearType.ALTIMETER) and gloves not in WATCH_COVERED_BY[layer]:
		over.append(&"altimeter")
	if sense.carries(GameEnums.GearType.AIRBAG):
		over.append(&"airbag_handle")
	for part in over:
		wears.append(StringName("%s_%s" % [part, layer]))
	model.wear(wears)
	model.recolour(COLOURS[layer])

	model.stand_ins = {
		&"axe": _kind(sense, GameEnums.GearType.ICE_AXE, AXES, &"axe_60"),
	}
	model.axe_length = ClimberProps.AXE_LENGTHS[model.stand_ins[&"axe"]]
	_pack_up(sense)


## What hangs on the pack when it is not in use
func _pack_up(sense: ClimberSense) -> void:
	stowed.clear()
	if sense.carries(GameEnums.GearType.ICE_AXE):
		stowed[&"axe"] = &"axe"
	if sense.carries(GameEnums.GearType.ROPE):
		stowed[&"rope"] = _kind(sense, GameEnums.GearType.ROPE, ROPES, &"rope_coil_long")
	if sense.carries(GameEnums.GearType.CRAMPONS):
		stowed[&"crampons"] = &"crampons_stowed"
	if sense.carries(GameEnums.GearType.BIVY_GEAR):
		stowed[&"bivy"] = &"bivy_roll"
		var heavy := inverse_lerp(BIVY_WEIGHT[0], BIVY_WEIGHT[1], _weight(sense, GameEnums.GearType.BIVY_GEAR))
		_bivy_size = lerpf(BIVY_SIZE[0], BIVY_SIZE[1], clampf(heavy, 0.0, 1.0))
	if sense.carries(GameEnums.GearType.SHOVEL_PROBE):
		stowed[&"shovel"] = &"shovel_stowed"
	if sense.carries(GameEnums.GearType.GUIDEBOOK):
		stowed[&"guidebook"] = &"guidebook"
	if sense.carries(GameEnums.GearType.SKIS):
		stowed[&"ski_left"] = &"ski"
		stowed[&"ski_right"] = &"ski"
		stowed[&"pole_left"] = &"pole_short"
		stowed[&"pole_right"] = &"pole_short"
	elif sense.carries(GameEnums.GearType.SNOWBOARD):
		stowed[&"board"] = &"board"


func _choose_pack(sense: ClimberSense) -> StringName:
	if sense.carries(GameEnums.GearType.AIRBAG):
		return &"pack_airbag"
	var bulky := false
	for type: GameEnums.GearType in [GameEnums.GearType.ROPE, GameEnums.GearType.BIVY_GEAR, GameEnums.GearType.SKIS,
			GameEnums.GearType.SNOWBOARD, GameEnums.GearType.SHOVEL_PROBE]:
		bulky = bulky or sense.carries(type)
	if not bulky and (sense.gear == null or sense.gear.total_weight <= SMALL_PACK_WEIGHT):
		return &"pack_light"
	return &"pack_standard"


func _weight(sense: ClimberSense, type: GameEnums.GearType) -> float:
	var item := sense.gear.get_item(type) if sense.gear != null else null
	return item.weight if item != null else 0.0


## Which kind of a piece of gear is carried, by its weight; `none` without it
func _kind(sense: ClimberSense, type: GameEnums.GearType, kinds: Array, none: StringName) -> StringName:
	if not sense.carries(type):
		return none
	var weight := _weight(sense, type)
	for kind: Array in kinds:
		if weight <= float(kind[0]) + 0.001:
			return kind[1]
	return none


## Down over the eyes on skis and in a storm, up on the helmet otherwise
func _read_goggles(sense: ClimberSense) -> void:
	var down := sense.activity in [ClimberSense.Activity.SKI, ClimberSense.Activity.BOARD,
			ClimberSense.Activity.CRASHED, ClimberSense.Activity.CARRIED]
	if _goggles_down and sense.activity in [ClimberSense.Activity.TUMBLE, ClimberSense.Activity.ROLL_OVER,
			ClimberSense.Activity.ARREST, ClimberSense.Activity.FALL, ClimberSense.Activity.BURIED,
			ClimberSense.Activity.LIE]:
		return
	var weather := ServiceLocator.get_service("WeatherService") as WeatherService
	if weather != null and weather.current_weather in GOGGLE_WEATHER:
		down = true
	_goggles_down = down


func _blow_up_airbag(sense: ClimberSense) -> void:
	if not sense.is_set(ClimberSense.AIRBAG) or not sense.carries(GameEnums.GearType.AIRBAG):
		if _blown_up > 0.0:
			_blown_up = 0.0
			model.wear_extra(&"airbag", &"")
		return
	_blown_up = 1.0 if sense.jumped else minf(_blown_up + sense.delta / AIRBAG_TIME, 1.0)
	model.wear_extra(&"airbag", &"airbag_balloon")
	# It overshoots a little, like anything filled in a third of a second
	var size := 1.0 - pow(1.0 - _blown_up, 2.0) * cos(_blown_up * PI * 1.5)
	model.scale_extra(&"airbag", maxf(size, 0.05), AIRBAG_FROM)


# =============================================================================
# CARRYING
# =============================================================================

## Every frame, once the body is where it will be: hang on the pack what is not
## in the hands or on the feet, and stand the climber on their skis
func place(sense: ClimberSense, pose: ClimberPose) -> void:
	var on_back := model.rig.on_pack()
	var on_skis := sense.footwear == GameEnums.Footwear.SKIS
	var on_board := sense.footwear == GameEnums.Footwear.SNOWBOARD
	for spot: StringName in ClimberPlaces.SPOTS:
		var prop: StringName = stowed.get(spot, &"")
		if prop != &"":
			match spot:
				&"axe":
					if pose.holds(&"axe"):
						prop = &""
				&"rope":
					if _rope_is_out(sense):
						prop = &""
				&"crampons":
					if sense.footwear == GameEnums.Footwear.CRAMPONS or pose.holds(&"crampons_stowed"):
						prop = &""
				&"shovel":
					if pose.holds(&"shovel"):
						prop = &""
				&"ski_left", &"ski_right", &"pole_left", &"pole_right":
					if on_skis or pose.holds(&"ski"):
						prop = &""
				&"board":
					if on_board or pose.holds(&"board"):
						prop = &""
		var at := Transform3D.IDENTITY
		if prop != &"":
			at = on_back * ClimberPlaces.find(pack, spot)
			if spot == &"bivy":
				at = at * Transform3D(Basis.from_scale(Vector3.ONE * _bivy_size), Vector3.ZERO)
		model.show_prop(StringName("pack_" + spot), prop, at)
	model.show_prop(&"left_ski", &"ski" if on_skis else &"", model.rig.sole(ClimberPose.LEFT) * pose.feet[0].ski)
	model.show_prop(&"right_ski", &"ski" if on_skis else &"", model.rig.sole(ClimberPose.RIGHT) * pose.feet[1].ski)
	model.show_prop(&"board", &"board" if on_board else &"", _board_under(pose) if on_board else Transform3D.IDENTITY)


func _rope_is_out(sense: ClimberSense) -> bool:
	return sense.activity in [ClimberSense.Activity.ANCHOR, ClimberSense.Activity.RAPPEL,
			ClimberSense.Activity.PULL_ROPE]


## A board lies under both feet, its nose toward the left one (or the right one,
## for those who ride that way: whichever is in front)
func _board_under(pose: ClimberPose) -> Transform3D:
	var left := model.rig.sole(ClimberPose.LEFT)
	var right := model.rig.sole(ClimberPose.RIGHT)
	var front := left.origin if left.origin.z <= right.origin.z else right.origin
	var back := right.origin if left.origin.z <= right.origin.z else left.origin
	var along := back - front
	if along.length_squared() < 0.001:
		return Transform3D(Basis.IDENTITY, front)
	along = along.normalized()
	var up := left.basis.y + right.basis.y
	up = (up - along * up.dot(along)).normalized()
	return Transform3D(Basis(up.cross(along), up, along), (front + back) * 0.5) * pose.feet[0].ski
