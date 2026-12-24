// Lights the object evenly, like a spotlight cut to its shape.
shader_type canvas_item;
render_mode blend_add;
#include "res://effects/common.gdshaderinc"

uniform float brightness : hint_range(0.0, 1.0) = 1.0;
uniform float softness : hint_range(0.0, 150.0) = 20.0;
uniform float flicker : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	float f = 1.0 - flicker * vnoise(vec2(st() * 8.0, 0.5));
	float e = smoothstep(0.0, softness + 0.001, edge_px());
	COLOR = vec4(color.rgb * brightness * f * e * level, 1.0);
}
