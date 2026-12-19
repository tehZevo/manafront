class_name WeaponStats
extends Resource
## Data for a hitscan weapon. Each hero points at one of these.

@export var display_name := "Rifle"
## Damage per pellet.
@export var damage := 20
## Shots per second while the trigger is held.
@export var fire_rate := 9.0
@export var magazine := 30
@export var reload_time := 1.6
@export var max_range := 200.0
## Rays per shot (more than 1 = shotgun).
@export var pellets := 1
## Random cone half-angle per pellet, in degrees.
@export var spread_degrees := 0.0
## Damage falloff: full damage up to falloff_start metres, then fading to
## falloff_min (a fraction of full damage) at falloff_end and beyond.
@export var falloff_start := 20.0
@export var falloff_end := 40.0
@export var falloff_min := 0.35
## Name of the sound in assets/sfx played per shot.
@export var fire_sound := "shot_rifle"


## Damage of one pellet hitting at `distance` metres.
func damage_at(distance: float) -> int:
	var t := clampf((distance - falloff_start) / maxf(falloff_end - falloff_start, 0.01), 0.0, 1.0)
	return maxi(int(round(damage * lerpf(1.0, falloff_min, t))), 1)
