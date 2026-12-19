class_name SnapshotBuffer
extends RefCounted
## Recent server snapshots (tick, position, yaw, pitch) for one remote entity.
## sample() blends the two snapshots around a given tick.

const MAX_SNAPSHOTS := 30
## Snapshots further apart than this are a teleport: don't blend across them.
const TELEPORT_DISTANCE := 5.0

var _ticks: Array[int] = []
var _states: Array = [] # [position: Vector3, yaw: float, pitch: float]


func push(tick: int, pos: Vector3, yaw: float, pitch: float) -> void:
	if not _ticks.is_empty() and tick <= _ticks[-1]:
		return
	_ticks.append(tick)
	_states.append([pos, yaw, pitch])
	if _ticks.size() > MAX_SNAPSHOTS:
		_ticks.pop_front()
		_states.pop_front()


func is_empty() -> bool:
	return _ticks.is_empty()


## [position, yaw, pitch] at `tick`. Holds the newest snapshot if we run past it.
func sample(tick: float) -> Array:
	if tick <= _ticks[0]:
		return _states[0]
	for i in range(_ticks.size() - 1, 0, -1):
		if _ticks[i - 1] <= tick:
			if tick >= _ticks[i]:
				return _states[i]
			var a: Array = _states[i - 1]
			var b: Array = _states[i]
			if a[0].distance_to(b[0]) > TELEPORT_DISTANCE:
				return b
			var t := (tick - _ticks[i - 1]) / float(_ticks[i] - _ticks[i - 1])
			return [a[0].lerp(b[0], t), lerp_angle(a[1], b[1], t), lerpf(a[2], b[2], t)]
	return _states[-1]
