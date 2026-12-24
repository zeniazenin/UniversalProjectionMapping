## The part of the camera picture the projector can light, from the calibration.
##
## Create mode works in this area only: the canvas shows it straightened to the projector's
## shape (camera picture -> "view" pixels through the calibration's homography), Gemini is
## sent only this picture, and outlines are clipped to it. The area is what the projector
## actually lights, so a table in front of the wall, which catches light lower in the
## picture than the wall would, is part of it: the canvas grows to show it and anything
## unlit is blanked. The homography keeps the picture whole; outlines still reach the
## projector through the dense per-pixel map, so light lands on real 3D objects.
class_name ProjectableArea
extends RefCounted

## Pieces of an outline smaller than this share of the area are slivers and are dropped.
const SLIVER := 0.003

var view_size := Vector2i.ZERO          # straightened picture, the projector's aspect ratio
var camera_size := Vector2i.ZERO        # the still it applies to
var to_view := PackedFloat64Array()     # camera still px -> view px, row-major 3x3
var to_camera := PackedFloat64Array()   # view px -> camera still px
var polygon := PackedVector2Array()     # the area in camera still px, clipped to the frame
var partly_outside := false             # part of the projection is outside the camera's view
var projector_rect := Rect2()           # the projector's own rectangle, in view px
var _area := 0.0


## The area for a still of `still_size`, or null without a usable calibration.
static func from_calibration(core: Object, still_size: Vector2i) -> ProjectableArea:
	if core == null or not core.has_method("calibration_homography") or not core.has_calibration():
		return null
	var h: PackedFloat64Array = core.calibration_homography()
	if h.size() != 9:
		return null
	var info: Dictionary = core.calibration_info()
	var lit := PackedVector2Array()
	if core.has_method("calibration_lit_outline"):
		lit = core.calibration_lit_outline()
	return create(h, Vector2i(info.camera_size), Vector2i(info.projector_size), still_size, lit)


## h: calibration camera px -> projector px. lit: outline of the lit camera pixels (calibration
## camera px); empty to use the projector's rectangle on the wall.
static func create(h: PackedFloat64Array, cal_camera: Vector2i, projector: Vector2i, still_size: Vector2i,
		lit := PackedVector2Array()) -> ProjectableArea:
	if cal_camera.x <= 0 or projector.x <= 0 or still_size.x <= 0:
		return null
	var a := ProjectableArea.new()
	a.camera_size = still_size
	# still px -> calibration camera px -> projector px.
	var still_to_cal := PackedFloat64Array([float(cal_camera.x) / still_size.x, 0, 0, 0, float(cal_camera.y) / still_size.y, 0, 0, 0, 1])
	var still_to_proj := mul(h, still_to_cal)
	var proj_to_still := inverse(still_to_proj)
	if proj_to_still.is_empty():
		return null
	var corners := PackedVector2Array()
	for p in [Vector2.ZERO, Vector2(projector.x, 0), Vector2(projector), Vector2(0, projector.y)]:
		corners.append(apply(proj_to_still, p))
	# Straightened size: the projector's shape, about as many pixels across as the camera
	# sees (a little more for sharp edges), at most the projector's own resolution.
	var w := 0.0
	for i in 4:
		w = maxf(w, corners[i].distance_to(corners[(i + 1) % 4]))
	var vw := clampi(roundi(w * 1.5), 960, maxi(960, projector.x))
	a.view_size = Vector2i(vw, maxi(1, roundi(vw * float(projector.y) / projector.x)))
	var proj_to_view := PackedFloat64Array([float(a.view_size.x) / projector.x, 0, 0, 0, float(a.view_size.y) / projector.y, 0, 0, 0, 1])
	a.to_view = mul(proj_to_view, still_to_proj)
	a.to_camera = inverse(a.to_view)
	var frame := PackedVector2Array([Vector2.ZERO, Vector2(still_size.x, 0), Vector2(still_size), Vector2(0, still_size.y)])
	var inside := Geometry2D.intersect_polygons(corners, frame)
	if inside.is_empty():
		return null
	a.polygon = _largest(inside)
	a.partly_outside = _poly_area(corners) > _poly_area(a.polygon) * 1.01
	# What's really lit, when known and sensible (a stray reflection can't replace the area).
	if lit.size() >= 3:
		var k := Vector2(still_size) / Vector2(cal_camera)
		var lit_still := PackedVector2Array()
		for p in lit:
			lit_still.append(p * k)
		var lit_in := Geometry2D.intersect_polygons(lit_still, frame)
		if not lit_in.is_empty():
			var piece := _largest(lit_in)
			var overlap := Geometry2D.intersect_polygons(piece, a.polygon)
			if not overlap.is_empty() and _poly_area(_largest(overlap)) > 0.5 * _poly_area(a.polygon):
				# The projector's rectangle on the wall stays in (dark things there are still lit);
				# the lit region adds what sticks out of it, like a table in front.
				a.polygon = _largest(Geometry2D.merge_polygons(a.polygon, piece))
	# Grow the canvas to show lit parts beyond the projector's rectangle (at most half again).
	a.projector_rect = Rect2(Vector2.ZERO, Vector2(a.view_size))
	var box := a.projector_rect
	for p in a.polygon:
		box = box.expand(apply(a.to_view, p))
	var limit := a.projector_rect.grow_individual(a.view_size.x * 0.25, a.view_size.y * 0.25, a.view_size.x * 0.25, a.view_size.y * 0.25)
	box = box.intersection(limit)
	var origin := (box.position + Vector2(0.01, 0.01)).floor()  # rounding noise isn't growth
	var end := (box.end - Vector2(0.01, 0.01)).ceil()
	if origin != Vector2.ZERO or end != Vector2(a.view_size):
		a.to_view = mul(PackedFloat64Array([1, 0, -origin.x, 0, 1, -origin.y, 0, 0, 1]), a.to_view)
		a.to_camera = inverse(a.to_view)
		a.view_size = Vector2i(end - origin)
		a.projector_rect.position -= origin
	a._area = _poly_area(a.polygon)
	return a


static func _largest(pieces: Array) -> PackedVector2Array:
	var best := PackedVector2Array()
	for piece in pieces:
		if _poly_area(piece) > _poly_area(best):
			best = piece
	return best


func view_point(p: Vector2) -> Vector2:
	return apply(to_view, p)


func camera_point(q: Vector2) -> Vector2:
	return apply(to_camera, q)


func view_points(pts: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		out.append(apply(to_view, p))
	return out


func camera_points(pts: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q in pts:
		out.append(apply(to_camera, q))
	return out


## The straightened picture of the area, from the full still.
func view_image(core: Object, still: Image) -> Image:
	if still == null:
		return null
	# Anything outside the area (unlit) is blanked: not shown, and never sent to Gemini.
	return core.warp_perspective_masked(still, to_view, view_size, polygon)


## An outline (camera px) cut to the area: the largest piece inside, or empty when nothing
## or only a sliver is inside.
func clip(outline: PackedVector2Array) -> PackedVector2Array:
	if outline.size() < 3:
		return PackedVector2Array()
	var pieces := Geometry2D.intersect_polygons(outline, polygon)
	var best := PackedVector2Array()
	var best_area := 0.0
	for piece in pieces:
		var a := _poly_area(piece)
		if a > best_area:
			best_area = a
			best = piece
	if best_area < _area * SLIVER:
		return PackedVector2Array()
	return best


## True when the whole outline is inside the area.
func contains(outline: PackedVector2Array) -> bool:
	for p in outline:
		if not Geometry2D.is_point_in_polygon(p, polygon):
			return false
	return true


# ---------------------------------------------------------------- 3x3 matrices, row-major

static func apply(m: PackedFloat64Array, p: Vector2) -> Vector2:
	var w := m[6] * p.x + m[7] * p.y + m[8]
	if absf(w) < 1e-12:
		w = 1e-12
	return Vector2((m[0] * p.x + m[1] * p.y + m[2]) / w, (m[3] * p.x + m[4] * p.y + m[5]) / w)


static func mul(a: PackedFloat64Array, b: PackedFloat64Array) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(9)
	for r in 3:
		for c in 3:
			out[r * 3 + c] = a[r * 3] * b[c] + a[r * 3 + 1] * b[3 + c] + a[r * 3 + 2] * b[6 + c]
	return out


static func inverse(m: PackedFloat64Array) -> PackedFloat64Array:
	var a := m[0]; var b := m[1]; var c := m[2]
	var d := m[3]; var e := m[4]; var f := m[5]
	var g := m[6]; var h := m[7]; var i := m[8]
	var det := a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
	if absf(det) < 1e-15:
		return PackedFloat64Array()
	var k := 1.0 / det
	return PackedFloat64Array([
		(e * i - f * h) * k, (c * h - b * i) * k, (b * f - c * e) * k,
		(f * g - d * i) * k, (a * i - c * g) * k, (c * d - a * f) * k,
		(d * h - e * g) * k, (b * g - a * h) * k, (a * e - b * d) * k])


static func _poly_area(p: PackedVector2Array) -> float:
	var s := 0.0
	for k in p.size():
		var q := p[(k + 1) % p.size()]
		s += p[k].x * q.y - q.x * p[k].y
	return absf(s) * 0.5
