// Fills the object with colour that breathes between two levels.
shader_type canvas_item;
render_mode blend_add;
#include "res://effects/common.gdshaderinc"

uniform float low : hint_range(0.0, 1.0) = 0.15;
uniform float high : hint_range(0.0, 1.0) = 1.0;
uniform float softness : hint_range(0.0, 80.0) = 12.0;

void fragment() {
	float p = 0.5 + 0.5 * sin(st() * 3.14159);
	float e = smoothstep(0.0, softness + 0.001, edge_px());
	COLOR = vec4(color.rgb * mix(low, high, p) * e * level, 1.0);
}
