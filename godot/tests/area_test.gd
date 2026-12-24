## Create mode works only in the projector's area: the canvas shows it straightened, Gemini
## gets only that picture, outlines are clipped to it, objects outside are hidden (not
## deleted), and without a calibration the whole picture is used.
## Run: godot --headless --path godot --script res://tests/area_test.gd
extends SceneTree

const CAL := "user://areatest_calibration.pmcal"
# Where the simulated camera sees the projector's corners (see ProjectionCore, "sim").
const QUAD := [Vector2(150, 95), Vector2(1150, 70), Vector2(1185, 650), Vector2(105, 620)]

var failures := 0
var main: Node
var _sent: Array = []


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", what)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_round_trip()
	await _test_app()
	if failures == 0:
		print("AREA TEST PASSED")
	else:
		printerr("AREA TEST FAILED (%d)" % failures)
	quit(1 if failures else 0)


## An off-centre, tilted projector: canvas -> camera -> projector and back.
func _test_round_trip() -> void:
	# Projector corners as the camera sees them: shifted right, rotated and foreshortened.
	var cam := PackedVector2Array([Vector2(420, 160), Vector2(1240, 230), Vector2(1180, 700), Vector2(380, 590)])
	var proj := PackedVector2Array([Vector2(0, 0), Vector2(1920, 0), Vector2(1920, 1080), Vector2(0, 1080)])
	var h := _homography(cam, proj)  # camera -> projector
	var a := ProjectableArea.create(h, Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(1280, 720))
	check(a != null, "area from a tilted calibration")
	if a == null:
		return
	check(absf(float(a.view_size.x) / a.view_size.y - 16.0 / 9.0) < 0.01, "canvas has the projector's shape: %s" % a.view_size)
	for i in 4:
		var v := a.view_point(cam[i])
		var want := proj[i] * Vector2(a.view_size) / Vector2(1920, 1080)
		check(v.distance_to(want) < 0.5, "camera corner %d lands on canvas corner (%s vs %s)" % [i, v, want])
	for q in [Vector2(10, 10), Vector2(500, 300), Vector2(900, 50)]:
		var back := a.view_point(a.camera_point(q))
		check(back.distance_to(q) < 0.01, "canvas -> camera -> canvas round trip at %s" % q)
		var p := ProjectableArea.apply(h, a.camera_point(q))
		check(p.distance_to(q * Vector2(1920, 1080) / Vector2(a.view_size)) < 0.5, "canvas -> camera -> projector at %s" % q)
	# Something in front of the wall catches light lower in the picture than the wall would:
	# the lit region reaches below the projector's rectangle, and the area follows it.
	var lit := PackedVector2Array([cam[0], cam[1], cam[2], Vector2(900, 690), Vector2(560, 690), cam[3]])
	var b := ProjectableArea.create(h, Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(1280, 720), lit)
	check(b.view_size.y > a.view_size.y and b.view_size.x == a.view_size.x, "canvas grows to show the lit table: %s vs %s" % [b.view_size, a.view_size])
	check(b.projector_rect.size.is_equal_approx(Vector2(a.view_size)) and b.projector_rect.position == Vector2.ZERO, "projector rectangle kept: %s" % b.projector_rect)
	check(b.contains(PackedVector2Array([Vector2(700, 680)])), "the lit table is in the area")
	check(not b.contains(PackedVector2Array([Vector2(1250, 700)])), "unlit floor isn't")
	for i in 4:
		check(b.view_point(cam[i]).distance_to(proj[i] * Vector2(b.projector_rect.size) / Vector2(1920, 1080)) < 0.5, "wall corner %d still on the projector's corner" % i)

	# The view: drawing can't leave the area.
	var view := CameraView.new()
	view.size = Vector2(1600, 900)
	var img := Image.create(a.view_size.x, a.view_size.y, false, Image.FORMAT_RGB8)
	view.set_frame(img)
	view.warp = a.to_view
	view.unwarp = a.to_camera
	var inside := Vector2(800, 400)
	check(view._to_image(view._to_view(inside)).distance_to(inside) < 0.05, "view round trip")
	var far := view._to_image(Vector2(-500, -500))
	check(Geometry2D.is_point_in_polygon(far, a.polygon) or _near_polygon(far, a.polygon), "a click outside the canvas stays in the area: %s" % far)
	view.free()
	# Clipping: a shape across the edge is cut to the area, a sliver is dropped.
	var across := PackedVector2Array([Vector2(300, 300), Vector2(700, 300), Vector2(700, 500), Vector2(300, 500)])
	var cut := a.clip(across)
	check(cut.size() >= 3 and a.contains(_shrink(cut)), "a shape crossing the edge is clipped to the area")
	var sliver := PackedVector2Array([Vector2(370, 300), Vector2(392, 300), Vector2(392, 330), Vector2(370, 330)])
	check(a.clip(sliver).is_empty(), "a sliver inside the edge is dropped")
	var outside := PackedVector2Array([Vector2(10, 10), Vector2(100, 10), Vector2(100, 100), Vector2(10, 100)])
	check(a.clip(outside).is_empty(), "a shape outside is dropped")


func _test_app() -> void:
	var core = ClassDB.instantiate("ProjectionCore")
	if not _make_calibration(core, CAL):
		check(false, "making a simulated calibration")
		return
	main = load("res://main.tscn").instantiate()
	main.calibration_path = CAL
	main.settings_path = "user://areatest_settings.cfg"
	main.scene_path = "user://areatest_scene.json"
	main.still_path = "user://areatest_still.png"
	main.preview_on_connect_step = false
	main.auto_open_create = false
	DirAccess.remove_absolute(ProjectSettings.globalize_path(main.scene_path))
	root.add_child(main)
	await process_frame
	main.set_camera_source("sim")
	main.core.load_calibration(CAL)

	# A still with a red marker outside the projector's area and a green one inside.
	var still := Image.create(1280, 720, false, Image.FORMAT_RGB8)
	still.fill(Color(0.4, 0.4, 0.4))
	still.fill_rect(Rect2i(10, 10, 90, 60), Color.RED)          # outside the quad
	still.fill_rect(Rect2i(1190, 660, 80, 50), Color.RED)       # outside, other corner
	still.fill_rect(Rect2i(600, 330, 80, 60), Color.GREEN)      # inside
	main._still = still

	# An old scene: one object inside, one across the edge, one outside.
	var inside := PackedVector2Array([Vector2(500, 300), Vector2(700, 300), Vector2(700, 450), Vector2(500, 450)])
	var across := PackedVector2Array([Vector2(40, 200), Vector2(400, 200), Vector2(400, 400), Vector2(40, 400)])
	var away := PackedVector2Array([Vector2(5, 5), Vector2(120, 5), Vector2(120, 80), Vector2(5, 80)])
	main.scene.image_size = Vector2i(1280, 720)
	main.scene.add("Inside", inside, PackedVector2Array())
	main.scene.add("Across", across, PackedVector2Array())
	main.scene.add("Away", away, PackedVector2Array())
	main.scene.objects[2].layers = [EffectCatalog.new_layer("spotlight")]
	main._save_scene()
	main.scene.objects.clear()
	main._start_map_step(true)
	await process_frame
	var editor: MappingEditor = main.editor
	var objs: Array = main.scene.objects
	check(main.area != null, "calibrated: Create works in the projector's area")
	check(objs.size() == 3, "old scene loaded with all its objects")
	if objs.size() != 3 or main.area == null:
		return
	check(not objs[0].has("clip") and not objs[0].get("outside", false), "inside object unchanged")
	check(objs[1].has("clip") and main.area.contains(_shrink(objs[1].clip)), "object across the edge clipped")
	check(objs[1].camera == across, "its stored outline is kept")
	check(objs[2].get("outside", false), "object outside the area hidden")
	check(objs[2].camera == away and objs[2].layers.size() == 1, "hidden object keeps its outline and effects")
	check(main.status_label.text.contains("outside the projector's area"), "says objects are hidden: " + main.status_label.text)
	var rows := 0
	for c in editor._object_box.get_children():
		if c is PanelContainer:
			rows += 1
	check(rows == 2, "the list shows the 2 objects in the area (got %d rows)" % rows)
	main._save_scene()
	var reloaded := SceneObjects.new()
	check(reloaded.load_file(main.scene_path) and reloaded.objects.size() == 3 and reloaded.objects[2].camera == away,
		"saving keeps the hidden object")

	# The canvas is the straightened area: the projector's shape, no red.
	var view: CameraView = main.camera_view
	check(view.warp.size() == 9 and absf(view.image_size().x / view.image_size().y - 16.0 / 9.0) < 0.01, "canvas straightened to the projector's shape")

	# What Gemini gets: the area only. Ask to find something and inspect the request itself.
	main.scanner.transport = func(request: Dictionary) -> Dictionary:
		_sent.append(request)
		var text := JSON.stringify({"target": {"kind": "find", "name": "green box"}, "summary": "find it", "layers": []})
		if _has_image(request):
			# The green box, in the picture Gemini was given (0-1000).
			text = JSON.stringify([{"box_2d": [400, 400, 600, 600], "mask": [[400, 400], [600, 400], [600, 600], [400, 600]], "label": "Green box"}])
		return {"result": 0, "code": 200, "body": JSON.stringify({"steps": [
			{"type": "model_output", "content": [{"type": "text", "text": text}]}]}).to_utf8_buffer()}
	editor._prompt.text = "find the green box"
	await editor.submit_prompt()
	var img_req: Dictionary = {}
	for r in _sent:
		if _has_image(r):
			img_req = r
	check(not img_req.is_empty(), "an image was sent")
	if not img_req.is_empty():
		var sent := _sent_image(img_req)
		var red := 0
		var green := 0
		for y in range(0, sent.get_height(), 2):
			for x in range(0, sent.get_width(), 2):
				var c := sent.get_pixel(x, y)
				if c.r > 0.6 and c.g < 0.3 and c.b < 0.3:
					red += 1
				if c.g > 0.6 and c.r < 0.3:
					green += 1
		print("sent %s: red px %d, green px %d" % [sent.get_size(), red, green])
		check(red == 0, "nothing outside the area is sent (red marker pixels: %d)" % red)
		check(green > 50, "the area itself is sent")
		check(absf(float(sent.get_width()) / sent.get_height() - 16.0 / 9.0) < 0.02, "sent picture has the projector's shape")
	var found: Dictionary = objs[-1] if objs.size() == 4 else {}
	check(found.get("label", "") == "Green box", "object found from the cropped picture: " + main.status_label.text)
	if not found.is_empty():
		# Its outline maps back into camera pixels inside the area, and to the projector's middle.
		check(main.area.contains(found.camera), "found outline lies in the area (camera px)")
		var c := Vector2.ZERO
		for p in found.projector:
			c += p
		c /= found.projector.size()
		check(c.distance_to(Vector2(960, 540)) < 30, "found object maps to the projector's middle: %s" % c)

	# No calibration: the whole picture, and a note that calibrating limits it.
	main._start_map_step(false)
	await process_frame
	check(main.area == null and view.warp.is_empty(), "uncalibrated: no crop")
	check(main.gemini_image() == main._still, "uncalibrated: the whole still goes to Gemini")
	check(main.status_label.text.contains("limits the picture to the projector's area"), "says calibrating would crop: " + main.status_label.text)
	var files := [CAL, main.settings_path, main.scene_path, main.still_path]
	main.queue_free()
	await process_frame
	for f in files:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(f))


# ---------------------------------------------------------------- helpers

func _has_image(request: Dictionary) -> bool:
	for part in request.get("input", []):
		if part is Dictionary and part.get("type") == "image":
			return true
	return false


func _sent_image(request: Dictionary) -> Image:
	for part in request.input:
		if part is Dictionary and part.get("type") == "image":
			var img := Image.new()
			img.load_jpg_from_buffer(Marshalls.base64_to_raw(part.data))
			return img
	return null


func _make_calibration(core, path: String) -> bool:
	core.open_camera("sim", 1280, 720)
	core.calibration_begin(1920, 1080)
	for i in core.calibration_pattern_count():
		core.sim_set_projected(core.calibration_pattern(i))
		if not core.calibration_capture(0):
			return false
	var r: Dictionary = core.calibration_solve()
	core.close_camera()
	return r.ok and core.save_calibration(path)


## Homography mapping 4 points to 4 points (row-major 3x3), by solving the 8x8 system.
func _homography(src: PackedVector2Array, dst: PackedVector2Array) -> PackedFloat64Array:
	var m := []
	var b := []
	for i in 4:
		var x := src[i].x; var y := src[i].y; var u := dst[i].x; var v := dst[i].y
		m.append([x, y, 1, 0, 0, 0, -u * x, -u * y]); b.append(u)
		m.append([0, 0, 0, x, y, 1, -v * x, -v * y]); b.append(v)
	for col in 8:  # Gauss-Jordan with partial pivoting
		var piv := col
		for r in range(col + 1, 8):
			if absf(m[r][col]) > absf(m[piv][col]):
				piv = r
		var t = m[col]; m[col] = m[piv]; m[piv] = t
		t = b[col]; b[col] = b[piv]; b[piv] = t
		for r in 8:
			if r == col:
				continue
			var f: float = m[r][col] / m[col][col]
			for k in range(col, 8):
				m[r][k] -= f * m[col][k]
			b[r] -= f * b[col]
	var h := PackedFloat64Array()
	for i in 8:
		h.append(b[i] / m[i][i])
	h.append(1.0)
	return h


## A polygon pulled 1 px towards its centre, so points on the boundary count as inside.
func _shrink(p: PackedVector2Array) -> PackedVector2Array:
	var c := Vector2.ZERO
	for q in p:
		c += q
	c /= p.size()
	var out := PackedVector2Array()
	for q in p:
		out.append(q + (c - q).normalized() * 1.0)
	return out


func _near_polygon(p: Vector2, poly: PackedVector2Array) -> bool:
	for i in poly.size():
		if Geometry2D.get_closest_point_to_segment(p, poly[i], poly[(i + 1) % poly.size()]).distance_to(p) < 1.0:
			return true
	return false
