class_name Player
extends CharacterBody3D
## Third-person hero character.
##
## Networking (server-authoritative):
## - The server simulates every player's movement. The owning client sends its
##   inputs (submit_inputs) and predicts its own movement locally; when a server
##   snapshot disagrees with what it predicted, it snaps to the server state and
##   replays the inputs the server hasn't processed yet (_reconcile).
## - Other clients render remote players from a buffer of server snapshots,
##   slightly in the past, blending between them (SnapshotBuffer + NetClock).
## - The server also owns team, hero, health, ammo, effects and alive
##   (ServerSync), and does all hit detection and ability effects. Clients only
##   *request* shots, reloads, abilities and hero swaps.

const ADS_SPEED_MULT := 0.55
const JUMP_VELOCITY := 8.0
## Heavier than default gravity so jumps are quick, not floaty. Falling is
## heavier still.
const GRAVITY := 22.0
const FALL_GRAVITY_MULT := 1.3
## Footstep every this many metres walked.
const STEP_DISTANCE := 2.4
const GROUND_ACCEL := 14.0
const AIR_ACCEL := 3.0

const MOUSE_SENS := 0.0025
const ADS_SENS_MULT := 0.6
const PITCH_LIMIT := deg_to_rad(80.0)

const HIP_ARM_LENGTH := 3.0
const ADS_ARM_LENGTH := 1.5
const HIP_FOV := 70.0
const ADS_FOV := 50.0
const CAMERA_LERP := 12.0

const RESPAWN_TIME := 5.0
const EYE_HEIGHT := 1.55
const HIT_MASK := 0b11 # world + players/minions
## Heroes do reduced damage to towers and bases; minions do the real pushing.
const STRUCTURE_DAMAGE_MULT := 1.0
## Ult charge points gained per second just for being alive.
const ULT_PASSIVE_PER_SEC := 5.0

# Motion snapshot, written by the server every tick (MotionSync). sync_tick
# is last in the sync config, so its setter sees the rest already updated.
var sync_pos := Vector3.ZERO
var sync_vel := Vector3.ZERO
var sync_yaw := 0.0
var sync_pitch := 0.0
var sync_dash := 0.0
## Last input sequence number the server processed for this player.
var sync_ack := 0
var sync_tick := 0:
	set(value):
		sync_tick = value
		_on_snapshot()

# Synced from the server.
var player_name := "":
	set(value):
		player_name = value
		_apply_look()
var team := -1:
	set(value):
		team = value
		collision_layer = Teams.body_layer(team)
		collision_mask = Teams.body_mask(team)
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
## Hologram barrier (heroes with HeroData.shield_max): raised while right mouse
## is held, soaks enemy fire for anyone behind it, recharges while lowered.
## Once broken it stays down until fully recharged.
var shield_up := false:
	set = _set_shield_up
var shield_health := 0.0
var shield_broken := false
var fortified := false:
	set(value):
		fortified = value
		var shield := get_node_or_null("Shield")
		if shield:
			shield.visible = value

## Server-controlled AI player (node name starts with "Bot").
var is_bot := false
## Peer that controls this player (1 = the server, for bots).
var owner_id := 1
## Server only: bumps on every respawn so objectives can tell a "new life".
var life_id := 0

var aiming := false
var _is_local := false # the human playing on this machine
var _move_input := Vector2.ZERO
var _snapshots := SnapshotBuffer.new()
## Server: this player's recent positions, for lag-compensated shots.
var _lag_history := SnapshotBuffer.new()

# Owning client: prediction history, [input command, predicted position].
var _input_seq := 0
var _history: Array = []
var _new_snapshot := false

# Server: queued input commands from the owning client.
var _input_queue: Array = []
var _last_queued_seq := 0
var _last_processed_seq := 0
var _brain: BotBrain
var _fire_cooldown := 0.0
var _hit_marker_time := 0.0
var _dash_time := 0.0
## Ability slots: 0 = Shift, 1 = E, 2 = right mouse (see HeroData.ability).
const ABILITY_SLOTS := 3

var _cooldowns := [0.0, 0.0, 0.0] # owner-side cooldown display

# Server-side bookkeeping.
var _last_server_shot_ms := -100000
var _reload_id := 0
var _ability_ready_ms := [0, 0, 0]
var _damage_mult := 1.0
var _overcharge_end_ms := 0
var _fortify_end_ms := 0
var _haste_end_ms := 0
var _heal_field_end_ms := 0
var _heal_field_pos := Vector3.ZERO
var _heal_field_power := 0.0
var _heal_field_radius := 0.0
var _heal_field_acc := 0.0

# Sound bookkeeping (client side).
var _step_acc := 0.0
var _last_sound_pos := Vector3.ZERO
var _was_on_floor := true
var _fall_speed := 0.0
var _prev_health := -1
var _prev_reloading := false
var _reload_started_ms := 0
var _last_hurt_sound_ms := 0
var _prev_ult_ready := false
var _shield_held := false # server: barrier button in the last command
var _shield_down_ms := 0 # server: when the barrier last went down
var _barrier: MeshInstance3D
var _barrier_mat: StandardMaterial3D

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
	# Node name is the owning peer id, or "Bot<n>" for server-run bots. The
	# server is the multiplayer authority for everything either way.
	is_bot = str(name).begins_with("Bot")
	owner_id = 1 if is_bot else str(name).to_int()


func _ready() -> void:
	add_to_group("players")
	if multiplayer.is_server():
		health = hero.max_health
		ammo = weapon.magazine
		shield_health = hero.shield_max
	_make_barrier()
	var names: PackedStringArray = []
	for i in Heroes.LIST.size():
		names.append("[%d] %s" % [i + 1, Heroes.LIST[i].display_name])
	$HUD/HeroHint.text = "Swap hero: " + "  ".join(names)
	spring_arm.add_excluded_object(get_rid())
	_is_local = owner_id == multiplayer.get_unique_id() and not is_bot
	if not multiplayer.is_server():
		global_position = sync_pos
		rotation.y = sync_yaw
	camera.current = _is_local
	hud.visible = _is_local
	$NameTag.visible = not _is_local
	$Shield.visible = fortified
	_apply_look()
	if is_bot and multiplayer.is_server():
		_brain = BotBrain.new(self)
	if _is_local:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		$HUD/DamageIndicator.player = self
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
	for i in ABILITY_SLOTS:
		_cooldowns[i] = maxf(_cooldowns[i] - delta, 0.0)
	if _is_local:
		_update_hud(delta)
	if multiplayer.is_server():
		_update_effects(delta)
		if is_bot or _is_local:
			# Bots and the host's own player: simulate directly.
			if alive:
				var intent := _brain.think(delta) if is_bot else _human_intent()
				_simulate(_make_command(intent), delta)
				_do_actions(intent, delta)
		else:
			_process_input_queue(delta)
		_publish_snapshot()
	elif _is_local:
		_predict(delta)


func _process(delta: float) -> void:
	# Other peers' players on a client: show them slightly in the past,
	# blended between server snapshots.
	if not multiplayer.is_server() and not _is_local and not _snapshots.is_empty():
		var state := _snapshots.sample(NetClock.render_tick())
		global_position = state[0]
		rotation.y = state[1]
		camera_pivot.rotation.x = state[2]
	if _barrier.visible and hero.shield_max > 0.0:
		_barrier_mat.albedo_color.a = lerpf(0.12, 0.4, shield_health / hero.shield_max)
	_footsteps(delta)


## Footstep sounds from how far the (visible) character moved on the ground.
func _footsteps(delta: float) -> void:
	var moved := global_position - _last_sound_pos
	_last_sound_pos = global_position
	var flat := Vector2(moved.x, moved.z).length()
	# Grounded-ish: not moving much vertically, and not teleporting.
	if not alive or flat > 3.0 or absf(moved.y) > 4.0 * delta or flat < 0.5 * delta:
		_step_acc = minf(_step_acc, STEP_DISTANCE * 0.5)
		return
	_step_acc += flat
	if _step_acc >= STEP_DISTANCE:
		_step_acc = 0.0
		if _is_local:
			Sfx.play("step", -6.0, 0.15)
		else:
			Sfx.play_at("step", global_position, 0.0, 0.15)


# --- Input commands ---------------------------------------------------------

const BUTTON_JUMP := 1
const BUTTON_AIM := 4
const BUTTON_FIRE := 8
const BUTTON_SHIELD := 16
const SHIELD_SPEED_MULT := 0.65


## What a human wants to do this frame, read from the keyboard and mouse.
func _human_intent() -> Dictionary:
	var intent := {}
	# (Headless can't capture the mouse; let scripted test clients still move.)
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and DisplayServer.get_name() != "headless":
		return intent
	intent.move = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var alt := Input.is_action_pressed("aim")
	intent.aim = alt and hero.has_ads()
	intent.shield = alt and hero.shield_max > 0.0
	intent.fire = Input.is_action_pressed("fire")
	intent.jump = Input.is_action_just_pressed("jump")
	if intent.jump and is_on_floor():
		Sfx.play("jump", -10.0, 0.1)
	intent.reload = Input.is_action_just_pressed("reload")
	intent.abilities = [Input.is_action_just_pressed("ability_shift"),
		Input.is_action_just_pressed("ability_e"), alt and not hero.has_ads()]
	intent.ult = Input.is_action_just_pressed("ultimate")
	return intent


## Pack the movement part of an intent into a command:
## [seq, move_x, move_y, yaw, pitch, buttons].
func _make_command(intent: Dictionary) -> Array:
	var move: Vector2 = intent.get("move", Vector2.ZERO)
	var buttons := 0
	if intent.get("jump", false):
		buttons |= BUTTON_JUMP
	if intent.get("aim", false):
		buttons |= BUTTON_AIM
	if intent.get("fire", false):
		buttons |= BUTTON_FIRE
	if intent.get("shield", false):
		buttons |= BUTTON_SHIELD
	_input_seq += 1
	return [_input_seq, move.x, move.y, rotation.y, camera_pivot.rotation.x, buttons]


## Run one tick of movement from a command. Same code on server and client,
## so the client's prediction matches what the server will do.
func _simulate(cmd: Array, delta: float) -> void:
	rotation.y = cmd[3]
	camera_pivot.rotation.x = cmd[4]
	var input := Vector2(cmd[1], cmd[2]).limit_length(1.0)
	var buttons: int = cmd[5]
	if _locked():
		input = Vector2.ZERO
		buttons = 0
	_move_input = input
	aiming = buttons & BUTTON_AIM != 0
	_shield_held = buttons & BUTTON_SHIELD != 0 and hero.shield_max > 0.0

	if not is_on_floor():
		velocity.y -= GRAVITY * delta * (FALL_GRAVITY_MULT if velocity.y < 0.0 else 1.0)
	elif buttons & BUTTON_JUMP:
		velocity.y = JUMP_VELOCITY

	_dash_time -= delta
	if _dash_time <= 0.0:
		var speed := hero.move_speed * haste_mult
		if aiming:
			speed *= ADS_SPEED_MULT
		if _shield_held and not shield_broken:
			speed *= SHIELD_SPEED_MULT
		var target := (transform.basis * Vector3(input.x, 0.0, input.y)).normalized() * speed
		# In the air, only steer when there's input so leaps keep their momentum.
		if is_on_floor() or input != Vector2.ZERO:
			var accel := GROUND_ACCEL if is_on_floor() else AIR_ACCEL
			var t := 1.0 - exp(-accel * delta)
			velocity.x = lerpf(velocity.x, target.x, t)
			velocity.z = lerpf(velocity.z, target.z, t)
	move_and_slide()


## Shooting, reloading and abilities from an intent (requests to the server).
func _do_actions(intent: Dictionary, delta: float) -> void:
	if _is_local:
		_update_camera(delta)
	if _locked():
		return
	_fire_cooldown -= delta
	# No shooting from behind your own barrier.
	var shielding: bool = intent.get("shield", false) and not shield_broken
	if intent.get("fire", false) and not shielding and not shield_up:
		_try_fire(intent.get("aim_point", _get_aim_point() if _is_local else global_position))
	if intent.get("reload", false):
		request_reload.rpc_id(1)
	var abilities: Array = intent.get("abilities", [])
	for slot in mini(abilities.size(), ABILITY_SLOTS):
		if abilities[slot] and hero.ability(slot) and _cooldowns[slot] <= 0.0:
			request_ability.rpc_id(1, slot)
	if intent.get("ult", false) and ult_charge >= 1.0:
		request_ultimate.rpc_id(1)


# --- Client prediction ------------------------------------------------------

const MAX_HISTORY := 120
## Prediction error (metres) that triggers a correction.
const RECONCILE_THRESHOLD := 0.1
## How many recent commands each input packet repeats (covers packet loss).
const INPUT_REDUNDANCY := 3


func _predict(delta: float) -> void:
	if _new_snapshot:
		_reconcile()
	var intent := _human_intent() if alive else {}
	var cmd := _make_command(intent)
	if alive:
		_simulate(cmd, delta)
	_history.append([cmd, global_position])
	if _history.size() > MAX_HISTORY:
		_history.pop_front()
	var packet: Array = []
	for i in range(maxi(_history.size() - INPUT_REDUNDANCY, 0), _history.size()):
		packet.append(_history[i][0])
	submit_inputs.rpc_id(1, packet)
	if alive:
		_do_actions(intent, delta)


## A server snapshot arrived for our own player: check our prediction for the
## input it acknowledges, and if we're off, rewind to the server's state and
## replay the inputs it hasn't seen yet.
func _reconcile() -> void:
	_new_snapshot = false
	while not _history.is_empty() and _history[0][0][0] < sync_ack:
		_history.pop_front()
	var predicted: Vector3 = sync_pos
	if not _history.is_empty() and _history[0][0][0] == sync_ack:
		predicted = _history.pop_front()[1]
	elif sync_ack > 0 and not _history.is_empty():
		return # no record of that input (old snapshot); wait for the next
	if predicted.distance_to(sync_pos) <= RECONCILE_THRESHOLD:
		return
	var yaw := rotation.y
	var pitch := camera_pivot.rotation.x
	global_position = sync_pos
	velocity = sync_vel
	_dash_time = sync_dash
	var delta := 1.0 / Engine.physics_ticks_per_second
	for entry in _history:
		if alive:
			_simulate(entry[0], delta)
		entry[1] = global_position
	rotation.y = yaw
	camera_pivot.rotation.x = pitch


func _on_snapshot() -> void:
	if not is_inside_tree() or multiplayer.is_server():
		return
	NetClock.observe(sync_tick)
	_snapshots.push(sync_tick, sync_pos, sync_yaw, sync_pitch)
	_new_snapshot = true


# --- Server side of movement ------------------------------------------------

const MAX_QUEUED_INPUTS := 30
## Max queued commands simulated per tick (lets a client catch up after jitter).
const MAX_INPUTS_PER_TICK := 4


@rpc("any_peer", "unreliable_ordered")
func submit_inputs(commands: Array) -> void:
	if not multiplayer.is_server() or not _from_owner():
		return
	for cmd in commands:
		if not (cmd is Array and cmd.size() == 6) or int(cmd[0]) <= _last_queued_seq:
			continue
		var clean := [int(cmd[0]), clampf(cmd[1], -1, 1), clampf(cmd[2], -1, 1),
			float(cmd[3]), clampf(cmd[4], -PITCH_LIMIT, PITCH_LIMIT), int(cmd[5])]
		_input_queue.append(clean)
		_last_queued_seq = clean[0]
	while _input_queue.size() > MAX_QUEUED_INPUTS:
		_input_queue.pop_front()


func _process_input_queue(delta: float) -> void:
	var count := 0
	while not _input_queue.is_empty() and count < MAX_INPUTS_PER_TICK:
		var cmd: Array = _input_queue.pop_front()
		if alive:
			_simulate(cmd, delta)
		_last_processed_seq = cmd[0]
		count += 1


func _publish_snapshot() -> void:
	sync_pos = global_position
	sync_vel = velocity
	sync_yaw = rotation.y
	sync_pitch = camera_pivot.rotation.x
	sync_dash = _dash_time
	sync_ack = _last_processed_seq
	sync_tick = Engine.get_physics_frames()
	_lag_history.push(sync_tick, global_position, rotation.y, 0.0)


## True if the current RPC came from this player's controller (or the server
## calling locally, which covers the host's player and bots).
## Where this player was at server `tick` (-1 = now). Server only.
func position_at(tick: float) -> Vector3:
	if tick < 0.0 or _lag_history.is_empty():
		return global_position
	return _lag_history.sample(tick)[0]


## Which way this player faced at server `tick` (-1 = now). Server only.
func yaw_at(tick: float) -> float:
	if tick < 0.0 or _lag_history.is_empty():
		return rotation.y
	return _lag_history.sample(tick)[1]


## Pre-round: held in place, no shooting or abilities.
func _locked() -> bool:
	var m := get_tree().get_first_node_in_group("match")
	return m != null and m.is_locked()


func _from_owner() -> bool:
	var sender := multiplayer.get_remote_sender_id()
	return sender == owner_id or (sender == 0 and multiplayer.is_server())


func _try_fire(aim_point: Vector3) -> void:
	if _fire_cooldown > 0.0 or reloading:
		return
	if ammo <= 0:
		_fire_cooldown = 0.25
		if _is_local:
			Sfx.play("empty", -6.0)
		request_reload.rpc_id(1)
		return
	_fire_cooldown = 1.0 / (weapon.fire_rate * fire_rate_mult)
	# Tell the server which moment we were seeing others at (lag compensation).
	var view_tick := -1.0 if multiplayer.is_server() else NetClock.render_tick()
	request_fire.rpc_id(1, aim_point, view_tick)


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
	var fov := ADS_FOV if aiming else HIP_FOV
	spring_arm.spring_length = lerpf(spring_arm.spring_length, arm, t)
	camera.fov = lerpf(camera.fov, fov, t)


func _update_hud(delta: float) -> void:
	_local_sounds()
	$HUD/Health.text = "HP %d / %d" % [health, hero.max_health]
	$HUD/Ammo.text = ("RELOADING..." if reloading
		else "%s  %d / %d" % [weapon.display_name, ammo, weapon.magazine])
	$HUD/Hero.text = "%s - %s (%s) - Team %s" % [player_name, hero.display_name, hero.role, Teams.team_name(team)]
	$HUD/Hero.modulate = Teams.color(team)
	var parts: PackedStringArray = []
	for slot in ABILITY_SLOTS:
		var a := hero.ability(slot)
		if a:
			parts.append("[%s] %s  %s" % [["Shift", "E", "RMB"][slot], a.display_name, _cooldown_text(slot)])
	if hero.shield_max > 0.0:
		var pct := int(shield_health / hero.shield_max * 100.0)
		parts.append("[RMB] Barrier  %s%d%%" % ["BROKEN " if shield_broken else "", pct])
	parts.append("[Q] %s  %s" % [hero.ability_ult.display_name,
		"READY!" if ult_charge >= 1.0 else "%d%%" % int(ult_charge * 100.0)])
	$HUD/Abilities.text = "      ".join(parts)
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


## Sounds for your own player, from state changes the server synced to us.
func _local_sounds() -> void:
	_prev_health = health
	if reloading and not _prev_reloading:
		Sfx.play("reload", -6.0)
		_reload_started_ms = Time.get_ticks_msec()
	_prev_reloading = reloading
	$HUD/ReloadRing.visible = reloading
	if reloading:
		$HUD/ReloadRing.progress = clampf(
			(Time.get_ticks_msec() - _reload_started_ms) / (weapon.reload_time * 1000.0), 0.0, 1.0)
	var ult_ready := ult_charge >= 1.0
	if ult_ready and not _prev_ult_ready:
		Sfx.play("ult_ready", -4.0)
	_prev_ult_ready = ult_ready
	# Landing / jumping (after this tick's movement).
	var on_floor := is_on_floor()
	if on_floor and not _was_on_floor and _fall_speed > 6.0:
		Sfx.play("land", -8.0, 0.1)
	_was_on_floor = on_floor
	_fall_speed = maxf(-velocity.y, 0.0) if not on_floor else 0.0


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
	_barrier_mat.albedo_color = Color(Teams.color(team).lightened(0.4), _barrier_mat.albedo_color.a)
	_barrier_mat.emission = Teams.color(team)
	$NameTag.modulate = Teams.color(team)


# --- Server-side gameplay ---------------------------------------------------

@rpc("any_peer", "call_local", "reliable")
func request_fire(aim_point: Vector3, view_tick := -1.0) -> void:
	if not multiplayer.is_server() or not _from_owner():
		return
	if not alive or reloading or ammo <= 0 or _locked() or shield_up:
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
	var tick := LagComp.clamp_tick(view_tick)
	var ends := PackedVector3Array()
	var hit_any := false
	var killed_any := false
	var shield_hit := Vector3.INF
	for i in weapon.pellets:
		var dir := _spread(aim_dir, weapon.spread_degrees)
		var end := origin + dir * weapon.max_range
		var hit := LagComp.trace(self, origin, end, tick)
		if hit:
			end = hit.position
			var target = hit.collider
			if is_enemy_target(target):
				var damage := weapon.damage_at(origin.distance_to(end))
				if target is Structure:
					damage = int(damage * STRUCTURE_DAMAGE_MULT)
				var before: int = target.health
				if hit.get("shield", false):
					add_ult_points(target.damage_shield(damage))
					shield_hit = end
					ends.append(end)
					continue
				# Kill sound is for heroes only (minions would spam it).
				var died: bool = (target.take_damage(damage, self, true) if target is Player
					else target.take_damage(damage, self))
				if died and target is Player:
					killed_any = true
				if target.health < before:
					hit_any = true
					add_ult_points(before - target.health)
		ends.append(end)

	if hit_any:
		confirm_hit.rpc_id(owner_id, killed_any)
	if shield_hit != Vector3.INF:
		sound_at.rpc("shield_hit", shield_hit)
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


@rpc("any_peer", "call_local", "reliable")
func request_reload() -> void:
	if not multiplayer.is_server() or not _from_owner():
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


@rpc("any_peer", "call_local", "reliable")
func request_hero(index: int) -> void:
	if not multiplayer.is_server() or not _from_owner():
		return
	if index < 0 or index >= Heroes.LIST.size() or index == hero_index:
		return
	hero_index = index
	_ability_ready_ms = [0, 0, 0]
	ult_charge = 0.0
	if alive:
		server_respawn()


@rpc("any_peer", "call_local", "reliable")
func request_ability(slot: int) -> void:
	if not multiplayer.is_server() or not _from_owner() or not alive or _locked() or slot < 0 or slot >= ABILITY_SLOTS:
		return
	var ability := hero.ability(slot)
	var now := Time.get_ticks_msec()
	if ability == null or now < _ability_ready_ms[slot]:
		return
	_ability_ready_ms[slot] = now + int(ability.cooldown * 1000.0)
	_use_ability(ability)
	ability_used.rpc_id(owner_id, slot, ability.cooldown)


@rpc("any_peer", "call_local", "reliable")
func request_ultimate() -> void:
	if not multiplayer.is_server() or not _from_owner() or not alive or _locked() or ult_charge < 1.0:
		return
	ult_charge = 0.0
	_use_ability(hero.ability_ult)
	print("%s used %s" % [name, hero.ability_ult.display_name])


## Server: apply an ability's effect.
func _use_ability(ability: AbilityData) -> void:
	var end_ms := Time.get_ticks_msec() + int(ability.duration * 1000.0)
	match ability.kind:
		AbilityData.Kind.DASH:
			var input := _move_input if _move_input != Vector2.ZERO else Vector2(0, -1)
			var dir := (transform.basis * Vector3(input.x, 0.0, input.y)).normalized()
			velocity.x = dir.x * ability.power
			velocity.z = dir.z * ability.power
			_dash_time = ability.duration
		AbilityData.Kind.LEAP:
			velocity = -transform.basis.z * ability.power + Vector3.UP * ability.vertical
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
			var hit_any := false
			var killed_any := false
			for t in targets:
				if is_enemy_target(t) and t.global_position.distance_to(global_position) <= ability.radius \
						and _clear_line(center, t.global_position + Vector3.UP):
					hit_any = true
					if t.take_damage(int(ability.power), self) and t is Player:
						killed_any = true
			if hit_any:
				confirm_hit.rpc_id(owner_id, killed_any)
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
	sound_at.rpc(ABILITY_SOUNDS.get(ability.kind, "dash"), global_position)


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
	_update_shield(delta, now)


## Server: raise/lower the barrier from the held button, and recharge it.
func _update_shield(delta: float, now: int) -> void:
	if hero.shield_max <= 0.0:
		shield_up = false
		return
	var want := _shield_held and alive and not shield_broken and shield_health > 0.0 and not _locked()
	if want != shield_up:
		shield_up = want
		if not want:
			_shield_down_ms = now
	if not shield_up and shield_health < hero.shield_max \
			and now - _shield_down_ms >= hero.shield_regen_delay * 1000.0:
		shield_health = minf(shield_health + hero.shield_regen * delta, hero.shield_max)
	if shield_broken and shield_health >= hero.shield_max:
		shield_broken = false


## Server: the barrier soaks `amount`. Returns how much it absorbed.
func damage_shield(amount: float) -> float:
	if not shield_up:
		return 0.0
	var absorbed := minf(amount, shield_health)
	shield_health -= absorbed
	if shield_health <= 0.0:
		shield_health = 0.0
		shield_broken = true
		shield_up = false
		_shield_down_ms = Time.get_ticks_msec()
		sound_at.rpc("shield_break", global_position + Vector3.UP)
	return absorbed


## Server: an enemy barrier (of `attacker_team`'s enemies) between `from` and
## this player's chest, or null.
func _barrier_blocking(from: Vector3, attacker_team: int) -> Player:
	var to := global_position + Vector3.UP
	var length := from.distance_to(to)
	if length < 0.01:
		return null
	var dir := (to - from) / length
	for p in get_tree().get_nodes_in_group("players"):
		if p.alive and p.shield_up and p.team != attacker_team:
			var d := LagComp.ray_barrier(from, dir, p.global_position, p.rotation.y)
			if d >= 0.0 and d <= length:
				return p
	return null


func _clear_effects() -> void:
	fire_rate_mult = 1.0
	haste_mult = 1.0
	fortified = false
	_damage_mult = 1.0
	shield_up = false


## Returns true if this damage eliminated the player. `traced` = the caller
## already checked barriers (hitscan); otherwise an enemy barrier between the
## attacker and us takes the hit instead.
func take_damage(amount: int, attacker: Node, traced := false) -> bool:
	if not multiplayer.is_server() or not alive:
		return false
	if not traced and attacker is Node3D and "team" in attacker:
		var blocker := _barrier_blocking(attacker.global_position + Vector3.UP, attacker.team)
		if blocker:
			blocker.damage_shield(amount)
			return false
	var before := health
	health = maxi(health - int(round(amount * _damage_mult)), 0)
	if health < before and not is_bot and attacker is Node3D:
		took_damage.rpc_id(owner_id, attacker.global_position, before - health)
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
	shield_health = hero.shield_max
	shield_broken = false
	var arena := get_tree().get_first_node_in_group("arena")
	global_position = arena.random_spawn(team)
	velocity = Vector3.ZERO
	_dash_time = 0.0
	alive = true


# --- Server -> client notifications -----------------------------------------

@rpc("any_peer", "call_local", "reliable")
func confirm_hit(killed: bool) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	_hit_marker_time = 0.15
	$HUD/HitMarker.modulate = Color.RED if killed else Color.WHITE
	if killed:
		Sfx.play("kill", 0.0, 0.04)
	else:
		Sfx.play("hit", 0.0, 0.08)


## Server -> owner: you were hit by something at `from`.
@rpc("any_peer", "call_local", "unreliable")
func took_damage(from: Vector3, amount: int) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	$HUD/DamageIndicator.add_hit(from, amount, hero.max_health)
	# Throttle so shotgun pellets / fast rifles don't stack into noise.
	var now := Time.get_ticks_msec()
	if now - _last_hurt_sound_ms > 70:
		_last_hurt_sound_ms = now
		Sfx.play("hurt", 0.0, 0.08)


## Server told the owner an ability went off: start the cooldown display.
## (Movement abilities are applied by the server and arrive via snapshots.)
@rpc("any_peer", "call_local", "reliable")
func ability_used(slot: int, cooldown: float) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	_cooldowns[slot] = cooldown


@rpc("any_peer", "call_local", "unreliable")
func show_shots(from: Vector3, ends: PackedVector3Array) -> void:
	if multiplayer.get_remote_sender_id() != 1 or DisplayServer.get_name() == "headless":
		return
	if _is_local:
		Sfx.play(weapon.fire_sound, 0.0, 0.06)
	else:
		Sfx.play_at(weapon.fire_sound, from, 4.0) # others' guns: a bit louder up close, fades with distance
		_whizz(from, ends)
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


## Metres from your head within which an enemy shot "whizzes" past.
const WHIZZ_RADIUS := 2.5


## Someone else's shot: if a tracer passed close to the camera, play a whizz
## at the closest point (once per shot, even for shotguns).
func _whizz(from: Vector3, ends: PackedVector3Array) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var me := cam.global_position
	var best := WHIZZ_RADIUS
	var best_point := Vector3.ZERO
	for end in ends:
		var point := Geometry3D.get_closest_point_to_segment(me, from, end)
		# Not if it hit right at us (that's a hit, not a near miss) or started here.
		if point.is_equal_approx(end) or point.is_equal_approx(from):
			continue
		var d := point.distance_to(me)
		if d < best:
			best = d
			best_point = point
	if best < WHIZZ_RADIUS:
		Sfx.play_at("whizz", best_point, 0.0, 0.15)


const ABILITY_SOUNDS := {
	AbilityData.Kind.DASH: "dash",
	AbilityData.Kind.LEAP: "leap",
	AbilityData.Kind.OVERCHARGE: "overcharge",
	AbilityData.Kind.FORTIFY: "fortify",
	AbilityData.Kind.TEAM_FORTIFY: "fortify",
	AbilityData.Kind.HEAL_PULSE: "heal",
	AbilityData.Kind.HEAL_FIELD: "heal",
	AbilityData.Kind.HASTE_FIELD: "haste",
	AbilityData.Kind.NOVA: "nova",
}


## Server -> everyone: a sound at a spot (your own player's sounds play flat).
@rpc("authority", "call_local", "unreliable")
func sound_at(sound: String, pos: Vector3) -> void:
	if _is_local:
		Sfx.play(sound, -4.0)
	else:
		Sfx.play_at(sound, pos)


func _spawn_fx(mesh: Mesh, pos: Vector3, lifetime: float) -> void:
	var fx := MeshInstance3D.new()
	fx.mesh = mesh
	fx.top_level = true
	get_tree().current_scene.add_child(fx)
	fx.global_position = pos
	get_tree().create_timer(lifetime).timeout.connect(fx.queue_free)


func _make_barrier() -> void:
	_barrier_mat = StandardMaterial3D.new()
	_barrier_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_barrier_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_barrier_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_barrier_mat.albedo_color = Color(0.5, 0.9, 1, 0.4)
	var box := BoxMesh.new()
	box.size = Vector3(LagComp.BARRIER_HALF_WIDTH * 2.0, LagComp.BARRIER_HALF_HEIGHT * 2.0, 0.06)
	box.material = _barrier_mat
	_barrier = MeshInstance3D.new()
	_barrier.name = "Barrier"
	_barrier.mesh = box
	_barrier.position = Vector3(0.0, LagComp.BARRIER_CENTER_Y, -LagComp.BARRIER_FORWARD)
	_barrier.visible = shield_up
	add_child(_barrier)


func _set_shield_up(value: bool) -> void:
	if value and not shield_up and is_node_ready():
		if _is_local:
			Sfx.play("shield_up", -6.0)
		else:
			Sfx.play_at("shield_up", global_position)
	shield_up = value
	if _barrier:
		_barrier.visible = value


func _set_alive(value: bool) -> void:
	if is_node_ready() and value != alive:
		if _is_local:
			Sfx.play("respawn" if value else "death", -4.0)
		elif not value:
			Sfx.play_at("death", global_position)
	alive = value
	visible = value
	var shape := get_node_or_null("CollisionShape3D")
	if shape:
		shape.set_deferred("disabled", not value)
