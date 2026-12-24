// The object seems to swell towards the viewer on a beat.
shader_type canvas_item;
render_mode blend_mix;
#include "res://effects/common.gdshaderinc"

uniform float amount : hint_range(0.0, 0.5) = 0.12;
uniform float sharpness : hint_range(1.0, 8.0) = 3.0;
uniform float flash : hint_range(0.0, 1.0) = 0.3;

void fragment() {
	float beat = pow(0.5 + 0.5 * sin(st() * 3.14159), sharpness);
	vec2 c = center();
	vec2 src = c + (ppos - c) / (1.0 + amount * beat);
	vec3 col = scene_at(src) * (1.0 + flash * beat) + color.rgb * flash * beat * 0.25;
	// The swollen picture only exists where it came from the object; with Spread it may grow
	// past the edge, up to the reach.
	float a = 1.0 - smoothstep(0.0, 1.5, out_px_at(src));
	float d_out = out_px();
	a *= mix(spill(d_out, reach_px() + 2.0), 1.0, inside());
	COLOR = vec4(col, level * a * area_fade());
}
