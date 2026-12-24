// Colour sweeps across the object, holds, then starts again.
shader_type canvas_item;
render_mode blend_add;
#include "res://effects/common.gdshaderinc"

uniform float angle : hint_range(0.0, 360.0) = 0.0;
uniform float softness : hint_range(0.0, 0.5) = 0.08;
uniform float hold : hint_range(0.0, 0.9) = 0.3;

void fragment() {
	vec2 dir = vec2(cos(radians(angle)), sin(radians(angle)));
	float span = abs(dir.x) + abs(dir.y);
	float x = (dot(local_uv() - 0.5, dir) + 0.5 * span) / span;  // 0..1 along the sweep
	float progress = clamp(fract(st() * 0.25) / max(1.0 - hold, 0.05), 0.0, 1.0);
	float reveal = smoothstep(x - softness, x, progress * (1.0 + softness));
	COLOR = vec4(color.rgb * reveal * level, 1.0);
}
