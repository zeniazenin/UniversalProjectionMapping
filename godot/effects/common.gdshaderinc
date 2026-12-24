// Shared by every effect shader.
//
// An effect is drawn on a Polygon2D that holds the object's outline in projector pixels, so it
// only ever lights the object. MappingRenderer sets these uniforms for each layer.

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
