## Scene scan without the network: .env parsing, Gemini answers, outlines, saving, and the scan screen.
## Run: godot --headless --path godot --script res://tests/scan_test.gd
extends SceneTree

const SIZE := Vector2i(1280, 720)

var failures := 0
var main: Node
var sent: Array[Dictionary] = []


func _init() -> void:
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		print("FAIL: " + what)


func _run() -> void:
	if not ClassDB.class_exists("ProjectionCore"):
		print("FAIL: ProjectionCore extension not loaded")
		print("SCAN TEST FAILED")
		quit(1)
		return
	_test_env()
	_test_replies()
	_test_parser()
	_test_outlines()
	_test_requests()
	_test_scene_file()
	await _test_screen()
	print("SCAN TEST PASSED" if failures == 0 else "SCAN TEST FAILED (%d)" % failures)
	quit(0 if failures == 0 else 1)


func _canned() -> PackedByteArray:
	return FileAccess.get_file_as_bytes("res://tests/data/scan_response.json")


func _scanner() -> SceneScanner:
	var s := SceneScanner.new()
	s.core = ClassDB.instantiate("ProjectionCore")
	return s


func _bounds(pts: PackedVector2Array) -> Rect2:
	var r := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		r = r.expand(p)
	return r


func _near(r: Rect2, want: Rect2, tolerance := 3.0) -> bool:
	var a := (r.position - want.position).abs()
	var b := (r.end - want.end).abs()
	return maxf(maxf(a.x, a.y), maxf(b.x, b.y)) <= tolerance


func _test_env() -> void:
	var e := Env.parse("\uFEFF# comment\r\nA=one\r\nexport B = \"two # two\"\nC=\nD=three # note\nE='x=y'\nbroken\n=bad\n")
	check(e == {"A": "one", "B": "two # two", "C": "", "D": "three", "E": "x=y"}, ".env parsing gave %s" % e)
	check(Env.candidate_paths()[0].get_base_dir() == ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir(),
		".env should be looked for in the repo root")
	OS.set_environment("PM_TEST_ONLY", "from-os")
	check(Env.get_value("PM_TEST_ONLY", "x") == "from-os", "environment variable fallback")
	check(Env.get_value("PM_TEST_MISSING", "x") == "x", "default value")


func _test_replies() -> void:
	var ok := SceneScanner.read_reply(HTTPRequest.RESULT_SUCCESS, 200, _canned())
	check(ok.ok and not ok.text.contains("not the answer"), "canned reply should give only the model's output")
	var cases := [
		[HTTPRequest.RESULT_TIMEOUT, 0, "", "too long"],
		[HTTPRequest.RESULT_CANT_RESOLVE, 0, "", "internet"],
		[0, 400, '{"error":{"message":"API key not valid."}}', "rejected the API key"],
		[0, 403, '[{"error":{"message":"denied"}}]', "denied"],
		[0, 404, "{}", "GEMINI_VISION_MODEL"],
		[0, 429, "", "limit"],
		[0, 503, "<html>", "trouble"],
		[0, 200, "not json", "can't read"],
		[0, 200, '{"status":"incomplete","steps":[]}', "incomplete"],
		[0, 200, '{"steps":[null,{"type":"model_output","content":null}]}', "empty"],
	]
	for c in cases:
		var r := SceneScanner.read_reply(c[0], c[1], c[2].to_utf8_buffer())
		check(not r.ok and r.error.contains(c[3]), "reply %s %s gave %s" % [c[1], c[2], r])


func _test_parser() -> void:
	var item := '{"box_2d":[0,0,500,500],"label":"a"}'
	for text in ["[%s]" % item, item, '{"boxes":[%s]}' % item, "```json\n[%s]\n```" % item, "Here you go: [%s] Done." % item]:
		var r := SceneScanner.parse_scan(text)
		check(r.ok and r.items.size() == 1 and r.items[0].label == "a", "parser failed on: " + text)
	for text in ["", "sorry", "[]", "[1, null]", '[{"box_2d":[5,5,5,5]}]', '[{"box_2d":["a",1,2,3]}]', "[{\"box_2d\":"]:
		check(not SceneScanner.parse_scan(text).ok, "parser accepted: " + text)


func _test_outlines() -> void:
	var s := _scanner()
	var parsed := SceneScanner.parse_scan(SceneScanner.read_reply(0, 200, _canned()).text)
	check(parsed.ok and parsed.items.size() == 3, "canned answer should have 3 usable objects")
	var table := s.item_outline(parsed.items[0], SIZE)
	check(table.size() == 4 and _near(_bounds(table), Rect2(160, 180, 480, 360)), "table outline %s" % table)
	var frame := s.item_outline(parsed.items[1], SIZE)
	check(frame.size() == 4 and _near(_bounds(frame), Rect2(768, 72, 384, 288)), "frame outline %s" % frame)
	var no_mask := s.item_outline(parsed.items[2], SIZE)
	check(_near(_bounds(no_mask), Rect2(768, 432, 256, 216)), "object without a mask should use its box, got %s" % no_mask)

	# The other mask formats: [y, x] order, box-relative, and a base64 PNG covering the box.
	var box := Rect2(125, 250, 375, 500)
	var want := Rect2(160, 180, 480, 360)
	for mask in [[[250, 125], [250, 500], [750, 500], [750, 125]], [[0, 0], [1000, 0], [1000, 1000], [0, 1000]], [125, 250, 500, 250, 500, 750, 125, 750]]:
		var o := s.item_outline({"label": "", "box": box, "mask": mask}, SIZE)
		check(_near(_bounds(o), want), "mask %s gave %s" % [mask, o])
	var png := Image.create(64, 64, false, Image.FORMAT_L8)
	png.fill_rect(Rect2i(0, 0, 32, 64), Color.WHITE)  # left half of the box
	var encoded := Marshalls.raw_to_base64(png.save_png_to_buffer())
	for text in [encoded, "data:image/png;base64," + encoded]:
		var o := s.item_outline({"label": "", "box": box, "mask": text}, SIZE)
		check(_near(_bounds(o), Rect2(160, 180, 240, 360), 6.0), "PNG mask gave %s" % o)

	# Refine: transparency becomes the outline, anything that doesn't line up is refused.
	var cutout := Image.create(1376, 768, false, Image.FORMAT_RGBA8)
	var k := Vector2(1376, 768) / Vector2(SIZE)
	cutout.fill_rect(Rect2i(Vector2i(Vector2(170, 190) * k), Vector2i(Vector2(460, 340) * k)), Color.BLACK)
	var good := s.cutout_outline(cutout, SIZE, SIZE, table)
	check(good.ok and _near(_bounds(good.outline), Rect2(170, 190, 460, 340), 5.0), "cutout gave %s" % good)
	check(not s.cutout_outline(cutout, SIZE, SIZE, frame).ok, "a cutout of another object should be refused")
	check(not s.cutout_outline(Image.create(1024, 1024, false, Image.FORMAT_RGBA8), SIZE, SIZE, table).ok, "wrong shape should be refused")
	check(not s.cutout_outline(Image.create(1376, 768, false, Image.FORMAT_RGB8), SIZE, SIZE, table).ok, "opaque cutout should be refused")
	s.free()


func _test_requests() -> void:
	var img := Image.create(2000, 1000, false, Image.FORMAT_RGB8)
	var r := SceneScanner.scan_request(img)
	check(r.store == false, "stills must not be stored")
	var jpg := SceneScanner.decode_image(r.input[1].data)
	check(jpg != null and jpg.get_size() == Vector2i(1024, 512), "image should be shrunk to 1024 px")
	check(SceneScanner.ratio_canvas(SIZE) == {"ratio": "16:9", "size": SIZE}, "16:9 needs no padding")
	var canvas := SceneScanner.ratio_canvas(Vector2i(2000, 1000))
	check(canvas.ratio == "16:9" and canvas.size == Vector2i(2000, 1125), "2:1 canvas %s" % canvas)
	var refine := SceneScanner.refine_request(img, "lamp", PackedVector2Array([Vector2(0, 0), Vector2(1000, 0), Vector2(1000, 1000)]), canvas)
	check(refine.store == false and refine.input[1].text.contains("only the lamp") and refine.input[1].text.contains("x=500, y=889"),
		"refine prompt: " + refine.input[1].text)


func _test_scene_file() -> void:
	var path := "user://test_scene_file.json"
	var a := SceneObjects.new()
	a.image_size = SIZE
	a.projector_size = Vector2i(1920, 1080)
	var tri := PackedVector2Array([Vector2(1, 2), Vector2(30.5, 4), Vector2(5, 60)])
	a.add("Déjà \"vu\"", tri, tri)
	a.add("Box", tri, tri)
	a.objects[1].visible = false
	check(a.objects[0].color != a.objects[1].color, "objects should get different colours")
	check(a.save(path) == OK, "save")
	var b := SceneObjects.new()
	check(b.load_file(path) and b.objects.size() == 2, "load")
	check(b.image_size == SIZE and b.projector_size == Vector2i(1920, 1080), "sizes survive saving")
	check(b.objects[0].label == a.objects[0].label and b.objects[0].camera == tri and not b.objects[1].visible, "objects survive saving")
	check(b.objects[0].color.to_html() == a.objects[0].color.to_html(), "colours survive saving")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("{\"version\": 1, \"objects\": 5")
	f.close()
	check(not b.load_file(path) and b.objects.size() == 2, "a damaged file should change nothing")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## The scan screen, from a photo, with canned answers in place of the network.
func _test_screen() -> void:
	var photo := "user://test_photo.png"
	var img := Image.create(SIZE.x, SIZE.y, false, Image.FORMAT_RGB8)
	img.fill(Color(0.3, 0.4, 0.5))
	img.save_png(photo)
	main = load("res://main.tscn").instantiate()
	main.calibration_path = "user://test_none.pmcal"
	main.settings_path = "user://test_settings_scan.cfg"
	main.scene_path = "user://test_scene_ui.json"
	main.still_path = "user://test_still_scan.png"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(main.scene_path))
	main.preview_on_connect_step = false
	main.auto_open_create = false
	DirAccess.remove_absolute(ProjectSettings.globalize_path(main.still_path))
	root.add_child(main)
	await process_frame
	var answer := {"result": 0, "code": 200, "body": _canned()}
	main.scanner.transport = func(request: Dictionary) -> Dictionary:
		sent.append(request)
		await process_frame
		return answer

	main.set_camera_source(ProjectSettings.globalize_path(photo))
	main._on_connect()
	check(main.step == main.Step.CONNECT and main.status_label.text.contains("can't be calibrated"), "an image file should not go to calibration")
	main._on_scan_uncalibrated()
	var editor: MappingEditor = main.editor
	check(main.step == main.Step.MAP and editor.is_open(), "Create not reached: " + main.status_label.text)
	if main.step != main.Step.MAP:
		return
	check(main._still == null and editor._canvas_empty.visible, "with no picture the canvas should say what to do")
	await editor.scan_scene()
	check(main._still != null and not editor._canvas_empty.visible, "picture not taken: " + main.status_label.text)
	check(main.scene.objects.size() == 3 and editor._object_box.get_child_count() == 3, "expected 3 objects: " + main.status_label.text)
	if main.scene.objects.size() != 3:
		return
	var res: Vector2i = main.projector.resolution()
	var k := Vector2(res) / Vector2(SIZE)
	check(_near(_bounds(main.scene.objects[0].projector), Rect2(Vector2(160, 180) * k, Vector2(480, 360) * k), 5.0), "projector outline is off")

	main.scene.objects[0].label = "Desk"
	var row: Control = editor._object_box.get_child(1)
	var buttons := row.find_children("*", "Button", true, false)
	buttons[0].pressed.emit()  # the eye: hide
	check(not main.scene.objects[1].visible, "hide")
	editor.select(main.scene.objects[2])
	editor.delete_selected()
	check(main.scene.objects.size() == 2 and editor._object_box.get_child_count() == 2, "delete")
	editor.undo()
	check(main.scene.objects.size() == 3, "undo brings the object back")
	editor.redo()
	check(main.scene.objects.size() == 2, "redo deletes it again")
	main._save_scene()
	var saved := SceneObjects.new()
	check(saved.load_file(main.scene_path) and saved.objects.size() == 2 and saved.objects[0].label == "Desk", "edits should be saved")

	# An error leaves the objects alone and the editor usable.
	answer = {"result": 0, "code": 503, "body": PackedByteArray()}
	main.scanner.transport = func(_r: Dictionary) -> Dictionary: return answer
	await editor.scan_scene()
	check(main.scene.objects.size() == 2 and main.status_label.text.contains("trouble") and not editor.busy, "error handling: " + main.status_label.text)
	check(sent.size() == 1, "expected one request, got %d" % sent.size())

	# Cancel: the scan stops waiting at once, nothing changes, and the editor works on.
	main.scanner.transport = func(_r: Dictionary) -> Dictionary:
		await create_timer(0.5).timeout
		return {"result": 0, "code": 200, "body": _canned()}
	editor.scan_scene()
	await create_timer(0.1).timeout
	check(editor.busy and editor._task_row.visible, "a running scan shows progress")
	editor.cancel_task()
	check(not editor.busy and main.status_label.text == "Cancelled.", "cancel")
	await create_timer(0.7).timeout
	check(main.scene.objects.size() == 2, "a cancelled scan's answer should be dropped")

	# Leaving Create mid-scan drops the late answer too.
	editor.scan_scene()
	await create_timer(0.1).timeout
	main._show_connect_step()
	await create_timer(0.7).timeout
	check(main.step == main.Step.CONNECT and main.scene.objects.size() == 2 and not editor.busy, "late answer should be ignored")
