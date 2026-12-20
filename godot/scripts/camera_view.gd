## Live camera preview with an overlay of the detected projection outline and scene objects.
class_name CameraView
extends Control

var corners: Array = []          # Vector2 camera pixels, TL TR BR BL
var outline_color := Color(0.3, 0.9, 0.4)
var placeholder := "No camera"
var objects: Array[Dictionary] = []  # see SceneObjects; drawn from their "camera" outlines
var _texture: ImageTexture
var _image_size := Vector2.ZERO


func _init() -> void:
	clip_contents = true
	custom_minimum_size = Vector2(480, 320)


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
	for o in objects:
		if o.visible and o.camera.size() >= 3:
			_draw_object(o, r)


func _draw_object(o: Dictionary, r: Rect2) -> void:
	var s := r.size.x / _image_size.x
	var pts := PackedVector2Array()
	var top: Vector2 = o.camera[0]
	for p: Vector2 in o.camera:
		pts.append(r.position + p * s)
		if p.y < top.y:
			top = p
	pts.append(pts[0])
	draw_polyline(pts, o.color, 2.5, true)
	var font := get_theme_default_font()
	var text_size := font.get_string_size(o.label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15)
	var at := r.position + top * s + Vector2(-text_size.x / 2.0, -8)
	at = at.clamp(r.position + Vector2(6, text_size.y), (r.end - Vector2(text_size.x + 6, 6)).max(r.position + Vector2(6, text_size.y)))
	draw_rect(Rect2(at - Vector2(5, font.get_ascent(15) + 2), text_size + Vector2(10, 4)), Color(0, 0, 0, 0.7))
	draw_string(font, at, o.label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, o.color)
