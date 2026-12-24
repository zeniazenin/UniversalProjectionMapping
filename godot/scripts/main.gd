## The control window. Two modes:
##   Setup   connect the camera and projector, position the camera, calibrate (a wizard)
##   Create  the mapping editor (MappingEditor): objects, effects, the show
## With a valid saved calibration and the same camera and projector, it opens straight into
## Create. The projector gets its own borderless window (ProjectorOutput).
extends Control


enum Step { CONNECT, PLACE, CAPTURE, RESULT, MAP }

const HINT_ICONS := {
	"turn_left": "arrow_left", "turn_right": "arrow_right", "tilt_up": "arrow_up", "tilt_down": "arrow_down",
	"move_back": "expand", "move_closer": "shrink", "focus": "focus", "too_bright": "sun",
	"too_dark": "moon", "not_found": "help", "no_camera": "wait", "good": "check",
}

# Tests point these elsewhere so they never touch real data.
var calibration_path := "user://calibration.pmcal"
var settings_path := "user://settings.cfg"
var scene_path := "user://scene.json"
var still_path := "user://scene_still.png"  # last still, so the mapping editor has one after a restart
## Open Create mode at launch when the saved setup still fits. Tests turn it off.
var auto_open_create := true

var core: Object  # ProjectionCore from the GDExtension
var projector: ProjectorOutput
var step := Step.CONNECT
var settings := ConfigFile.new()
var scanner: SceneScanner
var scene := SceneObjects.new()

# UI
var camera_view: CameraView
var step_labels: Array[Label] = []
var panel: VBoxContainer
var editor: MappingEditor
var setup_root: Control
var setup_body: HBoxContainer
var mode_setup: Button
var mode_create: Button
var editor_toolbar: Control
var status_label: Label
var screen_select: OptionButton
var camera_select: OptionButton
var camera_url: LineEdit
var pattern_delay: SpinBox
var hint_icon: TextureRect
var hint_text: Label
var start_button: Button
var progress: ProgressBar

var _preview_accum := 0.0
var _analysis_accum := 0.0
var _capturing := false
var _simulated := false
var _cancel_capture := false
var _source := "0"           # chosen camera
var _screen := 0             # chosen projector screen, from 0
var _camera_pick := {}       # Devices.pick_camera() result at startup: why this camera, or which is missing
var _camera_devices: Array = []  # ProjectionCore.list_camera_devices(), position N is source "N"
var _device_signature := ""  # monitors last seen, to notice plugging in and out
var _camera_signature := ""  # cameras last seen
var _device_poll := 0.0
var _output_check := 0.0
var _output_warned := false
## The projector's area in the still, while Create works calibrated (null: the whole picture).
var area: ProjectableArea
var _calibration_note := ""  # said once Create is open, e.g. which saved calibration was loaded
var _open_source := ""       # what the open camera was opened with
var _camera_names := PackedStringArray()  # local cameras; position N is source "N"
var _last_camera_item := -1
## Open the chosen camera as soon as the Connect step shows, for a live preview. Tests turn it off.
var preview_on_connect_step := true
const FILE_ITEM := "@file"
const URL_ITEM := "@url"
var _still: Image            # the picture objects are placed on; freezes the preview
var _use_calibration := true
var _taking_still := false


func _ready() -> void:
	_apply_ui_scale()
	theme = UI.make_theme()
	settings.load(settings_path)
	# .env wins over what was used last time, so editing it always has an effect at startup.
	_source = settings.get_value("setup", "camera", "0")
	_screen = settings.get_value("setup", "screen", 1 if DisplayServer.get_screen_count() > 1 else 0)
	projector = ProjectorOutput.new()
	add_child(projector)
	projector.hide()
	projector.image_shown.connect(func(img: Image):
		if _simulated and core:
			core.sim_set_projected(img))
	scanner = SceneScanner.new()
	add_child(scanner)
	editor = MappingEditor.new()
	editor.main = self
	add_child(editor)
	_build_layout()

	if not ClassDB.class_exists("ProjectionCore"):
		_set_status("The vision extension isn't built yet. See README: build gdextension, then restart.", true)
		_show_connect_step()
		return
	core = ClassDB.instantiate("ProjectionCore")
	scanner.core = core
	projector.core = core
	_pick_devices_at_start()
	scene.load_file(scene_path)
	editor.show_name = settings.get_value("create", "show", "")
	if FileAccess.file_exists(still_path):
		_still = Image.load_from_file(ProjectSettings.globalize_path(still_path))
	if core.load_calibration(calibration_path):
		var info: Dictionary = core.calibration_info()
		_set_status("Loaded saved calibration (%.2f px error, %d%% measured)." % [info.rms_error, int(info.coverage * 100)])
	_device_signature = _monitors_signature()
	_camera_signature = _cameras_signature()
	var why := _why_not_create()
	if auto_open_create and why == "":
		_start_map_step(true)
		if _calibration_note != "":
			_set_status(_calibration_note)
	else:
		_show_connect_step()
		if auto_open_create and core.has_calibration():
			_set_status(why, true)


## Why the saved setup can't be used as it is ("" when it can): Create opens directly only then.
## A calibration belongs to one projector and one camera. When a different pair is connected
## and a calibration for that pair was saved before, it is loaded instead.
func _why_not_create() -> String:
	if _source == "" and _camera_pick.get("missing", "") != "":
		return "%s isn't connected. Plug it in, or pick another camera in Setup." % _camera_pick.missing
	if not core.has_calibration() and not _has_saved_calibration_for_current():
		return "Not calibrated yet."
	if _source == "sim":
		return "" if core.has_calibration() else "Not calibrated yet."
	if _source.is_valid_int():
		if _source.to_int() >= _camera_devices.size() or String(_camera_devices[_source.to_int()].get("name", "")) == "":
			return "The camera used for calibration isn't connected. Plug it in, or pick another camera and recalibrate."
	var screens := _screen_count()
	if _mirrored_monitor() != {}:
		return "Windows is showing the same picture on the projector and this screen. Press Win+P and choose Extend."
	if screens < 2 or _screen >= screens:
		return "The projector isn't connected as a second screen. Plug it in, press Win+P and choose Extend."
	var why := _calibration_mismatch()
	if why != "" and _load_saved_calibration_for_current():
		why = _calibration_mismatch()
		if why == "":
			_calibration_note = "Loaded the saved calibration for %s." % Devices.monitor_name(_monitor(_screen), _screen)
	if why != "":
		return why
	if not core.has_calibration():
		return "Not calibrated yet."
	var want := Vector2i(core.calibration_info().projector_size)
	if _native_size(_screen) != want:
		return "The projector's resolution changed since calibrating (%d × %d before). Recalibrate so effects line up." % [want.x, want.y]
	return ""


# ---------------------------------------------------------------- devices

## Chooses the camera (by identity, see Devices.pick_camera) and the projector screen (the
## monitor last calibrated with, wherever Windows now numbers it).
func _pick_devices_at_start() -> void:
	_camera_devices = _list_camera_devices()
	var saved := {"source": settings.get_value("setup", "camera", ""),
		"id": settings.get_value("setup", "camera_id", ""), "name": settings.get_value("setup", "camera_name", "")}
	_camera_pick = Devices.pick_camera(_camera_devices, saved, Env.get_value("CAMERA_SOURCE"))
	_source = _camera_pick.source
	var env_screen := Env.get_value("PROJECTOR_SCREEN")
	if env_screen.is_valid_int():
		_screen = maxi(0, env_screen.to_int() - 1)
		return
	var want_id: String = settings.get_value("setup", "projector_id", "")
	if want_id != "":
		for i in _screen_count():
			if _monitor(i).get("id", "") == want_id:
				_screen = i
				return
	if _screen >= _screen_count():
		_screen = _first_other_screen()


## Device lists, as methods so tests can stand in for hardware.
func _screen_count() -> int:
	return DisplayServer.get_screen_count()


func _all_monitors() -> Array:
	return core.monitors() if core and core.has_method("monitors") else []


func _list_camera_devices() -> Array:
	return core.list_camera_devices() if core and core.has_method("list_camera_devices") else []


func _first_other_screen() -> int:
	for i in _screen_count():
		if i != DisplayServer.window_get_current_screen():
			return i
	return 0


## The monitor behind a Godot screen: {"rect", "name", "id", "device", "mirrors"}, {} if unknown.
func _monitor(screen: int) -> Dictionary:
	if core == null or screen < 0 or screen >= DisplayServer.get_screen_count():
		return {}
	return Devices.monitor_for_screen(DisplayServer.screen_get_position(screen), DisplayServer.screen_get_size(screen), _all_monitors())


## A monitor Windows duplicates onto another display, or {}.
func _mirrored_monitor() -> Dictionary:
	for m: Dictionary in _all_monitors():
		if int(m.get("mirrors", 1)) > 1:
			return m
	return {}


## Identity of the chosen camera: USB ids + name for a local camera, else the source itself.
func _camera_identity() -> String:
	if _source.is_valid_int():
		var i := _source.to_int()
		if i < _camera_devices.size():
			return Devices.camera_id(_camera_devices[i])
		return ""
	return _source


func _camera_display_name() -> String:
	if _source.is_valid_int() and _source.to_int() < _camera_devices.size():
		return String(_camera_devices[_source.to_int()].get("name", ""))
	return _source


func _meta_path(cal_path: String) -> String:
	return cal_path + ".json"


## Where calibrations of other projector + camera pairs are kept, so switching back works.
func _library_dir() -> String:
	return calibration_path.get_basename() + "_saved"


func _read_meta(cal_path: String) -> Dictionary:
	if not FileAccess.file_exists(_meta_path(cal_path)):
		return {}
	var v = JSON.parse_string(FileAccess.get_file_as_string(_meta_path(cal_path)))
	return v if v is Dictionary else {}


func _current_meta() -> Dictionary:
	var m := _monitor(_screen)
	var size := _native_size(_screen)
	if core and core.has_calibration():
		size = Vector2i(core.calibration_info().projector_size)
	return {"projector_id": m.get("id", ""), "projector_name": Devices.monitor_name(m, _screen),
		"camera_id": _camera_identity(), "camera_name": _camera_display_name(),
		"projector_size": [size.x, size.y], "saved": Time.get_datetime_string_from_system()}


func _calibration_mismatch() -> String:
	if _source == "sim":
		return ""
	return Devices.calibration_mismatch(_read_meta(calibration_path) if core.has_calibration() else {},
		_monitor(_screen), _camera_identity(), _camera_display_name(), _native_size(_screen))


func _saved_calibration_path() -> String:
	var m := _monitor(_screen)
	if m.get("id", "") == "" or _camera_identity() == "":
		return ""
	return _library_dir().path_join(Devices.calibration_key(m.id, _camera_identity()) + ".pmcal")


func _has_saved_calibration_for_current() -> bool:
	var p := _saved_calibration_path()
	return p != "" and FileAccess.file_exists(p)


## Loads the calibration saved earlier for the connected projector + camera, if any, and
## makes it the current one.
func _load_saved_calibration_for_current() -> bool:
	var p := _saved_calibration_path()
	if p == "" or not FileAccess.file_exists(p) or not core.load_calibration(p):
		return false
	DirAccess.copy_absolute(ProjectSettings.globalize_path(p), ProjectSettings.globalize_path(calibration_path))
	DirAccess.copy_absolute(ProjectSettings.globalize_path(_meta_path(p)), ProjectSettings.globalize_path(_meta_path(calibration_path)))
	return true


## Saves a new calibration with who it belongs to, and keeps a copy per projector + camera.
## A calibration from before identities were saved is kept aside rather than overwritten.
func _save_calibration() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_library_dir()))
	var prev := _read_meta(calibration_path)
	if FileAccess.file_exists(calibration_path) and not prev.is_empty() and String(prev.get("projector_id", "")) != "":
		var keep := _library_dir().path_join(Devices.calibration_key(prev.projector_id, prev.get("camera_id", "")) + ".pmcal")
		if not FileAccess.file_exists(keep):
			DirAccess.copy_absolute(ProjectSettings.globalize_path(calibration_path), ProjectSettings.globalize_path(keep))
			DirAccess.copy_absolute(ProjectSettings.globalize_path(_meta_path(calibration_path)), ProjectSettings.globalize_path(_meta_path(keep)))
	if FileAccess.file_exists(calibration_path) and prev.is_empty():
		var aside := _library_dir().path_join("unidentified-%d.pmcal" % int(Time.get_unix_time_from_system()))
		DirAccess.copy_absolute(ProjectSettings.globalize_path(calibration_path), ProjectSettings.globalize_path(aside))
	core.save_calibration(calibration_path)
	var meta := _current_meta()
	var f := FileAccess.open(_meta_path(calibration_path), FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(meta, "  "))
		f.close()
	var lib := _saved_calibration_path()
	if lib != "":
		DirAccess.copy_absolute(ProjectSettings.globalize_path(calibration_path), ProjectSettings.globalize_path(lib))
		DirAccess.copy_absolute(ProjectSettings.globalize_path(_meta_path(calibration_path)), ProjectSettings.globalize_path(_meta_path(lib)))
	settings.set_value("setup", "projector_id", meta.projector_id)
	settings.save(settings_path)


## Short fingerprints of the connected monitors and cameras.
func _monitors_signature() -> String:
	if core == null or not core.has_method("monitors"):
		return ""
	var parts := PackedStringArray()
	for m: Dictionary in _all_monitors():
		parts.append("%s@%s x%d" % [m.id, m.rect, m.mirrors])
	parts.append(str(DisplayServer.get_screen_count()))
	return "|".join(parts)


func _cameras_signature() -> String:
	var parts := PackedStringArray()
	if core and core.has_method("list_camera_devices"):
		for c: Dictionary in _list_camera_devices():
			parts.append(Devices.camera_id(c))
	return "|".join(parts)


## Notices cameras and projectors being plugged in or out.
func _watch_devices(delta: float) -> void:
	if core == null or not core.has_method("monitors") or DisplayServer.get_name() == "headless":
		return
	_device_poll += delta
	if _device_poll < 1.5:
		return
	_device_poll = 0.0
	var changed := false
	var mon := _monitors_signature()
	if mon != _device_signature:
		changed = _device_signature != ""
		_device_signature = mon
	# Enumerating cameras takes a moment, so only on the Connect step or while waiting for one.
	var cams := false
	if step == Step.CONNECT or (_source == "" and _camera_pick.get("missing", "") != ""):
		var cs := _cameras_signature()
		if cs != _camera_signature:
			cams = _camera_signature != ""
			_camera_signature = cs
	if changed or cams:
		_on_devices_changed(cams)


func _on_devices_changed(cameras_checked: bool) -> void:
	if cameras_checked:
		_camera_devices = _list_camera_devices()
		if _source == "" and _camera_pick.get("missing", "") != "":
			var saved := {"source": "", "id": settings.get_value("setup", "camera_id", ""),
				"name": settings.get_value("setup", "camera_name", "")}
			var again: Dictionary = Devices.pick_camera(_camera_devices, saved, Env.get_value("CAMERA_SOURCE"))
			if again.source != "":
				_camera_pick = again
				_source = again.source
				_set_status("%s is connected." % _camera_display_name())
	if step == Step.CONNECT:
		var keep := screen_select.get_selected_id() if screen_select else _screen
		_camera_names = []
		_show_connect_step()
		if screen_select and screen_select.get_item_index(keep) >= 0:
			screen_select.select(screen_select.get_item_index(keep))
	if editor and editor.is_open():
		editor._update_output_status()


## Shows the projector window and checks that Windows really shows it on that screen; tries
## once more if not, then says so. Returns true when it is on screen.
func _show_projector_checked(screen: int) -> bool:
	_show_projector(screen)
	if DisplayServer.get_name() == "headless":
		return true
	for i in 6:
		await get_tree().process_frame
	if projector.is_really_shown():
		_output_warned = false
		return true
	projector.hide()
	await get_tree().process_frame
	_show_projector(screen)
	for i in 10:
		await get_tree().process_frame
	if projector.is_really_shown():
		_output_warned = false
		return true
	_set_status("The projector window didn't appear on screen %d. Check that the projector is on and set to Extend (Win+P), then press Back and Connect again." % (screen + 1), true)
	return false


## While something should be on the projector, re-shows the window if Windows hid it.
func _watch_output(delta: float) -> void:
	_output_check += delta
	if _output_check < 1.0 or not projector.visible:
		return
	_output_check = 0.0
	if projector.is_really_shown():
		return
	_show_projector(projector.current_screen)
	await get_tree().process_frame
	await get_tree().process_frame
	if not projector.is_really_shown() and not _output_warned:
		_output_warned = true
		_set_status("The projector window isn't showing. Check the projector is on and set to Extend (Win+P).", true)
	if editor and editor.is_open():
		editor._update_output_status()


## Window scale from the screen's DPI, so the UI is the same physical size on a 200% laptop panel.
func _apply_ui_scale() -> void:
	var f := 1.0
	var forced := OS.get_environment("PM_UI_SCALE")
	if forced.is_valid_float():
		f = forced.to_float()
	elif DisplayServer.get_name() != "headless":
		var dpi := DisplayServer.screen_get_dpi(DisplayServer.window_get_current_screen())
		f = clampf(snappedf(dpi / 96.0, 0.25), 1.0, 3.0)
	UI.scale = f
	var win := get_window()
	win.content_scale_factor = f
	if DisplayServer.get_name() == "headless":
		return
	var usable := DisplayServer.screen_get_usable_rect(win.current_screen)
	var want := Vector2i(Vector2(1440, 900) * f)
	var fit := Vector2i(Vector2(usable.size) * 0.92)
	win.min_size = Vector2i(Vector2(1180, 680) * f).min(usable.size)
	if OS.get_environment("PM_WINDOW").contains("x"):
		var parts := OS.get_environment("PM_WINDOW").split("x")
		want = Vector2i(Vector2(parts[0].to_int(), parts[1].to_int()) * f)
		win.min_size = Vector2i.ZERO
		fit = usable.size
	win.size = want.min(fit)
	win.position = usable.position + (usable.size - win.size) / 2


func _process(delta: float) -> void:
	if core == null:
		return
	_watch_devices(delta)
	_watch_output(delta)
	if not core.is_camera_open():
		if _open_source != "":
			# The capture thread gave up (unplugged, or another app holds the camera).
			_open_source = ""
			_set_status(core.camera_error(), true)
		return
	_preview_accum += delta
	if step != Step.MAP and _preview_accum >= 1.0 / 15.0:  # 15 fps preview is plenty and keeps the UI light
		_preview_accum = 0.0
		var frame: Image = core.get_camera_frame()
		if frame:
			camera_view.set_frame(frame)
	if step == Step.PLACE:
		_analysis_accum += delta
		if _analysis_accum >= 0.2:
			_analysis_accum = 0.0
			_update_placement()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and step == Step.MAP:
		if editor.handle_key(event):
			get_viewport().set_input_as_handled()
		return
	# Panic key: black out the projector immediately.
	if event is InputEventKey and event.pressed and event.keycode == KEY_B:
		projector.show_black()
		_set_status("Projector blacked out. Continue a step to show content again.")
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE and _capturing:
		_cancel_capture = true


# ---------------------------------------------------------------- layout

func _build_layout() -> void:
	var root := PanelContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)
	var outer := UI.vbox(0)
	root.add_child(outer)

	# Top bar: name, Setup / Create, and Create's undo, redo and lock.
	var top := UI.panel(UI.SURFACE, 0, Vector4(16, 6, 12, 6))
	outer.add_child(top)
	var bar := UI.hbox(8)
	top.add_child(bar)
	var title := UI.label("Projection Mapper", UI.FONT + 2)
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_child(title)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(16, 0)
	bar.add_child(gap)
	var group := ButtonGroup.new()
	mode_setup = UI.button("Setup", "settings", "FlatButton", "Connect, position and calibrate the camera and projector")
	mode_create = UI.button("Create", "sparkle", "FlatButton", "Choose objects and give them effects")
	for b in [mode_setup, mode_create]:
		b.toggle_mode = true
		b.button_group = group
		bar.add_child(b)
	mode_setup.pressed.connect(func(): set_mode("setup"))
	mode_create.pressed.connect(func(): set_mode("create"))
	bar.add_child(UI.spacer())
	editor_toolbar = editor.build_toolbar()
	editor_toolbar.hide()
	bar.add_child(editor_toolbar)

	# Setup: the wizard.
	var setup_margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		setup_margin.add_theme_constant_override("margin_" + side, 24 if side != "top" else 16)
	setup_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(setup_margin)
	setup_root = setup_margin
	var sv := UI.vbox(16)
	setup_margin.add_child(sv)
	var steps_row := UI.hbox(32)
	sv.add_child(steps_row)
	for name in ["1  Connect", "2  Position camera", "3  Calibrate", "4  Check result"]:
		var l := UI.label(name, UI.FONT + 1, UI.TEXT_FAINT)
		steps_row.add_child(l)
		step_labels.append(l)
	setup_body = UI.hbox(24)
	setup_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sv.add_child(setup_body)
	camera_view = CameraView.new()
	camera_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	camera_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	setup_body.add_child(camera_view)
	panel = UI.vbox(12)
	panel.custom_minimum_size = Vector2(360, 0)
	setup_body.add_child(panel)
	status_label = UI.label("", UI.FONT_SMALL, UI.TEXT_DIM, true)
	sv.add_child(status_label)

	# Create: the editor.
	outer.add_child(editor.build())


## Switches between the Setup wizard and the Create editor.
func set_mode(mode: String) -> void:
	if mode == "create":
		if core == null:
			return
		_start_map_step(core.has_calibration())
	elif step == Step.MAP:
		_show_connect_step()


func _show_mode(create: bool) -> void:
	setup_root.visible = not create
	editor_toolbar.visible = create
	mode_create.set_pressed_no_signal(create)
	mode_setup.set_pressed_no_signal(not create)
	if not create:
		MappingEditor._reparent(camera_view, setup_body)
		setup_body.move_child(camera_view, 0)


func _clear_panel() -> void:
	for c in panel.get_children():
		c.queue_free()


func _heading(text: String) -> void:
	panel.add_child(UI.label(text, UI.FONT_TITLE + 2))


func _paragraph(text: String) -> Label:
	var l := UI.label(text, UI.FONT, UI.TEXT_DIM, true)
	panel.add_child(l)
	return l


func _button(text: String, primary: bool, callback: Callable) -> Button:
	var b := UI.button(text, "", "PrimaryButton" if primary else "")
	b.pressed.connect(callback)
	panel.add_child(b)
	return b


func _set_step(s: Step) -> void:
	if s != Step.MAP and editor:
		editor.close()
	step = s
	_show_mode(s == Step.MAP)
	if s != Step.MAP:
		camera_view.set_objects([] as Array[Dictionary])
	for i in step_labels.size():
		var active := i == int(s)
		step_labels[i].add_theme_color_override("font_color", UI.ACCENT if active else UI.TEXT_FAINT)


func _set_status(text: String, error := false) -> void:
	status_label.text = text
	status_label.add_theme_color_override("font_color", UI.DANGER if error else UI.TEXT_DIM)
	if step == Step.MAP and editor.is_open():
		editor._say(text, error)


# ---------------------------------------------------------------- step 1: connect

func _show_connect_step() -> void:
	_set_step(Step.CONNECT)
	_clear_panel()
	_heading("Connect camera and projector")
	_paragraph("Pick the screen your projector is connected to, and the camera mounted on it.")

	var screen_label := Label.new()
	screen_label.text = "Projector screen"
	panel.add_child(screen_label)
	screen_select = OptionButton.new()
	screen_select.custom_minimum_size = Vector2(0, 44)
	for i in DisplayServer.get_screen_count():
		var sz := _native_size(i)
		var mname := String(_monitor(i).get("name", ""))
		screen_select.add_item("Screen %d%s  (%d × %d)%s" % [i + 1, ("  ·  " + mname) if mname != "" else "", sz.x, sz.y,
			"  · this window" if i == DisplayServer.window_get_current_screen() else ""], i)
	if screen_select.item_count == 0:
		screen_select.add_item("Screen 1", 0)
	screen_select.select(clampi(_screen, 0, screen_select.item_count - 1))
	panel.add_child(screen_select)
	if not _mirrored_monitor().is_empty():
		panel.add_child(UI.label("Windows is duplicating this screen on the projector. Press Win+P and choose Extend, so the projector gets its own picture.", UI.FONT_SMALL, UI.WARN, true))
	elif DisplayServer.get_screen_count() < 2:
		var warn := UI.label("Only this screen is connected. Plug in the projector, then press Win+P and choose Extend (not Duplicate). It will appear here.", UI.FONT_SMALL, UI.WARN, true)
		panel.add_child(warn)
	elif core and core.has_calibration() and _calibration_mismatch() != "":
		panel.add_child(UI.label(_calibration_mismatch(), UI.FONT_SMALL, UI.WARN, true))

	var cam_label := Label.new()
	cam_label.text = "Camera"
	panel.add_child(cam_label)
	var cam_row := HBoxContainer.new()
	cam_row.add_theme_constant_override("separation", 8)
	panel.add_child(cam_row)
	camera_select = OptionButton.new()
	camera_select.custom_minimum_size = Vector2(0, 44)
	camera_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	camera_select.clip_text = true
	camera_select.item_selected.connect(_on_camera_item)
	cam_row.add_child(camera_select)
	var refresh := Button.new()
	refresh.icon = UI.icon("refresh")
	refresh.theme_type_variation = "FlatButton"
	refresh.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	refresh.tooltip_text = "Look for cameras again (after plugging one in)"
	refresh.custom_minimum_size = Vector2(44, 44)
	refresh.pressed.connect(func():
		_camera_names = []
		_fill_camera_list())
	cam_row.add_child(refresh)
	camera_url = LineEdit.new()
	camera_url.placeholder_text = "rtsp://192.168.1.20:554/stream  or  http://…/video"
	camera_url.custom_minimum_size = Vector2(0, 44)
	camera_url.visible = false
	camera_url.text_submitted.connect(func(t: String): _choose_source(t.strip_edges()))
	panel.add_child(camera_url)
	_fill_camera_list()
	if _source == "" and _camera_pick.get("missing", "") != "":
		panel.add_child(UI.label("%s isn't connected. Plug it in and it will be picked up, or choose another camera." % _camera_pick.missing, UI.FONT_SMALL, UI.WARN, true))
	elif _camera_pick.get("from_env", false) and _camera_pick.get("source", "") == _source:
		panel.add_child(UI.label("Chosen by CAMERA_SOURCE in .env. Picking a camera here overrides it.", UI.FONT_SMALL, UI.TEXT_FAINT, true))

	_button("Connect and calibrate", true, _on_connect)
	if core and core.has_calibration():
		_button("Use the saved calibration", false, func():
			_save_connection()
			_start_map_step(true))
	var skip := _button("Skip calibration", false, _on_scan_uncalibrated)
	skip.tooltip_text = "Try the editor with a webcam or a photo. Effects are stretched over the projector instead of lining up with real objects."
	if core and preview_on_connect_step and _source != "" and _source != URL_ITEM:
		_open_camera(_source)  # live preview straight away


## Rebuilds the camera dropdown: local cameras by name, then the other kinds of source.
func _fill_camera_list() -> void:
	if _camera_names.is_empty() and core:
		_camera_devices = _list_camera_devices()
		_camera_names = PackedStringArray()
		for d: Dictionary in _camera_devices:
			_camera_names.append(String(d.get("name", "")))
	camera_select.clear()
	for i in _camera_names.size():
		if _camera_names[i] != "":
			_add_camera_item(_camera_names[i], str(i))
	if camera_select.item_count == 0:
		_add_camera_item("No camera found  (plug one in, then ↻)", "")
		camera_select.set_item_disabled(0, true)
	_add_camera_item("Simulated camera  (no hardware)", "sim")
	var custom := _source != "" and not _source.is_valid_int() and _source != "sim"
	if custom:
		_add_camera_item(("Image: " + _source.get_file()) if _is_still_file(_source) else ("Stream: " + _source), _source)
	_add_camera_item("Image file…", FILE_ITEM)
	_add_camera_item("Network stream (URL)…", URL_ITEM)
	var want := _source
	if _source.is_valid_int() and _source.to_int() >= _camera_names.size():
		want = ""  # remembered camera isn't plugged in
	for i in camera_select.item_count:
		if camera_select.get_item_metadata(i) == want and not camera_select.is_item_disabled(i):
			camera_select.select(i)
			_last_camera_item = i
			return
	camera_select.select(-1)
	_last_camera_item = -1


func _add_camera_item(text: String, source: String) -> void:
	camera_select.add_item(text)
	camera_select.set_item_metadata(camera_select.item_count - 1, source)


func _on_camera_item(index: int) -> void:
	var source: String = camera_select.get_item_metadata(index)
	camera_url.visible = source == URL_ITEM
	if source == FILE_ITEM:
		var dialog := FileDialog.new()
		dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		dialog.access = FileDialog.ACCESS_FILESYSTEM
		dialog.use_native_dialog = true
		dialog.filters = PackedStringArray(["*.jpg, *.jpeg, *.png ; Photos"])
		dialog.file_selected.connect(func(path: String): _choose_source(path))
		dialog.canceled.connect(func(): camera_select.select(_last_camera_item))
		add_child(dialog)
		dialog.popup_centered_ratio(0.6)
		return
	if source == URL_ITEM:
		camera_url.grab_focus()
		_set_status("Type the camera's address and press Enter.")
		return
	_choose_source(source)


## Switches to a camera source: remembers it and shows its live picture right away.
func set_camera_source(source: String) -> void:
	_choose_source(source, false)


func _choose_source(source: String, open := true) -> void:
	if source == "":
		return
	_source = source
	_camera_pick = {"source": source, "why": "picked", "missing": "", "from_env": false}
	_remember_camera()
	settings.save(settings_path)
	camera_url.visible = false
	_fill_camera_list()
	if open and core and _open_camera(_source):
		var shown := camera_select.get_item_text(camera_select.selected) if camera_select.selected >= 0 else _source
		_set_status("Showing %s." % shown)


func _on_connect() -> void:
	if core == null:
		_set_status("The vision extension isn't loaded, so the camera can't be opened.", true)
		return
	var screen := screen_select.get_selected_id()
	if screen == DisplayServer.window_get_current_screen() and DisplayServer.get_screen_count() > 1:
		_set_status("That's the screen this window is on. Pick the projector's screen.", true)
		return
	_save_connection()
	if _is_still_file(_source):
		_set_status("An image file can't be calibrated. Use \"Scan without calibrating\".", true)
		return
	if not _open_camera(_source):
		return
	core.set_auto_exposure(true)
	_show_projector_checked(screen)  # checks in the background and says so if Windows hides it
	_set_status("Connected. Projector is %d × %d." % [projector.resolution().x, projector.resolution().y])
	_show_place_step()


## Skips calibration: outlines are stretched over the projector instead of aligned to it.
func _on_scan_uncalibrated() -> void:
	if core == null:
		_set_status("The vision extension isn't loaded, so the camera can't be opened.", true)
		return
	_save_connection()
	_start_map_step(false)


func _save_connection() -> void:
	_screen = screen_select.get_selected_id()
	if camera_url.visible and camera_url.text.strip_edges() != "":
		_source = camera_url.text.strip_edges()
	settings.set_value("setup", "screen", _screen)
	_remember_camera()
	settings.save(settings_path)


## Stores the camera choice by identity, so it holds when Windows renumbers cameras.
func _remember_camera() -> void:
	settings.set_value("setup", "camera", _source)
	if _source.is_valid_int() and _source.to_int() < _camera_devices.size():
		settings.set_value("setup", "camera_id", Devices.camera_id(_camera_devices[_source.to_int()]))
		settings.set_value("setup", "camera_name", _camera_devices[_source.to_int()].get("name", ""))
	elif _source != "":
		settings.set_value("setup", "camera_id", "")
		settings.set_value("setup", "camera_name", "")


func _open_camera(source: String) -> bool:
	if core.is_camera_open() and source == _open_source:
		return true
	_set_status("Opening camera…")
	_simulated = source == "sim"
	if not core.open_camera(source, 1280, 720):
		_open_source = ""
		_set_status(core.camera_error(), true)
		return false
	_open_source = source
	if status_label.text == "Opening camera…":
		_set_status("")
	return true


func _show_projector(screen: int) -> void:
	projector.native_size = _native_size(screen)
	var m := _monitor(screen)
	projector.target_rect = Rect2i(m.rect) if not m.is_empty() else Rect2i()
	projector.show_on_screen(screen)


## A screen's real pixel size. Godot scales screen sizes by the main screen's DPI on
## Windows, so a 1080p projector next to a 200% laptop panel shows up as 3840 × 2160.
func _native_size(screen: int) -> Vector2i:
	var g := DisplayServer.screen_get_size(screen)
	var m := _monitor(screen)
	if not m.is_empty():
		return Rect2i(m.rect).size
	if core == null or g.x <= 0 or g.y <= 0:
		return g
	return g



static func _is_still_file(source: String) -> bool:
	return not source.contains("://") and source.get_extension().to_lower() in ["jpg", "jpeg", "png"]


# ---------------------------------------------------------------- step 2: position camera

func _show_place_step() -> void:
	_set_step(Step.PLACE)
	_clear_panel()
	_heading("Position the camera")
	_paragraph("The projector now shows a white grid. Move the camera until the whole grid is inside its view and the outline turns green.")
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	panel.add_child(row)
	hint_icon = TextureRect.new()
	hint_icon.custom_minimum_size = Vector2(56, 56)
	hint_icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	hint_icon.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(hint_icon)
	hint_text = Label.new()
	hint_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint_text.add_theme_font_size_override("font_size", 20)
	row.add_child(hint_text)

	var delay_row := HBoxContainer.new()
	panel.add_child(delay_row)
	var dl := Label.new()
	dl.text = "Pattern delay (ms)"
	dl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	delay_row.add_child(dl)
	pattern_delay = SpinBox.new()
	pattern_delay.min_value = 100
	pattern_delay.max_value = 2000
	pattern_delay.step = 50
	pattern_delay.value = settings.get_value("setup", "pattern_delay", 350)
	pattern_delay.tooltip_text = "Wait after each pattern before capturing. Raise it for Wi-Fi cameras with lag."
	delay_row.add_child(pattern_delay)

	start_button = _button("Start calibration", true, _on_start_calibration)
	start_button.disabled = true
	_button("Start anyway", false, _on_start_calibration)
	_button("Back", false, _show_connect_step)

	# Record what the camera sees with the projector black, then show the placement grid.
	projector.show_black()
	await get_tree().create_timer(0.6).timeout
	core.capture_ambient()
	var res := projector.resolution()
	projector.show_image(core.placement_pattern(res.x, res.y))


func _update_placement() -> void:
	var r: Dictionary = core.analyze_placement()
	var first: Dictionary = r.hints[0]
	var ready: bool = r.get("ready", false)
	hint_icon.texture = UI.icon(HINT_ICONS.get(first.kind, "help"), 48)
	hint_icon.modulate = UI.GOOD if ready else UI.WARN
	var lines := PackedStringArray()
	for h in r.hints:
		lines.append(h.text)
	hint_text.text = "\n".join(lines)
	hint_text.add_theme_color_override("font_color", Color(0.45, 0.95, 0.55) if ready else Color(1.0, 0.8, 0.4))
	camera_view.set_corners(r.get("corners", []), Color(0.3, 0.9, 0.4) if ready else Color(1.0, 0.7, 0.2))
	start_button.disabled = not ready


# ---------------------------------------------------------------- step 3: capture patterns

func _on_start_calibration() -> void:
	settings.set_value("setup", "pattern_delay", pattern_delay.value)
	settings.save(settings_path)
	var delay_s: float = pattern_delay.value / 1000.0
	_set_step(Step.CAPTURE)
	_clear_panel()
	_heading("Calibrating")
	_paragraph("Keep the camera and projector still. This takes under a minute. Press Esc to cancel.")
	progress = ProgressBar.new()
	progress.custom_minimum_size = Vector2(0, 28)
	panel.add_child(progress)
	camera_view.set_corners([], Color.WHITE)

	var res := projector.resolution()
	core.calibration_begin(res.x, res.y)
	var count: int = core.calibration_pattern_count()
	progress.max_value = count

	# Fixed exposure keeps brightness comparable between patterns.
	projector.show_image(core.calibration_pattern(0))
	await get_tree().create_timer(1.0).timeout
	if not core.set_auto_exposure(false):
		_set_status("This camera won't lock exposure; calibration usually still works.")

	_capturing = true
	_cancel_capture = false
	for i in count:
		if _cancel_capture:
			_capturing = false
			_set_status("Calibration cancelled.")
			core.set_auto_exposure(true)
			_show_place_step()
			return
		projector.show_image(core.calibration_pattern(i))
		# Wait for the projector to show it, then for two fresh camera frames taken after that.
		await get_tree().create_timer(delay_s).timeout
		var target: int = core.get_frame_id() + 2
		var waited := 0.0
		while core.get_frame_id() < target and waited < 3.0:
			await get_tree().process_frame
			waited += get_process_delta_time()
		if not core.calibration_capture(target):
			_capturing = false
			_set_status("The camera stopped sending frames during calibration. %s" % core.camera_error(), true)
			core.set_auto_exposure(true)
			_show_place_step()
			return
		progress.value = i + 1
	_capturing = false

	projector.show_black()
	_paragraph("Solving…")
	await get_tree().process_frame
	var result: Dictionary = core.calibration_solve()
	core.set_auto_exposure(true)
	if not result.ok:
		_set_status(result.get("error", "Calibration failed."), true)
		_show_place_step()
		return
	_save_calibration()
	_show_result_step(result)


# ---------------------------------------------------------------- step 4: result

func _show_result_step(result: Dictionary) -> void:
	_set_step(Step.RESULT)
	_clear_panel()
	var rms: float = result.get("rms_error", 0.0)
	var coverage: float = result.get("coverage", 0.0)
	var filled: float = result.get("filled", 0.0)
	var known := coverage + filled
	var good := rms < 2.0 and known > 0.8
	_heading("Calibration done" if good else "Calibration needs another try")
	var lines := "Alignment error: %.2f projector pixels\nMeasured: %d%% of the projection" % [rms, roundi(coverage * 100)]
	if filled > 0.005:
		lines += "\nFilled in from measurements next to it: %d%%" % roundi(filled * 100)
	lines += "\nEstimated (not seen by the camera): %d%%" % roundi(maxf(0.0, 1.0 - known) * 100)
	_paragraph(lines)
	if known <= 0.8:
		_paragraph("Parts of the projection weren't visible to the camera. They use an estimate, which can be off on non-flat surfaces.")
	_paragraph("The projector shows the measured area in green. Saved, so you won't need to redo this unless the camera or projector moves.")
	if projector.visible:
		projector.show_image(core.calibration_coverage_image())
	_button("Start creating", true, _start_map_step.bind(true))
	_button("Calibrate again", false, func():
		if core.is_camera_open():
			_show_place_step()
		else:
			_show_connect_step())


## Recomputes projector outlines from the camera ones, so a new calibration applies to old objects.
func _remap_objects() -> void:
	scene.projector_size = Vector2i(core.calibration_info().projector_size) if _use_calibration else projector.resolution()
	update_area()
	for o in scene.objects:
		map_object(o)


## The projectable area for the current still and calibration (see ProjectableArea).
func update_area() -> void:
	area = null
	if _use_calibration and core and core.has_calibration():
		var still_size := scene.image_size
		if _still != null:
			still_size = _still.get_size()
		if still_size.x > 0:
			area = ProjectableArea.from_calibration(core, still_size)


## Derives an object's outlines from its stored camera outline: "clip" (cut to the projector's
## area), "view" (the editor canvas) and "projector". An object entirely outside the area is
## marked "outside" and hidden; its stored outline is never changed, so nothing is lost.
func map_object(o: Dictionary) -> void:
	o.erase("clip")
	o.erase("outside")
	if o.camera.size() < 3 or scene.image_size.x < 1 or scene.image_size.y < 1:
		o.view = o.camera
		return
	var shape: PackedVector2Array = o.camera
	if area != null:
		if not area.contains(o.camera):
			shape = area.clip(o.camera)
			if shape.is_empty():
				o.outside = true
				o.view = PackedVector2Array()
				o.projector = _camera_to_projector(o.camera)  # stays valid for saving
				return
			o.clip = shape
		o.view = area.view_points(shape)
	else:
		o.view = shape
	o.projector = _camera_to_projector(shape)


## Number of objects hidden because they lie outside the projector's area.
func outside_count() -> int:
	var n := 0
	for o in scene.objects:
		if o.get("outside", false):
			n += 1
	return n


## The picture Gemini gets: only the projectable area, straightened, or the whole still when
## not calibrated. Outlines found in it map back with to_camera_outline().
func gemini_image() -> Image:
	if area != null and _still != null:
		return area.view_image(core, _still)
	return _still


## Outline in gemini_image() pixels -> a clean outline in still pixels.
func to_camera_outline(outline: PackedVector2Array) -> PackedVector2Array:
	if area == null:
		return outline
	return core.polygon_to_outline(area.camera_points(outline), scene.image_size)


## Still pixels -> projector pixels: through the calibration, or stretched when not calibrated.
func _camera_to_projector(points: PackedVector2Array) -> PackedVector2Array:
	if _use_calibration:
		return core.outline_to_projector(points, scene.image_size, scene.projector_size)
	var stretched := PackedVector2Array()
	for p: Vector2 in points:
		stretched.append(p * Vector2(scene.projector_size) / Vector2(scene.image_size))
	return stretched


# ---------------------------------------------------------------- Create mode

func _start_map_step(use_calibration: bool) -> void:
	if core == null:
		return
	# The editor works from the saved picture, so the camera is only needed for a new one.
	if not core.is_camera_open() and _source != "" and not _source.begins_with("@"):
		_open_camera(_source)
	core.set_auto_exposure(true)
	_use_calibration = use_calibration and core.has_calibration()
	var screens := DisplayServer.get_screen_count()
	if screens > 1 and _screen < screens and _screen != DisplayServer.window_get_current_screen() \
			and (projector.native_size == Vector2i.ZERO or projector.current_screen != _screen or not projector.is_really_shown()):
		_show_projector_checked(_screen)
	_show_map_step()


func _show_map_step() -> void:
	_set_step(Step.MAP)
	if scene.objects.is_empty():
		scene.load_file(scene_path)
	if _still != null and scene.image_size.x < 1:
		scene.image_size = _still.get_size()
	_remap_objects()
	editor.open()
	if _use_calibration and scene.projector_size != projector.resolution():
		editor._say("The calibration was made for a %d × %d projector, but it is now %d × %d. Recalibrate so effects line up."
			% [scene.projector_size.x, scene.projector_size.y, projector.resolution().x, projector.resolution().y], true)
	elif not _use_calibration:
		editor._say("Not calibrated: effects are stretched over the projector and won't line up with real objects. Calibrating also limits the picture to the projector's area. Recalibrate at the bottom right.")
	elif area != null and area.partly_outside:
		editor._say("Part of the projection is outside the camera's view, so that strip of the picture is black. Turn the camera or move it back to see all of it.")
	elif outside_count() > 0:
		editor._say("%d object%s outside the projector's area, so %s hidden. They come back if the projector or camera is moved to cover them." % [
			outside_count(), " is" if outside_count() == 1 else "s are", "it is" if outside_count() == 1 else "they are"])


## Lights the scene with the projector and takes a fresh picture. False if the camera failed.
func take_still() -> bool:
	if _taking_still:
		return false
	if core == null or (not core.is_camera_open() and not _open_camera(_source)):
		_set_status("No camera is open. Connect one in Setup.", true)
		return false
	_taking_still = true
	_set_status("Taking a picture…")
	if not _is_still_file(_open_source):
		projector.show_image(_white_image())
		await get_tree().create_timer(1.0).timeout
		var target: int = core.get_frame_id() + 2
		var waited := 0.0
		while core.get_frame_id() < target and waited < 3.0:
			await get_tree().process_frame
			waited += get_process_delta_time()
		if core.get_frame_id() < target:
			_taking_still = false
			_set_status("The camera stopped sending pictures. %s" % core.camera_error(), true)
			return false
	var frame: Image = core.get_camera_frame()
	_taking_still = false
	if frame == null:
		_set_status("The camera hasn't sent a picture yet. Try again.", true)
		return false
	_still = frame
	_still.save_png(still_path)
	camera_view.set_frame(_still)
	if scene.objects.is_empty():
		scene.image_size = _still.get_size()
	_set_status("Picture taken.")
	return true


## Where the show goes, for the editor's status bar: {"ok", "text", "help"}.
func output_status() -> Dictionary:
	var screens := DisplayServer.get_screen_count()
	if screens < 2:
		return {"ok": false, "text": "No projector found: plug it in, then Win+P → Extend",
			"help": "Windows sees only one screen. If the projector is plugged in, Windows is probably duplicating this screen: press Win+P and choose Extend. Then press Recalibrate if the projector moved."}
	var mirrored := _mirrored_monitor()
	if not mirrored.is_empty():
		return {"ok": false, "text": "Projector is duplicating this screen: Win+P → Extend",
			"help": "Windows shows the same picture on both screens, so the show can't go to the projector alone. Press Win+P and choose Extend."}
	if not projector.visible:
		return {"ok": false, "text": "Projector output is off: press Recalibrate to set it up",
			"help": "The output window isn't open. Setup picks the projector's screen."}
	if not projector.is_really_shown():
		return {"ok": false, "text": "Projector window isn't showing on screen %d" % (projector.current_screen + 1),
			"help": "Windows hid the output window. The app tries to show it again; if this stays, press Recalibrate and Connect."}
	if projector.current_screen == DisplayServer.window_get_current_screen():
		return {"ok": false, "text": "Output is on this screen, not the projector",
			"help": "Pick the projector's screen in Setup, or move this window to the other screen."}
	var res := projector.resolution()
	var cal := ""
	if _use_calibration and core.has_calibration():
		cal = "  ·  calibrated"
	else:
		cal = "  ·  not calibrated"
	var pname := Devices.monitor_name(_monitor(projector.current_screen), projector.current_screen)
	return {"ok": true, "text": "%s  ·  %d × %d%s" % [pname, res.x, res.y, cal],
		"help": "The show goes to screen %d at its full resolution." % (projector.current_screen + 1)}


func recalibrate() -> void:
	_show_connect_step()


func remember_show(show: String) -> void:
	settings.set_value("create", "show", show)
	settings.save(settings_path)


func _save_scene() -> void:
	var err := scene.save(scene_path)
	if err != OK:
		_set_status("Couldn't save the objects (%s)." % error_string(err), true)


func _white_image() -> Image:
	var res := projector.resolution()
	var img := Image.create(res.x, res.y, false, Image.FORMAT_RGB8)
	img.fill(Color.WHITE)
	return img
