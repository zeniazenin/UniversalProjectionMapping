// The object burns: flames rise from its bottom, through it and, with Spread, out of its
// upper edges and above it, tapering, flickering, white-hot at the core, with a few embers.
shader_type canvas_item;
render_mode blend_add;
#include "res://effects/common.gdshaderinc"

uniform float height : hint_range(0.1, 1.5) = 0.8;
uniform float turbulence : hint_range(0.0, 2.0) = 1.0;
uniform float heat : hint_range(0.0, 1.0) = 0.6;

void fragment() {
	float obj_h = max(bbox.w, 1.0);
	float reach = reach_px();
	float d = out_px();
	float in_obj = inside();
	// Height above the object's bottom, the same coordinate inside and above it, so the
	// flames carry on through the upper edges without a seam.
	float z = bbox.y + bbox.w - ppos.y;
	// With Spread the flames engulf the object and carry on above it, by up to the reach.
	float flame_len = mix(height, max(height, 1.0), step(0.001, spread)) * obj_h + reach * 1.7;
	// Tongues: noise stretched upwards and scrolling up, warped sideways for turbulence.
	float tongue_w = clamp(flame_len * 0.09, 4.0, 160.0);
	vec2 q = vec2(ppos.x / tongue_w, ppos.y / (tongue_w * 2.6) + st() * 1.7);
	float warp = fbm(q * 0.55 + vec2(3.1, st() * 0.45));
	float n = fbm(q + vec2(turbulence * (warp - 0.5) * 2.2, 0.0));
	float f = clamp(1.0 - z / max(flame_len, 1.0) + (n - 0.5) * (0.35 + turbulence * 0.75), 0.0, 1.0);
	// Thin, tapering tongues near the tips rather than a solid sheet.
	f *= smoothstep(0.18, 0.55, n + 0.45 * (1.0 - z / max(flame_len, 1.0)));
	// Outside the object: only from edges with the object below them (licking round the
	// sides a little), fading out before the reach, never past the projectable area.
	// The test point sways with the flames, so the fire above an edge isn't a straight extrusion.
	float below = object_below_at(ppos + vec2((warp - 0.5) * d * 1.6, 0.0), d, 1.0);
	float out_w = mix(0.3 * smoothstep(0.0, 0.4, below), 1.0, smoothstep(0.4, 0.8, below)) * spill(d, reach * 1.1);
	f *= mix(out_w, 1.0, in_obj);
	f = pow(f, 1.25);
	float flicker = 0.86 + 0.14 * vnoise(vec2(st() * 7.0, bbox.x));
	vec3 col = mix(vec3(0.35, 0.015, 0.0), color.rgb, smoothstep(0.04, 0.45, f));
	col = mix(col, vec3(1.0, 0.82, 0.35), smoothstep(0.45, 0.8, f) * (0.4 + 0.6 * heat));
	col = mix(col, vec3(1.0, 0.97, 0.88), smoothstep(0.78, 1.0, f) * heat);
	vec3 light = col * min(f * 1.7, 1.2) * flicker;
	// Embers: sparks drifting up out of the flames, more of them higher up.
	float cell = clamp(flame_len * 0.045, 3.0, 60.0);
	vec2 ep = vec2(ppos.x, ppos.y + st() * cell * 5.5);
	vec2 id = floor(ep / cell);
	float h = hash12(id);
	if (h > 0.93) {
		vec2 c = (id + vec2(0.5 + 0.35 * sin(st() * 2.3 + h * 40.0), 0.5)) * cell;
		float r = cell * (0.08 + 0.1 * hash12(id + 7.0));
		float spark = 1.0 - smoothstep(r * 0.3, r, length(ep - c));
		float zone = smoothstep(0.15, 0.6, z / max(flame_len, 1.0)) * (1.0 - smoothstep(0.75, 1.15, z / max(flame_len, 1.0)));
		float where = mix(object_below(d, 1.0) * spill(d, reach * 1.2), 1.0, in_obj);
		light += vec3(1.0, 0.55, 0.15) * spark * zone * where * (0.6 + 0.4 * sin(st() * 9.0 + h * 90.0));
	}
	COLOR = vec4(light * level * area_fade(), 1.0);
}
