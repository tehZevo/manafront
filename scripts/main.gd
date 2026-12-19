extends Node
## Hosting/joining and player spawning.
##
## Command line (after `--`):
##   --host            listen server (you play too)
##   --server          dedicated server, no local player (works with --headless)
##   --join <address>  connect to a server
##   --mode koth|ctf|siege  starting game mode when hosting (default koth)
##   --port <n>        port to host on / connect to (default 24680)
##   --preround <s>    seconds of countdown before each match (default 3)
##   --no-bots         don't fill empty slots with AI heroes
##
## Teams are 6v6: when hosting, bots fill every slot humans aren't using and
## step aside as humans join.

const PORT := 24680
const MAX_PLAYERS := 12
const TEAM_SIZE := 6

var port := PORT
const PLAYER_SCENE := preload("res://scenes/player.tscn")

@onready var players: Node3D = $Players
@onready var arena: Node3D = $Arena
@onready var match_node: Node = $Match
@onready var menu: CanvasLayer = $Menu
@onready var address_edit: LineEdit = %Address
@onready var status_label: Label = %Status


func _ready() -> void:
	%HostButton.pressed.connect(host)
	%JoinButton.pressed.connect(func() -> void: join(address_edit.text))
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

	var args := OS.get_cmdline_user_args()
	var mode_i := args.find("--mode")
	if mode_i != -1 and mode_i + 1 < args.size():
		%ModeSelect.selected = maxi(match_node.MODE_IDS.find(args[mode_i + 1]), 0)
	var port_i := args.find("--port")
	if port_i != -1 and port_i + 1 < args.size():
		port = args[port_i + 1].to_int()
	var pre_i := args.find("--preround")
	if pre_i != -1 and pre_i + 1 < args.size():
		match_node.preround_time = args[pre_i + 1].to_float()
	if "--no-bots" in args:
		%FillBots.button_pressed = false
	if "--host" in args:
		host()
	elif "--server" in args:
		host(true)
	elif "--join" in args:
		var i := args.find("--join")
		join(args[i + 1] if i + 1 < args.size() else "127.0.0.1")


func host(dedicated := false) -> void:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, MAX_PLAYERS)
	if err != OK:
		status_label.text = "Could not host on port %d (error %d)" % [port, err]
		return
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_connected.connect(_add_player)
	multiplayer.peer_disconnected.connect(_remove_player)
	menu.hide()
	print("Hosting on port %d%s" % [port, " (dedicated)" if dedicated else ""])
	if dedicated:
		Engine.max_fps = Engine.physics_ticks_per_second
	_fill_bots = %FillBots.button_pressed
	arena.bake_navigation()
	if not dedicated:
		_add_player(1)
	_rebalance()
	match_node.start_match(%ModeSelect.selected)


func _process(_delta: float) -> void:
	%Fps.text = "%d FPS" % Engine.get_frames_per_second()


func join(address: String) -> void:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port)
	if err != OK:
		status_label.text = "Could not connect (error %d)" % err
		return
	multiplayer.multiplayer_peer = peer
	status_label.text = "Connecting to %s..." % address


var _human_count := 0
var _bot_count := 0
var _fill_bots := true


func _add_player(id: int) -> void:
	_human_count += 1
	_spawn_player(str(id), "Player %d" % _human_count, 0, _pick_team())
	print("Peer %d joined" % id)
	_rebalance()


func _remove_player(id: int) -> void:
	var player := players.get_node_or_null(str(id))
	if player:
		player.queue_free()
	print("Peer %d left" % id)
	_rebalance()


func _spawn_player(node_name: String, display_name: String, hero_index: int, team: int) -> void:
	var player := PLAYER_SCENE.instantiate()
	player.name = node_name
	player.player_name = display_name
	player.hero_index = hero_index
	player.team = team
	player.position = arena.random_spawn(team)
	player.sync_pos = player.position
	players.add_child(player, true)


func _active_players() -> Array:
	return players.get_children().filter(func(p: Node) -> bool: return not p.is_queued_for_deletion())


## Humans join the team with fewer humans (fewer players overall on a tie).
func _pick_team() -> int:
	var humans := [0, 0]
	var total := [0, 0]
	for p in _active_players():
		if p.team == 0 or p.team == 1:
			total[p.team] += 1
			if not p.is_bot:
				humans[p.team] += 1
	if humans[0] != humans[1]:
		return 0 if humans[0] < humans[1] else 1
	return 0 if total[0] <= total[1] else 1


## Server: add or remove bots so each team has TEAM_SIZE players.
func _rebalance() -> void:
	for team in 2:
		var humans := 0
		var bots: Array = []
		for p in _active_players():
			if p.team == team:
				if p.is_bot:
					bots.append(p)
				else:
					humans += 1
		var wanted := maxi(TEAM_SIZE - humans, 0) if _fill_bots else 0
		while bots.size() > wanted:
			bots.pop_back().queue_free()
		for i in wanted - bots.size():
			_bot_count += 1
			_spawn_player("Bot%d" % _bot_count, "Bot %d" % _bot_count, randi() % Heroes.LIST.size(), team)


func _on_connected() -> void:
	menu.hide()
	print("Connected as peer %d" % multiplayer.get_unique_id())


func _on_connection_failed() -> void:
	multiplayer.multiplayer_peer = null
	status_label.text = "Connection failed"


func _on_server_disconnected() -> void:
	multiplayer.multiplayer_peer = null
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().reload_current_scene()
