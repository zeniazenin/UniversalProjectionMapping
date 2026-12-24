// Shared by every effect shader.
//
// An effect is drawn on a Polygon2D that holds the object's outline in projector pixels, so it
// only ever lights the object. Effects that can spread (a "spread" parameter in EffectCatalog)
// are drawn on a larger quad instead, and keep to the object themselves with inside(); what
// they draw outside it fades with distance and at the edge of the projectable area.
// MappingRenderer sets these uniforms for each layer.

// The camera still as the projector sees it, for effects that move the object's own picture.
uniform sampler2D scene_tex : source_color, filter_linear, repeat_disable;
// Distance to the object's edge over its bounding box; 1.0 means edge_max pixels.
uniform sampler2D edge_tex : filter_linear, repeat_disable;
uniform vec4 bbox = vec4(0.0, 0.0, 1.0, 1.0);  // object bounds in projector pixels: x, y, w, h
uniform vec2 proj_size = vec2(1920.0, 1080.0);
uniform float edge_max = 1.0;
uniform float t = 0.0;      // show time in seconds; stands still while paused
uniform float speed = 1.0;
uniform float level = 1.0;  // strength of the layer
uniform vec4 color : source_color = vec4(1.0);

// Spreading effects: distance from the object (0 inside) over the quad they're drawn on.
uniform sampler2D out_tex : filter_linear, repeat_disable;
uniform vec4 obox = vec4(0.0, 0.0, 1.0, 1.0);  // the quad, in projector pixels
uniform float out_max = 1.0;                    // out_tex 1.0 = this many pixels
uniform float spread = 0.0;                     // 0 stays inside .. 1 far (the layer's Spread)
// Where light may go: the projectable area, white inside with a soft edge. White when unknown.
uniform sampler2D area_tex : filter_linear, repeat_disable, hint_default_white;

varying vec2 ppos;  // projector pixel

void vertex() {
	ppos = VERTEX;
}

float st() { return t * speed; }

vec2 local_uv() { return (ppos - bbox.xy) / max(bbox.zw, vec2(1.0)); }
vec2 center() { return bbox.xy + bbox.zw * 0.5; }

// Pixels from this point to the object's edge (0 on the edge, larger inside).
float edge_px_at(vec2 p) { return texture(edge_tex, (p - bbox.xy) / max(bbox.zw, vec2(1.0))).r * edge_max; }
float edge_px() { return edge_px_at(ppos); }

vec3 scene_at(vec2 p) { return texture(scene_tex, p / proj_size).rgb; }

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash12(i), hash12(i + vec2(1.0, 0.0)), u.x),
			mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(17.0, 9.0);
		a *= 0.5;
	}
	return v;
}

// Pixels from this point to the object (0 inside it). Far outside the quad counts as far away.
float out_px_at(vec2 p) {
	vec2 uv = (p - obox.xy) / max(obox.zw, vec2(1.0));
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		return out_max;
	}
	return texture(out_tex, uv).r * out_max;
}
float out_px() { return out_px_at(ppos); }
// 1 inside the object, 0 outside, with an anti-aliased edge.
float inside() { return 1.0 - smoothstep(0.0, 1.5, out_px()); }
// How far this layer may reach beyond the object, in pixels: Spread times the object's size.
float reach_px() { return spread * max(bbox.z, bbox.w); }
// Soft limit at the projectable area.
float area_fade() { return texture(area_tex, ppos / proj_size).r; }
// How much the object lies below this point (1 = right below, 0 = beside or above): flames
// and smoke rise from upper edges, drips fall from lower ones (use up = -1).
float object_below_at(vec2 p, float d, float up) {
	float s = max(d, 2.0);
	float b = min(out_px_at(p + vec2(0.0, s * up)), out_px_at(p + vec2(0.0, s * 1.6 * up)));
	return 1.0 - smoothstep(0.15 * s, 0.85 * s, b);
}
float object_below(float d, float up) { return object_below_at(ppos, d, up); }
// Fade for light outside the object: 1 at its edge, 0 at `reach`, softly.
float spill(float d, float reach) {
	return (1.0 - smoothstep(0.0, max(reach, 1.0), d)) * step(0.001, spread);
}
