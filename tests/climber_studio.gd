extends SceneTree
## Films the climber in a studio: no mountain, no game, just the body on a slope
## with a grid on it, so that a pose, a movement or a piece of gear can be looked
## at from any side. Every scene becomes one strip of pictures.
##
##   xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 \
##       --audio-driver Dummy \
##       -s res://tests/climber_studio.gd -- --out=/tmp/studio.png --scenes=walk,uphill
##
## (On a machine with a screen: godot --path . -s res://tests/climber_studio.gd -- ...)
##
## Options (after --):
##   --scenes=a,b      rows of the sheet; all of them when left out (--list names them)
##   --view=90         degrees round the climber, starting from behind and going by
##                     their left (0 behind, 90 their left, 180 the front, 270 their
##                     right); a,b for more
##   --frames=8        pictures in a row
##   --every=0.1       seconds between them (each scene has its own when left out)
##   --after=1.0       seconds before the first (likewise)
##   --loadout=heavy   standard, light, ski, heavy, bare
##   --near=1.0        closer (above 1) or further
##   --look=1.0        height looked at (metres over the soles)
##   --above=0.6       how far the camera looks down (0.22 is a little)
##   --size=230x300    pixels of one picture
##   --fatigue=0.8     how tired the climber is
##   --set=slope:40,speed:0.2,amount:0.5   other values for the scenes named
##   --out=<file.png>
##
## Exit code 0 when the sheet was written.

const FPS := 30.0

## What a scene is: activity (a name in ClimberSense.Activity), slope (degrees),
## heading (degrees from straight down the slope, to the left), speed (m/s),
## amount (a number, or [from, to] over the strip), flags, footwear
const SCENES := {
	"stand": {"slope": 0, "speed": 0.0, "every": 1.0},
	"stand_slope": {"slope": 28, "heading": 0, "speed": 0.0, "every": 0.8},
	"walk": {"slope": 3, "speed": 1.4},
	"walk_fast": {"slope": 3, "speed": 2.4},
	"walk_slow": {"slope": 5, "speed": 0.6, "every": 0.16},
	"uphill": {"slope": 27, "heading": 180, "speed": 0.8, "every": 0.14},
	"downhill": {"slope": 27, "heading": 0, "speed": 1.5},
	"across": {"slope": 27, "heading": 90, "speed": 1.2},
	"set_off": {"slope": 3, "speed": 1.6, "starts": 0.4, "after": 0.3, "every": 0.12},
	"stop": {"slope": 3, "speed": 1.6, "stops": 1.0, "after": 0.85, "every": 0.12},
	"backwards": {"slope": 3, "speed": -1.0},
	"downclimb": {"activity": "CLIMB", "slope": 52, "heading": 0, "faces": 180, "speed": 0.3, "every": 0.3},
	"climb_up": {"activity": "CLIMB", "slope": 52, "heading": 180, "speed": 0.25, "every": 0.3},
	"climb_across": {"activity": "CLIMB", "slope": 40, "heading": 90, "speed": 0.35, "every": 0.25},
	"side_step_down": {"activity": "CLIMB", "slope": 40, "heading": 0, "faces": 90, "speed": 0.35, "every": 0.25},
	"crevasse": {"activity": "CREVASSE", "slope": 5, "heading": 180, "climbs": 0.22, "amount": [0.0, 0.8], "every": 0.5},
	"glissade": {"activity": "GLISSADE", "slope": 32, "speed": 6.0, "amount": [0.0, 1.0]},
	"tumble": {"activity": "TUMBLE", "slope": 36, "speed": 8.0, "amount": 1.0, "after": 0.4},
	"on_the_back": {"activity": "TUMBLE", "slope": 36, "speed": 8.0, "amount": 0.0},
	"roll_over": {"activity": "ROLL_OVER", "slope": 34, "speed": 8.0, "amount": [0.0, 1.0], "after": 0.4, "every": 0.09},
	"arrest": {"activity": "ARREST", "slope": 34, "speed": 5.0, "amount": 5.0},
	"fall": {"activity": "FALL", "slope": 60, "speed": 0.0, "falls": true, "after": 0.1, "every": 0.12},
	"ski": {"activity": "SKI", "slope": 22, "speed": 9.0, "turns": 1.0, "footwear": "SKIS", "loadout": "ski", "every": 0.25},
	"ski_tuck": {"activity": "SKI", "slope": 25, "speed": 15.0, "flags": 32, "footwear": "SKIS", "loadout": "ski"},
	"ski_stand": {"activity": "SKI", "slope": 8, "heading": 90, "speed": 0.0, "footwear": "SKIS", "loadout": "ski", "every": 0.5},
	"ski_pole": {"activity": "SKI", "slope": 1, "speed": 2.0, "flags": 32, "footwear": "SKIS", "loadout": "ski", "every": 0.18},
	"board": {"activity": "BOARD", "slope": 22, "speed": 9.0, "turns": 1.0, "footwear": "SNOWBOARD", "loadout": "board", "every": 0.25},
	"crashed": {"activity": "CRASHED", "slope": 12, "speed": 0.0, "amount": [1.5, 0.0], "footwear": "SKIS", "loadout": "ski", "every": 0.2, "after": 0.0},
	"anchor": {"activity": "ANCHOR", "slope": 25, "heading": 180, "speed": 0.0, "amount": [0.0, 1.0], "every": 0.6},
	"rappel": {"activity": "RAPPEL", "slope": 68, "heading": 0, "faces": 180, "speed": 1.0, "amount": 1.0, "every": 0.2},
	"pull_rope": {"activity": "PULL_ROPE", "slope": 5, "heading": 180, "speed": 0.0, "amount": [0.0, 1.0], "every": 0.4},
	"rest": {"activity": "REST", "slope": 10, "speed": 0.0, "every": 0.8},
	"gear": {"activity": "GEAR", "slope": 8, "speed": 0.0, "amount": [0.0, 1.0], "every": 0.6},
	"skis_on": {"activity": "GEAR", "slope": 8, "speed": 0.0, "amount": [0.0, 1.0], "flags": 512, "footwear": "BOOTS", "loadout": "ski", "every": 0.6},
	"skis_off": {"activity": "GEAR", "slope": 8, "speed": 0.0, "amount": [0.0, 1.0], "flags": 768, "footwear": "SKIS", "loadout": "ski", "every": 0.6},
	"dig_pit": {"activity": "DIG_PIT", "slope": 20, "heading": 180, "speed": 0.0, "amount": [0.0, 1.0], "loadout": "heavy", "every": 0.3},
	"lie": {"activity": "LIE", "slope": 15, "speed": 0.0, "every": 0.5},
	"carried": {"activity": "CARRIED", "slope": 30, "speed": 12.0, "amount": 0.4, "every": 0.2},
	"buried": {"activity": "BURIED", "slope": 5, "speed": 0.0, "amount": 0.4, "lifted": 0.5, "every": 0.5},
	"map": {"slope": 5, "speed": 0.0, "flags": 1, "every": 0.5},
	"map_walk": {"slope": 5, "speed": 1.2, "flags": 1},
	"probe": {"slope": 5, "speed": 0.0, "flags": 2, "loadout": "heavy", "every": 0.2, "after": 0.1},
}

var _options: Dictionary = {}
var _player: Node3D
var _animation: Node
var _sense: Object
var _camera: Camera3D
var _view: SubViewport
var _ground: Node3D
var _clock := 0.0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	for argument in OS.get_cmdline_user_args():
		var parts := argument.trim_prefix("--").split("=", true, 1)
		_options[parts[0]] = parts[1] if parts.size() > 1 else ""
	if _options.has("list"):
		print("\n".join(PackedStringArray(SCENES.keys())))
		quit(0)
		return
	_build_studio()
	await process_frame
	var names: PackedStringArray = PackedStringArray(SCENES.keys())
	if _options.has("scenes"):
		names = str(_options["scenes"]).split(",")
	var rows: Array[Image] = []
	for scene_name in names:
		if not SCENES.has(scene_name):
			printerr("[studio] There is no scene called %s" % scene_name)
			quit(1)
			return
		for view in str(_options.get("view", "90")).split(","):
			rows.append(await _film(scene_name, float(view)))
			print("[studio] %s from %s" % [scene_name, view])
	quit(0 if _save(rows) else 1)


# =============================================================================
# THE STUDIO
# =============================================================================

func _build_studio() -> void:
	# The window itself has nothing to draw: the pictures come from a small view
	root.disable_3d = true
	var size := str(_options.get("size", "230x300")).split("x")
	_view = SubViewport.new()
	_view.size = Vector2i(int(size[0]), int(size[1]))
	_view.own_world_3d = true
	_view.msaa_3d = Viewport.MSAA_4X
	_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(_view)
	var stage := Node3D.new()
	_view.add_child(stage)
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.50, 0.62, 0.78)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.62, 0.72, 0.88)
	environment.ambient_light_energy = 0.6
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var world := WorldEnvironment.new()
	world.environment = environment
	stage.add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48.0, 35.0, 0.0)
	sun.light_energy = 0.75
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 12.0
	stage.add_child(sun)

	# Snow with a line every metre, so that a sliding foot shows
	_ground = Node3D.new()
	stage.add_child(_ground)
	var plane := MeshInstance3D.new()
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(400.0, 400.0)
	plane.mesh = mesh
	var lines := Image.create(128, 128, false, Image.FORMAT_RGB8)
	for y in 128:
		for x in 128:
			var line := x % 64 < 2 or y % 64 < 2
			lines.set_pixel(x, y, Color(0.30, 0.38, 0.52) if line else Color(0.52, 0.56, 0.62))
	var snow := StandardMaterial3D.new()
	snow.albedo_texture = ImageTexture.create_from_image(lines)
	snow.uv1_scale = Vector3(400.0, 400.0, 1.0)
	snow.roughness = 0.9
	plane.material_override = snow
	_ground.add_child(plane)

	_player = (load("res://src/entities/player/player.tscn") as PackedScene).instantiate()
	stage.add_child(_player)
	# A puppet: nothing moves it, or its body, but the film (_tick)
	_player.process_mode = Node.PROCESS_MODE_DISABLED
	_animation = _player.get_node("AnimationController")
	_animation.process_mode = Node.PROCESS_MODE_DISABLED
	_sense = _animation.get("sense")
	_camera = Camera3D.new()
	_camera.fov = 32.0
	stage.add_child(_camera)
	_camera.make_current()


func _loadout(loadout_name: String) -> Resource:
	var gear_script: GDScript = load("res://src/core/data/gear_state.gd")
	match loadout_name:
		"light":
			return gear_script.call("create_light_loadout")
		"ski", "board":
			var gear: Resource = gear_script.call("create_ski_loadout")
			if loadout_name == "board":
				var types: Dictionary = (load("res://src/core/enums.gd") as GDScript).get_script_constant_map()["GearType"]
				gear.call("remove_item", types["SKIS"])
				var item_class: GDScript = gear_script.get_script_constant_map()["GearItem"]
				gear.call("add_item", item_class.new(types["SNOWBOARD"], 1.0, 3.5))
			return gear
		"heavy":
			return gear_script.call("create_heavy_loadout")
		"bare":
			return gear_script.new()
	return gear_script.call("create_standard_loadout")


# =============================================================================
# FILMING
# =============================================================================

func _film(scene_name: String, view: float) -> Image:
	var scene: Dictionary = SCENES[scene_name].duplicate()
	for change in str(_options.get("set", "")).split(",", false):
		var value := change.get_slice(":", 1)
		scene[change.get_slice(":", 0)] = value.to_float() if value.is_valid_float() else value as Variant
	var enums: Dictionary = (load("res://src/core/enums.gd") as GDScript).get_script_constant_map()
	var activities: Dictionary = (load("res://src/entities/player/climber/climber_sense.gd") as GDScript) \
			.get_script_constant_map()["Activity"]
	var footwears: Dictionary = enums["Footwear"]
	var frames := int(_options.get("frames", 8))
	var every := float(_options.get("every", scene.get("every", 0.1)))
	var after := float(_options.get("after", scene.get("after", 1.6)))
	var slope := deg_to_rad(float(scene.get("slope", 0)))
	var heading := deg_to_rad(float(scene.get("heading", 0)))
	var faces := deg_to_rad(float(scene.get("faces", scene.get("heading", 0))))
	var speed := float(scene.get("speed", 0.0))

	# Downhill is -z
	var normal := Vector3(0.0, cos(slope), -sin(slope))
	# A long way down, for whoever falls
	var depth := -40.0 if scene.has("falls") else 0.0
	_ground.transform = Transform3D(Basis(Vector3.RIGHT, -slope), Vector3(0.0, depth, 0.0))
	var cell_script: GDScript = load("res://src/systems/terrain/terrain_cell.gd")
	var cell: Object = cell_script.new()
	cell.set("slope_angle", rad_to_deg(slope))
	cell.set("slope_direction", Vector3(0.0, 0.0, -1.0) if slope > 0.01 else Vector3.ZERO)
	cell.set("normal", normal)
	cell.set("surface_type", (enums["SurfaceType"] as Dictionary)["SNOW_FIRM"])
	_player.set("current_cell", cell)
	_player.set("gear_state", _loadout(str(_options.get("loadout", scene.get("loadout", "standard")))))
	_player.set("footwear", footwears[str(_options.get("footwear", scene.get("footwear", "CRAMPONS")))])
	# (a puppet's condition comes from its record, like in a replay)
	_sense.set("fatigue", float(_options.get("fatigue", 0.1)))
	_sense.set("recorded_condition", _sense.call("condition_to_record"))

	var at := Vector3.ZERO
	var yaw := faces
	var length := after + every * frames
	var pictures: Array[Image] = []
	_clock = 0.0
	_player.visible = false
	_player.global_position = at
	# Out of sight for a moment, so that nothing carries over from the last scene
	_tick()
	_player.visible = true
	# Nothing is drawn between the pictures
	RenderingServer.render_loop_enabled = false
	var next_picture := after
	while pictures.size() < frames:
		var going := speed
		if scene.has("starts") and _clock < float(scene["starts"]):
			going = 0.0
		if scene.has("stops"):
			going *= clampf((float(scene["stops"]) - _clock) / 0.1, 0.0, 1.0)
		var course := heading
		if scene.has("turns"):
			course = heading + 0.95 * sin(_clock * 2.2) * float(scene["turns"])
			yaw = course
		var level := Vector3(-sin(course), 0.0, -cos(course))
		var along := (level - normal * level.dot(normal)).normalized() if slope < 1.3 else level
		at += along * going / FPS
		if scene.has("falls"):
			at.y = -4.9 * _clock * _clock
		if scene.has("climbs"):
			at.y = float(scene["climbs"]) * _clock
		_player.global_position = at + Vector3(0.0, float(scene.get("lifted", 0.0)), 0.0)
		_player.rotation = Vector3(0.0, yaw, 0.0)
		_player.set("velocity", along * going)
		_player.set("smooth_velocity", along * going)
		var amount: Variant = scene.get("amount", 0.0)
		var through := clampf((_clock - after) / maxf(length - after - every, 0.01), 0.0, 1.0)
		var value: float = lerpf(amount[0], amount[1], through) if amount is Array else float(amount)
		if scene.has("falls"):
			value = _clock
		var activity: int = activities[str(scene.get("activity", "ON_FOOT"))]
		_sense.set("recorded", Vector3i(activity | int(scene.get("flags", 0)) << 8, roundi(value * 1000.0), 0))
		_sense.set("has_record", true)
		_aim(view, slope)
		_tick()
		await process_frame
		_clock += 1.0 / FPS
		if _clock >= next_picture:
			next_picture += every
			RenderingServer.render_loop_enabled = true
			_view.render_target_update_mode = SubViewport.UPDATE_ONCE
			await RenderingServer.frame_post_draw
			pictures.append(_view.get_texture().get_image())
			RenderingServer.render_loop_enabled = false
	RenderingServer.render_loop_enabled = true
	return _beside(pictures)


## The body moves on by a frame of the film, however long a frame of the engine
## takes on this machine
func _tick() -> void:
	_animation.call("_process", 1.0 / FPS)


func _aim(view: float, slope: float) -> void:
	var near := float(_options.get("near", 1.0))
	var target := _player.global_position + Vector3(0.0, float(_options.get("look", 0.92)), 0.0)
	var turn := _player.rotation.y + PI + deg_to_rad(-view)
	var above := float(_options.get("above", 0.22))
	var from := Vector3(-sin(turn), above, -cos(turn)).normalized() * 4.3 / near
	_camera.global_position = target + from
	# Not from inside the mountain
	if slope < 1.3:
		var snow := _camera.global_position.z * tan(slope)
		_camera.global_position.y = maxf(_camera.global_position.y, snow + 0.4)
	_camera.look_at(target)


func _beside(pictures: Array[Image]) -> Image:
	var size := pictures[0].get_size()
	var strip := Image.create(size.x * pictures.size(), size.y, false, Image.FORMAT_RGB8)
	for i in pictures.size():
		pictures[i].convert(Image.FORMAT_RGB8)
		strip.blit_rect(pictures[i], Rect2i(Vector2i.ZERO, size), Vector2i(size.x * i, 0))
	return strip


func _save(rows: Array[Image]) -> bool:
	var width := 0
	var height := 0
	for row in rows:
		width = maxi(width, row.get_width())
		height += row.get_height()
	var sheet := Image.create(width, height, false, Image.FORMAT_RGB8)
	var y := 0
	for row in rows:
		sheet.blit_rect(row, Rect2i(Vector2i.ZERO, row.get_size()), Vector2i(0, y))
		y += row.get_height()
	var out := str(_options.get("out", "/tmp/climber_studio.png"))
	var error := sheet.save_png(out)
	print("[studio] %s (%d x %d)" % [out, width, height])
	return error == OK
