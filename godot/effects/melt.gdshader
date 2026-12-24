// The object's own picture drips down, then sets again.
shader_type canvas_item;
render_mode blend_mix;
#include "res://effects/common.gdshaderinc"

uniform float amount : hint_range(0.0, 0.6) = 0.25;
uniform float drips : hint_range(2.0, 40.0) = 12.0;
uniform float tint : hint_range(0.0, 1.0) = 0.3;

void fragment() {
	vec2 uv = local_uv();
	float cycle = fract(st() * 0.15);
	float m = smoothstep(0.0, 0.8, cycle) * (1.0 - smoothstep(0.92, 1.0, cycle));
	float column = floor(uv.x * drips);
	float r = 0.3 + 0.7 * hash12(vec2(column, 3.0));
	float wobble = 0.6 + 0.8 * vnoise(vec2(uv.x * drips * 1.7, 1.0));
	float drop = m * amount * r * wobble * bbox.w * (0.4 + 0.6 * uv.y);
	vec2 src = ppos - vec2(0.0, drop);
	vec3 c = src.y < bbox.y ? vec3(0.0) : scene_at(src);
	c = mix(c, c * color.rgb * 1.6, tint * m);
	COLOR = vec4(c, level);
}
