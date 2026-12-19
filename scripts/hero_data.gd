class_name HeroData
extends Resource
## A playable hero: stats, look, weapon and two abilities (Q and E).

@export var display_name := "Hero"
@export var role := "Damage"
@export var accent_color := Color.WHITE
@export var max_health := 200
@export var move_speed := 5.0
## Visual width of the body (1 = normal).
@export var body_scale := 1.0
@export var weapon: WeaponStats
@export var ability_q: AbilityData
@export var ability_e: AbilityData
