## The objects found in the scene: names, colours and outlines, in both camera and projector space.
class_name SceneObjects
extends RefCounted

const VERSION := 1

## Each: {"label": String, "color": Color, "visible": bool,
##        "camera": PackedVector2Array (still pixels), "projector": PackedVector2Array,
##        "layers": Array of effect layers, see EffectCatalog}
var objects: Array[Dictionary] = []
var image_size := Vector2i.ZERO
var projector_size := Vector2i.ZERO
## Show settings saved with the objects.
var brightness := 1.0


func clear() -> void:
	objects.clear()


func add(label: String, camera: PackedVector2Array, projector: PackedVector2Array) -> void:
	# Golden-ratio hue steps keep neighbours in the list easy to tell apart.
	var used := {}
	for o in objects:
		used[o.color.to_html(false)] = true
	var n := objects.size()
	var color := Color.from_hsv(fposmod(0.55 + n * 0.618034, 1.0), 0.75, 1.0)
	while used.has(color.to_html(false)):
		n += 1
		color = Color.from_hsv(fposmod(0.55 + n * 0.618034, 1.0), 0.75, 1.0)
	objects.append({"label": label, "color": color, "visible": true, "camera": camera, "projector": projector,
		"layers": []})


## Outlines of the visible objects as the projector should show them.
func render(core: Object) -> Image:
	var outlines := []
	var colors := PackedColorArray()
	for o in objects:
		if o.visible:
			outlines.append(o.projector)
			colors.append(o.color)
	return core.render_outlines(outlines, colors, projector_size, maxi(2, roundi(projector_size.y / 270.0)))


func save(path: String) -> Error:
	var list := []
	for o in objects:
		list.append({
			"label": o.label, "color": o.color.to_html(false), "visible": o.visible,
			"camera": _pack(o.camera), "projector": _pack(o.projector),
			"layers": o.get("layers", []).map(EffectCatalog.layer_to_json)})
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify({
		"version": VERSION,
		"image_size": [image_size.x, image_size.y],
		"projector_size": [projector_size.x, projector_size.y],
		"brightness": brightness,
		"objects": list}, "\t"))
	return f.get_error()


## Replaces the contents. Leaves them untouched and returns false if the file can't be used.
func load_file(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary:
		return false
	var d: Dictionary = json.data
	var img := _unpack([d.get("image_size")])
	var proj := _unpack([d.get("projector_size")])
	if int(d.get("version", 0)) != VERSION or img.is_empty() or proj.is_empty() or not d.get("objects") is Array:
		return false
	var list: Array[Dictionary] = []
	for o in d.objects:
		if not o is Dictionary:
			continue
		var projector := _unpack(o.get("projector"))
		if projector.size() < 3 and _unpack(o.get("camera")).size() < 3:
			continue
		var layers := []
		for l in o.get("layers") if o.get("layers") is Array else []:
			var layer := EffectCatalog.clean_layer(l)
			if not layer.is_empty():
				layers.append(layer)
		list.append({
			"label": str(o.get("label", "Object")), "color": Color.from_string(str(o.get("color", "")), Color.WHITE),
			"visible": bool(o.get("visible", true)), "camera": _unpack(o.get("camera")), "projector": projector,
			"layers": layers})
	objects = list
	image_size = Vector2i(img[0])
	projector_size = Vector2i(proj[0])
	var b = d.get("brightness", 1.0)
	brightness = clampf(float(b), 0.0, 1.0) if (b is float or b is int) else 1.0
	return true


static func _pack(pts: PackedVector2Array) -> Array:
	var out := []
	for p in pts:
		out.append([snappedf(p.x, 0.01), snappedf(p.y, 0.01)])
	return out


static func _unpack(v: Variant) -> PackedVector2Array:
	var out := PackedVector2Array()
	if v is Array:
		for p in v:
			if p is Array and p.size() == 2 and (p[0] is float or p[0] is int) and (p[1] is float or p[1] is int):
				out.append(Vector2(p[0], p[1]))
	return out
