## The fullscreen window on the projector. Shows one image at a time, stretched to the
## whole screen with no UI. Calibration patterns must map 1:1 to projector pixels, so the
## window always runs at the screen's native resolution.
class_name ProjectorOutput
extends Window

## Emitted whenever the projected content changes (null = black). Used by the simulated camera.
signal image_shown(image: Image)

## Real pixel size of the screen when it differs from what Godot reports (DPI scaling).
## Images are made at this size and stretched over the window; Windows then scales the
## window back down, so each image pixel lands on one projector pixel.
var native_size := Vector2i.ZERO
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


## Cover a whole screen with a borderless window.
##
## Deliberately not Window.MODE_FULLSCREEN: on Windows, switching a second window to
## fullscreen leaves it hidden (seen with Godot 4.5 on a laptop panel + HDMI projector), so
## the projector kept showing the desktop. A borderless, always-on-top window at the
## screen's exact rectangle looks the same and does show.
func show_on_screen(screen: int) -> void:
	if mode != Window.MODE_WINDOWED:
		mode = Window.MODE_WINDOWED
	always_on_top = true
	current_screen = screen
	position = DisplayServer.screen_get_position(screen)
	size = DisplayServer.screen_get_size(screen)
	if not visible:
		show()


## Native resolution of the screen this window is on.
func resolution() -> Vector2i:
	if native_size.x >= 64 and native_size.y >= 64:
		return native_size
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
	_rect.modulate = Color.WHITE
	image_shown.emit(image)


## Shows a live texture, such as the mapping renderer's output, dimmed by `brightness` (0-1).
## The simulated camera isn't fed from here; the mapping editor does that.
func show_texture(texture: Texture2D, brightness := 1.0) -> void:
	_rect.texture = texture
	set_brightness(brightness)


func set_brightness(brightness: float) -> void:
	var b := clampf(brightness, 0.0, 1.0)
	_rect.modulate = Color(b, b, b)


func show_black() -> void:
	_rect.texture = null
	image_shown.emit(null)
