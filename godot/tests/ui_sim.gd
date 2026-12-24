## Drives the setup wizard end to end with the simulated camera.
## Run: godot --headless --path godot --script res://tests/ui_sim.gd
extends SceneTree

var main: Node


func _init() -> void:
	main = load("res://main.tscn").instantiate()
	main.calibration_path = "user://test_calibration.pmcal"
	main.settings_path = "user://test_settings.cfg"
	main.scene_path = "user://test_scene.json"
	main.still_path = "user://test_still.png"
	main.preview_on_connect_step = false
	main.auto_open_create = false
	root.add_child(main)
	_run.call_deferred()


func _run() -> void:
	await process_frame
	main.set_camera_source("sim")
	main._on_connect()
	print("after connect: step=%d status='%s'" % [main.step, main.status_label.text])
	if main.step != 1:
		_finish(false)
		return
	# Wait for placement analysis to report ready.
	var t := 0.0
	while main.start_button.disabled and t < 5.0:
		await create_timer(0.1).timeout
		t += 0.1
	print("placement ready after %.1fs: '%s'" % [t, main.hint_text.text])
	if main.start_button.disabled:
		_finish(false)
		return
	main.pattern_delay.value = 100
	main._on_start_calibration()
	t = 0.0
	while main.step != 3 and t < 60.0:
		await create_timer(0.25).timeout
		t += 0.25
	print("result step reached=%s after %.1fs, status='%s'" % [main.step == 3, t, main.status_label.text])
	var info: Dictionary = main.core.calibration_info()
	print("calibration info %s" % info)
	var ok: bool = main.step == 3 and info.valid and info.rms_error < 1.5
	_finish(ok and await _scan())


## Scan with the fresh calibration: an object seen at the projection's corners in the camera
## (known for the simulated camera) has to come out at the projector's corners.
func _scan() -> bool:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(main.scene_path))
	var quad := [[150, 95], [1150, 70], [1185, 650], [105, 620]].map(
		func(p): return [p[0] * 1000.0 / 1280.0, p[1] * 1000.0 / 720.0])
	var answer := JSON.stringify([{"box_2d": [97, 82, 903, 926], "mask": quad, "label": "Wall"}])
	main.scanner.transport = func(_r: Dictionary) -> Dictionary:
		return {"result": 0, "code": 200, "body": JSON.stringify({"steps": [
			{"type": "model_output", "content": [{"type": "text", "text": answer}]}]}).to_utf8_buffer()}
	main._start_map_step(true)
	await main.editor.scan_scene()
	print("scan: step=%d objects=%d status='%s'" % [main.step, main.scene.objects.size(), main.status_label.text])
	if main.step != main.Step.MAP or main.scene.objects.size() != 1:
		return false
	var worst := 0.0
	for corner in [Vector2(0, 0), Vector2(1920, 0), Vector2(1920, 1080), Vector2(0, 1080)]:
		var nearest := INF
		for p: Vector2 in main.scene.objects[0].projector:
			nearest = minf(nearest, p.distance_to(corner))
		worst = maxf(worst, nearest)
	print("wall corners are within %.1f projector px" % worst)
	return worst < 8.0


func _finish(ok: bool) -> void:
	print("UI SIM PASSED" if ok else "UI SIM FAILED")
	quit(0 if ok else 1)
