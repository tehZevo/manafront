class_name KothPoint
extends Node3D
## King of the Hill capture zone. Server runs tick(); state syncs to clients.
##
## Rules: if only one team stands on the point it captures (or, if it already
## owns it, undoes the enemy's progress). Both teams on it = contested: nothing
## moves and the owner doesn't score. The owner scores while it holds the point.

## Seconds for one player to capture. Each extra teammate on the point adds
## CAPTURE_BONUS_PER_PLAYER speed, up to MAX_CAPTURE_MULT.
const CAPTURE_TIME := 8.0
const CAPTURE_BONUS_PER_PLAYER := 0.25
const MAX_CAPTURE_MULT := 2.0
## Half the zone's width/depth in metres.
@export var half_size := Vector2(4.2, 4.2)

var active := false
var owner_team := -1
var capture_team := -1
var progress := 0.0
var contested := false

@onready var _zone_mat: StandardMaterial3D = $Zone.mesh.material.duplicate()


func _ready() -> void:
	$Zone.material_override = _zone_mat


func reset(on: bool) -> void:
	active = on
	owner_team = -1
	capture_team = -1
	progress = 0.0
	contested = false


## Server: advance one physics step. Returns the team that scores this step, or -1.
func tick(delta: float, players: Array) -> int:
	var counts := [0, 0]
	for p in players:
		if p.alive and (p.team == 0 or p.team == 1) and contains(p.global_position):
			counts[p.team] += 1
	contested = counts[0] > 0 and counts[1] > 0
	var present := -1
	if counts[0] > 0 and counts[1] == 0:
		present = 0
	elif counts[1] > 0 and counts[0] == 0:
		present = 1

	var crowd: int = counts[present] if present != -1 else 1
	var step := delta / CAPTURE_TIME * minf(1.0 + CAPTURE_BONUS_PER_PLAYER * (crowd - 1), MAX_CAPTURE_MULT)
	if contested:
		pass
	elif present == -1:
		progress = maxf(progress - step * 0.5, 0.0) # slow decay when empty
	elif present == owner_team or (capture_team != present and progress > 0.0):
		progress = maxf(progress - step, 0.0) # undo the other team's capture
	else:
		capture_team = present
		progress += step
		if progress >= 1.0 - 0.0001:
			owner_team = present
			progress = 0.0
			get_tree().get_first_node_in_group("match").announce(
				Teams.bbcode(present, Teams.team_name(present)) + " captured the point", "capture")
	if progress <= 0.0 and present != capture_team:
		capture_team = -1
	return -1 if contested else owner_team


func contains(pos: Vector3) -> bool:
	var local := to_local(pos)
	return absf(local.x) <= half_size.x and absf(local.z) <= half_size.y \
		and local.y > -0.6 and local.y < 4.0


func status_text() -> String:
	var text := "Point: " + (Teams.bbcode(owner_team, "held by " + Teams.team_name(owner_team))
		if owner_team != -1 else "neutral")
	if contested:
		text += "  -  CONTESTED"
	elif progress > 0.0 and capture_team != -1:
		text += "  -  %s %d%%" % [Teams.bbcode(capture_team, Teams.team_name(capture_team) + " capturing"),
			int(progress * 100.0)]
	return text


func _process(_delta: float) -> void:
	visible = active
	var color := Teams.color(owner_team)
	if contested:
		color = color.lerp(Color.WHITE, 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.01))
	elif capture_team != -1:
		color = color.lerp(Teams.color(capture_team), progress)
	color.a = 0.4
	_zone_mat.albedo_color = color
