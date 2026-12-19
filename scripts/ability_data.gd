class_name AbilityData
extends Resource
## One hero ability. `kind` picks the behaviour; the numbers tune it.

enum Kind {
	DASH,        ## Burst of speed in the move direction. power = speed, duration = seconds.
	LEAP,        ## Jump forward. power = forward speed, vertical = upward speed.
	OVERCHARGE,  ## Faster firing. power = fire rate multiplier, duration = seconds.
	FORTIFY,     ## Take less damage. power = damage multiplier (0.5 = half), duration = seconds.
	HEAL_PULSE,  ## Heal self and nearby allies. power = health, radius = metres.
	HASTE_FIELD, ## Speed up self and nearby allies. power = speed multiplier, radius, duration.
	NOVA,        ## Damage enemies around you (needs line of sight). power = damage, radius.
	TEAM_FORTIFY,## Fortify self and nearby allies. power = damage multiplier, radius, duration.
	HEAL_FIELD,  ## Healing zone on the ground. power = health per second, radius, duration.
}

@export var display_name := "Ability"
@export var kind := Kind.DASH
@export var cooldown := 6.0
@export var duration := 0.0
@export var power := 0.0
@export var vertical := 0.0
@export var radius := 0.0
