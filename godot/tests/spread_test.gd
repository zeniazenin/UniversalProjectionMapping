## Effects that spread leave their object; nothing else does, and nothing passes the
## projectable area or paints a box over a neighbour. Needs a GPU (no --headless).
## Run: godot --path godot --script res://tests/spread_test.gd
extends SceneTree

const SIZE := Vector2i(960, 540)
var failures := 0
var r: MappingRenderer
var vase := PackedVector2Array()


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", what)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		print("SPREAD TEST SKIPPED (needs a GPU)")
		quit(0)
		return
	for k in 40:
		var a := TAU * k / 40.0
		vase.append(Vector2(480 + cos(a) * (55.0 + 15.0 * sin(a * 2.0 + 1.0)), 330 + sin(a) * 60.0))
	r = MappingRenderer.new()
	r.core = ClassDB.instantiate("ProjectionCore")
	r.playing = false
	r.show_time = 2.0
	root.add_child(r)
	r.set_projector_size(SIZE)
	r.set_scene_image(null)

	# Fire at its default spread: flames above the vase, none below or far to the sides.
	var fire := EffectCatalog.new_layer("fire")
	var img := await _render([{"projector": vase, "layers": [fire]}])
	var above := _lit(img, Rect2i(420, 200, 120, 68))  # above the vase (top at y 270)
	var below := _lit(img, Rect2i(400, 400, 160, 80))  # under it (bottom at y 390)
	print("fire default spread: lit above %d px, below %d px, outside %d px" % [above, below, _lit_outside(img, vase, 3.0)])
	check(above > 300, "flames rise above the object (%d px lit)" % above)
	check(below == 0, "no flames below the object (%d)" % below)
	check(_lit_outside(img, vase, 3.0) > 600, "light outside the outline")

	# Spread 0: stays inside.
	fire.params.spread = 0.0
	img = await _render([{"projector": vase, "layers": [fire]}])
	check(_lit_outside(img, vase, 2.5) < 40, "spread 0 stays inside (%d px outside)" % _lit_outside(img, vase, 2.5))

	# The same live, without a rebuild: the slider just changes a uniform.
	fire.params.spread = 0.9
	r.apply_layer(fire)
	img = await _grab()
	var high := _lit(img, Rect2i(380, 100, 200, 168))
	var before := _lit(await _render_again(0.5, fire), Rect2i(380, 100, 200, 168))
	print("lit above the vase: spread 0.5 %d px, 0.9 %d px" % [before, high])
	check(high > before * 1.3, "raising spread live sends flames higher (%d -> %d px)" % [before, high])

	# Effects that don't spread stay inside, also when asked to.
	for id in ["spotlight", "fill_pulse", "wipe_reveal", "glitch"]:
		var l := EffectCatalog.new_layer(id)
		l.params["spread"] = 1.0
		img = await _render([{"projector": vase, "layers": [l]}])
		check(_lit_outside(img, vase, 2.5) < 40, "%s stays inside (%d px outside)" % [id, _lit_outside(img, vase, 2.5)])

	# Every spreading effect at full spread: no hard box edge where its quad ends.
	for id in EffectCatalog.ids():
		if not EffectCatalog.spreads(id):
			continue
		var l := EffectCatalog.new_layer(id)
		l.params.spread = 1.0
		r.set_show_picture(false)
		img = await _render([{"projector": vase, "layers": [l]}])
		var edge := _quad_edge_light(img)
		check(edge < 0.02, "%s: no box edge (max %.3f on the quad's border)" % [id, edge])

	# The projectable area: nothing beyond it, softly faded at its edge.
	var l2 := EffectCatalog.new_layer("fire")
	l2.params.spread = 1.0
	r.set_area(PackedVector2Array([Vector2(0, 230), Vector2(SIZE.x, 230), Vector2(SIZE), Vector2(0, SIZE.y)]))
	img = await _render([{"projector": vase, "layers": [l2]}])
	check(_lit(img, Rect2i(0, 0, SIZE.x, 228)) == 0, "nothing above the projectable area (%d px)" % _lit(img, Rect2i(0, 0, SIZE.x, 228)))
	r.set_area(PackedVector2Array())

	# Muted and hidden layers add nothing.
	l2.muted = true
	img = await _render([{"projector": vase, "layers": [l2]}])
	check(_lit(img, Rect2i(Vector2i.ZERO, SIZE)) == 0, "muted fire draws nothing")
	l2.muted = false
	img = await _render([{"projector": vase, "layers": [l2], "visible": false}])
	check(_lit(img, Rect2i(Vector2i.ZERO, SIZE)) == 0, "hidden object draws nothing")

	# A neighbour next to a spreading picture effect keeps its own light (no black box over it).
	var box := PackedVector2Array([Vector2(570, 250), Vector2(670, 250), Vector2(670, 410), Vector2(570, 410)])
	var spot := EffectCatalog.new_layer("spotlight")
	spot.params.softness = 0.0
	var zoom := EffectCatalog.new_layer("smoke_dissolve")
	zoom.params.spread = 1.0
	var alone := await _render([{"projector": box, "layers": [spot]}])
	var both := await _render([{"projector": box, "layers": [spot]}, {"projector": vase, "layers": [zoom]}])
	var c1 := alone.get_pixel(650, 390).get_luminance()
	var c2 := both.get_pixel(650, 390).get_luminance()
	check(absf(c1 - c2) < 0.05, "neighbour unchanged by the spreading layer drawn after it (%.2f vs %.2f)" % [c1, c2])

	# Frame rate: 8 spreading effects at 1080p.
	r.set_projector_size(Vector2i(1920, 1080))
	r.playing = true
	var objs: Array[Dictionary] = []
	var n := 0
	for id in EffectCatalog.ids():
		if not EffectCatalog.spreads(id):
			continue
		var shape := PackedVector2Array()
		var c := Vector2(240 + (n % 4) * 480, 300 + (n / 4) * 500)
		for k in 24:
			var a := TAU * k / 24.0
			shape.append(c + Vector2(cos(a) * 150, sin(a) * 120))
		objs.append({"projector": shape, "layers": [EffectCatalog.new_layer(id)]})
		n += 1
	r.rebuild(objs)
	await create_timer(1.0).timeout
	var start := Time.get_ticks_usec()
	var frames := Engine.get_process_frames()
	await create_timer(3.0).timeout
	var fps := (Engine.get_process_frames() - frames) / ((Time.get_ticks_usec() - start) / 1e6)
	print("FPS with %d spreading effects at 1920x1080: %.1f" % [n, fps])
	# A software renderer (CI's llvmpipe) says nothing about a real GPU; report, don't judge.
	var adapter := RenderingServer.get_video_adapter_name().to_lower()
	if adapter.contains("llvmpipe") or adapter.contains("software"):
		print("(software renderer %s: frame rate not checked)" % adapter)
	else:
		check(fps > 50.0, "frame rate %.1f" % fps)

	if failures == 0:
		print("SPREAD TEST PASSED")
	else:
		printerr("SPREAD TEST FAILED (%d)" % failures)
	quit(1 if failures else 0)


func _render(objects: Array) -> Image:
	var objs: Array[Dictionary] = []
	for o in objects:
		var d: Dictionary = o
		d.merge({"visible": true}, false)
		objs.append(d)
	r.rebuild(objs)
	return await _grab()


func _render_again(value: float, layer: Dictionary) -> Image:
	layer.params.spread = value
	r.apply_layer(layer)
	return await _grab()


func _grab() -> Image:
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var img := r.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	return img


func _lit(img: Image, rect: Rect2i) -> int:
	var n := 0
	rect = rect.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	for y in range(rect.position.y, rect.end.y, 2):
		for x in range(rect.position.x, rect.end.x, 2):
			if img.get_pixel(x, y).get_luminance() > 0.06:
				n += 1
	return n


## Lit pixels further than `margin` from the outline, outside it.
func _lit_outside(img: Image, outline: PackedVector2Array, margin: float) -> int:
	var n := 0
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			var p := Vector2(x, y)
			if img.get_pixel(x, y).get_luminance() <= 0.06 or Geometry2D.is_point_in_polygon(p, outline):
				continue
			var near := false
			for i in outline.size():
				if Geometry2D.get_closest_point_to_segment(p, outline[i], outline[(i + 1) % outline.size()]).distance_to(p) < margin:
					near = true
					break
			if not near:
				n += 1
	return n


## Brightest pixel along the border of the vase's spread quad.
func _quad_edge_light(img: Image) -> float:
	var box := Rect2(vase[0], Vector2.ZERO)
	for p in vase:
		box = box.expand(p)
	var m := ceilf(maxf(box.size.x, box.size.y) * MappingRenderer.SPREAD_QUAD) + 2
	var full := Rect2i(box.grow(m))
	var q := full.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var best := 0.0
	# Only the quad's own sides that lie in the picture (the others are cut by its edge).
	var rows := []
	if full.position.y >= 0:
		rows.append(q.position.y + 1)
	if full.end.y <= img.get_height():
		rows.append(q.end.y - 2)
	var cols := []
	if full.position.x >= 0:
		cols.append(q.position.x + 1)
	if full.end.x <= img.get_width():
		cols.append(q.end.x - 2)
	for x in range(q.position.x, q.end.x):
		for y in rows:
			best = maxf(best, img.get_pixel(x, y).get_luminance())
	for y in range(q.position.y, q.end.y):
		for x in cols:
			best = maxf(best, img.get_pixel(x, y).get_luminance())
	return best
