## The fullscreen window on the projector. Shows one image at a time, stretched to the
## whole screen with no UI. Calibration patterns must map 1:1 to projector pixels, so the
## window always runs at the screen's native resolution.
class_name ProjectorOutput
extends Window

## Emitted whenever the projected content changes (null = black). Used by the simulated camera.
signal image_shown(image: Image)

var _rect: TextureRect
var _texture: ImageTexture


func _init() -> void:
	title = "Projector output"
	borderless = true
	unresizable = true
	transient = false
	exclusive = false
	_rect = TextureRect.new()
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var bg := ColorRect.new()
	bg.color = Color.BLACK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	add_child(_rect)


## Move to a screen and go fullscreen there.
func show_on_screen(screen: int) -> void:
	current_screen = screen
	position = DisplayServer.screen_get_position(screen)
	size = DisplayServer.screen_get_size(screen)
	if not visible:
		show()
	mode = Window.MODE_FULLSCREEN


## Native resolution of the screen this window is on.
func resolution() -> Vector2i:
	var r := DisplayServer.screen_get_size(current_screen)
	if r.x < 64 or r.y < 64:  # headless, or the screen isn't reported yet
		r = Vector2i(1920, 1080)
	return r


func show_image(image: Image) -> void:
	if image == null:
		show_black()
		return
	if _texture == null or _texture.get_size() != Vector2(image.get_size()):
		_texture = ImageTexture.create_from_image(image)
	else:
		_texture.update(image)
	_rect.texture = _texture
	image_shown.emit(image)


func show_black() -> void:
	_rect.texture = null
	image_shown.emit(null)
