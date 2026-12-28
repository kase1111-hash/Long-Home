shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, depth_draw_always, shadows_disabled;

// The land round the mountain, from a few hundred metres to more than three
// kilometres away: rock faces and snow, forest, meadows, glaciers and a frozen
// lake, drawn per pixel from what HorizonRange puts on each vertex. COLOR holds
// the shares of rock, glacier ice and forest (the rest is snow), and in alpha
// how far the place stands out as a rib (1) or lies back as a gully (0).
//
// The mesh is coarse, so what makes it a mountainside is worked out here: ribs
// and gullies that run down the fall line, beds of rock with snow on their
// ledges, single trees at the edges of the forest. Whatever is finer than a
// pixel fades to its mean, so that nothing shimmers as the camera moves.
//
// This covers much of the screen, so a pixel works out only what is there: the
// rock where the land is steep enough to show some, ice, forest and lake where
// they lie. Three reads of the noise that the ground shader uses too, a fourth
// where there is rock.
//
// In a browser no shadow falls on it: nothing out here casts one, and those of
// the mountain end 180 m from the camera, where this hardly begins. On the
// desktop they reach further, and HorizonRange takes shadows_disabled out again.

// Four seamless noises: two broad ones, a fine grain, and thin ridges
uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable;

uniform vec4 rock_light : source_color = vec4(0.5, 0.48, 0.45, 1.0);
uniform vec4 rock_dark : source_color = vec4(0.3, 0.29, 0.28, 1.0);
uniform vec2 bed_dip = vec2(0.12, 0.05);
uniform float bed_height = 18.0;
// How white the trees are, 0 to 1
uniform float snow_on_trees = 0.5;
// The middle of the mountain, half way up, and its middle line: the way it runs
// (xz, unit length), how far to either end, and how much it rises for each metre
uniform vec3 middle = vec3(0.0);
uniform vec2 line_along = vec2(0.0, 1.0);
uniform float line_half = 0.0;
uniform float line_rise = 0.0;
// The lake: its middle, and the directions along and across it, divided by half
// its length and width
uniform vec2 lake_middle = vec2(0.0);
uniform vec2 lake_along = vec2(0.003, 0.0);
uniform vec2 lake_across = vec2(0.0, 0.005);
// The far edge melts into the haze between these distances from the middle line,
// and in any case before the camera sees no further
uniform float melt_from = 2950.0;
uniform float melt_at = 3420.0;
uniform vec4 haze_color : source_color = vec4(0.72, 0.81, 0.92, 1.0);
// 1 = all of it is to be seen, 0 = lost in the fog
uniform float fade : hint_range(0.0, 1.0) = 1.0;

varying vec3 ground_pos;
varying vec3 ground_normal;
// 0 on the land, more than 0 on the curtain behind it
varying float curtain;
// The way to a place from the nearest point of the middle line, how far along the
// line that point is, and the direction as an angle: 0 straight out to the side,
// a quarter turn beyond either end of the line (the same on both sides, so there
// is no leap in it)
varying vec3 out_there;
varying vec2 around;

// Pixels along the side of noise_map (TerrainGenerator.NOISE_SIZE)
const float MAP_SIZE = 256.0;
// The camera sees this far (player.tscn)
const float SIGHT = 6000.0;


void vertex() {
	// Behind the land hangs a curtain (its normals point down): the bank of haze
	// that a fog puts below the sky. On a clear day it is folded away
	curtain = 0.0;
	if (NORMAL.y < 0.0) {
		curtain = 1.0;
		if (fade > 0.999) {
			VERTEX.y = middle.y - 2000.0;
		}
		// From one end of a long mountain it would hang too far off at the other
		vec2 off = VERTEX.xz - CAMERA_POSITION_WORLD.xz;
		VERTEX.xz -= off * max(1.0 - 0.96 * SIGHT / max(length(off), 1.0), 0.0);
	}
	ground_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	ground_normal = mat3(MODEL_MATRIX) * NORMAL;
	vec2 from_middle = ground_pos.xz - middle.xz;
	float along = clamp(dot(from_middle, line_along), -line_half, line_half);
	out_there = vec3(from_middle.x - line_along.x * along, ground_pos.y - middle.y - line_rise * along, from_middle.y - line_along.y * along);
	float beyond = dot(out_there.xz, line_along);
	float aside = dot(out_there.xz, vec2(line_along.y, -line_along.x));
	around = vec2(atan(beyond, max(abs(aside), 0.01)), along);
}


// The noises spread over size metres. level says how fine they are to be: the
// step of the mipmaps for a picture one metre wide
vec4 noise(vec2 at, float size, float level) {
	return textureLod(noise_map, at / size, level - log2(size));
}


// From 0 at from up to 1 at to
float rise(float from, float to, float x) {
	return clamp((x - from) / (to - from), 0.0, 1.0);
}


// Three numbers as good as random for a bed of the rock (see by_number() in
// terrain_ground.gdshader)
vec3 by_number(float n) {
	float h = fract(n * 0.7549 + 0.31);
	h *= h + 33.33;
	return fract(h * h * vec3(2.0, 3.7, 5.3));
}


// Rows of conifers one behind the other, as they stand on a slope seen from the
// mountain. at counts trees along the row and rows up the slope; wood is how
// much of the place is forest. Gives the height on the tree (0 foot, 1 top) and
// its tone, and in z whether there is a tree at all
vec3 conifers(vec2 at, float wood) {
	float row = floor(at.y);
	// A tree is up to two rows high, and stands somewhere in its own: the ones in
	// front first, then those behind
	for (int k = 2; k >= 0; k--) {
		float own_row = row - float(k);
		float along = at.x + fract(own_row * 0.618) * 7.0;
		float own = floor(along);
		// Three numbers as good as random, for this tree alone
		float h = fract(own * 0.1031 + own_row * 0.7193);
		h *= h + 33.33;
		vec3 random = fract(h * h * vec3(2.0, 3.7, 5.3));
		float up = (at.y - own_row - fract(random.x * 7.3 + random.z)) / (1.1 + 0.9 * random.y);
		// Boughs in layers, each wider at its lower edge
		float across = abs(along - own - 0.5 + (random.x - 0.5) * 0.3);
		if (random.z < wood && up > 0.0 && across < (1.0 - up) * (0.5 - 0.16 * fract(up * 4.0))) {
			return vec3(up, random.y, 1.0);
		}
	}
	return vec3(0.0);
}


void fragment() {
	vec3 p = ground_pos;
	vec3 round_normal = ground_normal;
	vec3 across = dFdx(VERTEX);
	vec3 down = dFdy(VERTEX);
	// Metres of ground under this pixel, between its longer and its shorter side
	float px = max(sqrt(sqrt(dot(across, across) * dot(down, down))), 0.01);
	float level = max(log2(px) + log2(MAP_SIZE), log2(83.0));
	float far = length(VERTEX);

	// The flat face of the triangle: the land is drawn in facets, softened
	vec3 face = mat3(INV_VIEW_MATRIX) * cross(across, down);
	face *= dot(face, round_normal) < 0.0 ? -1.0 : 1.0;
	float face_size = dot(face, face);
	face = face_size > 0.0 ? face * inversesqrt(face_size) : round_normal;
	vec3 blunt = normalize(mix(round_normal, face, 0.55));

	// The way the ground falls here, one of twelve directions: facets that fall
	// the same way share their ribs and gullies
	vec2 slope = abs(face.xz);
	vec2 fall = slope.y < slope.x ? vec2(0.866, 0.5) : vec2(0.5, 0.866);
	fall = slope.y < 0.268 * slope.x ? vec2(1.0, 0.0) : fall;
	fall = slope.x < 0.268 * slope.y ? vec2(0.0, 1.0) : fall;
	fall *= vec2(face.x < 0.0 ? -1.0 : 1.0, face.z < 0.0 ? -1.0 : 1.0);
	// (Level ice falls nowhere. What the rounding leaves over there points another
	// way at every pixel, and would speckle it)
	fall = slope.x + slope.y < 0.004 ? vec2(1.0, 0.0) : fall;

	vec4 broad = noise(p.xz, 1130.0, level);
	vec4 patches = noise(vec2(p.x * 0.8 - p.z * 0.6, p.x * 0.6 + p.z * 0.8), 270.0, level);
	// Drawn out down the slope
	vec2 on_face = vec2(p.z * fall.x - p.x * fall.y, p.y * 1.3 - dot(p.xz, fall) * 0.4);
	vec4 grain = noise(on_face * vec2(1.0, 0.3) + fall * 33.0, 83.0, level);

	// ------------------------------------------------------------------ rock
	float steep = sqrt(max(1.0 - blunt.y * blunt.y, 0.0)) / max(blunt.y, 0.05);
	float crest = COLOR.a;
	float edge = clamp(px * 0.03, 0.015, 0.12);
	float rock = 0.0;
	vec3 albedo = vec3(0.0);
	vec3 normal = vec3(0.0);
	if (COLOR.r > 0.02) {
		vec4 ribs = noise(on_face * vec2(1.0, 0.2) + fall * 71.0, 260.0, level);
		float hold = 0.8 * COLOR.r + 0.45 * steep + 1.7 * ribs.r + 0.7 * patches.g + 0.7 * grain.r + 0.3 * crest - 2.18;
		rock = rise(0.5 - edge, 0.5 + edge, hold);
		// Snow lies on the ledges between the beds
		float bed = (p.y + dot(p.xz, bed_dip) + 24.0 * (patches.r - 0.5)) / bed_height;
		float bed_id = floor(bed);
		float in_bed = bed - bed_id;
		float bed_px = min(px / bed_height, 1.0);
		vec3 bed_random = by_number(bed_id);
		float ledge = rise(0.55 - bed_px, 0.6 + bed_px, in_bed + 0.9 * (grain.g - 0.5)) * step(0.45, bed_random.x);
		rock *= 1.0 - 0.85 * ledge * (1.0 - rise(0.75, 1.1, hold)) * (1.0 - rise(0.25, 0.7, bed_px));

		float tone = 0.35 * bed_random.y + 0.7 * grain.r + 0.5 * ribs.g + 0.5 * patches.r + 0.25 * crest - 0.825;
		albedo = mix(rock_dark.rgb, rock_light.rgb, clamp(tone, 0.0, 1.0)) * (0.52 + 0.4 * grain.g);
		// Under a thick bed lies a shadow, broken off where the face is worn smooth
		float under = (1.0 - rise(0.04, 0.2 + bed_px, in_bed)) * step(0.6, bed_random.z) * rise(0.45, 0.6, grain.b * 0.4 + ribs.b * 0.6);
		albedo *= rock * (1.0 - 0.4 * under * (1.0 - rise(0.2, 0.6, bed_px)));
		normal = normalize(face + vec3(-fall.y, 0.0, fall.x) * ((ribs.g - 0.5) * 1.8 + (grain.g - 0.5) * 1.2)) * rock;
	}

	// ------------------------------------------------------------------ snow
	if (rock < 1.0) {
		// (Snow lies over the edges between the facets, so nothing that changes
		// with the way they fall shows on it)
		vec3 snow_color = vec3(0.735, 0.74, 0.75) * (0.62 + 0.3 * broad.r + 0.36 * patches.b);
		// Old snow in the hollows, greyer
		snow_color *= mix(vec3(0.88, 0.905, 0.935), vec3(1.0), smoothstep(0.35, 0.6, patches.r * 0.6 + broad.g * 0.4 + 0.25 * (crest - 0.6)));
		albedo += snow_color * (1.0 - rock);
		normal += normalize(mix(round_normal, face, 0.3) + vec3(patches.r - 0.5, 0.0, patches.g - 0.5) * 0.9) * (1.0 - rock);
	}
	float rough = mix(0.82, 0.92, rock);
	float shine = mix(0.3, 0.35, rock);

	// --------------------------------------------------------------- glacier
	// Ice shows where it breaks over a step: bands of crevasses across the flow
	float ice_share = COLOR.g * (1.0 - 0.7 * rock);
	if (ice_share > 0.35) {
		float band = (p.y + 60.0 * (patches.r - 0.5)) / 17.0;
		float crevasse = rise(0.55, 0.65 + px * 0.05, fract(band)) * (1.0 - rise(3.0, 9.0, px));
		float broken = smoothstep(0.42, 0.58, patches.g * 0.6 + broad.g * 0.4 + 0.25 * (steep - 0.5));
		float ice = smoothstep(0.35, 0.5, ice_share) * broken * 0.85;
		albedo = mix(albedo, mix(vec3(0.66, 0.74, 0.80), vec3(0.34, 0.46, 0.55), crevasse * 0.8), ice);
		normal = mix(normal, blunt, ice * 0.7);
	}

	vec2 to_lake = p.xz - lake_middle;
	float shore = length(vec2(dot(to_lake, lake_along), dot(to_lake, lake_across))) + 0.5 * (patches.r - 0.5) + 0.16 * (broad.g - 0.5);

	// ---------------------------------------------------------------- forest
	float wood = COLOR.b * (1.0 - 0.6 * rock) * rise(1.02, 1.12, shore);
	if (wood > 0.02) {
		// Trees are drawn as they are seen from the mountain. Rows of them lie on
		// the slope at equal steps of height; their size doubles now and then with
		// the distance, so that they stay a few pixels high
		float away = length(out_there.xz);
		float ragged = clamp(wood * 1.5 - 0.25 + 1.2 * (patches.r - 0.5), 0.0, 1.0);
		// Close by, or on the first slopes below the rim, the pattern would show
		// that it is flat. Real trees stand there, and between them there is little
		// but snow and undergrowth
		float open = 1.0 - rise(260.0, 420.0, far) * rise(450.0, 650.0, away);
		// All of them together, once they are too small to make out
		vec3 tree_color = mix(vec3(0.085, 0.12, 0.09), vec3(0.17, 0.2, 0.17), snow_on_trees) * (0.3 + 0.9 * grain.g + 0.5 * patches.b);
		float covered = smoothstep(0.25, 0.55, ragged + 0.6 * (patches.a - 0.5)) * (1.0 - 0.7 * open);
		float seen = (1.0 - smoothstep(1230.0, 2770.0, far)) * (1.0 - open);
		if (seen > 0.0) {
			float reach = exp2(floor(log2(away) + 0.35 * (patches.g - 0.5)));
			// (Along the mountain the trees stand as far apart as in the middle of
			// such a step)
			float tree_at = around.x * reach / 6.2 + around.y / 9.3;
			vec3 tree = conifers(vec2(tree_at, out_there.y / away * reach / 6.4), ragged);
			vec3 own_color = mix(vec3(0.075, 0.115, 0.085), vec3(0.15, 0.20, 0.125), tree.y) * (0.55 + 0.75 * tree.x);
			float dusted = snow_on_trees * smoothstep(0.35, 0.9, tree.x + 0.5 * (tree.y - 0.5));
			own_color = mix(own_color, vec3(0.70, 0.74, 0.78), dusted * 0.55);
			tree_color = mix(tree_color, own_color, seen);
			covered = mix(covered, tree.z, seen);
			// Between the trees lies their shade
			albedo *= 1.0 - 0.38 * ragged * seen;
		}
		albedo = mix(albedo, tree_color, covered);
		normal = mix(normal, blunt + vec3(0.0, 0.5, 0.0), covered);
		rough = mix(rough, 0.95, covered);
		shine = mix(shine, 0.15, covered);
	}

	// ------------------------------------------------------------------ lake
	if (shore < 1.0 + edge) {
		// Frozen over: swept ice between fields of snow
		float lake = 1.0 - rise(1.0 - edge, 1.0 + edge, shore);
		float swept = smoothstep(0.43, 0.52, patches.r * 0.55 + broad.g * 0.45 + 0.12 * (grain.r - 0.5));
		vec3 frozen = mix(vec3(0.70, 0.72, 0.75), vec3(0.20, 0.31, 0.38), swept);
		frozen = mix(frozen, vec3(0.42, 0.52, 0.58), swept * smoothstep(0.55, 0.7, patches.a));
		albedo = mix(albedo, frozen, lake);
		normal = mix(normal, vec3(0.0, 1.0, 0.0), lake);
		rough = mix(rough, mix(0.8, 0.35, swept), lake);
	}

	// The light of the sky is the same from everywhere in this game. On a face in
	// the shade that would leave nothing to see of its facets: one that looks up
	// gets a little more of it, and so does one that looks to one side
	albedo *= 0.94 + 0.34 * (blunt.y - 0.7) + 0.13 * dot(blunt.xz, vec2(0.6, -0.8));

	// ------------------------------------------------------------------ haze
	// In fog what is far off takes the colour of the haze, and where it stands
	// above the horizon the sky comes through: the sky has never quite the colour
	// of the haze, and a ridge must not show against it. What is near is left to
	// the fog alone, like the terrain beside it. On a clear day the same happens
	// where the land ends; and where the camera sees no further all of it goes.
	// (The land is drawn after the sky, from the inside outwards, and hides what
	// lies behind it: so there is only the sky to come through. Where next to
	// nothing is left of it, it does not hide the clouds either)
	float lost = (1.0 - fade) * smoothstep(200.0, 800.0, far);
	float melted = max(smoothstep(melt_from, melt_at, length(out_there.xz)), lost);
	float above = 0.0;
	if (melted > 0.0) {
		above = smoothstep(-0.11, 0.0, (INV_VIEW_MATRIX * vec4(VERTEX / far, 0.0)).y);
	}
	// The curtain ends at the horizon in any weather, and gathers with the fog. The
	// land hides it, so where the land goes for being too far away the curtain takes
	// its place: the bare sky down there would be darker than the haze
	float gone = curtain > 0.0 ? 1.0 : smoothstep(0.78 * SIGHT, 0.97 * SIGHT, far);
	float left = (1.0 - gone) * (1.0 - above * melted);
	ALPHA = left + gone * (1.0 - above) * lost;
	if (ALPHA < 0.05) {
		discard;
	}
	melted = mix(1.0, melted, left / ALPHA);
	ALBEDO = albedo * (1.0 - melted);
	EMISSION = haze_color.rgb * melted;
	NORMAL = normalize(mat3(VIEW_MATRIX) * normal);
	ROUGHNESS = rough;
	SPECULAR = shine * (1.0 - melted);
}
