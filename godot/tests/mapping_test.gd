## Drives the mapping editor with the simulated camera: calibrate, take a still, find an object
## by description, describe an effect, and check through the camera that the light lands on the
## object. Canned Gemini answers, no network. Needs a GPU (or ANGLE/WARP), so no --headless:
##   godot --path godot --script res://tests/mapping_test.gd
extends SceneTree

# The object: a rectangle in the middle of the projection, in camera pixels (1280 x 720).
const OBJECT := Rect2(500, 250, 300, 200)

var main: Node
var failures := 0


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", what)


func _initialize() -> void:
	main = load("res://main.tscn").instantiate()
	main.calibration_path = "user://test_map_calibration.pmcal"
	main.settings_path = "user://test_map_settings.cfg"
	main.scene_path = "user://test_map_scene.json"
	main.still_path = "user://test_map_still.png"
	main.preview_on_connect_step = false
	for p in [main.scene_path, main.still_path]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	root.add_child(main)
	_run.call_deferred()


func _run() -> void:
	await process_frame
	main.set_camera_source("sim")
	if not main.core.has_calibration():
		await _calibrate()
	check(main.core.has_calibration(), "calibration")
	if failures:
		return _finish()

	main._start_scan_step(true)
	await main._on_capture_still()
	check(main._still != null and FileAccess.file_exists(main.still_path), "still taken and kept")

	main._start_map_step(true)
	check(main.step == main.Step.MAP and main.left_panel.visible, "mapping step shown")
	var editor: MappingEditor = main.editor

	# Find an object by description (canned Gemini answer: the OBJECT rectangle).
	var k := Vector2(1000.0 / 1280.0, 1000.0 / 720.0)
	var lo := OBJECT.position * k
	var hi := OBJECT.end * k
	_answer(JSON.stringify([{"box_2d": [lo.y, lo.x, hi.y, hi.x],
		"mask": [[lo.x, lo.y], [hi.x, lo.y], [hi.x, hi.y], [lo.x, hi.y]], "label": "Cardboard box"}]))
	editor._find_edit.text = "the box in the middle"
	await editor._on_find()
	check(main.scene.objects.size() == 1 and editor.selected.get("label") == "Cardboard box",
		"object found by description: " + main.status_label.text)
	check(sent_text().contains("the box in the middle"), "description sent")
	if failures:
		return _finish()

	# Before any effect the projector shows black on the object.
	await _frames(6)
	var dark := await _camera_levels()

	# Describe the effect (canned answer: a full spotlight).
	_answer(JSON.stringify({"layers": [{"effect": "spotlight", "color": "#ffffff", "speed": 1, "strength": 1,
		"params": [{"name": "brightness", "value": 1.0}, {"name": "softness", "value": 2}]}]}))
	editor._describe_edit.text = "light it up brightly"
	await editor._on_describe()
	var layers: Array = editor.selected.get("layers", [])
	check(layers.size() == 1 and layers[0].effect == "spotlight", "spotlight applied: " + main.status_label.text)
	check(editor.renderer.layer_count() == 1, "one layer rendered")

	editor.show_selection = false
	editor.rebuild()
	await _frames(6)
	var lit := await _camera_levels()
	print("camera sees: object %.3f -> %.3f, around it %.3f -> %.3f" % [dark.inside, lit.inside, dark.around, lit.around])
	check(lit.inside > dark.inside + 0.35, "light should land on the object")
	check(lit.around < dark.around + 0.08, "light should stay off the rest of the scene")
	check(lit.overlap > 0.85, "lit area should match the object, overlap %.2f" % lit.overlap)

	# A drawn shape becomes a second object.
	main.camera_view.tool = CameraView.Tool.POLYGON
	main.camera_view.shape_finished.emit(PackedVector2Array([Vector2(200, 200), Vector2(350, 180), Vector2(380, 400), Vector2(220, 420)]))
	check(main.scene.objects.size() == 2 and editor.selected.label.begins_with("Shape"), "drawn shape added")
	check(main.camera_view.tool == CameraView.Tool.SELECT, "back to select after drawing")

	# Save, change and load a show; autosave writes the scene file.
	editor._show_name.text = "test show"
	editor._on_save_show()
	var saved := "%s/test show.json" % MappingEditor.SHOWS_DIR
	check(FileAccess.file_exists(saved), "show saved")
	main.scene.objects[0].layers.clear()
	editor._show_list.select(_index_of(editor._show_list, "test show"))
	editor._on_load_show()
	check(main.scene.objects.size() == 2 and main.scene.objects[0].layers.size() == 1, "show loaded back")
	await create_timer(MappingEditor.AUTOSAVE_DELAY + 0.5).timeout
	check(FileAccess.get_file_as_string(main.scene_path).contains("spotlight"), "autosaved with the layers")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(saved))

	# Leaving the editor stops it.
	main._show_scan_step()
	check(not main.left_panel.visible and main.camera_view.tool == CameraView.Tool.NONE, "editor closed")
	_finish()


var _sent: Array = []


func sent_text() -> String:
	return JSON.stringify(_sent)


func _answer(text: String) -> void:
	main.scanner.transport = func(request: Dictionary) -> Dictionary:
		_sent.append(request)
		await process_frame
		return {"result": 0, "code": 200, "body": JSON.stringify({"steps": [
			{"type": "model_output", "content": [{"type": "text", "text": text}]}]}).to_utf8_buffer()}


## Brightness the simulated camera sees on the object, around it, and how well the lit area matches it.
func _camera_levels() -> Dictionary:
	main.core.sim_set_projected(main.editor.renderer.grab_image())
	await _frames(4)
	var img: Image = main.core.get_camera_frame()
	var inner := OBJECT.grow(-20)
	var around := OBJECT.grow(80)
	var s_in := 0.0
	var n_in := 0
	var s_out := 0.0
	var n_out := 0
	var lit_in := 0
	var lit_all := 0
	for y in range(int(around.position.y), int(around.end.y), 4):
		for x in range(int(around.position.x), int(around.end.x), 4):
			var v := img.get_pixel(x, y).get_luminance()
			var p := Vector2(x, y)
			if inner.has_point(p):
				s_in += v
				n_in += 1
			elif not OBJECT.grow(15).has_point(p):
				s_out += v
				n_out += 1
			if v > 0.5:
				lit_all += 1
				if OBJECT.grow(6).has_point(p):
					lit_in += 1
	return {"inside": s_in / maxi(n_in, 1), "around": s_out / maxi(n_out, 1),
		"overlap": float(lit_in) / maxi(lit_all, 1)}


func _calibrate() -> void:
	main._on_connect()
	var t := 0.0
	while main.start_button.disabled and t < 5.0:
		await create_timer(0.1).timeout
		t += 0.1
	main.pattern_delay.value = 100
	main._on_start_calibration()
	t = 0.0
	while main.step != main.Step.RESULT and t < 60.0:
		await create_timer(0.25).timeout
		t += 0.25


func _frames(n: int) -> void:
	for i in n:
		await process_frame


static func _index_of(list: OptionButton, text: String) -> int:
	for i in list.item_count:
		if list.get_item_text(i) == text:
			return i
	return -1


func _finish() -> void:
	print("MAPPING TEST ", "PASSED" if failures == 0 else "FAILED (%d)" % failures)
	quit(0 if failures == 0 else 1)
