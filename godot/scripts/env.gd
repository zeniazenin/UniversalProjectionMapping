## Local settings from the `.env` file, with operating system environment variables as fallback.
## The file is read again on every call, so edits apply without a restart.
## Values can be secrets: never print them.
class_name Env
extends RefCounted


## Places a `.env` is looked for, in order: beside the Godot project (the repo root when running
## from source), then beside the exported app.
static func candidate_paths() -> PackedStringArray:
	var out := PackedStringArray()
	var project_dir := ProjectSettings.globalize_path("res://")
	if project_dir != "":  # empty in an exported build
		out.append(project_dir.trim_suffix("/").get_base_dir().path_join(".env"))
	out.append(OS.get_executable_path().get_base_dir().path_join(".env"))
	return out


## The `.env` in use, or where one should be created if there is none yet.
static func file_path() -> String:
	var paths := candidate_paths()
	for p in paths:
		if FileAccess.file_exists(p):
			return p
	return paths[0]


## A setting, or `default` if it is missing or blank in both places.
static func get_value(key: String, default := "") -> String:
	var path := file_path()
	if FileAccess.file_exists(path):
		var value: String = parse(FileAccess.get_file_as_string(path)).get(key, "")
		if value != "":
			return value
	var from_os := OS.get_environment(key).strip_edges()
	return from_os if from_os != "" else default


static func parse(text: String) -> Dictionary:
	var out := {}
	for raw in text.trim_prefix("\uFEFF").split("\n"):
		var line := raw.strip_edges()
		if line == "" or line.begins_with("#"):
			continue
		line = line.trim_prefix("export ")
		var eq := line.find("=")
		if eq < 1:
			continue
		var value := line.substr(eq + 1).strip_edges()
		if value.length() >= 2 and value[0] in ["\"", "'"] and value.ends_with(value[0]):
			value = value.substr(1, value.length() - 2)
		else:
			var comment := value.find(" #")
			if comment >= 0:
				value = value.substr(0, comment).strip_edges()
			elif value.begins_with("#"):
				value = ""
		out[line.substr(0, eq).strip_edges()] = value
	return out
