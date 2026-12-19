class_name LagComp
## Server-side lag compensation for hitscan shots.
##
## Clients see other players and minions slightly in the past (interpolation,
## see NetClock). When a client shoots, it tells the server which server tick
## it was looking at. The server checks the shot against where every target
## was at that tick (from each target's position history) instead of where
## they are now, so you hit what you aimed at. Rewind is capped so very laggy
## players can't shoot people who have long since left.

## Most a shot can be rewound (ticks at 60 Hz, so 250 ms).
const MAX_REWIND_TICKS := 15


## Server tick to check a shot against, clamped. -1 = no rewind (host, bots).
static func clamp_tick(view_tick: float) -> float:
	if view_tick < 0.0:
		return -1.0
	var now := float(Engine.get_physics_frames())
	return clampf(view_tick, now - MAX_REWIND_TICKS, now)


## Ray from `from` to `to` against the world (live) and every player and
## minion except `shooter` (rewound to `tick`). Returns {position, collider}
## for the closest hit, or {} if nothing was hit. Hitting an enemy barrier
## adds `shield = true` (collider is the barrier's owner).
static func trace(shooter: Node3D, from: Vector3, to: Vector3, tick: float) -> Dictionary:
	var space := shooter.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(from, to, 1) # world + buildings
	var result := space.intersect_ray(query)
	var best := from.distance_to(result.position) if result else INF
	var length := from.distance_to(to)
	var dir := (to - from) / length
	var tree := shooter.get_tree()
	for target in tree.get_nodes_in_group("players") + tree.get_nodes_in_group("minions"):
		if target == shooter or not target.alive:
			continue
		var shape: CollisionShape3D = target.get_node_or_null("CollisionShape3D")
		if shape == null or not shape.shape is CapsuleShape3D:
			continue
		var base: Vector3 = target.position_at(tick)
		# Enemy hologram barriers stop shots for whoever is behind them.
		if target is Player and target.shield_up and target.team != shooter.team:
			var bd := ray_barrier(from, dir, base, target.yaw_at(tick))
			if bd >= 0.0 and bd < best and bd <= length:
				best = bd
				result = {position = from + dir * bd, collider = target, shield = true}
		var capsule: CapsuleShape3D = shape.shape
		var d := ray_capsule(from, dir, base + Vector3.UP * shape.position.y,
			capsule.radius, capsule.height)
		if d >= 0.0 and d < best and d <= length:
			best = d
			result = {position = from + dir * d, collider = target}
	return result if best < INF else {}


## Barrier rectangle, relative to its owner's feet and facing.
const BARRIER_FORWARD := 1.0
const BARRIER_CENTER_Y := 1.1
const BARRIER_HALF_WIDTH := 1.3
const BARRIER_HALF_HEIGHT := 1.2


## Distance along a ray (unit `dir`) to the barrier of a player standing at
## `feet` facing `yaw`, or -1 if it misses. Only blocks from the front.
static func ray_barrier(origin: Vector3, dir: Vector3, feet: Vector3, yaw: float) -> float:
	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var center := feet + Vector3.UP * BARRIER_CENTER_Y + forward * BARRIER_FORWARD
	var facing := dir.dot(forward)
	if facing >= -1e-4:
		return -1.0 # coming from behind or edge-on
	var t := (center - origin).dot(forward) / facing
	if t < 0.0:
		return -1.0
	var local := origin + dir * t - center
	if absf(local.dot(right)) > BARRIER_HALF_WIDTH or absf(local.y) > BARRIER_HALF_HEIGHT:
		return -1.0
	return t


## Distance along a ray (unit `dir`) to a vertical capsule centred at `center`,
## or -1 if it misses.
static func ray_capsule(origin: Vector3, dir: Vector3, center: Vector3, radius: float, height: float) -> float:
	var half := maxf(height * 0.5 - radius, 0.0)
	var a := center - Vector3.UP * half
	var b := center + Vector3.UP * half
	var best := -1.0
	# Side: infinite vertical cylinder (a circle in x/z), then clip to [a, b].
	var o := Vector2(origin.x - center.x, origin.z - center.z)
	var d := Vector2(dir.x, dir.z)
	var qa := d.dot(d)
	if qa > 1e-8:
		var qb := 2.0 * o.dot(d)
		var qc := o.dot(o) - radius * radius
		var disc := qb * qb - 4.0 * qa * qc
		if disc >= 0.0:
			var t := (-qb - sqrt(disc)) / (2.0 * qa)
			if t >= 0.0:
				var y := origin.y + dir.y * t
				if y >= a.y and y <= b.y:
					best = t
	# End caps: spheres.
	for c in [a, b]:
		var t := _ray_sphere(origin, dir, c, radius)
		if t >= 0.0 and (best < 0.0 or t < best):
			best = t
	return best


static func _ray_sphere(origin: Vector3, dir: Vector3, center: Vector3, radius: float) -> float:
	var oc := origin - center
	var b := oc.dot(dir)
	var c := oc.dot(oc) - radius * radius
	var disc := b * b - c
	if disc < 0.0:
		return -1.0
	var t := -b - sqrt(disc)
	if t < 0.0:
		t = -b + sqrt(disc) # started inside
	return t if t >= 0.0 else -1.0
