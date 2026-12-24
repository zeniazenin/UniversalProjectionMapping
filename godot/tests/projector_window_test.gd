## The projector window must really be on screen whenever the app shows something on it.
## Regression: Create opened first, Godot then reported the borderless window as fullscreen,
## and showing it again from Setup switched it to windowed, which Windows answered by hiding
## it while Godot still said visible. The projector kept showing the desktop.
## Windows only, needs a display (no --headless):
##   godot --path godot --script res://tests/projector_window_test.gd
extends SceneTree

var failures := 0


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", what)


func _initialize() -> void:
	_run.call_deferred()


func _wait(frames: int) -> void:
	for i in frames:
		await process_frame


func _run() -> void:
	if OS.get_name() != "Windows" or DisplayServer.get_name() == "headless":
		print("PROJECTOR WINDOW TEST SKIPPED (needs Windows with a display)")
		quit(0)
		return
	var core = ClassDB.instantiate("ProjectionCore")
	# The last screen: the projector when one is connected, else this one (the bug is the same).
	var screen := DisplayServer.get_screen_count() - 1
	var p := ProjectorOutput.new()
	p.core = core
	root.add_child(p)
	p.hide()
	await _wait(2)
	for round in 3:
		p.show_on_screen(screen)
		var white := Image.create(64, 64, false, Image.FORMAT_RGB8)
		white.fill(Color.WHITE)
		p.show_image(white)
		await _wait(20)
		var st: Dictionary = core.window_state(p.native_handle())
		print("round %d: godot visible=%s mode=%d  os visible=%s rect=%s" % [round, p.visible, p.mode, st.visible, st.rect])
		check(st.valid and st.visible and not st.minimized, "the OS shows the projector window (round %d)" % round)
		check(p.is_really_shown(), "the window reports itself shown (round %d)" % round)
	# A window hidden behind the app's back is noticed.
	p.hide()
	await _wait(5)
	check(not p.is_really_shown(), "a hidden window isn't reported as shown")
	p.queue_free()
	if failures == 0:
		print("PROJECTOR WINDOW TEST PASSED")
	else:
		printerr("PROJECTOR WINDOW TEST FAILED (%d)" % failures)
	quit(1 if failures else 0)
