// Vines grow in from the object's edges, then fade and grow again.
shader_type canvas_item;
render_mode blend_add;
#include "res://effects/common.gdshaderinc"

uniform float depth : hint_range(10.0, 400.0) = 120.0;
uniform float density : hint_range(1.0, 12.0) = 5.0;
uniform float thickness : hint_range(0.5, 6.0) = 2.0;

void fragment() {
	float d = edge_px();
	float front = fract(st() * 0.1) * 1.2 * depth;
	vec2 c = center();
	float ang = atan(ppos.y - c.y, ppos.x - c.x) / 6.2831853;
	float along = ang * density * 8.0 + 0.35 * sin(d / 22.0 + ang * 13.0) + (fbm(ppos / 70.0 + vec2(d / 120.0, 0.0)) - 0.5) * 1.6;
	float stripe = abs(fract(along) - 0.5);
	float w = thickness * 0.02;
	float vine = 1.0 - smoothstep(w, w + 0.03, stripe);
	float leaf = step(0.82, hash12(floor(vec2(along * 2.0, d / 14.0)))) * (1.0 - smoothstep(w * 3.0, w * 3.0 + 0.05, stripe));
	// Spread: past the edge the vines creep outwards too, measured from the outline.
	float d_out = out_px();
	float outward = 1.0 - inside();
	d = mix(d, d_out, outward);
	along = ang * density * 8.0 + 0.35 * sin(d / 22.0 + ang * 13.0) + (fbm(ppos / 70.0 + vec2(d / 120.0, 0.0)) - 0.5) * 1.6;
	stripe = abs(fract(along) - 0.5);
	vine = 1.0 - smoothstep(w, w + 0.03, stripe);
	leaf = step(0.82, hash12(floor(vec2(along * 2.0, d / 14.0)))) * (1.0 - smoothstep(w * 3.0, w * 3.0 + 0.05, stripe));
	float limit = mix(depth, reach_px(), outward);
	float alive = step(d, front * mix(1.0, reach_px() / max(depth, 1.0), outward)) * step(d, limit) * mix(1.0, step(0.001, spread), outward);
	float tip = smoothstep(front - 15.0, front, d) * alive;
	float k = max(vine, leaf) * alive;
	COLOR = vec4((color.rgb * k + vec3(0.5) * tip * vine) * level * area_fade(), 1.0);
}
