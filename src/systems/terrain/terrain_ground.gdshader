shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// The ground of the mountain, drawn per pixel from what TerrainGenerator puts
// on each vertex: COLOR holds the shares of rock, ice, scree and earth (what
// is missing to one is snow), UV the traits of the place (x: snow caught on
// the rock; y: the kind of snow, or below zero how wet the ground is).
//
// The shares are interpolated over 2 m cells, so by themselves they would
// give a blur. Here noise is added to them and the strongest wins: a crisp,
// ragged border that never wanders more than about 0.8 m from the middle
// between two cells, so the ground under the boots is what it looks like.
//
// Seven texture reads a pixel, eight on ice. Stones, blocks and cracks are not
// textures but cells worked out in place, sharp at any distance; everything
// finer than a pixel fades to its mean, so that nothing shimmers as the camera
// moves.

// Four seamless noises: two broad ones, a fine grain, and thin ridges
uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable;
// What the wind does to snow, as slopes: ripples in rg, drifts in ba
uniform sampler2D wind_map : filter_linear_mipmap, repeat_enable;

// MountainPalette of the mountain that is loaded
uniform vec4 rock_light : source_color = vec4(0.5, 0.48, 0.45, 1.0);
uniform vec4 rock_dark : source_color = vec4(0.3, 0.29, 0.28, 1.0);
uniform vec4 scree_color : source_color = vec4(0.47, 0.45, 0.42, 1.0);
uniform vec4 soil_color : source_color = vec4(0.33, 0.29, 0.23, 1.0);
uniform vec4 lichen_color : source_color = vec4(0.52, 0.53, 0.34, 1.0);
uniform vec4 grass_color : source_color = vec4(0.55, 0.46, 0.31, 1.0);
uniform float bed_height = 3.0;
uniform vec2 bed_dip = vec2(0.12, 0.05);
// 0 = nothing grows here, 1 = turf and lichen wherever they find a hold
uniform float growth : hint_range(0.0, 1.0) = 0.0;
// Where the prevailing wind blows to (xz, unit length)
uniform vec2 wind_direction = vec2(1.0, 0.0);

varying vec3 ground_pos;
varying vec3 ground_normal;


void vertex() {
	ground_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	ground_normal = mat3(MODEL_MATRIX) * NORMAL;
}


// The noises spread over size metres, as fine as a pixel of px metres shows
// them. (Left to itself the GPU takes the step from one pixel to the next for
// it, which is wild where the view changes from the top to the side)
vec4 noise(vec2 at, float size, float px) {
	return textureLod(noise_map, at / size, log2(px / size * float(textureSize(noise_map, 0).x)));
}


// The marks of the wind, uv being the place in pictures of size metres. A slope
// is mostly seen at a slant, a pixel far longer than it is wide: slant metres
// lie between the two, or the drifts would blur away a few steps off. (Not left
// to anisotropic filtering: on the aprons, which hang straight down, a pixel
// has no width on this map, and a software renderer may never finish it)
vec4 wind_marks(vec2 uv, float size, float slant) {
	return textureLod(wind_map, uv, log2(slant / size * float(textureSize(wind_map, 0).x)));
}


vec3 hash3(vec2 cell) {
	vec3 h = fract(vec3(cell.xyx) * vec3(0.1031, 0.1030, 0.0973));
	h += dot(h, h.yxz + 33.33);
	return fract((h.xxy + h.yzz) * h.zyx);
}


// Irregular cells about one unit across. Gives three random numbers for the
// cell p lies in; edge is the distance to its border, middle the way to its
// middle. Where seen is 0 they are too small to make out and not worked out
vec3 cells(vec2 p, float seen, out float edge, out vec2 middle) {
	edge = 0.5;
	middle = vec2(0.0);
	if (seen <= 0.0) {
		return vec3(0.5);
	}
	vec2 base = floor(p);
	vec2 inside = p - base;
	float nearest = 9.0;
	float second = 9.0;
	vec2 to_nearest = vec2(0.0);
	vec2 to_second = vec2(1.0);
	vec3 id = vec3(0.0);
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 step_to = vec2(float(x), float(y));
			vec3 h = hash3(base + step_to);
			vec2 to = step_to + 0.1 + 0.8 * h.xy - inside;
			float d = dot(to, to);
			if (d < nearest) {
				second = nearest;
				to_second = to_nearest;
				nearest = d;
				to_nearest = to;
				id = h;
			} else if (d < second) {
				second = d;
				to_second = to;
			}
		}
	}
	middle = to_nearest;
	edge = 0.5 * (second - nearest) / max(length(to_second - to_nearest), 0.001);
	return id;
}


// 1 on a line of half width w round 0, thinned out when it is finer than a pixel
float line(float d, float w, float px) {
	float drawn = max(w, px * 0.7);
	return (1.0 - smoothstep(drawn * 0.5, drawn, d)) * min(w / drawn, 1.0);
}


// Shade that fades out over w from where d is 0, thinned out in the same way
float shade(float d, float w, float px) {
	float drawn = max(w, px);
	return (1.0 - smoothstep(0.0, drawn, d)) * min(w / drawn, 1.0);
}


void fragment() {
	vec3 p = ground_pos;
	vec3 round_normal = normalize(ground_normal);
	vec3 across = dFdx(VERTEX);
	vec3 down = dFdy(VERTEX);
	// Metres of ground under this pixel, and metres to it
	float px = max(length(across), length(down));
	float slant = max(sqrt(px * min(length(across), length(down))), 0.0005);
	float far = length(VERTEX);

	// The flat face of the triangle: rock is drawn with it, in facets
	vec3 face = (INV_VIEW_MATRIX * vec4(cross(across, down), 0.0)).xyz;
	face *= dot(face, round_normal) < 0.0 ? -1.0 : 1.0;
	// Only the aprons under the edges of a chunk hang straight down. They have
	// to look like the ground they hang from wherever a line of one shows. (A
	// triangle seen exactly from its edge has no face to work out either)
	if (abs(face.y) <= 0.02 * length(face)) {
		face = round_normal;
	}
	face = normalize(face);

	// Where on the rock this is: looked at from above, or from the side when
	// the face is steep. Nearly every triangle has one answer, so there is no
	// smear and the change of view falls on the edge between two facets. (A
	// little of the round normal, or a triangle right at the limit would be
	// speckled with both)
	vec3 facing = abs(normalize(face + round_normal * 0.5));
	bool steep = facing.y < 0.76;
	vec2 q = p.xz;
	if (steep) {
		q = facing.x > facing.z ? p.zy : p.xy;
	}

	vec4 grain = noise(q, 1.1, px);
	vec4 fine = noise(q, 5.3, px);
	// (From above everywhere: what is this broad may not jump at such an edge)
	vec4 middle = noise(vec2(p.x * 0.83 - p.z * 0.56, p.x * 0.56 + p.z * 0.83), 23.0, px);
	vec4 broad = noise(vec2(p.x * 0.6 + p.z * 0.8, p.z * 0.6 - p.x * 0.8), 157.0, px);

	// ---------------------------------------------------------------- shares
	vec4 share = COLOR;
	float snow_share = max(1.0 - share.r - share.g - share.b - share.a, 0.0);
	vec2 rag = (middle.rg - 0.5) * 1.7 + (fine.rg - 0.5) * 0.25;
	rag = clamp(rag, vec2(-0.4), vec2(0.4));
	// (What has no share here gets no noise either: it must not turn up)
	float s_snow = snow_share - rag.x * min(snow_share * 4.0, 1.0);
	float s_rock = share.r + rag.x * min(share.r * 4.0, 1.0);
	float s_ice = share.g + rag.y * min(share.g * 4.0, 1.0);
	float s_scree = share.b - rag.y * min(share.b * 4.0, 1.0);
	float s_earth = share.a + 0.5 * (rag.x - rag.y) * min(share.a * 4.0, 1.0);
	float strongest = max(max(max(s_snow, s_rock), max(s_ice, s_scree)), s_earth);
	// The border is as wide as a pixel, not more
	float blend = clamp(px * 0.6, 0.008, 0.5);
	float floor_level = strongest - blend;
	float snow = max(s_snow - floor_level, 0.0);
	float rock = max(s_rock - floor_level, 0.0);
	float ice = max(s_ice - floor_level, 0.0);
	float scree = max(s_scree - floor_level, 0.0);
	float earth = max(s_earth - floor_level, 0.0);
	float total = snow + rock + ice + scree + earth;
	snow /= total;
	rock /= total;
	ice /= total;
	scree /= total;
	earth /= total;
	// Snow has a thickness: what lies right beside it is in its shadow
	float beside_snow = 1.0 - smoothstep(0.0, 0.16, max(max(s_rock, s_ice), max(s_scree, s_earth)) - s_snow);
	beside_snow *= 1.0 - smoothstep(0.05, 0.3, px);

	float caught = UV.x;
	float snow_kind = max(UV.y, 0.0);
	float wet = max(-UV.y, 0.0);

	vec3 albedo = vec3(0.0);
	vec3 normal = vec3(0.0);
	float rough = 0.0;
	float shine = 0.0;

	// ------------------------------------------------------------------ snow
	vec2 wind_uv = vec2(dot(p.xz, wind_direction), dot(p.xz, vec2(-wind_direction.y, wind_direction.x)));
	vec4 ripple_map = wind_marks(wind_uv / 4.7, 4.7, slant);
	vec4 drift_map = wind_marks(wind_uv / vec2(27.0, 33.0) + 0.37, 30.0, slant);
	vec4 tongue = texture(noise_map, wind_uv / vec2(61.0, 23.0));
	// The wind strips the side that faces it to an old rippled crust and lays
	// fresh snow in the lee, in tongues that point downwind
	float lee = dot(round_normal.xz, wind_direction);
	float fresh = smoothstep(0.38, 0.62, tongue.r * 0.65 + broad.r * 0.35 + 0.7 * lee + 0.25 * (fine.r - 0.5));
	float crust = (1.0 - fresh) * smoothstep(0.1, 0.45, snow_kind);
	vec3 snow_color = mix(vec3(0.83, 0.83, 0.825), vec3(0.70, 0.725, 0.75), crust * 0.7);
	snow_color *= 0.93 + 0.14 * broad.g + 0.10 * (fine.b - 0.5) + 0.14 * (grain.b - 0.5) * (1.0 - smoothstep(0.004, 0.02, px));
	// The wind has carved some stretches and passed over others
	float carved = crust * smoothstep(0.38, 0.62, 0.7 * broad.b + 0.3 * middle.b);
	vec2 snow_slope = (ripple_map.rg * 2.0 - 1.0) * mix(0.2, 0.74, mix(crust * 0.6, 1.0, carved)) * (1.0 - smoothstep(12.0, 70.0, far));
	snow_slope += (drift_map.ba * 2.0 - 1.0) * mix(0.2, 0.71, mix(crust * 0.6, 1.0, carved)) * (1.0 - smoothstep(90.0, 350.0, far));
	snow_slope += (grain.rg - 0.5) * 0.35 * (1.0 - smoothstep(3.0, 14.0, far));
	// The lee of a drift is a little darker, even when no sun shows its shape
	snow_color *= 1.0 - 0.07 * carved * clamp(-2.0 * snow_slope.x, -0.4, 1.0);
	vec3 snow_normal = mix(round_normal, face, 0.3);
	snow_normal.xz -= wind_direction * snow_slope.x + vec2(-wind_direction.y, wind_direction.x) * snow_slope.y;
	snow_normal = normalize(snow_normal);
	float snow_rough = 0.8;
	float snow_shine = 0.3;
	// A few crystals near the eye lie so that they throw the sun at it
	vec3 crystal = hash3(floor(p.xz * 100.0));
	float glint = step(0.95, crystal.z) * step(length(fract(p.xz * 100.0) - 0.5), 0.42) * smoothstep(0.0012, 0.0025, px) * (1.0 - smoothstep(0.003, 0.009, px));
	snow_normal = normalize(snow_normal + vec3(crystal.x - 0.5, 0.0, crystal.y - 0.5) * 0.4 * glint);
	snow_rough = mix(snow_rough, 0.25, glint);
	snow_shine = mix(snow_shine, 0.9, glint);
	// Avalanche debris: blocks of every size, their corners knocked off
	float lumps = smoothstep(0.62, 0.95, snow_kind);
	if (lumps > 0.01) {
		float gap_block;
		float gap_lump;
		vec2 block_middle;
		vec2 lump_middle;
		vec3 block = cells(p.xz / 1.3 + (fine.rg - 0.5) * 0.4, 1.2 - px, gap_block, block_middle);
		vec3 lump = cells(p.xz / 0.5 + (fine.rg - 0.5) * 1.6, 0.5 - px, gap_lump, lump_middle);
		float is_block = step(0.5, block.z) * smoothstep(0.04, 0.12, gap_block);
		float seen = lumps * (1.0 - smoothstep(mix(0.15, 0.4, is_block), mix(0.5, 1.2, is_block), px));
		vec2 lean = mix(lump.xy - 0.5 - lump_middle * 1.4, (block.xy - 0.5) * 0.9 - block_middle * 0.9, is_block);
		float hollow = (1.0 - smoothstep(0.0, 0.3, mix(gap_lump, gap_block, is_block))) * smoothstep(0.25, 0.7, fine.g * 0.6 + grain.r * 0.4);
		snow_color *= mix(1.0, 0.9 + 0.12 * mix(lump.z, block.x, is_block), seen);
		snow_color *= mix(vec3(1.0), vec3(0.66, 0.72, 0.8), hollow * seen);
		snow_normal = normalize(snow_normal + vec3(lean.x, 0.0, lean.y) * 0.95 * seen);
	}
	albedo += snow_color * snow;
	normal += snow_normal * snow;
	rough += snow_rough * snow;
	shine += snow_shine * snow;

	// ------------------------------------------------------------------ rock
	if (rock > 0.0) {
		// Beds run through the whole mountain, blocks sit in the beds
		float bed = (p.y + dot(p.xz, bed_dip) + (middle.r - 0.5) * 1.6) / bed_height;
		float bed_px = px / bed_height;
		float bed_id = floor(bed);
		float in_bed = bed - bed_id;
		vec3 bed_random = hash3(vec2(bed_id, 7.0));
		vec2 block_at = steep ? vec2(q.x / 1.9, bed * 2.0) : q / 1.9;
		block_at += (fine.rg - 0.5) * 0.3;
		float gap;
		float gap_chip;
		vec2 unused;
		float seen = 1.0 - smoothstep(0.3, 1.2, px);
		float seen_chip = 1.0 - smoothstep(0.12, 0.45, px);
		vec3 block = cells(block_at, seen, gap, unused);
		vec3 chip = cells(block_at * 2.6 + 3.0, seen_chip, gap_chip, unused);

		float tone = 0.2 + 0.4 * bed_random.x + 0.4 * mix(0.5, block.z, seen) + 0.4 * (chip.z - 0.5) * seen_chip + 0.35 * (fine.r - 0.5) + 0.5 * (middle.g - 0.5);
		vec3 rock_color = mix(rock_dark.rgb, rock_light.rgb, clamp(tone, 0.0, 1.0));
		rock_color *= 0.84 + 0.1 * fine.b + 0.22 * grain.r;
		rock_color = mix(rock_color, lichen_color.rgb, growth * 0.4 * smoothstep(0.6, 0.75, fine.g) * smoothstep(0.5, 0.6, middle.r));
		// Cracks open and close along their way
		float crack = line(gap, 0.022, px / 1.9) * smoothstep(0.4, 0.65, fine.g + 0.25 * block.x);
		float joint = line(min(in_bed, 1.0 - in_bed) * bed_height, 0.06, px) * smoothstep(0.3, 0.6, middle.g + 0.3 * bed_random.z) * (steep ? 1.0 : 0.0);
		rock_color *= 1.0 - 0.65 * max(crack, joint);
		rock_color *= mix(1.0, 0.55, wet);
		vec3 rock_normal = normalize(face + (block - 0.5) * 0.7 * seen + (chip - 0.5) * 0.6 * seen_chip);

		// Grit gathers in the hollows of flat rock, and on a mild mountain earth
		// and withered grass. The steeper the rock, the less of it stays
		if (!steep) {
			float hollow = 0.5 * fine.g + 0.5 * middle.r + 0.12 * (1.0 - smoothstep(0.0, 0.12, gap));
			hollow -= 0.3 * (1.0 - smoothstep(0.76, 0.9, facing.y));
			float grit = smoothstep(0.53, 0.57, hollow + 0.12 * (grain.b - 0.5));
			vec3 grit_color = scree_color.rgb * (0.95 + 1.3 * (grain.b - 0.5) * (1.0 - smoothstep(0.02, 0.15, px)));
			rock_color = mix(rock_color, grit_color * mix(1.0, 0.6, wet), grit * 0.85);
			rock_normal = normalize(mix(rock_normal, round_normal + vec3(grain.r - 0.5, 0.0, grain.g - 0.5) * 0.8, grit * 0.8));
			// The milder the mountain, the shallower the hollows that hold turf
			float need = mix(0.72, 0.53, growth);
			float rooted = hollow + 0.14 * (grain.b - 0.5);
			float turf = step(0.01, growth) * (1.0 - smoothstep(0.02, 0.2, caught)) * smoothstep(need, need + 0.03, rooted);
			vec3 turf_color = grass_color.rgb * (0.35 + 0.45 * fine.b + 0.7 * grain.b);
			turf_color = mix(turf_color, soil_color.rgb * (0.7 + 0.5 * grain.r), smoothstep(0.1, -0.02, rooted - need + 0.2 * (grain.r - 0.5)));
			rock_color = mix(rock_color, turf_color, turf);
			rock_normal = normalize(mix(rock_normal, round_normal, turf * 0.8));
			crack *= 1.0 - max(grit, turf);
		}

		// Snow lies in stripes on the ledges of a steep face, on top of every
		// second course or so; on flat rock it fills the hollows
		float hold = caught * 0.62 + 0.5 * (fine.r - 0.5) + 0.8 * (middle.g - 0.5) + 0.1 * (grain.b - 0.5);
		float covered;
		if (steep) {
			// Thickest right on the ledge, gone at the top of the course
			float course = bed * 2.0;
			vec3 course_random = hash3(vec2(floor(course), 19.0));
			float ledge = fract(course);
			float edge = max(0.03, 2.0 * bed_px);
			hold += (course_random.x - 0.5) * 0.45 + (0.3 - ledge) * 0.5 + (block.y - 0.5) * 0.6 * seen - 0.04;
			covered = smoothstep(0.44, 0.44 + edge, hold) * smoothstep(0.0, edge, ledge) * smoothstep(0.0, 0.2, facing.y);
		} else {
			float edge = max(0.025, px * 0.5);
			covered = smoothstep(0.42, 0.42 + edge, hold + 0.25 * crack);
		}
		rock_color = mix(rock_color, snow_color, covered);
		rock_normal = normalize(mix(rock_normal, snow_normal, covered * 0.7));

		rock_color *= mix(1.0, 0.6, beside_snow * (1.0 - covered));
		albedo += rock_color * rock;
		normal += rock_normal * rock;
		rough += mix(mix(0.88, 0.35, wet), snow_rough, covered) * rock;
		shine += mix(0.4, 0.5, wet) * rock;
	}

	// ----------------------------------------------------------------- scree
	if (scree > 0.0) {
		// Broken stone: slabs here and there, stones between them, and where
		// a stone is missing a handful of gravel
		float gap_slab;
		float gap_stone;
		float gap_gravel;
		vec2 unused;
		vec2 at = q + (fine.rg - 0.5) * 0.25;
		float seen_slab = 1.0 - smoothstep(0.3, 1.0, px);
		float seen_stone = 1.0 - smoothstep(0.1, 0.4, px);
		float seen_gravel = 1.0 - smoothstep(0.03, 0.13, px);
		vec3 slab = cells(at / 1.6, seen_slab, gap_slab, unused);
		vec3 stone = cells(at / 0.55 + 5.0, seen_stone, gap_stone, unused);
		vec3 gravel = cells(at / 0.2 + 11.0, seen_gravel, gap_gravel, unused);
		float is_slab = step(0.72, slab.z) * smoothstep(0.08, 0.08 + max(0.02, px / 1.6), gap_slab);
		float is_stone = step(0.42, stone.z) * smoothstep(0.05, 0.05 + max(0.03, px / 0.55), gap_stone) * (1.0 - is_slab);
		float is_gravel = 1.0 - is_slab - is_stone;
		// Each kind fades to the tone that all of it has on the whole
		float light_stone = is_gravel * mix(0.38, gravel.x * 0.7, seen_gravel) + is_stone * stone.x;
		light_stone = mix(0.43, light_stone, seen_stone) * (1.0 - is_slab) + is_slab * slab.x;
		light_stone = mix(0.44, light_stone, seen_slab);
		vec3 stone_color = scree_color.rgb * (0.85 + 0.62 * light_stone + 0.4 * (middle.r - 0.5) + 0.3 * (grain.r - 0.5));
		stone_color = mix(stone_color, rock_dark.rgb, 0.4 * smoothstep(0.55, 0.65, middle.g));
		// The stones throw a little shade on the gravel round them
		float beside_stone = step(0.42, stone.z) * shade(gap_stone, 0.06, px / 0.55) + step(0.72, slab.z) * shade(gap_slab, 0.09, px / 1.6);
		stone_color *= 1.0 - 0.5 * clamp(beside_stone, 0.0, 1.0) * is_gravel * seen_stone;
		stone_color *= 1.0 - 0.55 * mix(0.25, line(gap_gravel, 0.16, px / 0.2), seen_gravel) * is_gravel;
		stone_color = mix(stone_color, soil_color.rgb, growth * 0.4 * is_gravel * smoothstep(0.45, 0.6, fine.g));
		stone_color *= mix(1.0, 0.6, wet);
		vec3 tilt = (slab - 0.5) * 0.6 * is_slab * seen_slab + (stone - 0.5).yxz * 0.8 * is_stone * seen_stone + (gravel - 0.5) * 0.7 * is_gravel * seen_gravel;
		vec3 scree_normal = normalize(mix(face, round_normal, 0.5) + tilt);
		float hold = caught * 0.7 * is_gravel + 0.9 * (fine.r - 0.5) + 0.6 * (middle.b - 0.5) + 0.1 * (grain.b - 0.5);
		float dust = step(0.01, caught) * smoothstep(0.44, 0.44 + max(0.025, px * 0.5), hold);
		stone_color = mix(stone_color, snow_color, dust);
		stone_color *= mix(1.0, 0.6, beside_snow * (1.0 - dust));
		albedo += stone_color * scree;
		normal += scree_normal * scree;
		rough += 0.92 * scree;
		shine += 0.35 * scree;
	}

	// ------------------------------------------------------------------- ice
	if (ice > 0.0) {
		// What lies in the ice is seen a little deeper than its face
		vec3 to_eye = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
		vec2 to_eye_on_face = steep ? (facing.x > facing.z ? to_eye.zy : to_eye.xy) : to_eye.xz;
		vec2 sink = to_eye_on_face / max(dot(to_eye, face), 0.35);
		vec4 deep = noise(q - sink * 0.35 + 2.3, 11.0, px);
		float gap;
		float gap_deep;
		vec2 unused;
		float seen = 1.0 - smoothstep(0.3, 1.2, px);
		vec3 plate = cells(q / 3.1 + (fine.rg - 0.5) * 0.35, seen, gap, unused);
		cells((q - sink * 0.3) / 1.4 + (deep.rg - 0.5) * 0.5, 0.7 - px, gap_deep, unused);
		vec3 ice_color = mix(vec3(0.27, 0.43, 0.50), vec3(0.50, 0.63, 0.67), smoothstep(0.32, 0.68, deep.r * 0.5 + middle.r * 0.5));
		ice_color *= 0.86 + 0.28 * mix(0.5, plate.z, seen);
		// Old cracks inside, a few fresh ones through the face, trapped air
		ice_color = mix(ice_color, vec3(0.62, 0.75, 0.80), 0.4 * line(gap_deep, 0.03, px / 1.4) * smoothstep(0.4, 0.6, deep.g));
		ice_color = mix(ice_color, vec3(0.78, 0.84, 0.87), 0.8 * line(gap, 0.012, px / 3.1) * smoothstep(0.35, 0.55, fine.g + 0.2 * plate.x));
		ice_color = mix(ice_color, vec3(0.58, 0.72, 0.78), 0.55 * smoothstep(0.6, 0.72, deep.a * 0.7 + fine.a * 0.3));
		vec3 ice_normal = normalize(mix(round_normal, face, 0.7) + (plate - 0.5) * 0.16 * seen);
		albedo += ice_color * ice;
		normal += ice_normal * ice;
		rough += (0.16 + 0.3 * grain.r) * ice;
		shine += 0.5 * ice;
	}

	// ----------------------------------------------------------------- earth
	if (earth > 0.0) {
		vec3 earth_color = soil_color.rgb * (0.55 + 0.5 * fine.r + 0.4 * grain.r);
		float turf = smoothstep(0.42, 0.52, fine.g * 0.5 + middle.r * 0.5) * (1.0 - wet);
		earth_color = mix(earth_color, grass_color.rgb * (0.6 + 0.8 * fine.b), turf);
		earth_color *= mix(1.0, 0.65, wet) * mix(1.0, 0.65, beside_snow);
		vec3 earth_normal = normalize(round_normal + vec3(grain.r - 0.5, 0.0, grain.g - 0.5) * 0.7);
		albedo += earth_color * earth;
		normal += earth_normal * earth;
		rough += mix(0.95, 0.4, wet) * earth;
		shine += 0.3 * earth;
	}

	ALBEDO = albedo;
	NORMAL = normalize((VIEW_MATRIX * vec4(normal, 0.0)).xyz);
	ROUGHNESS = rough;
	SPECULAR = shine;
}
