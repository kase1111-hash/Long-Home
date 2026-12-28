shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// Boulders, stones and blocks of ice (ScatterMeshes.rock_material and
// ice_material). The mesh brings the colour of each face; this adds what is too
// small to model: grain, cracks and lichen, a damp foot, and the snow.
//
// Vertex colour alpha says how near a vertex is to a place where snow comes to
// rest: 1 all over a ledge and along its rim, 0 down the walls and wherever the
// mesh is to stay bare. Whether the snow really lies is decided from the normal
// in world space, so a block that was turned and tilted carries it on top.
//
// grain_texture is a small repeating picture shared by every material: red and
// green the slope of the surface, blue its tone (0.5 on average), alpha the
// plates it is cracked into: the tone of each plate, 0.4 to 1, and next to
// nothing in a crack.

uniform sampler2D grain_texture : repeat_enable, filter_linear_mipmap;
// Width of rock the picture is spread over (metres)
uniform float grain_metres = 1.9;
uniform float grain_contrast = 0.6;
uniform float relief = 0.9;
uniform vec4 crack_color : source_color = vec4(0.17, 0.16, 0.15, 1.0);
uniform float crack_amount = 0.75;
uniform vec4 lichen_color : source_color = vec4(0.52, 0.53, 0.34, 1.0);
uniform float lichen_amount = 0.4;
// How much darker the foot is, where it stands in the wet
uniform float damp = 0.35;
uniform float snow : hint_range(0.0, 1.0) = 0.5;
uniform vec3 snow_color = vec3(0.86, 0.87, 0.89);
uniform float roughness_value = 0.94;
uniform float specular_value = 0.3;
// The light that comes back from the snow round it (EnvironmentVisuals), and how
// much of it the sides of a block catch
uniform vec3 snow_light = vec3(0.096, 0.154, 0.303);
uniform float catches = 1.3;
// Light that comes through from behind, and a trace that is always there (ice)
uniform vec3 translucence = vec3(0.0);
uniform vec3 glow = vec3(0.0);

// See scatter_foliage.gdshader
uniform vec3 view_from = vec3(0.0);
uniform float drawn_from = 0.0;
uniform float drawn_to = 1000000.0;
uniform float gone_at = 1000000.0;
uniform float gone_per_metre = 1000000.0;

// Pixels along the side of grain_texture (ScatterMeshes.GRAIN_SIZE)
const float GRAIN_SIZE = 128.0;

varying flat vec3 along_view;
varying flat vec3 across_view;
varying flat vec3 up_view;
varying flat float facing_up;
varying vec2 grain_uv;
varying vec2 snow_uv;
varying float foot;
varying flat float pale;

// Vertex colours come as they look on a screen. Forward+ reckons in light and
// turns the result back at the end, Compatibility does neither.
vec3 as_light(vec3 color, bool on_screen) {
	return on_screen ? color : color * (color * (color * 0.305306 + 0.682171) + 0.012523);
}

// See scatter_foliage.gdshader. A block that is there with the detail of its chunk
// only (its mesh is drawn a trace narrower than high, ScatterRings.PASSING)
// shrinks away before the last ring round the camera ends
float shown(vec3 origin, float size, float across) {
	float away = distance(view_from, origin);
	float gone = min(gone_at, gone_per_metre * size);
	if (drawn_from > 0.0 && across < size * 0.999) {
		gone = min(gone, drawn_to);
	}
	return step(drawn_from, away) * (1.0 - step(drawn_to, away)) * (1.0 - smoothstep(gone * 0.85, gone, away));
}

void vertex() {
	float size = length(MODEL_MATRIX[1].xyz);
	vec3 origin = MODEL_MATRIX[3].xyz;
	mat3 turn = mat3(MODEL_MATRIX) / max(size, 0.0001);

	// Every face is flat, so each one can have the picture laid on it squarely:
	// one read does what a projection from three sides would need three for
	vec3 along = abs(NORMAL.y) > 0.98 ? normalize(cross(vec3(0.0, 0.0, 1.0), NORMAL)) : normalize(cross(vec3(0.0, 1.0, 0.0), NORMAL));
	vec3 across = cross(NORMAL, along);
	// Drawn out along the level, like the beds the rock was laid down in. (On a
	// block as big as a house the plates are bigger too, or it looks like masonry)
	grain_uv = vec2(dot(VERTEX, along) * 0.6, dot(VERTEX, across)) * size / max(grain_metres, 0.7 * size);
	// Neither two faces nor two boulders of one mesh show the same piece of it
	vec2 own = fract(origin.xz * vec2(0.137, 0.173) + origin.zx * 0.071);
	grain_uv += NORMAL.xz * 0.7 + own;
	// Snow falls from above and takes no notice of the edges between the faces
	snow_uv = VERTEX.xz * size * 0.27 + own;

	// No two boulders are of quite the same tone
	pale = 0.9 + 0.2 * fract(own.x * 7.3 + own.y * 3.1);

	along_view = mat3(VIEW_MATRIX) * (turn * along);
	across_view = mat3(VIEW_MATRIX) * (turn * across);
	up_view = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	facing_up = (turn * NORMAL).y;
	foot = ((MODEL_MATRIX * vec4(VERTEX, 1.0)).y - origin.y) / max(size, 0.0001);
	VERTEX *= shown(origin, size, length(MODEL_MATRIX[0].xyz));
}

// How deep in a crack this is (x, 0 to 1) and how light the plate (y, -0.5 to
// 0.5), from the alpha of the picture
vec2 plate(float alpha) {
	return vec2(1.0 - smoothstep(0.1, 0.36, alpha), clamp((alpha - 0.4) / 0.6, 0.0, 1.0) - 0.5);
}

void fragment() {
	vec4 coarse = texture(grain_texture, grain_uv);
	vec4 fine = texture(grain_texture, grain_uv * vec2(6.3, 5.3) + vec2(0.31, 0.67));

	// Flat plates, as the rock of the ground has them, and only a breath of
	// grain on them: strong grain would make a pattern of patches of its own
	vec2 slab = plate(coarse.a);
	vec2 chip = plate(fine.a);
	float tone = slab.y * 0.55 + chip.y * 0.16 + (coarse.b - 0.5) * 0.35 + (fine.b - 0.5) * 0.3;
	vec3 rock = as_light(COLOR.rgb, OUTPUT_IS_SRGB) * pale * (1.0 + grain_contrast * tone);
	rock = mix(rock, crack_color.rgb, crack_amount * max(slab.x, chip.x * 0.15));
	// Lichen grows in small round patches, not where it stays wet
	float patch = coarse.b * 0.6 + fine.b * 0.4;
	rock = mix(rock, lichen_color.rgb * (0.8 + 0.4 * fine.b), lichen_amount * smoothstep(0.64, 0.69, patch) * smoothstep(-0.2, 0.3, facing_up) * smoothstep(0.1, 0.3, foot));
	rock *= 1.0 - damp * (1.0 - smoothstep(0.0, 0.16, foot + (coarse.b - 0.5) * 0.2));

	vec2 slope = (coarse.rg - 0.5) * 0.4 + (fine.rg - 0.5) * 0.25 + vec2(chip.y * 0.1, slab.y * 0.35);
	vec3 uneven = along_view * slope.x + across_view * slope.y;
	vec3 normal = NORMAL + uneven * relief;

	// Snow: on what faces up, spilling a hand's breadth over the rim of a
	// ledge. The wind keeps some of the top bare however much there is, so that
	// a boulder is still a boulder seen from above. (Most walls stay bare, and
	// where snow never comes to rest there is nothing to ask. How fine its noise
	// is to be is worked out before that: in a branch the GPU cannot tell)
	float cover = 0.0;
	vec2 snow_across = dFdx(snow_uv);
	vec2 snow_down = dFdy(snow_uv);
	if (snow > 0.0 && COLOR.a > 0.01) {
		float level = 0.5 * log2(max(dot(snow_across, snow_across), dot(snow_down, snow_down))) + log2(GRAIN_SIZE);
		float ragged = (textureLod(grain_texture, snow_uv, level).b - 0.5) * 1.3 + (fine.b - 0.5) * 0.3;
		float ledge = (facing_up - mix(1.12, 0.66, snow)) * 1.3 - (1.0 - COLOR.a) * 0.8;
		float rim = (COLOR.a - mix(1.1, 0.87, snow)) * 1.6 - 2.0 * step(facing_up, -0.25);
		float lying = max(ledge + ragged * 0.6, rim + ragged * 0.35);
		cover = smoothstep(0.0, 0.05, lying);
		// The rock beside it is in its shade, and wet; its own edge is thin and grey
		rock *= 1.0 - 0.3 * smoothstep(-0.15, 0.0, lying);
		rock = mix(rock, snow_color * mix(vec3(0.66, 0.72, 0.8), vec3(0.95), smoothstep(0.0, 0.25, lying)) * (0.93 + 0.12 * fine.b), cover);
		// Snow lies smooth and rounds the block off
		normal = mix(normal, NORMAL + up_view * 0.35 + uneven * 0.3, cover);
	}

	NORMAL = normalize(normal);
	ALBEDO = rock;
	// The light of the sky is the same from all sides (EnvironmentVisuals). What
	// comes back from the ground makes the difference: walls have more of it than
	// what lies open to the sky, or they would be black against the snow
	vec3 from_below = snow_light * (catches * (1.0 - max(facing_up, 0.0)));
	ROUGHNESS = mix(roughness_value, 0.92, cover);
	SPECULAR = mix(specular_value, 0.25, cover);
	BACKLIGHT = translucence * (1.0 - cover);
	EMISSION = (rock * from_below + glow * (0.6 + 0.8 * coarse.b)) * (1.0 - cover);
}
