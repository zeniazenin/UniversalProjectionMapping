## The effects the mapping editor offers, and the layers that use them.
##
## Each effect is one shader in res://effects/<id>.gdshader. To add an effect, write its shader
## (include common.gdshaderinc and draw in fragment()) and add an entry here; the parameter ids
## must match the shader's uniforms. A layer is a Dictionary:
##   {"effect": id, "muted": bool, "speed": float, "level": float, "color": Color, "params": {id: float}}
class_name EffectCatalog
extends RefCounted

const SPEED := {"id": "speed", "name": "Speed", "min": 0.1, "max": 4.0, "default": 1.0}
const LEVEL := {"id": "level", "name": "Strength", "min": 0.0, "max": 1.0, "default": 1.0}

## "Spread": how far an effect may leave its object (flames above it, drips below it), as a
## share of the object's size. Effects without it stay inside their object.
static func spread(default_value: float) -> Dictionary:
	return {"id": "spread", "name": "Spread", "min": 0.0, "max": 1.0, "default": default_value,
		"low": "stays inside", "high": "far"}


static var EFFECTS: Array[Dictionary] = [
	{"id": "outline_trace", "name": "Outline trace", "color": "#4fd8ff",
		"about": "A glowing line along the object's edge with a bright comet running around it.",
		"params": [
			{"id": "width", "name": "Line width", "min": 1.0, "max": 60.0, "default": 8.0},
			{"id": "glow", "name": "Glow", "min": 0.0, "max": 1.0, "default": 0.5},
			{"id": "trail", "name": "Trail length", "min": 0.05, "max": 1.0, "default": 0.35},
			spread(0.12)]},
	{"id": "fill_pulse", "name": "Fill and pulse", "color": "#ff4fa3",
		"about": "Fills the object with colour that breathes between a low and a high level.",
		"params": [
			{"id": "low", "name": "Low level", "min": 0.0, "max": 1.0, "default": 0.15},
			{"id": "high", "name": "High level", "min": 0.0, "max": 1.0, "default": 1.0},
			{"id": "softness", "name": "Edge softness", "min": 0.0, "max": 80.0, "default": 12.0}]},
	{"id": "spotlight", "name": "Brighten / spotlight", "color": "#ffffff",
		"about": "Lights the object evenly, like a spotlight cut exactly to its shape.",
		"params": [
			{"id": "brightness", "name": "Brightness", "min": 0.0, "max": 1.0, "default": 1.0},
			{"id": "softness", "name": "Edge softness", "min": 0.0, "max": 150.0, "default": 20.0},
			{"id": "flicker", "name": "Flicker", "min": 0.0, "max": 1.0, "default": 0.0}]},
	{"id": "wipe_reveal", "name": "Wipe reveal", "color": "#ffd34f",
		"about": "Colour sweeps across the object in one direction, holds, then starts again.",
		"params": [
			{"id": "angle", "name": "Direction (degrees)", "min": 0.0, "max": 360.0, "default": 0.0},
			{"id": "softness", "name": "Edge softness", "min": 0.0, "max": 0.5, "default": 0.08},
			{"id": "hold", "name": "Hold", "min": 0.0, "max": 0.9, "default": 0.3}]},
	{"id": "fire", "name": "Fire", "color": "#ff7316",
		"about": "Flames rising through the object and, with Spread, licking out above its top edges.",
		"params": [
			{"id": "height", "name": "Flame height", "min": 0.1, "max": 1.5, "default": 0.8},
			{"id": "turbulence", "name": "Turbulence", "min": 0.0, "max": 2.0, "default": 1.0},
			{"id": "heat", "name": "Heat (white core)", "min": 0.0, "max": 1.0, "default": 0.6},
			spread(0.5)]},
	{"id": "melt", "name": "Melt", "color": "#ffffff",
		"about": "The object's own picture drips downwards, then sets again. Colour tints the melt.",
		"params": [
			{"id": "amount", "name": "Drip length", "min": 0.0, "max": 0.6, "default": 0.25},
			{"id": "drips", "name": "Number of drips", "min": 2.0, "max": 40.0, "default": 12.0},
			{"id": "tint", "name": "Tint", "min": 0.0, "max": 1.0, "default": 0.3},
			spread(0.35)]},
	{"id": "zoom_pop", "name": "Zoom / pop", "color": "#ffffff",
		"about": "The object seems to swell towards the viewer on a beat, with a flash.",
		"params": [
			{"id": "amount", "name": "Zoom amount", "min": 0.0, "max": 0.5, "default": 0.12},
			{"id": "sharpness", "name": "Beat sharpness", "min": 1.0, "max": 8.0, "default": 3.0},
			{"id": "flash", "name": "Flash", "min": 0.0, "max": 1.0, "default": 0.3},
			spread(0.15)]},
	{"id": "glitch", "name": "Glitch", "color": "#4fffb0",
		"about": "Digital glitch: slices of the object jump sideways, colours split, blocks flicker.",
		"params": [
			{"id": "strength", "name": "Glitchiness", "min": 0.0, "max": 1.0, "default": 0.5},
			{"id": "slices", "name": "Slices", "min": 4.0, "max": 80.0, "default": 24.0},
			{"id": "split", "name": "Colour split (px)", "min": 0.0, "max": 40.0, "default": 8.0}]},
	{"id": "water_ripple", "name": "Water ripple", "color": "#8fe8ff",
		"about": "Ripples spread across the object as if it were under water, with light caustics.",
		"params": [
			{"id": "wavelength", "name": "Wavelength (px)", "min": 10.0, "max": 200.0, "default": 60.0},
			{"id": "amplitude", "name": "Ripple size (px)", "min": 0.0, "max": 25.0, "default": 6.0},
			{"id": "caustics", "name": "Caustics", "min": 0.0, "max": 1.0, "default": 0.5},
			spread(0.4)]},
	{"id": "smoke_dissolve", "name": "Smoke / dissolve", "color": "#ff9a3c",
		"about": "The object dissolves into rising smoke with a glowing edge, then forms again.",
		"params": [
			{"id": "scale", "name": "Noise scale", "min": 1.0, "max": 20.0, "default": 6.0},
			{"id": "glow_width", "name": "Edge glow", "min": 0.0, "max": 0.3, "default": 0.08},
			{"id": "rise", "name": "Smoke rise", "min": 0.0, "max": 1.0, "default": 0.5},
			spread(0.45)]},
	{"id": "growth", "name": "Growth (vines)", "color": "#5ee35a",
		"about": "Vines grow in from the object's edges, then fade and grow again.",
		"params": [
			{"id": "depth", "name": "Growth depth (px)", "min": 10.0, "max": 400.0, "default": 120.0},
			{"id": "density", "name": "Density", "min": 1.0, "max": 12.0, "default": 5.0},
			{"id": "thickness", "name": "Thickness", "min": 0.5, "max": 6.0, "default": 2.0},
			spread(0.3)]},
	{"id": "collapse", "name": "Collapse (bricks)", "color": "#ffffff",
		"about": "The object breaks into bricks that fall away, bottom rows first, then it rebuilds.",
		"params": [
			{"id": "brick", "name": "Brick size (px)", "min": 10.0, "max": 150.0, "default": 40.0},
			{"id": "stagger", "name": "Stagger", "min": 0.0, "max": 1.0, "default": 0.6},
			{"id": "gravity", "name": "Gravity", "min": 0.2, "max": 3.0, "default": 1.0},
			spread(0.5)]},
]

const DESCRIBE_PROMPT := """You choose projection-mapping light effects. A projector lights a real object called "%s". The user wants: "%s".
Available effects, with their parameters and ranges (JSON): %s
Every layer also has "speed" (0.1-4, 1 is normal, slow is 0.3-0.6), "strength" (0-1) and "color", always a 6-digit hex code such as "#1840ff" (turn colour words into hex; pick a fitting colour when none is asked for).
Effects with a "spread" param can go beyond the object (flames above it, drips below it): 0 keeps the effect inside the object ("inside the frame", "only on the vase"), about 0.5 is normal, 0.8-1 is huge. Set it only when the user asks about size or staying inside.
Answer with JSON: {"layers": [{"effect": "<effect id>", "color": "#rrggbb", "speed": number, "strength": number, "params": [{"name": "<param id>", "value": number}]}]}.
Use 1 to 3 layers, the main effect first. When the user asks for several things (say, melting plus a glowing outline), give each its own layer. Follow speed words: "slowly" or "gently" means speed 0.3-0.6, "fast" means 1.5-3. Use only the effect ids and parameter ids listed, with values inside their ranges."""

const DESCRIBE_SCHEMA := {
	"type": "object",
	"properties": {
		"layers": {
			"type": "array",
			"items": {
				"type": "object",
				"properties": {
					"effect": {"type": "string"},
					"color": {"type": "string"},
					"speed": {"type": "number"},
					"strength": {"type": "number"},
					"params": {"type": "array", "items": {"type": "object", "properties": {
						"name": {"type": "string"}, "value": {"type": "number"}}, "required": ["name", "value"]}},
				},
				"required": ["effect"],
			},
		},
	},
	"required": ["layers"],
}

const MAX_LAYERS_PER_ANSWER := 3

static var _shaders := {}


## True when the effect can draw beyond its object.
static func spreads(id: String) -> bool:
	for p in find(id).get("params", []):
		if p.id == "spread":
			return true
	return false


static func ids() -> PackedStringArray:
	var out := PackedStringArray()
	for e in EFFECTS:
		out.append(e.id)
	return out


static func find(id: String) -> Dictionary:
	for e in EFFECTS:
		if e.id == id:
			return e
	return {}


static func shader(id: String) -> Shader:
	if not _shaders.has(id):
		_shaders[id] = load("res://effects/%s.gdshader" % id)
	return _shaders[id]


static func new_layer(id: String) -> Dictionary:
	var e := find(id)
	if e.is_empty():
		return {}
	var params := {}
	for p in e.params:
		params[p.id] = p.default
	return {"effect": id, "muted": false, "speed": SPEED.default, "level": LEVEL.default,
		"color": Color.from_string(e.color, Color.WHITE), "params": params}


## Any Dictionary (a saved show, an AI answer) -> a valid layer with every value in range,
## or {} if the effect is unknown.
static func clean_layer(d: Variant) -> Dictionary:
	if not d is Dictionary:
		return {}
	var layer := new_layer(str(d.get("effect", "")))
	if layer.is_empty():
		return {}
	var e := find(layer.effect)
	layer.muted = d.get("muted", false) == true
	layer.speed = _clamp_number(d.get("speed"), SPEED)
	layer.level = _clamp_number(d.get("level", d.get("strength")), LEVEL)
	var c = d.get("color")
	if c is Color:
		layer.color = c
	elif c is String and Color.html_is_valid(c):
		layer.color = Color.html(c)
	var given := {}
	var p = d.get("params")
	if p is Dictionary:
		given = p
	elif p is Array:
		for item in p:
			if item is Dictionary and item.has("name"):
				given[str(item.name)] = item.get("value")
	for spec in e.params:
		layer.params[spec.id] = _clamp_number(given.get(spec.id), spec)
	return layer


static func _clamp_number(v: Variant, spec: Dictionary) -> float:
	if not (v is float or v is int) or is_nan(float(v)):
		return spec.default
	return clampf(float(v), spec.min, spec.max)


## For saving: Colors become "#rrggbb".
static func layer_to_json(layer: Dictionary) -> Dictionary:
	var out := layer.duplicate(true)
	out.color = "#" + (layer.color as Color).to_html(false)
	return out


# ---------------------------------------------------------------- describe an effect in words

## Interactions API body asking Gemini to pick effects for a description. Text only.
static func describe_request(description: String, object_label: String) -> Dictionary:
	var catalog := []
	for e in EFFECTS:
		var params := []
		for p in e.params:
			params.append(_param_for_prompt(p))
		catalog.append({"id": e.id, "about": e.about, "params": params})
	return {
		"model": Env.get_value("GEMINI_VISION_MODEL", SceneScanner.DEFAULT_VISION_MODEL),
		"store": false,
		"input": [{"type": "text", "text": DESCRIBE_PROMPT % [
			object_label.replace("\"", "'"), description.replace("\"", "'"), JSON.stringify(catalog)]}],
		"response_format": {"type": "text", "mime_type": "application/json", "schema": DESCRIBE_SCHEMA},
	}


## Model text -> {"ok": true, "layers": [layer...]} or {"ok": false, "error": String}.
static func parse_describe(text: String) -> Dictionary:
	var data = SceneScanner._extract_json(text)
	if data is Dictionary and data.has("effect"):
		data = [data]
	elif data is Dictionary:
		data = data.get("layers")
	if not data is Array:
		return {"ok": false, "error": "Gemini's answer didn't contain effects. Try describing it differently."}
	var layers := []
	for d in data:
		var layer := clean_layer(d)
		if not layer.is_empty():
			layers.append(layer)
		if layers.size() >= MAX_LAYERS_PER_ANSWER:
			break
	if layers.is_empty():
		return {"ok": false, "error": "Gemini suggested effects this app doesn't have. Try describing it differently."}
	return {"ok": true, "layers": layers}


# ---------------------------------------------------------------- one prompt box for everything

const COMMAND_PROMPT := """You help someone projection-map a real room: a projector lights real objects with effects.
Objects already outlined, by label (JSON): %s
Selected now: %s
They typed: "%s"
Work out what it is about:
- "target": which object. kind "selected" if it is about the selected object or names no object while one is selected; kind "existing" with "name" set to the exact label from the list when it names one of those objects; kind "find" with "name" set to a short description of the object to look for in the camera picture when it names an object that is not in the list; kind "none" when no object is named and nothing is selected.
- "layers": the effects they want, if any (0 to 3). Available effects, with their parameters and ranges (JSON): %s
Every layer has "effect", "speed" (0.1-4, 1 is normal; "slowly" means 0.3-0.6, "fast" 1.5-3), "strength" (0-1), "color" (always a 6-digit hex code like "#1840ff"; turn colour words into hex) and "params" as [{"name", "value"}]. Effects with a "spread" param can go beyond the object (flames above it, drips below it): "spread" 0 keeps it inside the object ("keep the fire inside the frame"), about 0.5 is normal, 0.8-1 for "huge" or "tall" flames; set it only when they ask about size or staying inside. Give each thing they ask for its own layer, the main effect first. Leave "layers" empty if they only named an object.
- "summary": a few plain words saying what you understood, like "Find the vase, make it melt in blue".
Answer with JSON only."""

const COMMAND_SCHEMA := {
	"type": "object",
	"properties": {
		"target": {"type": "object", "properties": {"kind": {"type": "string"}, "name": {"type": "string"}}, "required": ["kind"]},
		"layers": DESCRIBE_SCHEMA["properties"]["layers"],
		"summary": {"type": "string"},
	},
	"required": ["target", "layers"],
}


static func _catalog_json() -> String:
	var catalog := []
	for e in EFFECTS:
		var params := []
		for p in e.params:
			params.append(_param_for_prompt(p))
		catalog.append({"id": e.id, "about": e.about, "params": params})
	return JSON.stringify(catalog)


static func _param_for_prompt(p: Dictionary) -> Dictionary:
	var out := {"id": p.id, "name": p.name, "min": p.min, "max": p.max}
	if p.id == "spread":
		out.name = "Spread: how far it may go beyond the object (0 keeps it inside the object, 1 is far; huge flames ~0.9)"
	return out


## Interactions API body for the editor's prompt box. Text only; the picture goes only to
## SceneScanner.find_object(), and only when the text names an object that isn't outlined yet.
static func command_request(text: String, selected_label: String, labels: PackedStringArray) -> Dictionary:
	return {
		"model": Env.get_value("GEMINI_VISION_MODEL", SceneScanner.DEFAULT_VISION_MODEL),
		"store": false,
		"input": [{"type": "text", "text": COMMAND_PROMPT % [
			JSON.stringify(Array(labels)), ("\"%s\"" % selected_label.replace("\"", "'")) if selected_label != "" else "nothing",
			text.replace("\"", "'"), _catalog_json()]}],
		"response_format": {"type": "text", "mime_type": "application/json", "schema": COMMAND_SCHEMA},
	}


## Model text -> {"ok": true, "kind": "selected|existing|find|none", "name", "layers", "summary"}
## or {"ok": false, "error"}.
static func parse_command(text: String) -> Dictionary:
	var data = SceneScanner._extract_json(text)
	if not data is Dictionary:
		return {"ok": false, "error": "Gemini's answer couldn't be read. Try saying it differently."}
	var target = data.get("target")
	var kind := "none"
	var target_name := ""
	if target is Dictionary:
		kind = str(target.get("kind", "none"))
		target_name = str(target.get("name", "")).strip_edges()
	if not kind in ["selected", "existing", "find", "none"]:
		kind = "none"
	if kind in ["existing", "find"] and target_name == "":
		kind = "selected"
	var layers := []
	if data.get("layers") is Array:
		for d in data.layers:
			var layer := clean_layer(d)
			if not layer.is_empty():
				layers.append(layer)
			if layers.size() >= MAX_LAYERS_PER_ANSWER:
				break
	if layers.is_empty() and kind in ["selected", "none"]:
		return {"ok": false, "error": "I couldn't tell which object or effect you meant. Name an object, an effect, or both."}
	return {"ok": true, "kind": kind, "name": target_name, "layers": layers,
		"summary": str(data.get("summary", "")).strip_edges().left(140)}
