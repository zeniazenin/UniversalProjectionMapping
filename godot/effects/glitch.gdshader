// Digital glitch: slices jump sideways, colours split, blocks flicker.
shader_type canvas_item;
render_mode blend_mix;
#include "res://effects/common.gdshaderinc"

uniform float strength : hint_range(0.0, 1.0) = 0.5;
uniform float slices : hint_range(4.0, 80.0) = 24.0;
uniform float split : hint_range(0.0, 40.0) = 8.0;

void fragment() {
	vec2 uv = local_uv();
	float tick = floor(st() * 12.0);
	float row = floor(uv.y * slices);
	float on = step(1.0 - strength * 0.6, hash12(vec2(row, tick)));
	float shift = (hash12(vec2(row + 7.0, tick)) - 0.5) * bbox.z * 0.15 * strength * on;
	vec2 src = ppos + vec2(shift, 0.0);
	float s = split * strength;
	vec3 col = vec3(scene_at(src + vec2(s, 0.0)).r, scene_at(src).g, scene_at(src - vec2(s, 0.0)).b);
	float block = step(1.0 - strength * 0.15, hash12(floor(ppos / 24.0) + tick));
	col = mix(col, color.rgb * hash12(ppos + tick), block);
	COLOR = vec4(col, level);
}
