class_name MountainDatabase
extends Node
## Database of available mountains for descent
## Manages mountain data, player progress, and unlocks
##
## Design Philosophy:
## - Mountains are characters with personality
## - Progress unlocks knowledge, not access
## - Familiarity reduces unknown risk

# =============================================================================
# SIGNALS
# =============================================================================

signal mountain_unlocked(mountain_id: String)
signal mountain_knowledge_updated(mountain_id: String, level: GameEnums.KnowledgeLevel)
signal database_loaded()

# =============================================================================
# DATA STRUCTURES
# =============================================================================

## Logbook entries kept per mountain
const LOGBOOK_SIZE := 25

## Beating this mountain unlocks the full route (up and down) everywhere
const FINAL_MOUNTAIN := "long_way_down"
## The size of a mountain that does not say its own (MountainData.chunks)
const DEFAULT_CHUNKS := Vector2i(10, 10)
## Metres of line for a metre of descent on a mountain that does not say its own
const PLAIN_LINE_PER_METRE := 2.7
## Minutes of the mountain's clock that a kilometre of line takes on foot
const WALK_MINUTES_PER_KM := 95.0

class MountainData:
	## Unique identifier
	var id: String
	## Display name
	var name: String
	## Description/flavor text
	var description: String
	## Region/location
	var region: String

	## Summit elevation (meters)
	var summit_elevation: float
	## Base elevation (meters)
	var base_elevation: float
	## Total descent (meters)
	var total_descent: float

	## Difficulty rating (1-5)
	var difficulty: int
	## Technical sections count
	var technical_sections: int
	## Minutes of the mountain's clock the way down takes on foot (from its length,
	## see _load_mountains)
	var estimated_time: float

	## Terrain characteristics
	var primary_terrain: GameEnums.SurfaceType
	var has_mixed_terrain: bool
	var cliff_exposure: float  # 0-1
	var slide_risk: float  # 0-1
	## How many terrain chunks (64 m) the mountain has along x and along z
	var chunks: Vector2i = DEFAULT_CHUNKS
	## Metres down from the summit to base camp as built (0: a share of
	## total_descent, see get_built_descent)
	var built_descent: float = 0.0
	## Metres of line from the summit to base camp as built, seen from above
	## (TerrainService prints it when it lays the line; tests/test_stretches.gd
	## holds the two together. 0: PLAIN_LINE_PER_METRE)
	var built_line: float = 0.0
	## What the way down is made of, from the summit to base camp (see
	## _create_stretches; empty: a plain descent)
	var stretches: Array[Dictionary] = []
	## Metres above base camp up to which the snow gives way to rock and scree
	var snow_line: float = 45.0
	## Size of the glacier on the flank (0 = none, 1 = a big valley glacier)
	var glacier_extent: float = 0.0

	## Weather patterns
	var weather_volatility: float  # 0-1, how quickly weather changes
	var typical_temperature: float  # Celsius at summit
	var wind_exposure: float  # 0-1

	## Gear recommendations
	var rope_recommended: bool
	var rope_required: bool
	var bivy_possible: bool
	var crampons_required: bool

	## Path to terrain data file
	var terrain_file: String
	## Preview image path
	var preview_image: String
	## Topo map image path
	var topo_image: String

	## Unlock requirements
	var unlock_requirement: String  # empty = always available
	var prerequisite_mountains: Array[String] = []

	## Metres down from the summit to base camp on the mountain that is built
	func get_built_descent() -> float:
		return built_descent if built_descent > 0.0 else clampf(total_descent * 0.4, 200.0, 400.0)

	## Metres of line from the summit to base camp on it
	func get_line_length() -> float:
		return built_line if built_line > 0.0 else get_built_descent() * PLAIN_LINE_PER_METRE

	func get_difficulty_name() -> String:
		match difficulty:
			1: return "Beginner"
			2: return "Moderate"
			3: return "Challenging"
			4: return "Expert"
			5: return "Extreme"
			_: return "Unknown"

	func to_dict() -> Dictionary:
		return {
			"id": id,
			"name": name,
			"description": description,
			"region": region,
			"summit_elevation": summit_elevation,
			"base_elevation": base_elevation,
			"difficulty": difficulty,
			"technical_sections": technical_sections,
			"estimated_time": estimated_time,
			"terrain_file": terrain_file
		}


class MountainProgress:
	## Best outcome achieved
	var best_outcome: GameEnums.ResolutionType = GameEnums.ResolutionType.FATALITY
	## Number of attempts
	var attempts: int = 0
	## Number of clean returns
	var clean_returns: int = 0
	## Best time (minutes). This and the best scores, the routes and the hazards
	## belong to the ground as it is now (TerrainService.GROUND_SHAPE)
	var best_time: float = -1.0
	## Knowledge level
	var knowledge: GameEnums.KnowledgeLevel = GameEnums.KnowledgeLevel.UNKNOWN
	## Routes discovered
	var discovered_routes: Array[String] = []
	## Hazards discovered
	var discovered_hazards: Array[String] = []
	## Best route score, descent only and full route (0 = none yet)
	var best_score: int = 0
	var best_full_score: int = 0
	## The bests from before the ground was last changed, kept to be looked at:
	## nothing on the mountain as it is now can be measured against them
	var old_best_time: float = -1.0
	var old_best_score: int = 0
	var old_best_full_score: int = 0
	## Logbook: the most recent scored runs (RouteScorer.RouteScore.to_dict(),
	## and "old_map": true for one on ground of another shape)
	var logbook: Array[Dictionary] = []

	## Record a scored run; returns true when it is a new best for its mode (one
	## that began on the old map is only filed)
	func record_score(entry: Dictionary) -> bool:
		logbook.push_front(entry)
		while logbook.size() > MountainDatabase.LOGBOOK_SIZE:
			logbook.pop_back()
		if entry.get("old_map", false):
			return false
		var total: int = entry.get("total", 0)
		var is_full: bool = int(entry.get("mode", GameEnums.RouteMode.DESCENT)) == GameEnums.RouteMode.FULL_ROUTE
		if is_full:
			if total > best_full_score:
				best_full_score = total
				return true
		elif total > best_score:
			best_score = total
			return true
		return false

	## time: minutes taken (0: not a time to compare, the run began on ground of
	## another shape)
	func update_from_run(outcome: GameEnums.ResolutionType, time: float) -> void:
		attempts += 1

		if outcome < best_outcome:  # Lower enum = better outcome
			best_outcome = outcome

		if outcome == GameEnums.ResolutionType.CLEAN_RETURN:
			clean_returns += 1
			if time > 0.0 and (best_time < 0 or time < best_time):
				best_time = time

		_update_knowledge()

	func _update_knowledge() -> void:
		if attempts == 0:
			knowledge = GameEnums.KnowledgeLevel.UNKNOWN
		elif clean_returns == 0:
			knowledge = GameEnums.KnowledgeLevel.ATTEMPTED
		elif clean_returns == 1:
			knowledge = GameEnums.KnowledgeLevel.FAMILIAR
		elif clean_returns < 5:
			knowledge = GameEnums.KnowledgeLevel.EXPERIENCED
		else:
			knowledge = GameEnums.KnowledgeLevel.MASTERED

	## The bests were set on ground that is not there any more: put them with the
	## old map's, and start afresh. What the climber has done (attempts, returns,
	## unlocks, the logbook) stays.
	func _file_as_old_map() -> void:
		if best_time > 0.0 and (old_best_time <= 0.0 or best_time < old_best_time):
			old_best_time = best_time
		old_best_score = maxi(old_best_score, best_score)
		old_best_full_score = maxi(old_best_full_score, best_full_score)
		best_time = -1.0
		best_score = 0
		best_full_score = 0
		discovered_routes.clear()
		discovered_hazards.clear()
		for entry in logbook:
			entry["old_map"] = true

	## The old map's bests in a few words ("" when there are none):
	## "15m, 210 pts, full route 480 pts"
	func get_old_map_text() -> String:
		var parts := PackedStringArray()
		if old_best_time > 0.0:
			parts.append(RoutePlanner.format_time(old_best_time))
		if old_best_score > 0:
			parts.append("%d pts" % old_best_score)
		if old_best_full_score > 0:
			parts.append("full route %d pts" % old_best_full_score)
		return ", ".join(parts)

	func to_dict() -> Dictionary:
		return {
			"ground_shape": TerrainService.GROUND_SHAPE,
			"old_map": {
				"best_time": old_best_time,
				"best_score": old_best_score,
				"best_full_score": old_best_full_score,
			},
			"best_outcome": best_outcome,
			"attempts": attempts,
			"clean_returns": clean_returns,
			"best_time": best_time,
			"knowledge": knowledge,
			"routes": discovered_routes,
			"hazards": discovered_hazards,
			"best_score": best_score,
			"best_full_score": best_full_score,
			"logbook": logbook
		}

	static func from_dict(data: Dictionary) -> MountainProgress:
		var progress := MountainProgress.new()
		progress.best_outcome = data.get("best_outcome", GameEnums.ResolutionType.FATALITY)
		progress.attempts = data.get("attempts", 0)
		progress.clean_returns = data.get("clean_returns", 0)
		progress.best_time = data.get("best_time", -1.0)
		progress.knowledge = data.get("knowledge", GameEnums.KnowledgeLevel.UNKNOWN)
		progress.discovered_routes.assign(data.get("routes", []))
		progress.discovered_hazards.assign(data.get("hazards", []))
		progress.best_score = int(data.get("best_score", 0))
		progress.best_full_score = int(data.get("best_full_score", 0))
		for entry in data.get("logbook", []):
			if entry is Dictionary:
				progress.logbook.append(entry)
		if data.get("old_map") is Dictionary:
			var old_map: Dictionary = data["old_map"]
			progress.old_best_time = float(old_map.get("best_time", -1.0))
			progress.old_best_score = int(old_map.get("best_score", 0))
			progress.old_best_full_score = int(old_map.get("best_full_score", 0))
		# (what was filed before the ground had a number is of the first shape)
		if int(data.get("ground_shape", 1)) != TerrainService.GROUND_SHAPE:
			progress._file_as_old_map()
		return progress


# =============================================================================
# STATE
# =============================================================================

## All mountains in database
var mountains: Dictionary = {}  # id -> MountainData

## Player progress per mountain
var progress: Dictionary = {}  # id -> MountainProgress

## Currently selected mountain
var selected_mountain: String = ""

## Is database loaded
var is_loaded: bool = false

## Route mode for the next run (descent only, or the full route once unlocked)
var selected_route_mode: GameEnums.RouteMode = GameEnums.RouteMode.DESCENT

## Developer/test override: full route available without beating the game
var full_route_override: bool = false


# =============================================================================
# INITIALIZATION
# =============================================================================

func _ready() -> void:
	ServiceLocator.register_service("MountainDatabase", self)
	_load_mountains()
	_load_progress()
	print("[MountainDatabase] Initialized with %d mountains" % mountains.size())


func _load_mountains() -> void:
	# Create built-in mountains
	_create_builtin_mountains()
	_create_stretches()
	for mountain: MountainData in mountains.values():
		mountain.estimated_time = snappedf(mountain.get_line_length() / 1000.0 * WALK_MINUTES_PER_KM, 10.0)

	# Load any custom mountains from files
	_load_custom_mountains()

	is_loaded = true
	database_loaded.emit()


func _create_builtin_mountains() -> void:
	# Tutorial Mountain - The Knife Edge
	var knife_edge := MountainData.new()
	knife_edge.id = "knife_edge"
	knife_edge.name = "The Knife Edge"
	knife_edge.description = "A narrow ridge descent. Perfect for learning the basics of alpine movement and understanding terrain."
	knife_edge.region = "Training Grounds"
	knife_edge.summit_elevation = 3200.0
	knife_edge.base_elevation = 2400.0
	knife_edge.total_descent = 800.0
	knife_edge.chunks = Vector2i(12, 28)
	knife_edge.built_descent = 600.0
	knife_edge.built_line = 1690.0
	knife_edge.difficulty = 1
	knife_edge.technical_sections = 0
	knife_edge.primary_terrain = GameEnums.SurfaceType.SNOW_FIRM
	knife_edge.has_mixed_terrain = false
	knife_edge.cliff_exposure = 0.2
	knife_edge.glacier_extent = 0.0
	knife_edge.slide_risk = 0.3
	knife_edge.weather_volatility = 0.2
	knife_edge.typical_temperature = -5.0
	knife_edge.wind_exposure = 0.4
	knife_edge.rope_recommended = false
	knife_edge.rope_required = false
	knife_edge.bivy_possible = false
	knife_edge.crampons_required = false
	knife_edge.terrain_file = "res://assets/terrain/knife_edge.tres"
	knife_edge.preview_image = "res://assets/images/mountains/knife_edge.png"
	mountains[knife_edge.id] = knife_edge

	# North Face - Moderate difficulty
	var north_face := MountainData.new()
	north_face.id = "north_face"
	north_face.name = "North Face"
	north_face.description = "A classic alpine descent with varied terrain. Mixed snow and ice with some exposed sections."
	north_face.region = "Alpine Peaks"
	north_face.summit_elevation = 4100.0
	north_face.base_elevation = 2800.0
	north_face.total_descent = 1300.0
	north_face.chunks = Vector2i(12, 34)
	north_face.built_descent = 780.0
	north_face.built_line = 2150.0
	north_face.difficulty = 2
	north_face.technical_sections = 2
	north_face.primary_terrain = GameEnums.SurfaceType.SNOW_FIRM
	north_face.has_mixed_terrain = true
	north_face.cliff_exposure = 0.4
	north_face.glacier_extent = 0.45
	north_face.slide_risk = 0.5
	north_face.weather_volatility = 0.4
	north_face.typical_temperature = -10.0
	north_face.wind_exposure = 0.6
	north_face.rope_recommended = true
	north_face.rope_required = false
	north_face.bivy_possible = true
	north_face.crampons_required = true
	north_face.terrain_file = "res://assets/terrain/north_face.tres"
	north_face.preview_image = "res://assets/images/mountains/north_face.png"
	north_face.prerequisite_mountains = ["knife_edge"]
	mountains[north_face.id] = north_face

	# The Couloir - Challenging
	var couloir := MountainData.new()
	couloir.id = "the_couloir"
	couloir.name = "The Couloir"
	couloir.description = "A steep gully descent requiring technical skills. Ice and hard snow, and cliff bands to rope down or to find a way round."
	couloir.region = "High Peaks"
	couloir.summit_elevation = 4500.0
	couloir.base_elevation = 3000.0
	couloir.total_descent = 1500.0
	couloir.chunks = Vector2i(12, 38)
	couloir.built_descent = 950.0
	couloir.built_line = 2430.0
	couloir.difficulty = 3
	couloir.technical_sections = 4
	couloir.primary_terrain = GameEnums.SurfaceType.ICE
	couloir.has_mixed_terrain = true
	couloir.cliff_exposure = 0.6
	couloir.glacier_extent = 0.3
	couloir.slide_risk = 0.7
	couloir.weather_volatility = 0.5
	couloir.typical_temperature = -15.0
	couloir.wind_exposure = 0.3  # Protected in gully
	couloir.rope_recommended = true
	couloir.rope_required = true
	couloir.bivy_possible = false
	couloir.crampons_required = true
	couloir.terrain_file = "res://assets/terrain/couloir.tres"
	couloir.preview_image = "res://assets/images/mountains/couloir.png"
	couloir.prerequisite_mountains = ["north_face"]
	mountains[couloir.id] = couloir

	# Storm Peak - Expert
	var storm_peak := MountainData.new()
	storm_peak.id = "storm_peak"
	storm_peak.name = "Storm Peak"
	storm_peak.description = "Infamous for sudden weather changes. Long descent with exposure and unpredictable conditions."
	storm_peak.region = "Remote Range"
	storm_peak.summit_elevation = 5200.0
	storm_peak.base_elevation = 3200.0
	storm_peak.total_descent = 2000.0
	storm_peak.chunks = Vector2i(12, 46)
	storm_peak.built_descent = 1130.0
	storm_peak.built_line = 3060.0
	storm_peak.difficulty = 4
	storm_peak.technical_sections = 6
	storm_peak.primary_terrain = GameEnums.SurfaceType.MIXED
	storm_peak.has_mixed_terrain = true
	storm_peak.cliff_exposure = 0.7
	storm_peak.glacier_extent = 0.65
	storm_peak.slide_risk = 0.6
	storm_peak.weather_volatility = 0.9
	storm_peak.typical_temperature = -20.0
	storm_peak.wind_exposure = 0.8
	storm_peak.rope_recommended = true
	storm_peak.rope_required = true
	storm_peak.bivy_possible = true
	storm_peak.crampons_required = true
	storm_peak.terrain_file = "res://assets/terrain/storm_peak.tres"
	storm_peak.preview_image = "res://assets/images/mountains/storm_peak.png"
	storm_peak.prerequisite_mountains = ["the_couloir"]
	mountains[storm_peak.id] = storm_peak

	# The Long Way Down - Extreme
	var long_way := MountainData.new()
	long_way.id = "long_way_down"
	long_way.name = "The Long Way Down"
	long_way.description = "The ultimate test. Massive vertical, multiple technical sections, and unforgiving terrain. Many have tried. Few return."
	long_way.region = "The Barrier"
	long_way.summit_elevation = 6100.0
	long_way.base_elevation = 3400.0
	long_way.total_descent = 2700.0
	long_way.chunks = Vector2i(12, 56)
	long_way.built_descent = 1350.0
	long_way.built_line = 3860.0
	long_way.difficulty = 5
	long_way.technical_sections = 10
	long_way.primary_terrain = GameEnums.SurfaceType.MIXED
	long_way.has_mixed_terrain = true
	long_way.cliff_exposure = 0.9
	long_way.glacier_extent = 0.9
	long_way.slide_risk = 0.8
	long_way.weather_volatility = 0.7
	long_way.typical_temperature = -25.0
	long_way.wind_exposure = 0.7
	long_way.rope_recommended = true
	long_way.rope_required = true
	long_way.bivy_possible = true
	long_way.crampons_required = true
	long_way.terrain_file = "res://assets/terrain/long_way_down.tres"
	long_way.preview_image = "res://assets/images/mountains/long_way_down.png"
	long_way.prerequisite_mountains = ["storm_peak"]
	mountains[long_way.id] = long_way


## What each mountain asks on the way down, from the summit to base camp.
##
## A stretch says what it is (kind: ProceduralMountainGenerator.StretchKind), how
## long it is down the mountain (length, metres; all of them together are fitted
## to the length of the ground), how steep the line is on it (grade, degrees),
## and how far the line moves across the mountain (shift, metres). What else it
## may say depends on the kind; an icy pitch wants gentle snow below it, where
## whoever slid down it can stop:
##   open    half width of the open snow (metres)
##   BOWL    foot: how steep it still is at its foot (degrees); lips: how many
##   COULOIR half: half width where it is narrowest; wall: height of its walls;
##           bend: how far it swings to either side (metres)
##   BAND, SHELF  height: of the cliff; ramp: steepness of the way through it
##           (degrees); gap: half width of that way (metres)
##   GLACIER rows: metres from one row of crevasses to the next; weave: how far
##           the way through swings to either side
##   GATES   rows: metres between them; weave: how far they are set over;
##           trees: made of trees (true) or boulders (false); first: metres down to
##           the first of them, far enough to see it over the edge of a bench
##   FORK    out: how far the long way swings out; height: of the cliff between;
##           chute: steepness of the direct way through it (degrees)
func _create_stretches() -> void:
	var kinds := ProceduralMountainGenerator.StretchKind
	mountains["knife_edge"].stretches.assign([
		{"kind": kinds.SUMMIT, "length": 70.0, "grade": 18.0},
		{"kind": kinds.RUN, "length": 130.0, "grade": 21.0, "shift": 40.0},
		{"kind": kinds.BOWL, "length": 260.0, "grade": 26.0, "foot": 18.0, "shift": 40.0, "lips": 2},
		{"kind": kinds.RUN, "length": 90.0, "grade": 14.0, "shift": -30.0},
		{"kind": kinds.SHELF, "length": 130.0, "shift": -110.0, "height": 11.0, "ramp": 28.0, "gap": 12.0},
		{"kind": kinds.RUN, "length": 170.0, "grade": 21.0, "shift": 20.0},
		{"kind": kinds.GATES, "length": 250.0, "grade": 20.0, "shift": 60.0, "rows": 34.0, "weave": 4.5, "trees": true},
		{"kind": kinds.RUN, "length": 120.0, "grade": 16.0},
		{"kind": kinds.COULOIR, "length": 170.0, "grade": 27.0, "half": 13.0, "wall": 10.0, "bend": 8.0},
		{"kind": kinds.BENCH, "length": 64.0, "grade": 13.0},
		{"kind": kinds.RUN_OUT, "length": 190.0, "grade": 18.0},
	])
	mountains["north_face"].stretches.assign([
		{"kind": kinds.SUMMIT, "length": 60.0, "grade": 20.0},
		{"kind": kinds.BOWL, "length": 270.0, "grade": 26.0, "foot": 18.0, "shift": 50.0, "lips": 3},
		{"kind": kinds.RUN, "length": 90.0, "grade": 14.0},
		{"kind": kinds.BAND, "length": 175.0, "grade": 14.0, "shift": -120.0, "height": 18.0, "ramp": 30.0, "gap": 10.0},
		{"kind": kinds.RUN, "length": 140.0, "grade": 23.0},
		{"kind": kinds.GLACIER, "length": 330.0, "grade": 18.0, "shift": 90.0, "rows": 40.0, "weave": 7.0},
		{"kind": kinds.RUN, "length": 110.0, "grade": 23.0},
		{"kind": kinds.FORK, "length": 300.0, "grade": 23.0, "out": 95.0, "height": 14.0},
		{"kind": kinds.GATES, "length": 250.0, "grade": 21.0, "shift": -40.0, "rows": 32.0, "weave": 5.0, "trees": true},
		{"kind": kinds.RUN_OUT, "length": 240.0, "grade": 19.0},
	])
	mountains["the_couloir"].stretches.assign([
		{"kind": kinds.SUMMIT, "length": 50.0, "grade": 22.0},
		{"kind": kinds.RUN, "length": 80.0, "grade": 25.0, "shift": -30.0},
		{"kind": kinds.COULOIR, "length": 420.0, "grade": 31.0, "half": 8.5, "wall": 19.0, "bend": 13.0},
		{"kind": kinds.BENCH, "length": 68.0, "grade": 13.0},
		{"kind": kinds.BOWL, "length": 230.0, "grade": 28.0, "foot": 19.0, "shift": 60.0, "lips": 2},
		{"kind": kinds.BAND, "length": 180.0, "grade": 14.0, "shift": 130.0, "height": 22.0, "ramp": 31.0, "gap": 9.0},
		{"kind": kinds.ICY_PITCH, "length": 100.0, "grade": 26.0},
		{"kind": kinds.RUN, "length": 130.0, "grade": 18.0},
		{"kind": kinds.GLACIER, "length": 200.0, "grade": 17.0, "shift": -40.0, "rows": 38.0, "weave": 7.0},
		{"kind": kinds.COULOIR, "length": 280.0, "grade": 30.0, "shift": -30.0, "half": 7.8, "wall": 17.0, "bend": 12.0},
		{"kind": kinds.BENCH, "length": 68.0, "grade": 13.0},
		{"kind": kinds.FORK, "length": 300.0, "grade": 24.0, "out": -100.0, "height": 16.0},
		{"kind": kinds.RUN_OUT, "length": 240.0, "grade": 19.0},
	])
	mountains["storm_peak"].stretches.assign([
		{"kind": kinds.SUMMIT, "length": 60.0, "grade": 20.0},
		{"kind": kinds.ICY_PITCH, "length": 110.0, "grade": 25.0},
		{"kind": kinds.BENCH, "length": 64.0, "grade": 13.0},
		{"kind": kinds.SHELF, "length": 140.0, "shift": 160.0, "height": 20.0, "ramp": 31.0, "gap": 10.0},
		{"kind": kinds.BOWL, "length": 280.0, "grade": 29.0, "foot": 19.0, "shift": -40.0, "lips": 3},
		{"kind": kinds.RUN, "length": 120.0, "grade": 14.0},
		{"kind": kinds.GLACIER, "length": 420.0, "grade": 18.0, "shift": -120.0, "rows": 37.0, "weave": 7.0},
		{"kind": kinds.BAND, "length": 190.0, "grade": 14.0, "shift": 130.0, "height": 23.0, "ramp": 31.0, "gap": 8.5},
		{"kind": kinds.RUN, "length": 150.0, "grade": 24.0},
		{"kind": kinds.FORK, "length": 330.0, "grade": 24.0, "shift": -40.0, "out": 110.0, "height": 18.0},
		{"kind": kinds.ICY_PITCH, "length": 90.0, "grade": 25.0},
		{"kind": kinds.RUN, "length": 140.0, "grade": 14.0},
		{"kind": kinds.COULOIR, "length": 230.0, "grade": 30.5, "half": 8.5, "wall": 16.0, "bend": 12.0},
		{"kind": kinds.BENCH, "length": 68.0, "grade": 13.0},
		{"kind": kinds.GATES, "length": 260.0, "grade": 21.0, "shift": 50.0, "rows": 30.0, "weave": 5.5, "trees": false, "first": 40.0},
		{"kind": kinds.RUN_OUT, "length": 250.0, "grade": 19.0},
	])
	mountains["long_way_down"].stretches.assign([
		{"kind": kinds.SUMMIT, "length": 60.0, "grade": 20.0},
		{"kind": kinds.SHELF, "length": 145.0, "shift": -165.0, "height": 22.0, "ramp": 31.0, "gap": 9.5},
		{"kind": kinds.BOWL, "length": 300.0, "grade": 30.0, "foot": 20.0, "shift": 60.0, "lips": 4},
		{"kind": kinds.RUN, "length": 90.0, "grade": 14.0},
		{"kind": kinds.BAND, "length": 200.0, "grade": 14.0, "shift": 145.0, "height": 26.0, "ramp": 31.0, "gap": 8.0},
		{"kind": kinds.RUN, "length": 140.0, "grade": 22.0},
		{"kind": kinds.GLACIER, "length": 510.0, "grade": 18.0, "shift": -140.0, "rows": 36.0, "weave": 7.0},
		{"kind": kinds.COULOIR, "length": 300.0, "grade": 31.0, "half": 7.6, "wall": 21.0, "bend": 13.0},
		{"kind": kinds.BENCH, "length": 68.0, "grade": 13.0},
		{"kind": kinds.RUN, "length": 60.0, "grade": 18.0},
		{"kind": kinds.FORK, "length": 360.0, "grade": 24.0, "out": 118.0, "height": 20.0},
		{"kind": kinds.ICY_PITCH, "length": 90.0, "grade": 26.0},
		{"kind": kinds.BENCH, "length": 64.0, "grade": 13.0},
		{"kind": kinds.SHELF, "length": 140.0, "shift": 145.0, "height": 19.0, "ramp": 31.0, "gap": 9.0},
		{"kind": kinds.RUN, "length": 150.0, "grade": 20.0, "shift": -40.0},
		{"kind": kinds.GATES, "length": 306.0, "grade": 21.0, "shift": -60.0, "rows": 28.0, "weave": 6.0, "trees": false},
		{"kind": kinds.BAND, "length": 170.0, "grade": 14.0, "shift": 90.0, "height": 16.0, "ramp": 30.0, "gap": 9.0},
		{"kind": kinds.RUN_OUT, "length": 290.0, "grade": 18.0},
	])


func _load_custom_mountains() -> void:
	# Would load from user://mountains/ for mod support
	pass


# =============================================================================
# PROGRESS MANAGEMENT
# =============================================================================

func _load_progress() -> void:
	var file := FileAccess.open("user://mountain_progress.json", FileAccess.READ)
	if file == null:
		return

	var json := JSON.new()
	var error := json.parse(file.get_as_text())
	file.close()

	if error != OK:
		return

	var data: Dictionary = json.data
	for mountain_id in data:
		progress[mountain_id] = MountainProgress.from_dict(data[mountain_id])


func save_progress() -> void:
	var data := {}
	for mountain_id in progress:
		data[mountain_id] = progress[mountain_id].to_dict()

	var dir := DirAccess.open("user://")
	if dir == null:
		return

	var file := FileAccess.open("user://mountain_progress.json", FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(data))
		file.close()


func record_run(mountain_id: String, outcome: GameEnums.ResolutionType, time: float) -> void:
	if not progress.has(mountain_id):
		progress[mountain_id] = MountainProgress.new()

	var old_knowledge: GameEnums.KnowledgeLevel = progress[mountain_id].knowledge
	progress[mountain_id].update_from_run(outcome, time)

	if progress[mountain_id].knowledge != old_knowledge:
		mountain_knowledge_updated.emit(mountain_id, progress[mountain_id].knowledge)

	save_progress()

	# Check for unlocks
	_check_unlocks()


func _check_unlocks() -> void:
	for mountain_id in mountains:
		var mountain: MountainData = mountains[mountain_id]

		if _is_unlocked(mountain_id):
			continue

		# Check prerequisites
		var prereqs_met := true
		for prereq_id in mountain.prerequisite_mountains:
			if not _has_completed(prereq_id):
				prereqs_met = false
				break

		if prereqs_met:
			mountain_unlocked.emit(mountain_id)


func _is_unlocked(mountain_id: String) -> bool:
	var mountain: MountainData = mountains.get(mountain_id)
	if mountain == null:
		return false

	# No prerequisites = always unlocked
	if mountain.prerequisite_mountains.size() == 0:
		return true

	# Check all prerequisites completed
	for prereq_id in mountain.prerequisite_mountains:
		if not _has_completed(prereq_id):
			return false

	return true


func _has_completed(mountain_id: String) -> bool:
	if not progress.has(mountain_id):
		return false

	var p: MountainProgress = progress[mountain_id]
	return p.best_outcome <= GameEnums.ResolutionType.INJURED_RETURN


# =============================================================================
# QUERIES
# =============================================================================

func get_mountain(mountain_id: String) -> MountainData:
	return mountains.get(mountain_id)


func get_progress(mountain_id: String) -> MountainProgress:
	if not progress.has(mountain_id):
		progress[mountain_id] = MountainProgress.new()
	return progress[mountain_id]


func get_all_mountains() -> Array[MountainData]:
	var result: Array[MountainData] = []
	for mountain in mountains.values():
		result.append(mountain)
	return result


func get_available_mountains() -> Array[MountainData]:
	var result: Array[MountainData] = []
	for mountain_id in mountains:
		if _is_unlocked(mountain_id):
			result.append(mountains[mountain_id])
	return result


func get_locked_mountains() -> Array[MountainData]:
	var result: Array[MountainData] = []
	for mountain_id in mountains:
		if not _is_unlocked(mountain_id):
			result.append(mountains[mountain_id])
	return result


func is_unlocked(mountain_id: String) -> bool:
	return _is_unlocked(mountain_id)


func get_knowledge_level(mountain_id: String) -> GameEnums.KnowledgeLevel:
	return get_progress(mountain_id).knowledge


func select_mountain(mountain_id: String, ignore_lock: bool = false) -> bool:
	if not mountains.has(mountain_id):
		return false

	if not ignore_lock and not _is_unlocked(mountain_id):
		return false

	selected_mountain = mountain_id
	return true


func get_selected_mountain() -> MountainData:
	return mountains.get(selected_mountain)


# =============================================================================
# FULL ROUTE, SCORES, ROUTES CLIMBED
# =============================================================================

## The full route (up to the summit and all the way down) unlocks once the final
## mountain has been come down alive
func is_full_route_unlocked() -> bool:
	return full_route_override or _has_completed(FINAL_MOUNTAIN)


## Choose the route mode for the next run (full route only once unlocked)
func set_route_mode(mode: GameEnums.RouteMode) -> bool:
	if mode == GameEnums.RouteMode.FULL_ROUTE and not is_full_route_unlocked():
		selected_route_mode = GameEnums.RouteMode.DESCENT
		return false
	selected_route_mode = mode
	return true


func get_route_mode() -> GameEnums.RouteMode:
	if selected_route_mode == GameEnums.RouteMode.FULL_ROUTE and not is_full_route_unlocked():
		return GameEnums.RouteMode.DESCENT
	return selected_route_mode


## File a scored run in the mountain's logbook; true when it is a new best
func record_score(mountain_id: String, entry: Dictionary) -> bool:
	var p := get_progress(mountain_id)
	var is_best := p.record_score(entry)
	save_progress()
	return is_best


## Mark guidebook lines as climbed (ids from RouteSurvey)
func record_route_climbed(mountain_id: String, route_id: String) -> void:
	if route_id.is_empty():
		return
	var p := get_progress(mountain_id)
	if not route_id in p.discovered_routes:
		p.discovered_routes.append(route_id)
		save_progress()


func has_climbed_route(mountain_id: String, route_id: String) -> bool:
	return route_id in get_progress(mountain_id).discovered_routes


func get_mountains_by_difficulty(difficulty: int) -> Array[MountainData]:
	var result: Array[MountainData] = []
	for mountain in mountains.values():
		if mountain.difficulty == difficulty:
			result.append(mountain)
	return result


func get_mountains_by_region(region: String) -> Array[MountainData]:
	var result: Array[MountainData] = []
	for mountain in mountains.values():
		if mountain.region == region:
			result.append(mountain)
	return result
