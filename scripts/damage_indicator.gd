extends Control
## Red arcs around the crosshair pointing toward whoever just hit you, plus a
## red edge flash (the Vignette child) scaled by how hard you were hit.

const RADIUS := 110.0
const WIDTH := 12.0
const ARC := 0.7 # radians
const LIFETIME := 1.2

## [world position of attacker, seconds left]
var _hits: Array = []
var _flash := 0.0
var player: Node3D


func add_hit(from: Vector3, amount: int, max_health: int) -> void:
	# Merge hits from about the same direction.
	for h in _hits:
		if h[0].distance_to(from) < 2.0:
			h[0] = from
			h[1] = LIFETIME
			_flash_for(amount, max_health)
			return
	_hits.append([from, LIFETIME])
	_flash_for(amount, max_health)


func _flash_for(amount: int, max_health: int) -> void:
	_flash = clampf(_flash + 0.35 + 2.5 * float(amount) / max_health, 0.0, 1.0)


func _process(delta: float) -> void:
	_flash = maxf(_flash - delta * 1.8, 0.0)
	$Vignette.material.set_shader_parameter("strength", _flash)
	for h in _hits:
		h[1] -= delta
	_hits = _hits.filter(func(h: Array) -> bool: return h[1] > 0.0)
	queue_redraw()


func _draw() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or player == null:
		return
	var center := size * 0.5
	for h in _hits:
		var to: Vector3 = h[0] - player.global_position
		# Into camera space: x right, z back. Screen angle 0 = up (in front).
		var local := cam.global_basis.inverse() * to
		var angle := atan2(local.x, -local.z) - PI / 2.0
		var alpha := clampf(h[1] / LIFETIME, 0.0, 1.0)
		draw_arc(center, RADIUS, angle - ARC / 2.0, angle + ARC / 2.0, 24,
			Color(1, 0.15, 0.1, 0.9 * alpha), WIDTH, true)
