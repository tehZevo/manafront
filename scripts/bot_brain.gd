class_name BotBrain
extends RefCounted
## Server-side AI for bot heroes. Each physics frame think() returns an intent
## dictionary (same shape as a human's, see Player._human_intent).
##
## Behaviour: walk the navmesh toward the current mode's objective, shoot the
## best visible enemy (heroes > minions > buildings), and use abilities with
## simple rules based on each ability's kind.

const THINK_INTERVAL := 0.25
const VIEW_RANGE := 40.0
const MINION_RANGE := 25.0
const STRUCTURE_RANGE := 20.0
const TURN_SPEED := 7.0 # radians per second
const AIM_TOLERANCE := 0.2 # radians off-target that still fires
const INACCURACY := 0.035 # metres of aim error per metre of distance

var player: Player
var _target: Node3D = null
var _goal := Vector3.ZERO
var _think_in := 0.0
var _offset := Vector3.ZERO
var _defender := false
var _stuck_time := 0.0
var _strafe := 1.0
var _strafe_in := 0.0


func _init(p: Player) -> void:
	player = p
	_offset = Vector3(randf_range(-2.5, 2.5), 0.0, randf_range(-2.5, 2.5))
	_defender = randf() < 0.35


func think(delta: float) -> Dictionary:
	_think_in -= delta
	if _think_in <= 0.0:
		_think_in = THINK_INTERVAL
		_target = _pick_target()
		_goal = _objective_position()
	if not is_instance_valid(_target) or not _valid(_target):
		_target = null

	var intent := {}
	var move := _nav_direction(_goal, delta)
	var goal_dist := _flat(_goal - player.global_position).length()
	var in_combat := _target != null

	var desired_yaw := player.rotation.y
	if _target:
		var aim := _aim_point(_target)
		var to_target := aim - (player.global_position + Vector3.UP * Player.EYE_HEIGHT)
		desired_yaw = _yaw_to(to_target)
		player.camera_pivot.rotation.x = clampf(
			atan2(to_target.y, _flat(to_target).length()), -Player.PITCH_LIMIT, Player.PITCH_LIMIT)
		# Strafe side to side while fighting.
		_strafe_in -= delta
		if _strafe_in <= 0.0:
			_strafe_in = randf_range(0.6, 1.4)
			_strafe = -_strafe
		var side := Vector3(to_target.z, 0.0, -to_target.x).normalized() * _strafe * 0.6
		move = (move + side).limit_length(1.0)
		var dist := to_target.length()
		var angle_off := absf(wrapf(desired_yaw - player.rotation.y, -PI, PI))
		if dist <= _engage_range() and angle_off < AIM_TOLERANCE:
			intent.fire = true
			var err := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1))
			intent.aim_point = aim + err * dist * INACCURACY
	elif move.length() > 0.1:
		desired_yaw = _yaw_to(move)
		player.camera_pivot.rotation.x = lerpf(player.camera_pivot.rotation.x, 0.0, 0.1)

	var turn := wrapf(desired_yaw - player.rotation.y, -PI, PI)
	player.rotation.y += clampf(turn, -TURN_SPEED * delta, TURN_SPEED * delta)

	# World direction -> the player's local input space (x right, y back).
	var local := player.global_basis.inverse() * move
	intent.move = Vector2(local.x, local.z).limit_length(1.0)

	# Jump if we want to move but aren't getting anywhere.
	if move.length() > 0.1 and _flat(player.velocity).length() < 0.5 and player.is_on_floor():
		_stuck_time += delta
		if _stuck_time > 0.6:
			intent.jump = true
			_stuck_time = 0.0
	else:
		_stuck_time = 0.0

	if player.hero.shield_max > 0.0:
		intent.shield = _want_shield(in_combat, delta)
		if intent.shield:
			intent.erase("fire")

	intent.abilities = []
	for slot in Player.ABILITY_SLOTS:
		intent.abilities.append(_want(player.hero.ability(slot), goal_dist, in_combat))
	intent.ult = player.ult_charge >= 1.0 and _want(player.hero.ability_ult, goal_dist, in_combat)
	return intent


# --- Targets ----------------------------------------------------------------

func _valid(t) -> bool: # untyped: t may be a freed object
	if not is_instance_valid(t) or not t.alive or t.team == player.team:
		return false
	return not (t is Structure and not t.is_vulnerable())


func _pick_target() -> Node3D:
	var tree := player.get_tree()
	for pass_ in [["players", VIEW_RANGE], ["minions", MINION_RANGE], ["structures", STRUCTURE_RANGE]]:
		var best: Node3D = null
		var best_dist: float = pass_[1]
		for t in tree.get_nodes_in_group(pass_[0]):
			if not _valid(t):
				continue
			var d := player.global_position.distance_to(t.global_position)
			if d < best_dist and _can_see(t):
				best = t
				best_dist = d
		if best:
			return best
	return null


func _aim_point(t: Node3D) -> Vector3:
	if t is Structure:
		return t.global_position + Vector3.UP * (t.size.y * 0.5)
	if t is Minion:
		return t.global_position + Vector3.UP * 0.6
	return t.global_position + Vector3.UP * 1.1


func _can_see(t: Node3D) -> bool:
	var from := player.global_position + Vector3.UP * Player.EYE_HEIGHT
	var query := PhysicsRayQueryParameters3D.create(from, _aim_point(t), 1, [t.get_rid()])
	return player.get_world_3d().direct_space_state.intersect_ray(query).is_empty()


func _engage_range() -> float:
	# Fight inside the range where the weapon still does decent damage.
	return lerpf(player.weapon.falloff_start, player.weapon.falloff_end, 0.6)


# --- Objectives -------------------------------------------------------------

func _objective_position() -> Vector3:
	var m := player.get_tree().get_first_node_in_group("match")
	if m == null or m.phase != m.Phase.PLAYING:
		return player.global_position
	match m.mode:
		m.Mode.KOTH:
			return m.point.global_position + _offset
		m.Mode.CTF:
			return _ctf_goal(m)
		m.Mode.SIEGE:
			return _siege_goal(m)
	return player.global_position


func _ctf_goal(m: Node) -> Vector3:
	var own: Flag = m.flags[player.team]
	var enemy: Flag = m.flags[1 - player.team]
	if enemy.get_carrier() == player:
		return own.home_position
	if own.state != Flag.State.HOME:
		return own.global_position # chase the carrier or return our flag
	if _defender:
		return own.home_position + _offset * 1.5
	return enemy.global_position


func _siege_goal(m: Node) -> Vector3:
	var own_base: Structure = m.arena.base_of(player.team)
	var enemy_base: Structure = m.arena.base_of(1 - player.team)
	var forward := signf(enemy_base.global_position.z - own_base.global_position.z)
	# Follow just behind our frontmost minion.
	var front: Node3D = null
	for mn in player.get_tree().get_nodes_in_group("minions"):
		if mn.team == player.team and mn.alive \
				and (front == null or mn.global_position.z * forward > front.global_position.z * forward):
			front = mn
	if front:
		return front.global_position - Vector3(0, 0, forward * 3.0) + Vector3(_offset.x, 0, 0)
	# No minions: wait in front of our outermost standing building.
	var outer: Structure = null
	for s in m.arena.structures():
		if s.team == player.team and s.alive and (outer == null or s.order < outer.order):
			outer = s
	var anchor: Vector3 = outer.global_position if outer else own_base.global_position
	return Vector3(m.arena.SIEGE_LANE_X + _offset.x, anchor.y, anchor.z + forward * 6.0)


# --- Movement ---------------------------------------------------------------

## Unit direction (flat) to walk this frame, following the navmesh if ready.
func _nav_direction(goal: Vector3, _delta: float) -> Vector3:
	var to_goal := _flat(goal - player.global_position)
	if to_goal.length() < 1.2:
		return Vector3.ZERO
	var agent := player.nav_agent
	if NavigationServer3D.map_get_iteration_id(agent.get_navigation_map()) == 0:
		return to_goal.normalized()
	if agent.target_position.distance_to(goal) > 1.0:
		agent.target_position = goal
	if agent.is_navigation_finished():
		return Vector3.ZERO
	var step := _flat(agent.get_next_path_position() - player.global_position)
	return step.normalized() if step.length() > 0.05 else to_goal.normalized()


static func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


static func _yaw_to(dir: Vector3) -> float:
	return atan2(-dir.x, -dir.z)


# --- Abilities --------------------------------------------------------------

var _shield_phase := 0.0
var _shielding := false


## Barrier heroes: in a fight, alternate holding the barrier and shooting
## (holding longer when hurt). Never while it's broken or nearly empty.
func _want_shield(in_combat: bool, delta: float) -> bool:
	var frac := player.shield_health / player.hero.shield_max
	if not in_combat or player.shield_broken or frac < 0.25:
		_shielding = false
		return false
	_shield_phase -= delta
	if _shield_phase <= 0.0:
		_shielding = not _shielding
		var hurt := player.health < player.hero.max_health * 0.5
		_shield_phase = randf_range(1.5, 3.0) if _shielding == hurt else randf_range(1.0, 2.0)
	return _shielding

func _want(a: AbilityData, goal_dist: float, in_combat: bool) -> bool:
	if a == null:
		return false
	match a.kind:
		AbilityData.Kind.DASH, AbilityData.Kind.LEAP, AbilityData.Kind.HASTE_FIELD:
			return not in_combat and goal_dist > 15.0
		AbilityData.Kind.OVERCHARGE:
			return in_combat
		AbilityData.Kind.FORTIFY:
			return in_combat and player.health < player.hero.max_health * 0.6
		AbilityData.Kind.TEAM_FORTIFY:
			return in_combat and player.health < player.hero.max_health * 0.5
		AbilityData.Kind.HEAL_PULSE:
			return _hurt_allies(a.radius, 0.7) > 0
		AbilityData.Kind.HEAL_FIELD:
			return in_combat and _hurt_allies(a.radius, 0.5) > 0
		AbilityData.Kind.NOVA:
			return _enemies_near(a.radius * 0.9) > 0
	return false


func _hurt_allies(radius: float, below: float) -> int:
	var count := 0
	for p in player.get_tree().get_nodes_in_group("players"):
		if p.alive and p.team == player.team and p.health < p.hero.max_health * below \
				and p.global_position.distance_to(player.global_position) <= radius:
			count += 1
	return count


## Enemy heroes nearby count as 1 each; minions as 1/3.
func _enemies_near(radius: float) -> float:
	var score := 0.0
	for group in ["players", "minions"]:
		for t in player.get_tree().get_nodes_in_group(group):
			if t.alive and t.team != player.team \
					and t.global_position.distance_to(player.global_position) <= radius:
				score += 1.0 if group == "players" else 1.0 / 3.0
	return score if score >= 1.0 else 0.0
