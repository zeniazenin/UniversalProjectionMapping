## The app's look: one dark theme, one accent colour, icons drawn from SVG at the screen's scale.
##
## Sizes follow a 4/8 px grid and are in logical pixels; main.gd sets the window's content scale
## from the screen's DPI, so everything doubles on a 200% laptop panel.
class_name UI
extends RefCounted

const BG := Color("#0f1115")
const SURFACE := Color("#161920")
const RAISED := Color("#1e222b")
const HOVER := Color("#272c37")
const BORDER := Color("#2c313c")
const TEXT := Color("#e7e9ee")
const TEXT_DIM := Color("#9ba2ae")
const TEXT_FAINT := Color("#6b7280")
const ACCENT := Color("#4cc2ff")
const ACCENT_DARK := Color("#0b2a3a")
const WARN := Color("#ffb547")
const DANGER := Color("#ff6b5e")
const GOOD := Color("#5ee08a")

const FONT := 15
const FONT_SMALL := 13
const FONT_TITLE := 20
const TARGET := 44  # smallest clickable size

## 24 x 24 stroke icons, drawn for this app.
const ICONS := {
	"play": '<path d="M8 5.5v13l11-6.5z" fill="#fff" stroke="none"/>',
	"pause": '<path d="M8 5v14M16 5v14" stroke-width="3"/>',
	"blackout": '<circle cx="12" cy="12" r="8"/><path d="M6.4 6.4l11.2 11.2"/>',
	"sun": '<circle cx="12" cy="12" r="4"/><path d="M12 2.5v2.5M12 19v2.5M2.5 12H5M19 12h2.5M5.3 5.3l1.8 1.8M16.9 16.9l1.8 1.8M5.3 18.7l1.8-1.8M16.9 7.1l1.8-1.8"/>',
	"lock": '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>',
	"unlock": '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V8a4 4 0 0 1 7.6-1.7"/>',
	"undo": '<path d="M9 14L4 9l5-5"/><path d="M4 9h10.5a5.5 5.5 0 0 1 0 11H11"/>',
	"redo": '<path d="M15 14l5-5-5-5"/><path d="M20 9H9.5a5.5 5.5 0 0 0 0 11H13"/>',
	"plus": '<path d="M12 5v14M5 12h14"/>',
	"trash": '<path d="M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3"/>',
	"eye": '<path d="M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/>',
	"eye_off": '<path d="M3 3l18 18M10.6 5.1A10.6 10.6 0 0 1 12 5c6.4 0 10 7 10 7a17 17 0 0 1-3 3.9M6.6 6.6A17 17 0 0 0 2 12s3.6 7 10 7a9.7 9.7 0 0 0 5.4-1.6M9.9 9.9a3 3 0 0 0 4.2 4.2"/>',
	"up": '<path d="M6 15l6-6 6 6"/>',
	"down": '<path d="M6 9l6 6 6-6"/>',
	"back": '<path d="M15 6l-6 6 6 6"/>',
	"polygon": '<path d="M5 18L8 5l11 4-3 10z"/><circle cx="5" cy="18" r="1.6" fill="#fff"/><circle cx="8" cy="5" r="1.6" fill="#fff"/><circle cx="19" cy="9" r="1.6" fill="#fff"/><circle cx="16" cy="19" r="1.6" fill="#fff"/>',
	"lasso": '<path d="M7 17c-3-2-4-5-2.5-8S11 4 15 5s6 4 4.5 7-6 4-9.5 3"/><path d="M7 17c-1 2 0 4 2 4"/>',
	"scan": '<path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3"/><path d="M4 12h16"/>',
	"camera": '<path d="M4 8h3l2-3h6l2 3h3v11H4z"/><circle cx="12" cy="13" r="3.5"/>',
	"sparkle": '<path d="M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8z"/><path d="M19 16l.8 2.2L22 19l-2.2.8L19 22l-.8-2.2L16 19l2.2-.8z"/>',
	"close": '<path d="M6 6l12 12M18 6L6 18"/>',
	"monitor": '<rect x="3" y="4" width="18" height="12" rx="1.5"/><path d="M8 20h8M12 16v4"/>',
	"edit": '<path d="M4 20h4L19 9l-4-4L4 16z"/><path d="M13.5 6.5l4 4"/>',
	"check": '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
	"warning": '<path d="M12 3l10 18H2z"/><path d="M12 10v5M12 18v.5"/>',
	"settings": '<path d="M4 6h10M18 6h2M4 12h4M12 12h8M4 18h12M20 18h0"/><circle cx="16" cy="6" r="2"/><circle cx="10" cy="12" r="2"/><circle cx="18" cy="18" r="2"/>',
	"layers": '<path d="M12 4l9 5-9 5-9-5z"/><path d="M3 14l9 5 9-5"/>',
	"stop": '<rect x="6" y="6" width="12" height="12" rx="1.5"/>',
	"refresh": '<path d="M20 11a8 8 0 1 0-2.3 5.7"/><path d="M20 4v7h-7"/>',
	"arrow_left": '<path d="M19 12H5M11 6l-6 6 6 6"/>',
	"arrow_right": '<path d="M5 12h14M13 6l6 6-6 6"/>',
	"arrow_up": '<path d="M12 19V5M6 11l6-6 6 6"/>',
	"arrow_down": '<path d="M12 5v14M6 13l6 6 6-6"/>',
	"expand": '<path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5"/>',
	"shrink": '<path d="M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5"/>',
	"focus": '<circle cx="12" cy="12" r="3"/><circle cx="12" cy="12" r="8" stroke-dasharray="3 3"/>',
	"moon": '<path d="M20 14.5A8 8 0 0 1 9.5 4a8 8 0 1 0 10.5 10.5z"/>',
	"help": '<circle cx="12" cy="12" r="9"/><path d="M9.5 9.5a2.5 2.5 0 1 1 3.5 2.3c-.6.3-1 .8-1 1.5v.7M12 17v.5"/>',
	"wait": '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
}

static var scale := 1.0
static var _cache := {}


## An icon as a texture, `size` logical pixels square.
static func icon(name: String, size := 20) -> Texture2D:
	var key := "%s@%d@%.2f" % [name, size, scale]
	if _cache.has(key):
		return _cache[key]
	var body: String = ICONS.get(name, ICONS.close)
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#fff" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">%s</svg>' % body
	var img := Image.new()
	img.load_svg_from_string(svg, size * scale / 24.0)
	var tex := ImageTexture.create_from_image(img)
	# Draw at the logical size; the texture holds the screen's real pixels.
	tex.set_size_override(Vector2i(size, size))
	_cache[key] = tex
	return tex


static func box(color: Color, radius := 8, border := Color.TRANSPARENT, pad := Vector4(12, 8, 12, 8)) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.set_corner_radius_all(radius)
	if border.a > 0.0:
		s.border_color = border
		s.set_border_width_all(1)
	s.content_margin_left = pad.x
	s.content_margin_top = pad.y
	s.content_margin_right = pad.z
	s.content_margin_bottom = pad.w
	s.anti_aliasing = true
	return s


static func make_theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = FONT
	t.set_stylebox("panel", "PanelContainer", box(BG, 0, Color.TRANSPARENT, Vector4.ZERO))
	t.set_stylebox("panel", "Panel", box(SURFACE, 0, Color.TRANSPARENT, Vector4.ZERO))
	t.set_color("font_color", "Label", TEXT)

	# Buttons: 44 px tall from font + padding.
	var pad := Vector4(14, 12, 14, 12)
	for type in ["Button", "OptionButton", "MenuButton", "ColorPickerButton"]:
		t.set_stylebox("normal", type, box(RAISED, 8, Color.TRANSPARENT, pad))
		t.set_stylebox("hover", type, box(HOVER, 8, Color.TRANSPARENT, pad))
		t.set_stylebox("pressed", type, box(ACCENT_DARK, 8, ACCENT, pad))
		t.set_stylebox("hover_pressed", type, box(ACCENT_DARK, 8, ACCENT, pad))
		t.set_stylebox("disabled", type, box(SURFACE, 8, Color.TRANSPARENT, pad))
		t.set_stylebox("focus", type, box(Color.TRANSPARENT, 8, Color(ACCENT, 0.6), pad))
		t.set_color("font_color", type, TEXT)
		t.set_color("font_hover_color", type, TEXT)
		t.set_color("font_pressed_color", type, ACCENT)
		t.set_color("font_hover_pressed_color", type, ACCENT)
		t.set_color("font_disabled_color", type, Color(TEXT_FAINT, 0.5))
		t.set_color("icon_normal_color", type, TEXT)
		t.set_color("icon_hover_color", type, TEXT)
		t.set_color("icon_pressed_color", type, ACCENT)
		t.set_color("icon_hover_pressed_color", type, ACCENT)
		t.set_color("icon_disabled_color", type, Color(TEXT_FAINT, 0.45))
		t.set_constant("h_separation", type, 8)

	# Primary: the one accent-filled button per view.
	t.set_type_variation("PrimaryButton", "Button")
	t.set_stylebox("normal", "PrimaryButton", box(ACCENT, 8, Color.TRANSPARENT, pad))
	t.set_stylebox("hover", "PrimaryButton", box(ACCENT.lightened(0.15), 8, Color.TRANSPARENT, pad))
	t.set_stylebox("pressed", "PrimaryButton", box(ACCENT.darkened(0.15), 8, Color.TRANSPARENT, pad))
	t.set_stylebox("disabled", "PrimaryButton", box(Color(ACCENT, 0.25), 8, Color.TRANSPARENT, pad))
	for c in ["font_color", "font_hover_color", "font_pressed_color", "icon_normal_color", "icon_hover_color", "icon_pressed_color"]:
		t.set_color(c, "PrimaryButton", Color("#06131b"))
	t.set_color("font_disabled_color", "PrimaryButton", Color(TEXT, 0.5))

	# Quiet: icon buttons and toolbar buttons, no fill until hovered.
	t.set_type_variation("FlatButton", "Button")
	var flat_pad := Vector4(10, 10, 10, 10)
	t.set_stylebox("normal", "FlatButton", box(Color.TRANSPARENT, 8, Color.TRANSPARENT, flat_pad))
	t.set_stylebox("hover", "FlatButton", box(HOVER, 8, Color.TRANSPARENT, flat_pad))
	t.set_stylebox("pressed", "FlatButton", box(ACCENT_DARK, 8, Color.TRANSPARENT, flat_pad))
	t.set_stylebox("hover_pressed", "FlatButton", box(ACCENT_DARK, 8, Color.TRANSPARENT, flat_pad))
	t.set_stylebox("disabled", "FlatButton", box(Color.TRANSPARENT, 8, Color.TRANSPARENT, flat_pad))
	t.set_stylebox("focus", "FlatButton", box(Color.TRANSPARENT, 8, Color(ACCENT, 0.6), flat_pad))
	t.set_color("icon_normal_color", "FlatButton", TEXT_DIM)
	t.set_color("font_color", "FlatButton", TEXT_DIM)

	# Text fields.
	for type in ["LineEdit", "TextEdit", "SpinBox"]:
		t.set_stylebox("normal", type, box(SURFACE, 8, BORDER, pad))
		t.set_stylebox("focus", type, box(SURFACE, 8, ACCENT, pad))
		t.set_stylebox("read_only", type, box(BG, 8, BORDER, pad))
		t.set_color("font_color", type, TEXT)
		t.set_color("font_placeholder_color", type, TEXT_FAINT)
		t.set_color("caret_color", type, ACCENT)
		t.set_color("selection_color", type, Color(ACCENT, 0.35))

	# Sliders.
	var track := box(BORDER, 3, Color.TRANSPARENT, Vector4(0, 3, 0, 3))
	var fill := box(ACCENT, 3, Color.TRANSPARENT, Vector4(0, 3, 0, 3))
	t.set_stylebox("slider", "HSlider", track)
	t.set_stylebox("grabber_area", "HSlider", fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", fill)
	t.set_icon("grabber", "HSlider", _dot(18, TEXT))
	t.set_icon("grabber_highlight", "HSlider", _dot(18, Color.WHITE))
	t.set_constant("center_grabber", "HSlider", 1)

	# Check boxes and switches.
	for type in ["CheckBox", "CheckButton"]:
		t.set_stylebox("normal", type, box(Color.TRANSPARENT, 8, Color.TRANSPARENT, Vector4(4, 12, 8, 12)))
		t.set_stylebox("hover", type, box(HOVER, 8, Color.TRANSPARENT, Vector4(4, 12, 8, 12)))
		t.set_stylebox("pressed", type, box(Color.TRANSPARENT, 8, Color.TRANSPARENT, Vector4(4, 12, 8, 12)))
		t.set_stylebox("hover_pressed", type, box(HOVER, 8, Color.TRANSPARENT, Vector4(4, 12, 8, 12)))
		t.set_color("font_color", type, TEXT)
		t.set_color("font_hover_color", type, TEXT)
		t.set_color("font_pressed_color", type, TEXT)
		t.set_color("font_hover_pressed_color", type, TEXT)
	t.set_icon("checked", "CheckBox", _check(true))
	t.set_icon("unchecked", "CheckBox", _check(false))

	t.set_stylebox("panel", "TooltipPanel", box(RAISED, 6, BORDER, Vector4(10, 6, 10, 6)))
	t.set_color("font_color", "TooltipLabel", TEXT)
	t.set_stylebox("panel", "PopupMenu", box(RAISED, 8, BORDER, Vector4(6, 6, 6, 6)))
	t.set_stylebox("hover", "PopupMenu", box(HOVER, 6, Color.TRANSPARENT, Vector4(8, 6, 8, 6)))
	t.set_constant("v_separation", "PopupMenu", 10)
	t.set_stylebox("background", "ProgressBar", box(BORDER, 4, Color.TRANSPARENT, Vector4.ZERO))
	t.set_stylebox("fill", "ProgressBar", box(ACCENT, 4, Color.TRANSPARENT, Vector4.ZERO))
	t.set_stylebox("separator", "HSeparator", box(BORDER, 0, Color.TRANSPARENT, Vector4(0, 0, 0, 1)))
	t.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	return t


## A text label in one of the app's sizes.
static func label(text: String, size := FONT, color := TEXT, wrap := false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = 40
	return l


static func button(text: String, icon_name := "", variation := "", tooltip := "") -> Button:
	var b := Button.new()
	b.text = text
	if icon_name != "":
		b.icon = icon(icon_name)
	if variation != "":
		b.theme_type_variation = variation
	b.tooltip_text = tooltip
	b.custom_minimum_size = Vector2(TARGET, TARGET)
	b.focus_mode = Control.FOCUS_NONE
	return b


static func icon_button(icon_name: String, tooltip: String) -> Button:
	var b := button("", icon_name, "FlatButton", tooltip)
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return b


static func hbox(gap := 8) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", gap)
	return h


static func vbox(gap := 8) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", gap)
	return v


static func panel(color := SURFACE, radius := 0, pad := Vector4(16, 16, 16, 16)) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", box(color, radius, Color.TRANSPARENT, pad))
	return p


static func spacer() -> Control:
	var c := Control.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return c


static func _dot(size: int, color: Color) -> Texture2D:
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"><circle cx="12" cy="12" r="10" fill="#%s" stroke="#0f1115" stroke-width="2"/></svg>' % color.to_html(false)
	var img := Image.new()
	img.load_svg_from_string(svg, size * scale / 24.0)
	var tex := ImageTexture.create_from_image(img)
	tex.set_size_override(Vector2i(size, size))
	return tex


static func _check(on: bool) -> Texture2D:
	var body := '<rect x="3" y="3" width="18" height="18" rx="5" fill="#4cc2ff"/><path d="M7 12.5l3.2 3.2L17 9" fill="none" stroke="#06131b" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>' if on \
		else '<rect x="3.5" y="3.5" width="17" height="17" rx="5" fill="none" stroke="#6b7280" stroke-width="1.8"/>'
	var img := Image.new()
	img.load_svg_from_string('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24">%s</svg>' % body, 20 * scale / 24.0)
	var tex := ImageTexture.create_from_image(img)
	tex.set_size_override(Vector2i(20, 20))
	return tex
