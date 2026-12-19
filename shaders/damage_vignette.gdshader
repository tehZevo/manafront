shader_type canvas_item;
// Red glow around the screen edges when you take damage. `strength` 0..1.

uniform float strength : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec2 p = UV - 0.5;
	p.x *= 1.4;
	float edge = smoothstep(0.25, 0.75, length(p));
	COLOR = vec4(0.85, 0.05, 0.05, edge * strength * 0.75);
}
