// Flames rising from the bottom of the object.
shader_type canvas_item;
render_mode blend_add;
#include "res://effects/common.gdshaderinc"

uniform float height : hint_range(0.1, 1.5) = 0.8;
uniform float turbulence : hint_range(0.0, 2.0) = 1.0;
uniform float heat : hint_range(0.0, 1.0) = 0.6;

void fragment() {
	vec2 uv = local_uv();
	float up = 1.0 - uv.y;
	vec2 q = vec2(uv.x * 5.0, uv.y * 3.0 + st() * 1.6);
	float n = fbm(q + turbulence * vec2(fbm(q * 0.7 + st() * 0.4), 0.0));
	float f = clamp((height - up) / height + (n - 0.5) * turbulence * 0.9, 0.0, 1.0);
	f = pow(f, 1.6);
	vec3 col = mix(vec3(0.45, 0.02, 0.0), color.rgb, smoothstep(0.05, 0.5, f));
	col = mix(col, vec3(1.0, 0.95, 0.7), smoothstep(0.6, 1.0, f) * heat);
	COLOR = vec4(col * f * level, 1.0);
}
