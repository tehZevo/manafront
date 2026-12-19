class_name Teams
## Team names and colours. Team ids are 0 and 1; -1 means no team.

const NAMES := ["Ember", "Tide"]
const COLORS := [Color(1.0, 0.5, 0.2), Color(0.25, 0.55, 1.0)]
const NEUTRAL := Color(0.85, 0.85, 0.85)


static func team_name(team: int) -> String:
	return NAMES[team] if team == 0 or team == 1 else "Neutral"


static func color(team: int) -> Color:
	return COLORS[team] if team == 0 or team == 1 else NEUTRAL


static func bbcode(team: int, text: String) -> String:
	return "[color=#%s]%s[/color]" % [color(team).to_html(false), text]
