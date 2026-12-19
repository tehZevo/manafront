class_name Minion
extends CharacterBody3D
## Siege lane minion. Fully server-driven; clients just see synced state.
##
## Walks down the lane toward the enemy base. Attacks the nearest enemy in
## aggro range: other minions first, then shielded-off (vulnerable) structures,
## then heroes.

const MAX_HEALTH := 150
const SPEED := 3.5
const DAMAGE := 12
const ATTACK_RANGE := 8.0
const AGGRO_RANGE := 11.0
const ATTACK_INTERVAL := 1.0
const RETARGET_INTERVAL := 0.25

var team := 0:
	set(value):
		team = value
		_apply_look()
var health := MAX_HEALTH
var alive := true

## Server only: where to walk (enemy base) and the lane's centre line.
var goal := Vector3.ZERO
var lane_x := 0.0

var _target: Node3D = null
var _retarget_in := 0.0
var _attack_cooldown := 0.0
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")


func _ready() -> void:
	add_to_group("minions")
	_apply_look()


func _apply_look() -> void:
	if not is_node_ready():
		return
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Teams.color(team).lightened(0.15)
	$Body.material_override = mat
	var bar_mat: StandardMaterial3D = $HealthBar.mesh.material.duplicate()
	bar_mat.albedo_color = Teams.color(team).lightened(0.3)
	$HealthBar.material_override = bar_mat


func _process(_delta: float) -> void:
	$HealthBar.scale.x = maxf(float(health) / MAX_HEALTH, 0.01)


func _physics_process(delta: float) -> void:
	if not multiplayer.is_server() or not alive:
		return
	if not is_on_floor():
		velocity.y -= _gravity * delta
	else:
		velocity.y = 0.0

	_retarget_in -= delta
	if _retarget_in <= 0.0 or not _target_valid(_target):
		_retarget_in = RETARGET_INTERVAL
		_target = _find_target()

	_attack_cooldown -= delta
	var move := Vector3.ZERO
	if _target and _attack_distance(_target) <= ATTACK_RANGE:
		_face(_target.global_position)
		if _attack_cooldown <= 0.0:
			_attack_cooldown = ATTACK_INTERVAL
			_target.take_damage(DAMAGE, self)
			show_shot.rpc(global_position + Vector3.UP * 0.8, _target.global_position + Vector3.UP)
	elif _target:
		move = _target.global_position - global_position
	else:
		# Head down the lane, drifting back to its centre line.
		var ahead := signf(goal.z - global_position.z) * 4.0
		move = Vector3(lane_x, 0.0, global_position.z + ahead) - global_position
		if absf(goal.z - global_position.z) < 1.0:
			move = Vector3.ZERO
	move.y = 0.0
	if move.length() > 0.1:
		move = move.normalized() * SPEED
		_face(global_position + move)
	velocity.x = move.x
	velocity.z = move.z
	move_and_slide()


func _face(point: Vector3) -> void:
	var d := point - global_position
	if Vector2(d.x, d.z).length() > 0.01:
		rotation.y = atan2(-d.x, -d.z)


func _target_valid(t: Node3D) -> bool:
	if not is_instance_valid(t) or not t.alive or t.team == team:
		return false
	if t is Structure and not t.is_vulnerable():
		return false
	return _attack_distance(t) <= AGGRO_RANGE


## Distance to the target's edge (structures are big).
func _attack_distance(t: Node3D) -> float:
	var d := Vector2(t.global_position.x - global_position.x, t.global_position.z - global_position.z).length()
	return d - t.radius() if t is Structure else d


func _find_target() -> Node3D:
	for group in ["minions", "structures", "players"]:
		var best: Node3D = null
		var best_dist := AGGRO_RANGE
		for t in get_tree().get_nodes_in_group(group):
			if not _target_valid(t):
				continue
			var d := _attack_distance(t)
			if d <= best_dist:
				best = t
				best_dist = d
		if best:
			return best
	return null


## Server. Returns true if this killed the minion.
func take_damage(amount: int, _attacker: Node) -> bool:
	if not multiplayer.is_server() or not alive:
		return false
	health = maxi(health - amount, 0)
	if health == 0:
		alive = false
		queue_free()
		return true
	return false


@rpc("authority", "call_local", "unreliable")
func show_shot(from: Vector3, to: Vector3) -> void:
	if DisplayServer.get_name() == "headless":
		return
	Fx.line(get_tree(), from, to, Teams.color(team).lightened(0.5), 0.06)
