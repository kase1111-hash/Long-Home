class_name RouteSurveyor
extends Node
## Prints the map (TopoMapGenerator) and draws the guidebook (RouteSurvey) while
## the game goes on: a little in every frame, less of it while somebody is on the
## mountain. It lives under the TerrainService. Once it is there it begins by
## itself with every mountain that is loaded, and with every day on which the last
## one's changes are taken back.
##
## Nobody needs to wait for it: a MapPane shows the map when it is there, and for
## the guidebook there are RouteSurvey.is_drawn(), get_progress(), and lines()
## with what there is.

## How long it may take in one frame (microseconds): behind a menu, a map or a
## note nothing moves; on the way down everything does
const BUDGET_USEC := 7000
const RIDING_BUDGET_USEC := 1500
## Less than this is not worth beginning with
const LEAST_USEC := 300

var terrain: TerrainService = null
var _printer: TopoMapGenerator = TopoMapGenerator.new()


## The surveyor of a terrain service, who sets to work if there is something to do
static func of(service: TerrainService) -> RouteSurveyor:
	var surveyor := service.get_node_or_null("RouteSurveyor") as RouteSurveyor
	if surveyor == null:
		surveyor = RouteSurveyor.new()
		surveyor.name = "RouteSurveyor"
		surveyor.terrain = service
		service.add_child(surveyor)
	surveyor.set_to_work()
	return surveyor


func _ready() -> void:
	# The pause menu holds everything still, and the map there wants the lines
	process_mode = Node.PROCESS_MODE_ALWAYS
	terrain.terrain_updated.connect(set_to_work)


func set_to_work() -> void:
	if not _printer.is_printed(terrain) or not RouteSurvey.is_drawn(terrain):
		set_process(true)


func _process(_delta: float) -> void:
	if not terrain.is_loaded():
		# (The mountain is being loaded, or put back as it was)
		return
	var riding := GameStateManager.current_state == GameEnums.GameState.DESCENT and not get_tree().paused
	# (On the way down the ground ahead of the climber comes first: what it has
	# taken of this frame is not there for the map)
	var budget := RIDING_BUDGET_USEC - terrain.busy_usec if riding else BUDGET_USEC
	if budget < LEAST_USEC:
		return
	var until := Time.get_ticks_usec() + budget
	# The map first: that is what one looks at
	if _printer.go_on(terrain, until) and RouteSurvey.go_on(terrain, until):
		set_process(false)
