## Checks reading Gemini's "describe the effect" answers, and saving layers with the objects.
## Run: godot --headless --path godot --script res://tests/effect_parse_test.gd
extends SceneTree

var failures := 0


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", what)


func _initialize() -> void:
	# A normal answer: two layers, params as a name/value list, one value out of range.
	var r := EffectCatalog.parse_describe(JSON.stringify({"layers": [
		{"effect": "melt", "color": "#2040ff", "speed": 0.4, "strength": 0.9,
			"params": [{"name": "amount", "value": 5.0}, {"name": "drips", "value": 20}, {"name": "bogus", "value": 1}]},
		{"effect": "outline_trace", "color": "not a colour", "speed": 99}]}))
	check(r.ok and r.layers.size() == 2, "two layers expected: %s" % r)
	if r.ok and r.layers.size() == 2:
		var melt: Dictionary = r.layers[0]
		check(melt.effect == "melt" and is_equal_approx(melt.speed, 0.4) and is_equal_approx(melt.level, 0.9), "melt basics")
		check(is_equal_approx(melt.params.amount, 0.6), "amount should be clamped to 0.6, got %s" % melt.params.amount)
		check(is_equal_approx(melt.params.drips, 20.0), "drips should be 20")
		check(is_equal_approx(melt.params.tint, 0.3), "missing tint should take its default")
		check(not melt.params.has("bogus"), "unknown params dropped")
		check(melt.color.is_equal_approx(Color.html("#2040ff")), "colour read")
		var trace: Dictionary = r.layers[1]
		check(is_equal_approx(trace.speed, 4.0), "speed clamped to 4")
		check(trace.color.is_equal_approx(Color.html("#4fd8ff")), "bad colour falls back to the effect's own")

	# Fenced, with text around it; params as an object; a single layer object.
	r = EffectCatalog.parse_describe("Sure!\n```json\n{\"effect\": \"fire\", \"params\": {\"height\": 1.2}}\n```\nEnjoy.")
	check(r.ok and r.layers.size() == 1 and is_equal_approx(r.layers[0].params.height, 1.2), "fenced single layer: %s" % r)

	# Unknown effects are skipped; only unknown ones -> a plain error.
	r = EffectCatalog.parse_describe("{\"layers\": [{\"effect\": \"teleport\"}, {\"effect\": \"glitch\"}]}")
	check(r.ok and r.layers.size() == 1 and r.layers[0].effect == "glitch", "unknown effect skipped")
	r = EffectCatalog.parse_describe("{\"layers\": [{\"effect\": \"teleport\"}]}")
	check(not r.ok and r.error.contains("doesn't have"), "only unknown effects -> error")

	# Malformed answers -> errors, never a crash.
	for bad in ["", "no json here", "{\"layers\": 5}", "[1, 2, 3]", "{\"layers\": [null, 7, \"x\"]}", "{{{"]:
		r = EffectCatalog.parse_describe(bad)
		check(not r.ok and r.error is String and r.error != "", "malformed answer '%s' should be an error" % bad)

	# At most three layers.
	var many := []
	for i in 6:
		many.append({"effect": "spotlight"})
	r = EffectCatalog.parse_describe(JSON.stringify({"layers": many}))
	check(r.ok and r.layers.size() == EffectCatalog.MAX_LAYERS_PER_ANSWER, "layers capped")

	# The request is text only, doesn't store, and lists every effect.
	var body := EffectCatalog.describe_request("make it \"burn\"", "Vase")
	check(body.store == false and body.input.size() == 1 and body.input[0].type == "text", "text-only request with store=false")
	for id in EffectCatalog.ids():
		check(body.input[0].text.contains(id), "catalog in prompt: " + id)
		check(EffectCatalog.shader(id) != null, "shader file for " + id)
		check(ResourceLoader.exists("res://effects/%s.gdshader" % id), "shader exists: " + id)

	# Spread: effects that leave their object have it, the others don't.
	for id in ["fire", "smoke_dissolve", "melt", "collapse", "growth", "outline_trace", "zoom_pop", "water_ripple"]:
		check(EffectCatalog.spreads(id), id + " should spread")
	for id in ["fill_pulse", "spotlight", "wipe_reveal", "glitch"]:
		check(not EffectCatalog.spreads(id), id + " should stay inside")
	# An old show's fire layer has no spread: it takes the new default, so flames leave the object.
	var old := EffectCatalog.clean_layer({"effect": "fire", "speed": 1.0, "level": 1.0, "color": "#ff7316", "params": {"height": 0.8}})
	check(old.params.spread > 0.3, "old fire layer gets the default spread: %s" % old.params)
	# The describe box: "huge flames" and "keep the fire inside the frame".
	r = EffectCatalog.parse_command(JSON.stringify({"target": {"kind": "selected"}, "summary": "huge flames",
		"layers": [{"effect": "fire", "params": [{"name": "spread", "value": 0.95}, {"name": "height", "value": 1.4}]}]}))
	check(r.ok and is_equal_approx(r.layers[0].params.spread, 0.95), "huge flames -> spread 0.95: %s" % r)
	r = EffectCatalog.parse_command(JSON.stringify({"target": {"kind": "selected"}, "summary": "fire inside the frame",
		"layers": [{"effect": "fire", "params": [{"name": "spread", "value": 0}]}]}))
	check(r.ok and r.layers[0].params.spread == 0.0, "keep inside -> spread 0: %s" % r)
	r = EffectCatalog.parse_command(JSON.stringify({"target": {"kind": "selected"},
		"layers": [{"effect": "spotlight", "params": [{"name": "spread", "value": 1}]}]}))
	check(r.ok and not r.layers[0].params.has("spread"), "spotlight ignores spread")
	var prompt: String = EffectCatalog.command_request("huge flames", "vase", PackedStringArray(["vase"])).input[0].text
	check(prompt.contains("Spread: how far it may go beyond the object"), "prompt explains spread")
	check(prompt.contains("keep the fire inside the frame"), "prompt gives the keep-inside example")

	# Every param id is a uniform in its shader, so the sliders do something.
	var common := FileAccess.get_file_as_string("res://effects/common.gdshaderinc")
	for e in EffectCatalog.EFFECTS:
		var code := FileAccess.get_file_as_string("res://effects/%s.gdshader" % e.id)
		if code.contains("common.gdshaderinc"):
			code += common
		for p in e.params:
			check(code.contains("uniform float %s " % p.id), "%s: shader has no uniform '%s'" % [e.id, p.id])

	# Layers survive a save and load with the objects.
	var scene := SceneObjects.new()
	scene.image_size = Vector2i(100, 100)
	scene.projector_size = Vector2i(1920, 1080)
	scene.brightness = 0.7
	var square := PackedVector2Array([Vector2(10, 10), Vector2(50, 10), Vector2(50, 50), Vector2(10, 50)])
	scene.add("Box", square, square)
	var layer := EffectCatalog.new_layer("water_ripple")
	layer.params.amplitude = 12.5
	layer.muted = true
	scene.objects[0].layers.append(layer)
	var path := "user://test_show.json"
	check(scene.save(path) == OK, "save")
	var back := SceneObjects.new()
	check(back.load_file(path), "load")
	if back.objects.size() == 1:
		var l: Dictionary = back.objects[0].layers[0] if back.objects[0].layers.size() == 1 else {}
		check(l.get("effect") == "water_ripple" and l.get("muted") == true and is_equal_approx(l.params.amplitude, 12.5),
			"layer round trip: %s" % l)
		check(is_equal_approx(back.brightness, 0.7), "brightness round trip")
	else:
		check(false, "object round trip")

	print("EFFECT PARSE TEST ", "PASSED" if failures == 0 else "FAILED (%d)" % failures)
	quit(0 if failures == 0 else 1)
