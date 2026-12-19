class_name Player
extends CharacterBody3D
## Third-person hero character.
##
## Networking split:
## - The owning peer moves the character (position/rotation sync via OwnerSync).
## - The server owns team, hero, health, ammo, status effects and alive
##   (ServerSync), and does all hit detection and ability effects. Clients only
##   *request* shots, reloads, abilities and hero swaps.

const SPRINT_MULT := 1.55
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

const RESPAWN_TIME := 3.0
const EYE_HEIGHT := 1.55
const HIT_MASK := 0b11 # world + players/minions
## Heroes do reduced damage to towers and bases; minions do the real pushing.
const STRUCTURE_DAMAGE_MULT := 0.5
## Ult charge points gained per second just for being alive.
const ULT_PASSIVE_PER_SEC := 5.0
## How fast remote players catch up to their synced position (higher = snappier).
const NET_SMOOTHING := 18.0

# Synced from the owner (or the server, for bots). Remote peers smooth
# toward these instead of snapping, see _smooth_remote().
var sprinting := false
var sync_pos := Vector3.ZERO:
	set(value):
		sync_pos = value
		_net_received = true
var sync_yaw := 0.0
var sync_pitch := 0.0

# Synced from the server.
var player_name := "":
	set(value):
		player_name = value
		_apply_look()
var team := -1:
	set(value):
		team = value
		_apply_look()
var hero_index := 0:
	set(value):
		hero_index = value
		_apply_look()
var health := 200
var ammo := 0
var reloading := false
var alive := true:
	set = _set_alive
var fire_rate_mult := 1.0
var haste_mult := 1.0
## 0..1; ultimate is ready at 1.
var ult_charge := 0.0
var fortified := false:
	set(value):
		fortified = value
		var shield := get_node_or_null("Shield")
		if shield:
			shield.visible = value

## Server-controlled AI player (node name starts with "Bot").
var is_bot := false
## Server only: bumps on every respawn so objectives can tell a "new life".
var life_id := 0
## Server only: where this player first spawns (sent to the owner on join).
var spawn_position := Vector3.ZERO

var aiming := false
var _is_local := false # the human playing on this machine
var _net_received := false
var _move_input := Vector2.ZERO
var _brain: BotBrain
var _fire_cooldown := 0.0
var _hit_marker_time := 0.0
var _dash_time := 0.0
var _cooldowns := [0.0, 0.0] # owner-side Q/E cooldowns

# Server-side bookkeeping.
var _last_server_shot_ms := -100000
var _reload_id := 0
var _ability_ready_ms := [0, 0]
var _damage_mult := 1.0
var _overcharge_end_ms := 0
var _fortify_end_ms := 0
var _haste_end_ms := 0
var _heal_field_end_ms := 0
var _heal_field_pos := Vector3.ZERO
var _heal_field_power := 0.0
var _heal_field_radius := 0.0
var _heal_field_acc := 0.0

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")

@onready var camera_pivot: Node3D = $CameraPivot
@onready var spring_arm: SpringArm3D = $CameraPivot/SpringArm3D
@onready var camera: Camera3D = $CameraPivot/SpringArm3D/Camera3D
@onready var gun: Node3D = $Gun
@onready var hud: CanvasLayer = $HUD
@onready var nav_agent: NavigationAgent3D = $NavAgent


var hero: HeroData:
	get:
		return Heroes.LIST[hero_index]

var weapon: WeaponStats:
	get:
		return hero.weapon


func _enter_tree() -> void:
	# Node name is the owning peer id, or "Bot<n>" for server-run bots.
	is_bot = str(name).begins_with("Bot")
	set_multiplayer_authority(1 if is_bot else str(name).to_int())
	$ServerSync.set_multiplayer_authority(1)


func _ready() -> void:
	add_to_group("players")
	if multiplayer.is_server():
		health = hero.max_health
		ammo = weapon.magazine
	spring_arm.add_excluded_object(get_rid())
	_is_local = is_multiplayer_authority() and not is_bot
	camera.current = _is_local
	hud.visible = _is_local
	$NameTag.visible = not _is_local
	$Shield.visible = fortified
	_apply_look()
	if is_bot and multiplayer.is_server():
		_brain = BotBrain.new(self)
	if _is_local:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		if not multiplayer.is_server():
			# Position is owner-synced, so the server's spawn point doesn't
			# reach us on its own: ask for it.
			request_spawn_position.rpc_id(1)
	print("[peer %d] player %s ready" % [multiplayer.get_unique_id(), name])


func is_ally(other: Node) -> bool:
	return other.team == team and team != -1


# --- Owner-side input -------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if not _is_local:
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
	elif captured:
		for i in Heroes.LIST.size():
			if event.is_action_pressed("hero_%d" % (i + 1)):
				request_hero.rpc_id(1, i)


func _physics_process(delta: float) -> void:
	if multiplayer.is_server():
		_update_effects(delta)
	if not is_multiplayer_authority():
		_smooth_remote(delta)
		return
	for i in 2:
		_cooldowns[i] = maxf(_cooldowns[i] - delta, 0.0)
	if _is_local:
		_update_hud(delta)
	if alive:
		var intent := _brain.think(delta) if is_bot else _human_intent()
		_apply_intent(intent, delta)
	sync_pos = global_position
	sync_yaw = rotation.y
	sync_pitch = camera_pivot.rotation.x


## What a human wants to do this frame, read from the keyboard and mouse.
func _human_intent() -> Dictionary:
	var intent := {}
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return intent
	intent.move = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	intent.aim = Input.is_action_pressed("aim")
	intent.fire = Input.is_action_pressed("fire")
	intent.sprint = Input.is_action_pressed("sprint")
	intent.jump = Input.is_action_just_pressed("jump")
	intent.reload = Input.is_action_just_pressed("reload")
	intent.abilities = [Input.is_action_just_pressed("ability_1"), Input.is_action_just_pressed("ability_2")]
	intent.ult = Input.is_action_just_pressed("ultimate")
	return intent


## Move, shoot and use abilities from an intent dictionary (human or bot).
## Keys (all optional): move: Vector2, aim, fire, sprint, jump, reload: bool,
## aim_point: Vector3, abilities: [bool, bool], ult: bool.
func _apply_intent(intent: Dictionary, delta: float) -> void:
	var input: Vector2 = intent.get("move", Vector2.ZERO)
	_move_input = input
	aiming = intent.get("aim", false)
	var firing: bool = intent.get("fire", false)
	sprinting = intent.get("sprint", false) and input.y < -0.1 and not aiming and not firing

	if not is_on_floor():
		velocity.y -= _gravity * delta
	elif intent.get("jump", false):
		velocity.y = JUMP_VELOCITY

	_dash_time -= delta
	if _dash_time <= 0.0:
		var speed := hero.move_speed * haste_mult
		if sprinting:
			speed *= SPRINT_MULT
		if aiming:
			speed *= ADS_SPEED_MULT
		var target := (transform.basis * Vector3(input.x, 0.0, input.y)).normalized() * speed
		# In the air, only steer when there's input so leaps keep their momentum.
		if is_on_floor() or input != Vector2.ZERO:
			var accel := GROUND_ACCEL if is_on_floor() else AIR_ACCEL
			var t := 1.0 - exp(-accel * delta)
			velocity.x = lerpf(velocity.x, target.x, t)
			velocity.z = lerpf(velocity.z, target.z, t)
	move_and_slide()

	if _is_local:
		_update_camera(delta)

	_fire_cooldown -= delta
	if firing:
		_try_fire(intent.get("aim_point", _get_aim_point() if _is_local else global_position))
	if intent.get("reload", false):
		request_reload.rpc_id(1)
	var abilities: Array = intent.get("abilities", [false, false])
	for slot in 2:
		if abilities[slot] and _cooldowns[slot] <= 0.0:
			request_ability.rpc_id(1, slot)
	if intent.get("ult", false) and ult_charge >= 1.0:
		request_ultimate.rpc_id(1)


## Other peers' players: glide toward the latest synced state. Big jumps
## (respawns, teleports) snap.
func _smooth_remote(delta: float) -> void:
	if not _net_received:
		return
	if global_position.distance_to(sync_pos) > 4.0:
		global_position = sync_pos
	else:
		global_position = global_position.lerp(sync_pos, 1.0 - exp(-NET_SMOOTHING * delta))
	var t := 1.0 - exp(-NET_SMOOTHING * delta)
	rotation.y = lerp_angle(rotation.y, sync_yaw, t)
	camera_pivot.rotation.x = lerpf(camera_pivot.rotation.x, sync_pitch, t)


func _try_fire(aim_point: Vector3) -> void:
	if _fire_cooldown > 0.0 or reloading:
		return
	if ammo <= 0:
		_fire_cooldown = 0.25
		request_reload.rpc_id(1)
		return
	_fire_cooldown = 1.0 / (weapon.fire_rate * fire_rate_mult)
	request_fire.rpc_id(1, aim_point)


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
	$HUD/Health.text = "HP %d / %d" % [health, hero.max_health]
	$HUD/Ammo.text = ("RELOADING..." if reloading
		else "%s  %d / %d" % [weapon.display_name, ammo, weapon.magazine])
	$HUD/Hero.text = "%s - %s (%s) - Team %s" % [player_name, hero.display_name, hero.role, Teams.team_name(team)]
	$HUD/Hero.modulate = Teams.color(team)
	$HUD/Abilities.text = "[Q] %s  %s      [E] %s  %s      [F] %s  %s" % [
		hero.ability_q.display_name, _cooldown_text(0),
		hero.ability_e.display_name, _cooldown_text(1),
		hero.ability_ult.display_name,
		"READY!" if ult_charge >= 1.0 else "%d%%" % int(ult_charge * 100.0)]
	var effects: PackedStringArray = []
	if fire_rate_mult > 1.0:
		effects.append("OVERCHARGED")
	if fortified:
		effects.append("FORTIFIED")
	if haste_mult > 1.0:
		effects.append("HASTED")
	$HUD/Effects.text = "  ".join(effects)
	$HUD/Status.visible = not alive
	_hit_marker_time -= delta
	$HUD/HitMarker.visible = _hit_marker_time > 0.0


func _cooldown_text(slot: int) -> String:
	return "READY" if _cooldowns[slot] <= 0.0 else "%.0fs" % ceilf(_cooldowns[slot])


# --- Look -------------------------------------------------------------------

func _apply_look() -> void:
	if not is_node_ready():
		return
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Teams.color(team)
	body_mat.roughness = 0.6
	$Body.material_override = body_mat
	$Body.scale = Vector3(hero.body_scale, 1.0, hero.body_scale)
	var visor_mat := StandardMaterial3D.new()
	visor_mat.albedo_color = hero.accent_color
	visor_mat.emission_enabled = true
	visor_mat.emission = hero.accent_color
	visor_mat.emission_energy_multiplier = 1.5
	$Visor.material_override = visor_mat
	$Visor.position.z = -0.36 * hero.body_scale
	$NameTag.text = "%s\n%s" % [player_name, hero.display_name]
	$NameTag.modulate = Teams.color(team)


# --- Server-side gameplay ---------------------------------------------------

@rpc("authority", "call_local", "reliable")
func request_fire(aim_point: Vector3) -> void:
	if not multiplayer.is_server():
		return
	if not alive or reloading or ammo <= 0 or sprinting:
		return
	var now := Time.get_ticks_msec()
	# 20% slack for network jitter.
	if now - _last_server_shot_ms < 1000.0 / (weapon.fire_rate * fire_rate_mult) * 0.8:
		return
	_last_server_shot_ms = now
	ammo -= 1

	# Shoot from the character's head toward what the crosshair was on, so you
	# can't hit things the camera sees but the character can't.
	var origin := global_position + Vector3.UP * EYE_HEIGHT
	var aim_dir := (aim_point - origin).normalized()
	var space := get_world_3d().direct_space_state
	var ends := PackedVector3Array()
	var hit_any := false
	var killed_any := false
	for i in weapon.pellets:
		var dir := _spread(aim_dir, weapon.spread_degrees)
		var end := origin + dir * weapon.max_range
		var query := PhysicsRayQueryParameters3D.create(origin, end, HIT_MASK, [get_rid()])
		var hit := space.intersect_ray(query)
		if hit:
			end = hit.position
			var target = hit.collider
			if is_enemy_target(target):
				var damage := weapon.damage
				if target is Structure:
					damage = int(damage * STRUCTURE_DAMAGE_MULT)
				var before: int = target.health
				if target.take_damage(damage, self):
					killed_any = true
				if target.health < before:
					hit_any = true
					add_ult_points(before - target.health)
		ends.append(end)

	if hit_any:
		confirm_hit.rpc_id(get_multiplayer_authority(), killed_any)
	var muzzle := gun.global_position - gun.global_basis.z * 0.3
	show_shots.rpc(muzzle, ends)
	if ammo == 0:
		_start_reload()


## Something we can shoot: an alive enemy player, minion or structure.
func is_enemy_target(target: Object) -> bool:
	return (target != null and target.has_method("take_damage") and "team" in target
		and target.team != team and target.alive)


## Server: add ult charge from damage dealt or healing done.
func add_ult_points(points: float) -> void:
	if alive:
		ult_charge = minf(ult_charge + points / hero.ult_cost, 1.0)


## Server: heal, capped at max. Returns how much was actually healed.
func heal(amount: int) -> int:
	if not alive:
		return 0
	var healed := mini(amount, hero.max_health - health)
	health += healed
	return healed


static func _spread(dir: Vector3, degrees: float) -> Vector3:
	if degrees <= 0.0:
		return dir
	var side := dir.cross(Vector3.UP)
	if side.length_squared() < 0.001:
		side = Vector3.RIGHT
	side = side.normalized()
	var up := side.cross(dir).normalized()
	var angle := deg_to_rad(degrees) * sqrt(randf())
	var around := randf() * TAU
	var offset := (side * cos(around) + up * sin(around)) * tan(angle)
	return (dir + offset).normalized()


@rpc("authority", "reliable")
func request_spawn_position() -> void:
	if multiplayer.is_server():
		teleport.rpc_id(get_multiplayer_authority(), spawn_position)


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


@rpc("authority", "call_local", "reliable")
func request_hero(index: int) -> void:
	if not multiplayer.is_server():
		return
	if index < 0 or index >= Heroes.LIST.size() or index == hero_index:
		return
	hero_index = index
	_ability_ready_ms = [0, 0]
	ult_charge = 0.0
	if alive:
		server_respawn()


@rpc("authority", "call_local", "reliable")
func request_ability(slot: int) -> void:
	if not multiplayer.is_server() or not alive or slot < 0 or slot > 1:
		return
	var now := Time.get_ticks_msec()
	if now < _ability_ready_ms[slot]:
		return
	var ability: AbilityData = hero.ability_q if slot == 0 else hero.ability_e
	_ability_ready_ms[slot] = now + int(ability.cooldown * 1000.0)
	_use_ability(ability)
	ability_used.rpc_id(get_multiplayer_authority(), slot, ability.cooldown)


@rpc("authority", "call_local", "reliable")
func request_ultimate() -> void:
	if not multiplayer.is_server() or not alive or ult_charge < 1.0:
		return
	ult_charge = 0.0
	_use_ability(hero.ability_ult)
	print("%s used %s" % [name, hero.ability_ult.display_name])


## Server: apply an ability's effect (movement kinds are applied owner-side).
func _use_ability(ability: AbilityData) -> void:
	var end_ms := Time.get_ticks_msec() + int(ability.duration * 1000.0)
	match ability.kind:
		AbilityData.Kind.OVERCHARGE:
			fire_rate_mult = ability.power
			_overcharge_end_ms = end_ms
		AbilityData.Kind.FORTIFY:
			_damage_mult = ability.power
			fortified = true
			_fortify_end_ms = end_ms
		AbilityData.Kind.HEAL_PULSE:
			for p in _allies_near(ability.radius):
				add_ult_points(p.heal(int(ability.power)))
		AbilityData.Kind.HASTE_FIELD:
			for p in _allies_near(ability.radius):
				p.haste_mult = ability.power
				p._haste_end_ms = end_ms
		AbilityData.Kind.NOVA:
			var center := global_position + Vector3.UP
			var targets := get_tree().get_nodes_in_group("players") + get_tree().get_nodes_in_group("minions")
			for t in targets:
				if is_enemy_target(t) and t.global_position.distance_to(global_position) <= ability.radius \
						and _clear_line(center, t.global_position + Vector3.UP):
					t.take_damage(int(ability.power), self)
		AbilityData.Kind.TEAM_FORTIFY:
			for p in _allies_near(ability.radius):
				p._damage_mult = ability.power
				p.fortified = true
				p._fortify_end_ms = end_ms
		AbilityData.Kind.HEAL_FIELD:
			_heal_field_end_ms = end_ms
			_heal_field_pos = global_position
			_heal_field_power = ability.power
			_heal_field_radius = ability.radius
			_heal_field_acc = 0.0
	if ability.radius > 0.0:
		ability_fx.rpc(ability.kind, global_position, ability.radius, maxf(ability.duration, 0.35))


## True if no world geometry is between the two points.
func _clear_line(from: Vector3, to: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(from, to, 1)
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()


## Alive teammates within `radius`, including self.
func _allies_near(radius: float) -> Array[Player]:
	var result: Array[Player] = []
	for p in get_tree().get_nodes_in_group("players"):
		if p.alive and (p == self or is_ally(p)) and p.global_position.distance_to(global_position) <= radius:
			result.append(p)
	return result


func _update_effects(delta: float) -> void:
	var now := Time.get_ticks_msec()
	add_ult_points(ULT_PASSIVE_PER_SEC * delta)
	if now < _heal_field_end_ms:
		_heal_field_acc += _heal_field_power * delta
		if _heal_field_acc >= 1.0:
			var amount := int(_heal_field_acc)
			_heal_field_acc -= amount
			for p in get_tree().get_nodes_in_group("players"):
				if p.alive and (p == self or is_ally(p)) \
						and p.global_position.distance_to(_heal_field_pos) <= _heal_field_radius:
					p.heal(amount)
	if fire_rate_mult != 1.0 and now >= _overcharge_end_ms:
		fire_rate_mult = 1.0
	if fortified and now >= _fortify_end_ms:
		fortified = false
		_damage_mult = 1.0
	if haste_mult != 1.0 and now >= _haste_end_ms:
		haste_mult = 1.0


func _clear_effects() -> void:
	fire_rate_mult = 1.0
	haste_mult = 1.0
	fortified = false
	_damage_mult = 1.0


## Returns true if this damage eliminated the player.
func take_damage(amount: int, attacker: Node) -> bool:
	if not multiplayer.is_server() or not alive:
		return false
	health = maxi(health - int(round(amount * _damage_mult)), 0)
	if health == 0:
		_die(attacker)
		return true
	return false


func _die(attacker: Node) -> void:
	alive = false
	reloading = false
	_reload_id += 1
	_clear_effects()
	var match_node := get_tree().get_first_node_in_group("match")
	if match_node:
		match_node.announce_kill(attacker, self)
	var life := life_id
	await get_tree().create_timer(RESPAWN_TIME).timeout
	# Skip if we left, or were already respawned (e.g. match restart).
	if is_inside_tree() and life == life_id:
		server_respawn()


## Server: full heal and move to a team spawn point.
func server_respawn() -> void:
	life_id += 1
	health = hero.max_health
	ammo = weapon.magazine
	reloading = false
	_reload_id += 1
	_clear_effects()
	var arena := get_tree().get_first_node_in_group("arena")
	var pos: Vector3 = arena.random_spawn(team)
	global_position = pos
	teleport.rpc_id(get_multiplayer_authority(), pos)
	alive = true


# --- Server -> client notifications -----------------------------------------

@rpc("any_peer", "call_local", "reliable")
func teleport(pos: Vector3) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	global_position = pos
	velocity = Vector3.ZERO
	_dash_time = 0.0


@rpc("any_peer", "call_local", "reliable")
func confirm_hit(killed: bool) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	_hit_marker_time = 0.15
	$HUD/HitMarker.modulate = Color.RED if killed else Color.WHITE


## Server told the owner an ability went off: start the cooldown display and
## apply movement abilities (movement is owner-side).
@rpc("any_peer", "call_local", "reliable")
func ability_used(slot: int, cooldown: float) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	_cooldowns[slot] = cooldown
	var ability: AbilityData = hero.ability_q if slot == 0 else hero.ability_e
	match ability.kind:
		AbilityData.Kind.DASH:
			var input := _move_input
			if input == Vector2.ZERO:
				input = Vector2(0, -1)
			var dir := (transform.basis * Vector3(input.x, 0.0, input.y)).normalized()
			velocity.x = dir.x * ability.power
			velocity.z = dir.z * ability.power
			_dash_time = ability.duration
		AbilityData.Kind.LEAP:
			var forward := -transform.basis.z
			velocity = forward * ability.power + Vector3.UP * ability.vertical


@rpc("any_peer", "call_local", "unreliable")
func show_shots(from: Vector3, ends: PackedVector3Array) -> void:
	if multiplayer.get_remote_sender_id() != 1 or DisplayServer.get_name() == "headless":
		return
	var mesh := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Teams.color(team).lightened(0.5)
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, mat)
	for end in ends:
		mesh.surface_add_vertex(from)
		mesh.surface_add_vertex(end)
	mesh.surface_end()
	_spawn_fx(mesh, Vector3.ZERO, 0.06)


@rpc("any_peer", "call_local", "unreliable")
func ability_fx(kind: int, pos: Vector3, radius: float, lifetime: float) -> void:
	if multiplayer.get_remote_sender_id() != 1 or DisplayServer.get_name() == "headless":
		return
	var color := Color(0.4, 0.9, 1, 0.35)
	match kind:
		AbilityData.Kind.HEAL_PULSE, AbilityData.Kind.HEAL_FIELD:
			color = Color(0.3, 1, 0.45, 0.35)
		AbilityData.Kind.NOVA:
			color = Color(1, 0.6, 0.2, 0.45)
			lifetime = 0.35
		AbilityData.Kind.TEAM_FORTIFY:
			color = Color(0.75, 0.5, 1, 0.35)
			lifetime = 0.5
	var ring := CylinderMesh.new()
	ring.top_radius = radius
	ring.bottom_radius = radius
	ring.height = 0.1
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = color
	ring.material = mat
	_spawn_fx(ring, pos + Vector3.UP * 0.1, lifetime)


func _spawn_fx(mesh: Mesh, pos: Vector3, lifetime: float) -> void:
	var fx := MeshInstance3D.new()
	fx.mesh = mesh
	fx.top_level = true
	get_tree().current_scene.add_child(fx)
	fx.global_position = pos
	get_tree().create_timer(lifetime).timeout.connect(fx.queue_free)


func _set_alive(value: bool) -> void:
	alive = value
	visible = value
	var shape := get_node_or_null("CollisionShape3D")
	if shape:
		shape.set_deferred("disabled", not value)
