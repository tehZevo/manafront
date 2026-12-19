extends Control
## Ring around the crosshair that fills up while reloading.

const RADIUS := 26.0
const WIDTH := 4.0

## 0..1 reload progress.
var progress := 0.0:
	set(value):
		progress = value
		queue_redraw()


func _draw() -> void:
	var center := size * 0.5
	draw_arc(center, RADIUS, 0.0, TAU, 48, Color(0, 0, 0, 0.35), WIDTH + 2.0, true)
	if progress > 0.0:
		# Fill clockwise from the top.
		draw_arc(center, RADIUS, -PI / 2.0, -PI / 2.0 + TAU * progress, 48,
			Color(1, 1, 1, 0.9), WIDTH, true)
