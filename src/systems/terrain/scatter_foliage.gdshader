shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Trees, shrubs, snags, logs and tufts (ScatterMeshes.foliage_material). The
// mesh brings the colour; this adds the sway in the wind, the needles, the snow
// on the branches and a tone of its own for every tree.
//
// Vertex colour alpha is the snow the branch carries there: the more, the
// further in from the tips it reaches, with a ragged edge.
//
// Branches are single sheets, drawn from both sides: seen from below they are
// the dark inside of the tree.

uniform float wind_strength = 0.3;
uniform vec2 wind_direction = vec2(1.0, 0.0);
uniform float roughness_value = 0.92;

// See scatter_rock.gdshader
uniform sampler2D grain_texture : repeat_enable, filter_linear_mipmap;
uniform vec3 snow_color = vec3(0.86, 0.87, 0.89);
uniform float grain_contrast = 0.9;
// How far trees differ from one another
uniform float variation = 0.16;
// How far a tree's lowest branches reach, and the room a camera needs beside them
// (shares of its height)
const float BRANCHES = 0.3;
const float EYE_ROOM = 0.02;
// Where the climber is whom the camera follows (w: 1 while it is close behind)
uniform vec4 climber = vec4(0.0);

// Which of the things that a ring holds are drawn, in metres from where the rings
// are laid round (ScatterRings): between its edges, and only as far off as
// something of that size is worth drawing
uniform vec3 view_from = vec3(0.0);
uniform float drawn_from = 0.0;
uniform float drawn_to = 1000000.0;
uniform float gone_at = 1000000.0;
uniform float gone_per_metre = 1000000.0;

varying flat vec3 tint;
varying flat vec3 up_view;
varying flat float roof;
varying vec2 grain_uv;

// See scatter_rock.gdshader
vec3 as_light(vec3 color, bool on_screen) {
	return on_screen ? color : color * (color * (color * 0.305306 + 0.682171) + 0.012523);
}

// How much of a thing is drawn: all of it, or none; it shrinks away where it is
// gone. (The same distance for every look of it: each is drawn exactly once)
float shown(vec3 origin, float size) {
	float away = distance(view_from, origin);
	float gone = min(gone_at, gone_per_metre * size);
	return step(drawn_from, away) * (1.0 - step(drawn_to, away)) * (1.0 - smoothstep(gone * 0.85, gone, away));
}

void vertex() {
	// Unit-frame meshes: VERTEX.y is the height up the tree (0 base, 1 top)
	vec3 origin = MODEL_MATRIX[3].xyz;
	float size = length(MODEL_MATRIX[1].xyz);

	// The picture is laid along the slope of each bough and drawn out down it,
	// so that the grain runs with the needles (and up and down a trunk). UV.x is
	// 1 on a log, which lies along X
	vec3 trunk = UV.x > 0.5 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
	vec3 along = abs(dot(NORMAL, trunk)) > 0.98 ? trunk.yxz : normalize(cross(trunk, NORMAL));
	vec3 across = cross(NORMAL, along);
	grain_uv = vec2(dot(VERTEX, along) * 0.6, dot(VERTEX, across) * 0.24) * size + NORMAL.xz + fract(origin.xz * 0.137);

	float h = clamp(VERTEX.y, 0.0, 1.2);
	float gust = sin(TIME * 1.1 + origin.x * 0.13 + origin.z * 0.11) * 0.7
		+ sin(TIME * 2.7 + origin.x * 0.41 - origin.z * 0.37) * 0.3;
	float bend = h * h * wind_strength * (0.025 + 0.02 * gust);
	// All trees bend the same way, whichever way each one was turned
	vec3 push = vec3(wind_direction.x, 0.0, wind_direction.y) * mat3(MODEL_MATRIX) / max(size, 0.0001);
	VERTEX.xz += push.xz * bend;

	// A camera that comes in among the branches would see nothing but the inside
	// of one or two sheets: the tree draws in to its trunk to let it through, and
	// is gone while the camera is inside. (A log has nothing to draw in)
	vec3 eye = (CAMERA_POSITION_WORLD - origin) / max(size, 0.0001);
	// (In the sun's shadow map the tree stays as it is. That one is drawn without
	// perspective, by a camera so far up that every tree would be near it)
	bool follows = climber.w > 0.5 && PROJECTION_MATRIX[3][3] < 0.5;
	vec3 line = follows ? (climber.xyz - CAMERA_POSITION_WORLD) / max(size, 0.0001) : vec3(0.0);
	float spread = 1.0;
	// (Nearly every tree is too far from both to be asked)
	float reach = length(line) + (EYE_ROOM + BRANCHES) * 1.35;
	if (dot(eye.xz, eye.xz) < reach * reach) {
		float branches = EYE_ROOM + BRANCHES * (1.0 - clamp(eye.y, 0.0, 1.0));
		spread = eye.y > 1.0 ? 1.0 : smoothstep(branches, branches * 1.35, length(eye.xz));
		// The same for a tree between the camera and the climber, measured from its
		// trunk to the line from one to the other
		if (follows) {
			float at = clamp(-dot(eye.xz, line.xz) / max(dot(line.xz, line.xz), 0.0001), 0.0, 1.0);
			float height = eye.y + line.y * at;
			branches = EYE_ROOM + BRANCHES * (1.0 - clamp(height, 0.0, 1.0));
			float beside = height > 1.0 ? 1.0 : smoothstep(branches * 0.7, branches * 1.2, length(eye.xz + line.xz * at));
			// (one beside the climber or behind them hides nobody)
			spread = min(spread, mix(beside, 1.0, smoothstep(0.75, 0.95, at)));
		}
	}
	VERTEX.xz *= UV.x > 0.5 ? 1.0 : spread;
	VERTEX *= shown(origin, size);

	// Lighter or darker, and a little towards yellow or blue
	float pale = fract(sin(dot(floor(origin.xz * 4.0), vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
	float warm = fract(sin(dot(floor(origin.xz * 4.0), vec2(39.3461, 11.135))) * 24634.6345) - 0.5;
	tint = (1.0 + 2.0 * variation * pale) * (vec3(1.0) + variation * warm * vec3(1.4, 0.3, -1.2));
	roof = clamp((mat3(MODEL_MATRIX) * NORMAL).y / max(size, 0.0001) * 2.5, 0.0, 1.0);
	up_view = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
}

void fragment() {
	vec4 grain = texture(grain_texture, grain_uv);
	vec3 needles = as_light(COLOR.rgb, OUTPUT_IS_SRGB) * tint * (1.0 + grain_contrast * (grain.b - 0.5));
	float lying = COLOR.a + (grain.b - 0.5) * 0.8 - 0.37;
	float cover = smoothstep(0.0, 0.08, lying) * step(0.01, COLOR.a);
	// Thin and grey along its edge, uneven where it lies thick
	vec3 lying_snow = snow_color * mix(0.72, 0.97, smoothstep(0.0, 0.3, lying)) * (0.8 + 0.4 * grain.b);
	if (!FRONT_FACING && UV.y > 0.5) {
		// Grass and heather are lit like the round tuft they are part of
		NORMAL = -NORMAL;
	} else if (!FRONT_FACING) {
		// The underside of a bough
		needles *= mix(1.0, 0.45, roof);
		cover *= 1.0 - roof;
	}
	NORMAL = normalize(NORMAL + up_view * 0.5 * cover);
	ALBEDO = mix(needles, lying_snow, cover);
	ROUGHNESS = roughness_value;
	SPECULAR = 0.2;
	// Needles let some of the sun through
	BACKLIGHT = needles * 0.4 * (1.0 - cover);
}
