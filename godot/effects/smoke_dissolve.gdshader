// The object dissolves into rising smoke with a glowing edge, then forms again.
shader_type canvas_item;
render_mode blend_mix;
#include "res://effects/common.gdshaderinc"

uniform float scale : hint_range(1.0, 20.0) = 6.0;
uniform float glow_width : hint_range(0.0, 0.3) = 0.08;
uniform float rise : hint_range(0.0, 1.0) = 0.5;

void fragment() {
	vec2 uv = local_uv();
	float p = 0.5 - 0.5 * cos(st() * 0.5);
	float n = fbm(uv * scale + vec2(0.0, -st() * rise));
	float threshold = p * 1.1;
	float keep = smoothstep(threshold, threshold + 0.02, n);
	float edge = smoothstep(threshold - glow_width, threshold, n) * (1.0 - keep);
	vec3 col = scene_at(ppos) * keep + color.rgb * edge * 2.0;
	col += vec3(fbm(uv * scale * 0.7 + vec2(st() * 0.2, st() * rise * 2.0)) * (1.0 - keep) * p * 0.35);
	COLOR = vec4(col, level);
}
