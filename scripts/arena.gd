extends Node3D
## Grey-box test map. Spawn points are the Marker3D children of SpawnPoints.

func _ready() -> void:
	add_to_group("arena")


func random_spawn() -> Vector3:
	var points := $SpawnPoints.get_children()
	return points.pick_random().global_position
