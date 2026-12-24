## The camera picture with the projection outline and the scene's objects drawn over it.
##
## In Create mode it is the canvas: hover and click objects, draw new outlines (click-to-place
## polygon or freehand lasso, snapping to existing corners) and adjust an object's corners.
## Points are always in image pixels; drawing converts to and from the view.
class_name CameraView
extends Control

## Click on an object (its index), or on empty canvas (-1).
signal object_clicked(index: int)
## The object under the mouse changed (-1 for none).
signal hover_changed(index: int)
## A drawn shape was closed (POLYGON or LASSO).
signal shape_finished(points: PackedVector2Array)
## The corners being adjusted were confirmed (EDIT).
signal shape_edited(points: PackedVector2Array)
## The tool went back to SELECT without a result (Esc).
signal tool_cancelled

enum Tool { NONE, SELECT, POLYGON, LASSO, EDIT }

const GRAB_PX := 12.0   # how close (view pixels) the mouse must be to grab or snap to a corner
const DRAFT_COLOR := Color("#ffd24a")

var tool := Tool.NONE:
	set(value):
		tool = value
		if value != Tool.EDIT:
			draft.clear()
		if value != Tool.SELECT and hovered != -1:
			hovered = -1
			hover_changed.emit(-1)
		_drag = -1
		_lasso = false
		_snap = Vector2.INF
		mouse_default_cursor_shape = CURSOR_ARROW if value in [Tool.NONE, Tool.SELECT] else CURSOR_CROSS
		queue_redraw()
var selected := -1                   # object drawn as selected
var hovered := -1                    # object drawn as hovered (from the canvas or the list)
var draft := PackedVector2Array()    # shape being drawn or adjusted, image pixels
## Shown instead of the frame when set (the editor's live preview of the lit scene).
var display_texture: Texture2D:
	set(value):
		display_texture = value
		queue_redraw()
var show_all_labels := false

var corners: Array = []          # Vector2 camera pixels, TL TR BR BL
var outline_color := Color(0.3, 0.9, 0.4)
var placeholder := "No camera picture yet"
var objects: Array[Dictionary] = []  # see SceneObjects; drawn from their "camera" outlines
## Create mode shows the projectable area straightened (see ProjectableArea): the frame is
## then the straightened picture, and image pixels map to it through `warp`. Everything
## else (outlines, drafts, clicks) stays in camera pixels. Empty: no warp.
var warp := PackedFloat64Array()
var unwarp := PackedFloat64Array()
var _texture: ImageTexture
var _image_size := Vector2.ZERO
var _drag := -1
var _lasso := false
var _mouse := Vector2(-1, -1)        # view pixels
var _snap := Vector2.INF             # image pixels of the corner the next click snaps to


func _init() -> void:
	clip_contents = true
	custom_minimum_size = Vector2(320, 200)
	focus_mode = Control.FOCUS_CLICK
	mouse_exited.connect(func():
		_mouse = Vector2(-1, -1)
		_set_hovered(-1)
		queue_redraw())


func _process(_delta: float) -> void:
	if display_texture != null and is_visible_in_tree():
		queue_redraw()  # the preview animates


func set_frame(image: Image) -> void:
	if image == null:
		return
	if _texture == null or _image_size != Vector2(image.get_size()):
		_texture = ImageTexture.create_from_image(image)
		_image_size = Vector2(image.get_size())
	else:
		_texture.update(image)
	queue_redraw()


func has_frame() -> bool:
	return _texture != null


func image_size() -> Vector2:
	return _image_size


func set_corners(points: Array, color: Color) -> void:
	corners = points
	outline_color = color
	queue_redraw()


func set_objects(list: Array[Dictionary]) -> void:
	objects = list
	if hovered >= objects.size():
		hovered = -1
	queue_redraw()


## Starts adjusting the corners of an outline.
func edit_shape(points: PackedVector2Array) -> void:
	tool = Tool.EDIT
	draft = points.duplicate()
	queue_redraw()


## Rectangle the frame is drawn into, keeping its aspect ratio.
func _frame_rect() -> Rect2:
	if _image_size == Vector2.ZERO:
		return Rect2(Vector2.ZERO, size)
	var s: float = min(size.x / _image_size.x, size.y / _image_size.y)
	var draw_size := _image_size * s
	return Rect2((size - draw_size) / 2.0, draw_size)


# ---------------------------------------------------------------- drawing

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("#08090b"))
	var font := get_theme_default_font()
	if _texture == null:
		var w := font.get_string_size(placeholder, HORIZONTAL_ALIGNMENT_LEFT, -1, UI.FONT).x
		draw_string(font, (size - Vector2(w, 0)) / 2.0, placeholder, HORIZONTAL_ALIGNMENT_LEFT, -1, UI.FONT, UI.TEXT_DIM)
		return
	var r := _frame_rect()
	draw_texture_rect(display_texture if display_texture else _texture, r, false)
	if corners.size() == 4:
		var pts := PackedVector2Array()
		for c in corners:
			pts.append(_to_view(c, r))
		pts.append(pts[0])
		draw_polyline(pts, outline_color, 3.0, true)
		for p in pts.slice(0, 4):
			draw_circle(p, 6.0, outline_color)
	# Hidden first, then normal, then hovered and selected on top.
	var order := []
	for i in objects.size():
		if _shape(objects[i]).size() >= 3 and not objects[i].get("outside", false):
			order.append(i)
	order.sort_custom(func(a, b): return _rank(a) < _rank(b))
	for i in order:
		_draw_object(i, r)
	_draw_draft(r)
	_draw_hint(r)


func _rank(i: int) -> int:
	if i == selected:
		return 3
	if i == hovered:
		return 2
	return 1 if objects[i].visible else 0


func _draw_object(i: int, r: Rect2) -> void:
	var o := objects[i]
	var pts := PackedVector2Array()
	var shape := _shape(o)
	var top: Vector2 = shape[0]
	for p: Vector2 in shape:
		pts.append(_to_view(p, r))
		if p.y < top.y:
			top = p
	var closed := pts.duplicate()
	closed.append(pts[0])
	var is_sel := i == selected
	var is_hov := i == hovered
	if not o.visible:
		# Hidden: thin grey dashes, so it's clearly there but off.
		for k in range(closed.size() - 1):
			draw_dashed_line(closed[k], closed[k + 1], Color(UI.TEXT_FAINT, 0.8), 1.5, 6.0)
	else:
		if is_sel or is_hov:
			if not Geometry2D.triangulate_polygon(pts).is_empty():
				draw_colored_polygon(pts, Color(o.color if is_sel else Color.WHITE, 0.16 if is_sel else 0.08))
		if is_sel:
			draw_polyline(closed, Color(0, 0, 0, 0.6), 6.0, true)
			draw_polyline(closed, o.color, 3.5, true)
		elif is_hov:
			draw_polyline(closed, Color.WHITE, 2.5, true)
		else:
			draw_polyline(closed, Color(o.color, 0.75), 1.5, true)
	if is_sel or is_hov or show_all_labels:
		var text: String = o.label + ("" if o.visible else "  (hidden)")
		var text_size := font_size_of(text)
		var at := _to_view(top, r) + Vector2(-text_size.x / 2.0, -10)
		at = at.clamp(r.position + Vector2(8, text_size.y + 4), (r.end - Vector2(text_size.x + 8, 8)).max(r.position + Vector2(8, text_size.y + 4)))
		var font := get_theme_default_font()
		var bg := Rect2(at - Vector2(8, font.get_ascent(UI.FONT_SMALL) + 4), text_size + Vector2(16, 8))
		draw_style_box(UI.box(Color(0.04, 0.05, 0.06, 0.85), 6), bg)
		draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, UI.FONT_SMALL,
			(o.color if is_sel else Color.WHITE) if o.visible else UI.TEXT_DIM)


func font_size_of(text: String) -> Vector2:
	return get_theme_default_font().get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, UI.FONT_SMALL)


func _draw_draft(r: Rect2) -> void:
	if tool in [Tool.POLYGON, Tool.EDIT] and _snap != Vector2.INF:
		draw_arc(_to_view(_snap, r), 9.0, 0, TAU, 24, UI.ACCENT, 2.0, true)
	if draft.is_empty():
		return
	var pts := PackedVector2Array()
	for p in draft:
		pts.append(_to_view(p, r))
	if tool == Tool.EDIT and pts.size() >= 3 and not Geometry2D.triangulate_polygon(pts).is_empty():
		draw_colored_polygon(pts, Color(DRAFT_COLOR, 0.12))
	if pts.size() >= 2:
		draw_polyline(pts, DRAFT_COLOR, 2.5, true)
	if tool == Tool.EDIT and pts.size() >= 3:
		draw_line(pts[-1], pts[0], DRAFT_COLOR, 2.5, true)
	if tool == Tool.POLYGON:
		if _mouse.x >= 0 and _drag < 0:
			# Rubber band to the cursor: where the next click puts a corner.
			draw_dashed_line(pts[-1], _to_view(_next_point(), r), Color(DRAFT_COLOR, 0.7), 1.5, 5.0)
		if pts.size() >= 3:
			draw_dashed_line(pts[-1], pts[0], Color(DRAFT_COLOR, 0.35), 1.5, 5.0)
	if tool in [Tool.POLYGON, Tool.EDIT]:
		var near := _near_point(_mouse)
		for i in pts.size():
			var big := i == near or i == _drag or (tool == Tool.POLYGON and i == 0 and draft.size() >= 3)
			draw_circle(pts[i], 7.0 if big else 5.0, Color(0, 0, 0, 0.7))
			draw_circle(pts[i], 5.5 if big else 3.5, Color.WHITE if i == near or i == _drag else DRAFT_COLOR)


## What the next click or key does, shown at the bottom of the canvas.
func hint_text() -> String:
	match tool:
		Tool.POLYGON:
			var near := _near_point(_mouse)
			if near == 0 and draft.size() >= 3:
				return "Click to close the shape"
			if near >= 0:
				return "Drag to move this corner  ·  right-click removes it"
			var snap := "  ·  snaps to the corner" if _snap != Vector2.INF else ""
			if draft.is_empty():
				return "Click to place the first corner%s  ·  Esc cancels" % snap
			if draft.size() < 3:
				return "Click to add a corner%s  ·  Esc cancels" % snap
			return "Click to add a corner%s  ·  click the first corner, double-click or Enter to finish" % snap
		Tool.LASSO:
			return "Let go to finish" if _lasso else "Hold the mouse button and draw around the object  ·  Esc cancels"
		Tool.EDIT:
			if _near_point(_mouse) >= 0:
				return "Drag to move this corner  ·  right-click removes it"
			return "Drag a corner to move it  ·  click an edge to add one  ·  Enter saves, Esc cancels"
	return ""


func _draw_hint(r: Rect2) -> void:
	var text := hint_text()
	if text == "":
		return
	var font := get_theme_default_font()
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, UI.FONT_SMALL).x
	var box := Rect2(Vector2((size.x - w) / 2.0 - 14, minf(size.y, r.end.y) - 48), Vector2(w + 28, 34))
	draw_style_box(UI.box(Color(0.04, 0.05, 0.06, 0.88), 17), box)
	draw_string(font, box.position + Vector2(14, 22), text, HORIZONTAL_ALIGNMENT_LEFT, -1, UI.FONT_SMALL, UI.TEXT)


# ---------------------------------------------------------------- coordinates

## An object's outline as shown: cut to the projectable area when there is one.
func _shape(o: Dictionary) -> PackedVector2Array:
	return o.get("clip", o.camera)


func _to_view(p: Vector2, r := Rect2()) -> Vector2:
	if r.size == Vector2.ZERO:
		r = _frame_rect()
	if warp.size() == 9:
		p = ProjectableArea.apply(warp, p)
	return r.position + p * (r.size.x / _image_size.x)


## View pixels -> image (camera) pixels, kept inside the frame: with a warp that is the
## projectable area, so drawing and dragging can't leave it.
func _to_image(p: Vector2) -> Vector2:
	var r := _frame_rect()
	var img := ((p - r.position) / (r.size.x / _image_size.x)).clamp(Vector2.ZERO, _image_size)
	if unwarp.size() == 9:
		return ProjectableArea.apply(unwarp, img)
	return img


func _near_point(view_pos: Vector2) -> int:
	if view_pos.x < 0:
		return -1
	for i in draft.size():
		if _to_view(draft[i]).distance_to(view_pos) <= GRAB_PX:
			return i
	return -1


## The corner of another object near the mouse, for snapping; INF when none.
func _find_snap(view_pos: Vector2) -> Vector2:
	var best := Vector2.INF
	var best_d := GRAB_PX
	for i in objects.size():
		if not objects[i].visible or (tool == Tool.EDIT and i == selected):
			continue
		if objects[i].get("outside", false):
			continue
		for p: Vector2 in _shape(objects[i]):
			var d := _to_view(p).distance_to(view_pos)
			if d < best_d:
				best_d = d
				best = p
	return best


func _next_point() -> Vector2:
	return _snap if _snap != Vector2.INF else _to_image(_mouse)


## The smallest visible object containing an image point, or -1.
func object_at(p: Vector2) -> int:
	var best := -1
	var best_area := INF
	for i in objects.size():
		var o := objects[i]
		var shape := _shape(o)
		if shape.size() >= 3 and not o.get("outside", false) and Geometry2D.is_point_in_polygon(p, shape):
			var box := Rect2(shape[0], Vector2.ZERO)
			for q: Vector2 in shape:
				box = box.expand(q)
			# Hidden objects can still be picked, but visible ones win.
			var area := box.get_area() * (1.0 if o.visible else 100.0)
			if area < best_area:
				best_area = area
				best = i
	return best


func _set_hovered(i: int) -> void:
	if i != hovered:
		hovered = i
		hover_changed.emit(i)
		queue_redraw()


# ---------------------------------------------------------------- input

func _gui_input(event: InputEvent) -> void:
	if _texture == null or tool == Tool.NONE:
		return
	if event is InputEventMouseMotion:
		_mouse = event.position
		_mouse_motion(event)
		queue_redraw()
	elif event is InputEventMouseButton:
		_mouse = event.position
		_mouse_button(event)
	elif event is InputEventKey and event.pressed:
		if event.keycode in [KEY_ENTER, KEY_KP_ENTER] and tool in [Tool.POLYGON, Tool.EDIT]:
			finish_shape()
			accept_event()
		elif event.keycode == KEY_ESCAPE and tool in [Tool.POLYGON, Tool.LASSO, Tool.EDIT]:
			cancel_tool()
			accept_event()


func _mouse_motion(event: InputEventMouseMotion) -> void:
	match tool:
		Tool.SELECT:
			_set_hovered(object_at(_to_image(event.position)))
		Tool.POLYGON, Tool.EDIT:
			_snap = _find_snap(event.position) if _near_point(event.position) < 0 or _drag >= 0 else Vector2.INF
			if _drag >= 0:
				draft[_drag] = _next_point()
		Tool.LASSO:
			if _lasso:
				if draft.is_empty() or _to_view(draft[-1]).distance_to(event.position) >= 4.0:
					draft.append(_to_image(event.position))


func _mouse_button(event: InputEventMouseButton) -> void:
	var pos := event.position
	if event.pressed:
		grab_focus()
	match tool:
		Tool.SELECT:
			if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
				object_clicked.emit(object_at(_to_image(pos)))
		Tool.POLYGON:
			if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
				if event.double_click:
					finish_shape()
					return
				var near := _near_point(pos)
				if near == 0 and draft.size() >= 3:
					finish_shape()
				elif near >= 0:
					_drag = near
				else:
					draft.append(_next_point())
			elif event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
				_drag = -1
			elif event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
				var near := _near_point(pos)
				if near >= 0:
					draft.remove_at(near)
		Tool.EDIT:
			if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
				var near := _near_point(pos)
				if near >= 0:
					_drag = near
				else:
					var edge := _near_edge(pos)
					if edge >= 0:
						draft.insert(edge + 1, _to_image(pos))
						_drag = edge + 1
			elif event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
				_drag = -1
			elif event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
				var near := _near_point(pos)
				if near >= 0 and draft.size() > 3:
					draft.remove_at(near)
		Tool.LASSO:
			if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
				draft = PackedVector2Array([_to_image(pos)])
				_lasso = true
			elif event.button_index == MOUSE_BUTTON_LEFT and not event.pressed and _lasso:
				_lasso = false
				if draft.size() >= 8:
					finish_shape()
				else:
					draft.clear()
	queue_redraw()
	accept_event()


func _near_edge(view_pos: Vector2) -> int:
	for i in draft.size():
		var a := _to_view(draft[i])
		var b := _to_view(draft[(i + 1) % draft.size()])
		if Geometry2D.get_closest_point_to_segment(view_pos, a, b).distance_to(view_pos) <= GRAB_PX * 0.7:
			return i
	return -1


## Closes the shape being drawn (or confirms the adjusted one) and hands it out.
func finish_shape() -> void:
	if draft.size() < 3:
		return
	var shape := draft.duplicate()
	var was := tool
	tool = Tool.SELECT
	if was == Tool.EDIT:
		shape_edited.emit(shape)
	else:
		shape_finished.emit(shape)


func cancel_tool() -> void:
	tool = Tool.SELECT
	tool_cancelled.emit()
