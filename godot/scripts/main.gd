## Control window: setup wizard for connecting the camera and projector, running automatic
## calibration and finding the objects in the scene. The projector gets its own fullscreen window (ProjectorOutput).
extends Control


enum Step { CONNECT, PLACE, CAPTURE, RESULT, SCAN, MAP }

const HINT_ICONS := {
	"turn_left": "←", "turn_right": "→", "tilt_up": "↑", "tilt_down": "↓",
	"move_back": "⤢", "move_closer": "⤡", "focus": "◎", "too_bright": "☀",
	"too_dark": "☾", "not_found": "?", "no_camera": "…", "good": "✓",
}

# Tests point these elsewhere so they never touch real data.
var calibration_path := "user://calibration.pmcal"
var settings_path := "user://settings.cfg"
var scene_path := "user://scene.json"
var still_path := "user://scene_still.png"  # last still, so the mapping editor has one after a restart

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
var left_panel: VBoxContainer  # mapping editor only
var editor: MappingEditor
var status_label: Label
var screen_select: OptionButton
var camera_select: OptionButton
var camera_url: LineEdit
var pattern_delay: SpinBox
var hint_icon: Label
var hint_text: Label
var start_button: Button
var progress: ProgressBar
var capture_button: Button
var detect_button: Button
var busy_row: VBoxContainer
var object_list: VBoxContainer

var _preview_accum := 0.0
var _analysis_accum := 0.0
var _capturing := false
var _simulated := false
var _cancel_capture := false
var _source := "0"           # chosen camera
var _screen := 0             # chosen projector screen, from 0
var _open_source := ""       # what the open camera was opened with
var _camera_names := PackedStringArray()  # local cameras; position N is source "N"
var _last_camera_item := -1
## Open the chosen camera as soon as the Connect step shows, for a live preview. Tests turn it off.
var preview_on_connect_step := true
const FILE_ITEM := "@file"
const URL_ITEM := "@url"
var _still: Image            # the still being scanned; freezes the preview
var _use_calibration := true
var _scan_busy := false
var _scan_token := 0         # goes up when a scan is abandoned, so late answers are dropped


func _ready() -> void:
	settings.load(settings_path)
	# .env wins over what was used last time, so editing it always has an effect at startup.
	_source = Env.get_value("CAMERA_SOURCE", settings.get_value("setup", "camera", "0"))
	_screen = settings.get_value("setup", "screen", 1 if DisplayServer.get_screen_count() > 1 else 0)
	var env_screen := Env.get_value("PROJECTOR_SCREEN")
	if env_screen.is_valid_int():
		_screen = maxi(0, env_screen.to_int() - 1)
	_build_layout()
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

	if not ClassDB.class_exists("ProjectionCore"):
		_set_status("The vision extension isn't built yet. See README: build gdextension, then restart.", true)
		_show_connect_step()
		return
	core = ClassDB.instantiate("ProjectionCore")
	scanner.core = core
	if core.load_calibration(calibration_path):
		var info: Dictionary = core.calibration_info()
		_set_status("Loaded saved calibration (%.2f px error, %d%% measured)." % [info.rms_error, int(info.coverage * 100)])
	_show_connect_step()


func _process(delta: float) -> void:
	if core == null:
		return
	if not core.is_camera_open():
		if _open_source != "":
			# The capture thread gave up (unplugged, or another app holds the camera).
			_open_source = ""
			_set_status(core.camera_error(), true)
		return
	_preview_accum += delta
	if _still == null and _preview_accum >= 1.0 / 15.0:  # 15 fps preview is plenty and keeps the UI light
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
	# Panic key: black out the projector immediately.
	if event is InputEventKey and event.pressed and event.keycode == KEY_B and step == Step.MAP:
		editor.toggle_blackout()
	elif event is InputEventKey and event.pressed and event.keycode == KEY_B:
		projector.show_black()
		_set_status("Projector blacked out. Continue a step to show content again.")
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE and _capturing:
		_cancel_capture = true


# ---------------------------------------------------------------- layout

func _build_layout() -> void:
	var root := PanelContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 20)
	root.add_child(margin)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 16)
	margin.add_child(outer)

	var title := Label.new()
	title.text = "Projection Mapper · Setup"
	title.add_theme_font_size_override("font_size", 26)
	outer.add_child(title)

	var steps_row := HBoxContainer.new()
	steps_row.add_theme_constant_override("separation", 28)
	outer.add_child(steps_row)
	for name in ["1  Connect", "2  Position camera", "3  Calibrate", "4  Check result", "5  Scan scene", "6  Mapping"]:
		var l := Label.new()
		l.text = name
		l.add_theme_font_size_override("font_size", 18)
		steps_row.add_child(l)
		step_labels.append(l)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 20)
	outer.add_child(body)

	camera_view = CameraView.new()
	camera_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	camera_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left_panel = VBoxContainer.new()
	left_panel.custom_minimum_size = Vector2(300, 0)
	left_panel.add_theme_constant_override("separation", 10)
	left_panel.hide()
	body.add_child(left_panel)
	body.add_child(camera_view)

	panel = VBoxContainer.new()
	panel.custom_minimum_size = Vector2(380, 0)
	panel.add_theme_constant_override("separation", 14)
	body.add_child(panel)

	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.add_theme_color_override("font_color", Color(0.7, 0.72, 0.78))
	outer.add_child(status_label)


func _clear_panel() -> void:
	for c in panel.get_children():
		c.queue_free()


func _heading(text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 20)
	panel.add_child(l)


func _paragraph(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", Color(0.78, 0.8, 0.85))
	panel.add_child(l)
	return l


func _button(text: String, primary: bool, callback: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 48)  # large touch targets, same layout works on tablets
	if primary:
		b.add_theme_font_size_override("font_size", 18)
	b.pressed.connect(callback)
	panel.add_child(b)
	return b


func _set_step(s: Step) -> void:
	if s != Step.MAP and editor:
		editor.close()
	step = s
	_scan_token += 1
	_scan_busy = false
	scanner.cancel()
	_still = null
	if s != Step.SCAN:
		camera_view.set_objects([] as Array[Dictionary])
	for i in step_labels.size():
		var active := i == int(s)
		step_labels[i].add_theme_color_override("font_color",
			Color(0.35, 0.75, 1.0) if active else Color(0.5, 0.52, 0.58))


func _set_status(text: String, error := false) -> void:
	status_label.text = text
	status_label.add_theme_color_override("font_color", Color(1, 0.5, 0.45) if error else Color(0.7, 0.72, 0.78))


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
		screen_select.add_item("Screen %d  (%d × %d)%s" % [i + 1, sz.x, sz.y,
			"  · this window" if i == DisplayServer.window_get_current_screen() else ""], i)
	if screen_select.item_count == 0:
		screen_select.add_item("Screen 1", 0)
	screen_select.select(clampi(_screen, 0, screen_select.item_count - 1))
	panel.add_child(screen_select)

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
	refresh.text = "↻"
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

	_button("Connect", true, _on_connect)
	_button("Scan without calibrating", false, _on_scan_uncalibrated)
	if core and core.has_calibration():
		_button("Use saved calibration", false, func(): _show_result_step(core.calibration_info()))
	if core and preview_on_connect_step and _source != "" and _source != URL_ITEM:
		_open_camera(_source)  # live preview straight away


## Rebuilds the camera dropdown: local cameras by name, then the other kinds of source.
func _fill_camera_list() -> void:
	if _camera_names.is_empty() and core:
		_camera_names = core.list_cameras()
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
	settings.set_value("setup", "camera", _source)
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
	_show_projector(screen)
	_set_status("Connected. Projector is %d × %d." % [projector.resolution().x, projector.resolution().y])
	_show_place_step()


## Skips calibration: outlines are stretched over the projector instead of aligned to it.
func _on_scan_uncalibrated() -> void:
	if core == null:
		_set_status("The vision extension isn't loaded, so the camera can't be opened.", true)
		return
	_save_connection()
	_start_scan_step(false)


func _save_connection() -> void:
	_screen = screen_select.get_selected_id()
	if camera_url.visible and camera_url.text.strip_edges() != "":
		_source = camera_url.text.strip_edges()
	settings.set_value("setup", "screen", _screen)
	settings.set_value("setup", "camera", _source)
	settings.save(settings_path)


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
	return true


func _show_projector(screen: int) -> void:
	projector.native_size = _native_size(screen)
	projector.show_on_screen(screen)


## A screen's real pixel size. Godot scales screen sizes by the main screen's DPI on
## Windows, so a 1080p projector next to a 200% laptop panel shows up as 3840 × 2160.
func _native_size(screen: int) -> Vector2i:
	var g := DisplayServer.screen_get_size(screen)
	var g_pos := DisplayServer.screen_get_position(screen)
	if core == null or g.x <= 0 or g.y <= 0:
		return g
	for r: Rect2i in core.monitor_rects():
		var k := float(g.x) / r.size.x
		if k < 1.0 or absf(float(g.y) / r.size.y - k) > 0.01:
			continue
		if Vector2(g_pos).distance_to(Vector2(r.position) * k) <= 4.0:
			return r.size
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
	hint_icon = Label.new()
	hint_icon.add_theme_font_size_override("font_size", 56)
	hint_icon.custom_minimum_size = Vector2(70, 0)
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
	hint_icon.text = HINT_ICONS.get(first.kind, "•")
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
	core.save_calibration(calibration_path)
	_show_result_step(result)


# ---------------------------------------------------------------- step 4: result

func _show_result_step(result: Dictionary) -> void:
	_set_step(Step.RESULT)
	_clear_panel()
	var rms: float = result.get("rms_error", 0.0)
	var coverage: float = result.get("coverage", 0.0)
	var good := rms < 2.0 and coverage > 0.8
	_heading("Calibration done" if good else "Calibration needs another try")
	_paragraph("Alignment error: %.2f projector pixels\nMeasured area: %d%% of the projection" % [rms, int(coverage * 100)])
	if coverage <= 0.8:
		_paragraph("Parts of the projection weren't visible to the camera. They use an estimate, which can be off on non-flat surfaces.")
	_paragraph("The projector shows the measured area in green. Saved, so you won't need to redo this unless the camera or projector moves.")
	if projector.visible:
		projector.show_image(core.calibration_coverage_image())
	_button("Continue to scene scan", true, _start_scan_step.bind(true))
	_button("Open mapping editor", false, _start_map_step.bind(true))
	_button("Recalibrate", false, func():
		if core.is_camera_open():
			_show_place_step()
		else:
			_show_connect_step())


# ---------------------------------------------------------------- step 5: scan scene

func _start_scan_step(use_calibration: bool) -> void:
	if not _open_camera(_source):
		return
	_use_calibration = use_calibration and core.has_calibration()
	var screen := _screen
	if not projector.visible and DisplayServer.get_screen_count() > 1 and screen < DisplayServer.get_screen_count() \
			and screen != DisplayServer.window_get_current_screen():
		_show_projector(screen)
	core.set_auto_exposure(true)
	_show_scan_step()


func _show_scan_step() -> void:
	_set_step(Step.SCAN)
	_clear_panel()
	_heading("Scan the scene")
	_paragraph("Take a still of the scene, then let Gemini find the objects in it. The still is sent to Google when you press Detect objects or Refine."
		+ ("" if _use_calibration else "\n\nNot calibrated: outlines on the projector won't line up with the real objects."))
	capture_button = _button("Capture still", true, _on_capture_still)
	detect_button = _button("Detect objects", true, _on_detect)
	_button("Open mapping editor", true, _start_map_step.bind(_use_calibration))
	busy_row = VBoxContainer.new()
	var spinner := ProgressBar.new()
	spinner.indeterminate = true
	spinner.custom_minimum_size = Vector2(0, 12)
	spinner.show_percentage = false
	busy_row.add_child(spinner)
	panel.add_child(busy_row)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	object_list = VBoxContainer.new()
	object_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(object_list)
	_button("Back", false, func():
		if core.has_calibration() and _use_calibration:
			_show_result_step(core.calibration_info())
		else:
			_show_connect_step())

	if scene.objects.is_empty() and scene.load_file(scene_path) and not scene.objects.is_empty():
		_set_status("Loaded %d saved objects." % scene.objects.size())
	elif not SceneScanner.has_key() and not scanner.transport.is_valid():
		_set_status(SceneScanner.missing_key_message(), true)
	else:
		_set_status("Ready to scan.")
	_remap_objects()
	_objects_changed(false)
	_refresh_object_list()


func _set_scan_busy(busy: bool) -> void:
	_scan_busy = busy
	capture_button.disabled = busy
	detect_button.disabled = busy or _still == null
	busy_row.visible = busy
	for b in object_list.find_children("*", "Button", true, false):
		b.disabled = busy or (b.has_meta("needs_still") and _still == null)


func _on_capture_still() -> void:
	var token := _scan_token
	_still = null
	_set_scan_busy(true)
	_set_status("Taking a still…")
	if not _is_still_file(_open_source):
		# Light the scene with the projector, give auto exposure time to settle, then take a fresh frame.
		projector.show_image(_white_image())
		await get_tree().create_timer(1.0).timeout
		var target: int = core.get_frame_id() + 2
		var waited := 0.0
		while token == _scan_token and core.get_frame_id() < target and waited < 3.0:
			await get_tree().process_frame
			waited += get_process_delta_time()
		if token != _scan_token:
			return
		if core.get_frame_id() < target:
			_objects_changed(false)
			_set_scan_busy(false)
			_set_status("The camera stopped sending frames. %s" % core.camera_error(), true)
			return
	var frame: Image = core.get_camera_frame()
	_objects_changed(false)  # puts the outlines back on the projector
	if frame:
		_still = frame
		_still.save_png(still_path)
		camera_view.set_frame(_still)
		_set_status("Still taken (%d × %d). Press Detect objects to scan it." % [_still.get_width(), _still.get_height()])
	else:
		_set_status("The camera hasn't sent a picture yet. Try again.", true)
	_set_scan_busy(false)


func _on_detect() -> void:
	var token := _scan_token
	var still := _still
	_set_scan_busy(true)
	_set_status("Looking for objects. This can take a minute…")
	var result := await scanner.scan(still)
	if token != _scan_token:
		return
	if result.ok:
		scene.clear()
		scene.image_size = still.get_size()
		for o in result.objects:
			scene.add(o.label, o.outline, PackedVector2Array())
		_remap_objects()
		_objects_changed(true)
		_refresh_object_list()
		if scene.objects.size() > 0:
			_set_status("Found %d objects. Rename, hide or delete them in the list." % scene.objects.size())
	else:
		_set_status(result.error, true)
	_set_scan_busy(false)


func _on_refine(object: Dictionary) -> void:
	var token := _scan_token
	_set_scan_busy(true)
	_set_status("Refining %s with Nano Banana 3…" % object.label)
	var result := await scanner.refine(_still, object.label, object.camera)
	if token != _scan_token:
		return
	if result.ok:
		object.camera = result.outline
		_remap_objects()
		_objects_changed(true)
		_set_status("Refined %s." % object.label)
	else:
		_set_status(result.error, true)
	_set_scan_busy(false)


## Recomputes projector outlines from the camera ones, so a new calibration applies to old objects.
func _remap_objects() -> void:
	scene.projector_size = Vector2i(core.calibration_info().projector_size) if _use_calibration else projector.resolution()
	for o in scene.objects:
		if o.camera.size() < 3 or scene.image_size.x < 1 or scene.image_size.y < 1:
			continue
		o.projector = _camera_to_projector(o.camera)


## Still pixels -> projector pixels: through the calibration, or stretched when not calibrated.
func _camera_to_projector(points: PackedVector2Array) -> PackedVector2Array:
	if _use_calibration:
		return core.outline_to_projector(points, scene.image_size, scene.projector_size)
	var stretched := PackedVector2Array()
	for p: Vector2 in points:
		stretched.append(p * Vector2(scene.projector_size) / Vector2(scene.image_size))
	return stretched


# ---------------------------------------------------------------- step 6: mapping editor

func _start_map_step(use_calibration: bool) -> void:
	# The editor works from the saved still, so a camera is optional here.
	if not core.is_camera_open() and _source != "":
		_open_camera(_source)
	_use_calibration = use_calibration and core.has_calibration()
	var screens := DisplayServer.get_screen_count()
	if screens > 1 and _screen < screens and _screen != DisplayServer.window_get_current_screen() \
			and (projector.native_size == Vector2i.ZERO or projector.current_screen != _screen or not projector.visible):
		_show_projector(_screen)
	_show_map_step()


func _show_map_step() -> void:
	_set_step(Step.MAP)
	_clear_panel()
	if scene.objects.is_empty():
		scene.load_file(scene_path)
	if _still == null and FileAccess.file_exists(still_path):
		_still = Image.load_from_file(ProjectSettings.globalize_path(still_path))
	if _still != null:
		camera_view.set_frame(_still)
		if scene.image_size.x < 1:
			scene.image_size = _still.get_size()
	_remap_objects()
	editor.open(left_panel, panel)
	if _use_calibration and scene.projector_size != projector.resolution():
		_set_status("The calibration was made for a %d × %d projector, but it is now %d × %d. Recalibrate so effects line up."
			% [scene.projector_size.x, scene.projector_size.y, projector.resolution().x, projector.resolution().y], true)
	elif _still == null:
		_set_status("No still yet: press Take a new still on the left.")
	elif scene.objects.is_empty():
		_set_status("No objects yet: draw one or describe it on the left.")
	else:
		_set_status("Pick an object, then describe or add an effect.%s" % ("" if _use_calibration else " Not calibrated: effects won't line up exactly."))


## Takes a fresh still from inside the editor (the projector goes white for a moment).
func _on_map_capture() -> void:
	if not core.is_camera_open() and not _open_camera(_source):
		return
	_set_status("Taking a still…")
	projector.show_image(_white_image())
	await get_tree().create_timer(1.0).timeout
	var target: int = core.get_frame_id() + 2
	var waited := 0.0
	while step == Step.MAP and core.get_frame_id() < target and waited < 3.0:
		await get_tree().process_frame
		waited += get_process_delta_time()
	if step != Step.MAP:
		return
	var frame: Image = core.get_camera_frame()
	if frame == null or core.get_frame_id() < target:
		_set_status("The camera hasn't sent a picture. %s" % core.camera_error(), true)
		editor._show_output()
		return
	_still = frame
	_still.save_png(still_path)
	camera_view.set_frame(_still)
	editor.renderer.set_scene_image(editor.projector_still())
	editor._show_output()
	_set_status("New still taken.")


## Redraws the outlines in the preview and on the projector.
func _objects_changed(save: bool) -> void:
	camera_view.set_objects(scene.objects)
	projector.show_image(scene.render(core))
	if save:
		_save_scene()


func _save_scene() -> void:
	var err := scene.save(scene_path)
	if err != OK:
		_set_status("Couldn't save the objects (%s)." % error_string(err), true)


func _refresh_object_list() -> void:
	for c in object_list.get_children():
		object_list.remove_child(c)
		c.queue_free()
	for o in scene.objects:
		object_list.add_child(_object_row(o))
	_set_scan_busy(_scan_busy)


func _object_row(o: Dictionary) -> Control:
	var row := HBoxContainer.new()
	var swatch := ColorRect.new()
	swatch.color = o.color
	swatch.custom_minimum_size = Vector2(10, 36)
	row.add_child(swatch)
	var label_edit := LineEdit.new()
	label_edit.text = o.label
	label_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label_edit.text_changed.connect(func(t: String):
		o.label = t
		camera_view.queue_redraw()
		_save_scene())
	row.add_child(label_edit)
	var hide_button := Button.new()
	hide_button.text = "Hide" if o.visible else "Show"
	hide_button.pressed.connect(func():
		o.visible = not o.visible
		hide_button.text = "Hide" if o.visible else "Show"
		_objects_changed(true))
	row.add_child(hide_button)
	var refine_button := Button.new()
	refine_button.text = "Refine"
	refine_button.tooltip_text = "Get a more exact outline from Nano Banana 3. Each use is a paid image request."
	refine_button.set_meta("needs_still", true)
	refine_button.pressed.connect(_on_refine.bind(o))
	row.add_child(refine_button)
	var delete_button := Button.new()
	delete_button.text = "Delete"
	delete_button.pressed.connect(func():
		# By identity: two objects can hold equal values.
		for i in scene.objects.size():
			if is_same(scene.objects[i], o):
				scene.objects.remove_at(i)
				break
		_objects_changed(true)
		_refresh_object_list.call_deferred())
	row.add_child(delete_button)
	return row


func _white_image() -> Image:
	var res := projector.resolution()
	var img := Image.create(res.x, res.y, false, Image.FORMAT_RGB8)
	img.fill(Color.WHITE)
	return img
