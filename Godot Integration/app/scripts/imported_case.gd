extends RefCounted

const Store = preload("res://scripts/store.gd")
const Slice = preload("res://scripts/slice.gd")
const Style = preload("res://scripts/style.gd")

var u: Control
var selected: Dictionary = {}
var modality := "t1"
var voxel := Vector3i.ZERO
var views: Array[Control] = []
var twin: Control
var location: Label
var overlay_mode := "ai"
var growth_steps := 30
var mesh_center := Vector3.ZERO

func _init(workstation: Control) -> void:
	u=workstation

func choose(case: Dictionary, destination:=13) -> void:
	selected=case
	if not case.is_empty() and case["case_id"]!=u.parallel.selected_case:
		u.parallel.select_case_safe(String(case["case_id"]))
	if not selected.is_empty():
		var shape: Array=selected["shape"]
		voxel=Vector3i(int(shape[0])/2,int(shape[1])/2,int(shape[2])/2)
		var inf: Dictionary=latest_results().get("inference",{})
		var metrics:=Store.json_file(String(inf.get("folder","")).path_join("sarouri_3d/metrics/measurements.json"))
		if metrics.get("case_id","")==case["case_id"]:
			var point: Variant=metrics.get("volumes",{}).get("TC",{}).get("center_of_mass_mm")
			if point is Array and point.size()==3:
				voxel=Vector3i((Vector3(point[0],point[1],point[2])-origin()).round())
		modality="t1ce" if selected.has("followup") else "t1"
		overlay_mode="none" if destination==2 else "ai"
	u.show_page(destination)

func show_import() -> void:
	var pop: AcceptDialog=u.labs.dialog(u.t("Import local NIfTI","استيراد صور NIfTI محلية"),Vector2i(660,335))
	var area: VBoxContainer=u.panel(pop)
	u.label(area,u.t("Use de-identified, pre-registered, axis-aligned 1 mm research scans. T1 is required. Inference requires four modalities on the model grid.","استخدم صورًا بحثية منزوعة الهوية، مسجلة مسبقًا ومتوازية المحاور بتباعد 1 مم. T1 مطلوب. يتطلب الاستدلال أربعة تسلسلات على شبكة النموذج."),13,Style.MUTED,true)
	var alias:=LineEdit.new()
	alias.max_length=64
	alias.placeholder_text=u.t("De-identified case label (optional)","اسم بحثي دون معلومات تعريفية (اختياري)")
	area.add_child(alias)
	var paths: Dictionary={}
	for key in ["t1","t1ce","t2","flair"]:
		var row: HBoxContainer=u.h(area)
		var field: Label=u.label(row,key.to_upper(),13)
		field.custom_minimum_size.x=65
		var value: Label=u.label(row,"—",12,Style.MUTED)
		value.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
		value.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		u.button(row,u.t("Choose file","اختر ملفًا"),func():
			var picker:=FileDialog.new()
			picker.access=FileDialog.ACCESS_FILESYSTEM
			picker.file_mode=FileDialog.FILE_MODE_OPEN_FILE
			picker.add_filter("*.nii, *.nii.gz","NIfTI")
			picker.file_selected.connect(func(path: String): paths[key]=path; value.text=path.get_file(); picker.queue_free())
			picker.canceled.connect(picker.queue_free)
			pop.add_child(picker)
			picker.popup_centered(Vector2i(750,480)))
	var accept: CheckButton=u.toggle(area,u.t("These scans are de-identified and authorized for local research","الصور منزوعة الهوية ومصرح باستخدامها للبحث المحلي"),false,func(_v): pass)
	var message: Label=u.label(area,"",12,Style.WT)
	u.button(area,u.t("Validate and import","تحقق واستورد"),func():
		if not accept.button_pressed or not paths.has("t1"):
			message.text=u.t("Select T1 and confirm research use.","اختر T1 وأكد الاستخدام البحثي.")
			return
		if u.active_pid>0:
			message.text=u.t("Wait for the active job.","انتظر المهمة الحالية.")
			return
		u.start_job("import_case",{"modalities":paths,"case_id":"","display_name":alias.text.strip_edges()})
		if u.active_pid>0:
			pop.queue_free())
	pop.popup_centered(Vector2i(660,355))

func show_dicom_import() -> void:
	var pop: AcceptDialog=u.labs.dialog(u.t("Import DICOM Series + RTDOSE","استيراد سلسلة DICOM والجرعة الإشعاعية"),Vector2i(680,410))
	var area: VBoxContainer=u.panel(pop)
	u.label(area,u.t("Select de-identified DICOM series folders. SimpleITK reorients to RAS, resamples to 1 mm, and rigidly aligns secondary modalities to T1.","اختر مجلدات سلاسل DICOM منزوعة الهوية. يعيد SimpleITK التوجيه إلى RAS والتشكيل إلى 1 مم ويحاذي التسلسلات صلبًا مع T1."),13,Style.MUTED,true)
	var alias:=LineEdit.new()
	alias.max_length=64
	alias.placeholder_text=u.t("De-identified DICOM label (optional)","اسم بحثي للحالة (اختياري)")
	area.add_child(alias)
	var dirs: Dictionary={}
	var rtdose_path: Array[String]=[""]
	for key in ["t1","t1ce","t2","flair"]:
		var row: HBoxContainer=u.h(area)
		var field: Label=u.label(row,key.to_upper()+" DICOM",13)
		field.custom_minimum_size.x=95
		var value: Label=u.label(row,"—",12,Style.MUTED)
		value.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
		value.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		u.button(row,u.t("Choose folder","اختر مجلدًا"),func():
			var picker:=FileDialog.new()
			picker.access=FileDialog.ACCESS_FILESYSTEM
			picker.file_mode=FileDialog.FILE_MODE_OPEN_DIR
			picker.dir_selected.connect(func(path: String): dirs[key]=path; value.text=path.get_file(); picker.queue_free())
			picker.canceled.connect(picker.queue_free)
			pop.add_child(picker)
			picker.popup_centered(Vector2i(750,480)))
	var dose_row: HBoxContainer=u.h(area)
	u.label(dose_row,"RTDOSE (.dcm)",13).custom_minimum_size.x=95
	var dose_val: Label=u.label(dose_row,u.t("Optional","اختياري"),12,Style.MUTED)
	dose_val.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	u.button(dose_row,u.t("Choose RTDOSE","اختر ملف RTDOSE"),func():
		var picker:=FileDialog.new()
		picker.access=FileDialog.ACCESS_FILESYSTEM
		picker.file_mode=FileDialog.FILE_MODE_OPEN_FILE
		picker.add_filter("*.dcm","DICOM RTDOSE")
		picker.file_selected.connect(func(path: String): rtdose_path[0]=path; dose_val.text=path.get_file(); picker.queue_free())
		picker.canceled.connect(picker.queue_free)
		pop.add_child(picker)
		picker.popup_centered(Vector2i(750,480)))
	var accept: CheckButton=u.toggle(area,u.t("These DICOM series are de-identified and authorized for local research","سلاسل DICOM منزوعة الهوية ومصرح بها للبحث المحلي"),false,func(_v): pass)
	var message: Label=u.label(area,"",12,Style.WT)
	u.button(area,u.t("Import, Resample & Register DICOM","استيراد ومحاذاة DICOM"),func():
		if not accept.button_pressed or not dirs.has("t1"):
			message.text=u.t("Select T1 DICOM folder and confirm research use.","اختر مجلد T1 DICOM وأكد الاستخدام البحثي.")
			return
		if u.active_pid>0:
			message.text=u.t("Wait for the active job.","انتظر المهمة الحالية.")
			return
		u.start_job("dicom_import",{"dicom_dirs":dirs,"rtdose_dcm":rtdose_path[0],"case_id":"","display_name":alias.text.strip_edges()})
		if u.active_pid>0:
			pop.queue_free())
	pop.popup_centered(Vector2i(680,410))

func latest_results() -> Dictionary:
	var found: Dictionary={}
	for id in DirAccess.get_directories_at(u.experiments_path):
		var folder: String=u.experiments_path.path_join(id)
		var result:=Store.json_file(folder.path_join("result.json"))
		if result.get("case_id","")!=selected.get("case_id","") or Store.json_file(folder.path_join("status.json")).get("state")!="completed":
			continue
		var key: String="inference" if result.has("counts") else ("simulate" if result.has("occupancy_mm3") else "")
		if key.is_empty():
			continue
		if not found.has(key) or str(result["timestamp_utc"])>str(found[key]["timestamp_utc"]):
			result["folder"]=folder
			found[key]=result
	if found.has("simulate") and (not found.has("inference") or found["simulate"]["initial_source"]!=found["inference"]["experiment_id"]):
		found.erase("simulate")
	return found

func show() -> void:
	views.clear()
	if selected.is_empty():
		u.button(u.workspace,u.t("Choose an imported case in the library","اختر حالة مستوردة من المكتبة"),func(): u.show_page(1))
		return
	var results:=latest_results()
	var inference: Dictionary=results.get("inference",{})
	var simulation: Dictionary=results.get("simulate",{})
	var panel: VBoxContainer=u.panel(u.workspace)
	panel.get_parent().size_flags_vertical=Control.SIZE_EXPAND_FILL
	var visit:Dictionary=selected.get("followup",{})
	if not visit.is_empty():
		var bar:HBoxContainer=u.h(panel)
		var visits:Array=[]
		var names:Array=[]
		for item in u.db.imported_cases():
			if item.get("followup",{}).get("patient","")==visit["patient"]:
				visits.append(item)
		visits.sort_custom(func(a:Dictionary,b:Dictionary): return a["followup"]["order"]<b["followup"]["order"])
		for item in visits:
			names.append(item["followup"]["caption"])
		var select_visit:=func(i:int):
			var prior_voxel:=voxel
			var prior_mode:=modality
			var old_view:Vector3=twin.view
			var old_target:Vector3=twin.target
			choose(visits[i])
			voxel=prior_voxel
			if prior_mode in selected["modalities"]: modality=prior_mode
			twin.view=old_view
			twin.target=old_target
			twin.update_camera(false)
			refresh(latest_results().get("inference",{}),{})
		u.option(bar,names,int(visit["order"]),select_visit)
		if visits.size()>1:
			u.slider(bar,0,visits.size()-1,int(visit["order"]),1,func(value:float): select_visit.call(int(value)),130)
		var change:float=100.0*(float(visit["et_mm3"])/float(visits[0]["followup"]["et_mm3"])-1.0)
		u.label(bar,"ET %.2f cm³ | %.1f%% vs pre-op | Published rating: %s" % [float(visit["et_mm3"])/1000.0,change,visit["rating"]],13,Style.MINT)
		u.label(panel,u.t("LUMIERE Patient-048 · Measurements from published DeepBraTumIA masks. RANO rating supplied separately by dataset experts.","LUMIERE Patient-048 · القياس من أقنعة DeepBraTumIA المنشورة. تقييم RANO من خبراء المجموعة."),12,Style.MUTED,true)
	var row: HBoxContainer=u.h(panel)
	var cases:Array=u.db.imported_cases()
	var names: Array=[]
	var ids: Array=[]
	for item in cases:
		names.append(item["display_name"])
		ids.append(item["case_id"])
	u.option(row,names,ids.find(selected["case_id"]),func(i:int): choose(cases[i],u.page))
	var research:Button=u.button(row,"Parallel Futures",func(): u.show_page(14))
	research.disabled=not bool(inference.get("parallel_futures_enabled",false)) and not u.parallel.has_saved_result(String(selected["case_id"]))
	research.visible=visit.is_empty()
	research.tooltip_text="Requires a nonempty TC and a successful spatial check." if research.disabled else ""
	var modes: Array=selected["modalities"]
	u.option(row,modes,modes.find(modality),func(i:int): modality=modes[i]; refresh(inference,simulation))
	if u.active_pid==0:
		if visit.is_empty():
			u.button(row,u.t("Prepare case automatically","جهّز الحالة تلقائيًا"),func(): u.start_job("prepare_case",{"case_id":selected["case_id"]}))
		var infer: Button=u.button(row,u.t("Run MONAI","شغّل MONAI"),func(): u.start_job("inference",{"case_id":selected["case_id"]}))
		infer.disabled=not selected["inference_ready"] or not FileAccess.file_exists(u.db.path("Source Code/ema1000_model/model/ema1000.pt"))
		infer.visible=visit.is_empty()
		infer.tooltip_text="Requires a prepared case and an authorized EMA1000 checkpoint." if infer.disabled else ""

	else:
		u.button(row,u.t("Cancel job","ألغِ المهمة"),u.cancel_job)
	var tools: HBoxContainer=u.h(panel)
	var has_valid_ai_mask := (not inference.is_empty()) and (String(inference.get("case_id", "")) == String(selected.get("case_id", ""))) and FileAccess.file_exists(String(inference.get("folder", "")).path_join("combined.u8"))
	var keys := ["none"]
	var captions: Array = [u.t("MRI only", "الرنين فقط")]
	if has_valid_ai_mask:
		keys.append("ai")
		captions.append("Published DeepBraTumIA mask" if inference.get("observed_followup",false) else "Synthetic demonstration mask" if inference.get("synthetic_demo",false) else u.t("AI segmentation", "تقسيم النموذج"))
	if not inference.is_empty():
		if FileAccess.file_exists(inference["folder"].path_join("entropy_tc.u8")):
			keys.append("entropy_TC")
			captions.append(u.t("TC entropy","انتروبي TC"))
	if not simulation.is_empty():
		keys.append("growth")
		captions.append(u.t("Growth occupancy","إشغال النمو"))
	if not overlay_mode in keys:
		overlay_mode = "ai" if has_valid_ai_mask else "none"
	var ov_opt: OptionButton = u.option(tools,captions,keys.find(overlay_mode),func(i:int): overlay_mode=keys[i]; refresh(inference,simulation))
	if not has_valid_ai_mask:
		ov_opt.disabled = true
		u.label(panel, u.t("MRI only · No segmentation available", "لا يوجد تقسيم لهذه الحالة؛ يتم عرض الرنين فقط"), 12, Style.WT, true)
	u.label(tools,"Scroll a slice to change plane. Drag the model to rotate; scroll to zoom.",12,Style.MUTED,false)
	if selected["inference_ready"]:
		u.label(panel,"Ready for segmentation",12,Style.MINT)
	if not selected["inference_ready"] and visit.is_empty():
		u.label(panel,u.t("MRI viewing is available. Prepare four aligned sequences for a supported EMA1000 grid.","عرض الرنين متاح. جهّز أربعة تسلسلات محاذية على شبكة يدعمها النموذج."),12,Style.MUTED,true)
	var scans: HBoxContainer=u.h(panel,6)
	scans.size_flags_vertical=Control.SIZE_EXPAND_FILL
	var shape: Array=selected["shape"]
	for axis in [2,1,0]:
		var s:=Slice.new()
		s.axis=axis
		s.ar=u.ar
		s.shape=Vector3i(int(shape[0]),int(shape[1]),int(shape[2]))
		s.custom_minimum_size=Vector2(95,235)
		u.expanding(s)
		s.picked.connect(func(p:Vector3i): voxel=p; refresh(inference,simulation))
		s.moved.connect(func(a:int,step:int): voxel[a]=clampi(voxel[a]+step,0,s.shape[a]-1); refresh(inference,simulation))
		scans.add_child(s)
		s.visible=u.page!=4
		views.append(s)
	location=u.label(panel,"",13,Style.MINT)
	twin=u.add_twin(scans,"local",345 if u.page==4 else 235)
	twin.visible=u.page not in [2,3]
	twin.show_guides=true
	twin.world_picked.connect(func(world:Vector3):
		var point: Vector3=twin.world_to_ras(world,mesh_center)-origin()
		voxel=Vector3i(clampi(roundi(point.x),0,int(shape[0])-1),clampi(roundi(point.y),0,int(shape[1])-1),clampi(roundi(point.z),0,int(shape[2])-1))
		refresh(inference,simulation))
	var root:=String(inference.get("folder","")).path_join("sarouri_3d")
	var meta:=Store.json_file(root.path_join("metadata.json"))
	mesh_center=Vector3.ZERO
	if meta.get("case_id","")==selected["case_id"]:
		var c:Array=meta["spatial_transforms"]["brain_center_ras_mm"]
		mesh_center=Vector3(c[0],c[1],c[2])
		var files:Dictionary=meta["files"]["meshes_glb"]
		var legend:HBoxContainer=u.h(panel)
		legend.visible=twin.visible
		for key in ["brain_shell","wt","tc","et"]:
			var tint:Color={"brain_shell":Style.CYAN,"wt":Style.WT,"tc":Style.TC,"et":Style.ET}[key]
			var path:=root.path_join(String(files.get(key,"")))
			if twin.layer(key,path,tint,true,key=="brain_shell"):
				var toggle:CheckButton=u.toggle(legend,key.to_upper(),true,func(on:bool): twin.actual[key].visible=on)
				toggle.modulate=tint
			else:
				u.label(legend,key.to_upper()+" unavailable",12,Style.WT)
	if simulation.get("meshes",{}).has("density"):
		twin.layer("density",simulation["folder"].path_join(simulation["meshes"]["density"]["file"]),Style.PURPLE,true)
	if not inference.is_empty():
		var reason:=String(inference.get("sarouri_error",""))
		if not reason.is_empty():
			u.label(panel,reason,12,Style.WT,true)
		u.label(panel,("Observed MRI mask volume" if inference.get("observed_followup",false) else "Synthetic mask volume" if inference.get("synthetic_demo",false) else "EMA1000 mask volume")+" (mm³)   WT %d   |   TC %d   |   ET %d" % [inference["counts"]["WT"],inference["counts"]["TC"],inference["counts"]["ET"]],13,Style.MINT)
	if not simulation.is_empty():
		var values: Array=simulation["occupancy_mm3"]
		var points:=PackedVector2Array()
		for i in values.size():
			points.append(Vector2(i*float(simulation["parameters"]["dt"]),float(values[i])/1000))
		u.chart(panel,200,[u.trace("Live baseline",points,Style.CYAN)],"Model time","Occupancy (cm³)")
	if not u.v2_latest.is_empty() and u.v2_latest.get("case_id","")==selected.get("case_id",""):
		var hinfo: Dictionary=u.v2_latest.get("hierarchy_enforcement",{}).get("enforced_violations",{})
		var rt: Dictionary=u.v2_latest.get("rtstruct",{})
		u.label(panel,u.t("V2 Clinical Prep · Calibration: %s · Dose: %s · Hierarchy violations: ET=%s TC=%s · RTSTRUCT: %s · Audit: %s",
			"تجهيز V2 · المعايرة: %s · الجرعة: %s · مخالفات الهرمية: ET=%s TC=%s · RTSTRUCT: %s · بصمة التدقيق: %s") % [
				u.v2_latest.get("calibration_status","—"), u.v2_latest.get("dose_source","—"),
				hinfo.get("ET_outside_TC",0), hinfo.get("TC_outside_WT",0),
				String(rt.get("rtstruct_path","")).get_file(), String(u.v2_latest.get("audit_entry_sha256","")).substr(0,12)
			],12,Style.MINT,true)
	refresh(inference,simulation)

func origin() -> Vector3:
	var a: Array=selected["affine"]
	return Vector3(a[0][3],a[1][3],a[2][3])

func center() -> Vector3:
	var c: Array=selected["center_ras"]
	return Vector3(c[0],c[1],c[2])

func refresh(inference: Dictionary, simulation: Dictionary) -> void:
	var scan: PackedByteArray=u.db.bytes("data/imported_cases/"+selected["case_id"]+"/"+modality+".u8")
	var overlay:=PackedByteArray()
	if overlay_mode=="growth" and not simulation.is_empty():
		overlay=u.db.bytes(simulation["folder"].path_join("occupancy.u8"))
	elif overlay_mode=="ai" and not inference.is_empty():
		overlay=u.db.bytes(inference["folder"].path_join("combined.u8"))
	elif overlay_mode=="entropy_TC" and not inference.is_empty():
		overlay=u.db.bytes(inference["folder"].path_join("entropy_tc.u8"))
	for view in views:
		view.cursor=voxel
		view.paint(scan,overlay,overlay_mode,1.0,.5,.15,PackedFloat32Array(),"%s:%s:%s" % [modality,voxel,overlay_mode])
	var ras:=origin()+Vector3(voxel)
	location.text="IJK %s   ·   RAS %.2f, %.2f, %.2f mm" % [voxel,ras.x,ras.y,ras.z]
	if is_instance_valid(twin):
		twin.mark_ras(ras,mesh_center)

