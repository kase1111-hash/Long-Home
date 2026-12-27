class_name MountainSky
extends Sky
## The sky behind everything, from the zenith down to the horizon and the haze
## below it, with the sun's disc and its halo.
##
## The sky is seen twice: as the background, and in a small cube map from which
## the snow takes its reflections and the haze its colour. Godot makes the cube map
## again, over the next half a dozen frames, whenever anything the sky's material
## is told changes, even by nothing: with colours that follow the hour that would
## be for ever. So the background takes its colours from global shader parameters,
## which nobody has to make anything again for, and follows the sun exactly. The
## material's own go into the cube map alone. They follow only when the sky has
## changed by enough to be seen in a rough reflection.

# =============================================================================
# CONSTANTS
# =============================================================================

## What the background reads (global shader parameters, each a vec3): colours, the
## direction of the sun (zero while it is not to be seen), its light, and that
## light scattered in the haze in front of the sky (this one always as linear
## light, the others see _linear). The material's own, for the cube map, have the
## same names without the beginning, except for the haze, which is not in it
const GLOBAL := "mountain_sky_"
const NAMES: Array[StringName] = [&"top", &"horizon", &"below", &"sun", &"sunlight", &"haze"]
const HAZE := 5

## The reflection follows when a colour is off by this much (sRGB) or the sun by
## this angle (degrees), but not again within so many seconds, unless it is off by
## far more: a storm has come
const COLOUR_OFF := 0.012
const SUN_OFF := 2.0
const REST := 6.0
const FAR_OFF := 0.08

const SHADER_CODE := """
shader_type sky;
render_mode use_debanding;

global uniform vec3 mountain_sky_top;
global uniform vec3 mountain_sky_horizon;
global uniform vec3 mountain_sky_below;
global uniform vec3 mountain_sky_sun;
global uniform vec3 mountain_sky_sunlight;
global uniform vec3 mountain_sky_haze;

uniform vec3 top;
uniform vec3 horizon;
uniform vec3 below;
uniform vec3 sun;
uniform vec3 sunlight;

// Cosines of the sun's radius and of its halo's
uniform float disc = 0.99995;
uniform float halo = 0.9945;
// 1 where colours are linear light, 2.2 where they are as on a screen
uniform float gamma = 1.0;

vec3 look(vec3 eye, vec3 zenith, vec3 rim, vec3 depth, vec3 towards, vec3 light) {
	if (eye.y < 0.0) {
		return mix(depth, rim, pow(1.0 + max(eye.y, -1.0), 5.0));
	}
	vec3 color = mix(zenith, rim, pow(1.0 - min(eye.y, 1.0), 5.0));
	float near_sun = dot(towards, eye);
	if (near_sun > disc) {
		color = light;
	} else if (near_sun > halo) {
		// Falls off steeply: a short, bright halo
		color = mix(color, light, pow((near_sun - halo) / (disc - halo), 55.0));
	}
	return color;
}

void sky() {
	if (AT_CUBEMAP_PASS) {
		COLOR = look(EYEDIR, top, horizon, below, sun, sunlight);
	} else {
		COLOR = look(EYEDIR, mountain_sky_top, mountain_sky_horizon, mountain_sky_below, mountain_sky_sun, mountain_sky_sunlight);
		vec3 scattered = mountain_sky_haze * pow(max(dot(mountain_sky_sun, EYEDIR), 0.0), 8.0);
		COLOR = pow(pow(COLOR, vec3(gamma)) + scattered, vec3(1.0 / gamma));
	}
}
"""

# =============================================================================
# STATE
# =============================================================================

## Global shader parameters are there for good, whatever becomes of this sky
static var _registered := false

## What the background and the cube map show now, as in NAMES
var _shown := PackedVector3Array()
var _reflected := PackedVector3Array()
## Seconds since the cube map followed
var _rested := 0.0
var _material: ShaderMaterial
## Whether the renderer wants the colours of a sky as linear light. The
## Compatibility renderer wants them, and mixes them, as they look on a screen
var _linear := false
## What the renderer multiplies a light by before the haze scatters it. (Godot
## 4.2's Compatibility renderer draws no haze over the sky)
var _in_haze := 1.0


# =============================================================================
# THE SKY
# =============================================================================

## Sizes of the sun's disc and its halo in degrees, from the middle
func _init(disc_size: float = 0.6, halo_size: float = 6.0, compatibility: bool = true) -> void:
	_linear = not compatibility
	if compatibility:
		_in_haze = PI if int(Engine.get_version_info()["hex"]) >= 0x040300 else 0.0
	if not _registered:
		_registered = true
		for name in NAMES:
			RenderingServer.global_shader_parameter_add(GLOBAL + name, RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3.ZERO)
	_shown.resize(NAMES.size())
	var shader := Shader.new()
	shader.code = SHADER_CODE
	_material = ShaderMaterial.new()
	_material.shader = shader
	_material.set_shader_parameter("disc", cos(deg_to_rad(disc_size)))
	_material.set_shader_parameter("halo", cos(deg_to_rad(halo_size)))
	_material.set_shader_parameter("gamma", 1.0 if _linear else 2.2)
	sky_material = _material
	radiance_size = Sky.RADIANCE_SIZE_128
	# One side of the cube map a frame, not all of them at once
	process_mode = Sky.PROCESS_MODE_INCREMENTAL


## Paint the sky. Colours as they look on a screen; `sun` points to the sun, or
## is zero to hide it; `haze` is how much of its light the haze scatters towards
## the eye. `elapsed` seconds have passed since the last time; `at_once` lets the
## reflection follow whatever it shows (another day).
func paint(top: Color, horizon: Color, below: Color, sun: Vector3, sunlight: Color, energy: float, haze: float, elapsed: float, at_once: bool = false) -> void:
	var scattered := _vector(sunlight.srgb_to_linear()) * energy * haze * _in_haze
	var wanted := PackedVector3Array([_paint(top), _paint(horizon), _paint(below), sun, _paint(sunlight) * energy, scattered])
	for i in range(NAMES.size()):
		if wanted[i] != _shown[i]:
			RenderingServer.global_shader_parameter_set(GLOBAL + NAMES[i], wanted[i])
	_shown = wanted
	_rested += elapsed
	var off := _colour_off()
	if at_once or _reflected.is_empty() or off > FAR_OFF or _rested >= REST and (off > COLOUR_OFF or _sun_off() > SUN_OFF):
		_reflect()


## Let the cube map show what the background does
func _reflect() -> void:
	if _reflected == _shown:
		return
	for i in range(HAZE):
		_material.set_shader_parameter(NAMES[i], _shown[i])
	_reflected = _shown.duplicate()
	_rested = 0.0


## How far the colours of the cube map are from those of the background, at most
func _colour_off() -> float:
	var most := 0.0
	if not _reflected.is_empty():
		for i in range(3):
			var off := (_on_screen(_shown[i]) - _on_screen(_reflected[i])).abs()
			most = maxf(most, off[off.max_axis_index()])
	return most


## Degrees between the sun and the one in the cube map
func _sun_off() -> float:
	var here := _shown[3]
	var there := _reflected[3]
	if here == Vector3.ZERO or there == Vector3.ZERO:
		return 0.0 if here == there else 180.0
	return rad_to_deg(here.angle_to(there))


func _paint(color: Color) -> Vector3:
	return _vector(color.srgb_to_linear() if _linear else color)


func _on_screen(painted: Vector3) -> Vector3:
	return _vector(Color(painted.x, painted.y, painted.z).linear_to_srgb()) if _linear else painted


static func _vector(color: Color) -> Vector3:
	return Vector3(color.r, color.g, color.b)
