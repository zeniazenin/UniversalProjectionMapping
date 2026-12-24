## Live camera preview with an overlay of the detected projection outline and scene objects.
## In the mapping editor it also picks objects and draws new shapes on the still.
class_name CameraView
extends Control

## An object was clicked with the Select tool (index into objects).
signal object_clicked(index: int)
## A drawn shape was closed. Points are in image pixels.
signal shape_finished(points: PackedVector2Array)

enum Tool { NONE, SELECT, POLYGON, LASSO }

const GRAB_PX := 10.0  # how close (screen pixels) a click must be to grab a point

var tool := Tool.NONE:
	set(value):
		tool = value
		draft.clear()
		_drag = -1
		_lasso = false
		mouse_default_cursor_shape = CURSOR_ARROW if value in [Tool.NONE, Tool.SELECT] else CURSOR_CROSS
		queue_redraw()
var selected := -1                   # object drawn highlighted
var draft := PackedVector2Array()    # shape being drawn, image pixels
var _drag := -1
var _lasso := false

var corners: Array = []          # Vector2 camera pixels, TL TR BR BL
var outline_color := Color(0.3, 0.9, 0.4)
var placeholder := "No camera"
var objects: Array[Dictionary] = []  # see SceneObjects; drawn from their "camera" outlines
var _texture: ImageTexture
var _image_size := Vector2.ZERO


func _init() -> void:
	clip_contents = true
	custom_minimum_size = Vector2(480, 320)
	focus_mode = Control.FOCUS_CLICK


func set_frame(image: Image) -> void:
	if image == null:
		return
	if _texture == null or _image_size != Vector2(image.get_size()):
		_texture = ImageTexture.create_from_image(image)
		_image_size = Vector2(image.get_size())
	else:
		_texture.update(image)
	queue_redraw()


func set_corners(points: Array, color: Color) -> void:
	corners = points
	outline_color = color
	queue_redraw()


func set_objects(list: Array[Dictionary]) -> void:
	objects = list
	queue_redraw()


## Rectangle the frame is drawn into, keeping its aspect ratio.
func _frame_rect() -> Rect2:
	if _image_size == Vector2.ZERO:
		return Rect2(Vector2.ZERO, size)
	var s: float = min(size.x / _image_size.x, size.y / _image_size.y)
	var draw_size := _image_size * s
	return Rect2((size - draw_size) / 2.0, draw_size)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.03, 0.03, 0.04))
	if _texture == null:
		var font := get_theme_default_font()
		draw_string(font, size / 2.0 - Vector2(40, 0), placeholder, HORIZONTAL_ALIGNMENT_CENTER, -1, 18,
			Color(0.6, 0.6, 0.65))
		return
	var r := _frame_rect()
	draw_texture_rect(_texture, r, false)
	if corners.size() == 4:
		var s := r.size.x / _image_size.x
		var pts := PackedVector2Array()
		for c in corners:
			pts.append(r.position + c * s)
		pts.append(pts[0])
		draw_polyline(pts, outline_color, 3.0, true)
		for p in pts.slice(0, 4):
			draw_circle(p, 6.0, outline_color)
	for i in objects.size():
		var o := objects[i]
		if o.visible and o.camera.size() >= 3:
			_draw_object(o, r, i == selected)
	_draw_draft(r)


func _draw_object(o: Dictionary, r: Rect2, highlighted := false) -> void:
	var s := r.size.x / _image_size.x
	var pts := PackedVector2Array()
	var top: Vector2 = o.camera[0]
	for p: Vector2 in o.camera:
		pts.append(r.position + p * s)
		if p.y < top.y:
			top = p
	if highlighted and not Geometry2D.triangulate_polygon(pts).is_empty():
		draw_colored_polygon(pts, Color(o.color, 0.28))
	pts.append(pts[0])
	draw_polyline(pts, o.color, 5.0 if highlighted else 2.5, true)
	var font := get_theme_default_font()
	var text_size := font.get_string_size(o.label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15)
	var at := r.position + top * s + Vector2(-text_size.x / 2.0, -8)
	at = at.clamp(r.position + Vector2(6, text_size.y), (r.end - Vector2(text_size.x + 6, 6)).max(r.position + Vector2(6, text_size.y)))
	draw_rect(Rect2(at - Vector2(5, font.get_ascent(15) + 2), text_size + Vector2(10, 4)), Color(0, 0, 0, 0.7))
	draw_string(font, at, o.label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, o.color)


func _draw_draft(r: Rect2) -> void:
	if draft.is_empty():
		return
	var pts := PackedVector2Array()
	for p in draft:
		pts.append(_to_view(p, r))
	var c := Color(1.0, 0.85, 0.2)
	if pts.size() >= 2:
		draw_polyline(pts, c, 2.5, true)
	if tool == Tool.POLYGON:
		if pts.size() >= 3:
			draw_line(pts[-1], pts[0], Color(c, 0.4), 1.5, true)  # where it will close
		for i in pts.size():
			draw_circle(pts[i], 7.0 if i == 0 else 5.0, c if i != _drag else Color.WHITE)


func _to_view(p: Vector2, r := Rect2()) -> Vector2:
	if r.size == Vector2.ZERO:
		r = _frame_rect()
	return r.position + p * (r.size.x / _image_size.x)


func _to_image(p: Vector2) -> Vector2:
	var r := _frame_rect()
	var img := (p - r.position) / (r.size.x / _image_size.x)
	return img.clamp(Vector2.ZERO, _image_size)


func _near_point(view_pos: Vector2) -> int:
	for i in draft.size():
		if _to_view(draft[i]).distance_to(view_pos) <= GRAB_PX:
			return i
	return -1


func _gui_input(event: InputEvent) -> void:
	if _texture == null or tool == Tool.NONE:
		return
	if event is InputEventMouseButton:
		_mouse_button(event)
	elif event is InputEventMouseMotion:
		if tool == Tool.POLYGON and _drag >= 0:
			draft[_drag] = _to_image(event.position)
			queue_redraw()
		elif tool == Tool.LASSO and _lasso:
			var p := _to_image(event.position)
			if draft.is_empty() or _to_view(draft[-1]).distance_to(event.position) >= 4.0:
				draft.append(p)
				queue_redraw()
	elif event is InputEventKey and event.pressed:
		if event.keycode in [KEY_ENTER, KEY_KP_ENTER] and tool == Tool.POLYGON:
			finish_shape()
			accept_event()
		elif event.keycode == KEY_ESCAPE and not draft.is_empty():
			draft.clear()
			queue_redraw()
			accept_event()


func _mouse_button(event: InputEventMouseButton) -> void:
	var pos := event.position
	if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		grab_focus()
	match tool:
		Tool.SELECT:
			if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
				var i := object_at(_to_image(pos))
				if i >= 0:
					object_clicked.emit(i)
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
					draft.append(_to_image(pos))
					_drag = draft.size() - 1
				queue_redraw()
			elif event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
				_drag = -1
				queue_redraw()
			elif event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
				var near := _near_point(pos)
				if near >= 0:
					draft.remove_at(near)
					queue_redraw()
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


## Closes the shape being drawn and hands it out.
func finish_shape() -> void:
	if draft.size() < 3:
		return
	var shape := draft.duplicate()
	draft.clear()
	_drag = -1
	queue_redraw()
	shape_finished.emit(shape)


## The smallest visible object containing an image point, or -1.
func object_at(p: Vector2) -> int:
	var best := -1
	var best_area := INF
	for i in objects.size():
		var o := objects[i]
		if o.visible and o.camera.size() >= 3 and Geometry2D.is_point_in_polygon(p, o.camera):
			var box := Rect2(o.camera[0], Vector2.ZERO)
			for q: Vector2 in o.camera:
				box = box.expand(q)
			if box.get_area() < best_area:
				best_area = box.get_area()
				best = i
	return best