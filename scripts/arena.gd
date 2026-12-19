extends Node3D
## Grey-box maps. The main arena (KOTH/CTF) is at the origin; the Siege lane
## map sits off to the side at x = 200. Each has SpawnPoints/Team0 and Team1.

const SIEGE_LANE_X := 200.0


func _ready() -> void:
	add_to_group("arena")


## Server: build the navmesh from the maps' collision (runs on a thread).
## Minions and bots walk straight lines until it's ready.
func bake_navigation() -> void:
	$NavRegion.bake_finished.connect(func() -> void: print("Navmesh baked"), CONNECT_ONE_SHOT)
	$NavRegion.bake_navigation_mesh(true)


func random_spawn(team: int) -> Vector3:
	var match_node := get_tree().get_first_node_in_group("match")
	var root: Node = $Siege/SpawnPoints if match_node and match_node.mode == match_node.Mode.SIEGE else $SpawnPoints
	var group := root.get_child(clampi(team, 0, 1))
	# A little jitter so a team respawning together doesn't stack up.
	var jitter := Vector3(randf_range(-0.8, 0.8), 0.0, randf_range(-0.8, 0.8))
	return group.get_children().pick_random().global_position + jitter


func structures() -> Array[Node]:
	return $Siege/Structures.get_children()


func base_of(team: int) -> Structure:
	for s in structures():
		if s.team == team and s.order == 2:
			return s
	return null
