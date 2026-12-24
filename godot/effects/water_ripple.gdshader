// Ripples spread across the object as if under water, with light caustics.
shader_type canvas_item;
render_mode blend_mix;
#include "res://effects/common.gdshaderinc"

uniform float wavelength : hint_range(10.0, 200.0) = 60.0;
uniform float amplitude : hint_range(0.0, 25.0) = 6.0;
uniform float caustics : hint_range(0.0, 1.0) = 0.5;

void fragment() {
	vec2 c = center();
	float d = length(ppos - c);
	float phase = d / wavelength * 6.2831853 - st() * 3.0;
	vec2 dir = (ppos - c) / max(d, 0.001);
	vec3 col = scene_at(ppos + dir * sin(phase) * amplitude);
	float n = fbm(ppos / wavelength * 1.5 + vec2(st() * 0.3, st() * 0.2));
	col += color.rgb * pow(smoothstep(0.55, 0.75, n), 2.0) * caustics;
	float a = inside();
	// Spread: the rings carry on outward as light on the wall, fading with distance.
	float d_out = out_px();
	if (a < 1.0 && spread > 0.001) {
		float ring = pow(0.5 + 0.5 * sin(d_out / wavelength * 6.2831853 + phase), 6.0);
		float fade = spill(d_out, reach_px());
		float o = ring * fade * 0.8;
		col = mix(color.rgb, col, a);
		a = max(a, o);
	}
	COLOR = vec4(col, level * a * area_fade());
}
