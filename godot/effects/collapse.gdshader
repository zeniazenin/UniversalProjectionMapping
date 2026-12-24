// The object breaks into bricks that fall away, bottom rows first, then it rebuilds.
shader_type canvas_item;
render_mode blend_mix;
#include "res://effects/common.gdshaderinc"

uniform float brick : hint_range(10.0, 150.0) = 40.0;
uniform float stagger : hint_range(0.0, 1.0) = 0.6;
uniform float gravity : hint_range(0.2, 3.0) = 1.0;

void fragment() {
	float bw = brick * 1.8;
	float bh = brick;
	float rows = max(1.0, ceil(bbox.w / bh));
	float time = fract(st() * 0.1) * 10.0;
	vec3 col = vec3(0.0);
	float a = 0.0;
	float row0 = floor((ppos.y - bbox.y) / bh);
	for (int k = 0; k < 24; k++) {
		float r = row0 - float(k);
		if (r < 0.0) {
			break;
		}
		float off = mod(r, 2.0) * 0.5 * bw;
		float ci = floor((ppos.x - bbox.x + off) / bw);
		float delay = 1.0 + (1.0 - r / rows) * 3.0 * stagger + hash12(vec2(ci, r)) * 2.0 * stagger;
		float tt = max(0.0, time - delay);
		float sy = ppos.y - 0.5 * gravity * 900.0 * tt * tt;
		float y0 = bbox.y + r * bh;
		// Only bricks that are part of the object; with Spread they fall on past its edge.
		if (sy >= y0 && sy < y0 + bh && out_px_at(vec2(ppos.x, sy)) < 1.0) {
			float gx = abs(fract((ppos.x - bbox.x + off) / bw) - 0.5);
			float gy = abs((sy - y0) / bh - 0.5);
			float mortar = step(0.46, max(gx, gy)) * step(0.001, tt);
			col = scene_at(vec2(ppos.x, sy)) * (1.0 - 0.7 * mortar) + color.rgb * 0.15 * mortar;
			a = 1.0;
			break;
		}
	}
	// Fade back to the whole object at the end of the cycle.
	float rebuild = smoothstep(7.5, 9.5, time) * inside();
	float d_out = out_px();
	a *= mix(spill(d_out, reach_px() * 1.5), 1.0, inside());
	col = mix(col * a, scene_at(ppos), rebuild);
	a = max(a, rebuild);
	COLOR = vec4(col, a * level * area_fade());
}
