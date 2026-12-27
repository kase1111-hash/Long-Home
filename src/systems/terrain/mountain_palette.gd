class_name MountainPalette
extends RefCounted
## The rock each mountain is made of: the colours its cliffs, scree and
## boulders share, so that a boulder looks as if it had come off the face above
## it. A mountain that is not listed gets a grey granite.

## Fresh, sunlit rock and the darker beds and cracks in it
var rock_light := Color(0.5, 0.48, 0.45)
var rock_dark := Color(0.3, 0.29, 0.28)
## Broken rock lying about, and the earth where something grows
var scree := Color(0.47, 0.45, 0.42)
var soil := Color(0.33, 0.29, 0.23)
var lichen := Color(0.52, 0.53, 0.34)
## Beds of rock: metres from one to the next, and how far they dip (metres of
## height per metre along x and z)
var bed_height := 3.0
var bed_dip := Vector2(0.12, 0.05)


static func for_mountain(mountain_id: String) -> MountainPalette:
	var palette := MountainPalette.new()
	match mountain_id:
		"knife_edge":
			# Warm granite, blocky, hardly bedded
			palette.rock_light = Color(0.56, 0.5, 0.44)
			palette.rock_dark = Color(0.34, 0.3, 0.27)
			palette.scree = Color(0.52, 0.47, 0.42)
			palette.soil = Color(0.34, 0.29, 0.21)
			palette.bed_height = 4.5
			palette.bed_dip = Vector2(0.3, -0.15)
		"north_face":
			# Dark banded gneiss
			palette.rock_light = Color(0.44, 0.44, 0.46)
			palette.rock_dark = Color(0.22, 0.22, 0.25)
			palette.scree = Color(0.4, 0.4, 0.41)
			palette.bed_height = 2.2
			palette.bed_dip = Vector2(-0.2, 0.18)
		"the_couloir":
			# Rust-red porphyry
			palette.rock_light = Color(0.55, 0.42, 0.35)
			palette.rock_dark = Color(0.31, 0.22, 0.19)
			palette.scree = Color(0.48, 0.39, 0.34)
			palette.bed_height = 3.6
			palette.bed_dip = Vector2(0.08, 0.35)
		"storm_peak":
			# Blue-black slate
			palette.rock_light = Color(0.4, 0.42, 0.46)
			palette.rock_dark = Color(0.19, 0.2, 0.24)
			palette.scree = Color(0.36, 0.37, 0.4)
			palette.lichen = Color(0.45, 0.5, 0.4)
			palette.bed_height = 1.6
			palette.bed_dip = Vector2(0.4, 0.1)
		"long_way_down":
			# Pale limestone with a yellow band
			palette.rock_light = Color(0.63, 0.58, 0.49)
			palette.rock_dark = Color(0.42, 0.37, 0.3)
			palette.scree = Color(0.56, 0.52, 0.45)
			palette.bed_height = 2.8
			palette.bed_dip = Vector2(-0.06, 0.1)
	return palette
