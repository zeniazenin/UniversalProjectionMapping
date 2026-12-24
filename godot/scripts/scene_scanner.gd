## Finds objects in a camera still with the Gemini API.
##
## scan() asks a Gemini model for labels, boxes and contours. refine() asks Nano Banana 3 for a
## cutout of one object and uses its transparency as a more exact outline.
##
## Requests use the Interactions API with store=false, so Google doesn't keep the stills in the
## project's interaction history.
##   https://ai.google.dev/gemini-api/docs/image-understanding#segmentation
##   https://ai.google.dev/gemini-api/docs/image-generation#object-segmentation
class_name SceneScanner
extends Node

const ENDPOINT := "https://generativelanguage.googleapis.com/v1beta/interactions"
const API_REVISION := "2026-05-20"
const DEFAULT_VISION_MODEL := "gemini-helium"
const DEFAULT_IMAGE_MODEL := "gemini-nano-banana-3"
const MAX_IMAGE_SIDE := 1024
const MAX_OBJECTS := 25
## "low" scans a room in ~13 s with the same outlines as "high" (~60 s); "minimal" loses detail on thin shapes.
const SCAN_THINKING := "low"
const TIMEOUT_S := 180.0
const MIN_REFINE_OVERLAP := 0.5  # below this the cutout shows something else, or it moved

## Aspect ratios Nano Banana accepts. Others are padded to the nearest one.
const IMAGE_RATIOS := ["1:1", "2:3", "3:2", "3:4", "4:3", "4:5", "5:4", "9:16", "16:9", "21:9"]

const SCAN_PROMPT := """Give the segmentation masks for every distinct physical object and flat surface in this image that would be worth projecting light effects onto, such as furniture, boxes, frames, plants, shelves, doors and wall areas.
Skip people, the camera's own shadow and anything too small to project onto. List each object once, largest first, at most %d.
Output a JSON list of segmentation masks where each entry contains the 2D bounding box in the key "box_2d" as [ymin, xmin, ymax, xmax] normalized to 0-1000, the segmentation mask in key "mask" as a polygon of [x,y] coordinates normalized to 0-1000 that follows the object's visible edge closely, and the text label in the key "label". Use short descriptive labels."""

const FIND_PROMPT := """Find this one object in the image: "%s".
Output a JSON list with one segmentation mask for it, where the entry contains the 2D bounding box in the key "box_2d" as [ymin, xmin, ymax, xmax] normalized to 0-1000, the segmentation mask in key "mask" as a polygon of [x,y] coordinates normalized to 0-1000 that follows the object's visible edge closely, and a short descriptive label in the key "label". If several match, pick the one that fits the description best. If it is not in the image, output an empty list."""

const REFINE_PROMPT := """Segment and extract only the %s onto a transparent background. It is the one inside the box from x=%d, y=%d to x=%d, y=%d, where the image spans 0-1000 in both directions.
Keep the object at its original canvas position, scale, lighting, and edge detail. Remove all other objects, shadows, and background."""

const SCAN_SCHEMA := {
	"type": "object",
	"properties": {
		"boxes": {
			"type": "array",
			"items": {
				"type": "object",
				"properties": {
					"box_2d": {"type": "array", "items": {"type": "integer"}},
					"mask": {"type": "array", "items": {"type": "array", "items": {"type": "integer"}}},
					"label": {"type": "string"},
				},
				"required": ["box_2d", "mask", "label"],
			},
		},
	},
	"required": ["boxes"],
}

var core: Object  # ProjectionCore

## Replaces the network in tests: called with the request Dictionary, returns
## {"result", "code", "body"} like the real request.
var transport := Callable()

## Requests in flight, each with its own HTTPRequest, so several can run at once.
var _jobs: Array[_Job] = []


class _Job:
	signal done(response: Dictionary)
	var http: HTTPRequest
	var finished := false
	var response := {}

	func finish(r: Dictionary) -> void:
		if not finished:
			finished = true
			response = r
			done.emit(r)


static func has_key() -> bool:
	return Env.get_value("GEMINI_API_KEY") != ""


static func missing_key_message() -> String:
	return "Add your Gemini key to .env: open %s and fill in GEMINI_API_KEY." % Env.file_path()


## Stops every running request. Each waiting call returns {"ok": false, "cancelled": true}.
func cancel() -> void:
	for job in _jobs.duplicate():
		if job.http:
			job.http.cancel_request()
		job.finish({"cancelled": true})


func busy() -> bool:
	return not _jobs.is_empty()


## Returns {"ok": true, "objects": [{"label", "box": Rect2i, "outline": PackedVector2Array}]}
## with everything in `image` pixels, or {"ok": false, "error": String}.
func scan(image: Image) -> Dictionary:
	var reply := await _send(scan_request(image))
	if not reply.ok:
		return reply
	var parsed := parse_scan(reply.text)
	if not parsed.ok:
		return parsed
	var objects := []
	for item in parsed.items:
		var outline := item_outline(item, image.get_size())
		if outline.size() >= 3:
			objects.append({"label": item.label, "box": scale_box(item.box, image.get_size()), "outline": outline})
	if objects.is_empty():
		return _error("No objects found. Try more light on the scene, or move the camera.")
	return {"ok": true, "objects": objects}


## Finds one object from a description ("the vase on the left shelf").
## Returns {"ok": true, "label": String, "outline": PackedVector2Array} in `image` pixels, or {"ok": false, "error"}.
func find_object(image: Image, description: String) -> Dictionary:
	var reply := await _send(find_request(image, description))
	if not reply.ok:
		return reply
	var parsed := parse_scan(reply.text)
	if not parsed.ok:
		return _error("Gemini couldn't find \"%s\" in the still. Try describing it differently." % description)
	var item: Dictionary = parsed.items[0]
	var outline := item_outline(item, image.get_size())
	if outline.size() < 3:
		return _error("Gemini found \"%s\" but its outline was unusable. Try again." % description)
	return {"ok": true, "label": item.label, "outline": outline}


## Sends any Interactions API body; returns read_reply()'s result.
func send(body: Dictionary) -> Dictionary:
	return await _send(body)


## Returns {"ok": true, "outline": PackedVector2Array} in `image` pixels, or {"ok": false, "error"}.
func refine(image: Image, label: String, outline: PackedVector2Array) -> Dictionary:
	var canvas := ratio_canvas(image.get_size())
	var reply := await _send(refine_request(image, label, outline, canvas))
	if not reply.ok:
		return reply
	if reply.image == null:
		return _error("Nano Banana didn't return a cutout. The outline is unchanged.")
	return cutout_outline(reply.image, canvas.size, image.get_size(), outline)


# ---------------------------------------------------------------- requests

static func scan_request(image: Image) -> Dictionary:
	return {
		"model": Env.get_value("GEMINI_VISION_MODEL", DEFAULT_VISION_MODEL),
		"store": false,
		"input": [
			{"type": "text", "text": SCAN_PROMPT % MAX_OBJECTS},
			{"type": "image", "mime_type": "image/jpeg", "data": encode_jpeg(image)},
		],
		"response_format": {"type": "text", "mime_type": "application/json", "schema": SCAN_SCHEMA},
		"generation_config": {"thinking_level": SCAN_THINKING},
	}


static func find_request(image: Image, description: String) -> Dictionary:
	var body := scan_request(image)
	body.input[0].text = FIND_PROMPT % description.replace("\"", "'")
	return body


static func refine_request(image: Image, label: String, outline: PackedVector2Array, canvas: Dictionary) -> Dictionary:
	var box := Rect2(outline[0], Vector2.ZERO)
	for p in outline:
		box = box.expand(p)
	var k := Vector2(1000.0, 1000.0) / Vector2(canvas.size)
	var lo := (box.position * k).round()
	var hi := (box.end * k).round()
	return {
		"model": Env.get_value("GEMINI_IMAGE_MODEL", DEFAULT_IMAGE_MODEL),
		"store": false,
		"input": [
			{"type": "image", "mime_type": "image/jpeg", "data": encode_jpeg(pad_image(image, canvas.size))},
			{"type": "text", "text": REFINE_PROMPT % [label, lo.x, lo.y, hi.x, hi.y]},
		],
		"response_format": {
			"type": "image", "background": "transparent", "mime_type": "image/png",
			"image_size": "1K", "aspect_ratio": canvas.ratio,
		},
	}


## Base64 JPEG, shrunk so the long side is at most MAX_IMAGE_SIDE.
static func encode_jpeg(image: Image) -> String:
	var img: Image = image.duplicate()
	var s := float(MAX_IMAGE_SIDE) / maxi(img.get_width(), img.get_height())
	if s < 1.0:
		img.resize(maxi(1, roundi(img.get_width() * s)), maxi(1, roundi(img.get_height() * s)), Image.INTERPOLATE_LANCZOS)
	return Marshalls.raw_to_base64(img.save_jpg_to_buffer(0.9))


## The supported aspect ratio closest to an image, and the size that image has once padded to it.
static func ratio_canvas(size: Vector2i) -> Dictionary:
	var aspect := float(size.x) / size.y
	var best := ""
	var best_aspect := 1.0
	for r: String in IMAGE_RATIOS:
		var a := float(r.get_slice(":", 0)) / float(r.get_slice(":", 1))
		if best == "" or absf(log(a / aspect)) < absf(log(best_aspect / aspect)):
			best = r
			best_aspect = a
	var canvas := size
	if absf(best_aspect / aspect - 1.0) > 0.01:
		if best_aspect > aspect:
			canvas.x = roundi(size.y * best_aspect)
		else:
			canvas.y = roundi(size.x / best_aspect)
	return {"ratio": best, "size": canvas}


## Black padding on the right or bottom, so image pixels keep their coordinates.
static func pad_image(image: Image, canvas: Vector2i) -> Image:
	if canvas == image.get_size():
		return image
	var src: Image = image.duplicate()
	src.convert(Image.FORMAT_RGB8)
	var out := Image.create(canvas.x, canvas.y, false, Image.FORMAT_RGB8)
	out.blit_rect(src, Rect2i(Vector2i.ZERO, src.get_size()), Vector2i.ZERO)
	return out


func _send(body: Dictionary) -> Dictionary:
	var job := _Job.new()
	_jobs.append(job)
	if transport.is_valid():
		_run_transport(job, body)
	else:
		var key := Env.get_value("GEMINI_API_KEY")
		if key == "":
			_jobs.erase(job)
			return _error(missing_key_message())
		job.http = HTTPRequest.new()
		job.http.timeout = TIMEOUT_S
		job.http.max_redirects = 0  # never forward the key to another host
		add_child(job.http)
		job.http.request_completed.connect(func(result: int, code: int, _h, data: PackedByteArray):
			job.finish({"result": result, "code": code, "body": data}))
		var headers := PackedStringArray([
			"Content-Type: application/json", "Api-Revision: " + API_REVISION, "x-goog-api-key: " + key])
		var err := job.http.request(ENDPOINT, headers, HTTPClient.METHOD_POST, JSON.stringify(body))
		if err != OK:
			job.finish({"result": HTTPRequest.RESULT_CANT_CONNECT, "code": 0, "body": PackedByteArray(),
				"error": "Couldn't start the request to Gemini (%s)." % error_string(err)})
	if not job.finished:
		await job.done
	var response := job.response
	_jobs.erase(job)
	if job.http:
		job.http.queue_free()
	if response.get("cancelled", false):
		return {"ok": false, "cancelled": true, "error": "Cancelled."}
	if response.has("error"):
		return _error(response.error)
	return read_reply(response.result, response.code, response.body)


func _run_transport(job: _Job, body: Dictionary) -> void:
	var response: Dictionary = await transport.call(body)
	job.finish(response)


# ---------------------------------------------------------------- responses

## HTTP response -> {"ok": true, "text": String, "image": Image or null} or {"ok": false, "error"}.
static func read_reply(result: int, code: int, body: PackedByteArray) -> Dictionary:
	if result == HTTPRequest.RESULT_TIMEOUT:
		return _error("Gemini took too long to answer. Try again.")
	if result != HTTPRequest.RESULT_SUCCESS:
		return _error("Couldn't reach Gemini. Check the internet connection.")
	var data = _parse_json(body.get_string_from_utf8())
	if code != 200:
		return _error(_http_error(code, data))
	if not data is Dictionary:
		return _error("Gemini sent an answer this app can't read.")
	var text := ""
	var image: Image = null
	for s in _array(data.get("steps")):
		if not s is Dictionary or s.get("type") != "model_output":
			continue
		for c in _array(s.get("content")):
			if not c is Dictionary:
				continue
			if c.get("type") == "text":
				text += str(c.get("text", ""))
			elif c.get("type") == "image" and c.get("data") is String:
				image = decode_image(c.data)
	if text == "" and image == null:
		return _error("Gemini sent an empty answer (status: %s). Try again." % str(data.get("status", "unknown")))
	return {"ok": true, "text": text, "image": image}


static func _http_error(code: int, data: Variant) -> String:
	var detail := ""
	if data is Array and not data.is_empty():
		data = data[0]
	if data is Dictionary and data.get("error") is Dictionary:
		detail = str(data.error.get("message", "")).strip_edges().left(300)
	var key := Env.get_value("GEMINI_API_KEY")
	if key != "":
		detail = detail.replace(key, "(key)")
	var what := "Gemini returned error %d." % code
	if code in [401, 403] or (code == 400 and detail.to_lower().contains("api key")):
		what = "Gemini rejected the API key. Check GEMINI_API_KEY in %s." % Env.file_path()
	elif code == 404:
		what = "Gemini doesn't know this model. Check GEMINI_VISION_MODEL and GEMINI_IMAGE_MODEL in .env."
	elif code == 429:
		what = "Gemini's usage limit is reached. Wait a minute, or check the plan and billing for this key."
	elif code >= 500:
		what = "Gemini is having trouble (error %d). Try again in a moment." % code
	return what if detail == "" else what + " " + detail


## Model text -> {"ok": true, "items": [{"label", "box": Rect2 in 0-1000, "mask"}]}.
## Accepts a bare list or an object holding one, with or without a code fence or text around it.
static func parse_scan(text: String) -> Dictionary:
	var data = _extract_json(text)
	if data is Dictionary:
		if data.has("box_2d"):
			data = [data]
		else:
			for v in data.values():
				if v is Array:
					data = v
					break
	if not data is Array:
		return _error("Gemini's answer wasn't a list of objects. Try again.")
	var items := []
	for e in data:
		if not e is Dictionary:
			continue
		var box = _read_box(e.get("box_2d"))
		if box == null:
			continue
		var label := str(e.get("label", "")).strip_edges()
		items.append({"label": label if label != "" else "Object %d" % (items.size() + 1), "box": box, "mask": e.get("mask")})
	if items.is_empty():
		return _error("No objects found. Try more light on the scene, or move the camera.")
	return {"ok": true, "items": items}


## One parsed item -> outline in image pixels. The docs describe the mask both as a polygon and as
## a base64 PNG covering the box, so either works; without a usable mask the box is the outline.
func item_outline(item: Dictionary, image_size: Vector2i) -> PackedVector2Array:
	var outline := PackedVector2Array()
	if item.mask is String:
		var mask := decode_image(item.mask)
		if mask:
			outline = core.mask_to_outline(mask, scale_box(item.box, image_size), image_size)
	else:
		var polygon := _read_polygon(item.mask, item.box)
		if polygon.size() >= 3:
			outline = core.polygon_to_outline(_scale_points(polygon, image_size), image_size)
	if outline.size() < 3:
		var b: Rect2 = item.box
		outline = core.polygon_to_outline(_scale_points(PackedVector2Array([
			b.position, Vector2(b.end.x, b.position.y), b.end, Vector2(b.position.x, b.end.y)]), image_size), image_size)
	return outline


## Transparent cutout -> outline, rejected if it doesn't match the object it was made from.
func cutout_outline(cutout: Image, canvas: Vector2i, image_size: Vector2i, previous: PackedVector2Array) -> Dictionary:
	if cutout.detect_alpha() == Image.ALPHA_NONE:
		return _error("Nano Banana's cutout has no transparency. The outline is unchanged.")
	var got := float(cutout.get_width()) / cutout.get_height()
	if absf(got / (float(canvas.x) / canvas.y) - 1.0) > 0.03:
		return _error("Nano Banana's cutout has a different shape from the still. The outline is unchanged.")
	var outline: PackedVector2Array = core.mask_to_outline(cutout, Rect2i(Vector2i.ZERO, canvas), image_size)
	if outline.size() < 3 or core.outline_overlap(outline, previous, image_size) < MIN_REFINE_OVERLAP:
		return _error("Nano Banana's cutout doesn't line up with this object. The outline is unchanged.")
	return {"ok": true, "outline": outline}


static func scale_box(box: Rect2, image_size: Vector2i) -> Rect2i:
	var k := Vector2(image_size) / 1000.0
	var lo := Vector2i((box.position * k).round())
	return Rect2i(lo, Vector2i((box.end * k).round()) - lo)


## Base64 (optionally a data: URI) PNG, JPEG or WebP -> Image, or null.
static func decode_image(base64: String) -> Image:
	if base64.begins_with("data:"):
		base64 = base64.get_slice(",", 1)
	var bytes := Marshalls.base64_to_raw(base64.strip_edges())
	if bytes.size() < 12:
		return null
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	if bytes[0] == 0x89 and bytes[1] == 0x50:
		err = img.load_png_from_buffer(bytes)
	elif bytes[0] == 0xFF and bytes[1] == 0xD8:
		err = img.load_jpg_from_buffer(bytes)
	elif bytes.slice(8, 12).get_string_from_ascii() == "WEBP":
		err = img.load_webp_from_buffer(bytes)
	return img if err == OK and not img.is_empty() else null


static func _error(message: String) -> Dictionary:
	return {"ok": false, "error": message}


static func _array(v: Variant) -> Array:
	return v if v is Array else []


## JSON.parse_string() prints an engine error for bad input; this stays quiet and returns null.
static func _parse_json(text: String) -> Variant:
	var json := JSON.new()
	return json.data if json.parse(text) == OK else null


static func _extract_json(text: String) -> Variant:
	var t := text.strip_edges()
	var data = _parse_json(t)
	if data != null:
		return data
	var fence := t.find("```")
	if fence >= 0:
		var start := t.find("\n", fence)
		var end := t.find("```", start)
		if start >= 0:
			data = _parse_json(t.substr(start, end - start if end >= 0 else -1))
			if data != null:
				return data
	for pair in ["[]", "{}"]:
		var a := t.find(pair[0])
		var b := t.rfind(pair[1])
		if a >= 0 and b > a:
			data = _parse_json(t.substr(a, b - a + 1))
			if data != null:
				return data
	return null


static func _is_number(v: Variant) -> bool:
	return v is float or v is int


## [ymin, xmin, ymax, xmax] in 0-1000 -> Rect2 with x across, or null if unusable.
static func _read_box(v: Variant) -> Variant:
	if not v is Array or v.size() != 4 or not v.all(_is_number):
		return null
	var a := Vector2(clampf(v[1], 0, 1000), clampf(v[0], 0, 1000))
	var b := Vector2(clampf(v[3], 0, 1000), clampf(v[2], 0, 1000))
	var box := Rect2(a, b - a).abs()
	return box if box.size.x >= 1 and box.size.y >= 1 else null


## Mask polygon -> points in 0-1000 image space. Documented as [x, y] over the whole image; models
## sometimes answer [y, x] or relative to the box, so take the reading that fits the box best.
static func _read_polygon(v: Variant, box: Rect2) -> PackedVector2Array:
	var pts := PackedVector2Array()
	if not v is Array:
		return pts
	if v.size() >= 6 and v.all(_is_number):  # flat x, y, x, y...
		for i in range(0, v.size() - 1, 2):
			pts.append(Vector2(v[i], v[i + 1]))
	else:
		for p in v:
			if p is Array and p.size() >= 2 and _is_number(p[0]) and _is_number(p[1]):
				pts.append(Vector2(p[0], p[1]))
	if pts.size() < 3:
		return PackedVector2Array()
	var swapped := PackedVector2Array()
	var relative := PackedVector2Array()
	for p in pts:
		swapped.append(Vector2(p.y, p.x))
		relative.append(box.position + p / 1000.0 * box.size)
	var best := pts
	var best_fit := _box_fit(pts, box)
	for option: PackedVector2Array in [swapped, relative]:
		var fit := _box_fit(option, box)
		if fit > best_fit + 0.25:  # only leave the documented format when it's clearly wrong
			best = option
			best_fit = fit
	return best if best_fit > 0.1 else PackedVector2Array()


static func _box_fit(pts: PackedVector2Array, box: Rect2) -> float:
	var r := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		r = r.expand(p)
	var shared := r.intersection(box).get_area()
	var total := r.get_area() + box.get_area() - shared
	return shared / total if total > 0 else 0.0


static func _scale_points(pts: PackedVector2Array, image_size: Vector2i) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		out.append(p * Vector2(image_size) / 1000.0)
	return out
