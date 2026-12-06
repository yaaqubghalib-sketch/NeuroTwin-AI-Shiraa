extends RefCounted

const Store = preload("res://scripts/store.gd")

static func deliv_root(store_base: String) -> String:
	var env_r := OS.get_environment("NEUOMA_YAAQUB_ROOT")
	if not env_r.is_empty():
		return env_r
	var p := ProjectSettings.globalize_path("res://").path_join("../..").simplify_path()
	if DirAccess.dir_exists_absolute(p.path_join("Medical Data Contracts")):
		return p
	return store_base

static func build_s03_state(store_base: String) -> Dictionary:
	var root := deliv_root(store_base)
	var s01_root := root.path_join("Medical Data Contracts/s03_packages/S01_00000")
	var s02_root := root.path_join("Medical Data Contracts/s03_packages/S02_00000_PORTABLE_V1")
	var s01 := Store.json_file(s01_root.path_join("godot_scene_contract.json"))
	var s02_man := Store.json_file(s02_root.path_join("portable_manifest.json"))
	var s02_sim := Store.json_file(s02_root.path_join("simulation_result.json"))
	var contracts := Store.json_file(root.path_join("Medical Data Contracts/case_contracts.json"))
	if s01.is_empty() or s02_man.is_empty() or s02_sim.is_empty():
		return {}

	var meas: Dictionary = s01.get("measurements", {})
	var meshes_rel: Dictionary = s01.get("mesh_assets", {})
	var s01_meshes := {}
	for k in meshes_rel:
		s01_meshes[k] = s01_root.path_join(String(meshes_rel[k]))

	var cache_dir := s01_root.path_join("slice_cache")
	var views := {}
	for mod in ["flair", "t1", "t1ce", "t2"]:
		var fp := cache_dir.path_join(mod + ".u8")
		if FileAccess.file_exists(fp):
			views[mod] = {"cache": fp}

	var overlays := {}
	var seg_fp := cache_dir.path_join("ai_seg.u8")
	if FileAccess.file_exists(seg_fp):
		overlays["ai"] = seg_fp

	return {
		"s03_mode": true,
		"s01_root": s01_root,
		"s02_root": s02_root,
		"manifest": {"case_id": "BraTS2021_00000", "scenarios": {"ai": ["baseline", "chemo", "radiation", "resection_combined"]}},
		"brain_center_ras": s01.get("transformations", {}).get("brain_center_ras_mm", [0.0, 0.0, 0.0]),
		"measurements": {
			"WT": {"count": int(meas.get("WT", {}).get("voxel_count", 0)), "volume_cm3": float(meas.get("WT", {}).get("volume_cm3", 0.0))},
			"TC": {"count": int(meas.get("TC", {}).get("voxel_count", 0)), "volume_cm3": float(meas.get("TC", {}).get("volume_cm3", 0.0))},
			"ET": {"count": int(meas.get("ET", {}).get("voxel_count", 0)), "volume_cm3": float(meas.get("ET", {}).get("volume_cm3", 0.0))},
		},
		"views": views,
		"overlays": overlays,
		"s01_meshes": s01_meshes,
		"s01_contract": s01,
		"s02_manifest": s02_man,
		"s02_sim": s02_sim,
		"case_contracts": contracts.get("cases", {}),
	}

static func s02_offset_in_s01(s01_contract: Dictionary, s02_manifest: Dictionary) -> Vector3:
	var m: Array = s02_manifest.get("geometry", {}).get("godot_to_ras_mm", [])
	if m.size() < 3:
		return Vector3.ZERO
	var ras := Vector3(float(m[0][3]), float(m[1][3]), float(m[2][3]))
	var c1_arr: Array = s01_contract.get("transformations", {}).get("brain_center_ras_mm", [0.0, 0.0, 0.0])
	var scale: float = float(s01_contract.get("transformations", {}).get("scale_mm_to_godot", 0.01))
	var c1 := Vector3(float(c1_arr[0]), float(c1_arr[1]), float(c1_arr[2]))
	var d := ras - c1
	return Vector3(d.x, d.z, -d.y) * scale
