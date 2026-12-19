extends Node3D
## Grey-box test map. SpawnPoints/Team0 and SpawnPoints/Team1 hold Marker3Ds.

func _ready() -> void:
	add_to_group("arena")


func random_spawn(team: int) -> Vector3:
	var group := $SpawnPoints.get_child(clampi(team, 0, 1))
	return group.get_children().pick_random().global_position
