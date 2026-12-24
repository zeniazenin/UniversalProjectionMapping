## Cameras and projectors are recognised by identity, not by position or resolution.
## Regressions: a different 1920 × 1080 projector opened straight into Create with the old
## projector's calibration (so no calibration grid was ever shown), and after replugging,
## CAMERA_SOURCE=1 in .env picked the built-in camera instead of the OBSBOT the user chose.
## Run: godot --headless --path godot --script res://tests/devices_test.gd
extends SceneTree

const OBSBOT := {"name": "OBSBOT Tiny 2 Lite StreamCamera",
	"id": "\\\\?\\usb#vid_3564&pid_fef9&mi_00#6&1293013e&0&0000#{e5323777-f976-4f5b-9b55-b94699c46e44}\\global"}
const OBSBOT_OTHER_PORT := {"name": "OBSBOT Tiny 2 Lite StreamCamera",
	"id": "\\\\?\\usb#vid_3564&pid_fef9&mi_00#7&22aa013e&0&0000#{e5323777-f976-4f5b-9b55-b94699c46e44}\\global"}
const HP := {"name": "HP True Vision FHD Camera",
	"id": "\\\\?\\usb#vid_04f2&pid_b809&mi_00#6&3a3f894b&1&0000#{e5323777-f976-4f5b-9b55-b94699c46e44}\\global"}
const IR := {"name": "Integrated IR Camera", "id": "\\\\?\\usb#vid_04f2&pid_b80a&mi_02#6&1&0&0002#{x}\\global"}
const VIRTUAL := {"name": "OBS Virtual Camera", "id": "{a3fce0f5-3493-419f-958a-aba1250ec20b}"}
const SGD := {"rect": Rect2i(2880, 0, 1920, 1080), "name": "SGD SX8", "id": "SGD2001|SGD SX8", "device": "\\\\.\\DISPLAY3", "mirrors": 1}
const S2TEK := {"rect": Rect2i(2880, 0, 1920, 1080), "name": "S2-TEK TV", "id": "STK531A|S2-TEK TV", "device": "\\\\.\\DISPLAY5", "mirrors": 1}

var failures := 0


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", what)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_camera_pick()
	_test_monitors()
	_test_calibration_identity()
	await _test_app_startup()
	if failures == 0:
		print("DEVICES TEST PASSED")
	else:
		printerr("DEVICES TEST FAILED (%d)" % failures)
	quit(1 if failures else 0)


func _test_camera_pick() -> void:
	var cams := [OBSBOT, HP]
	check(Devices.camera_id(OBSBOT) == Devices.camera_id(OBSBOT_OTHER_PORT), "a camera keeps its identity on another USB port")
	check(Devices.camera_id(OBSBOT) != Devices.camera_id(HP), "two cameras differ")
	check(Devices.camera_kind(HP) == "builtin" and Devices.camera_kind(OBSBOT) == "external", "built-in vs external")
	check(Devices.camera_kind(IR) == "ir" and Devices.camera_kind(VIRTUAL) == "virtual", "infrared and virtual cameras recognised")

	# The bug: old settings with only an index, and CAMERA_SOURCE=1 in .env, where 1 is now the HP.
	var legacy := {"source": "0", "id": "", "name": ""}
	var p := Devices.pick_camera(cams, legacy, "1")
	check(p.source == "0", "a bare number in .env doesn't beat an external camera (picked %s, %s)" % [p.source, p.why])
	p = Devices.pick_camera([HP, OBSBOT], legacy, "1")
	check(p.source == "1", "the external camera is found wherever Windows numbers it (picked %s)" % p.source)

	# The camera picked in the app wins, by identity, even after renumbering and over .env.
	var picked := {"source": "0", "id": Devices.camera_id(OBSBOT), "name": OBSBOT.name}
	check(Devices.pick_camera([HP, OBSBOT_OTHER_PORT], picked, "0").source == "1", "last pick survives renumbering and a number in .env")
	p = Devices.pick_camera([HP], picked, "")
	check(p.source == "" and p.missing == OBSBOT.name, "a missing camera is named, not silently swapped for the built-in one")
	var picked_hp := {"source": "1", "id": Devices.camera_id(HP), "name": HP.name}
	check(Devices.pick_camera(cams, picked_hp, "").source == "1", "the built-in camera when the user picked it")

	# .env: a name or an address counts; a number only when nothing better is there.
	check(Devices.pick_camera(cams, {}, "HP True Vision").source == "1", "CAMERA_SOURCE can name a camera")
	check(Devices.pick_camera(cams, {}, "rtsp://10.0.0.5/s").source == "rtsp://10.0.0.5/s", "CAMERA_SOURCE can be an address")
	check(Devices.pick_camera([HP], {}, "0").source == "0", "a number in .env when there is no external camera")
	check(Devices.pick_camera(cams, {}, "").source == "0", "no choice yet: the external camera")
	check(Devices.pick_camera([HP, OBSBOT], {}, "").source == "1", "no choice yet: external even when listed second")
	check(Devices.pick_camera([IR, VIRTUAL], {}, "").source == "", "never an infrared or virtual camera by default")
	check(Devices.pick_camera([IR, HP], {}, "").source == "1", "built-in camera rather than infrared")
	check(Devices.pick_camera(cams, {"source": "sim"}, "1").source == "sim", "a simulated camera choice is kept")


func _test_monitors() -> void:
	var laptop := {"rect": Rect2i(0, 0, 2880, 1800), "name": "", "id": "SDC4197|", "mirrors": 1}
	# 150% projector next to a 200% panel: Godot reports it at (3840, 0), 2560 × 1440.
	var m := Devices.monitor_for_screen(Vector2i(3840, 0), Vector2i(2560, 1440), [laptop, S2TEK])
	check(m.get("id", "") == S2TEK.id, "projector found behind a DPI-scaled screen")
	check(Devices.monitor_for_screen(Vector2i(0, 0), Vector2i(2880, 1800), [laptop, S2TEK]).get("id", "") == laptop.id, "laptop panel found")
	check(Devices.monitor_name(laptop, 0) == "Screen 1" and Devices.monitor_name(S2TEK, 1) == "S2-TEK TV", "monitor names")


func _test_calibration_identity() -> void:
	var cam := Devices.camera_id(OBSBOT)
	var meta := {"projector_id": SGD.id, "projector_name": SGD.name, "camera_id": cam, "camera_name": OBSBOT.name,
		"projector_size": [1920, 1080]}
	check(Devices.calibration_mismatch(meta, SGD, cam, OBSBOT.name, Vector2i(1920, 1080)) == "", "same projector and camera: fits")
	var why := Devices.calibration_mismatch(meta, S2TEK, cam, OBSBOT.name, Vector2i(1920, 1080))
	check(why.begins_with("New projector found: S2-TEK TV") and why.contains("SGD SX8"),
		"a different projector of the same resolution doesn't fit: " + why)
	why = Devices.calibration_mismatch(meta, SGD, Devices.camera_id(HP), HP.name, Vector2i(1920, 1080))
	check(why.contains(OBSBOT.name), "a different camera doesn't fit: " + why)
	why = Devices.calibration_mismatch({}, SGD, cam, OBSBOT.name, Vector2i(1920, 1080))
	check(why.begins_with("Calibrate once more"), "a calibration without identity asks once: " + why)
	check(Devices.calibration_key(SGD.id, cam) != Devices.calibration_key(S2TEK.id, cam), "one saved calibration per projector")


## The app at startup, with made-up devices: the main script with its device lists replaced.
func _make_main(cal_path: String, monitor: Dictionary, cams: Array) -> Node:
	var sub := GDScript.new()
	sub.source_code = """extends "res://scripts/main.gd"
var t_monitor := {}
var t_cams := []
func _screen_count() -> int:
	return 2
func _monitor(screen: int) -> Dictionary:
	return t_monitor if screen == 1 else {}
func _all_monitors() -> Array:
	return [t_monitor]
func _list_camera_devices() -> Array:
	return t_cams
func _native_size(screen: int) -> Vector2i:
	return Vector2i(1920, 1080)
"""
	sub.reload()
	var main: Node = load("res://main.tscn").instantiate()
	main.set_script(sub)
	main.t_monitor = monitor
	main.t_cams = cams
	main.calibration_path = cal_path
	main.settings_path = "user://devtest_settings.cfg"
	main.scene_path = "user://devtest_scene.json"
	main.still_path = "user://devtest_still.png"
	main.preview_on_connect_step = false
	return main


func _test_app_startup() -> void:
	var base := "user://devtest_calibration"
	var cal := base + ".pmcal"
	_clean(base)
	# A calibration solved with the simulated projector at 1920 × 1080.
	var core = ClassDB.instantiate("ProjectionCore")
	if not _make_calibration(core, cal):
		check(false, "making a test calibration")
		return
	var settings := ConfigFile.new()
	settings.set_value("setup", "screen", 1)
	settings.set_value("setup", "camera", "0")  # old settings: an index only
	settings.save("user://devtest_settings.cfg")

	# 1. A file from before identities were saved: asks to calibrate once, opens Setup.
	var main := _make_main(cal, SGD, [OBSBOT, HP])
	root.add_child(main)
	await process_frame
	check(main.step == main.Step.CONNECT and main.status_label.text.begins_with("Calibrate once more"),
		"old calibration: Setup, asks once: '%s'" % main.status_label.text)
	check(main._source == "0", "old settings + no pick: the OBSBOT, not the built-in camera")
	# Calibrating saves who it belongs to (and keeps the unidentified file aside).
	main._save_calibration()
	check(FileAccess.file_exists(cal + ".json"), "calibration saved with its identity")
	check(DirAccess.get_files_at(base + "_saved").size() >= 3, "old file kept, new one stored per projector")
	main.queue_free()
	await process_frame

	# 2. Same projector and camera: straight into Create.
	main = _make_main(cal, SGD, [HP, OBSBOT_OTHER_PORT])
	root.add_child(main)
	await process_frame
	check(main.step == main.Step.MAP, "same projector, camera replugged: Create opens ('%s')" % main.status_label.text)
	main.queue_free()
	await process_frame

	# 3. Another projector with the same resolution: Setup, "new projector found".
	main = _make_main(cal, S2TEK, [OBSBOT, HP])
	root.add_child(main)
	await process_frame
	check(main.step == main.Step.CONNECT and main.status_label.text.begins_with("New projector found: S2-TEK TV"),
		"new projector: Setup says so: '%s'" % main.status_label.text)
	main._save_calibration()  # calibrated the new one
	main.queue_free()
	await process_frame

	# 4. Back to the first projector: its calibration is still there and loads by itself.
	main = _make_main(cal, SGD, [OBSBOT, HP])
	root.add_child(main)
	await process_frame
	check(main.step == main.Step.MAP and main.status_label.text.contains("SGD SX8"),
		"switching back loads the old projector's calibration: '%s'" % main.status_label.text)
	main.queue_free()
	await process_frame

	# 5. The camera picked in the app isn't plugged in: named, no switch to the built-in one.
	settings.load("user://devtest_settings.cfg")
	settings.set_value("setup", "camera_id", Devices.camera_id(OBSBOT))
	settings.set_value("setup", "camera_name", OBSBOT.name)
	settings.save("user://devtest_settings.cfg")
	main = _make_main(cal, SGD, [HP])
	root.add_child(main)
	await process_frame
	check(main._source == "" and main.step == main.Step.CONNECT and main.status_label.text.contains(OBSBOT.name),
		"missing camera named: '%s'" % main.status_label.text)
	main.queue_free()
	await process_frame
	_clean(base)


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


func _clean(base: String) -> void:
	var dir := ProjectSettings.globalize_path(base + "_saved")
	if DirAccess.dir_exists_absolute(dir):
		for f in DirAccess.get_files_at(dir):
			DirAccess.remove_absolute(dir.path_join(f))
		DirAccess.remove_absolute(dir)
	for f in [base + ".pmcal", base + ".pmcal.json", "user://devtest_settings.cfg", "user://devtest_scene.json"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
