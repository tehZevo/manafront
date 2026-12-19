class_name Flag
extends Node3D
## Capture the Flag flag. Server runs tick(); state syncs to clients.
##
## Enemies touching it pick it up. If the carrier dies (or respawns) it drops
## where they were. Dropped flags go home after RETURN_TIME, or straight away
## if a teammate touches them. Scoring is handled by Match.

enum State { HOME, CARRIED, DROPPED }

const PICKUP_RADIUS := 1.6
const RETURN_TIME := 10.0

@export var team := 0

var active := false
var state := State.HOME
## Node name of the carrying player ("" if none). Names, not ids: bots are "Bot<n>".
var carrier_name := ""
var return_left := 0.0
var home_position: Vector3
## Synced position; clients glide toward it (snapping on big jumps).
var sync_pos := Vector3.ZERO

var _carrier_life := 0
var _last_carrier_pos := Vector3.ZERO


func _ready() -> void:
	home_position = global_position
	sync_pos = position
	$Base.top_level = true
	$Base.global_position = home_position
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Teams.color(team)
	mat.emission_enabled = true
	mat.emission = Teams.color(team)
	mat.emission_energy_multiplier = 0.4
	$Cloth.material_override = mat
	$Base.material_override = mat


func _process(delta: float) -> void:
	visible = active
	$Base.visible = active
	if multiplayer.is_server():
		sync_pos = position
	elif position.distance_to(sync_pos) > 5.0:
		position = sync_pos
	else:
		position = position.lerp(sync_pos, 1.0 - exp(-15.0 * delta))


func reset(on: bool) -> void:
	active = on
	return_home()


func return_home() -> void:
	state = State.HOME
	carrier_name = ""
	return_left = 0.0
	global_position = home_position


func get_carrier() -> Player:
	if state != State.CARRIED:
		return null
	for p in get_tree().get_nodes_in_group("players"):
		if str(p.name) == carrier_name:
			return p
	return null


## Server: advance one physics step.
func tick(delta: float, players: Array) -> void:
	match state:
		State.CARRIED:
			var carrier := get_carrier()
			if carrier == null or not carrier.alive or carrier.life_id != _carrier_life:
				_drop()
				return
			_last_carrier_pos = carrier.global_position
			global_position = carrier.global_position + carrier.global_basis.z * 0.45 + Vector3.UP * 0.4
		State.DROPPED:
			return_left -= delta
			if return_left <= 0.0:
				_announce("%s returned home" % _label(), "flag_return")
				return_home()
				return
			_check_touch(players)
		State.HOME:
			_check_touch(players)


func _check_touch(players: Array) -> void:
	for p in players:
		if not p.alive or p.global_position.distance_to(global_position) > PICKUP_RADIUS:
			continue
		if p.team != team:
			state = State.CARRIED
			carrier_name = str(p.name)
			_carrier_life = p.life_id
			_last_carrier_pos = p.global_position
			_announce("%s took the %s" % [_who(p), _label()], "flag_take")
			return
		if state == State.DROPPED:
			_announce("%s returned the %s" % [_who(p), _label()], "flag_return")
			return_home()
			return


func _drop() -> void:
	state = State.DROPPED
	carrier_name = ""
	return_left = RETURN_TIME
	# Drop onto the ground under where the carrier was.
	var from := _last_carrier_pos + Vector3.UP * 0.5
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 50.0, 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	global_position = hit.position if hit else _last_carrier_pos
	_announce("%s dropped" % _label(), "flag_drop")


func _label() -> String:
	return Teams.bbcode(team, Teams.team_name(team) + " flag")


func _who(p: Node) -> String:
	return get_tree().get_first_node_in_group("match").who(p)


func _announce(text: String, sound := "") -> void:
	get_tree().get_first_node_in_group("match").announce(text, sound)


func status_text() -> String:
	var label := Teams.bbcode(team, Teams.team_name(team) + " flag")
	match state:
		State.CARRIED:
			var carrier := get_carrier()
			var who := carrier.hero.display_name if carrier else "?"
			return "%s: taken by %s" % [label, Teams.bbcode(1 - team, who)]
		State.DROPPED:
			return "%s: dropped (%ds)" % [label, ceili(return_left)]
	return "%s: home" % label
