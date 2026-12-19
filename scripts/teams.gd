class_name Teams
## Team names and colours. Team ids are 0 and 1; -1 means no team.

const NAMES := ["Ember", "Tide"]
const COLORS := [Color(1.0, 0.5, 0.2), Color(0.25, 0.55, 1.0)]
const NEUTRAL := Color(0.85, 0.85, 0.85)


static func team_name(team: int) -> String:
	return NAMES[team] if team == 0 or team == 1 else "Neutral"


static func color(team: int) -> Color:
	return COLORS[team] if team == 0 or team == 1 else NEUTRAL


## Physics layers: 1 = world, 2 = hittable (players and minions, for shots),
## 3/4 = Ember/Tide bodies. Bodies only collide with the world and the enemy
## team, so teammates walk through each other.
static func body_layer(team: int) -> int:
	return 0b10 | (0b100 << team if team == 0 or team == 1 else 0)


static func body_mask(team: int) -> int:
	return 0b1 | (0b100 << (1 - team) if team == 0 or team == 1 else 0)


static func bbcode(team: int, text: String) -> String:
	return "[color=#%s]%s[/color]" % [color(team).to_html(false), text]
