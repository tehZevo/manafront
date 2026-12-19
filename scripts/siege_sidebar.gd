extends VBoxContainer
## Siege HUD: every structure's health as a bar, grouped by team, plus the
## next-wave timer. Shielded structures are dimmed; destroyed ones show empty.

const BAR_SIZE := Vector2(170, 16)

var match_node: Node
var _rows := {} # structure -> {bar, label}
var _wave: Label


func _process(_delta: float) -> void:
	if match_node == null or match_node.arena == null:
		return
	var structures: Array = match_node.arena.structures()
	if structures.size() != _rows.size() or not _rows.has(structures[0]):
		_build(structures)
	for st in _rows:
		if not is_instance_valid(st):
			continue
		var row: Dictionary = _rows[st]
		var bar: ProgressBar = row.bar
		bar.max_value = st.max_health
		bar.value = st.health if st.alive else 0
		var label: Label = row.label
		label.text = st.display_name if st.alive else st.display_name + "  X"
		var shielded: bool = st.alive and not st.is_vulnerable()
		row.box.modulate.a = 0.4 if not st.alive else (0.6 if shielded else 1.0)
		row.fill.bg_color = Color(0.55, 0.6, 0.7) if shielded else Teams.color(st.team)
	_wave.text = "Next wave %ds" % ceili(match_node.wave_in)


func _build(structures: Array) -> void:
	for c in get_children():
		c.queue_free()
	_rows.clear()
	_wave = Label.new()
	_wave.add_theme_color_override("font_color", Color(0.75, 0.75, 0.75))
	add_child(_wave)
	for team in 2:
		var header := Label.new()
		header.text = Teams.team_name(team)
		header.add_theme_font_size_override("font_size", 22)
		header.add_theme_color_override("font_color", Teams.color(team))
		add_child(header)
		var list := structures.filter(func(s) -> bool: return s.team == team)
		list.sort_custom(func(a, b) -> bool: return a.order < b.order)
		for st in list:
			_rows[st] = _make_row(st)


func _make_row(st: Node) -> Dictionary:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	var label := Label.new()
	label.add_theme_font_size_override("font_size", 15)
	box.add_child(label)
	var bar := ProgressBar.new()
	bar.custom_minimum_size = BAR_SIZE
	bar.show_percentage = false
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0, 0, 0, 0.55)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Teams.color(st.team)
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fill)
	box.add_child(bar)
	add_child(box)
	return {box = box, bar = bar, label = label, fill = fill}
