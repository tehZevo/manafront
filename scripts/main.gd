extends Node
## Hosting/joining and player spawning.
##
## Command line (after `--`):
##   --host            listen server (you play too)
##   --server          dedicated server, no local player (works with --headless)
##   --join <address>  connect to a server
##   --mode koth|ctf|siege  starting game mode when hosting (default koth)
##   --bots <n>        add n AI heroes when hosting

const PORT := 24680
const MAX_PLAYERS := 12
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
	var bots_i := args.find("--bots")
	if bots_i != -1 and bots_i + 1 < args.size():
		%BotCount.value = args[bots_i + 1].to_int()
	if "--host" in args:
		host()
	elif "--server" in args:
		host(true)
	elif "--join" in args:
		var i := args.find("--join")
		join(args[i + 1] if i + 1 < args.size() else "127.0.0.1")


func host(dedicated := false) -> void:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(PORT, MAX_PLAYERS)
	if err != OK:
		status_label.text = "Could not host on port %d (error %d)" % [PORT, err]
		return
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_connected.connect(_add_player)
	multiplayer.peer_disconnected.connect(_remove_player)
	menu.hide()
	print("Hosting on port %d%s" % [PORT, " (dedicated)" if dedicated else ""])
	arena.bake_navigation()
	if not dedicated:
		_add_player(1)
	for i in int(%BotCount.value):
		_add_bot()
	match_node.start_match(%ModeSelect.selected)


func join(address: String) -> void:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, PORT)
	if err != OK:
		status_label.text = "Could not connect (error %d)" % err
		return
	multiplayer.multiplayer_peer = peer
	status_label.text = "Connecting to %s..." % address


var _human_count := 0
var _bot_count := 0


func _add_player(id: int) -> void:
	_human_count += 1
	_spawn_player(str(id), "Player %d" % _human_count, 0)
	print("Peer %d joined" % id)


## Server: add an AI hero with a random hero on the smaller team.
func _add_bot() -> void:
	_bot_count += 1
	_spawn_player("Bot%d" % _bot_count, "Bot %d" % _bot_count, randi() % Heroes.LIST.size())


func _spawn_player(node_name: String, display_name: String, hero_index: int) -> void:
	var player := PLAYER_SCENE.instantiate()
	player.name = node_name
	player.player_name = display_name
	player.hero_index = hero_index
	player.team = _pick_team()
	player.spawn_position = arena.random_spawn(player.team)
	player.position = player.spawn_position
	players.add_child(player, true)


## The team with fewer players (Ember on a tie).
func _pick_team() -> int:
	var counts := [0, 0]
	for p in players.get_children():
		if not p.is_queued_for_deletion() and (p.team == 0 or p.team == 1):
			counts[p.team] += 1
	return 0 if counts[0] <= counts[1] else 1


func _remove_player(id: int) -> void:
	var player := players.get_node_or_null(str(id))
	if player:
		player.queue_free()
	print("Peer %d left" % id)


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
