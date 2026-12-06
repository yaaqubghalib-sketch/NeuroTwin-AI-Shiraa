extends RefCounted

const S03Bridge = preload("res://scripts/s03_bridge.gd")
const FILE := "data/cache/registry_v1.json"
var base: String
var state: Dictionary = {}
var memory: Dictionary = {}

func _init() -> void:
	base = OS.get_environment("NEUROTWIN_ROOT")
	if base.is_empty():
		var location := ProjectSettings.globalize_path("res://") if OS.has_feature("editor") else OS.get_executable_path().get_base_dir()
		base = location.path_join("..").simplify_path()
	reload()

func reload() -> void:
	state = json_file(path(FILE))
	if state.is_empty():
		state = S03Bridge.build_s03_state(base)

func path(value: String) -> String:
	return value if value.is_absolute_path() else base.path_join(value)

func imported_cases() -> Array[Dictionary]:
	var cases: Array[Dictionary]=[]
	var root:=path("data/imported_cases")
	if not DirAccess.dir_exists_absolute(root):
		return cases
	for id in DirAccess.get_directories_at(root):
		var item:=json_file(root.path_join(id).path_join("case.json"))
		if item.get("contract")==1 and item.get("case_id")==id and item.get("kind")=="imported":
			cases.append(item)
	cases.sort_custom(func(a:Dictionary,b:Dictionary):
		var an:=String(a["display_name"])
		var bn:=String(b["display_name"])
		return an.naturalnocasecmp_to(bn)<0)
	return cases

func registry() -> Array:
	var cases: Array=state.get("registry",[]).duplicate()
	cases.append_array(imported_cases())
	return cases

static func job_request(folder: String) -> Dictionary:
	var job:=json_file(folder.path_join("job.json"))
	job.merge(json_file(folder.path_join("request.json")),true)
	return job

static func json_file(filename: String) -> Dictionary:
	if not FileAccess.file_exists(filename):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(filename))
	return parsed if parsed is Dictionary else {}

func bytes(filename: String) -> PackedByteArray:
	var full := path(filename)
	if not memory.has(full):
		if memory.size() >= 8:
			memory.erase(memory.keys()[0])
		memory[full] = FileAccess.get_file_as_bytes(full)
	return memory[full]

func mesh(relative_to_medical: String) -> String:
	var map: Dictionary = state.get("medical", {}).get("meshes", {})
	if not map.has(relative_to_medical):
		return ""
	return path(map[relative_to_medical]["path"])

func source_path(relative: String) -> String:
	return path(String(state.get("canonical_path","")).path_join(relative))

func write_json(filename: String, data: Variant) -> bool:
	var file := FileAccess.open(path(filename), FileAccess.WRITE)
	if not file:
		return false
	file.store_string(JSON.stringify(data,"	",false))
	return file.get_error() == OK

