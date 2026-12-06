extends RefCounted

const S = preload("res://scripts/style.gd")
const Store = preload("res://scripts/store.gd")

const CASES := ["BraTS2021_00000", "BraTS2021_00495", "BraTS2021_01609", "BraTS2021_00449", "BraTS2021_01385"]
const FUTURES := ["baseline", "chemo", "radiation", "resection_combined"]
const FUTURE_COLORS := {
	"baseline": Color("47b8e0"),
	"chemo": Color("54d19f"),
	"radiation": Color("a47cf3"),
	"resection_combined": Color("f06c6c"),
}

var u: Control
var selected_case := "BraTS2021_00000"
var frame_idx := 0
var playing := false
var play_timer := 0.0
var contract: Dictionary = {}
var card_values:Dictionary={}
var future_twins: Dictionary = {}
var focus_comparison := false
var timeline_slider: HSlider
var timeline_label: Label
var d_spin: SpinBox
var status_banner: Label
var comparison_chart: Control
var empty_frame_notes: Array = []
var stale_rejections: Array = []

# Editable scientific parameters (exploratory uncalibrated defaults)
var p_D := 0.06
var p_rho := 0.045
var p_alpha := 0.20
var p_beta := 0.025
var p_emax := 0.30
var p_rx_r := 10.0
var p_duration := 12.0
var p_tissue_diff := true
var p_excl_cavity := true


func _init(workstation: Control) -> void:
	u = workstation


func deliv_root() -> String:
	var env_r := OS.get_environment("NEUOMA_YAAQUB_ROOT")
	if not env_r.is_empty():
		return env_r
	return ProjectSettings.globalize_path("res://").path_join("../..").simplify_path()


func _resolve_rel(path_str: String) -> String:
	if path_str.is_empty():
		return ""
	if path_str.is_absolute_path():
		return path_str
	return deliv_root().path_join(path_str).simplify_path()


func _clear_all_future_meshes() -> void:
	for sc in future_twins.keys():
		if is_instance_valid(future_twins[sc]):
			future_twins[sc].clear_layer("future_mesh")


func has_saved_result(cid: String) -> bool:
	var path:=deliv_root().path_join("Simulation Outputs/parallel_futures_"+cid+"/parallel_futures_contract.json")
	var result:=Store.json_file(path)
	return result.get("case_id","")==cid and not result.get("futures",{}).is_empty()


func case_ready(cid: String) -> bool:
	var latest:Dictionary={}
	for id in DirAccess.get_directories_at(u.experiments_path):
		var folder:String=u.experiments_path.path_join(id)
		var result:=Store.json_file(folder.path_join("result.json"))
		if result.get("case_id","")==cid and result.has("counts") and Store.json_file(folder.path_join("status.json")).get("state")=="completed":
			if str(result.get("timestamp_utc",""))>str(latest.get("timestamp_utc","")): latest=result
	return bool(latest.get("parallel_futures_enabled",false))


func get_cases() -> Array:
	var out: Array=[]
	for item in u.db.imported_cases():
		out.append(item["case_id"])
	return out


func select_case_safe(new_case_id: String) -> void:
	if not (new_case_id in get_cases()):
		return
	u.job_caption=""
	selected_case = new_case_id
	playing = false
	frame_idx = 0
	contract = {}
	_clear_all_future_meshes()
	# Invalidate any running in-flight request when switching cases (P0 R02)
	u.request_generation_id += 1
	if u.active_pid > 0:
		u.cancel_job()
	var p := deliv_root().path_join("Simulation Outputs/parallel_futures_" + selected_case + "/parallel_futures_contract.json")
	if FileAccess.file_exists(p):
		var candidate: Dictionary = Store.json_file(p)
		contract = candidate if String(candidate.get("case_id", "")) == selected_case else {}
	else:
		contract = {}
	if u.page == 14:
		u.show_page(14)


func accept_job_result(res: Dictionary) -> bool:
	"""Strict P0 R02 validation: reject stale, cancelled, wrong-generation, or wrong-case results."""
	var res_case := String(res.get("case_id", ""))
	var res_job := String(res.get("job_id", ""))
	var res_gen := int(res.get("request_generation_id", -1))

	if res_case != selected_case or res_case != u.active_job_case_id or res_job != u.active_job_id or res_gen != u.request_generation_id:
		var msg := "REJECTED stale/mismatched result: res(case=%s job=%s gen=%d) != active(sel=%s job_case=%s job=%s gen=%d)" % [
			res_case, res_job, res_gen, selected_case, u.active_job_case_id, u.active_job_id, u.request_generation_id
		]
		stale_rejections.append(msg)
		u.stale_rejections.append(msg)
		u.job_caption = u.t("Stale result rejected (case guard)", "تم رفض نتيجة قديمة لحماية هوية الحالة")
		u.refresh_status()
		return false

	contract = res
	var folder:=deliv_root().path_join("Simulation Outputs/parallel_futures_"+selected_case)
	DirAccess.make_dir_recursive_absolute(folder)
	u.db.write_json(folder.path_join("parallel_futures_contract.json"),contract)
	frame_idx = 0
	return true


func load_default_contract_if_empty() -> void:
	if not contract.is_empty():
		if String(contract.get("case_id", "")) != selected_case:
			contract = {}
		else:
			return
	var p := deliv_root().path_join("Simulation Outputs/parallel_futures_" + selected_case + "/parallel_futures_contract.json")
	if FileAccess.file_exists(p):
		var cand: Dictionary = Store.json_file(p)
		if String(cand.get("case_id", "")) == selected_case:
			contract = cand


func show() -> void:
	future_twins.clear()
	card_values.clear()
	comparison_chart = null
	empty_frame_notes.clear()
	load_default_contract_if_empty()

	# Research-only + provenances banner
	var warn: VBoxContainer = u.panel(u.workspace)
	u.label(
		warn,
		u.t(
			"Research-only Parallel Futures (RC1) · Uncalibrated exploratory parameters. Radiation is synthetic Gaussian (RTDOSE disabled). Research simulation only. Not a treatment recommendation.",
			"المستقبلات المتوازية (بحثي فقط — RC1) · معاملات استكشافية غير معايرة. الإشعاع غاوسي اصطناعي (مسار RTDOSE معطّل). انتشار T1 ينطبق على 00000 فقط؛ الحالات الثلاث الأخرى تستخدم D القياسي."
		),
		12,
		S.WT,
		true
	)
	for item in u.db.imported_cases():
		if item.get("case_id","")==selected_case and item.has("followup"):
			var visit:Dictionary=item["followup"]
			var message:String=u.t("Research simulation starts from the published pre-operative mask. Parameters are uncalibrated. Open Observed follow-up for measured visits.","تبدأ المحاكاة البحثية من القناع المنشور قبل الجراحة بمعاملات غير معايرة. اختر متابعة العلاج بالرنين لرؤية الفحوص الفعلية.") if visit["order"]==0 else u.t("This is an acquired follow-up visit. Select Before surgery to run the research scenarios.","هذه زيارة متابعة فعلية. اختر قبل الجراحة لتشغيل السيناريوهات البحثية.")
			u.label(warn,message,12,S.WT,true)

	u.label(warn,u.t("Day 0: Baseline is before intervention. Combined is immediately after partial removal within Rx R. Compare columns on the same day.","اليوم صفر: المرجعي قبل التدخل. المركب بعد الإزالة الجزئية داخل نطاق Rx R مباشرة. قارن الأعمدة في اليوم نفسه."),12,S.MUTED,true)
	var active_cid := String(contract.get("case_id", selected_case)) if not contract.is_empty() else selected_case
	var active_jid := String(contract.get("job_id", "none")) if not contract.is_empty() else "none (empty)"
	var active_gid := int(contract.get("request_generation_id", u.request_generation_id))
	status_banner = u.label(
		warn,
		"Case: %s | Selected: %s | Job: %s | Gen: %d | Chart Occupancy >= %.2f vs GLB >= 0.10 / 0.50 | Rx Event: t=0.0d" % [
			active_cid, selected_case, active_jid, active_gid, float(contract.get("occupancy_threshold", 0.2))
		],
		12,
		S.MINT,
		true
	)

	# Controls bar
	var ctrl_panel: VBoxContainer = u.panel(u.workspace)
	var top_row: HBoxContainer = u.h(ctrl_panel, 8)
	u.label(top_row, u.t("Patient Case:", "الحالة:"), 13, S.MUTED)
	var case_list := get_cases()
	var names: Array=[]
	for item in u.db.imported_cases():
		names.append(item["display_name"])
	u.button(top_row,"MRI + 3D",func():
		for item in u.db.imported_cases():
			if item["case_id"]==selected_case: u.imported.choose(item))
	u.option(top_row, names, maxi(0, case_list.find(selected_case)), func(i: int): select_case_safe(case_list[i]))
	u.gap(top_row)
	if u.active_pid > 0:
		u.button(top_row, u.t("Cancel Running Job", "إلغاء التشغيل"), u.cancel_job)
	else:
		var run:Button=u.button(top_row, u.t("Recompute Parallel Futures", "إعادة حساب المستقبلات المتوازية"), start_parallel_job)
		run.disabled=not case_ready(selected_case)
		run.tooltip_text="Requires successful segmentation and spatial QA." if run.disabled else ""
		var export:Button=u.button(top_row, u.t("Export Report", "تصدير التقرير"), export_report)
		export.disabled=contract.is_empty() or contract.get("case_id","")!=selected_case
		export.tooltip_text="Run the current case before exporting." if export.disabled else ""

	# Parameter editors row (R04: D disabled when Tissue D(x) active)
	var param_row := HFlowContainer.new()
	param_row.add_theme_constant_override("h_separation", 10)
	param_row.add_theme_constant_override("v_separation", 6)
	ctrl_panel.add_child(param_row)
	d_spin = _spin(param_row, "D (scalar mm²/d)", 0.0, 0.5, 0.01, p_D, func(v: float): p_D = v)
	d_spin.editable = not p_tissue_diff
	d_spin.tooltip_text = "Disabled while Tissue D(x) uses T1 median (0.08/0.02)" if p_tissue_diff else "Scalar D (mm²/day)"
	_spin(param_row, "rho (1/d)", 0.0, 0.2, 0.005, p_rho, func(v: float): p_rho = v)
	_spin(param_row, "alpha (1/Gy)", 0.0, 1.0, 0.02, p_alpha, func(v: float): p_alpha = v)
	_spin(param_row, "beta (1/Gy²)", 0.0, 0.2, 0.005, p_beta, func(v: float): p_beta = v)
	_spin(param_row, "Emax", 0.0, 1.0, 0.05, p_emax, func(v: float): p_emax = v)
	_spin(param_row, "Rx R (mm)", 2.0, 25.0, 1.0, p_rx_r, func(v: float): p_rx_r = v)
	_spin(param_row, "Days", 4.0, 30.0, 2.0, p_duration, func(v: float): p_duration = v)
	u.toggle(param_row, u.t("Tissue D(x)", "انتشار نسيجي"), p_tissue_diff, func(b: bool):
		p_tissue_diff = b
		if is_instance_valid(d_spin):
			d_spin.editable = not p_tissue_diff
	)
	u.toggle(param_row, u.t("Persistent Cavity", "تجويف مستمر"), p_excl_cavity, func(b: bool): p_excl_cavity = b)

	# Empty-state guard if no contract loaded for selected case yet
	if contract.is_empty():
		var emp: VBoxContainer = u.panel(u.workspace)
		u.label(emp, u.t("No simulation loaded for %s. Compute the four scenarios when this case passes preparation, segmentation and spatial QA.", "لا توجد نتيجة محسوبة معروضة للحالة %s بعد. اضغط 'إعادة حساب المستقبلات المتوازية' للتشغيل.") % selected_case, 13, S.WT, true)
		return

	# Shared synchronized timeline row
	var n_frames := maxi(1, int(contract.get("frame_count", 5)))
	var tl_row: HBoxContainer = u.h(ctrl_panel, 8)
	u.button(tl_row, "‹", func(): set_frame(frame_idx - 1))
	u.button(tl_row, "▶", func(): playing = true)
	u.button(tl_row, "Ⅱ", func(): playing = false)
	u.button(tl_row, "›", func(): set_frame(frame_idx + 1))
	timeline_slider = u.slider(tl_row, 0, n_frames - 1, clampi(frame_idx, 0, n_frames - 1), 1, func(v: float): set_frame(int(v)), 220)
	timeline_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	timeline_label = u.label(tl_row, "", 13, S.MINT)

	var focus: CheckButton = u.toggle(ctrl_panel,u.t("Focus on Baseline / Combined","ركّز على المرجعي والمركّب"),focus_comparison,func(enabled:bool):
		focus_comparison=enabled
		u.show_page(14)
	)
	focus.tooltip_text=u.t("Show two larger views at the same scale and time.","اعرض مجسّمين أكبر بالمقياس والوقت نفسيهما.")

	# Four side-by-side viewports with a shared camera.
	var grid := GridContainer.new()
	grid.columns = 2 if focus_comparison else 4
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	u.workspace.add_child(grid)

	var futures_dict: Dictionary = contract.get("futures", {})
	var traces: Array = []
	for sc in FUTURES:
		if focus_comparison and sc not in ["baseline","resection_combined"]:
			continue
		var card := PanelContainer.new()
		card.theme_type_variation = "NeuroPanel"
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(card)
		var box: VBoxContainer = u.v(card, 4)
		var sc_data: Dictionary = futures_dict.get(sc, {})
		u.label(box,sc.to_upper(),16,S.MINT)
		var value:Label=u.label(box,"",12,S.MUTED)
		card_values[sc]=value
		var twin: Control = u.add_twin(box, "future_" + sc, 245 if focus_comparison else 170)
		twin.show_guides = true
		var fs:Array=futures_dict.get("baseline",{}).get("frames",[])
		if not fs.is_empty():
			var bounds:Dictionary=fs[0].get("metrics_4d",{}).get("spatial_bounds_godot",{})
			if bounds.has("min") and bounds.has("max"):
				var lo:Array=bounds["min"]
				var hi:Array=bounds["max"]
				var extent:=Vector3(hi[0]-lo[0],hi[1]-lo[1],hi[2]-lo[2])
				twin.target=Vector3(lo[0],lo[1],lo[2])+extent*0.5
				twin.view.z=clampf(extent.length()*2.35,0.9,5.0)
				twin.update_camera(false)
		future_twins[sc] = twin
		twin.camera_moved.connect(_sync_future_cameras)

		var series: Array = sc_data.get("series", [])
		var pts := PackedVector2Array()
		for pt_entry: Dictionary in series:
			pts.append(Vector2(float(pt_entry.get("time_days", 0.0)), float(pt_entry.get("occupancy_mm3", 0.0)) / 1000.0))
		if not pts.is_empty():
			traces.append(u.trace(sc, pts, FUTURE_COLORS.get(sc, S.CYAN)))

	if not traces.is_empty():
		var chart_panel: VBoxContainer = u.panel(u.workspace)
		u.header(chart_panel, u.t("Parallel Futures Comparison (%s)" % selected_case, "المقارنة الكمية (%s)" % selected_case), u.t("Quantitative Metric: Occupancy c >= %.2f (cm³) · 3D GLB Isosurfaces: c >= 0.10 & 0.50 · Surgery event: Day 0.0" % float(contract.get("occupancy_threshold", 0.2)), "المقياس الكمي: الإشغال c >= %.2f (سم³) · مجسمات GLB: 0.10 و0.50 · الاستئصال: يوم 0.0" % float(contract.get("occupancy_threshold", 0.2))))
		comparison_chart = u.chart(chart_panel, 175, traces, u.t("Time (days)", "الزمن (أيام)"), u.t("Occupancy (cm³)", "الإشغال (سم³)"))
		comparison_chart.events = [{"time": 0.0, "label": u.t("Resection (t=0)", "استئصال (t=0)"), "color": S.ET}]

	set_frame(clampi(frame_idx, 0, n_frames - 1))


func _sync_future_cameras(view: Vector3, target: Vector3) -> void:
	for twin in future_twins.values():
		if is_instance_valid(twin):
			twin.view=view
			twin.target=target
			twin.update_camera(false)


func _spin(parent: Node, title: String, lo: float, hi: float, step: float, val: float, cb: Callable) -> SpinBox:
	var box: HBoxContainer = u.h(parent, 4)
	u.label(box, title, 12, S.MUTED)
	var sp := SpinBox.new()
	sp.min_value = lo
	sp.max_value = hi
	sp.step = step
	sp.value = val
	sp.custom_minimum_size.x = 76
	sp.value_changed.connect(cb)
	box.add_child(sp)
	return sp


func set_frame(idx: int) -> void:
	if contract.is_empty() or String(contract.get("case_id", "")) != selected_case:
		_clear_all_future_meshes()
		return
	var n_frames := maxi(1, int(contract.get("frame_count", 5)))
	frame_idx = posmod(idx, n_frames)
	if is_instance_valid(timeline_slider):
		timeline_slider.set_value_no_signal(frame_idx)
	empty_frame_notes.clear()
	var futures_dict: Dictionary = contract.get("futures", {})
	var t_day := 0.0
	for sc in FUTURES:
		if not future_twins.has(sc):
			continue
		var twin: Control = future_twins[sc]
		var frames: Array = futures_dict.get(sc, {}).get("frames", [])
		if frame_idx < frames.size():
			var f: Dictionary = frames[frame_idx]
			t_day = float(f.get("time_days", 0.0))
			var series:Array=futures_dict[sc].get("series",[])
			for sample in series:
				if is_equal_approx(float(sample["time_days"]),t_day):
					var volume:=float(sample["occupancy_mm3"])/1000.0
					var start:=float(series[0]["occupancy_mm3"])/1000.0
					card_values[sc].text=u.t("Simulated c ≥ 0.2: %.2f cm³  |  %+.2f vs day 0","محاكاة c ≥ 0.2: %.2f سم³  |  %+.2f عن اليوم صفر") % [volume,volume-start]
					if sc!="baseline":
						for baseline_sample in futures_dict.get("baseline",{}).get("series",[]):
							if is_equal_approx(float(baseline_sample["time_days"]),t_day):
								var delta:=volume-float(baseline_sample["occupancy_mm3"])/1000.0
								card_values[sc].text+="\n"+u.t("%+.2f cm³ vs Baseline on same day","%+.2f سم³ عن المرجعي في اليوم نفسه") % delta
								break
					break
			var glb_info: Dictionary = f.get("glb", {})
			var glb_path := _resolve_rel(String(glb_info.get("glb_path", "")))
			if bool(glb_info.get("has_mesh", false)) and not glb_path.is_empty() and FileAccess.file_exists(glb_path):
				twin.layer("future_mesh", glb_path, FUTURE_COLORS.get(sc, S.CYAN), true, false, true)
			else:
				# R09: Clear previous frame GLB and show explicit empty-result state!
				twin.clear_layer("future_mesh")
				twin.empty.text = u.t("No 3D mesh at this frame (c < 0.10)", "لا توجد شبكة 3D في هذا الإطار (c < 0.10)")
				twin.empty.visible = true
				empty_frame_notes.append(sc)
		else:
			twin.clear_layer("future_mesh")
			twin.empty.text = u.t("No frame data", "لا توجد بيانات للإطار")
			twin.empty.visible = true
			empty_frame_notes.append(sc)
	if is_instance_valid(timeline_label):
		var emp_suffix := "" if empty_frame_notes.is_empty() else (" | Empty 3D: " + ", ".join(empty_frame_notes))
		timeline_label.text = (u.t("Day %.1f (Frame %d/%d) [%s]", "اليوم %.1f (إطار %d/%d) [%s]") % [t_day, frame_idx + 1, n_frames, String(contract.get("job_id",""))]) + emp_suffix


func tick(delta: float) -> void:
	if not playing or u.page != 14:
		return
	play_timer += delta
	if play_timer >= 0.7:
		play_timer = 0.0
		set_frame(frame_idx + 1)


func start_parallel_job() -> void:
	if u.active_pid > 0:
		return
	var py: String = u.python_path()
	if not FileAccess.file_exists(py):
		u.job_caption = u.t("Python environment missing", "بيئة Python غير متاحة")
		u.refresh_status()
		return
	u.request_generation_id += 1
	var gen_id: int = u.request_generation_id
	var bytes := Crypto.new().generate_random_bytes(8)
	var job_id := "job_%d_%s" % [gen_id, bytes.hex_encode()]
	var case_snapshot := selected_case
	var folder := deliv_root().path_join("Simulation Outputs/live_godot_jobs/" + job_id)
	DirAccess.make_dir_recursive_absolute(folder)

	var req := {
		"kind": "parallel_futures",
		"job_id": job_id,
		"request_generation_id": gen_id,
		"case_id": case_snapshot,
		"scenarios": FUTURES,
		"build_glbs": true,
		"parameters": {
			"D": p_D,
			"rho": p_rho,
			"alpha": p_alpha,
			"beta": p_beta,
			"emax": p_emax,
			"resection_radius_mm": p_rx_r,
			"duration_days": p_duration,
			"frame_count": 5,
			"use_tissue_diffusion": p_tissue_diff,
			"exclude_cavity": p_excl_cavity,
		},
	}
	u.db.write_json(folder.path_join("request.json"), req)
	u.db.write_json(folder.path_join("status.json"), {"state": "queued", "job_id": job_id, "case_id": case_snapshot, "request_generation_id": gen_id})
	var api_script := deliv_root().path_join("Source Code/local_api.py")
	u.active_pid = OS.create_process(py, PackedStringArray([api_script, "--job", folder.path_join("request.json")]))
	u.active_folder = folder
	u.active_job_id = job_id
	u.active_job_case_id = case_snapshot
	u.job_type = "parallel_futures"
	u.job_caption = u.t("Computing %s (Gen %d)..." % [case_snapshot, gen_id], "جارٍ حساب %s (جيل %d)..." % [case_snapshot, gen_id])
	u.refresh_status()
	u.show_page(14)


func export_report() -> String:
	"""Strict P0 R02 export validation: never export mismatched or empty case contracts."""
	if contract.is_empty():
		u.job_caption = u.t("Export aborted: no loaded result", "ألغي التصدير: لا توجد نتيجة")
		u.refresh_status()
		return ""
	var cid := String(contract.get("case_id", ""))
	var jid := String(contract.get("job_id", "unknown"))
	if cid != selected_case:
		var msg := "EXPORT BLOCKED (R02): contract.case_id=%s != selected_case=%s" % [cid, selected_case]
		stale_rejections.append(msg)
		u.stale_rejections.append(msg)
		u.job_caption = msg
		u.refresh_status()
		return ""
	var out_dir := deliv_root().path_join("Simulation Outputs/exported_reports")
	DirAccess.make_dir_recursive_absolute(out_dir)
	var name:=cid
	for item in u.db.imported_cases():
		if item["case_id"]==cid: name=String(item["display_name"])
	var out_file := out_dir.path_join("parallel_futures_%s_%s_%s.json" % [name.validate_filename(),cid,jid])
	var payload := {
		"app_name": "NeuroTwin AI",
		"team_name": "NEUOMA",
		"case_display_name": name,
		"export_verified_case_id": cid,
		"export_verified_job_id": jid,
		"request_generation_id": contract.get("request_generation_id", 0),
		"clinical_use": false,
		"contract": contract,
	}
	if not u.db.write_json(out_file, payload):
		u.job_caption="Export failed: could not write file"
		u.refresh_status()
		return ""
	u.job_caption = u.t("Exported verified %s (%s)" % [cid, out_file.get_file()], "تم تصدير %s (%s)" % [cid, out_file.get_file()])
	u.refresh_status()
	return out_file
