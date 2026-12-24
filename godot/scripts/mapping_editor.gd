## Create mode: the mapping editor.
##
##   left    objects, with their effect layers nested under them; Scan and Draw
##   centre  the picture of the scene with a live preview of the effects; the prompt box below
##   right   the effect gallery, or the selected effect's settings
##   bottom  play/pause, blackout, brightness, shows, and where the output is going
##
## Everything the user changes goes through _checkpoint() first, so Ctrl+Z undoes it.
## The projector shows `renderer`; the canvas shows `canvas_renderer`, the same effects drawn
## over the still in camera space, which is also where the gallery's hover preview appears.
class_name MappingEditor
extends Node

const SHOWS_DIR := "user://shows"
const AUTOSAVE_DELAY := 1.0
const HISTORY_LIMIT := 100
const THUMB := Vector2i(150, 100)

enum Right { GALLERY, SETTINGS }

var main: Node                       # main.gd
var renderer: MappingRenderer        # the show, at the projector's resolution
var canvas_renderer: MappingRenderer # the editor's preview over the still
var root: Control                    # the whole Create layout; main shows it in Create mode
var selected: Dictionary = {}        # object
var selected_layer: Dictionary = {}  # one of selected.layers, or {}
var right_view := Right.GALLERY
var blackout := false
var locked := false
var show_name := ""                  # last saved or loaded show
var busy := false                    # a Gemini task is running

# history
var _undo: Array = []
var _redo: Array = []
var _last_key := ""
var _last_time := 0

# widgets
var _canvas_slot: Control
var _object_box: VBoxContainer
var _object_count: Label
var _objects_empty: Label
var _scan_button: Button
var _draw_button: MenuButton
var _right_box: VBoxContainer
var _prompt: LineEdit
var _prompt_button: Button
var _task_row: HBoxContainer
var _task_label: Label
var _task_spinner: ProgressBar
var _reply: Label
var _canvas_empty: Control
var _blackout_badge: Control
var _play_button: Button
var _blackout_button: Button
var _brightness: HSlider
var _output_dot: Label
var _output_label: Label
var _shows_button: MenuButton
var _undo_button: Button
var _redo_button: Button
var _lock_button: Button
var _gallery_cards: Array = []       # [{"renderer", "card", "id"}]
var _gallery_grid: GridContainer
var _gallery_scroll: ScrollContainer

var _task_started := 0
var _task_text := ""
var _task_token := 0
var _autosave: Timer
var _sim_accum := 0.0
var _status_accum := 0.0
var _open := false
var _hover_card := ""


func _init() -> void:
	renderer = MappingRenderer.new()
	renderer.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(renderer)
	canvas_renderer = MappingRenderer.new()
	canvas_renderer.outline_key = "view"
	canvas_renderer.set_show_picture(true)
	canvas_renderer.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(canvas_renderer)
	_autosave = Timer.new()
	_autosave.one_shot = true
	_autosave.wait_time = AUTOSAVE_DELAY
	_autosave.timeout.connect(func(): main._save_scene())
	add_child(_autosave)


# ================================================================ open / close

## Builds the layout once; main adds `root` to its window.
func build() -> Control:
	root = UI.vbox(0)
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var body := UI.hbox(0)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(body)
	body.add_child(_build_left())
	body.add_child(_build_centre())
	body.add_child(_build_right())
	root.add_child(_build_bottom())
	root.hide()
	return root


## Toolbar buttons for the top bar (undo, redo, lock), shown only in Create mode.
func build_toolbar() -> Control:
	var bar := UI.hbox(4)
	_undo_button = UI.icon_button("undo", "Undo (Ctrl+Z)")
	_undo_button.pressed.connect(undo)
	bar.add_child(_undo_button)
	_redo_button = UI.icon_button("redo", "Redo (Ctrl+Y)")
	_redo_button.pressed.connect(redo)
	bar.add_child(_redo_button)
	_lock_button = UI.icon_button("unlock", "Lock outlines so nothing moves during a show (L)")
	_lock_button.toggle_mode = true
	_lock_button.toggled.connect(set_locked)
	bar.add_child(_lock_button)
	_update_history_buttons()
	return bar


func open() -> void:
	_open = true
	var view: CameraView = main.camera_view
	_reparent(view, _canvas_slot)
	if not view.object_clicked.is_connected(_on_canvas_click):
		view.object_clicked.connect(_on_canvas_click)
		view.hover_changed.connect(_on_canvas_hover)
		view.shape_finished.connect(_on_shape_finished)
		view.shape_edited.connect(_on_shape_edited)
		view.tool_cancelled.connect(func(): _say(""))
	view.tool = CameraView.Tool.SELECT
	view.corners = []
	renderer.core = main.core
	canvas_renderer.core = main.core
	renderer.set_projector_size(main.projector.resolution())
	renderer.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	canvas_renderer.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	set_still(main._still)
	if not _has(selected):
		selected = {}
		selected_layer = {}
	root.show()
	_refresh_all()
	_show_output()
	_update_output_status()


func close() -> void:
	if not _open:
		return
	_open = false
	cancel_task()
	var view: CameraView = main.camera_view
	view.tool = CameraView.Tool.NONE
	view.selected = -1
	view.hovered = -1
	view.display_texture = null
	view.warp = PackedFloat64Array()
	view.unwarp = PackedFloat64Array()
	renderer.render_target_update_mode = SubViewport.UPDATE_DISABLED
	canvas_renderer.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_set_gallery_live(false)
	if _autosave.time_left > 0:
		_autosave.stop()
		main._save_scene()
	root.hide()


func is_open() -> bool:
	return _open


## A new picture of the scene: the canvas, the canvas preview, and the projector's warped copy.
func set_still(still: Image) -> void:
	var view: CameraView = main.camera_view
	if still == null:
		view.display_texture = null
		_canvas_empty.show()
		renderer.set_scene_image(null)
		return
	_canvas_empty.hide()
	# Calibrated: only the projector's area, straightened to the projector's shape.
	var area: ProjectableArea = main.area
	var picture := still
	if area != null:
		picture = area.view_image(main.core, still)
	if picture == null:
		picture = still
		area = null
	view.warp = area.to_view if area != null else PackedFloat64Array()
	view.unwarp = area.to_camera if area != null else PackedFloat64Array()
	view.set_frame(picture)
	canvas_renderer.set_projector_size(picture.get_size())
	canvas_renderer.set_scene_image(picture)
	view.display_texture = canvas_renderer.get_texture()
	renderer.set_scene_image(projector_still())
	# Spreading effects (flames above an object) stop softly where the projector can't reach.
	canvas_renderer.set_area(area.view_points(area.polygon) if area != null else PackedVector2Array())
	renderer.set_area(main._camera_to_projector(area.polygon) if area != null else PackedVector2Array())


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


# ================================================================ layout: left

func _build_left() -> Control:
	var p := UI.panel(UI.SURFACE, 0, Vector4(16, 16, 12, 16))
	p.custom_minimum_size = Vector2(264, 0)
	var v := UI.vbox(12)
	p.add_child(v)
	var head := UI.hbox(8)
	v.add_child(head)
	head.add_child(UI.label("Objects", UI.FONT_TITLE))
	_object_count = UI.label("", UI.FONT_SMALL, UI.TEXT_FAINT)
	_object_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_object_count.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_object_count)

	var actions := UI.hbox(8)
	v.add_child(actions)
	_scan_button = UI.button("Scan", "scan", "", "Take a picture and let Gemini find the objects in it")
	_scan_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scan_button.pressed.connect(scan_scene)
	actions.add_child(_scan_button)
	_draw_button = MenuButton.new()
	_draw_button.text = "Draw"
	_draw_button.icon = UI.icon("polygon")
	_draw_button.flat = false
	_draw_button.tooltip_text = "Draw an outline by hand (P: corners, F: freehand)"
	_draw_button.custom_minimum_size = Vector2(UI.TARGET, UI.TARGET)
	_draw_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var menu := _draw_button.get_popup()
	menu.add_icon_item(UI.icon("polygon"), "Corners  (P)", 0)
	menu.add_icon_item(UI.icon("lasso"), "Freehand  (F)", 1)
	menu.id_pressed.connect(func(id: int): start_drawing(CameraView.Tool.POLYGON if id == 0 else CameraView.Tool.LASSO))
	actions.add_child(_draw_button)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	var list := UI.vbox(8)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	_object_box = UI.vbox(2)
	_object_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_child(_object_box)
	_objects_empty = UI.label("", UI.FONT, UI.TEXT_DIM, true)
	_objects_empty.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_child(_objects_empty)
	return p


func _refresh_objects() -> void:
	for c in _object_box.get_children():
		_object_box.remove_child(c)
		c.queue_free()
	var objects: Array[Dictionary] = main.scene.objects
	var shown := 0
	for o in objects:
		if o.get("outside", false):
			continue
		shown += 1
		_object_box.add_child(_object_row(o))
		for layer in o.get("layers", []):
			_object_box.add_child(_layer_row(o, layer))
	var outside: int = objects.size() - shown
	if outside > 0:
		var note := UI.label("%d outside the projector's area, hidden. They come back if the projector or camera is moved to cover them." % outside,
			UI.FONT_SMALL, UI.TEXT_FAINT, true)
		note.custom_minimum_size = Vector2(0, 0)
		_object_box.add_child(note)
	_object_count.text = "%d" % shown if shown > 0 else ""
	_objects_empty.visible = shown == 0
	if busy and _task_text.begins_with("Scanning"):
		_objects_empty.text = "Scanning… the objects Gemini finds will appear here."
	elif main._still == null:
		_objects_empty.text = "Take a picture of the scene first, then scan it or draw on it."
	else:
		_objects_empty.text = "No objects yet.\n\nPress Scan to find them, Draw one by hand, or type what to find in the box under the picture."
	_scan_button.disabled = locked or busy
	_draw_button.disabled = locked or main._still == null


func _row_style(state: String) -> StyleBoxFlat:
	match state:
		"selected":
			return UI.box(UI.ACCENT_DARK, 8, Color(UI.ACCENT, 0.7), Vector4(10, 0, 4, 0))
		"hover":
			return UI.box(UI.HOVER, 8, Color.TRANSPARENT, Vector4(10, 0, 4, 0))
	return UI.box(Color.TRANSPARENT, 8, Color.TRANSPARENT, Vector4(10, 0, 4, 0))


func _object_row(o: Dictionary) -> Control:
	var is_sel := is_same(o, selected)
	var idx := _index(o)
	var hovered: bool = main.camera_view.hovered == idx
	var row := PanelContainer.new()
	row.custom_minimum_size = Vector2(0, UI.TARGET)
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.add_theme_stylebox_override("panel", _row_style("selected" if is_sel and selected_layer.is_empty() else ("hover" if hovered or is_sel else "")))
	var h := UI.hbox(10)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(h)
	var dot := ColorRect.new()
	dot.color = o.color if o.visible else UI.TEXT_FAINT
	dot.custom_minimum_size = Vector2(10, 10)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(dot)
	var name_label := UI.label(o.label if o.label != "" else "(no name)", UI.FONT, UI.TEXT if o.visible else UI.TEXT_FAINT)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(name_label)
	var eye := UI.icon_button("eye" if o.visible else "eye_off", "Hide from the projector" if o.visible else "Show on the projector")
	eye.custom_minimum_size = Vector2(36, 36)
	eye.pressed.connect(func():
		_checkpoint("visible")
		o.visible = not o.visible
		_changed())
	h.add_child(eye)
	row.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			select(o))
	row.mouse_entered.connect(func(): _hover_object(idx))
	row.mouse_exited.connect(func(): _hover_object(-1))
	return row


func _layer_row(o: Dictionary, layer: Dictionary) -> Control:
	var spec := EffectCatalog.find(layer.effect)
	var is_sel := is_same(layer, selected_layer)
	var row := PanelContainer.new()
	row.custom_minimum_size = Vector2(0, 36)
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.add_theme_stylebox_override("panel", _row_style("selected" if is_sel else ""))
	var h := UI.hbox(8)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(h)
	var indent := Control.new()
	indent.custom_minimum_size = Vector2(12, 0)
	indent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(indent)
	var ic := TextureRect.new()
	ic.texture = UI.icon("sparkle", 16)
	ic.modulate = UI.TEXT_FAINT if layer.muted else Color(layer.color, 1.0).lerp(UI.TEXT, 0.3)
	ic.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(ic)
	var name_label := UI.label(spec.name + ("  (muted)" if layer.muted else ""), UI.FONT_SMALL, UI.TEXT_FAINT if layer.muted else UI.TEXT_DIM)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(name_label)
	var eye := UI.icon_button("eye_off" if layer.muted else "eye", "Unmute (M)" if layer.muted else "Mute (M)")
	eye.custom_minimum_size = Vector2(32, 32)
	eye.pressed.connect(func():
		_checkpoint("mute")
		layer.muted = not layer.muted
		_changed())
	h.add_child(eye)
	row.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			select(o, layer))
	var idx := _index(o)
	row.mouse_entered.connect(func(): _hover_object(idx))
	row.mouse_exited.connect(func(): _hover_object(-1))
	return row


func _hover_object(idx: int) -> void:
	main.camera_view.hovered = idx
	main.camera_view.queue_redraw()


# ================================================================ layout: centre

func _build_centre() -> Control:
	var v := UI.vbox(0)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas_slot = Control.new()
	_canvas_slot.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_canvas_slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas_slot.custom_minimum_size = Vector2(360, 220)
	v.add_child(_canvas_slot)

	# Shown over the canvas while the projector is blacked out.
	var badge_box := MarginContainer.new()
	badge_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	badge_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	badge_box.add_theme_constant_override("margin_top", 12)
	badge_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var badge := UI.panel(Color(UI.DANGER, 0.92), 18, Vector4(16, 8, 16, 8))
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var badge_row := UI.hbox(8)
	var badge_icon := TextureRect.new()
	badge_icon.texture = UI.icon("blackout", 20)
	badge_icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	badge_row.add_child(badge_icon)
	badge_row.add_child(UI.label("Blackout: the projector is dark. Press B to bring it back.", UI.FONT_SMALL, UI.TEXT))
	badge.add_child(badge_row)
	badge_box.add_child(badge)
	badge_box.hide()
	_blackout_badge = badge_box
	_canvas_slot.add_child(badge_box)

	# Shown over the canvas when there's no picture yet.
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas_slot.add_child(center)
	_canvas_empty = center
	var card := UI.panel(UI.RAISED, 12, Vector4(24, 24, 24, 24))
	card.custom_minimum_size = Vector2(340, 0)
	center.add_child(card)
	var cv := UI.vbox(12)
	card.add_child(cv)
	cv.add_child(UI.label("No picture of the scene yet", UI.FONT_TITLE))
	cv.add_child(UI.label("The camera takes one while the projector lights the room. You place objects and effects on it.", UI.FONT, UI.TEXT_DIM, true))
	var take := UI.button("Take a picture", "camera", "PrimaryButton")
	take.pressed.connect(take_picture)
	cv.add_child(take)
	var setup := UI.button("Set up camera and projector", "settings")
	setup.pressed.connect(func(): main.set_mode("setup"))
	cv.add_child(setup)

	# The one prompt box.
	var prompt_bar := UI.panel(UI.BG, 0, Vector4(16, 12, 16, 12))
	v.add_child(prompt_bar)
	var pv := UI.vbox(8)
	prompt_bar.add_child(pv)
	var row := UI.hbox(8)
	pv.add_child(row)
	_prompt = LineEdit.new()
	_prompt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_prompt.custom_minimum_size = Vector2(0, UI.TARGET)
	_prompt.right_icon = UI.icon("sparkle")
	_prompt.text_submitted.connect(func(_t): submit_prompt())
	_prompt.tooltip_text = "Describe an object to find, an effect for the selected object, or both. Enter sends it."
	row.add_child(_prompt)
	_prompt_button = UI.button("Go", "", "PrimaryButton", "Send (Enter)")
	_prompt_button.custom_minimum_size = Vector2(88, UI.TARGET)
	_prompt_button.pressed.connect(func():
		if busy:
			cancel_task()
		else:
			submit_prompt())
	row.add_child(_prompt_button)
	_task_row = UI.hbox(8)
	_task_row.hide()
	pv.add_child(_task_row)
	_task_spinner = ProgressBar.new()
	_task_spinner.indeterminate = true
	_task_spinner.show_percentage = false
	_task_spinner.custom_minimum_size = Vector2(64, 6)
	_task_spinner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_task_row.add_child(_task_spinner)
	_task_label = UI.label("", UI.FONT_SMALL, UI.TEXT_DIM)
	_task_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_task_label.clip_text = true
	_task_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_task_row.add_child(_task_label)
	_reply = UI.label("", UI.FONT_SMALL, UI.TEXT_DIM, true)
	_reply.hide()
	pv.add_child(_reply)
	return v


func _update_prompt_placeholder() -> void:
	if _has(selected):
		_prompt.placeholder_text = "Describe an effect for %s, e.g. melt slowly in deep blue" % selected.label
	elif main.scene.objects.is_empty():
		_prompt.placeholder_text = "Describe an object to find, e.g. the vase on the left shelf"
	else:
		_prompt.placeholder_text = "Name an object and an effect, e.g. make the armchair glow red"


## Shows a reply under the prompt box, and in main's status line.
func _say(text: String, error := false) -> void:
	_reply.text = text
	_reply.visible = text != ""
	_reply.add_theme_color_override("font_color", UI.DANGER if error else UI.TEXT_DIM)
	if text != "":
		main.status_label.text = text


# ================================================================ layout: right

func _build_right() -> Control:
	var p := UI.panel(UI.SURFACE, 0, Vector4(16, 16, 16, 16))
	p.custom_minimum_size = Vector2(328, 0)
	_right_box = UI.vbox(12)
	p.add_child(_right_box)
	_build_gallery()
	return p


func _refresh_right() -> void:
	for c in _right_box.get_children():
		_right_box.remove_child(c)
		if c != _gallery_scroll:
			c.queue_free()
	if not _has(selected):
		_right_box.add_child(UI.label("Effects", UI.FONT_TITLE))
		_right_box.add_child(UI.label("Select an object to give it an effect: click it on the picture or in the list.", UI.FONT, UI.TEXT_DIM, true))
		_right_box.add_child(_gallery_scroll)
		_set_gallery_live(true)
		return
	# Object name, editable.
	var head := UI.hbox(4)
	var name_edit := LineEdit.new()
	name_edit.text = selected.label
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.add_theme_font_size_override("font_size", UI.FONT + 2)
	name_edit.tooltip_text = "Rename this object"
	name_edit.text_changed.connect(func(t: String):
		_checkpoint("rename")
		selected.label = t
		_refresh_objects()
		_update_prompt_placeholder()
		main.camera_view.queue_redraw()
		_autosave.start())
	head.add_child(name_edit)
	var edit := UI.icon_button("edit", "Adjust the outline's corners (E)")
	edit.disabled = locked
	edit.pressed.connect(edit_shape)
	head.add_child(edit)
	var del := UI.icon_button("trash", "Delete this object (Delete). Ctrl+Z brings it back.")
	del.disabled = locked
	del.pressed.connect(delete_selected)
	head.add_child(del)
	_right_box.add_child(head)

	if right_view == Right.SETTINGS and not selected_layer.is_empty():
		_set_gallery_live(false)
		_right_box.add_child(_layer_settings(selected_layer))
		var add := UI.button("Add another effect", "plus")
		add.pressed.connect(func():
			right_view = Right.GALLERY
			_refresh_right())
		_right_box.add_child(add)
	else:
		var row := UI.hbox(8)
		var layers: Array = selected.get("layers", [])
		if not layers.is_empty():
			var back := UI.icon_button("back", "Back to the effect's settings")
			back.pressed.connect(func():
				right_view = Right.SETTINGS
				if selected_layer.is_empty():
					selected_layer = layers[-1]
				_refresh_all())
			row.add_child(back)
		var hint := UI.label("Pick an effect. Hover to preview it on the picture." if layers.is_empty() else "Add an effect on top.", UI.FONT_SMALL, UI.TEXT_DIM, true)
		hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(hint)
		_right_box.add_child(row)
		_right_box.add_child(_gallery_scroll)
		_set_gallery_live(true)


func _layer_settings(layer: Dictionary) -> Control:
	var spec := EffectCatalog.find(layer.effect)
	var layers: Array = selected.layers
	var i := layers.find(layer)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# A gutter on the right, so the scrollbar never covers slider values.
	var gutter := MarginContainer.new()
	gutter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gutter.add_theme_constant_override("margin_right", 14)
	scroll.add_child(gutter)
	var v := UI.vbox(12)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gutter.add_child(v)
	var head := UI.hbox(0)
	v.add_child(head)
	var title := UI.label(spec.name, UI.FONT + 2)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(title)
	var mute := UI.icon_button("eye_off" if layer.muted else "eye", "Unmute (M)" if layer.muted else "Mute (M)")
	mute.pressed.connect(func():
		_checkpoint("mute")
		layer.muted = not layer.muted
		_changed())
	head.add_child(mute)
	var up := UI.icon_button("up", "Move down the stack (drawn under the others)")
	up.disabled = i <= 0
	up.pressed.connect(_move_layer.bind(-1))
	head.add_child(up)
	var down := UI.icon_button("down", "Move up the stack (drawn on top)")
	down.disabled = i < 0 or i >= layers.size() - 1
	down.pressed.connect(_move_layer.bind(1))
	head.add_child(down)
	var del := UI.icon_button("trash", "Remove this effect. Ctrl+Z brings it back.")
	del.pressed.connect(delete_selected_layer)
	head.add_child(del)
	v.add_child(UI.label(spec.about, UI.FONT_SMALL, UI.TEXT_DIM, true))

	var color_row := UI.hbox(8)
	var cl := UI.label("Colour", UI.FONT_SMALL, UI.TEXT_DIM)
	cl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	color_row.add_child(cl)
	var picker := ColorPickerButton.new()
	picker.color = layer.color
	picker.edit_alpha = false
	picker.custom_minimum_size = Vector2(96, 36)
	picker.focus_mode = Control.FOCUS_NONE
	picker.color_changed.connect(func(c: Color):
		_checkpoint("color")
		layer.color = c
		_apply(layer)
		_autosave.start())
	color_row.add_child(picker)
	v.add_child(color_row)
	_slider(v, EffectCatalog.SPEED, layer.speed, func(x: float): layer.speed = x, layer)
	_slider(v, EffectCatalog.LEVEL, layer.level, func(x: float): layer.level = x, layer)
	# Spread first: how far the effect may leave its object is the one people look for.
	var params: Array = spec.params.filter(func(p): return p.id == "spread")
	params.append_array(spec.params.filter(func(p): return p.id != "spread"))
	for p in params:
		_slider(v, p, layer.params[p.id], func(x: float): layer.params[p.id] = x, layer)
	return scroll


func _slider(parent: Control, spec: Dictionary, value: float, on_change: Callable, layer := {}) -> HSlider:
	var box := UI.vbox(0)
	parent.add_child(box)
	var row := UI.hbox(8)
	box.add_child(row)
	var name_label := UI.label(spec.name, UI.FONT_SMALL, UI.TEXT_DIM)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)
	var fmt := func(x: float) -> String: return _fmt_param(spec, x)
	var shown := UI.label(fmt.call(value), UI.FONT_SMALL, UI.TEXT)
	row.add_child(shown)
	var slider := HSlider.new()
	slider.min_value = spec.min
	slider.max_value = spec.max
	slider.step = (spec.max - spec.min) / 200.0
	slider.value = value
	slider.custom_minimum_size = Vector2(0, 28)
	slider.focus_mode = Control.FOCUS_NONE
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(slider)
	if spec.has("low"):
		# Words at both ends, so the scale explains itself ("stays inside" .. "far").
		var ends := UI.hbox(8)
		var lo := UI.label(spec.low, UI.FONT_SMALL, UI.TEXT_DIM)
		lo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ends.add_child(lo)
		ends.add_child(UI.label(spec.high, UI.FONT_SMALL, UI.TEXT_DIM))
		box.add_child(ends)
		slider.tooltip_text = "How far the effect may go beyond the object, as a share of its size. All the way left keeps it inside the object."
	var key := "slider:%d" % slider.get_instance_id()
	slider.value_changed.connect(func(x: float):
		_checkpoint(key)
		on_change.call(x)
		shown.text = fmt.call(x)
		if not layer.is_empty():
			_apply(layer)
		_autosave.start())
	return slider


static func _fmt_param(spec: Dictionary, v: float) -> String:
	if spec.get("id") == "spread":
		return "Inside" if v < 0.005 else "%d%%" % roundi(v * 100.0)
	return _fmt(v)


static func _fmt(v: float) -> String:
	return str(roundi(v)) if absf(v) >= 10.0 else "%.2f" % v


# ---------------------------------------------------------------- the gallery

func _build_gallery() -> void:
	_gallery_scroll = ScrollContainer.new()
	_gallery_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_gallery_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_gallery_grid = GridContainer.new()
	_gallery_grid.columns = 2
	_gallery_grid.add_theme_constant_override("h_separation", 8)
	_gallery_grid.add_theme_constant_override("v_separation", 8)
	_gallery_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gallery_scroll.add_child(_gallery_grid)
	var sample := _sample_picture()
	var shape := PackedVector2Array()
	for k in 28:
		var a := TAU * k / 28.0
		var rr := 1.0 + 0.08 * sin(a * 3.0)
		shape.append(Vector2(THUMB) + Vector2(cos(a) * THUMB.x * 0.55, sin(a) * THUMB.y * 0.6) * rr)
	for e in EffectCatalog.EFFECTS:
		var r := MappingRenderer.new()
		r.render_target_update_mode = SubViewport.UPDATE_DISABLED
		r.set_show_picture(true)
		add_child(r)
		r.set_projector_size(THUMB * 2)
		r.set_scene_image(sample)
		var layer := EffectCatalog.new_layer(e.id)
		r.set_meta("object", {"label": e.name, "visible": true, "projector": shape, "layers": [layer]})
		var card := Button.new()
		card.custom_minimum_size = Vector2(0, THUMB.y + 40)
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.tooltip_text = "%s: %s\nHover to preview it on the picture, click to apply it." % [e.name, e.about]
		card.focus_mode = Control.FOCUS_NONE
		var cv := UI.vbox(6)
		cv.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cv.set_anchors_preset(Control.PRESET_FULL_RECT)
		cv.offset_left = 6
		cv.offset_top = 6
		cv.offset_right = -6
		cv.offset_bottom = -8
		card.add_child(cv)
		var thumb := TextureRect.new()
		thumb.texture = r.get_texture()
		thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		thumb.stretch_mode = TextureRect.STRETCH_SCALE
		thumb.size_flags_vertical = Control.SIZE_EXPAND_FILL
		thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cv.add_child(thumb)
		var name_label := UI.label(e.name, UI.FONT_SMALL, UI.TEXT)
		name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		name_label.clip_text = true
		name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		cv.add_child(name_label)
		var id: String = e.id
		card.pressed.connect(func(): apply_effect(id))
		card.mouse_entered.connect(func(): _preview_effect(id))
		card.mouse_exited.connect(func(): _preview_effect(""))
		_gallery_grid.add_child(card)
		_gallery_cards.append({"renderer": r, "card": card, "id": id})


func _set_gallery_live(on: bool) -> void:
	for c in _gallery_cards:
		var r: MappingRenderer = c.renderer
		if on and r.layer_count() == 0 and main and main.core:
			r.core = main.core
			r.rebuild([r.get_meta("object")] as Array[Dictionary])
		r.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on and _open else SubViewport.UPDATE_DISABLED
		c.card.modulate = Color.WHITE if _has(selected) else Color(1, 1, 1, 0.55)
	if not on:
		_preview_effect("")


## A dim room with a wooden object in the middle, for the gallery's previews.
static func _sample_picture() -> Image:
	var w := THUMB.x * 2
	var h := THUMB.y * 2
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var noise := FastNoiseLite.new()
	noise.frequency = 0.08
	for y in h:
		for x in w:
			var u := float(x) / w
			var v := float(y) / h
			var c := Color(0.09, 0.095, 0.11).lerp(Color(0.16, 0.15, 0.14), 1.0 - v) * (1.0 - 0.4 * absf(u - 0.5))
			var d := Vector2((u - 0.5) / 0.275, (v - 0.5) / 0.3).length()
			if d < 1.08:
				var grain := 0.5 + 0.5 * sin(x * 0.22 + noise.get_noise_2d(x * 0.3, y) * 6.0)
				c = Color(0.42, 0.27, 0.16).lerp(Color(0.62, 0.43, 0.26), grain) * (1.05 - 0.35 * v)
			c = c + Color(1, 1, 1) * noise.get_noise_2d(x * 3.0, y * 3.0) * 0.02
			img.set_pixel(x, y, c)
	return img


func _preview_effect(id: String) -> void:
	if id == _hover_card:
		return
	_hover_card = id
	if id == "" or not _has(selected):
		canvas_renderer.preview = {}
	else:
		canvas_renderer.preview = {"object": selected, "layer": EffectCatalog.new_layer(id)}
	if _open:
		canvas_renderer.rebuild(main.scene.objects)


# ================================================================ layout: bottom

func _build_bottom() -> Control:
	var p := UI.panel(UI.SURFACE, 0, Vector4(12, 6, 12, 6))
	var h := UI.hbox(8)
	p.add_child(h)
	_play_button = UI.button("", "pause", "FlatButton", "Pause the effects (Space)")
	_play_button.pressed.connect(toggle_play)
	h.add_child(_play_button)
	_blackout_button = UI.button("Blackout", "blackout", "FlatButton", "Black out the projector (B)")
	_blackout_button.toggle_mode = true
	_blackout_button.toggled.connect(func(on: bool):
		if on != blackout:
			toggle_blackout())
	h.add_child(_blackout_button)
	var sun := TextureRect.new()
	sun.texture = UI.icon("sun")
	sun.modulate = UI.TEXT_DIM
	sun.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	sun.tooltip_text = "Brightness of the whole show"
	h.add_child(sun)
	_brightness = HSlider.new()
	_brightness.min_value = 0
	_brightness.max_value = 1
	_brightness.step = 0.01
	_brightness.custom_minimum_size = Vector2(120, UI.TARGET)
	_brightness.focus_mode = Control.FOCUS_NONE
	_brightness.tooltip_text = "Brightness of the whole show"
	_brightness.value_changed.connect(func(v: float):
		_checkpoint("brightness")
		main.scene.brightness = v
		if not blackout:
			main.projector.set_brightness(v)
		_autosave.start())
	h.add_child(_brightness)
	_shows_button = MenuButton.new()
	_shows_button.text = "Shows"
	_shows_button.icon = UI.icon("layers")
	_shows_button.flat = false
	for st in ["normal", "disabled"]:
		_shows_button.add_theme_stylebox_override(st, UI.box(Color.TRANSPARENT, 8, Color.TRANSPARENT, Vector4(10, 10, 10, 10)))
	_shows_button.add_theme_stylebox_override("hover", UI.box(UI.HOVER, 8, Color.TRANSPARENT, Vector4(10, 10, 10, 10)))
	_shows_button.add_theme_color_override("font_color", UI.TEXT_DIM)
	_shows_button.add_theme_color_override("icon_normal_color", UI.TEXT_DIM)
	_shows_button.tooltip_text = "Save this show under a name, or open a saved one. Changes are saved as you go."
	_shows_button.custom_minimum_size = Vector2(UI.TARGET, UI.TARGET)
	_shows_button.about_to_popup.connect(_fill_shows_menu)
	_shows_button.get_popup().id_pressed.connect(_on_shows_menu)
	h.add_child(_shows_button)
	h.add_child(UI.spacer())
	_output_dot = UI.label("●", UI.FONT_SMALL, UI.GOOD)
	_output_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(_output_dot)
	_output_label = UI.label("", UI.FONT_SMALL, UI.TEXT_DIM)
	_output_label.clip_text = true
	_output_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_output_label.custom_minimum_size = Vector2(120, 0)
	_output_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_output_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_output_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_output_label.mouse_filter = Control.MOUSE_FILTER_PASS
	h.add_child(_output_label)
	var recal := UI.button("Recalibrate", "settings", "FlatButton", "Measure camera and projector again (after moving either)")
	recal.pressed.connect(func(): main.recalibrate())
	h.add_child(recal)
	return p


func _update_output_status() -> void:
	var s: Dictionary = main.output_status()
	var state := "Blacked out" if blackout else ("Paused" if not renderer.playing else "Live")
	if s.ok:
		_output_label.text = "%s  ·  %s" % [s.text, state]
		_output_dot.add_theme_color_override("font_color", UI.TEXT_FAINT if blackout else (UI.WARN if not renderer.playing else UI.GOOD))
		_output_label.add_theme_color_override("font_color", UI.TEXT_DIM)
	else:
		_output_label.text = s.text
		_output_dot.add_theme_color_override("font_color", UI.WARN)
		_output_label.add_theme_color_override("font_color", UI.WARN)
	_output_label.tooltip_text = s.get("help", _output_label.text)


# ================================================================ refresh

func _refresh_all() -> void:
	_refresh_objects()
	_refresh_right()
	_update_prompt_placeholder()
	_brightness.set_value_no_signal(main.scene.brightness)
	_play_button.icon = UI.icon("pause" if renderer.playing else "play")
	_blackout_button.set_pressed_no_signal(blackout)
	_update_history_buttons()
	_rebuild_renders()


func _rebuild_renders() -> void:
	renderer.rebuild(main.scene.objects)
	canvas_renderer.rebuild(main.scene.objects)
	var view: CameraView = main.camera_view
	view.selected = _index(selected)
	view.set_objects(main.scene.objects)


## After any edit: redraw lists and renders, and save soon.
func _changed() -> void:
	_refresh_all()
	_autosave.start()


func _apply(layer: Dictionary) -> void:
	renderer.apply_layer(layer)
	canvas_renderer.apply_layer(layer)


# ================================================================ selection

func select(o: Dictionary, layer: Dictionary = {}) -> void:
	selected = o if _has(o) else {}
	if not layer.is_empty():
		selected_layer = layer
	elif _has(o) and not o.get("layers", []).is_empty():
		selected_layer = o.layers[-1]
	else:
		selected_layer = {}
	right_view = Right.SETTINGS if not selected_layer.is_empty() else Right.GALLERY
	_refresh_all()


func _on_canvas_click(index: int) -> void:
	if not _open:
		return
	if index < 0:
		select({})
	elif index < main.scene.objects.size():
		select(main.scene.objects[index])


func _on_canvas_hover(_index: int) -> void:
	_refresh_objects()


# ================================================================ edits

func apply_effect(id: String) -> void:
	if not _has(selected):
		_say("Select an object first: click it on the picture or in the list.", true)
		return
	_checkpoint("add")
	var layer := EffectCatalog.new_layer(id)
	if not selected.has("layers"):
		selected.layers = []
	selected.layers.append(layer)
	selected_layer = layer
	right_view = Right.SETTINGS
	_hover_card = ""
	canvas_renderer.preview = {}
	_say("Added %s to %s. Adjust it on the right." % [EffectCatalog.find(id).name, selected.label])
	_changed()


func _add_layers(target: Dictionary, layers: Array, replace: bool) -> void:
	if not _has(target):
		return
	if not target.has("layers"):
		target.layers = []
	if replace:
		target.layers.clear()
	target.layers.append_array(layers)
	selected = target
	selected_layer = layers[-1] if not layers.is_empty() else {}
	right_view = Right.SETTINGS if not selected_layer.is_empty() else Right.GALLERY
	_changed()


func _move_layer(by: int) -> void:
	var layers: Array = selected.layers
	var i := layers.find(selected_layer)
	var j := i + by
	if i < 0 or j < 0 or j >= layers.size():
		return
	_checkpoint("move")
	layers[i] = layers[j]
	layers[j] = selected_layer
	_changed()


func delete_selected_layer() -> void:
	if selected_layer.is_empty():
		return
	_checkpoint("delete layer")
	var effect_name: String = EffectCatalog.find(selected_layer.effect).name
	selected.layers.erase(selected_layer)
	selected_layer = selected.layers[-1] if not selected.layers.is_empty() else {}
	right_view = Right.SETTINGS if not selected_layer.is_empty() else Right.GALLERY
	_say("Removed %s. Ctrl+Z brings it back." % effect_name)
	_changed()


func delete_selected() -> void:
	var i := _index(selected)
	if i < 0:
		return
	if locked:
		_say("Outlines are locked. Unlock them (L) to delete.", true)
		return
	_checkpoint("delete")
	var label: String = selected.label
	main.scene.objects.remove_at(i)
	selected = {}
	selected_layer = {}
	_say("Deleted %s. Ctrl+Z brings it back." % label)
	_changed()


func start_drawing(tool: CameraView.Tool) -> void:
	if locked:
		_say("Outlines are locked. Unlock them (L) to draw.", true)
		return
	if main._still == null:
		_say("Take a picture first, so there is something to draw on.", true)
		return
	main.camera_view.tool = tool
	main.camera_view.grab_focus()
	_say("")


func edit_shape() -> void:
	if not _has(selected):
		return
	if locked:
		_say("Outlines are locked. Unlock them (L) to adjust.", true)
		return
	main.camera_view.edit_shape(selected.get("clip", selected.camera))
	main.camera_view.grab_focus()


func _on_shape_finished(points: PackedVector2Array) -> void:
	var o := _add_object("Shape %d" % (main.scene.objects.size() + 1), points)
	if not o.is_empty():
		o.drawn = true
		_say("Added %s. Rename it on the right, then pick an effect." % o.label)


func _on_shape_edited(points: PackedVector2Array) -> void:
	if not _has(selected):
		return
	var outline: PackedVector2Array = main.core.polygon_to_outline(points, main.scene.image_size)
	if outline.size() < 3:
		_say("That outline is too small to use.", true)
		return
	_checkpoint("edit shape")
	selected.camera = outline
	main.map_object(selected)
	_say("Outline updated.")
	_changed()


func _add_object(label: String, camera_points: PackedVector2Array, layers := []) -> Dictionary:
	var scene: SceneObjects = main.scene
	if scene.image_size.x < 1 or scene.objects.is_empty():
		scene.image_size = main._still.get_size()
	# Redraw it as a clean outline (a hand-drawn polygon may cross itself).
	var outline: PackedVector2Array = main.core.polygon_to_outline(camera_points, scene.image_size)
	if outline.size() < 3:
		_say("That shape is too small to use.", true)
		return {}
	_checkpoint("add object")
	scene.add(label, outline, PackedVector2Array())
	var o: Dictionary = scene.objects[-1]
	main.map_object(o)
	o.layers = layers
	selected = o
	selected_layer = layers[-1] if not layers.is_empty() else {}
	right_view = Right.SETTINGS if not layers.is_empty() else Right.GALLERY
	_changed()
	return o


func set_locked(on: bool) -> void:
	locked = on
	_lock_button.set_pressed_no_signal(on)
	_lock_button.icon = UI.icon("lock" if on else "unlock")
	_lock_button.tooltip_text = ("Outlines are locked: they can't be moved, drawn or deleted. Click to unlock (L)" if on
		else "Lock outlines so nothing moves during a show (L)")
	if on and main.camera_view.tool in [CameraView.Tool.POLYGON, CameraView.Tool.LASSO, CameraView.Tool.EDIT]:
		main.camera_view.cancel_tool()
	_say("Outlines locked. Effects can still be changed." if on else "Outlines unlocked.")
	_refresh_all()


# ================================================================ undo

func _snapshot() -> Dictionary:
	return {"objects": main.scene.objects.duplicate(true), "selected": _index(selected),
		"layer": selected.get("layers", []).find(selected_layer) if _has(selected) else -1,
		"brightness": main.scene.brightness}


## Saves the state before an edit. Repeats of the same kind of edit within a second (a slider
## drag, typing a name) share one step.
func _checkpoint(key: String) -> void:
	var now := Time.get_ticks_msec()
	if key == _last_key and now - _last_time < 1000:
		_last_time = now
		return
	_last_key = key
	_last_time = now
	_undo.append(_snapshot())
	if _undo.size() > HISTORY_LIMIT:
		_undo.pop_front()
	_redo.clear()
	_update_history_buttons()


func undo() -> void:
	if _undo.is_empty():
		_say("Nothing to undo.")
		return
	_redo.append(_snapshot())
	_restore(_undo.pop_back())
	_say("Undone.")


func redo() -> void:
	if _redo.is_empty():
		_say("Nothing to redo.")
		return
	_undo.append(_snapshot())
	_restore(_redo.pop_back())
	_say("Redone.")


func _restore(s: Dictionary) -> void:
	_last_key = ""
	var list: Array[Dictionary] = []
	for o in s.objects:
		list.append(o.duplicate(true))
	main.scene.objects = list
	main.scene.brightness = s.brightness
	if not blackout:
		main.projector.set_brightness(s.brightness)
	selected = list[s.selected] if s.selected >= 0 and s.selected < list.size() else {}
	var layers: Array = selected.get("layers", [])
	selected_layer = layers[s.layer] if s.layer >= 0 and s.layer < layers.size() else {}
	right_view = Right.SETTINGS if not selected_layer.is_empty() else Right.GALLERY
	_changed()


func _update_history_buttons() -> void:
	if _undo_button:
		_undo_button.disabled = _undo.is_empty()
		_redo_button.disabled = _redo.is_empty()


# ================================================================ show controls

func toggle_play() -> void:
	renderer.playing = not renderer.playing
	canvas_renderer.playing = renderer.playing
	_play_button.icon = UI.icon("pause" if renderer.playing else "play")
	_play_button.tooltip_text = ("Pause the effects (Space)" if renderer.playing else "Play the effects (Space)")
	_update_output_status()


func toggle_blackout() -> void:
	blackout = not blackout
	_blackout_button.set_pressed_no_signal(blackout)
	_blackout_badge.visible = blackout
	_blackout_badge.move_to_front()
	_show_output()
	_update_output_status()


func _show_output() -> void:
	if blackout:
		main.projector.show_black()
	else:
		main.projector.show_texture(renderer.get_texture(), main.scene.brightness)


func _fill_shows_menu() -> void:
	var m := _shows_button.get_popup()
	m.clear()
	m.add_icon_item(UI.icon("plus"), "Save show as…", 0)
	var names := saved_shows()
	if not names.is_empty():
		m.add_separator("Open a saved show")
	for i in names.size():
		m.add_item(names[i] + ("   (current)" if names[i] == show_name else ""), 100 + i)
		m.set_item_metadata(m.item_count - 1, names[i])


func saved_shows() -> PackedStringArray:
	var out := PackedStringArray()
	if DirAccess.dir_exists_absolute(SHOWS_DIR):
		for n in DirAccess.get_files_at(SHOWS_DIR):
			if n.get_extension() == "json":
				out.append(n.get_basename())
	return out


func _on_shows_menu(id: int) -> void:
	if id == 0:
		_ask_show_name()
		return
	var m := _shows_button.get_popup()
	load_show(m.get_item_metadata(m.get_item_index(id)))


func _ask_show_name() -> void:
	var d := ConfirmationDialog.new()
	d.title = "Save show"
	d.ok_button_text = "Save"
	var v := UI.vbox(8)
	v.add_child(UI.label("Name"))
	var edit := LineEdit.new()
	edit.text = show_name
	edit.placeholder_text = "e.g. Living room, Friday party"
	edit.custom_minimum_size = Vector2(320, UI.TARGET)
	v.add_child(edit)
	d.add_child(v)
	d.register_text_enter(edit)
	d.confirmed.connect(func():
		save_show(edit.text)
		d.queue_free())
	d.canceled.connect(d.queue_free)
	main.add_child(d)
	d.popup_centered()
	edit.grab_focus()


func save_show(title: String) -> bool:
	var clean := title.strip_edges().validate_filename()
	if clean == "":
		_say("Type a name for the show first.", true)
		return false
	DirAccess.make_dir_recursive_absolute(SHOWS_DIR)
	var err: Error = main.scene.save("%s/%s.json" % [SHOWS_DIR, clean])
	if err != OK:
		_say("Couldn't save the show (%s)." % error_string(err), true)
		return false
	show_name = clean
	main.remember_show(clean)
	_say("Saved the show as \"%s\"." % clean)
	return true


func load_show(title: String) -> bool:
	var scene := SceneObjects.new()
	if not scene.load_file("%s/%s.json" % [SHOWS_DIR, title]):
		_say("Couldn't open the show \"%s\". The file may be damaged." % title, true)
		return false
	_checkpoint("load")
	main.scene.objects = scene.objects
	main.scene.brightness = scene.brightness
	if scene.image_size.x > 0:
		main.scene.image_size = scene.image_size
	main._remap_objects()
	selected = {}
	selected_layer = {}
	show_name = title
	main.remember_show(title)
	_show_output()
	_say("Opened \"%s\". Ctrl+Z goes back to what you had." % title)
	_changed()
	return true


# ================================================================ Gemini: scan and the prompt box

func scan_scene() -> void:
	if busy or locked:
		return
	if not await take_picture():
		return
	var token := _begin_task("Scanning the scene")
	var result: Dictionary = await main.scanner.scan(main.gemini_image())
	if not _end_task(token):
		return
	if not result.ok:
		_say(result.error, true)
		return
	_checkpoint("scan")
	# Keep objects that already have effects or were drawn by hand; replace the rest.
	var kept: Array[Dictionary] = []
	for o in main.scene.objects:
		if not o.get("layers", []).is_empty() or o.get("drawn", false):
			kept.append(o)
	var kept_n := kept.size()
	main.scene.objects = kept
	main.scene.image_size = main._still.get_size()
	for o in result.objects:
		var outline: PackedVector2Array = main.to_camera_outline(o.outline)
		if outline.size() >= 3:
			main.scene.add(o.label, outline, PackedVector2Array())
	main._remap_objects()
	selected = {}
	selected_layer = {}
	var n: int = result.objects.size()
	_say("Found %d object%s%s. Click one to give it an effect." % [n, "" if n == 1 else "s",
		(", and kept %d you had given effects or drawn" % kept_n) if kept_n > 0 else ""])
	_changed()


## Asks Nano Banana for a more exact outline of the selected object, from the projector's area
## only. Costs a paid request; no button yet.
func refine_selected() -> void:
	if busy or not _has(selected) or main._still == null:
		return
	var image: Image = main.gemini_image()
	var shape: PackedVector2Array = selected.get("clip", selected.camera)
	var outline: PackedVector2Array = main.area.view_points(shape) if main.area != null else shape
	var token := _begin_task("Refining %s" % selected.label)
	var result: Dictionary = await main.scanner.refine(image, selected.label, outline)
	if not _end_task(token):
		return
	if not result.ok:
		_say(result.error, true)
		return
	_checkpoint("refine")
	selected.camera = main.to_camera_outline(result.outline)
	main.map_object(selected)
	_say("Outline of %s refined." % selected.label)
	_changed()


## Lights the scene with the projector and takes a fresh picture. False if the camera failed.
func take_picture() -> bool:
	var ok: bool = await main.take_still()
	if ok:
		main._remap_objects()
		set_still(main._still)
		_refresh_objects()
		_show_output()
	return ok


func submit_prompt() -> void:
	var text := _prompt.text.strip_edges()
	if text == "" or busy:
		return
	if main._still == null and not _has(selected):
		_say("Take a picture first, so Gemini can look for objects in it.", true)
		return
	var target := selected
	var labels := PackedStringArray()
	for o in main.scene.objects:
		labels.append(o.label)
	var token := _begin_task("Working out \"%s\"" % text.left(48))
	var reply: Dictionary = await main.scanner.send(EffectCatalog.command_request(
		text, target.label if _has(target) else "", labels))
	if not _end_task(token, false):
		return
	if not reply.ok:
		_finish_task()
		_say(reply.error, true)
		return
	var cmd := EffectCatalog.parse_command(reply.text)
	if not cmd.ok:
		_finish_task()
		_say(cmd.error, true)
		return
	var understood: String = cmd.summary if cmd.summary != "" else text
	var kind: String = cmd.kind
	if kind == "existing":
		target = {}
		for o in main.scene.objects:
			if o.label.to_lower() == cmd.name.to_lower():
				target = o
		if target.is_empty():
			kind = "find"
	if kind in ["selected", "none"] and not _has(target):
		_finish_task()
		_say("Understood: %s. Select an object first, or name one." % understood, true)
		return
	if kind == "find":
		if main._still == null:
			_finish_task()
			_say("Take a picture first, so Gemini can look for \"%s\"." % cmd.name, true)
			return
		_task_text = "Finding \"%s\" in the picture" % cmd.name
		var found: Dictionary = await main.scanner.find_object(main.gemini_image(), cmd.name)
		if not _end_task(token):
			return
		if not found.ok:
			_say(found.error, true)
			return
		var o := _add_object(found.label, main.to_camera_outline(found.outline), cmd.layers)
		if o.is_empty():
			return
		_prompt.text = ""
		_say("Understood: %s. Found %s%s." % [understood, found.label,
			(" and added " + _names(cmd.layers)) if not cmd.layers.is_empty() else "; pick an effect on the right"])
		return
	_finish_task()
	if cmd.layers.is_empty():
		select(target)
		_say("Understood: %s. Selected %s; pick an effect on the right." % [understood, target.label])
	else:
		_checkpoint("prompt")
		_add_layers(target, cmd.layers, false)
		_say("Understood: %s. Added %s to %s; adjust them on the right." % [understood, _names(cmd.layers), target.label])
	_prompt.text = ""


static func _names(layers: Array) -> String:
	var names := PackedStringArray()
	for l in layers:
		names.append(EffectCatalog.find(l.effect).name)
	return ", ".join(names)


func _begin_task(text: String) -> int:
	busy = true
	_task_token += 1
	_task_text = text
	_task_started = Time.get_ticks_msec()
	_task_row.show()
	_reply.hide()
	_prompt_button.text = "Cancel"
	_prompt_button.icon = UI.icon("stop")
	_prompt_button.theme_type_variation = ""
	_prompt_button.tooltip_text = "Stop waiting for Gemini (Esc)"
	_update_task_label()
	_refresh_objects()
	return _task_token


## True if the task is still wanted. finish=false keeps the progress row for a next step.
func _end_task(token: int, finish := true) -> bool:
	if token != _task_token or not busy:
		return false
	if finish:
		_finish_task()
	return true


func _finish_task() -> void:
	busy = false
	_task_row.hide()
	_prompt_button.text = "Go"
	_prompt_button.icon = null
	_prompt_button.theme_type_variation = "PrimaryButton"
	_prompt_button.tooltip_text = "Send (Enter)"
	_refresh_objects()


func cancel_task() -> void:
	if not busy:
		return
	_task_token += 1
	_finish_task()
	main.scanner.cancel()
	_say("Cancelled.")


func _update_task_label() -> void:
	var s := (Time.get_ticks_msec() - _task_started) / 1000
	_task_label.text = "%s…  %d s   ·   you can keep working meanwhile" % [_task_text, s]


# ================================================================ frame and keys

func _process(delta: float) -> void:
	if not _open:
		return
	if busy:
		_update_task_label()
	_status_accum += delta
	if _status_accum >= 1.0:
		_status_accum = 0.0
		_update_output_status()
	if main._simulated:
		# The simulated camera "sees" whatever the projector shows.
		_sim_accum += delta
		if _sim_accum >= 0.2:
			_sim_accum = 0.0
			var frame: Image = renderer.grab_image() if not blackout else null
			if frame != null or blackout:
				main.core.sim_set_projected(frame)


## Keys for Create mode; main forwards unhandled key presses here.
func handle_key(event: InputEventKey) -> bool:
	if not _open or not event.pressed or event.echo:
		return false
	var ctrl := event.ctrl_pressed or event.meta_pressed
	match event.keycode:
		KEY_Z when ctrl and event.shift_pressed:
			redo()
		KEY_Z when ctrl:
			undo()
		KEY_Y when ctrl:
			redo()
		KEY_B:
			toggle_blackout()
		KEY_SPACE:
			toggle_play()
		KEY_L:
			set_locked(not locked)
		KEY_DELETE, KEY_BACKSPACE:
			if not selected_layer.is_empty() and right_view == Right.SETTINGS and not event.shift_pressed:
				delete_selected_layer()
			else:
				delete_selected()
		KEY_E:
			edit_shape()
		KEY_P:
			start_drawing(CameraView.Tool.POLYGON)
		KEY_F:
			start_drawing(CameraView.Tool.LASSO)
		KEY_M:
			if not selected_layer.is_empty():
				_checkpoint("mute")
				selected_layer.muted = not selected_layer.muted
				_changed()
		KEY_ESCAPE:
			if busy:
				cancel_task()
			elif _has(selected):
				select({})
			else:
				return false
		_:
			return false
	return true


# ================================================================ helpers

func _has(o: Dictionary) -> bool:
	return _index(o) >= 0


func _index(o: Dictionary) -> int:
	if o.is_empty():
		return -1
	for i in main.scene.objects.size():
		if is_same(main.scene.objects[i], o):
			return i
	return -1


static func _reparent(node: Control, parent: Control) -> void:
	if node.get_parent() == parent:
		return
	if node.get_parent():
		node.get_parent().remove_child(node)
	parent.add_child(node)
	parent.move_child(node, 0)
	node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	node.size_flags_vertical = Control.SIZE_EXPAND_FILL
	node.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
