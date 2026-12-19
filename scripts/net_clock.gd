class_name NetClock
## Client-side estimate of the server's physics tick, used to render remote
## entities a little in the past so we always have two snapshots to blend.
##
## Each snapshot carries the server tick it was taken on. We track the offset
## between that and our own physics frame counter, jumping forward right away
## when a snapshot arrives "early" (lower latency) and drifting back slowly.

## How far behind the server we render remote entities (ticks at 60 Hz).
const INTERP_DELAY_TICKS := 6.0

static var _offset := 0.0
static var _initialized := false


static func observe(server_tick: int) -> void:
	var estimate := float(server_tick - Engine.get_physics_frames())
	if not _initialized or estimate > _offset:
		_offset = estimate
		_initialized = true
	else:
		_offset = lerpf(_offset, estimate, 0.01)


## The (fractional) server tick to show remote entities at right now.
static func render_tick() -> float:
	return (Engine.get_physics_frames() + Engine.get_physics_interpolation_fraction()
		+ _offset - INTERP_DELAY_TICKS)
