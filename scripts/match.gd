extends Node
## Match flow: game mode, scores, timer, end screen and mode rotation.
## The server runs the logic; state syncs to clients through $Sync.

enum Mode { KOTH, CTF, SIEGE }
enum Phase { WAITING, PLAYING, ENDED }

const MODE_NAMES := ["King of the Hill", "Capture the Flag", "Siege"]
const MODE_IDS := ["koth", "ctf", "siege"]
## KOTH: seconds of holding the point. CTF: flag captures.
## Siege: enemy structures destroyed (the base is the 3rd and always last).
const SCORE_TARGET := [60.0, 3.0, 3.0]
const TIME_LIMIT := [300.0, 480.0, 900.0]
const END_SCREEN_TIME := 8.0
const CTF_CAPTURE_RADIUS := 2.0
const MINION_SCENE := preload("res://scenes/minion.tscn")
const WAVE_INTERVAL := 25.0
const FIRST_WAVE_DELAY := 5.0
const WAVE_SIZE := 4
const MAX_MINIONS := 48

var mode := Mode.KOTH
var phase := Phase.WAITING
var score_0 := 0.0
var score_1 := 0.0
## Seconds left in the match, or until the next match while ENDED.
var time_left := 0.0
var winner := -1
## Siege: seconds until the next minion wave.
var wave_in := 0.0

var _minion_count := 0

@onready var point: KothPoint = $"../Arena/KothPoint"
@onready var flags: Array[Flag] = [$"../Arena/FlagEmber", $"../Arena/FlagTide"]
@onready var arena: Node3D = $"../Arena"
@onready var minions: Node3D = $"../Minions"


func _ready() -> void:
	add_to_group("match")
	$HUD.hide()


## Server: start (or restart) a match in `new_mode`.
func start_match(new_mode: int) -> void:
	mode = new_mode as Mode
	phase = Phase.PLAYING
	score_0 = 0.0
	score_1 = 0.0
	time_left = TIME_LIMIT[mode]
	winner = -1
	point.reset(mode == Mode.KOTH)
	for f in flags:
		f.reset(mode == Mode.CTF)
	for st in arena.structures():
		st.reset(mode == Mode.SIEGE)
	_clear_minions()
	wave_in = FIRST_WAVE_DELAY
	for p in _players():
		p.ult_charge = 0.0
		p.server_respawn()
	print("Match started: %s" % MODE_NAMES[mode])


func score(team: int) -> float:
	return score_0 if team == 0 else score_1


func _add_score(team: int, amount: float) -> void:
	if team == 0:
		score_0 += amount
	elif team == 1:
		score_1 += amount


func _players() -> Array:
	return get_tree().get_nodes_in_group("players")


func _physics_process(delta: float) -> void:
	if not multiplayer.is_server() or phase == Phase.WAITING:
		return
	time_left = maxf(time_left - delta, 0.0)
	match phase:
		Phase.PLAYING:
			match mode:
				Mode.KOTH:
					_add_score(point.tick(delta, _players()), delta)
				Mode.CTF:
					_tick_ctf(delta)
				Mode.SIEGE:
					_tick_siege(delta)
			_check_end()
		Phase.ENDED:
			if time_left <= 0.0:
				start_match((mode + 1) % MODE_NAMES.size())


func _tick_ctf(delta: float) -> void:
	var players := _players()
	for f in flags:
		f.tick(delta, players)
	# A carrier scores by bringing the enemy flag to their own flag's base,
	# and only while their own flag is safe at home.
	for f in flags:
		var carrier := f.get_carrier()
		if carrier == null:
			continue
		var own_flag: Flag = flags[carrier.team]
		if own_flag.state == Flag.State.HOME \
				and carrier.global_position.distance_to(own_flag.home_position) <= CTF_CAPTURE_RADIUS:
			_add_score(carrier.team, 1.0)
			print("%s captured the %s flag" % [Teams.team_name(carrier.team), Teams.team_name(f.team)])
			f.return_home()


func _tick_siege(delta: float) -> void:
	# Score = enemy structures destroyed.
	var destroyed := [0, 0]
	for st in arena.structures():
		if not st.alive:
			destroyed[st.team] += 1
	score_0 = destroyed[1]
	score_1 = destroyed[0]
	wave_in -= delta
	if wave_in <= 0.0:
		wave_in = WAVE_INTERVAL
		for team in 2:
			_spawn_wave(team)


func _spawn_wave(team: int) -> void:
	var own_base: Structure = arena.base_of(team)
	var enemy_base: Structure = arena.base_of(1 - team)
	var forward := signf(enemy_base.global_position.z - own_base.global_position.z)
	for i in WAVE_SIZE:
		if minions.get_child_count() >= MAX_MINIONS:
			return
		var m := MINION_SCENE.instantiate()
		_minion_count += 1
		m.name = "M%d" % _minion_count
		m.team = team
		m.lane_x = arena.SIEGE_LANE_X
		m.goal = enemy_base.global_position
		# Two columns in front of the base, staggered back.
		m.position = own_base.global_position + Vector3(
			-1.2 if i % 2 == 0 else 1.2, 0.3, forward * (6.0 - 1.5 * float(i / 2)))
		minions.add_child(m, true)


func _clear_minions() -> void:
	for m in minions.get_children():
		m.queue_free()


func _check_end() -> void:
	var target: float = SCORE_TARGET[mode]
	if score_0 < target and score_1 < target and time_left > 0.0:
		return
	if mode == Mode.SIEGE and score_0 == score_1:
		# Timed out level on structures: more total structure health wins.
		var hp := [0, 0]
		for st in arena.structures():
			hp[st.team] += st.health
		score_0 += 0.5 if hp[0] > hp[1] else 0.0
		score_1 += 0.5 if hp[1] > hp[0] else 0.0
	if score_0 > score_1:
		winner = 0
	elif score_1 > score_0:
		winner = 1
	else:
		winner = -1
	phase = Phase.ENDED
	time_left = END_SCREEN_TIME
	print("Match over: %s" % ("draw" if winner == -1 else Teams.team_name(winner) + " wins"))


# --- HUD (every peer) -------------------------------------------------------

func _process(_delta: float) -> void:
	$HUD.visible = phase != Phase.WAITING and multiplayer.has_multiplayer_peer()
	if not $HUD.visible:
		return
	var t := ceili(time_left)
	if phase == Phase.PLAYING:
		$HUD/Mode.text = "%s   %d:%02d" % [MODE_NAMES[mode], t / 60, t % 60]
	else:
		$HUD/Mode.text = "Next: %s in %d" % [MODE_NAMES[(mode + 1) % MODE_NAMES.size()], t]
	var fmt := "%d"
	$HUD/Score.text = "[center]%s   %s   -   %s   %s      [color=#aaaaaa](first to %d)[/color][/center]" % [
		Teams.bbcode(0, Teams.team_name(0)), Teams.bbcode(0, fmt % score_0),
		Teams.bbcode(1, fmt % score_1), Teams.bbcode(1, Teams.team_name(1)),
		SCORE_TARGET[mode]]
	match mode:
		Mode.KOTH:
			$HUD/Objective.text = "[center]%s[/center]" % point.status_text()
		Mode.CTF:
			$HUD/Objective.text = "[center]%s      %s[/center]" % [flags[0].status_text(), flags[1].status_text()]
		Mode.SIEGE:
			$HUD/Objective.text = "[center]%s      %s      [color=#aaaaaa]next wave %ds[/color][/center]" % [
				_siege_status(0), _siege_status(1), ceili(wave_in)]
	$HUD/Banner.visible = phase == Phase.ENDED
	if phase == Phase.ENDED:
		$HUD/Banner.text = "[center]%s[/center]" % ("DRAW" if winner == -1
			else Teams.bbcode(winner, Teams.team_name(winner).to_upper() + " WINS"))


func _siege_status(team: int) -> String:
	var parts: PackedStringArray = []
	for st in arena.structures():
		if st.team == team:
			parts.append("%s %s" % [st.display_name.get_slice(" ", 0),
				"X" if not st.alive else "%d%%" % (st.health * 100 / st.max_health)])
	return Teams.bbcode(team, Teams.team_name(team) + ": " + "  ".join(parts))
