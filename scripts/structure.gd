class_name Structure
extends StaticBody3D
## Siege tower or base. Server owns health and shooting; state syncs via $Sync.
##
## Towers and bases fire a continuous laser at the closest enemy (hero or
## minion) in range and in sight, dealing attack_dps damage per second.
##
## Each team has two outer towers (order 0, never shielded), two base turrets
## (order 1, shielded while either outer tower stands) and the base (order 2,
## shielded while either base turret stands).

@export var team := 0
## 0 = outer tower, 1 = base turret, 2 = base.
@export var order := 0
@export var display_name := "Tower"
@export var max_health := 2500
@export var size := Vector3(3, 6, 3)
@export var attack_range := 16.0
## Laser damage per second.
@export var attack_dps := 40.0

## Damage is applied in chunks this often (keeps hit sounds/indicators sane).
const DAMAGE_INTERVAL := 0.25
const RETARGET_INTERVAL := 0.2

var active := false
var health := 0
var alive := true
## Synced: node path of what the laser is on ("" = off).
var beam_target := ""

var _target: Node3D = null
var _retarget_in := 0.0
var _damage_in := 0.0
var _beam: MeshInstance3D
var _beam_hum: AudioStreamPlayer3D
var _beam_was_on := false

var _shape: CollisionShape3D
var _mesh: MeshInstance3D
var _label: Label3D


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

	# Laser beam: a thin glowing cylinder stretched to the target each frame.
	_beam = MeshInstance3D.new()
	var beam_mesh := CylinderMesh.new()
	beam_mesh.top_radius = 0.07
	beam_mesh.bottom_radius = 0.07
	beam_mesh.height = 1.0
	beam_mesh.radial_segments = 8
	var beam_mat := StandardMaterial3D.new()
	beam_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	beam_mat.albedo_color = Teams.color(team).lightened(0.55)
	beam_mesh.material = beam_mat
	_beam.mesh = beam_mesh
	_beam.top_level = true
	_beam.visible = false
	add_child(_beam)
	_beam_hum = AudioStreamPlayer3D.new()
	_beam_hum.stream = Sfx.looping("laser_loop")
	_beam_hum.volume_db = Sfx.MIX.get("laser_loop", 0.0)
	_beam_hum.unit_size = Sfx.UNIT_SIZE
	_beam_hum.max_distance = Sfx.MAX_DISTANCE
	add_child(_beam_hum)


func reset(on: bool) -> void:
	active = on
	health = max_health
	alive = true
	beam_target = ""
	_target = null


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
	if not multiplayer.is_server():
		return
	var match_node := get_tree().get_first_node_in_group("match")
	if not active or not alive or attack_dps <= 0.0 or match_node == null \
			or match_node.phase != match_node.Phase.PLAYING:
		_set_target(null)
		return
	_retarget_in -= delta
	if _retarget_in <= 0.0 or not _target_valid(_target):
		_retarget_in = RETARGET_INTERVAL
		_set_target(_find_target())
	if _target == null:
		return
	_damage_in -= delta
	if _damage_in <= 0.0:
		_damage_in = DAMAGE_INTERVAL
		_target.take_damage(int(round(attack_dps * DAMAGE_INTERVAL)), self)


func _set_target(t: Node3D) -> void:
	if t != _target:
		_target = t
		_damage_in = 0.0 # first chunk lands right away
	beam_target = str(t.get_path()) if t else ""


func _target_valid(t) -> bool: # untyped: t may be a freed object
	return is_instance_valid(t) and t.alive and t.team != team \
		and global_position.distance_to(t.global_position) <= attack_range \
		and _clear_line(_aim_point(t))


func _muzzle() -> Vector3:
	return global_position + Vector3.UP * (size.y + 0.3)


## Closest enemy hero or minion in range and in sight.
func _find_target() -> Node3D:
	var best: Node3D = null
	var best_dist := attack_range
	for t in get_tree().get_nodes_in_group("minions") + get_tree().get_nodes_in_group("players"):
		if t.team == team or not t.alive:
			continue
		var d := global_position.distance_to(t.global_position)
		if d <= best_dist and _clear_line(_aim_point(t)):
			best = t
			best_dist = d
	return best


func _aim_point(t: Node3D) -> Vector3:
	return t.global_position + Vector3.UP * (0.55 if t is Minion else 1.0)


func _clear_line(to: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(_muzzle(), to, 1, [get_rid()])
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()


func _process(_delta: float) -> void:
	_update_beam()
	_mesh.visible = alive
	if _shape.disabled == alive:
		_shape.set_deferred("disabled", not alive)
	if not alive:
		_label.text = "%s - destroyed" % display_name
	elif active and not is_vulnerable():
		_label.text = "%s %d%% (shielded)" % [display_name, health * 100 / max_health]
	else:
		_label.text = "%s %d%%" % [display_name, health * 100 / max_health]


## Every peer: draw the laser to whatever beam_target names (using the locally
## rendered position, so it stays glued to the target).
func _update_beam() -> void:
	var t: Node3D = get_node_or_null(beam_target) if beam_target != "" else null
	var on := t != null and alive
	_beam.visible = on
	if on != _beam_was_on and DisplayServer.get_name() != "headless":
		if on:
			Sfx.play_at("tower_shot", _muzzle())
			_beam_hum.play()
		else:
			_beam_hum.stop()
	_beam_was_on = on
	if not on:
		return
	var from := _muzzle()
	var to := _aim_point(t)
	var length := from.distance_to(to)
	if length < 0.01:
		return
	var up := (to - from) / length
	var side := up.cross(Vector3.FORWARD if absf(up.y) < 0.99 else Vector3.RIGHT).normalized()
	# Slight flicker in width so it reads as energy.
	var w := 1.0 + 0.25 * sin(Time.get_ticks_msec() * 0.03)
	_beam.global_transform = Transform3D(
		Basis(side * w, up * length, up.cross(side).normalized() * w), (from + to) * 0.5)
