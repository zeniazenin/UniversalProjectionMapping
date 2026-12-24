## Renders every effect on one object and checks it lights the object and nothing else.
## Needs a GPU (or ANGLE/WARP), so run it without --headless:
##   godot --path godot --script res://tests/effects_test.gd
## A shader that fails to compile draws nothing, so it fails here.
extends SceneTree

const SIZE := Vector2i(640, 360)

var failures := 0


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", what)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if not ClassDB.class_exists("ProjectionCore"):
		printerr("FAIL: extension not loaded")
		quit(1)
		return
	var core = ClassDB.instantiate("ProjectionCore")
	var renderer := MappingRenderer.new()
	renderer.core = core
	renderer.set_projector_size(SIZE)
	renderer.playing = false
	root.add_child(renderer)

	# A colourful "still" so effects that move the object's picture have something to move.
	var still := Image.create(SIZE.x, SIZE.y, false, Image.FORMAT_RGB8)
	for y in SIZE.y:
		for x in SIZE.x:
			still.set_pixel(x, y, Color(0.3 + 0.7 * x / SIZE.x, 0.3 + 0.5 * ((x / 20 + y / 20) % 2), 0.3 + 0.7 * y / SIZE.y))
	renderer.set_scene_image(still)

	var outline := PackedVector2Array()
	for i in 48:
		var a := TAU * i / 48.0
		outline.append(Vector2(320, 180) + Vector2(cos(a) * 170, sin(a) * 110))
	var inside := Rect2i(220, 120, 200, 120)   # well inside the ellipse
	var outside := [Rect2i(0, 0, 120, 360), Rect2i(520, 0, 120, 360), Rect2i(0, 0, 640, 50), Rect2i(0, 310, 640, 50)]

	for e in EffectCatalog.EFFECTS:
		# Spread 0: every effect keeps to its object (spread_test covers light beyond it).
		var layer := EffectCatalog.new_layer(e.id)
		if layer.params.has("spread"):
			layer.params.spread = 0.0
		var obj := {"label": "test", "visible": true, "projector": outline, "layers": [layer]}
		renderer.show_time = 2.3
		renderer.rebuild([obj] as Array[Dictionary])
		for i in 4:
			await process_frame
		var img := renderer.grab_image()
		var lit := _mean_in(img, outline)
		var spill := _max(img, outside)
		print("%-16s inside %.3f  outside max %.3f" % [e.id, lit, spill])
		check(img != null and img.get_size() == SIZE, e.id + ": no frame")
		check(lit > 0.01, e.id + ": nothing drawn inside the object (shader error?)")
		check(spill < 0.01, e.id + ": drew outside the object")

	# Brighten raises the level inside the object, outside stays black; muted layers draw nothing.
	var light := EffectCatalog.new_layer("spotlight")
	var obj := {"label": "test", "visible": true, "projector": outline, "layers": [light]}
	renderer.rebuild([obj] as Array[Dictionary])
	for i in 3:
		await process_frame
	var on := _mean(renderer.grab_image(), [inside])
	light.params.brightness = 0.3
	renderer.apply_layer(light)
	for i in 3:
		await process_frame
	var dim := _mean(renderer.grab_image(), [inside])
	light.muted = true
	renderer.rebuild([obj] as Array[Dictionary])
	for i in 3:
		await process_frame
	var off := _mean(renderer.grab_image(), [inside])
	print("spotlight full %.3f, 0.3 -> %.3f, muted %.3f" % [on, dim, off])
	check(on > 0.9, "spotlight at full should be near white")
	check(absf(dim - 0.3) < 0.08, "live parameter change didn't apply")
	check(off < 0.01, "muted layer still drawn")

	# Frame time with many layers at 1080p.
	renderer.set_projector_size(Vector2i(1920, 1080))
	var big := PackedVector2Array()
	for p in outline:
		big.append(p * 3.0)
	var many: Array[Dictionary] = []
	for e in EffectCatalog.EFFECTS:
		many.append({"label": e.id, "visible": true, "projector": big, "layers": [EffectCatalog.new_layer(e.id)]})
	renderer.playing = true
	renderer.rebuild(many)
	for i in 10:
		await process_frame
	var start := Time.get_ticks_usec()
	var frames := 120
	for i in frames:
		await process_frame
	var fps := frames / ((Time.get_ticks_usec() - start) / 1e6)
	print("12 full-object layers at 1920x1080: %.0f fps" % fps)

	print("EFFECTS TEST ", "PASSED" if failures == 0 else "FAILED (%d)" % failures)
	quit(0 if failures == 0 else 1)


static func _mean(img: Image, rects: Array) -> float:
	if img == null:
		return 0.0
	var s := 0.0
	var n := 0
	for r: Rect2i in rects:
		for y in range(r.position.y, r.end.y, 4):
			for x in range(r.position.x, r.end.x, 4):
				s += img.get_pixel(x, y).get_luminance()
				n += 1
	return s / maxi(n, 1)


## Mean brightness over the pixels inside an outline (edge effects only light its rim).
static func _mean_in(img: Image, outline: PackedVector2Array) -> float:
	if img == null:
		return 0.0
	var s := 0.0
	var n := 0
	for y in range(0, img.get_height(), 3):
		for x in range(0, img.get_width(), 3):
			if Geometry2D.is_point_in_polygon(Vector2(x, y), outline):
				s += img.get_pixel(x, y).get_luminance()
				n += 1
	return s / maxi(n, 1)


static func _max(img: Image, rects: Array) -> float:
	if img == null:
		return 1.0
	var m := 0.0
	for r: Rect2i in rects:
		for y in range(r.position.y, r.end.y, 3):
			for x in range(r.position.x, r.end.x, 3):
				m = maxf(m, img.get_pixel(x, y).get_luminance())
	return m
