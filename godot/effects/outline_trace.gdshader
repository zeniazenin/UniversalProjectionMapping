// A glowing line along the object's edge, with a bright comet running around it.
shader_type canvas_item;
render_mode blend_add;
#include "res://effects/common.gdshaderinc"

uniform float width : hint_range(1.0, 60.0) = 8.0;
uniform float glow : hint_range(0.0, 1.0) = 0.5;
uniform float trail : hint_range(0.05, 1.0) = 0.35;

void fragment() {
	float d = edge_px();
	float line = 1.0 - smoothstep(width * 0.5, width * 0.5 + 1.5, d);
	float halo = glow * exp(-d / max(width, 1.0));
	vec2 c = center();
	float a = atan(ppos.y - c.y, ppos.x - c.x) / 6.2831853 + 0.5;
	float behind = fract(fract(st() * 0.25) - a);
	float comet = 1.0 - smoothstep(0.0, trail, behind);
	// Spread: a soft glow around the object, fading with distance.
	float d_out = out_px();
	float outer = spread > 0.001 ? (glow * 0.8 + 0.2) * exp(-d_out / max(width * 0.6 + reach_px() * 0.35, 1.0)) * spill(d_out, reach_px()) : 0.0;
	float k = (line + halo) * mix(0.2, 1.0, comet) * inside() + outer * mix(0.55, 1.0, comet * 0.5) * (1.0 - inside());
	COLOR = vec4(color.rgb * k * level * area_fade(), 1.0);
}
