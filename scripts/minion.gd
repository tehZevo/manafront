class_name Minion
extends CharacterBody3D
## Siege lane minion. Fully server-driven; clients just see synced state.
##
## Walks the navmesh toward the enemy base. Attacks the nearest enemy in
## aggro range: other minions first, then vulnerable structures, then heroes.
## Clients don't simulate; they interpolate between server snapshots.

const MAX_HEALTH := 150
const SPEED := 3.5
const DAMAGE := 12
const ATTACK_RANGE := 8.0
const AGGRO_RANGE := 11.0
const ATTACK_INTERVAL := 1.0
const RETARGET_INTERVAL := 0.25
const BAR_WIDTH := 0.8

var team := 0:
	set(value):
		team = value
		collision_layer = Teams.body_layer(team)
		collision_mask = Teams.body_mask(team)
		_apply_look()
var health := MAX_HEALTH
var alive := true
var sync_pos := Vector3.ZERO
var sync_yaw := 0.0
## Last in the sync config: its setter records the snapshot.
var sync_tick := 0:
	set(value):
		sync_tick = value
		if is_inside_tree() and not multiplayer.is_server():
			NetClock.observe(value)
			_snapshots.push(value, sync_pos, sync_yaw, 0.0)

var _snapshots := SnapshotBuffer.new()
## Server: recent positions, for lag-compensated shots.
var _lag_history := SnapshotBuffer.new()

## Server only: where to walk (the enemy base).
var goal := Vector3.ZERO

var _target: Node3D = null
var _retarget_in := 0.0
var _attack_cooldown := 0.0
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")


@onready var nav_agent: NavigationAgent3D = $NavAgent


func _ready() -> void:
	add_to_group("minions")
	_apply_look()
	if not multiplayer.is_server():
		global_position = sync_pos
		rotation.y = sync_yaw


func _apply_look() -> void:
	if not is_node_ready():
		return
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Teams.color(team).lightened(0.15)
	$Body.material_override = mat
	var bar_mat: StandardMaterial3D = $HealthBar/Fill.mesh.material.duplicate()
	bar_mat.albedo_color = Teams.color(team).lightened(0.3)
	$HealthBar/Fill.material_override = bar_mat


func _process(_delta: float) -> void:
	_update_health_bar()
	if not multiplayer.is_server() and not _snapshots.is_empty():
		var state := _snapshots.sample(NetClock.render_tick())
		global_position = state[0]
		rotation.y = state[1]


## Bar faces the camera; the fill shrinks toward the left as health drops.
func _update_health_bar() -> void:
	var frac := clampf(float(health) / MAX_HEALTH, 0.0, 1.0)
	var fill: MeshInstance3D = $HealthBar/Fill
	fill.scale.x = maxf(frac, 0.001)
	fill.position.x = -BAR_WIDTH * 0.5 * (1.0 - frac)
	var cam := get_viewport().get_camera_3d()
	if cam:
		$HealthBar.global_basis = cam.global_basis


func _physics_process(delta: float) -> void:
	if not multiplayer.is_server() or not alive:
		return
	_server_step(delta)
	sync_pos = global_position
	sync_yaw = rotation.y
	sync_tick = Engine.get_physics_frames()
	_lag_history.push(sync_tick, global_position, rotation.y, 0.0)


func _server_step(delta: float) -> void:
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
		move = _path_step(_target.global_position)
	else:
		move = _path_step(goal)
	move.y = 0.0
	if move.length() > 0.1:
		move = move.normalized() * SPEED
		_face(global_position + move)
	velocity.x = move.x
	velocity.z = move.z
	move_and_slide()


## Where this minion was at server `tick` (-1 = now). Server only.
func position_at(tick: float) -> Vector3:
	if tick < 0.0 or _lag_history.is_empty():
		return global_position
	return _lag_history.sample(tick)[0]


## Direction toward `dest` along the navmesh (straight line until it's baked).
func _path_step(dest: Vector3) -> Vector3:
	if NavigationServer3D.map_get_iteration_id(nav_agent.get_navigation_map()) == 0:
		return dest - global_position
	if nav_agent.target_position.distance_to(dest) > 1.0:
		nav_agent.target_position = dest
	if nav_agent.is_navigation_finished():
		return Vector3.ZERO
	return nav_agent.get_next_path_position() - global_position


func _face(point: Vector3) -> void:
	var d := point - global_position
	if Vector2(d.x, d.z).length() > 0.01:
		rotation.y = atan2(-d.x, -d.z)


func _target_valid(t) -> bool: # untyped: t may be a freed object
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
	Sfx.play_at("minion_shot", from)
	Fx.line(get_tree(), from, to, Teams.color(team).lightened(0.5), 0.06)
