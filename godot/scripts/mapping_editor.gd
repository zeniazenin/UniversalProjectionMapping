## The mapping editor: pick, draw or describe an object, then stack effects on it.
##
## Main hands it the two side panels and the camera view. The left panel lists the objects and
## adds new ones; the right panel holds the selected object's effect layers and the show
## controls. The projector shows MappingRenderer's output live the whole time.
class_name MappingEditor
extends Node

const SHOWS_DIR := "user://shows"
const AUTOSAVE_DELAY := 1.0

var main: Node              # main.gd: core, projector, scene, scanner, camera_view, status
var renderer: MappingRenderer
var selected: Dictionary = {}
var blackout := false
var show_selection := true
var busy := false

var _left: VBoxContainer
var _right: VBoxContainer
var _object_list: ItemList
var _name_edit: LineEdit
var _draw_hint: Label
var _find_edit: LineEdit
var _describe_edit: LineEdit
var _replace_check: CheckBox
var _layer_box: VBoxContainer
var _title: Label
var _play_button: Button
var _blackout_button: Button
var _show_name: LineEdit
var _show_list: OptionButton
var _busy_bar: ProgressBar
var _autosave: Timer
var _sim_accum := 0.0
var _open := false


func _init() -> void:
	renderer = MappingRenderer.new()
	renderer.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(renderer)
	_autosave = Timer.new()
	_autosave.one_shot = true
	_autosave.wait_time = AUTOSAVE_DELAY
	_autosave.timeout.connect(func(): main._save_scene())
	add_child(_autosave)


func open(left: VBoxContainer, right: VBoxContainer) -> void:
	_left = left
	_right = right
	_open = true
	var view: CameraView = main.camera_view
	if not view.object_clicked.is_connected(_on_object_clicked):
		view.object_clicked.connect(_on_object_clicked)
		view.shape_finished.connect(_on_shape_finished)
	view.tool = CameraView.Tool.SELECT
	renderer.core = main.core
	renderer.set_projector_size(main.projector.resolution())
	renderer.set_scene_image(projector_still())
	renderer.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	if not _has(selected):
		selected = main.scene.objects[0] if not main.scene.objects.is_empty() else {}
	_build_left()
	_build_right()
	_left.show()
	rebuild()
	_show_output()


func close() -> void:
	if not _open:
		return
	_open = false
	main.camera_view.tool = CameraView.Tool.NONE
	main.camera_view.selected = -1
	renderer.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if _autosave.time_left > 0:
		_autosave.stop()
		main._save_scene()
	if _left:
		_left.hide()


## The camera still as the projector sees it, for effects that move the object's picture.
func projector_still() -> Image:
	var still: Image = main._still
	if still == null:
		return null
	var res: Vector2i = main.projector.resolution()
	if main._use_calibration and main.core.has_calibration():
		var cam: Vector2i = Vector2i(main.core.calibration_info().camera_size)
		var img: Image = still
		if img.get_size() != cam:
			img = still.duplicate()
			img.resize(cam.x, cam.y)
		var warped: Image = main.core.warp_camera_image_to_projector(img)
		if warped:
			if warped.get_size() != res:
				warped.resize(res.x, res.y)
			return warped
	var stretched: Image = still.duplicate()
	stretched.resize(res.x, res.y)
	return stretched


## Rebuilds the render after objects or layers change, and saves soon after.
func rebuild() -> void:
	renderer.rebuild(main.scene.objects)
	renderer.set_highlight(selected.projector if show_selection and _has(selected) else PackedVector2Array())
	main.camera_view.selected = _index(selected)
	main.camera_view.set_objects(main.scene.objects)
	_autosave.start()


func toggle_blackout() -> void:
	blackout = not blackout
	_show_output()


func select(o: Dictionary) -> void:
	selected = o
	_refresh_objects()
	_build_right()
	rebuild()


func _process(delta: float) -> void:
	if not _open or not main._simulated:
		return
	# The simulated camera "sees" whatever the projector shows.
	_sim_accum += delta
	if _sim_accum >= 0.2:
		_sim_accum = 0.0
		main.core.sim_set_projected(renderer.grab_image() if not blackout else null)


func _show_output() -> void:
	if blackout:
		main.projector.show_black()
	else:
		main.projector.show_texture(renderer.get_texture(), main.scene.brightness)
	if _blackout_button:
		_blackout_button.text = "Resume output" if blackout else "Blackout (B)"


# ---------------------------------------------------------------- left: objects

func _build_left() -> void:
	_clear(_left)
	_heading(_left, "Objects")
	_object_list = ItemList.new()
	_object_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_object_list.custom_minimum_size = Vector2(0, 160)
	_object_list.item_selected.connect(func(i: int): select(main.scene.objects[i]))
	_left.add_child(_object_list)
	_name_edit = LineEdit.new()
	_name_edit.placeholder_text = "Name of the selected object"
	_name_edit.text_changed.connect(func(t: String):
		if _has(selected):
			selected.label = t
			_object_list.set_item_text(_index(selected), _item_text(selected))
			_title.text = t
			main.camera_view.queue_redraw()
			_autosave.start())
	_left.add_child(_name_edit)
	var row := HBoxContainer.new()
	_left.add_child(row)
	_small_button(row, "Hide / show", func():
		if _has(selected):
			selected.visible = not selected.visible
			_refresh_objects()
			rebuild())
	_small_button(row, "Delete", func():
		var i := _index(selected)
		if i >= 0:
			main.scene.objects.remove_at(i)
			selected = main.scene.objects[mini(i, main.scene.objects.size() - 1)] if not main.scene.objects.is_empty() else {}
			select(selected))

	_heading(_left, "Add an object")
	_paragraph(_left, "Draw its outline on the still, or describe it and let Gemini find it.")
	var draw_row := HBoxContainer.new()
	_left.add_child(draw_row)
	_small_button(draw_row, "Draw polygon", _start_drawing.bind(CameraView.Tool.POLYGON))
	_small_button(draw_row, "Draw freehand", _start_drawing.bind(CameraView.Tool.LASSO))
	_draw_hint = _paragraph(_left, "")
	_draw_hint.hide()
	_find_edit = LineEdit.new()
	_find_edit.placeholder_text = "e.g. the vase on the left shelf"
	_find_edit.text_submitted.connect(func(_t): _on_find())
	_left.add_child(_find_edit)
	_small_button(_left, "Find it", _on_find)
	_small_button(_left, "Take a new still", func(): main._on_map_capture())
	_busy_bar = ProgressBar.new()
	_busy_bar.indeterminate = true
	_busy_bar.show_percentage = false
	_busy_bar.custom_minimum_size = Vector2(0, 10)
	_busy_bar.hide()
	_left.add_child(_busy_bar)
	_refresh_objects()


func _refresh_objects() -> void:
	if _object_list == null:
		return
	_object_list.clear()
	for o in main.scene.objects:
		var i := _object_list.add_item(_item_text(o))
		_object_list.set_item_custom_fg_color(i, o.color if o.visible else Color(0.5, 0.5, 0.55))
	var s := _index(selected)
	if s >= 0:
		_object_list.select(s)
		_name_edit.text = selected.label
	else:
		_name_edit.text = ""


func _item_text(o: Dictionary) -> String:
	var n: int = o.get("layers", []).size()
	var fx := "" if n == 0 else ("  · %d effect%s" % [n, "" if n == 1 else "s"])
	return "%s%s%s" % [o.label, fx, "" if o.visible else "  (hidden)"]


func _start_drawing(tool: CameraView.Tool) -> void:
	if main._still == null:
		main._set_status("Take a still first, so there is something to draw on.", true)
		return
	main.camera_view.tool = tool
	_draw_hint.text = ("Click to place points. Drag a point to move it, right-click it to delete it. "
		+ "Double-click, press Enter or click the first point to finish. Esc clears.") if tool == CameraView.Tool.POLYGON \
		else "Hold the mouse button and draw around the object. Let go to finish."
	_draw_hint.show()
	main.camera_view.grab_focus()


func _on_object_clicked(index: int) -> void:
	if _open and index < main.scene.objects.size():
		select(main.scene.objects[index])


func _on_shape_finished(points: PackedVector2Array) -> void:
	main.camera_view.tool = CameraView.Tool.SELECT
	_draw_hint.hide()
	_add_object("Shape %d" % (main.scene.objects.size() + 1), points)


func _add_object(label: String, camera_points: PackedVector2Array) -> void:
	var scene: SceneObjects = main.scene
	var still: Image = main._still
	if scene.image_size.x < 1 or scene.objects.is_empty():
		scene.image_size = still.get_size()
	# Redraw it as a clean outline (a hand-drawn polygon may cross itself).
	var outline: PackedVector2Array = main.core.polygon_to_outline(camera_points, scene.image_size)
	if outline.size() < 3:
		main._set_status("That shape is too small to use.", true)
		return
	scene.add(label, outline, main._camera_to_projector(outline))
	main._set_status("Added %s. Now give it an effect on the right." % label)
	select(scene.objects[-1])


func _on_find() -> void:
	var text := _find_edit.text.strip_edges()
	if text == "" or busy:
		return
	if main._still == null:
		main._set_status("Take a still first.", true)
		return
	_set_busy(true)
	main._set_status("Looking for \"%s\"…" % text)
	var result: Dictionary = await main.scanner.find_object(main._still, text)
	_set_busy(false)
	if not _open:
		return
	if not result.ok:
		main._set_status(result.error, true)
		return
	_find_edit.text = ""
	_add_object(result.label, result.outline)


# ---------------------------------------------------------------- right: effects and show

func _build_right() -> void:
	if _right == null:
		return
	_clear(_right)
	_title = _heading(_right, selected.label if _has(selected) else "Pick an object")
	if not _has(selected):
		_paragraph(_right, "Click an object on the still or in the list, or add one on the left.")
	else:
		_paragraph(_right, "Describe the effect, or add one from the list. Changes show on the projector right away.")
		_describe_edit = LineEdit.new()
		_describe_edit.placeholder_text = "e.g. make it look like it's melting slowly in blue"
		_describe_edit.text_submitted.connect(func(_t): _on_describe())
		_right.add_child(_describe_edit)
		var row := HBoxContainer.new()
		_right.add_child(row)
		_small_button(row, "Apply description", _on_describe)
		_replace_check = CheckBox.new()
		_replace_check.text = "Replace current effects"
		_replace_check.button_pressed = true
		row.add_child(_replace_check)
		var add := OptionButton.new()
		add.add_item("Add an effect…")
		for e in EffectCatalog.EFFECTS:
			add.add_item(e.name)
			add.set_item_tooltip(add.item_count - 1, e.about)
		add.item_selected.connect(func(i: int):
			if i > 0:
				_add_layers([EffectCatalog.new_layer(EffectCatalog.EFFECTS[i - 1].id)], false)
			add.select(0))
		_right.add_child(add)
		var scroll := ScrollContainer.new()
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_right.add_child(scroll)
		_layer_box = VBoxContainer.new()
		_layer_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_layer_box.add_theme_constant_override("separation", 10)
		scroll.add_child(_layer_box)
		_refresh_layers()
	_build_show_controls()


func _refresh_layers() -> void:
	if _layer_box == null or not is_instance_valid(_layer_box):
		return
	_clear(_layer_box)
	var layers: Array = selected.get("layers", [])
	if layers.is_empty():
		_paragraph(_layer_box, "No effects yet.")
	for i in layers.size():
		_layer_box.add_child(_layer_panel(layers, i))


func _layer_panel(layers: Array, i: int) -> Control:
	var layer: Dictionary = layers[i]
	var spec := EffectCatalog.find(layer.effect)
	var box := VBoxContainer.new()
	var head := HBoxContainer.new()
	box.add_child(head)
	var title := Label.new()
	title.text = "%d. %s" % [i + 1, spec.name]
	title.add_theme_font_size_override("font_size", 17)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.tooltip_text = spec.about
	title.mouse_filter = Control.MOUSE_FILTER_PASS
	head.add_child(title)
	var mute := CheckBox.new()
	mute.text = "Mute"
	mute.button_pressed = layer.muted
	mute.toggled.connect(func(on: bool):
		layer.muted = on
		rebuild())
	head.add_child(mute)
	var up := _small_button(head, "↑", _move_layer.bind(i, -1))
	up.disabled = i == 0
	var down := _small_button(head, "↓", _move_layer.bind(i, 1))
	down.disabled = i == layers.size() - 1
	_small_button(head, "✕", func():
		layers.remove_at(i)
		_layers_changed())

	var color_row := HBoxContainer.new()
	box.add_child(color_row)
	var cl := Label.new()
	cl.text = "Colour"
	cl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	color_row.add_child(cl)
	var picker := ColorPickerButton.new()
	picker.color = layer.color
	picker.edit_alpha = false
	picker.custom_minimum_size = Vector2(90, 28)
	picker.color_changed.connect(func(c: Color):
		layer.color = c
		renderer.apply_layer(layer)
		_autosave.start())
	color_row.add_child(picker)
	_slider(box, EffectCatalog.SPEED, layer.speed, func(v: float): layer.speed = v)
	_slider(box, EffectCatalog.LEVEL, layer.level, func(v: float): layer.level = v)
	for p in spec.params:
		_slider(box, p, layer.params[p.id], func(v: float): layer.params[p.id] = v)
	box.add_child(HSeparator.new())
	# Re-render this layer on every change; sliders give a live preview without a rebuild.
	for s in box.find_children("*", "HSlider", true, false):
		s.value_changed.connect(func(_v): renderer.apply_layer(layer))
	return box


func _slider(parent: Control, spec: Dictionary, value: float, on_change: Callable) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.custom_minimum_size = Vector2(150, 0)
	label.clip_text = true
	row.add_child(label)
	var slider := HSlider.new()
	slider.min_value = spec.min
	slider.max_value = spec.max
	slider.step = (spec.max - spec.min) / 200.0
	slider.value = value
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)
	var show_value := func(v: float): label.text = "%s  %s" % [spec.name, _fmt(v)]
	show_value.call(value)
	slider.value_changed.connect(func(v: float):
		on_change.call(v)
		show_value.call(v)
		_autosave.start())


static func _fmt(v: float) -> String:
	return str(roundi(v)) if absf(v) >= 10.0 else "%.2f" % v


func _move_layer(i: int, by: int) -> void:
	var layers: Array = selected.layers
	var j := i + by
	if j < 0 or j >= layers.size():
		return
	var l = layers[i]
	layers[i] = layers[j]
	layers[j] = l
	_layers_changed()


func _add_layers(new_layers: Array, replace: bool) -> void:
	if not _has(selected):
		return
	if not selected.has("layers"):
		selected.layers = []
	if replace:
		selected.layers.clear()
	selected.layers.append_array(new_layers)
	_layers_changed()


func _layers_changed() -> void:
	_refresh_layers()
	_refresh_objects()
	rebuild()


func _on_describe() -> void:
	var text := _describe_edit.text.strip_edges()
	if text == "" or busy or not _has(selected):
		return
	var target := selected
	_set_busy(true)
	main._set_status("Asking Gemini for \"%s\"…" % text)
	var reply: Dictionary = await main.scanner.send(EffectCatalog.describe_request(text, target.label))
	_set_busy(false)
	if not _open:
		return
	if not reply.ok:
		main._set_status(reply.error, true)
		return
	var parsed := EffectCatalog.parse_describe(reply.text)
	if not parsed.ok:
		main._set_status(parsed.error, true)
		return
	if not is_same(target, selected):
		select(target)
	_add_layers(parsed.layers, _replace_check.button_pressed)
	var names := PackedStringArray()
	for l in parsed.layers:
		names.append(EffectCatalog.find(l.effect).name)
	main._set_status("Applied %s to %s. Adjust them below." % [", ".join(names), target.label])


func _build_show_controls() -> void:
	_right.add_child(HSeparator.new())
	var row := HBoxContainer.new()
	_right.add_child(row)
	_play_button = _small_button(row, "Pause" if renderer.playing else "Play", func():
		renderer.playing = not renderer.playing
		_play_button.text = "Pause" if renderer.playing else "Play")
	_blackout_button = _small_button(row, "", toggle_blackout)
	_blackout_button.text = "Resume output" if blackout else "Blackout (B)"
	var outline_check := CheckBox.new()
	outline_check.text = "Outline selected"
	outline_check.tooltip_text = "Draw a thin line around the selected object on the projector, to check alignment."
	outline_check.button_pressed = show_selection
	outline_check.toggled.connect(func(on: bool):
		show_selection = on
		rebuild())
	row.add_child(outline_check)
	_slider(_right, {"name": "Brightness", "min": 0.0, "max": 1.0}, main.scene.brightness, func(v: float):
		main.scene.brightness = v
		if not blackout:
			main.projector.set_brightness(v))

	var save_row := HBoxContainer.new()
	_right.add_child(save_row)
	_show_name = LineEdit.new()
	_show_name.placeholder_text = "Show name"
	_show_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	save_row.add_child(_show_name)
	_small_button(save_row, "Save show", _on_save_show)
	var load_row := HBoxContainer.new()
	_right.add_child(load_row)
	_show_list = OptionButton.new()
	_show_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	load_row.add_child(_show_list)
	_small_button(load_row, "Load", _on_load_show)
	_fill_show_list()
	_small_button(_right, "Back to scene scan", func(): main._show_scan_step())


func _fill_show_list() -> void:
	_show_list.clear()
	var names := DirAccess.get_files_at(SHOWS_DIR) if DirAccess.dir_exists_absolute(SHOWS_DIR) else PackedStringArray()
	for n in names:
		if n.get_extension() == "json":
			_show_list.add_item(n.get_basename())
	if _show_list.item_count == 0:
		_show_list.add_item("No saved shows")
		_show_list.disabled = true
	else:
		_show_list.disabled = false


func _on_save_show() -> void:
	var show_name := _show_name.text.strip_edges().validate_filename()
	if show_name == "":
		main._set_status("Type a name for the show first.", true)
		return
	DirAccess.make_dir_recursive_absolute(SHOWS_DIR)
	var err: Error = main.scene.save("%s/%s.json" % [SHOWS_DIR, show_name])
	if err != OK:
		main._set_status("Couldn't save the show (%s)." % error_string(err), true)
		return
	main._set_status("Saved show \"%s\"." % show_name)
	_fill_show_list()


func _on_load_show() -> void:
	if _show_list.disabled or _show_list.selected < 0:
		return
	var show_name := _show_list.get_item_text(_show_list.selected)
	if not main.scene.load_file("%s/%s.json" % [SHOWS_DIR, show_name]):
		main._set_status("Couldn't read the show \"%s\"." % show_name, true)
		return
	selected = main.scene.objects[0] if not main.scene.objects.is_empty() else {}
	_show_name.text = show_name
	_build_left()
	_build_right()
	rebuild()
	_show_output()
	main._set_status("Loaded show \"%s\"." % show_name)


# ---------------------------------------------------------------- helpers

func _set_busy(on: bool) -> void:
	busy = on
	if _busy_bar and is_instance_valid(_busy_bar):
		_busy_bar.visible = on


func _has(o: Dictionary) -> bool:
	return _index(o) >= 0


func _index(o: Dictionary) -> int:
	if o.is_empty():
		return -1
	for i in main.scene.objects.size():
		if is_same(main.scene.objects[i], o):
			return i
	return -1


func _clear(box: Control) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()


func _heading(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 20)
	l.clip_text = true
	parent.add_child(l)
	return l


func _paragraph(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", Color(0.78, 0.8, 0.85))
	parent.add_child(l)
	return l


func _small_button(parent: Control, text: String, callback: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 36)
	b.pressed.connect(callback)
	parent.add_child(b)
	return b
