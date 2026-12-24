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
	float a = inside();
	// Spread: drips run off the object's lower edges, down the wall below it.
	float d_out = out_px();
	if (a < 1.0 && spread > 0.001) {
		float above = object_below(d_out, -1.0);
		float col_x = fract((ppos.x - bbox.x) / max(bbox.z, 1.0) * drips);
		float col_i = floor((ppos.x - bbox.x) / max(bbox.z, 1.0) * drips);
		float len = m * reach_px() * (0.25 + 0.75 * hash12(vec2(col_i, 9.0))) * (0.6 + 0.4 * vnoise(vec2(col_i, st() * 0.2)));
		float width = 0.18 + 0.12 * hash12(vec2(col_i, 4.0));
		float taper = 1.0 - clamp(d_out / max(len, 1.0), 0.0, 1.0);
		float drip = (1.0 - smoothstep(width * taper, width * taper + 0.06, abs(col_x - 0.5))) * step(d_out, len) * above;
		vec3 dc = scene_at(ppos - vec2(0.0, d_out + 3.0));
		dc = mix(dc, dc * color.rgb * 1.6, tint);
		c = mix(dc, c, a);
		a = max(a, drip * (0.6 + 0.4 * taper));
	}
	COLOR = vec4(c, level * a * area_fade());
}
