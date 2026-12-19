class_name HeroData
extends Resource
## A playable hero: stats, look, weapon and abilities.
## Keys: Shift = ability_shift, E = ability_e, right mouse = ability_alt (only if
## set; heroes without one aim down sights instead), Q = ability_ult.

@export var display_name := "Hero"
@export var role := "Damage"
@export var accent_color := Color.WHITE
@export var max_health := 200
@export var move_speed := 5.0
## Visual width of the body (1 = normal).
@export var body_scale := 1.0
@export var weapon: WeaponStats
## Shift: a movement or buff ability.
@export var ability_shift: AbilityData
@export var ability_e: AbilityData
## Right mouse. Leave empty to aim down sights instead.
@export var ability_alt: AbilityData
## Ultimate (Q). Charges from damage dealt, healing done and slowly over time.
@export var ability_ult: AbilityData
## Charge points needed for the ultimate (1 point per damage or healing).
@export var ult_cost := 1800.0


## Ability in a slot: 0 = Shift, 1 = E, 2 = right mouse (may be null).
func ability(slot: int) -> AbilityData:
	match slot:
		0: return ability_shift
		1: return ability_e
		2: return ability_alt
	return null


func has_ads() -> bool:
	return ability_alt == null
