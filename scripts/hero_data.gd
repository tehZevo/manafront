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
## Ultimate (F). Charges from damage dealt, healing done and slowly over time.
@export var ability_ult: AbilityData
## Charge points needed for the ultimate (1 point per damage or healing).
@export var ult_cost := 1800.0
