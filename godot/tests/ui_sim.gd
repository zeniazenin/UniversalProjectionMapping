## Drives the setup wizard end to end with the simulated camera.
## Run: godot --headless --path godot --script res://tests/ui_sim.gd
extends SceneTree

var main: Node


func _init() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()


func _run() -> void:
	await process_frame
	main.camera_source.text = "sim"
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
	_finish(main.step == 3 and info.valid and info.rms_error < 1.5)


func _finish(ok: bool) -> void:
	print("UI SIM PASSED" if ok else "UI SIM FAILED")
	quit(0 if ok else 1)
