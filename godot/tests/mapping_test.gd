## Drives Create mode with the simulated camera: calibrate, take a picture, find an object and
## give it an effect from one sentence, check through the camera that the light lands on the
## object, then draw, select, apply from the gallery, lock, undo, save and load. Canned Gemini
## answers, no network. Needs a GPU (or ANGLE/Mesa), so no --headless:
##   godot --path godot --script res://tests/mapping_test.gd
extends SceneTree

# The object: a rectangle in the middle of the projection, in camera pixels (1280 x 720).
const OBJECT := Rect2(500, 250, 300, 200)

var main: Node
var editor: MappingEditor
var view: CameraView
var failures := 0
var _sent: Array = []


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
	main.auto_open_create = false
	for p in [main.scene_path, main.still_path, "user://shows/test show.json"]:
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
	editor = main.editor
	view = main.camera_view

	main.set_mode("create")
	check(main.step == main.Step.MAP and editor.root.visible and not main.setup_root.visible, "Create mode shown")
	check(editor._canvas_empty.visible, "no picture yet: the canvas should say what to do")
	check(await editor.take_picture(), "picture taken: " + main.status_label.text)
	check(not editor._canvas_empty.visible and FileAccess.file_exists(main.still_path), "picture shown and kept")
	await _frames(6)
	var dark := await _camera_levels()

	# One sentence finds the object and gives it an effect.
	_answer_with(func(request: Dictionary) -> String:
		if _has_image(request):
			var k := Vector2(1000.0 / 1280.0, 1000.0 / 720.0)
			var lo := OBJECT.position * k
			var hi := OBJECT.end * k
			return JSON.stringify([{"box_2d": [lo.y, lo.x, hi.y, hi.x],
				"mask": [[lo.x, lo.y], [hi.x, lo.y], [hi.x, hi.y], [lo.x, hi.y]], "label": "Cardboard box"}])
		return JSON.stringify({"target": {"kind": "find", "name": "the box in the middle"}, "summary": "Find the box, light it up",
			"layers": [{"effect": "spotlight", "color": "#ffffff", "speed": 1, "strength": 1,
				"params": [{"name": "brightness", "value": 1.0}, {"name": "softness", "value": 2}]}]}))
	editor._prompt.text = "light up the box in the middle"
	await editor.submit_prompt()
	check(main.scene.objects.size() == 1 and editor.selected.get("label") == "Cardboard box", "object found: " + main.status_label.text)
	check(editor.selected.get("layers", []).size() == 1 and editor.selected.layers[0].effect == "spotlight", "effect applied")
	check(main.status_label.text.begins_with("Understood: Find the box"), "says what it understood: " + main.status_label.text)
	check(_sent.size() == 2 and not _has_image(_sent[0]) and _has_image(_sent[1]), "text first, picture only to find")
	check(editor.right_view == MappingEditor.Right.SETTINGS, "the new effect's settings are shown")
	if failures:
		return _finish()

	await _frames(6)
	var lit := await _camera_levels()
	print("camera sees: object %.3f -> %.3f, around it %.3f -> %.3f, overlap %.2f" % [dark.inside, lit.inside, dark.around, lit.around, lit.overlap])
	check(lit.inside > dark.inside + 0.35, "light should land on the object")
	check(lit.around < dark.around + 0.08, "light should stay off the rest of the scene")
	check(lit.overlap > 0.85, "lit area should match the object, overlap %.2f" % lit.overlap)

	# Draw a second object with the mouse: corners, one snapped to the box's corner.
	editor.start_drawing(CameraView.Tool.POLYGON)
	var corner: Vector2 = _nearest(main.scene.objects[0].camera, OBJECT.position)
	var pts := [Vector2(200, 200), Vector2(420, 190), corner + Vector2(3, 2), Vector2(220, 420)]
	for p in pts:
		await _click(p)
	check(view.draft.size() == 4 and view.draft[2] == corner, "third corner should snap to the box's corner")
	await _move(Vector2(300, 300))
	check(view.hint_text().contains("first corner"), "hint says how to finish: " + view.hint_text())
	await _click(pts[0])  # click the first corner: closes the shape
	check(main.scene.objects.size() == 2 and editor.selected.get("label", "").begins_with("Shape"), "drawn shape added")
	check(view.tool == CameraView.Tool.SELECT and editor.right_view == MappingEditor.Right.GALLERY, "then the gallery is offered")

	# Two clicks from a scanned object to a visible effect: the object, then an effect card.
	await _click(Vector2(10, 10))  # empty canvas: nothing selected
	check(editor.selected.is_empty(), "click on empty canvas clears the selection")
	await _move(OBJECT.get_center())
	check(view.hovered == 0, "hovering the canvas marks the object")
	await _click(OBJECT.get_center())  # click 1
	check(editor.selected.get("label") == "Cardboard box", "click selects the smallest object under the mouse")
	editor.right_view = MappingEditor.Right.GALLERY
	editor._refresh_right()
	var fire := _card("fire")
	var before: int = editor.canvas_renderer.layer_count()
	fire.mouse_entered.emit()
	check(editor.canvas_renderer.layer_count() == before + 1 and editor.renderer.layer_count() == 1, "hover previews on the canvas only")
	fire.mouse_exited.emit()
	check(editor.canvas_renderer.layer_count() == before, "preview ends when the mouse leaves")
	fire.pressed.emit()  # click 2
	check(editor.selected.layers.size() == 2 and editor.renderer.layer_count() == 2, "click applies to the projector")
	print("clicks from a scanned object to a visible effect: 2")

	# Undo and redo, by key.
	editor.delete_selected_layer()
	check(editor.selected.layers.size() == 1, "delete effect")
	editor.handle_key(_key(KEY_Z, true))
	check(main.scene.objects[0].layers.size() == 2 and editor.renderer.layer_count() == 2, "Ctrl+Z restores it")
	editor.handle_key(_key(KEY_Y, true))
	check(main.scene.objects[0].layers.size() == 1, "Ctrl+Y removes it again")
	editor.undo()

	# Lock: outlines can't be drawn, adjusted or deleted; effects still can.
	editor.select(main.scene.objects[0])
	editor.handle_key(_key(KEY_L))
	check(editor.locked and editor._lock_button.button_pressed, "L locks")
	editor.start_drawing(CameraView.Tool.POLYGON)
	editor.delete_selected()
	editor.edit_shape()
	check(view.tool == CameraView.Tool.SELECT and main.scene.objects.size() == 2, "locked outlines stay put")
	editor.apply_effect("glitch")
	check(editor.selected.layers.size() == 3, "effects can still change while locked")
	editor.set_locked(false)

	# Blackout and pause show in the status bar.
	editor.handle_key(_key(KEY_B))
	check(editor.blackout and editor._output_label.text.contains("Blacked out") or main.output_status().ok == false,
		"B blacks out: " + editor._output_label.text)
	editor.handle_key(_key(KEY_B))
	editor.handle_key(_key(KEY_SPACE))
	check(not editor.renderer.playing, "Space pauses")
	editor.handle_key(_key(KEY_SPACE))

	# Shows: save, change, open again; autosave writes the working scene.
	check(editor.save_show("test show"), "show saved")
	main.scene.objects[0].layers.clear()
	check(editor.load_show("test show") and main.scene.objects[0].layers.size() == 3, "show opened")
	check(main.settings.get_value("create", "show", "") == "test show", "last show remembered")
	editor._autosave.start()
	await create_timer(MappingEditor.AUTOSAVE_DELAY + 0.5).timeout
	check(FileAccess.get_file_as_string(main.scene_path).contains("glitch"), "autosaved with the layers")
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://shows/test show.json"))

	main.set_mode("setup")
	check(not editor.is_open() and main.setup_root.visible and view.tool == CameraView.Tool.NONE, "Setup closes the editor")
	_finish()


func _answer_with(make: Callable) -> void:
	main.scanner.transport = func(request: Dictionary) -> Dictionary:
		_sent.append(request)
		await process_frame
		return {"result": 0, "code": 200, "body": JSON.stringify({"steps": [
			{"type": "model_output", "content": [{"type": "text", "text": make.call(request)}]}]}).to_utf8_buffer()}


static func _has_image(request: Dictionary) -> bool:
	for part in request.input:
		if part.type == "image":
			return true
	return false


func _card(id: String) -> Button:
	for c in editor._gallery_cards:
		if c.id == id:
			return c.card
	return null


static func _nearest(points: PackedVector2Array, to: Vector2) -> Vector2:
	var best := points[0]
	for p in points:
		if p.distance_to(to) < best.distance_to(to):
			best = p
	return best


func _move(image_pos: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = view._to_view(image_pos)
	view._gui_input(e)
	await process_frame


func _click(image_pos: Vector2) -> void:
	await _move(image_pos)
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = pressed
		e.position = view._to_view(image_pos)
		view._gui_input(e)
	await process_frame


static func _key(code: Key, ctrl := false) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	e.ctrl_pressed = ctrl
	return e


## Brightness the simulated camera sees on the object, around it, and how well the lit area matches it.
func _camera_levels() -> Dictionary:
	main.core.sim_set_projected(editor.renderer.grab_image())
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


func _finish() -> void:
	print("MAPPING TEST ", "PASSED" if failures == 0 else "FAILED (%d)" % failures)
	quit(0 if failures == 0 else 1)
