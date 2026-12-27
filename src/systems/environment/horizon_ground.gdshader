shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, depth_draw_always;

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
// Four texture reads a pixel, of the noise that the ground shader uses too.

// Four seamless noises: two broad ones, a fine grain, and thin ridges
uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable;

uniform vec4 rock_light : source_color = vec4(0.5, 0.48, 0.45, 1.0);
uniform vec4 rock_dark : source_color = vec4(0.3, 0.29, 0.28, 1.0);
uniform vec2 bed_dip = vec2(0.12, 0.05);
uniform float bed_height = 18.0;
// How white the trees are, 0 to 1
uniform float snow_on_trees = 0.5;
// The middle of the square, half way up the mountain
uniform vec3 middle = vec3(0.0);
// The lake: its middle, and the directions along and across it, divided by half
// its length and width
uniform vec2 lake_middle = vec2(0.0);
uniform vec2 lake_along = vec2(0.003, 0.0);
uniform vec2 lake_across = vec2(0.0, 0.005);
// The far edge melts into the haze between these distances from the middle
uniform float melt_from = 2950.0;
uniform float melt_at = 3420.0;
uniform vec4 haze_color : source_color = vec4(0.72, 0.81, 0.92, 1.0);
// 1 = all of it is to be seen, 0 = lost in the fog
uniform float fade : hint_range(0.0, 1.0) = 1.0;

varying vec3 ground_pos;
varying vec3 ground_normal;
// 0 on the land, more than 0 on the curtain behind it
varying float curtain;


void vertex() {
	// Behind the land hangs a curtain (its normals point down): the bank of haze
	// that a fog puts below the sky. On a clear day it is folded away
	curtain = NORMAL.y < 0.0 ? 1.0 : 0.0;
	if (curtain > 0.0 && fade > 0.999) {
		VERTEX.y = middle.y - 2000.0;
	}
	ground_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	ground_normal = mat3(MODEL_MATRIX) * NORMAL;
}


// The noises spread over size metres, as fine as a pixel of px metres shows them
vec4 noise(vec2 at, float size, float px) {
	return textureLod(noise_map, at / size, log2(max(px / size * float(textureSize(noise_map, 0).x), 1.0)));
}


vec3 hash3(vec2 cell) {
	vec3 h = fract(vec3(cell.xyx) * vec3(0.1031, 0.1030, 0.0973));
	h += dot(h, h.yxz + 33.33);
	return fract((h.xxy + h.yzz) * h.zyx);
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
		vec3 h = hash3(vec2(floor(along), own_row));
		float up = (at.y - own_row - fract(h.x * 7.3 + h.z)) / (1.1 + 0.9 * h.y);
		if (h.x < wood && up > 0.0) {
			float across = abs(fract(along) - 0.5 + (h.z - 0.5) * 0.3);
			// Boughs in layers, each wider at its lower edge
			float layer = 1.0 - fract(up * 4.0);
			if (up < 1.0 && across < (1.0 - up) * (0.34 + 0.16 * layer)) {
				return vec3(up, h.y, 1.0);
			}
		}
	}
	return vec3(0.0);
}


void fragment() {
	vec3 p = ground_pos;
	vec3 round_normal = normalize(ground_normal);
	vec3 across = dFdx(VERTEX);
	vec3 down = dFdy(VERTEX);
	float across_size = length(across);
	float down_size = length(down);
	// Metres of ground under this pixel, between its longer and its shorter side
	float px = max(sqrt(max(across_size, down_size) * min(across_size, down_size)), 0.01);
	float far = length(VERTEX);

	// The flat face of the triangle: the land is drawn in facets, softened
	vec3 face = (INV_VIEW_MATRIX * vec4(cross(across, down), 0.0)).xyz;
	face *= dot(face, round_normal) < 0.0 ? -1.0 : 1.0;
	face = length(face) > 0.0 ? normalize(face) : round_normal;
	vec3 blunt = normalize(mix(round_normal, face, 0.55));

	// The way the ground falls here, one of twelve directions: facets that fall
	// the same way share their ribs and gullies
	// (Level ice falls nowhere: both are 0 there, and atan has no answer to that)
	float sector = floor(atan(face.z, face.x + 0.00001) / 0.5236 + 0.5) * 0.5236;
	vec2 fall = vec2(cos(sector), sin(sector));
	vec2 level = vec2(-fall.y, fall.x);

	vec4 broad = noise(p.xz, 1130.0, px);
	vec4 patches = noise(vec2(p.x * 0.8 - p.z * 0.6, p.x * 0.6 + p.z * 0.8), 270.0, px);
	// Drawn out down the slope
	vec2 on_face = vec2(dot(p.xz, level), p.y * 1.3 - dot(p.xz, fall) * 0.4);
	vec4 ribs = noise(on_face * vec2(1.0, 0.2) + fall * 71.0, 260.0, px);
	vec4 grain = noise(on_face * vec2(1.0, 0.3) + fall * 33.0, 83.0, px);

	// ---------------------------------------------------------------- shares
	float steep = sqrt(max(1.0 - blunt.y * blunt.y, 0.0)) / max(blunt.y, 0.05);
	float crest = COLOR.a;
	float hold = 0.8 * COLOR.r + 0.45 * (steep - 1.0) + 1.7 * (ribs.r - 0.5) + 0.7 * (patches.g - 0.5) + 0.7 * (grain.r - 0.5) + 0.3 * (crest - 0.6);
	float edge = clamp(px * 0.03, 0.015, 0.12);
	float rock = smoothstep(0.5 - edge, 0.5 + edge, hold) * step(0.02, COLOR.r);
	// Snow lies on the ledges between the beds
	float bed = (p.y + dot(p.xz, bed_dip) + 24.0 * (patches.r - 0.5)) / bed_height;
	float in_bed = fract(bed);
	float bed_px = clamp(px / bed_height, 0.0, 1.0);
	vec3 bed_random = hash3(vec2(floor(bed), 7.0));
	float ledge = smoothstep(0.55 - bed_px, 0.6 + bed_px, in_bed + 0.9 * (grain.g - 0.5)) * step(0.45, bed_random.x);
	rock *= 1.0 - 0.85 * ledge * (1.0 - smoothstep(0.75, 1.1, hold)) * (1.0 - smoothstep(0.25, 0.7, bed_px));

	vec2 to_lake = p.xz - lake_middle;
	float shore = length(vec2(dot(to_lake, lake_along), dot(to_lake, lake_across))) + 0.5 * (patches.r - 0.5) + 0.16 * (broad.g - 0.5);
	float lake = 1.0 - smoothstep(1.0 - edge, 1.0 + edge, shore);

	// ------------------------------------------------------------------ snow
	// (Snow lies over the edges between the facets, so nothing that changes
	// with the way they fall shows on it)
	vec3 snow_color = vec3(0.735, 0.74, 0.75) * (0.95 + 0.3 * (broad.r - 0.5) + 0.36 * (patches.b - 0.5));
	// Old snow in the hollows, greyer
	snow_color *= mix(vec3(0.88, 0.905, 0.935), vec3(1.0), smoothstep(0.35, 0.6, patches.r * 0.6 + broad.g * 0.4 + 0.25 * (crest - 0.6)));
	vec3 snow_normal = normalize(mix(round_normal, face, 0.3) + vec3(patches.r - 0.5, 0.0, patches.g - 0.5) * 0.9);

	// ------------------------------------------------------------------ rock
	float tone = 0.2 + 0.35 * (bed_random.y - 0.5) + 0.7 * (grain.r - 0.5) + 0.5 * (ribs.g - 0.5) + 0.5 * (patches.r - 0.5) + 0.25 * crest;
	vec3 rock_color = mix(rock_dark.rgb, rock_light.rgb, clamp(tone, 0.0, 1.0)) * (0.52 + 0.4 * grain.g);
	// Under a thick bed lies a shadow, broken off where the face is worn smooth
	float under = (1.0 - smoothstep(0.04, 0.2 + bed_px, in_bed)) * step(0.6, bed_random.z) * smoothstep(0.45, 0.6, grain.b * 0.4 + ribs.b * 0.6);
	rock_color *= 1.0 - 0.4 * under * (1.0 - smoothstep(0.2, 0.6, bed_px));
	vec3 rock_normal = normalize(face + vec3(level.x, 0.0, level.y) * (ribs.g - 0.5) * 1.8 + vec3(level.x, 0.0, level.y) * (grain.g - 0.5) * 1.2);

	vec3 albedo = mix(snow_color, rock_color, rock);
	vec3 normal = normalize(mix(snow_normal, rock_normal, rock));
	float rough = mix(0.82, 0.92, rock);
	float shine = mix(0.3, 0.35, rock);

	// --------------------------------------------------------------- glacier
	// Ice shows where it breaks over a step: bands of crevasses across the flow
	float ice_share = COLOR.g * (1.0 - 0.7 * rock);
	float band = (p.y + 60.0 * (patches.r - 0.5)) / 17.0;
	float crevasse = smoothstep(0.55, 0.65 + px * 0.05, fract(band)) * (1.0 - smoothstep(3.0, 9.0, px));
	float broken = smoothstep(0.42, 0.58, patches.g * 0.6 + broad.g * 0.4 + 0.25 * (steep - 0.5));
	vec3 ice_color = mix(vec3(0.66, 0.74, 0.80), vec3(0.34, 0.46, 0.55), crevasse * 0.8);
	float ice = smoothstep(0.35, 0.5, ice_share) * broken * 0.85;
	albedo = mix(albedo, ice_color, ice);
	normal = normalize(mix(normal, blunt, ice * 0.7));

	// ---------------------------------------------------------------- forest
	float wood = COLOR.b * (1.0 - 0.6 * rock) * smoothstep(1.02, 1.12, shore);
	if (wood > 0.02) {
		// Trees are drawn as they are seen from the mountain. Rows of them lie on
		// the slope at equal steps of height; their size doubles now and then with
		// the distance, so that they stay a few pixels high
		vec3 from_middle = p - middle;
		float away = length(from_middle.xz);
		float reach = exp2(floor(log2(away) + 0.35 * (patches.g - 0.5)));
		float around = atan(from_middle.z, from_middle.x);
		vec2 at = vec2(around * floor(reach / 6.2) , from_middle.y / away * reach / 6.4);
		float ragged = clamp(wood * 1.5 - 0.25 + 1.2 * (patches.r - 0.5), 0.0, 1.0);
		vec3 tree = conifers(at, ragged);
		float seen = 1.0 - smoothstep(1.6, 3.6, far * 0.0013);
		// Close by, or on the first slopes below the rim, the pattern would show
		// that it is flat. Real trees stand there, and between them there is little
		// but snow and undergrowth
		float open = 1.0 - smoothstep(260.0, 420.0, far) * smoothstep(450.0, 650.0, away);
		seen *= 1.0 - open;
		vec3 green = mix(vec3(0.075, 0.115, 0.085), vec3(0.15, 0.20, 0.125), tree.y);
		vec3 tree_color = green * (0.55 + 0.75 * tree.x);
		float dusted = snow_on_trees * smoothstep(0.35, 0.9, tree.x + 0.5 * (tree.y - 0.5));
		tree_color = mix(tree_color, vec3(0.70, 0.74, 0.78), dusted * 0.55);
		// All of them together, once they are too small to make out
		vec3 mean_color = mix(vec3(0.085, 0.12, 0.09), vec3(0.17, 0.2, 0.17), snow_on_trees) * (0.75 + 0.9 * (grain.g - 0.5) + 0.5 * patches.b);
		float canopy = smoothstep(0.25, 0.55, ragged + 0.6 * (patches.a - 0.5)) * (1.0 - 0.7 * open);
		tree_color = mix(mean_color, tree_color, seen);
		float covered = mix(canopy, tree.z, seen);
		// Between the trees lies their shade
		albedo *= mix(1.0, 0.62, ragged * seen);
		albedo = mix(albedo, tree_color, covered);
		normal = normalize(mix(normal, blunt + vec3(0.0, 0.5, 0.0), covered));
		rough = mix(rough, 0.95, covered);
		shine = mix(shine, 0.15, covered);
	}

	// ------------------------------------------------------------------ lake
	if (lake > 0.0) {
		// Frozen over: swept ice between fields of snow
		float swept = smoothstep(0.43, 0.52, patches.r * 0.55 + broad.g * 0.45 + 0.12 * (grain.r - 0.5));
		vec3 frozen = mix(vec3(0.70, 0.72, 0.75), vec3(0.20, 0.31, 0.38), swept);
		frozen = mix(frozen, vec3(0.42, 0.52, 0.58), swept * smoothstep(0.55, 0.7, patches.a));
		albedo = mix(albedo, frozen, lake);
		normal = normalize(mix(normal, vec3(0.0, 1.0, 0.0), lake));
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
	// the fog alone, like the terrain beside it.
	// (The land is drawn after the sky, from the inside outwards, and hides what
	// lies behind it: so there is only the sky to come through. Where next to
	// nothing is left of it, it does not hide the clouds either)
	float lost = (1.0 - fade) * smoothstep(200.0, 800.0, far);
	float melted = max(smoothstep(melt_from, melt_at, length(p.xz - middle.xz)), lost);
	float above = smoothstep(-0.11, 0.0, normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz).y);
	ALPHA = 1.0 - above * lost;
	// The curtain ends at the horizon in any weather, and gathers with the fog
	if (curtain > 0.0) {
		ALPHA = (1.0 - above) * lost;
	}
	if (ALPHA < 0.05) {
		discard;
	}
	ALBEDO = albedo * (1.0 - melted);
	EMISSION = haze_color.rgb * melted;
	NORMAL = normalize((VIEW_MATRIX * vec4(normal, 0.0)).xyz);
	ROUGHNESS = rough;
	SPECULAR = shine * (1.0 - melted);
}
