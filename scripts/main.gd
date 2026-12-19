extends Node
## Hosting/joining and player spawning.
##
## Command line (after `--`):
##   --host            listen server (you play too)
##   --server          dedicated server, no local player (works with --headless)
##   --join <address>  connect to a server

const PORT := 24680
const MAX_PLAYERS := 12
const PLAYER_SCENE := preload("res://scenes/player.tscn")

@onready var players: Node3D = $Players
@onready var arena: Node3D = $Arena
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
	if not dedicated:
		_add_player(1)


func join(address: String) -> void:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, PORT)
	if err != OK:
		status_label.text = "Could not connect (error %d)" % err
		return
	multiplayer.multiplayer_peer = peer
	status_label.text = "Connecting to %s..." % address


func _add_player(id: int) -> void:
	var player := PLAYER_SCENE.instantiate()
	player.name = str(id)
	player.position = arena.random_spawn()
	players.add_child(player, true)
	print("Peer %d joined" % id)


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
