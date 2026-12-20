## Headless end-to-end check of the extension with the simulated camera.
## Run: godot --headless --path godot --script res://tests/e2e_sim.gd
extends SceneTree


func _init() -> void:
	var ok := true
	if not ClassDB.class_exists("ProjectionCore"):
		print("FAIL: ProjectionCore extension not loaded")
		quit(1)
		return
	var core: Object = ClassDB.instantiate("ProjectionCore")
	ok = ok and core.open_camera("sim", 0, 0)

	# Placement: black for ambient, then the grid.
	var w := 1920
	var h := 1080
	core.sim_set_projected(Image.create(w, h, false, Image.FORMAT_RGB8))
	core.capture_ambient()
	core.sim_set_projected(core.placement_pattern(w, h))
	var p: Dictionary = core.analyze_placement()
	print("placement ready=%s hint='%s' corners=%s" % [p.ready, p.hints[0].text, p.corners])
	ok = ok and p.ready

	# Calibration.
	core.calibration_begin(w, h)
	var count: int = core.calibration_pattern_count()
	for i in count:
		core.sim_set_projected(core.calibration_pattern(i))
		ok = ok and core.calibration_capture(0)
	var r: Dictionary = core.calibration_solve()
	print("calibration %s" % r)
	ok = ok and r.ok and r.rms_error < 1.5 and r.coverage > 0.95

	# Save, load, map a point: camera (150, 95) is the projector's top-left corner in the sim.
	ok = ok and core.save_calibration("user://e2e_test.pmcal")
	ok = ok and core.load_calibration("user://e2e_test.pmcal")
	var q: Vector2 = core.camera_to_projector(Vector2(640, 360))
	print("camera centre -> projector %s" % q)
	ok = ok and q.x > 0 and q.x < w and q.y > 0 and q.y < h
	var warped: Image = core.warp_camera_image_to_projector(core.get_camera_frame())
	print("warped frame %s" % warped.get_size())
	ok = ok and warped.get_size() == Vector2i(w, h)

	print("E2E PASSED" if ok else "E2E FAILED")
	quit(0 if ok else 1)
