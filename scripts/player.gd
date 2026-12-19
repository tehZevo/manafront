class_name Player
extends CharacterBody3D
## Third-person shooter character.
##
## Networking split:
## - The owning peer moves the character (position/rotation sync via OwnerSync).
## - The server owns health, ammo, reloading and alive (ServerSync), and does all
##   hit detection. Clients only *request* shots and reloads.

const WALK_SPEED := 5.0
const SPRINT_SPEED := 8.0
const ADS_SPEED_MULT := 0.55
const JUMP_VELOCITY := 5.5
const GROUND_ACCEL := 14.0
const AIR_ACCEL := 3.0

const MOUSE_SENS := 0.0025
const ADS_SENS_MULT := 0.6
const PITCH_LIMIT := deg_to_rad(80.0)

const HIP_ARM_LENGTH := 3.0
const ADS_ARM_LENGTH := 1.5
const HIP_FOV := 70.0
const ADS_FOV := 50.0
const SPRINT_FOV := 76.0
const CAMERA_LERP := 12.0

const MAX_HEALTH := 200
const RESPAWN_TIME := 3.0
const EYE_HEIGHT := 1.55
const HIT_MASK := 0b11 # world + players

@export var weapon: WeaponStats

# Synced from the owner.
var sprinting := false

# Synced from the server.
var health := MAX_HEALTH
var ammo := 0
var reloading := false
var alive := true:
	set = _set_alive

var aiming := false
var _fire_cooldown := 0.0
var _hit_marker_time := 0.0
var _last_server_shot_ms := -100000
var _reload_id := 0
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")

@onready var camera_pivot: Node3D = $CameraPivot
@onready var spring_arm: SpringArm3D = $CameraPivot/SpringArm3D
@onready var camera: Camera3D = $CameraPivot/SpringArm3D/Camera3D
@onready var gun: Node3D = $Gun
@onready var hud: CanvasLayer = $HUD
@onready var health_label: Label = $HUD/Health
@onready var ammo_label: Label = $HUD/Ammo
@onready var status_label: Label = $HUD/Status
@onready var hit_marker: Label = $HUD/HitMarker


func _enter_tree() -> void:
	# Node name is the owning peer id (set by the server before spawning).
	set_multiplayer_authority(str(name).to_int())
	$ServerSync.set_multiplayer_authority(1)


func _ready() -> void:
	ammo = weapon.magazine
	spring_arm.add_excluded_object(get_rid())
	var is_local := is_multiplayer_authority()
	camera.current = is_local
	hud.visible = is_local
	if is_local:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	print("[peer %d] player %s ready" % [multiplayer.get_unique_id(), name])


# --- Owner-side input -------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority():
		return
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if event is InputEventMouseMotion and captured:
		var sens := MOUSE_SENS * (ADS_SENS_MULT if aiming else 1.0)
		rotate_y(-event.relative.x * sens)
		camera_pivot.rotation.x = clampf(
			camera_pivot.rotation.x - event.relative.y * sens, -PITCH_LIMIT, PITCH_LIMIT)
	elif event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed and not captured:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		_fire_cooldown = 0.25 # don't shoot with the click that grabbed the mouse
		get_viewport().set_input_as_handled()


func _physics_process(delta: float) -> void:
	if not is_multiplayer_authority():
		return
	_update_hud(delta)
	if not alive:
		return

	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	var input := Vector2.ZERO
	if captured:
		input = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	aiming = captured and Input.is_action_pressed("aim")
	var firing := captured and Input.is_action_pressed("fire")
	sprinting = (captured and Input.is_action_pressed("sprint")
		and input.y < -0.1 and not aiming and not firing)

	if not is_on_floor():
		velocity.y -= _gravity * delta
	elif captured and Input.is_action_just_pressed("jump"):
		velocity.y = JUMP_VELOCITY

	var speed := SPRINT_SPEED if sprinting else WALK_SPEED
	if aiming:
		speed *= ADS_SPEED_MULT
	var target := (transform.basis * Vector3(input.x, 0.0, input.y)).normalized() * speed
	var accel := GROUND_ACCEL if is_on_floor() else AIR_ACCEL
	var t := 1.0 - exp(-accel * delta)
	velocity.x = lerpf(velocity.x, target.x, t)
	velocity.z = lerpf(velocity.z, target.z, t)
	move_and_slide()

	_update_camera(delta)

	_fire_cooldown -= delta
	if firing:
		_try_fire()
	if captured and Input.is_action_just_pressed("reload"):
		request_reload.rpc_id(1)


func _try_fire() -> void:
	if _fire_cooldown > 0.0 or reloading:
		return
	if ammo <= 0:
		_fire_cooldown = 0.25
		request_reload.rpc_id(1)
		return
	_fire_cooldown = 1.0 / weapon.fire_rate
	request_fire.rpc_id(1, _get_aim_point())


## What the crosshair is pointing at, from the camera.
func _get_aim_point() -> Vector3:
	var from := camera.global_position
	var to := from - camera.global_basis.z * weapon.max_range
	var query := PhysicsRayQueryParameters3D.create(from, to, HIT_MASK, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return hit.position if hit else to


func _update_camera(delta: float) -> void:
	var t := 1.0 - exp(-CAMERA_LERP * delta)
	var arm := ADS_ARM_LENGTH if aiming else HIP_ARM_LENGTH
	var fov := ADS_FOV if aiming else (SPRINT_FOV if sprinting else HIP_FOV)
	spring_arm.spring_length = lerpf(spring_arm.spring_length, arm, t)
	camera.fov = lerpf(camera.fov, fov, t)


func _update_hud(delta: float) -> void:
	health_label.text = "HP %d / %d" % [health, MAX_HEALTH]
	ammo_label.text = "RELOADING..." if reloading else "%d / %d" % [ammo, weapon.magazine]
	status_label.visible = not alive
	_hit_marker_time -= delta
	hit_marker.visible = _hit_marker_time > 0.0


# --- Server-side gameplay ---------------------------------------------------

@rpc("authority", "call_local", "reliable")
func request_fire(aim_point: Vector3) -> void:
	if not multiplayer.is_server():
		return
	if not alive or reloading or ammo <= 0 or sprinting:
		return
	var now := Time.get_ticks_msec()
	# 20% slack for network jitter.
	if now - _last_server_shot_ms < 1000.0 / weapon.fire_rate * 0.8:
		return
	_last_server_shot_ms = now
	ammo -= 1

	# Shoot from the character's head toward what the crosshair was on, so you
	# can't hit things the camera sees but the character can't.
	var origin := global_position + Vector3.UP * EYE_HEIGHT
	var dir := (aim_point - origin).normalized()
	var end := origin + dir * weapon.max_range
	var query := PhysicsRayQueryParameters3D.create(origin, end, HIT_MASK, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	var hit_pos := end
	if hit:
		hit_pos = hit.position
		if hit.collider is Player:
			hit.collider.take_damage(weapon.damage, self)

	var muzzle := gun.global_position - gun.global_basis.z * 0.3
	show_shot.rpc(muzzle, hit_pos)
	if ammo == 0:
		_start_reload()


@rpc("authority", "call_local", "reliable")
func request_reload() -> void:
	if not multiplayer.is_server():
		return
	if reloading or not alive or ammo == weapon.magazine:
		return
	_start_reload()


func _start_reload() -> void:
	reloading = true
	_reload_id += 1
	var id := _reload_id
	await get_tree().create_timer(weapon.reload_time).timeout
	if id != _reload_id or not alive:
		return
	ammo = weapon.magazine
	reloading = false


func take_damage(amount: int, attacker: Player) -> void:
	if not multiplayer.is_server() or not alive:
		return
	health = maxi(health - amount, 0)
	attacker.confirm_hit.rpc_id(attacker.get_multiplayer_authority(), health == 0)
	if health == 0:
		_die(attacker)


func _die(attacker: Player) -> void:
	alive = false
	reloading = false
	_reload_id += 1
	print("%s eliminated %s" % [attacker.name, name])
	await get_tree().create_timer(RESPAWN_TIME).timeout
	if not is_inside_tree():
		return
	health = MAX_HEALTH
	ammo = weapon.magazine
	var arena := get_tree().get_first_node_in_group("arena")
	teleport.rpc_id(get_multiplayer_authority(), arena.random_spawn())
	alive = true


# --- Server -> client notifications -----------------------------------------

@rpc("any_peer", "call_local", "reliable")
func teleport(pos: Vector3) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	global_position = pos
	velocity = Vector3.ZERO


@rpc("any_peer", "call_local", "reliable")
func confirm_hit(killed: bool) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	_hit_marker_time = 0.15
	hit_marker.modulate = Color.RED if killed else Color.WHITE


@rpc("any_peer", "call_local", "unreliable")
func show_shot(from: Vector3, to: Vector3) -> void:
	if multiplayer.get_remote_sender_id() != 1 or DisplayServer.get_name() == "headless":
		return
	var mesh := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.9, 0.4)
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, mat)
	mesh.surface_add_vertex(from)
	mesh.surface_add_vertex(to)
	mesh.surface_end()
	var tracer := MeshInstance3D.new()
	tracer.mesh = mesh
	tracer.top_level = true
	get_tree().current_scene.add_child(tracer)
	get_tree().create_timer(0.06).timeout.connect(tracer.queue_free)


func _set_alive(value: bool) -> void:
	alive = value
	visible = value
	var shape := get_node_or_null("CollisionShape3D")
	if shape:
		shape.set_deferred("disabled", not value)
