## Which camera and projector are which, by identity rather than by position.
##
## Windows renumbers cameras when one is plugged in or out, and two projectors can share a
## resolution, so neither an index nor a size says which device a choice or a calibration
## belongs to. Pure functions on the device lists ProjectionCore reports, so tests can feed
## made-up lists.
class_name Devices
extends RefCounted

const BUILTIN_WORDS := ["integrated", "built-in", "builtin", "true vision", "truevision", "facetime",
	"internal", "front camera", "rear camera", "hd user facing", "user facing", "world facing"]
const IR_WORDS := ["infrared", " ir ", "ir camera", "windows hello", "depth"]
const VIRTUAL_WORDS := ["virtual", "obs-camera", "obs camera", "snap camera", "xsplit", "nvidia broadcast",
	"manycam", "camtwist", "droidcam", "epoccam", "iriun", "mmhmm", "streamlabs", "splitcam", "vcam"]


## A camera's identity that survives moving it to another USB port: the USB vendor and
## product ids plus the name. Falls back to the device path, then the name.
static func camera_id(device: Dictionary) -> String:
	var path := String(device.get("id", "")).to_lower()
	var name := String(device.get("name", ""))
	var m := RegEx.create_from_string("vid_[0-9a-f]{4}&pid_[0-9a-f]{4}").search(path)
	if m:
		return m.get_string() + "|" + name
	if path != "":
		return path
	return name


## "external", "builtin", "ir" or "virtual", from the name (and the path where it helps).
static func camera_kind(device: Dictionary) -> String:
	var name := " " + String(device.get("name", "")).to_lower() + " "
	for w in VIRTUAL_WORDS:
		if name.contains(w):
			return "virtual"
	for w in IR_WORDS:
		if name.contains(w):
			return "ir"
	for w in BUILTIN_WORDS:
		if name.contains(w):
			return "builtin"
	var path := String(device.get("id", "")).to_lower()
	if path != "" and not path.contains("usb"):
		return "builtin"  # cameras on the laptop's own bus (MIPI) have no USB path
	return "external"


static func _is_local_index(s: String) -> bool:
	return s.is_valid_int()


## Picks the camera to open. `devices` is ProjectionCore.list_camera_devices() (position N is
## source "N"); `saved` is {"source", "id", "name"} from the last pick in the app; `env` is
## CAMERA_SOURCE from .env. Order:
##   1. the camera last picked in the app, by identity: if it isn't connected, nothing is
##      picked and `missing` names it, so the app can wait for it instead of switching
##   2. CAMERA_SOURCE when it is a URL, a file or a camera name
##   3. an external camera (not built-in, infrared or virtual)
##   4. CAMERA_SOURCE when it is a bare number (numbers move when devices are replugged)
##   5. any other ordinary camera
## Returns {"source", "why", "missing", "from_env"}.
static func pick_camera(devices: Array, saved: Dictionary, env: String) -> Dictionary:
	var out := {"source": "", "why": "", "missing": "", "from_env": false}
	var saved_source := String(saved.get("source", ""))
	var saved_id := String(saved.get("id", ""))
	var saved_name := String(saved.get("name", ""))
	# 1. The last pick. Old settings saved only an index, which isn't an identity: skipped.
	if saved_id != "":
		for i in devices.size():
			if camera_id(devices[i]) == saved_id:
				return {"source": str(i), "why": "last used", "missing": "", "from_env": false}
		for i in devices.size():
			if String(devices[i].get("name", "")) == saved_name and saved_name != "":
				return {"source": str(i), "why": "last used", "missing": "", "from_env": false}
		out.missing = saved_name if saved_name != "" else "The camera you picked"
		return out
	if saved_source != "" and not _is_local_index(saved_source):
		return {"source": saved_source, "why": "last used", "missing": "", "from_env": false}
	# 2. .env: an address, a file or a name.
	env = env.strip_edges()
	if env != "" and not _is_local_index(env):
		if env == "sim" or env.contains("://") or env.get_extension().to_lower() in ["jpg", "jpeg", "png"]:
			return {"source": env, "why": "CAMERA_SOURCE in .env", "missing": "", "from_env": true}
		for i in devices.size():
			if String(devices[i].get("name", "")).to_lower().contains(env.to_lower()):
				return {"source": str(i), "why": "CAMERA_SOURCE in .env", "missing": "", "from_env": true}
		out.missing = env
		out.from_env = true
		return out
	# 3. An external camera.
	for i in devices.size():
		if String(devices[i].get("name", "")) != "" and camera_kind(devices[i]) == "external":
			return {"source": str(i), "why": "external camera", "missing": "", "from_env": false}
	# 4. A numbered CAMERA_SOURCE.
	if env != "" and env.to_int() < devices.size() and String(devices[env.to_int()].get("name", "")) != "":
		return {"source": env, "why": "CAMERA_SOURCE in .env", "missing": "", "from_env": true}
	# 5. Anything ordinary.
	for i in devices.size():
		if String(devices[i].get("name", "")) != "" and camera_kind(devices[i]) == "builtin":
			return {"source": str(i), "why": "built-in camera", "missing": "", "from_env": false}
	return out


## The monitor (from ProjectionCore.monitors()) behind a Godot screen. Godot scales screen
## rectangles by the main screen's DPI on Windows, so they are matched by scaled position.
## {} if none matches.
static func monitor_for_screen(godot_pos: Vector2i, godot_size: Vector2i, monitors: Array) -> Dictionary:
	if godot_size.x <= 0 or godot_size.y <= 0:
		return {}
	for m: Dictionary in monitors:
		var r: Rect2i = m.rect
		if r.size.x <= 0 or r.size.y <= 0:
			continue
		var k := float(godot_size.x) / r.size.x
		if k < 1.0 or absf(float(godot_size.y) / r.size.y - k) > 0.01:
			continue
		if Vector2(godot_pos).distance_to(Vector2(r.position) * k) <= 4.0:
			return m
	return {}


## Display name for a monitor: its EDID name, or "Screen N".
static func monitor_name(m: Dictionary, screen: int) -> String:
	var n := String(m.get("name", ""))
	return n if n != "" else "Screen %d" % (screen + 1)


## File name (no extension) for the calibration of one projector + camera pair.
static func calibration_key(projector_id: String, camera: String) -> String:
	return (projector_id + "\n" + camera).md5_text().substr(0, 16)


## Why a calibration with this identity doesn't fit the connected devices ("" when it does).
## meta: {"projector_id", "projector_name", "camera_id", "camera_name", "projector_size"}.
static func calibration_mismatch(meta: Dictionary, projector: Dictionary, camera: String, camera_name: String,
		native_size: Vector2i) -> String:
	if meta.is_empty() or String(meta.get("projector_id", "")) == "":
		return "Calibrate once more so the app can remember which projector and camera this setup uses."
	var pid := String(projector.get("id", ""))
	if pid != "" and String(meta.projector_id) != pid:
		var was := String(meta.get("projector_name", ""))
		return "New projector found: %s. Calibrate it so effects line up.%s" % [monitor_name(projector, 1),
			(" The calibration for %s is kept for when you switch back." % was) if was != "" else ""]
	if camera != "" and String(meta.get("camera_id", "")) != "" and String(meta.camera_id) != camera:
		return "This calibration was made with %s. Calibrate with %s, or switch back to that camera." % [
			String(meta.get("camera_name", "another camera")), camera_name if camera_name != "" else "this camera"]
	var size_v = meta.get("projector_size", [])
	if size_v is Array and size_v.size() == 2 and native_size != Vector2i(int(size_v[0]), int(size_v[1])):
		return "The projector's resolution changed since calibrating (%d × %d before). Recalibrate so effects line up." % [int(size_v[0]), int(size_v[1])]
	return ""
