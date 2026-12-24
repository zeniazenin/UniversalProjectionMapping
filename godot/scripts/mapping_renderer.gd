## Renders the show: every effect layer of every object, at the projector's real resolution.
##
## Each layer is a Polygon2D holding the object's projector outline with the effect's shader,
## so effects stay inside their object. Effects that can spread (fire, smoke, drips...) get a
## quad around the object instead, big enough for their furthest Spread, and keep to the object
## in the shader; what they draw outside fades out, and stops softly at the projectable area.
## Layers draw in list order, the first at the bottom.
## The texture is shown live on the projector window by ProjectorOutput.show_texture().
class_name MappingRenderer
extends SubViewport

var playing := true
var show_time := 0.0
## Which outline of each object to draw: "projector" for the show, "camera" for the editor's
## preview over the still.
var outline_key := "projector"
## A layer shown for one object only until the next rebuild without it: the effect gallery's
## hover preview. {"object": Dictionary, "layer": Dictionary} or empty.
var preview := {}
## Outline of one object drawn on top, so you can see which one you're editing. Empty = none.
var highlight := PackedVector2Array()

var core: Object  # ProjectionCore, for the edge distance fields
var _scene_texture: Texture2D
var _background: ColorRect
var _picture: TextureRect  # optional picture under the effects (the editor's canvas shows the still)
var _layers: Node2D
var _highlight: Line2D
var _materials: Array[ShaderMaterial] = []
var _pairs := []  # [layer Dictionary, ShaderMaterial]; matched by identity, as equal layers can exist
var _edges := {}     # outline hash -> {"texture", "box", "max_distance"}
var _outsides := {}  # outline hash -> {"texture", "box", "max_distance"} over the spread quad
var _area_texture: Texture2D  # where light may go, in this renderer's pixels; null = anywhere
## Spread 1.0 lets an effect reach this many times the object's larger side.
const SPREAD_QUAD := 1.25


func _init() -> void:
	disable_3d = true
	transparent_bg = false
	render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_background = ColorRect.new()
	_background.color = Color.BLACK
	add_child(_background)
	_picture = TextureRect.new()
	_picture.stretch_mode = TextureRect.STRETCH_SCALE
	_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_picture.hide()
	add_child(_picture)
	_layers = Node2D.new()
	add_child(_layers)
	_highlight = Line2D.new()
	_highlight.width = 3.0
	_highlight.default_color = Color(1, 1, 1, 0.9)
	_highlight.closed = true
	add_child(_highlight)


func set_projector_size(projector_size: Vector2i) -> void:
	size = projector_size
	_background.size = Vector2(projector_size)
	_picture.size = Vector2(projector_size)


## Shows the scene picture under the effects, as a preview of how the lit scene will look.
func set_show_picture(on: bool) -> void:
	_picture.visible = on


## The camera still warped to the projector's view; effects that move the object's own
## picture read it. Without one they use mid grey.
func set_scene_image(image: Image) -> void:
	if image == null:
		image = Image.create(8, 8, false, Image.FORMAT_RGB8)
		image.fill(Color(0.5, 0.5, 0.5))
	_scene_texture = ImageTexture.create_from_image(image)
	_picture.texture = _scene_texture
	for m in _materials:
		m.set_shader_parameter("scene_tex", _scene_texture)


## Rebuilds every layer node from the objects (see SceneObjects; each may hold "layers").
func rebuild(objects: Array[Dictionary]) -> void:
	for c in _layers.get_children():
		_layers.remove_child(c)
		c.queue_free()
	_materials.clear()
	_pairs.clear()
	if _scene_texture == null:
		set_scene_image(null)
	for o in objects:
		var outline: PackedVector2Array = o.get(outline_key, PackedVector2Array())
		if not o.get("visible", true) or o.get("outside", false) or outline.size() < 3:
			continue
		var edge := _edge_for(outline)
		if edge.is_empty():
			continue
		var layers: Array = o.get("layers", []).duplicate()
		if not preview.is_empty() and is_same(preview.object, o):
			layers.append(preview.layer)
		for layer: Dictionary in layers:
			if layer.muted:
				continue
			var shader := EffectCatalog.shader(layer.effect)
			if shader == null:
				continue
			var mat := ShaderMaterial.new()
			mat.shader = shader
			mat.set_shader_parameter("scene_tex", _scene_texture)
			mat.set_shader_parameter("edge_tex", edge.texture)
			var box: Rect2i = edge.box
			mat.set_shader_parameter("bbox", Vector4(box.position.x, box.position.y, box.size.x, box.size.y))
			mat.set_shader_parameter("edge_max", edge.max_distance)
			mat.set_shader_parameter("proj_size", Vector2(size))
			mat.set_shader_parameter("t", show_time)
			_materials.append(mat)
			_pairs.append([layer, mat])
			apply_layer(layer)
			var poly := Polygon2D.new()
			poly.polygon = outline
			if EffectCatalog.spreads(layer.effect):
				var out := _outside_for(outline)
				if not out.is_empty():
					var ob: Rect2i = out.box
					mat.set_shader_parameter("out_tex", out.texture)
					mat.set_shader_parameter("obox", Vector4(ob.position.x, ob.position.y, ob.size.x, ob.size.y))
					mat.set_shader_parameter("out_max", out.max_distance)
					poly.polygon = PackedVector2Array([Vector2(ob.position), Vector2(ob.end.x, ob.position.y),
						Vector2(ob.end), Vector2(ob.position.x, ob.end.y)])
			if _area_texture != null:
				mat.set_shader_parameter("area_tex", _area_texture)
			poly.material = mat
			_layers.add_child(poly)
	_update_highlight()


## Pushes one layer's current settings to its shader, for live editing without a rebuild.
func apply_layer(layer: Dictionary) -> void:
	var mat: ShaderMaterial = null
	for pair in _pairs:
		if is_same(pair[0], layer):
			mat = pair[1]
	if mat == null:
		return
	mat.set_shader_parameter("speed", layer.speed)
	mat.set_shader_parameter("level", layer.level)
	mat.set_shader_parameter("color", layer.color)
	for id in layer.params:
		mat.set_shader_parameter(id, layer.params[id])


## Limits spreading effects to the projectable area (a polygon in this renderer's pixels), with
## a soft edge. Empty: no limit beyond the picture itself.
func set_area(polygon: PackedVector2Array) -> void:
	_area_texture = _white()
	if polygon.size() >= 3 and core != null and size.x > 0:
		var img: Image = core.polygon_mask(polygon, size, clampf(size.x * 0.012, 2.0, 30.0))
		if img != null:
			_area_texture = ImageTexture.create_from_image(img)
	for m in _materials:
		m.set_shader_parameter("area_tex", _area_texture)


func set_highlight(outline: PackedVector2Array) -> void:
	highlight = outline
	_update_highlight()


func layer_count() -> int:
	return _materials.size()


## The current frame. Only for tests and the simulated camera: it reads back from the GPU.
func grab_image() -> Image:
	if DisplayServer.get_name() == "headless":
		return null  # nothing is rendered without a GPU
	return get_texture().get_image()


func _update_highlight() -> void:
	_highlight.points = highlight
	_highlight.visible = highlight.size() >= 3


func _process(delta: float) -> void:
	if playing:
		show_time += delta
	for m in _materials:
		m.set_shader_parameter("t", show_time)


func _edge_for(outline: PackedVector2Array) -> Dictionary:
	var key := hash(outline)
	if not _edges.has(key):
		if core == null:
			return {}
		var d: Dictionary = core.edge_distance(outline, 512)
		if d.is_empty():
			return {}
		_edges[key] = {"texture": ImageTexture.create_from_image(d.image), "box": d.box,
			"max_distance": maxf(1.0, d.max_distance)}
	return _edges[key]


static var _white_tex: Texture2D


static func _white() -> Texture2D:
	if _white_tex == null:
		var img := Image.create(4, 4, false, Image.FORMAT_L8)
		img.fill(Color.WHITE)
		_white_tex = ImageTexture.create_from_image(img)
	return _white_tex


func _outside_for(outline: PackedVector2Array) -> Dictionary:
	var key := hash(outline)
	if not _outsides.has(key):
		if core == null:
			return {}
		var box := Rect2(outline[0], Vector2.ZERO)
		for p in outline:
			box = box.expand(p)
		var margin := ceili(maxf(box.size.x, box.size.y) * SPREAD_QUAD) + 2
		var d: Dictionary = core.outside_distance(outline, margin, 512)
		if d.is_empty():
			return {}
		_outsides[key] = {"texture": ImageTexture.create_from_image(d.image), "box": d.box,
			"max_distance": maxf(1.0, d.max_distance)}
	return _outsides[key]
