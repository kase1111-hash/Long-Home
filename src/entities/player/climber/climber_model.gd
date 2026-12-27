class_name ClimberModel
extends Node3D
## The climber as seen: the skeleton with everything that can be worn on it, and
## the things that can be carried, out of assets/climber/climber.glb (made by
## tools/climber, which can be opened in Blender).
##
## This only shows what it is told to: ClimberOutfit decides what is worn,
## ClimberPose what is in the hands and how the body stands.
##
## The parts worn are joined into one mesh whenever the climber dresses, so the
## whole figure costs the renderer one surface, not twenty. Everything shares one
## material. A part's faces point at the texels of a small
## strip of colours (ClimberPalette), so clothes change colour by changing the
## strip: recolour({&"jacket_main": Color.TEAL}).


const SCENE := "res://assets/climber/climber.glb"

var skeleton: Skeleton3D
var rig := ClimberRig.new()

## Worn on the skeleton, by name: Mesh
var parts: Dictionary = {}
## Carried, by name: Mesh
var props: Dictionary = {}

## What to show for a prop that is asked for by a general name: &"axe" is
## whichever axe is carried
var stand_ins: Dictionary = {}

## From the head of the axe that is carried to its spike (m)
var axe_length := 0.6

## Names asked for that the model does not have (there should never be any)
var missing: Array[StringName] = []

## What is worn: all of it as one mesh, and what comes and goes during a run
## (crampons, goggles) by itself, so that putting it on does not mean dressing anew
var _figure: MeshInstance3D
var _figure_parts: Array[StringName] = []
var _extras: Dictionary = {}
var _skin: Skin
var _skeleton_path: NodePath

var _material: StandardMaterial3D
var _colours: Image
var _colour_strip: ImageTexture
## Props on show: key (a hand, a place on the pack) -> MeshInstance3D
var _shown_props: Dictionary = {}


# =============================================================================
# BUILDING
# =============================================================================

## Load the model. False if it is missing or not what it should be.
func build() -> bool:
	if not ResourceLoader.exists(SCENE):
		push_error("[ClimberModel] %s is missing" % SCENE)
		return false
	var packed := load(SCENE) as PackedScene
	if packed == null:
		push_error("[ClimberModel] %s has not been imported (open the editor once, or run with --import)" % SCENE)
		return false
	var scene: Node = packed.instantiate()
	skeleton = _find_skeleton(scene)
	if skeleton == null or not rig.setup(skeleton):
		scene.free()
		return false
	_build_material()
	for mesh in _find_meshes(scene):
		if mesh.skin != null:
			parts[StringName(mesh.name)] = mesh.mesh
			_skin = mesh.skin
			_skeleton_path = mesh.skeleton
		else:
			props[StringName(mesh.name)] = mesh.mesh
		mesh.get_parent().remove_child(mesh)
		mesh.free()
	_figure = _new_worn(&"Figure")
	add_child(scene)
	return true


func _new_worn(part_name: StringName) -> MeshInstance3D:
	var worn := MeshInstance3D.new()
	worn.name = part_name
	worn.skin = _skin
	worn.material_override = _material
	# Godot 4.2 decides what is in view by the figure at rest, arms out and
	# standing: a climber on the ground would blink out at the edge of the screen
	worn.extra_cull_margin = 2.0
	skeleton.add_child(worn)
	worn.skeleton = _skeleton_path
	return worn


func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D
	for child in node.get_children():
		var found := _find_skeleton(child)
		if found != null:
			return found
	return null


func _find_meshes(node: Node) -> Array[MeshInstance3D]:
	var found: Array[MeshInstance3D] = []
	if node is MeshInstance3D:
		found.append(node as MeshInstance3D)
	for child in node.get_children():
		found.append_array(_find_meshes(child))
	return found


func _build_material() -> void:
	var count := ClimberPalette.SLOTS.size()
	_colours = Image.create(count, 1, false, Image.FORMAT_RGB8)
	var surface := Image.create(count, 1, false, Image.FORMAT_RGB8)
	var i := 0
	for slot: StringName in ClimberPalette.SLOTS:
		var values: Array = ClimberPalette.SLOTS[slot]
		_colours.set_pixel(i, 0, values[0])
		surface.set_pixel(i, 0, Color(1.0, values[1], values[2]))
		i += 1
	_colour_strip = ImageTexture.create_from_image(_colours)
	var surface_strip := ImageTexture.create_from_image(surface)
	_material = StandardMaterial3D.new()
	_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	_material.albedo_texture = _colour_strip
	# How much light gets to each place was worked out when the parts were made
	_material.vertex_color_use_as_albedo = true
	_material.vertex_color_is_srgb = true
	_material.roughness_texture = surface_strip
	_material.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	_material.metallic = 1.0
	_material.metallic_texture = surface_strip
	_material.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	# Cloth and straps are sheets here and there
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED


# =============================================================================
# CLOTHES
# =============================================================================

## Wear these parts and no others
func wear(names: Array[StringName]) -> void:
	if names == _figure_parts:
		return
	_figure_parts = names.duplicate()
	var joined := SurfaceTool.new()
	joined.begin(Mesh.PRIMITIVE_TRIANGLES)
	var any := false
	for part in names:
		if not parts.has(part):
			_miss(part)
			continue
		joined.append_from(parts[part], 0, Transform3D.IDENTITY)
		any = true
	_figure.mesh = joined.commit() if any else null


## Wear something over all that, under a key of the caller's choosing: the next
## call with the same key replaces it, &"" takes it off
func wear_extra(key: StringName, part: StringName) -> void:
	var worn: MeshInstance3D = _extras.get(key)
	if part != &"" and not parts.has(part):
		_miss(part)
		part = &""
	if part == &"":
		if worn != null:
			worn.visible = false
		return
	if worn == null:
		worn = _new_worn(StringName("Extra_" + key))
		_extras[key] = worn
	worn.mesh = parts[part]
	worn.transform = Transform3D.IDENTITY
	worn.visible = true


## Show something worn on the pack at another size, growing out of a point of it
## (given at rest)
func scale_extra(key: StringName, size: float, out_of: Vector3) -> void:
	var worn: MeshInstance3D = _extras.get(key)
	if worn == null:
		return
	var from := rig.on_pack() * out_of
	var scaling := Basis.from_scale(Vector3.ONE * size)
	worn.transform = Transform3D(scaling, from - scaling * from)


## Change colours: palette name -> Color. The others go back to their own.
func recolour(colours: Dictionary) -> void:
	var i := 0
	for slot: StringName in ClimberPalette.SLOTS:
		_colours.set_pixel(i, 0, colours.get(slot, ClimberPalette.SLOTS[slot][0]))
		i += 1
	_colour_strip.update(_colours)


# =============================================================================
# POSE AND PROPS
# =============================================================================

## Bend into a pose, and put what is held into the hands
func show_pose(pose: ClimberPose) -> void:
	transform = pose.figure
	rig.apply(pose)
	for side in 2:
		var hand := pose.hands[side]
		show_prop(&"left_hand" if side == 0 else &"right_hand", hand.holds, rig.fist(side) * hand.held_as)


## Show a prop at a place in the model's space, under a key of the caller's
## choosing: the next call with the same key moves or replaces it, &"" as the
## prop takes it away
func show_prop(key: StringName, prop: StringName, at := Transform3D.IDENTITY) -> void:
	var shown: MeshInstance3D = _shown_props.get(key)
	prop = stand_ins.get(prop, prop)
	if prop != &"" and not props.has(prop):
		_miss(prop)
		prop = &""
	if prop == &"":
		if shown != null:
			shown.visible = false
		return
	if shown == null:
		shown = MeshInstance3D.new()
		shown.name = "Prop_" + key
		shown.material_override = _material
		add_child(shown)
		_shown_props[key] = shown
	shown.mesh = props[prop]
	shown.transform = at
	shown.visible = true


func _miss(part: StringName) -> void:
	if not missing.has(part):
		missing.append(part)
		push_warning("[ClimberModel] There is no part %s" % part)


## The material of the climber, for something else that should look the part
func get_material() -> StandardMaterial3D:
	return _material
