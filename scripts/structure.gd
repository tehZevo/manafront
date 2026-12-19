class_name Structure
extends StaticBody3D
## Siege tower or base. Server owns health and shooting; state syncs via $Sync.
##
## A team's structures must fall in order: outer tower (order 0), inner tower
## (1), then base (2). Until the previous one is down, a structure is shielded.

@export var team := 0
## 0 = outer tower, 1 = inner tower, 2 = base.
@export var order := 0
@export var display_name := "Tower"
@export var max_health := 2500
@export var size := Vector3(3, 6, 3)
@export var attack_range := 16.0
@export var attack_damage := 30
@export var attack_interval := 0.8

var active := false
var health := 0
var alive := true

var _shape: CollisionShape3D
var _mesh: MeshInstance3D
var _label: Label3D
var _attack_cooldown := 0.0


func _ready() -> void:
	add_to_group("structures")
	health = max_health
	_shape = CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	_shape.shape = box
	_shape.position.y = size.y / 2.0
	add_child(_shape)

	_mesh = MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Teams.color(team).darkened(0.15)
	if order == 2:
		mat.emission_enabled = true
		mat.emission = Teams.color(team)
		mat.emission_energy_multiplier = 0.4
	mesh.material = mat
	_mesh.mesh = mesh
	_mesh.position.y = size.y / 2.0
	add_child(_mesh)

	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.pixel_size = 0.006
	_label.font_size = 64
	_label.outline_size = 16
	_label.modulate = Teams.color(team)
	_label.position.y = size.y + 1.0
	add_child(_label)


func reset(on: bool) -> void:
	active = on
	health = max_health
	alive = true
	_attack_cooldown = 0.0


func radius() -> float:
	return maxf(size.x, size.z) / 2.0


## Can be damaged right now (all earlier structures of this team are down).
func is_vulnerable() -> bool:
	if not active or not alive:
		return false
	for s in get_tree().get_nodes_in_group("structures"):
		if s.team == team and s.order < order and s.alive:
			return false
	return true


## Server. Returns true if this destroyed the structure.
func take_damage(amount: int, attacker: Node) -> bool:
	if not multiplayer.is_server() or not is_vulnerable():
		return false
	health = maxi(health - amount, 0)
	if health == 0:
		alive = false
		var m := get_tree().get_first_node_in_group("match")
		m.announce("%s destroyed the %s" % [m.who(attacker), m.who(self)], "destroyed")
		return true
	return false


func _physics_process(delta: float) -> void:
	if not multiplayer.is_server() or not active or not alive or attack_damage <= 0:
		return
	var match_node := get_tree().get_first_node_in_group("match")
	if match_node == null or match_node.phase != match_node.Phase.PLAYING:
		return
	_attack_cooldown -= delta
	if _attack_cooldown > 0.0:
		return
	var target := _find_target()
	if target == null:
		return
	_attack_cooldown = attack_interval
	target.take_damage(attack_damage, self)
	show_shot.rpc(_muzzle(), target.global_position + Vector3.UP)


func _muzzle() -> Vector3:
	return global_position + Vector3.UP * (size.y + 0.3)


## Nearest enemy minion in range, otherwise nearest enemy hero. Needs line of sight.
func _find_target() -> Node3D:
	for group in ["minions", "players"]:
		var best: Node3D = null
		var best_dist := attack_range
		for t in get_tree().get_nodes_in_group(group):
			if t.team == team or not t.alive:
				continue
			var d := global_position.distance_to(t.global_position)
			if d <= best_dist and _clear_line(t.global_position + Vector3.UP):
				best = t
				best_dist = d
		if best:
			return best
	return null


func _clear_line(to: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(_muzzle(), to, 1, [get_rid()])
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()


@rpc("authority", "call_local", "unreliable")
func show_shot(from: Vector3, to: Vector3) -> void:
	if DisplayServer.get_name() == "headless":
		return
	Sfx.play_at("tower_shot", from)
	Fx.line(get_tree(), from, to, Teams.color(team).lightened(0.4), 0.12)


func _process(_delta: float) -> void:
	_mesh.visible = alive
	if _shape.disabled == alive:
		_shape.set_deferred("disabled", not alive)
	if not alive:
		_label.text = "%s - destroyed" % display_name
	elif active and not is_vulnerable():
		_label.text = "%s %d%% (shielded)" % [display_name, health * 100 / max_health]
	else:
		_label.text = "%s %d%%" % [display_name, health * 100 / max_health]
