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
## Name of the sound in assets/sfx played per shot.
@export var fire_sound := "shot_rifle"
