extends Node
## Match flow: game mode, scores, timer, end screen and mode rotation.
## The server runs the logic; state syncs to clients through $Sync.

enum Mode { KOTH, CTF, SIEGE }
## PREROUND: countdown before play. Players can look around and swap heroes
## but can't move, shoot or use abilities.
enum Phase { WAITING, PREROUND, PLAYING, ENDED }

const MODE_NAMES := ["King of the Hill", "Capture the Flag", "Siege"]
const MODE_IDS := ["koth", "ctf", "siege"]
const MODE_HINTS := [
	"Hold the center point to score. First to 60 wins.",
	"Grab the enemy flag and bring it to yours. First to 3 captures wins.",
	"Push with your minions. Destroy both towers, then both base turrets, then the base.",
]
## KOTH: seconds of holding the point. CTF: flag captures.
## Siege: enemy structures destroyed (2 towers, 2 turrets, then the base last).
const SCORE_TARGET := [60.0, 3.0, 5.0]
const TIME_LIMIT := [300.0, 480.0, 900.0]
const END_SCREEN_TIME := 8.0
const CTF_CAPTURE_RADIUS := 2.0
const MINION_SCENE := preload("res://scenes/minion.tscn")
const WAVE_INTERVAL := 25.0
const FIRST_WAVE_DELAY := 5.0
const WAVE_SIZE := 6
const MAX_MINIONS := 72

var mode := Mode.KOTH
var phase := Phase.WAITING
var score_0 := 0.0
var score_1 := 0.0
## Seconds left in the match, or until the next match while ENDED.
var time_left := 0.0
var winner := -1
## Siege: seconds until the next minion wave.
var wave_in := 0.0

## Server: seconds of countdown before each match (0 = start right away).
var preround_time := 3.0

var _minion_count := 0
var _last_countdown := -1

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
	phase = Phase.PREROUND
	score_0 = 0.0
	score_1 = 0.0
	time_left = preround_time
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
	if preround_time <= 0.0:
		_begin_play()


## Server: countdown finished, the match is on.
func _begin_play() -> void:
	phase = Phase.PLAYING
	time_left = TIME_LIMIT[mode]
	wave_in = FIRST_WAVE_DELAY
	announce("[b]%s[/b] started" % MODE_NAMES[mode], "match_start")


## True while players are held in place (pre-round countdown).
func is_locked() -> bool:
	return phase == Phase.PREROUND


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
		Phase.PREROUND:
			if time_left <= 0.0:
				_begin_play()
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
			announce("%s captured the %s" % [who(carrier), Teams.bbcode(f.team, Teams.team_name(f.team) + " flag")], "flag_capture")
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
		m.goal = enemy_base.global_position
		# Two columns in front of the base, staggered back.
		m.position = own_base.global_position + Vector3(
			-1.2 if i % 2 == 0 else 1.2, 0.3, forward * (6.0 - 1.5 * float(i / 2)))
		m.sync_pos = m.position
		m.sync_tick = Engine.get_physics_frames()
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
	announce("Match over: " + ("draw" if winner == -1 else Teams.bbcode(winner, Teams.team_name(winner) + " wins")), "match_end")


# --- Kill feed / announcements ----------------------------------------------

const FEED_LINES := 6
const FEED_TIME := 6.0


## Server: show a line in everyone's feed (BBCode allowed), optionally with a
## sound from assets/sfx.
func announce(text: String, sound := "") -> void:
	if multiplayer.is_server():
		print(text)
		feed.rpc(text, sound)


## Server: kill feed line for `victim` being eliminated by `attacker`.
func announce_kill(attacker: Node, victim: Node) -> void:
	announce("%s  [color=#aaaaaa]eliminated[/color]  %s" % [who(attacker), who(victim)])


## Team-coloured display name for a player, minion or structure.
func who(node: Node) -> String:
	if node is Player:
		return Teams.bbcode(node.team, "%s (%s)" % [node.player_name, node.hero.display_name])
	if node is Structure:
		return Teams.bbcode(node.team, "%s %s" % [Teams.team_name(node.team), node.display_name])
	if node is Minion:
		return Teams.bbcode(node.team, Teams.team_name(node.team) + " minion")
	return "?"


@rpc("authority", "call_local", "reliable")
func feed(text: String, sound := "") -> void:
	if sound != "":
		Sfx.play(sound, -4.0)
	var box: VBoxContainer = $HUD/Feed
	var line := RichTextLabel.new()
	line.bbcode_enabled = true
	line.fit_content = true
	line.scroll_active = false
	line.add_theme_font_size_override("normal_font_size", 18)
	line.text = "[right]%s[/right]" % text
	box.add_child(line)
	while box.get_child_count() > FEED_LINES:
		box.get_child(0).free()
	get_tree().create_timer(FEED_TIME).timeout.connect(line.queue_free)


# --- HUD (every peer) -------------------------------------------------------

func _process(_delta: float) -> void:
	$HUD.visible = phase != Phase.WAITING and multiplayer.has_multiplayer_peer()
	if not $HUD.visible:
		return
	var t := ceili(time_left)
	if phase == Phase.PLAYING:
		$HUD/Mode.text = "%s   %d:%02d" % [MODE_NAMES[mode], t / 60, t % 60]
	elif phase == Phase.PREROUND:
		$HUD/Mode.text = "%s   starting in %d" % [MODE_NAMES[mode], t]
		# Beep on the last three seconds.
		if t != _last_countdown and t <= 3 and t > 0:
			Sfx.play("countdown", -6.0)
		_last_countdown = t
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
	$HUD/Banner.visible = phase == Phase.ENDED or phase == Phase.PREROUND
	if phase == Phase.PREROUND:
		$HUD/Banner.text = ("[center][font_size=76][b]%s[/b][/font_size]\n[font_size=26]%s[/font_size]\n\n"
			+ "[font_size=34]Starting in %d[/font_size][/center]") % [
			MODE_NAMES[mode].to_upper(), MODE_HINTS[mode], t]
	elif phase == Phase.ENDED:
		$HUD/Banner.text = "[center]%s[/center]" % ("DRAW" if winner == -1
			else Teams.bbcode(winner, Teams.team_name(winner).to_upper() + " WINS"))


func _siege_status(team: int) -> String:
	var parts: PackedStringArray = []
	for st in arena.structures():
		if st.team == team:
			parts.append("%s %s" % [st.display_name,
				"X" if not st.alive else "%d%%" % (st.health * 100 / st.max_health)])
	return Teams.bbcode(team, Teams.team_name(team) + ": " + "  ".join(parts))
