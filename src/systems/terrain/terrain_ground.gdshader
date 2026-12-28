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
// Stones, blocks and cracks are not pictures but cells whose borders are worked
// out in place, sharp at any distance; everything finer than a pixel fades to
// its mean, so that nothing shimmers as the camera moves.
//
// This covers most of the screen, so a pixel works out only what is to be seen
// in it: the kinds of ground that lie there, snow only where it lies, and of
// the small things those that are not yet too far off. Whatever is left out has
// faded away before, so none of these steps shows. Bare rock reads three noises
// and two sizes of cells close by, snow six pictures, and two of them far off.
// (Every read says itself how fine it is to be: the GPU could not tell inside
// a branch, and would be wild where the view changes from the top to the side)

// Four seamless noises: two broad ones, a fine grain, and thin ridges
uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable;
// What the wind does to snow, as slopes: ripples in rg, drifts in ba
uniform sampler2D wind_map : filter_linear_mipmap, repeat_enable;
// Irregular cells: which three lie nearest (TerrainGenerator._make_cell_maps)
uniform sampler2D cell_map : filter_nearest, repeat_enable;
uniform sampler2D third_cell_map : filter_nearest, repeat_enable;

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
// The light that comes back to bare rock from the snow round it (EnvironmentVisuals)
uniform vec3 snow_light = vec3(0.096, 0.154, 0.303);
// Where the prevailing wind blows to (xz, unit length)
uniform vec2 wind_direction = vec2(1.0, 0.0);

// Pixels along the side of noise_map and wind_map (TerrainGenerator.NOISE_SIZE)
const float MAP_SIZE = 256.0;
// cell_map: cells along its side, and pixels along the side of a cell
// (TerrainGenerator.CELLS and CELL_PARTS)
const float CELLS = 16.0;
const float CELL_PARTS = 16.0;

varying vec3 ground_pos;
varying vec3 ground_normal;


void vertex() {
	ground_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	ground_normal = mat3(MODEL_MATRIX) * NORMAL;
}


// The noises spread over size metres. level says how fine they are to be: the
// step of the mipmaps for a picture one metre wide
vec4 noise(vec2 at, float size, float level) {
	return textureLod(noise_map, at / size, level - log2(size));
}


// From 1 at from down to 0 at to
float fade(float from, float to, float x) {
	return clamp((to - x) / (to - from), 0.0, 1.0);
}


// Irregular cells about one unit across. Gives three random numbers for the
// cell p lies in; edge is the distance to its border, middle the way to its
// middle.
//
// The map says for each small square of the plane which three middles lie
// nearest to it, as the way there from the middle of the square. From those the
// borders come out as exact lines, however close the camera is. The cells
// repeat every sixteen, their third number only after some seventy: that one
// says which of them are stones and how light a block is, so that two stretches
// of the same shape close to each other do not look the same.
vec3 cells(vec2 p, out float edge, out vec2 middle) {
	vec2 square = floor(p * CELL_PARTS) + 0.5;
	vec2 at = square / (CELLS * CELL_PARTS);
	vec4 two = textureLod(cell_map, at, 0.0);
	vec4 third = textureLod(third_cell_map, at, 0.0);
	vec2 origin = square / CELL_PARTS - 2.0;
	vec2 back = origin - p;
	vec3 a = vec3(two.xy * (255.0 / 64.0) + back, 0.0);
	vec3 b = vec3(two.zw * (255.0 / 64.0) + back, 0.0);
	vec3 c = vec3(third.xy * (255.0 / 64.0) + back, 0.0);
	a.z = dot(a.xy, a.xy);
	b.z = dot(b.xy, b.xy);
	c.z = dot(c.xy, c.xy);
	bool swap = b.z < a.z;
	vec3 nearest = swap ? b : a;
	vec3 second = swap ? a : b;
	second = c.z < second.z ? c : second;
	swap = second.z < nearest.z;
	a = swap ? second : nearest;
	b = swap ? nearest : second;
	vec2 over = b.xy - a.xy;
	edge = 0.5 * (b.z - a.z) * inversesqrt(dot(over, over));
	middle = a.xy;
	// Where the middle sits in its own square of the plane is as good as random
	vec2 whole = origin + (a.xy - back);
	vec2 own = floor(whole);
	vec2 place = whole - own;
	return vec3(place * 1.25 - 0.125, fract(dot(own, vec2(0.7261, 0.5798)) + dot(place, vec2(13.31, 7.73))));
}


// Three numbers as good as random for a bed or a course of the rock, by its
// number n. (The fraction of a multiple by itself comes round again every few
// beds: a face would be striped as evenly as a wall)
vec3 by_number(float n) {
	float h = fract(n * 0.7549 + 0.31);
	h *= h + 33.33;
	return fract(h * h * vec3(2.0, 3.7, 5.3));
}


// 1 on a line of half width w round 0, thinned out when it is finer than a pixel
float line(float d, float w, float px) {
	float drawn = 1.0 / max(w, px * 0.7);
	return clamp(2.0 - 2.0 * d * drawn, 0.0, 1.0) * min(w * drawn, 1.0);
}


// Shade that fades out over w from where d is 0, thinned out in the same way
float shade(float d, float w, float px) {
	float drawn = 1.0 / max(w, px);
	return clamp(1.0 - d * drawn, 0.0, 1.0) * min(w * drawn, 1.0);
}


void fragment() {
	vec3 p = ground_pos;
	vec3 round_normal = ground_normal;
	vec3 across = dFdx(VERTEX);
	vec3 down = dFdy(VERTEX);
	// Metres of ground under this pixel, and metres to it
	float across_size = dot(across, across);
	float down_size = dot(down, down);
	float longer = max(across_size, down_size);
	float px = sqrt(longer);
	float far = length(VERTEX);
	float level = 0.5 * log2(longer) + log2(MAP_SIZE);

	// The flat face of the triangle: rock is drawn with it, in facets
	vec3 face = mat3(INV_VIEW_MATRIX) * cross(across, down);
	face *= dot(face, round_normal) < 0.0 ? -1.0 : 1.0;
	// Only the aprons under the edges of a chunk hang straight down. They have
	// to look like the ground they hang from wherever a line of one shows. (A
	// triangle seen exactly from its edge has no face to work out either)
	float face_size = dot(face, face);
	face = face.y * face.y <= 0.0004 * face_size ? round_normal : face * inversesqrt(max(face_size, 1e-30));

	// Where on the rock this is: looked at from above, or from the side when
	// the face is steep. Nearly every triangle has one answer, so there is no
	// smear and the change of view falls on the edge between two facets. (A
	// little of the round normal, or a triangle right at the limit would be
	// speckled with both)
	vec3 facing = face + round_normal * 0.5;
	float level_ground = abs(facing.y) * inversesqrt(dot(facing, facing));
	bool steep = level_ground < 0.76;
	bool sideways = abs(facing.x) > abs(facing.z);
	vec2 q = p.xz;
	if (steep) {
		q = sideways ? p.zy : p.xy;
	}

	vec4 share = COLOR;
	float snow = max(1.0 - share.r - share.g - share.b - share.a, 0.0);
	float rock = share.r;
	float ice = share.g;
	float scree = share.b;
	float earth = share.a;
	float caught = UV.x;
	float snow_kind = max(UV.y, 0.0);
	float wet = max(-UV.y, 0.0);
	bool all_snow = snow > 0.998;

	// (Further off than this both are as grey as their mean. On plain snow the
	// grain is lost to sight before that, on a sharp screen or through a long lens
	// a little further off than on others)
	vec4 fine = vec4(0.5);
	vec4 grain = vec4(0.5);
	if (px < 1.8) {
		fine = mix(noise(q, 5.3, level), fine, clamp(px - 0.8, 0.0, 1.0));
	}
	if (px < 0.4 && (far < 14.0 || px < 0.02 || !all_snow || snow_kind > 0.625)) {
		grain = mix(noise(q, 1.1, level), grain, clamp(px * 5.0 - 1.0, 0.0, 1.0));
	}
	// (From above everywhere: what is this broad may not jump where the view
	// changes. Snow alone has no use for it)
	vec4 middle = vec4(0.5);
	if (!all_snow) {
		middle = noise(vec2(p.x * 0.83 - p.z * 0.56, p.x * 0.56 + p.z * 0.83), 23.0, level);
	}

	// ---------------------------------------------------------------- shares
	float beside_snow = 0.0;
	// Most triangles are of one kind only, and there is nothing to decide
	if (max(max(snow, rock), max(max(ice, scree), earth)) < 0.998) {
		vec2 rag = clamp((middle.rg - 0.5) * 1.7 + (fine.rg - 0.5) * 0.25, vec2(-0.4), vec2(0.4));
		// (What has no share here gets no noise either: it must not turn up)
		snow -= rag.x * min(snow * 4.0, 1.0);
		rock += rag.x * min(rock * 4.0, 1.0);
		ice += rag.y * min(ice * 4.0, 1.0);
		scree -= rag.y * min(scree * 4.0, 1.0);
		earth += 0.5 * (rag.x - rag.y) * min(earth * 4.0, 1.0);
		float bare = max(max(rock, ice), max(scree, earth));
		// Snow has a thickness: what lies right beside it is in its shadow
		beside_snow = clamp(1.0 - (bare - snow) * 6.25, 0.0, 1.0) * fade(0.05, 0.3, px);
		// The border is as wide as a pixel, not more
		float floor_level = max(bare, snow) - clamp(px * 0.6, 0.008, 0.5);
		snow = max(snow - floor_level, 0.0);
		rock = max(rock - floor_level, 0.0);
		ice = max(ice - floor_level, 0.0);
		scree = max(scree - floor_level, 0.0);
		earth = max(earth - floor_level, 0.0);
		float total = 1.0 / (snow + rock + ice + scree + earth);
		snow *= total;
		rock *= total;
		ice *= total;
		scree *= total;
		earth *= total;
	}

	vec3 albedo = vec3(0.0);
	vec3 normal = vec3(0.0);
	float rough = 0.0;
	float shine = 0.3 * snow;
	// How much of the colour here, and how much of the slope, is that of snow:
	// to the snow itself comes what lies on the rock and between the stones
	float snow_seen = snow;
	float snow_lean = snow;
	// How much is bare stone, or ice that hangs on it
	float bare_stone = 0.0;

	// ------------------------------------------------------------------ rock
	if (rock > 0.0) {
		// Beds run through the whole mountain, blocks sit in the beds
		float bed = (p.y + dot(p.xz, bed_dip) + (middle.r - 0.5) * 1.6) / bed_height;
		float bed_id = floor(bed);
		float in_bed = bed - bed_id;
		vec3 bed_random = by_number(bed_id);
		vec2 block_at = (steep ? vec2(q.x / 1.9, bed * 2.0) : q / 1.9) + (fine.rg - 0.5) * 0.3;
		// Too far off to be made out, blocks and chips are of the mean tone
		float gap = 0.5;
		vec3 block = vec3(0.0);
		vec3 chip = vec3(0.0);
		vec2 unused;
		if (px < 1.2) {
			block = (cells(block_at, gap, unused) - 0.5) * fade(0.3, 1.2, px);
		}
		if (px < 0.45) {
			float gap_chip;
			chip = (cells(block_at * 2.6 + 3.0, gap_chip, unused) - 0.5) * fade(0.12, 0.45, px);
		}

		float tone = 0.4 * (bed_random.x + block.z + chip.z) + 0.35 * fine.r + 0.5 * middle.g - 0.025;
		vec3 rock_color = mix(rock_dark.rgb, rock_light.rgb, clamp(tone, 0.0, 1.0)) * (0.84 + 0.1 * fine.b + 0.22 * grain.r);
		vec3 rock_normal = face + block * 0.7 + chip * 0.6 + (grain.gbr - 0.5) * 0.7;
		if (growth > 0.01) {
			rock_color = mix(rock_color, lichen_color.rgb, growth * 0.4 * clamp(fine.g * 6.6 - 4.0, 0.0, 1.0) * clamp(middle.r * 10.0 - 5.0, 0.0, 1.0));
		}
		// Cracks open and close along their way
		float crack = line(gap, 0.022, px / 1.9) * clamp((fine.g + 0.25 * block.x) * 4.0 - 1.1, 0.0, 1.0);
		float snow_line = 0.5 * fine.r + 0.8 * middle.g + 0.1 * grain.b + 0.62 * caught;
		float covered;
		if (steep) {
			float joint = line(min(in_bed, 1.0 - in_bed) * bed_height, 0.06, px) * clamp((middle.g + 0.3 * bed_random.y) * 3.3 - 1.0, 0.0, 1.0);
			rock_color *= 1.0 - 0.65 * max(crack, joint);
			rock_color *= 1.0 - 0.45 * wet;
			// Snow lies in stripes on the ledges of a steep face, on top of every
			// second course or so, much of it in one place and none in the next.
			// Thickest right on the ledge, gone at the top of the course: the steeper
			// the face, the sooner
			float course = bed * 2.0;
			float ledge = fract(course);
			float edge = 1.0 / max(0.03, 2.0 * px / bed_height);
			snow_line += by_number(floor(course)).z + middle.g + block.y * 0.6 - ledge * mix(1.5, 0.5, clamp(level_ground * 1.8 - 0.35, 0.0, 1.0)) - 2.3;
			covered = clamp(snow_line * edge, 0.0, 1.0) * clamp(ledge * edge, 0.0, 1.0) * clamp(level_ground * 5.0, 0.0, 1.0);
		} else {
			rock_color *= 1.0 - 0.65 * crack;
			rock_color *= 1.0 - 0.45 * wet;
			// Grit gathers in the hollows of flat rock, and on a mild mountain earth
			// and withered grass. The steeper the rock, the less of it stays
			float hollow = 0.5 * fine.g + 0.5 * middle.r + max(0.12 - gap, 0.0) - 0.3 * fade(0.76, 0.9, level_ground);
			float grit = 0.85 * clamp((hollow + 0.12 * grain.b) * 25.0 - 14.75, 0.0, 1.0);
			vec3 speck = grain.rgb - 0.5;
			rock_color = mix(rock_color, scree_color.rgb * ((0.95 + 1.3 * speck.b * fade(0.02, 0.15, px)) * (1.0 - 0.4 * wet)), grit);
			rock_normal = mix(rock_normal, round_normal + vec3(speck.r, 0.0, speck.g) * 0.8, grit);
			// The milder the mountain, the shallower the hollows that hold turf
			if (growth > 0.01) {
				float rooted = hollow + 0.14 * speck.b - mix(0.72, 0.53, growth);
				float turf = clamp(1.1 - 5.5 * caught, 0.0, 1.0) * clamp(rooted * 33.0, 0.0, 1.0);
				vec3 turf_color = grass_color.rgb * (0.35 + 0.45 * fine.b + 0.7 * grain.b);
				turf_color = mix(turf_color, soil_color.rgb * (0.7 + 0.5 * grain.r), clamp(0.85 - 8.3 * (rooted + 0.2 * speck.r), 0.0, 1.0));
				rock_color = mix(rock_color, turf_color, turf);
				rock_normal = mix(rock_normal, round_normal, turf * 0.8);
				crack *= 1.0 - turf;
			}
			crack *= 1.0 - grit;
			// On flat rock the snow fills the hollows, and slides off where it is steeper.
			// (It fills the cracks first. One that is finer than a pixel has no more snow
			// to show than it has room, or it would be a row of white dots)
			snow_line -= 1.12 + 0.45 * fade(0.76, 0.92, level_ground);
			float soft = max(0.025, px * 0.5);
			covered = max(clamp(snow_line / soft, 0.0, 1.0), crack * clamp((snow_line + 0.25) / soft, 0.0, 1.0));
		}

		float shown = rock * (1.0 - covered);
		float lit = 1.0 - 0.4 * beside_snow * (1.0 - covered);
		albedo += rock_color * (shown * lit);
		normal += rock_normal * (rock - 0.7 * (rock - shown));
		rough += (0.88 - 0.53 * wet) * shown;
		shine += (0.4 + 0.1 * wet) * rock;
		bare_stone += shown;
		snow_seen += (rock - shown) * lit;
		snow_lean += 0.7 * (rock - shown);
	}

	// ----------------------------------------------------------------- scree
	if (scree > 0.0) {
		// Broken stone: slabs here and there, stones between them, and where
		// a stone is missing a handful of gravel. Each kind fades to the tone that
		// all of it has on the whole
		vec2 at = q + (fine.rg - 0.5) * 0.25;
		vec2 unused;
		float light_stone = 0.44;
		float is_gravel = 1.0 - min(0.11 / (px * px), 0.7);
		float dark = 0.1375 * is_gravel;
		vec3 tilt = vec3(0.0);
		if (px < 1.0) {
			float gap_slab;
			vec3 slab = cells(at / 1.6, gap_slab, unused);
			float seen_slab = fade(0.3, 1.0, px);
			float is_slab = step(0.72, slab.z) * clamp((gap_slab - 0.08) / max(0.02, px / 1.6), 0.0, 1.0);
			light_stone = 0.43;
			is_gravel *= 1.0 - is_slab;
			dark *= 1.0 - is_slab;
			if (px < 0.4 && is_slab < 1.0) {
				float gap_stone;
				vec3 stone = cells(at / 0.55 + 5.0, gap_stone, unused);
				float seen_stone = fade(0.1, 0.4, px);
				float is_stone = step(0.42, stone.z) * clamp((gap_stone - 0.05) / max(0.03, px / 0.55), 0.0, 1.0);
				float light_gravel = 0.38;
				float gap = 0.25;
				vec3 pebble = vec3(0.0);
				if (px < 0.13 && is_stone < 1.0) {
					float gap_gravel;
					vec3 gravel = cells(at / 0.2 + 11.0, gap_gravel, unused);
					float seen_gravel = fade(0.03, 0.13, px);
					light_gravel = mix(0.38, gravel.x * 0.7, seen_gravel);
					gap = mix(0.25, line(gap_gravel, 0.16, px / 0.2), seen_gravel);
					pebble = (gravel - 0.5) * (0.7 * seen_gravel);
				}
				// The stones throw a little shade on the gravel round them
				float beside = min(step(0.42, stone.z) * shade(gap_stone, 0.06, px / 0.55) + step(0.72, slab.z) * shade(gap_slab, 0.09, px / 1.6), 1.0);
				float between = (1.0 - is_stone) * (1.0 - is_slab);
				is_gravel = mix(is_gravel, between, seen_stone);
				dark = mix(dark, between * (1.0 - (1.0 - 0.5 * beside) * (1.0 - 0.55 * gap)), seen_stone);
				light_stone = mix(0.43, mix(light_gravel, stone.x, is_stone), seen_stone);
				tilt = mix(pebble, (stone.yxz - 0.5) * 0.8, is_stone) * seen_stone;
			}
			light_stone = mix(0.44, mix(light_stone, slab.x, is_slab), seen_slab);
			tilt = mix(tilt, (slab - 0.5) * 0.6, is_slab) * seen_slab;
		}
		vec3 stone_color = scree_color.rgb * (0.5 + 0.62 * light_stone + 0.4 * middle.r + 0.3 * grain.r);
		stone_color = mix(stone_color, rock_dark.rgb, 0.4 * clamp(middle.g * 10.0 - 5.5, 0.0, 1.0));
		stone_color *= 1.0 - dark;
		stone_color = mix(stone_color, soil_color.rgb, growth * 0.4 * is_gravel * clamp(fine.g * 6.6 - 3.0, 0.0, 1.0));
		stone_color *= 1.0 - 0.4 * wet;
		// Snow stays between the stones sooner than on them. (Where a gap is finer
		// than a pixel, only as much of it as there is gap, or it would be a row of
		// white dots)
		float hold = 0.9 * fine.r + 0.6 * middle.b + 0.1 * grain.b - 1.24;
		float soft = max(0.025, px * 0.5);
		float dust = step(0.01, caught) * mix(clamp(hold / soft, 0.0, 1.0), clamp((hold + 0.7 * caught) / soft, 0.0, 1.0), is_gravel);
		float shown = scree * (1.0 - dust);
		float lit = 1.0 - 0.4 * beside_snow * (1.0 - dust);
		albedo += stone_color * (shown * lit);
		normal += (mix(face, round_normal, 0.5) + tilt) * scree;
		rough += 0.92 * scree;
		shine += 0.35 * scree;
		bare_stone += shown;
		snow_seen += (scree - shown) * lit;
	}

	// ------------------------------------------------------------------- ice
	if (ice > 0.0) {
		// What lies in the ice is seen a little deeper than its face
		vec3 to_eye = mat3(INV_VIEW_MATRIX) * VIEW;
		vec2 sink = steep ? (sideways ? to_eye.zy : to_eye.xy) : to_eye.xz;
		sink /= max(dot(to_eye, face), 0.35);
		// Ice that hangs on a steep face has frozen as it ran down: in runnels, and
		// white with the air in it. Level ice is clear and dark
		float hangs = clamp(2.0 - 2.7 * level_ground, 0.0, 1.0);
		vec4 deep = noise((q - sink * 0.35 + 2.3) * vec2(1.0, steep ? 0.25 : 1.0), 11.0, level);
		float gap = 0.5;
		vec3 plate = vec3(0.0);
		float old_crack = 0.0;
		vec2 unused;
		if (px < 1.2) {
			plate = (cells(q / 3.1 + (fine.rg - 0.5) * 0.35, gap, unused) - 0.5) * fade(0.3, 1.2, px);
		}
		if (px < 0.7) {
			float gap_deep;
			cells((q - sink * 0.3) / 1.4 + (deep.rg - 0.5) * 0.5, gap_deep, unused);
			old_crack = 0.4 * line(gap_deep, 0.03, px / 1.4) * clamp(deep.g * 5.0 - 2.0, 0.0, 1.0);
		}
		vec3 ice_color = mix(vec3(0.27, 0.43, 0.50), vec3(0.50, 0.63, 0.67), smoothstep(0.32, 0.68, deep.r * 0.5 + middle.r * 0.5)) * (1.0 + 0.28 * plate.z);
		ice_color = mix(ice_color, mix(vec3(0.60, 0.64, 0.65), vec3(0.86, 0.88, 0.88), smoothstep(0.2, 0.8, deep.b * 0.6 + fine.r * 0.4)), hangs * 0.9);
		// Old cracks inside, a few fresh ones through the face, trapped air. (The
		// noise that bends the cracks makes them narrower in places: drawn a little
		// wider than a pixel they do not break up into dots)
		ice_color = mix(ice_color, vec3(0.62, 0.75, 0.80), old_crack);
		ice_color = mix(ice_color, vec3(0.78, 0.84, 0.87), 0.8 * line(gap, 0.012, px / 1.8) * clamp((fine.g + 0.2 * plate.x) * 5.0 - 1.25, 0.0, 1.0));
		ice_color = mix(ice_color, vec3(0.58, 0.72, 0.78), 0.55 * clamp(deep.a * 5.8 + fine.a * 2.5 - 5.0, 0.0, 1.0));
		albedo += ice_color * ice;
		normal += (mix(round_normal, face, 0.7) + plate * 0.16) * ice;
		rough += (0.16 + 0.3 * grain.r) * ice;
		shine += 0.5 * ice;
		bare_stone += hangs * ice;
	}

	// ----------------------------------------------------------------- earth
	if (earth > 0.0) {
		vec3 earth_color = soil_color.rgb * (0.55 + 0.5 * fine.r + 0.4 * grain.r);
		float turf = smoothstep(0.42, 0.52, fine.g * 0.5 + middle.r * 0.5) * (1.0 - wet);
		earth_color = mix(earth_color, grass_color.rgb * (0.6 + 0.8 * fine.b), turf);
		earth_color *= (1.0 - 0.35 * wet) * (1.0 - 0.35 * beside_snow);
		albedo += earth_color * earth;
		normal += (round_normal + vec3(grain.r - 0.5, 0.0, grain.g - 0.5) * 0.7) * earth;
		rough += mix(0.95, 0.4, wet) * earth;
		shine += 0.3 * earth;
	}

	// ------------------------------------------------------------------ snow
	// (Where there is none, rounding may leave a trace of it)
	if (snow_seen > 0.002) {
		vec4 broad = noise(vec2(p.x * 0.6 + p.z * 0.8, p.z * 0.6 - p.x * 0.8), 157.0, level);
		vec2 crosswind = vec2(-wind_direction.y, wind_direction.x);
		vec2 wind_uv = vec2(dot(p.xz, wind_direction), dot(p.xz, crosswind));
		// The wind strips the side that faces it to an old rippled crust and lays
		// fresh snow in the lee, in tongues that point downwind
		float tongue = textureLod(noise_map, wind_uv / vec2(61.0, 23.0), level - log2(23.0)).r;
		float lee = dot(round_normal.xz, wind_direction);
		float fresh = smoothstep(0.38, 0.62, tongue * 0.65 + broad.r * 0.35 + 0.7 * lee + 0.25 * fine.r - 0.125);
		float crust = (1.0 - fresh) * smoothstep(0.1, 0.45, snow_kind);
		// The wind has carved some stretches and passed over others
		float carved = crust * smoothstep(0.38, 0.62, 0.7 * broad.b + 0.3 * broad.a);
		float relief = 0.6 * crust + carved * (1.0 - 0.6 * crust);
		vec2 slope = vec2(0.0);
		// A slope is mostly seen at a slant, a pixel far longer than it is wide:
		// the marks are drawn as fine as something between the two, or the drifts
		// would blur away a few steps off. (Not left to anisotropic filtering: on
		// the aprons, which hang straight down, a pixel has no width on this map,
		// and a software renderer may never finish it)
		float slant = 0.25 * log2(max(across_size * down_size, 1e-13)) + log2(MAP_SIZE);
		if (far < 70.0) {
			slope = (textureLod(wind_map, wind_uv / 4.7, slant - log2(4.7)).rg * 2.0 - 1.0) * ((0.2 + 0.54 * relief) * fade(12.0, 70.0, far));
			slope += (grain.rg - 0.5) * (0.35 * fade(3.0, 14.0, far));
		}
		if (far < 350.0) {
			slope += (textureLod(wind_map, wind_uv / vec2(27.0, 33.0) + 0.37, slant - log2(30.0)).ba * 2.0 - 1.0) * ((0.2 + 0.51 * relief) * fade(90.0, 350.0, far));
		}
		vec3 snow_color = mix(vec3(0.83, 0.83, 0.825), vec3(0.70, 0.725, 0.75), crust * 0.7);
		// The lee of a drift is a little darker, even when no sun shows its shape
		snow_color *= (0.88 + 0.14 * broad.g + 0.10 * fine.b + 0.14 * (grain.b - 0.5) * fade(0.004, 0.02, px)) * (1.0 - 0.07 * carved * clamp(-2.0 * slope.x, -0.4, 1.0));
		vec3 snow_normal = mix(round_normal, face, 0.3);
		snow_normal.xz -= wind_direction * slope.x + crosswind * slope.y;
		float snow_rough = 0.8;
		// A few crystals near the eye lie so that they throw the sun at it
		if (px < 0.009) {
			vec2 crystal_at = p.xz * 100.0;
			// (With only four places to these numbers the same crystals would shine
			// again every 102 cm)
			vec2 crystal = fract(floor(crystal_at) * vec2(0.75488, 0.56984));
			crystal = fract((crystal.xy + crystal.yx + 0.37) * (crystal.xy * 57.0 + 19.0));
			vec2 off = fract(crystal_at) - 0.5;
			float glint = step(0.95, fract(crystal.x * 17.0 + crystal.y * 31.0)) * step(dot(off, off), 0.176) * smoothstep(0.0012, 0.0025, px) * fade(0.003, 0.009, px);
			snow_normal.xz += (crystal - 0.5) * 0.4 * glint;
			snow_rough = 0.8 - 0.55 * glint;
			shine += 0.6 * glint * snow;
		}
		// Avalanche debris: blocks of every size, their corners knocked off
		if (snow_kind > 0.625 && px < 1.2) {
			float lumps = smoothstep(0.62, 0.95, snow_kind);
			float gap;
			vec2 lump_middle;
			vec3 lump = cells(p.xz / 1.3 + (fine.rg - 0.5) * 0.4, gap, lump_middle);
			float is_block = step(0.5, lump.z) * clamp(gap * 12.5 - 0.5, 0.0, 1.0);
			vec2 lean = (lump.xy - 0.5) * 0.9 - lump_middle * 0.9;
			float tone = lump.x;
			float seen = fade(0.4, 1.2, px);
			if (is_block < 1.0 && px < 0.5) {
				float gap_lump;
				lump = cells(p.xz / 0.5 + (fine.rg - 0.5) * 1.6, gap_lump, lump_middle);
				lean = mix(lump.xy - 0.5 - lump_middle * 1.4, lean, is_block);
				gap = mix(gap_lump, gap, is_block);
				tone = mix(lump.z, tone, is_block);
				seen = mix(fade(0.15, 0.5, px), seen, is_block);
			} else {
				seen *= is_block;
			}
			seen *= lumps;
			float hollow = clamp(1.0 - gap * 3.3, 0.0, 1.0) * clamp(fine.g * 1.33 + grain.r * 0.89 - 0.55, 0.0, 1.0);
			snow_color *= mix(vec3(1.0), (0.9 + 0.12 * tone) * mix(vec3(1.0), vec3(0.66, 0.72, 0.8), hollow), seen);
			snow_normal.xz += lean * 0.95 * seen;
		}
		albedo += snow_color * snow_seen;
		normal += snow_normal * snow_lean;
		rough += snow_rough * snow_seen;
	}

	normal = normalize(normal);
	ALBEDO = albedo;
	NORMAL = mat3(VIEW_MATRIX) * normal;
	// The light of the sky is the same from all sides (EnvironmentVisuals), so rock
	// in the shade would be one flat dark tone. A wall has light back from the snow
	// at its foot too, and more of it on one side of a facet than on the other
	float to_one_side = 0.25 * dot(normal.xz, vec2(0.8, 0.6));
	AO = 1.0 + bare_stone * min(to_one_side, 0.0);
	EMISSION = albedo * snow_light * (bare_stone * (0.55 * (1.0 - max(normal.y, 0.0)) + max(to_one_side, 0.0)));
	ROUGHNESS = rough;
	SPECULAR = shine;
}
