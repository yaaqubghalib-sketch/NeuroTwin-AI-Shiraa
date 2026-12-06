extends RefCounted

const S = preload("res://scripts/style.gd")
const Store = preload("res://scripts/store.gd")
const SliceView = preload("res://scripts/slice.gd")
const PRIMARY := "track_primary_brats2021/"
const POST := "track_post_treatment_brats2024/"
const AIMS := ["baseline","chemo","radiation","combined","resection","resection_chemo","resection_radiation","resection_combined"]
const NAMES := ["Baseline","Chemotherapy","Radiotherapy","Combined","Resection","Resection + Chemo","Resection + Radiation","Resection + Combined"]
const AR_NAMES := ["النمو المرجعي","التأثير الكيميائي","التأثير الإشعاعي","التأثير المشترك","الاستئصال","الاستئصال والكيميائي","الاستئصال والإشعاع","الاستئصال والتأثير المشترك"]
const DEMO := [0,2,3,4,5,8,6,6,7,9,10,12,10]
const DEMO_CUE := ["Research question","MRI anatomy","Segmentation","Digital twin","Uncertainty","Two registered visits","Archived growth","Virtual resection","Baseline vs combined","Synthetic dose","Evidence","Export","Research limits"]
const DEMO_CUE_AR := ["سؤال البحث","تشريح الرنين","تقسيم الورم","التوأم الرقمي","عدم اليقين","زيارتان مسجلتان","أرشيف النمو","استئصال افتراضي","المرجعي مقابل المشترك","جرعة اصطناعية","الأدلة","التصدير","حدود الاستخدام"]
const LIMITS := [
	["The integrated evaluation concerns one research case.","التقييم المتكامل يخص حالة بحثية واحدة."],
	["Generalization and possible model-training overlap remain unresolved.","لم يثبت التعميم ولم يُستبعد تداخل الحالة مع تدريب النموذج."],
	["Model coefficients and time are uncalibrated. Spatial convergence remains unestablished.","معاملات النموذج وزمنه غير معايرة ولم يثبت التقارب المكاني."],
	["Treatment fields are hypothetical. Zero occupancy above threshold can coexist with residual density.","حقول العلاج افتراضية وقد تبقى الكثافة رغم وصول الحجم فوق العتبة إلى صفر."],
	["Entropy measures predictive uncertainty. Its value is uncalibrated as an error probability.","تقيس الإنتروبيا عدم اليقين التنبؤي وقيمتها غير معايرة لاحتمال الخطأ."],
	["The included RTDOSE is synthetic. Clinical validation is unavailable.","بيانات RTDOSE المرفقة اصطناعية. التحقق السريري غير متاح."]
]
var u: Control
var risk_region := "TC"
var risk_view := 0
var risk_index := 0
var use_density := false
var live_mode := false
var final_source := "ai"
var main_chart: Control
var sim_desc: Label
var scan_position: HSlider
var cycle := true
var compare_ids := ["baseline","combined"]
var compare_sources := ["ai","ai"]
var saved_compare: Array[Dictionary] = [{},{}]
var cameras_linked := true
var therapy_region := 0
var dose_top: Label
var dose_mode_recorded := false
var lesson := 0
var recent: Dictionary = {}
var run_settings: Dictionary = {}
var volume_on := false
var volume_opacity := .65
var sim_twin: Control
var volume_toggle: CheckButton
var sim_title: Label
var texture_index: Dictionary = {}

func _init(parent: Control) -> void:
	u=parent
	texture_index=Store.json_file(u.db.path("data/cache/volume_textures.json"))

func t(en: String,ar: String) -> String:
	return u.t(en,ar)

func open(index: int) -> void:
	match index:
		1: cases()
		5: trust()
		6: simulation()
		7: compare()
		8: timeline()
		9: radiotherapy()
		10: evidence()
		11: learn()
		12: experiments()

func small_table(parent: Node, cols: Array, rows: Array) -> void:
	var grid:=GridContainer.new()
	grid.columns=cols.size()
	grid.add_theme_constant_override("h_separation",10)
	grid.add_theme_constant_override("v_separation",5)
	parent.add_child(grid)
	for col in cols:
		u.label(grid,str(col),12,S.FAINT,true).size_flags_horizontal=Control.SIZE_EXPAND_FILL
	for row in rows:
		for cell in row:
			u.label(grid,str(cell),13,S.TEXT,true).size_flags_horizontal=Control.SIZE_EXPAND_FILL

func cases() -> void:
	var tools: HBoxContainer=u.h(u.workspace)
	u.button(tools,t("Import local NIfTI","استورد حالة جديدة"),u.imported.show_import)
	var dicom_btn: Button=u.button(tools,t("Import DICOM Series [Disabled RC1]","استيراد DICOM [معطّل في RC1]"),func(): pass)
	dicom_btn.disabled=true
	dicom_btn.tooltip_text=t("Disabled in RC1: external DICOM import requires validated RT/geometry registration.","معطّل في RC1: يتطلب استيراد DICOM تسجيلًا مكانيًا معتمدًا.")
	var routes: Dictionary={"primary":2,"longitudinal":8,"dose_demo":9,"post_treatment":9,"radiotherapy":9}
	for item: Dictionary in u.db.imported_cases():
		var card: VBoxContainer=u.panel(u.workspace)
		var row: HBoxContainer=u.h(card)
		var titles: VBoxContainer=u.v(row,2)
		titles.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		var case_id: String=item["case_id"]
		var kind: String=item["kind"]
		u.header(titles,String(item.get("display_name",case_id)),String(item.get("dataset","NIfTI"))+"  •  "+String(item.get("source",t("Local research import","استيراد بحثي محلي"))))
		if kind=="imported":
			u.button(row,t("Open imported case","افتح الحالة المستوردة"),func(): u.imported.choose(item))
		else:
			var destination: int=routes.get(kind,9)
			u.button(row,t("Open workspace","افتح مساحة العمل"),func(): u.show_page(destination))
		var modes: Array=item.get("modalities",[])
		if modes.is_empty():
			u.label(card,t("Volumetric MRI is absent from this delivery. View the available case assets.","صور الرنين الحجمية غائبة عن الحزمة. يمكن فتح ملفات الحالة المتوفرة."),13,S.MUTED,true)
		else:
			u.label(card,"MRI  ·  "+", ".join(modes).to_upper(),13,S.MUTED,true)
		if item.has("visits"):
			u.label(card,"   /   ".join(item["visits"]),13,S.CYAN,true)
		if kind=="imported":
			u.label(card,t("MONAI-ready","جاهز لـ MONAI") if item["inference_ready"] else t("MRI viewer only","عرض الرنين فقط"),12,S.MINT)

func trust() -> void:
	var c: VBoxContainer=u.panel(u.workspace,7)
	c.get_parent().size_flags_vertical=Control.SIZE_EXPAND_FILL
	c.get_parent().size_flags_stretch_ratio=1.7
	var row: HBoxContainer=u.h(c)
	var regions:=["WT","TC","ET","max"]
	u.option(row,regions,regions.find(risk_region),func(i:int): risk_region=regions[i]; risk_index=0; u.show_page(5))
	u.option(row,[t("Entropy overlay","طبقة الإنتروبيا"),t("Error overlay","طبقة الخطأ")],risk_view,func(i:int): risk_view=i; u.show_page(5))
	if risk_view==0:
		u.label(row,t("Entropy cut-off","عتبة الإنتروبيا"),12,S.MUTED)
		u.slider(row,0,1,u.threshold,.01,func(x:float): u.threshold=x; u.refresh_slices(),95)
	u.gap(row)
	u.button(row,t("3D at 0.25","المجسم عند 0.25"),func(): u.layers["uncertainty"]=true; u.show_page(4))
	var key:=risk_region if risk_region!="max" or risk_view==0 else "TC"
	u.mask=("entropy_" if risk_view==0 else "error_")+key
	if risk_region=="max" and risk_view==1:
		u.mask="error_max"
	u.make_slices(c,232)
	u.coords=u.label(c,"",12,S.MINT)
	var legend:=t("Purple to amber shows entropy from 0 to 1 bit.","من البنفسجي إلى الكهرماني تظهر الإنتروبيا من 0 إلى 1 بت.")
	if risk_view==1:
		legend=t("Purple marks any regional error.","البنفسجي يشير إلى أي خطأ إقليمي.") if risk_region=="max" else t("Purple: false positives · Mint: false negatives","بنفسجي: إيجابي كاذب · أخضر: سلبي كاذب")
	u.label(c,legend,12,S.MUTED,true)
	var bands: HBoxContainer=u.h(u.workspace)
	bands.size_flags_vertical=Control.SIZE_EXPAND_FILL
	var metrics: VBoxContainer=u.panel(bands,6)
	var graph: VBoxContainer=u.panel(bands,5)
	u.header(metrics,t("Static Legacy V1.7 Archive · BraTS2021_00000 Only","أرشيف V1.7 الثابت · حالة BraTS2021_00000 فقط"),t("NOT live UQ · Frozen reference metrics within brain support","ليس تقدير عدم يقين حيًا · مقاييس مرجعية مجمدة داخل دعم الدماغ"))
	var rows: Array=[]
	for r in regions:
		var m: Dictionary=u.db.state["reports"]["step04_uncertainty_evaluation"]["metrics"][r]
		rows.append([r,"%.6f" % m["auroc"],"%.6f" % m["average_precision"],"%.4f%%" % (100*m["error_prevalence"])])
	small_table(metrics,["ROI","AUROC","AP",t("Prevalence","انتشار الخطأ")],rows)
	u.label(metrics,t("Entropy is uncalibrated. AUROC here measures error discrimination within brain support.","الإنتروبيا غير معايرة. تقيس AUROC هنا تمييز الخطأ داخل دعم الدماغ."),12,S.MUTED,true)
	u.header(graph,t("Risk–coverage","المخاطر والتغطية"),t("Source: V1.7 risk_coverage.csv","المصدر: ملف risk_coverage.csv من V1.7"))
	var source: Array=[]
	var points:=PackedVector2Array()
	for entry: Dictionary in u.db.state["analytics"]["risk"]:
		if String(entry["region"]).to_lower()==risk_region.to_lower():
			source.append(entry)
			points.append(Vector2(100*float(entry["actual_coverage"]),100*float(entry["selective_error_rate"])))
	var plot: Control=u.chart(graph,139,[u.trace(risk_region,points,S.PURPLE)],t("Coverage (%)","التغطية (%)"),t("Selective error (%)","الخطأ الانتقائي (%)"))
	if not source.is_empty():
		var desc: Label=u.label(graph,"",12,S.MINT)
		var update:=func(i:float):
			risk_index=int(i)
			var r: Dictionary=source[risk_index]
			plot.marker=100*float(r["actual_coverage"])
			plot.queue_redraw()
			desc.text="%.2f%%   |   %.5f%%   |   H ≤ %.3f" % [plot.marker,100*float(r["selective_error_rate"]),float(r["entropy_cutoff"])]
		u.slider(graph,0,source.size()-1,clampi(risk_index,0,source.size()-1),1,update,130)
		update.call(float(clampi(risk_index,0,source.size()-1)))
	u.refresh_slices()

func select_scenario(i: int) -> void:
	u.scenario=AIMS[i]
	u.frame_cursor=0
	live_mode=false
	u.show_page(6)

func scenario_names() -> Array:
	return AR_NAMES if u.ar else NAMES

func sim_mesh(id: String,source: String) -> String:
	return u.db.mesh(PRIMARY+u.reference_case_id()+"_Simulations/meshes/"+source+"_"+id+"_sim.glb")

func with_output(twin: Control,id: String,source: String) -> void:
	for region in ["wt","tc","et","uncertainty"]:
		if twin.actual.has(region):
			twin.actual[region].hide()
	twin.layer("scenario",sim_mesh(id,source),S.CYAN,true,false,true)

func series(id: String,source: String,density := false) -> PackedVector2Array:
	var points:=PackedVector2Array()
	var archive: Dictionary=u.db.state["analytics"]
	for row: Dictionary in archive["ai"] if source=="ai" else archive["others"]:
		if row["scenario"]!=id or (source!="ai" and row["initialization"]!=("expert" if source=="expert" else "ai")):
			continue
		var y:=float(row["dimensionless_density_sum"] if density else row["thresholded_occupancy_mm3"])
		points.append(Vector2(float(row["model_time"]),y if density else y/1000))
	return points

func frames() -> Array:
	return u.latest.get("keyframes",[]) if live_mode else u.db.state["manifest"]["scenarios"]["ai"][u.scenario]["keyframes"]

func set_frame(index: int) -> void:
	var fr:=frames()
	if fr.is_empty():
		return
	u.frame_cursor=clampi(index,0,fr.size()-1)
	var item: Dictionary=fr[u.frame_cursor]
	u.frame_path=u.latest_folder.path_join(item["file"]) if live_mode else u.db.source_path(item["file"])
	var raw: PackedByteArray=u.db.bytes(u.frame_path)
	u.density=raw.to_float32_array() if raw.size()==3776136 else PackedFloat32Array()
	var count:=0
	var sum_value:=0.0
	for value in u.density:
		count+=int(value>=u.threshold)
		sum_value+=value
	var step: Variant=item.get("step")
	var name:=t("After resection","بعد الاستئصال") if step==null or step is String else t("Step %d","خطوة %d") % int(step)
	sim_desc.text="%s   |   t = %.2f   |   c ≥ %.2f: %.3f cm³   |   Σc %.2f" % [name,item["model_time"],u.threshold,count/1000.0,sum_value]
	if u.density.is_empty():
		sim_desc.text=t("RAW frame unavailable","إطار RAW غير متاح")
	main_chart.marker=item["model_time"]
	main_chart.queue_redraw()
	scan_position.set_value_no_signal(u.frame_cursor)
	u.refresh_slices()
	update_volume()

func advance() -> void:
	if u.page!=6 or (not cycle and u.frame_cursor>=frames().size()-1):
		u.timeline_timer.stop()
		return
	set_frame((u.frame_cursor+1)%frames().size())

func simulation() -> void:
	if live_mode and u.latest.is_empty():
		live_mode=false
	var p: VBoxContainer=u.panel(u.workspace,6)
	var line: HBoxContainer=u.h(p,6)
	u.option(line,scenario_names(),AIMS.find(u.scenario),select_scenario)
	for spec in [[0,t("Growth","النمو")],[1,t("Chemo","الكيميائي")],[2,t("Radiation effect","التأثير الإشعاعي")],[4,t("Resection","الاستئصال")]]:
		var index: int=spec[0]
		u.button(line,spec[1],func(): select_scenario(index))
	u.gap(line)
	if u.active_pid>0:
		u.button(line,t("Cancel job","إلغاء المهمة"),u.cancel_job)
	else:
		u.button(line,t("Live parameters","معاملات التشغيل"),live_dialog)
		var v2_sim_btn: Button=u.button(line,t("Run V2 [Disabled RC1]","تشغيل V2 [معطّل في RC1]"),func(): pass)
		v2_sim_btn.disabled=true
		v2_sim_btn.tooltip_text=t("Disabled in RC1 pending validated V2 registration pipeline; use Parallel Futures or Baseline.","معطّل في RC1؛ استخدم صفحة المسارات المتوازية أو النمو المرجعي.")
	if not u.latest.is_empty():
		u.toggle(line,t("Live result","النتيجة الحية"),live_mode,func(x:bool): live_mode=x; u.frame_cursor=0; u.show_page(6))
	var vis: HBoxContainer=u.h(u.workspace)
	vis.size_flags_vertical=Control.SIZE_EXPAND_FILL
	vis.size_flags_stretch_ratio=2.0
	var brain: VBoxContainer=u.panel(vis,6,9)
	brain.get_parent().size_flags_stretch_ratio=.84
	var scan: VBoxContainer=u.panel(vis,6,9)
	scan.get_parent().size_flags_stretch_ratio=1.2
	sim_title=u.label(brain,t("Final surfaces","الأسطح النهائية"),17)
	u.label(brain,t("V1.7 · Usama V2 · Surori GLB","V1.7 · أسامة V2 · مجسمات السروري") if not live_mode else t("Local experiment data","بيانات التجربة المحلية"),12,S.MUTED)
	var twin: Control=u.add_twin(brain,"primary",200)
	sim_twin=twin
	var volume_buttons: HBoxContainer=u.h(brain,5)
	volume_toggle=u.toggle(volume_buttons,t("3D volume","الحجم ثلاثي الأبعاد"),volume_on,func(x:bool): volume_on=x; update_volume())
	var opacity_slider: HSlider=u.slider(volume_buttons,.05,1,volume_opacity,.01,func(x:float): volume_opacity=x; update_volume(),48)
	opacity_slider.tooltip_text=t("Volume opacity","شفافية الحجم")
	if not live_mode:
		with_output(twin,u.scenario,"ai")
		var controls: HBoxContainer=volume_buttons
		var definition:=t("Residual density","الكثافة المتبقية")
		for entry: Dictionary in u.db.state["audit"].get("diagnostics",{}).get("residual_check",[]):
			if entry["experiment"]=="ai_"+u.scenario:
				definition=entry["definition"]
		u.toggle(controls,"c ≥ 0.5",true,func(x:bool): twin.set_meta("active",x); twin.parts("scenario",x,twin.get_meta("residual",true)))
		u.toggle(controls,definition,true,func(x:bool): twin.set_meta("residual",x); twin.parts("scenario",twin.get_meta("active",true),x))
	else:
		for region in ["wt","tc","et","uncertainty"]:
			if twin.actual.has(region):
				twin.actual[region].hide()
		u.label(brain,t("Live field · MRI and optional 3D volume","الحقل الحي · الشرائح والحجم ثلاثي الأبعاد"),12,S.MUTED,true)
	u.header(scan,t("RAW density on MRI","إسقاط كثافة RAW على الرنين"),
		t("Mathematical density · cyan to amber","كثافة رياضية · من السماوي إلى الكهرماني"))
	u.mask="none"
	u.threshold=float(u.latest["parameters"]["threshold"]) if live_mode else .5
	u.make_slices(scan,190)
	u.coords=u.label(scan,"",12,S.MINT)
	var time: VBoxContainer=u.panel(u.workspace,5,9)
	time.get_parent().size_flags_vertical=Control.SIZE_EXPAND_FILL
	var play: HBoxContainer=u.h(time,6)
	u.button(play,"‹",func(): set_frame(u.frame_cursor-1),t("Previous keyframe","الإطار السابق"))
	u.button(play,"▶",func(): u.timeline_timer.start(),t("Play keyframes","تشغيل الإطارات"))
	u.button(play,"Ⅱ",func(): u.timeline_timer.stop(),t("Pause","إيقاف مؤقت"))
	u.button(play,"›",func(): set_frame(u.frame_cursor+1),t("Next keyframe","الإطار التالي"))
	u.option(play,["0.5×","1×","2×"],1,func(i:int): u.timeline_timer.wait_time=[1.6,.8,.4][i])
	u.toggle(play,t("Loop","تكرار"),cycle,func(x:bool): cycle=x)
	scan_position=u.slider(play,0,maxi(0,frames().size()-1),u.frame_cursor,1,func(x:float): set_frame(int(x)),130)
	scan_position.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	u.label(play,t("Threshold","العتبة"),12,S.MUTED)
	u.slider(play,.01,1,u.threshold,.01,func(x:float): u.threshold=x; set_frame(u.frame_cursor),94)
	u.toggle(play,"Σc",use_density,func(x:bool): use_density=x; u.show_page(6))
	sim_desc=u.label(time,"",13,S.MINT)
	var points:=PackedVector2Array()
	var name: String="Usama V2"
	var occupancy: float=.5
	if live_mode:
		var result: Dictionary=u.latest
		var values: Array=result["density_sum"] if use_density else result["occupancy_mm3"]
		for i in values.size():
			points.append(Vector2(i*result["parameters"]["dt"],values[i] if use_density else values[i]/1000))
		name=t("Live","حي")
		occupancy=result["parameters"]["threshold"]
	else:
		points=series(u.scenario,"ai",use_density)
	main_chart=u.chart(time,110,[u.trace(name,points,S.CYAN)],t("Model time","زمن النموذج"),"Σc" if use_density else "Occupancy ≥ %.2f (cm³)" % occupancy)
	var params: Dictionary=u.latest["parameters"] if live_mode else u.db.state["manifest"]["model_parameters"]
	var current_name: String=u.latest["scenario"] if live_mode else u.scenario
	main_chart.events=[]
	if current_name!="baseline" and current_name!="resection":
		main_chart.events.append({"time":params["treatment_start"],"label":t("Effect start","بدء التأثير"),"color":S.MINT})
	if "radiation" in current_name or "combined" in current_name:
		main_chart.events.append({"time":params["radiation_end"],"label":t("Radiation end","نهاية الإشعاع"),"color":S.PURPLE})
	if current_name.begins_with("resection"):
		main_chart.events.append({"time":params["resection_time"],"label":t("Resection","الاستئصال"),"color":S.ET})
		var action: Dictionary=u.latest.get("resection_event",{}) if live_mode else u.db.state["manifest"]["scenarios"]["ai"][current_name]["resection_event"]
		if not action.is_empty():
			u.label(time,t("Immediate resection · Σc %.2f → %.2f · c ≥ threshold %.3f → %.3f cm³","بعد الاستئصال مباشرة · Σc %.2f ← %.2f · الحجم فوق العتبة %.3f ← %.3f سم³") % [action.get("density_before",0),action.get("density_after",0),action.get("area_before",0)/1000,action.get("area_after",0)/1000],12,S.MINT,true)
		var center: Array=u.db.state["audit"]["diagnostics"].get("resection_center_ras_mm",[])
		if center.size()==3:
			var sphere: MeshInstance3D=twin.resection_sphere(Vector3(center[0],center[1],center[2]),u.db.state["brain_center_ras"],params["resection_radius_mm"])
			u.toggle(brain,t("Show resection geometry","أظهر هندسة الاستئصال"),false,func(x:bool): sphere.visible=x)
	u.label(time,t("Treatment start %.2f · radiation end %.2f · resection %.2f when enabled","بدء التأثير %.2f · نهاية الإشعاع %.2f · الاستئصال %.2f عند تفعيله") % [params["treatment_start"],params["radiation_end"],params["resection_time"]],12,S.MUTED,true)
	if not u.v2_latest.is_empty():
		var h_enf: Dictionary=u.v2_latest.get("hierarchy_enforcement",{}).get("enforced_violations",{})
		var rt: Dictionary=u.v2_latest.get("rtstruct",{})
		u.label(time,t("V2 Bridge Active · Calibration: %s · Diffusivity: %s · Dose: %s · Violations(ET/TC): %s/%s · RTSTRUCT: %s · Audit: %s",
			"جسر V2 نشط · المعايرة: %s · الانتشار: %s · الجرعة: %s · المخالفات(ET/TC): %s/%s · RTSTRUCT: %s · بصمة التدقيق: %s") % [
				u.v2_latest.get("calibration_status","—"), u.v2_latest.get("diffusivity_mode","—"),
				u.v2_latest.get("dose_source","—"), h_enf.get("ET_outside_TC",0), h_enf.get("TC_outside_WT",0),
				String(rt.get("rtstruct_path","")).get_file(), String(u.v2_latest.get("audit_entry_sha256","")).substr(0,12)
			],12,S.MINT,true)
		var c4d: Dictionary=Store.json_file(String(u.v2_latest.get("contract_4d_path","")))
		var cframes: Array=c4d.get("frames",[])
		if not cframes.is_empty():
			var v2_row: HBoxContainer=u.h(time,6)
			u.label(v2_row,t("Load V2 4D GLB Frame:","تحميل مجسم V2 رباعي الأبعاد:"),12,S.MUTED)
			for fentry: Dictionary in cframes:
				var glb_path: String=String(fentry.get("glb",{}).get("glb_path",""))
				if FileAccess.file_exists(glb_path):
					var lbl: String="t=%.1fd" % float(fentry.get("time_days",0.0))
					u.button(v2_row,lbl,func(): twin.layer("v2_4d",glb_path,S.CYAN,true,false,true))
	set_frame(u.frame_cursor)


func compare_final(id: String,source: String) -> Dictionary:
	var versions: Dictionary=u.db.state["manifest"]["scenarios"]
	var key: String=source if source!="v16" else "v16_ai"
	if versions.has(key):
		return versions[key].get(id,{})
	for variant: String in versions.keys():
		if "v16" in variant:
			return versions[variant].get(id,{})
	return {}

func connect_cameras(a: Control,b: Control) -> void:
	a.camera_moved.connect(func(view:Vector3,target:Vector3): if cameras_linked: b.pose(view,target))
	b.camera_moved.connect(func(view:Vector3,target:Vector3): if cameras_linked: a.pose(view,target))

func comparison_result(side: int) -> Dictionary:
	var saved: Dictionary=saved_compare[side]
	if saved.is_empty():
		return compare_final(compare_ids[side],compare_sources[side])
	var result: Dictionary=saved["result"]
	return {"final_thresholded_occupancy_mm3":result["occupancy_mm3"][-1],"final_dimensionless_density_sum":result["density_sum"][-1]}

func comparison_series(side: int) -> PackedVector2Array:
	var saved: Dictionary=saved_compare[side]
	if saved.is_empty():
		return series(compare_ids[side],compare_sources[side],use_density)
	var result: Dictionary=saved["result"]
	var values: Array=result["density_sum"] if use_density else result["occupancy_mm3"]
	var points:=PackedVector2Array()
	for i in values.size():
		points.append(Vector2(i*result["parameters"]["dt"],values[i] if use_density else values[i]/1000))
	return points

func select_comparison_experiment(side: int) -> void:
	var pop:=dialog(t("Select local experiment","اختر تجربة محلية"),Vector2i(490,290))
	var pane: VBoxContainer=u.panel(pop)
	var scroll:=ScrollContainer.new()
	u.expanding(scroll)
	pane.add_child(scroll)
	var items: VBoxContainer=u.v(scroll,5)
	items.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	u.button(items,t("Use archive selection","استخدم اختيار الأرشيف"),func(): saved_compare[side]={}; pop.queue_free(); u.show_page(7))
	for id in DirAccess.get_directories_at(u.experiments_path):
		var folder: String=u.experiments_path.path_join(id)
		var result:=Store.json_file(folder.path_join("result.json"))
		if result.get("case_id","")!=u.reference_case_id() or not result.has("occupancy_mm3"):
			continue
		var title: String="%s  ·  %s  ·  %s" % [result["scenario"],id.substr(0,8),result.get("timestamp_utc","").left(10)]
		u.button(items,title,func():
			saved_compare[side]={"result":result,"folder":folder}
			pop.queue_free()
			u.show_page(7))
	pop.popup_centered()

func compare() -> void:
	var root: HBoxContainer=u.h(u.workspace)
	root.size_flags_vertical=Control.SIZE_EXPAND_FILL
	root.size_flags_stretch_ratio=1.6
	var cards:Array=[]
	for i in 2:
		var p: VBoxContainer=u.panel(root,7)
		var side:=i
		var line: HBoxContainer=u.h(p)
		u.header(line,"A" if side==0 else "B")
		u.option(line,scenario_names(),AIMS.find(compare_ids[side]),func(j:int): compare_ids[side]=AIMS[j]; u.show_page(7))
		var modes:=["ai","expert","v16"]
		u.option(line,["Usama V2","Expert","V1.6 AI"],modes.find(compare_sources[side]),func(j:int): compare_sources[side]=modes[j]; u.show_page(7))
		u.button(line,t("Local run","تجربة محلية"),func(): select_comparison_experiment(side))
		var twin: Control=u.add_twin(p,"primary",285)
		var saved: Dictionary=saved_compare[side]
		with_output(twin,compare_ids[side],compare_sources[side]) if saved.is_empty() else with_output(twin,"","")
		if not saved.is_empty():
			var result: Dictionary=saved["result"]
			var end: Dictionary=result["keyframes"][-1]
			var path: String=String(saved["folder"]).path_join(String(end["file"]).get_basename()+".u8")
			var pixels: PackedByteArray=u.db.bytes(path) if FileAccess.file_exists(path) else PackedByteArray()
			twin.paint_volume(pixels,result["parameters"]["threshold"],.65,true,path)
			u.label(p,"%s   ·   %s   ·   D %.4f   ·   ρ %.4f   ·   dt %.4f" % [result["scenario"],String(result["experiment_id"]).left(8),result["parameters"]["D"],result["parameters"]["rho"],result["parameters"]["dt"]],12,S.MUTED,true)
		cards.append(twin)
		var m:=comparison_result(side)
		var cutoff: float=saved["result"]["parameters"]["threshold"] if not saved.is_empty() else .5
		u.label(p,"c ≥ %.2f: %.3f cm³   ·   Σc %.2f" % [cutoff,m.get("final_thresholded_occupancy_mm3",0)/1000,m.get("final_dimensionless_density_sum",0)],13,S.MINT)
		if compare_sources[side]=="v16" and saved.is_empty():
			u.label(p,t("V1.6 includes curves and volumes. A source GLB is unavailable.","تتوفر لـ V1.6 المنحنيات والأحجام. مجسم المصدر غير متاح."),12,S.MUTED,true)
	connect_cameras(cards[0],cards[1])
	var c: VBoxContainer=u.panel(u.workspace,6)
	c.get_parent().size_flags_vertical=Control.SIZE_EXPAND_FILL
	var controls: HBoxContainer=u.h(c)
	u.toggle(controls,t("Link cameras","ربط الكاميرتين"),cameras_linked,func(x:bool): cameras_linked=x)
	u.toggle(controls,"Σc",use_density,func(x:bool): use_density=x; u.show_page(7))
	u.button(controls,t("Spatial overlays","الطبقات المكانية"),spatial_compare)
	var a:=comparison_result(0)
	var b:=comparison_result(1)
	var va:=float(a.get("final_thresholded_occupancy_mm3",0))/1000
	var vb:=float(b.get("final_thresholded_occupancy_mm3",0))/1000
	var relative:=("   •   %.2f%%" % ((vb-va)/va*100)) if va!=0 else ""
	u.label(controls,"Δ occupancy B − A   %.3f cm³%s   •   ΔΣc %.2f" % [vb-va,relative,float(b.get("final_dimensionless_density_sum",0))-float(a.get("final_dimensionless_density_sum",0))],13,S.MINT)
	u.chart(c,190,[u.trace("A",comparison_series(0),S.CYAN),u.trace("B",comparison_series(1),S.WT)],t("Model time","زمن النموذج"),"Σc" if use_density else t("Threshold occupancy (cm³)","الحجم فوق العتبة (سم³)"))
	if not saved_compare[0].is_empty() or not saved_compare[1].is_empty():
		u.label(c,t("A and B can use different model durations and thresholds. Their final values are shown at their own end times.","قد تختلف المدة والعتبة بين أ وب. تُعرض القيمة النهائية لكل تشغيل عند زمنه النهائي."),12,S.MUTED,true)
	u.label(c,t("Thresholded occupancy can reach zero while the model retains residual density.","قد يصل الحجم فوق العتبة إلى صفر مع بقاء كثافة في النموذج."),12,S.MUTED,true)

func timeline() -> void:
	var tl: Dictionary=u.db.state["medical"].get("timeline",{})
	if tl.is_empty():
		u.header(u.workspace,t("Timeline metadata unavailable","بيانات المتابعة غير متاحة"))
		return
	var root: HBoxContainer=u.h(u.workspace)
	root.size_flags_vertical=Control.SIZE_EXPAND_FILL
	var list:Array=[]
	for visit in [1,2]:
		var c: VBoxContainer=u.panel(root,6)
		u.header(c,tl["visit%d_label" % visit],t("Reference visit","الزيارة المرجعية") if visit==1 else t("Rigidly aligned second visit","الزيارة الثانية بعد المحاذاة الصلبة"))
		var file: String="longitudinal_02155_visit1.glb" if visit==1 else "longitudinal_02155_visit2_aligned.glb"
		list.append(u.add_twin(c,"visit",285,POST+"meshes/"+file))
	connect_cameras(list[0],list[1])
	var evidence_panel: VBoxContainer=u.panel(u.workspace,7)
	var row: HBoxContainer=u.h(evidence_panel)
	var q: Dictionary=tl["registration_quality"]
	u.label(row,"NCC  %.4f → %.4f" % [q["ncc_before_alignment"],q["ncc_after_alignment"]],16,S.MINT)
	u.gap(row)
	u.toggle(row,t("Link cameras","ربط الكاميرتين"),cameras_linked,func(x:bool): cameras_linked=x)
	var rows:Array=[]
	for r: String in tl["volume_deltas"]:
		var m: Dictionary=tl["volume_deltas"][r]
		rows.append([r,"%.3f" % m["visit1_cm3"],"%.3f" % m["visit2_cm3"],"%+.3f" % m["delta_cm3"],"%+.2f%%" % m["delta_percent"]])
	small_table(evidence_panel,["ROI","Visit 1 cm³","Visit 2 cm³","Δ cm³","Δ %"],rows)
	var wd: Dictionary=tl["spatial_difference_WT"]
	u.label(evidence_panel,t("WT overlap: %.3f cm³ persistent · %.3f cm³ reduced · %.3f cm³ new","تداخل WT: %.3f سم³ مستمر · %.3f سم³ متراجع · %.3f سم³ جديد") % [wd["persistent_cm3"],wd["shrunk_cm3"],wd["grown_new_cm3"]],13,S.MINT,true)
	u.label(evidence_panel,t("The bundle supplies two discrete meshes and registration metrics. Visit dates and MRI volumes are absent.","تحتوي الحزمة على مجسمين منفصلين ومقاييس المحاذاة. تواريخ الزيارات وأحجام الرنين غائبة."),12,S.MUTED,true)

func dose_data() -> Dictionary:
	if dose_mode_recorded and not u.recorded_dose.is_empty():
		return u.recorded_dose
	return u.db.state["medical"].get("dose_volume",{})

func refresh_dose() -> void:
	var dose:=dose_data()
	var scan: PackedByteArray=u.db.bytes(dose["cache"]) if not dose.is_empty() else PackedByteArray()
	for view in u.slices:
		view.cursor=u.dose_cursor
		view.paint(scan,PackedByteArray(),"dose",1,.5,0,PackedFloat32Array(),"dose"+str(u.dose_cursor[view.axis]))
	if is_instance_valid(dose_top):
		var q: Vector3i=u.dose_cursor
		var y: int=dose["shape"][1] if not dose.is_empty() else 0
		var z: int=dose["shape"][2] if not dose.is_empty() else 0
		var p: int=(q.x*y+q.y)*z+q.z
		if p>=0 and p<scan.size():
			var affine: Array=dose["affine"]
			var ras:=Vector3.ZERO
			for axis in 3:
				ras[axis]=Vector3(affine[axis][0],affine[axis][1],affine[axis][2]).dot(Vector3(q))+affine[axis][3]
			dose_top.text="IJK %s   ·   RAS (%.2f, %.2f, %.2f) mm   ·   ≈ %.2f Gy   ·   Scale 0–%.2f Gy" % [str(q),ras.x,ras.y,ras.z,dose["maximum_gy"]*scan[p]/255,dose["maximum_gy"]]
		else:
			dose_top.text=t("Synthetic dose volume unavailable","حجم الجرعة الاصطناعية غير متاح")

func radiotherapy() -> void:
	var modes: VBoxContainer=u.panel(u.workspace,6)
	modes.get_parent().size_flags_vertical=Control.SIZE_EXPAND_FILL
	modes.get_parent().size_flags_stretch_ratio=1.4
	var row: HBoxContainer=u.h(modes)

	u.label(row,t("Unpaired imported dose","جرعة مستوردة غير مرتبطة بحالة") if dose_mode_recorded else t("Synthetic dose example","مثال الجرعة الاصطناعية"),15,S.MINT)
	u.gap(row)
	u.button(row,t("Mathematical radiation effect","التأثير الإشعاعي الرياضي"),func(): select_scenario(2))
	u.button(row,t("Resection cavity","تجويف الاستئصال"),post_treatment)
	if u.active_pid==0:
		var rtdose_btn: Button=u.button(row,t("Import research RTDOSE [Disabled RC1]","استيراد RTDOSE [معطّل في RC1]"),func(): pass)
		rtdose_btn.disabled=true
		rtdose_btn.tooltip_text=t("Blocked by P0 R01 in RC1: unpaired RTDOSE physics ingestion without verified image registration is disabled.","محظور في RC1 (P0 R01): استيراد جرعة RTDOSE خارجية بدون مطابقة مكانية معطّل.")
	if not u.recorded_dose.is_empty():
		u.button(row,t("Synthetic","اصطناعي") if dose_mode_recorded else t("Imported","مستورد"),func(): dose_mode_recorded=not dose_mode_recorded; u.dose_cursor=Vector3i.ZERO; u.show_page(9))
	u.make_slices(modes,236,true)
	dose_top=u.label(modes,"",12,S.MINT)
	if dose_mode_recorded:
		var data:=dose_data()
		u.label(modes,t("Grid min %.3f Gy · mean %.3f Gy · max %.3f Gy","أدنى جرعة %.3f Gy · المتوسط %.3f Gy · القصوى %.3f Gy") % [data["minimum_gy"],data["mean_gy"],data["maximum_gy"]],13,S.MINT)
		u.label(modes,t("Imported grid is unpaired. No matching MRI or delineation was provided.","شبكة الجرعة المستوردة مستقلة. لم تُرفق بها صور رنين أو تقسيم مطابق."),12,S.MUTED,true)
		refresh_dose()
		return
	u.label(modes,t("Intensity display is quantized. DVH values are read from source metadata in Gy.","عرض الشدة مكمّم. قيم منحنى DVH مقروءة من بيانات المصدر بالـ Gy."),12,S.MUTED,true)
	var data: Dictionary=u.db.state["medical"].get("dose",{}).get("synthetic_rtdose_demo",{})
	var section: HBoxContainer=u.h(u.workspace)
	section.size_flags_vertical=Control.SIZE_EXPAND_FILL
	var g: VBoxContainer=u.panel(section,6)
	var c: VBoxContainer=u.panel(section,7)
	u.header(c,t("Dose–volume statistics","إحصاءات الجرعة والحجم"),"BraTS-GLI-03014-100  •  Synthetic")
	var source_key: Array=["WT","ET"]
	u.option(c,source_key,therapy_region,func(i:int): therapy_region=i; u.show_page(9))
	var m: Dictionary=data.get("dvh_"+source_key[therapy_region],{})
	var rows:Array=[]
	for key: String in ["D95_gy","D50_gy","mean_gy","min_gy","max_gy"]:
		if m.has(key):
			rows.append([key.trim_suffix("_gy").to_upper(),"%.2f" % m[key]])
	small_table(c,[t("Metric","المقياس"),"Gy"],rows)
	var curves:Array=[]
	for key: String in source_key:
		var points:=PackedVector2Array()
		for entry: Dictionary in data.get("dvh_"+key,{}).get("dvh_curve",[]):
			points.append(Vector2(entry["dose_gy"],entry["volume_percent"]))
		curves.append(u.trace(key,points,S.WT if key=="WT" else S.PURPLE))
	u.chart(g,180,curves,"Dose (Gy)","Volume (%)").limit_y=100
	refresh_dose()

func evidence() -> void:
	var a: Dictionary=u.db.state["audit"]
	var replay: Dictionary=a["solver_replay"] if a["solver_replay"] is Dictionary else {}
	var results: Array=replay.get("results",[])
	var matched:=0
	var frames_count:=0
	for result: Dictionary in results:
		matched+=int(result["final_exact"])
		for frame: Dictionary in result["keyframes"]:
			frames_count+=int(frame["exact"])
	var tracked:Array=[
		[t("V1.7 packaged files","ملفات حزمة V1.7"),str(a["v17_checked_files"]),"checksums.json"],
		[t("Original NIfTI content hashes","بصمات محتوى NIfTI الأصلي"),"%d / 9" % a["canonical_source_hashes"].size(),"Usama V2 + V1.7"],
		[t("Final simulation NIfTI","نتائج المحاكاة NIfTI"),str(a["final_density_volumes"]),"manifest_v17.json"],
		[t("Canonical RAW frames","إطارات RAW المعتمدة"),str(a["raw_keyframes"]),"manifest_v17.json"],
		[t("Exact local AI replay","إعادة الإنتاج المحلية لمسار الذكاء الاصطناعي"),"%d / 8 · %d / 36" % [matched,frames_count],"qa/replay_v17.json"],
		[t("Medical simulation GLBs reported","مجسمات المحاكاة في تقرير السروري"),str(u.db.state["medical"].get("integration",{}).get("simulations_count",0)),"integration_report_v17.json"],
		[t("Source scientific QA reports","تقارير التحقق العلمية"),str(u.db.state["reports"].size()),"quality_assurance/"],
	]
	var p: VBoxContainer=u.panel(u.workspace)
	u.header(p,t("Computational verification","التحقق الحسابي"))
	small_table(p,[t("Check","الفحص"),t("Measured","المقاس"),t("Evidence","الدليل")],tracked)
	var bar: HBoxContainer=u.h(p)
	u.button(bar,t("Open QA folder","افتح مجلد التحقق"),func(): OS.shell_open(u.db.path("qa")))
	u.button(bar,t("Export research report","تصدير تقرير البحث"),export_report)
	var limits: VBoxContainer=u.panel(u.workspace,6)
	u.header(limits,t("Scientific limits","القيود العلمية"))
	for pair in LIMITS:
		u.label(limits,"•  "+t(pair[0],pair[1]),13,S.MUTED,true)


func dialog(title: String, minimum: Vector2i) -> AcceptDialog:
	var pop:=AcceptDialog.new()
	pop.title=title
	pop.initial_position=Window.WINDOW_INITIAL_POSITION_CENTER_MAIN_WINDOW_SCREEN
	pop.min_size=minimum
	u.add_child(pop)
	pop.close_requested.connect(pop.queue_free)
	pop.confirmed.connect(pop.queue_free)
	return pop

func message(title: String,body: String) -> void:
	var pop:=dialog(title,Vector2i(480,130))
	pop.dialog_text=body
	pop.popup_centered()

func settings() -> void:
	var pop:=dialog(t("Display settings","إعدادات العرض"),Vector2i(430,200))
	var area: VBoxContainer=u.panel(pop)
	u.header(area,t("Compatibility renderer","عارض التوافق"),t("Active renderer: ","العارض النشط: ")+RenderingServer.get_current_rendering_method())
	u.button(area,t("Toggle fullscreen","بدّل ملء الشاشة"),u.fullscreen)
	u.button(area,t("Reload verified local registry","أعد تحميل سجل التحقق"),func(): u.db.reload(); u.show_page(u.page); pop.queue_free())
	u.button(area,t("Open local project folder","افتح مجلد المشروع المحلي"),func(): OS.shell_open(u.db.base))
	pop.popup_centered()

func help() -> void:
	message("NeuroTwin AI | NEUOMA",t(
		"Open Cases to select a case or import four aligned MRI sequences. Prepare the case, run EMA1000, then view the mask and 3D. Open Parallel Futures to compute and export the four research scenarios. F11 toggles fullscreen.",
		"افتح الحالات لاختيار حالة أو استيراد أربعة تسلسلات محاذية. جهّز الحالة وشغّل EMA1000 لعرض القناع والمجسم. افتح المستقبلات المتوازية لحساب السيناريوهات البحثية الأربعة وتصديرها. استخدم F11 للشاشة الكاملة."
	))

func find_page() -> void:
	var pop:=dialog(t("Find workspace","ابحث عن مساحة عمل"),Vector2i(400,400))
	var area: VBoxContainer=u.panel(pop)
	var field:=LineEdit.new()
	field.placeholder_text=t("Filter by workspace name","بحث باسم مساحة العمل")
	area.add_child(field)
	var list: VBoxContainer=u.v(area,4)
	var render:=func(query:String):
		u.clear(list)
		for i in u.PAGES.size():
			var name: String=(u.PAGES_AR if u.ar else u.PAGES)[i]
			if query.is_empty() or query.to_lower() in name.to_lower() or query.to_lower() in String(u.PAGES[i]).to_lower():
				var id: int=i
				u.button(list,name,func(): pop.queue_free(); u.show_page(id))
	field.text_changed.connect(render)
	render.call("")
	pop.popup_centered()
	field.grab_focus()

func live_dialog() -> void:
	var initial: Dictionary=u.db.state["manifest"]["model_parameters"]
	var presets: Dictionary=run_settings.duplicate() if not run_settings.is_empty() else initial.duplicate()
	presets.erase("spacing_mm")
	var titles: Dictionary={"D":t("Diffusion D","الانتشار D"),"rho":t("Growth ρ","النمو ρ"),"dt":t("Step size dt","حجم الخطوة dt"),"steps":t("Steps","عدد الخطوات"),"threshold":t("Threshold","العتبة"),
		"chemo_strength":t("Chemo effect","التأثير الكيميائي"),"radiation_strength":t("Radiation effect","التأثير الإشعاعي"),
		"treatment_start":t("Treatment start","بدء التأثير"),"radiation_end":t("Radiation end","انتهاء الإشعاع"),"radiation_sigma_mm":t("Radiation σ (mm)","عرض حقل الإشعاع σ (مم)"),
		"resection_time":t("Resection time","زمن الاستئصال"),"resection_radius_mm":t("Resection radius (mm)","نصف قطر الاستئصال (مم)")}
	var pop:=dialog(t("Live simulation · original NumPy solver","محاكاة حية · محلل NumPy الأصلي"),Vector2i(530,520))
	var area: VBoxContainer=u.panel(pop,6)
	u.header(area,NAMES[AIMS.find(u.scenario)] if not u.ar else AR_NAMES[AIMS.find(u.scenario)],
		t("Use model-time and numerical settings. Reference V1.7 stays available independently.","اضبط زمن النموذج ومعاملاته العددية. تبقى نتائج V1.7 المرجعية متاحة."))
	var grid:=GridContainer.new()
	grid.columns=2
	grid.add_theme_constant_override("h_separation",9)
	area.add_child(grid)
	var fields: Dictionary={}
	for field: String in presets:
		u.label(grid,titles.get(field,field))
		var spin:=LineEdit.new()
		spin.text=str(presets[field])
		spin.custom_minimum_size.x=132
		grid.add_child(spin)
		fields[field]=spin
	var row: HBoxContainer=u.h(area)
	var feedback: Label=u.label(area,"",12,S.WT,true)
	u.button(row,t("Restore V1.7 preset","استعد إعداد V1.7"),func():
		for key: String in fields:
			fields[key].text=str(initial[key]))
	u.button(row,t("Run simulation","شغّل المحاكاة"),func():
		var values: Dictionary={}
		for key: String in fields:
			var raw: String=fields[key].text.strip_edges()
			if not raw.is_valid_float():
				feedback.text=t("Enter a valid number for ","أدخل رقمًا صالحًا لـ ")+titles[key]
				return
			values[key]=float(raw)
		run_settings=values.duplicate()
		u.start_job("simulate",{"scenario":u.scenario,"parameters":values})
		pop.queue_free()
		u.show_page(6))
	pop.popup_centered()

func lesson_text(en: String,ar: String) -> String:
	return t(en,ar)

func learn() -> void:
	var en:=["MRI contrasts","Pixels and voxels","WT, TC and ET","Dice overlap","HD95 distance","Predictive entropy","Trust map","Reaction–diffusion","Threshold occupancy","Recorded and simulated"]
	var arabic:=["تباينات الرنين","البكسل والفوكسل","مناطق WT وTC وET","تداخل Dice","مسافة HD95","الإنتروبيا التنبؤية","خريطة الثقة","التفاعل والانتشار","الحجم فوق العتبة","المسجل والمحاكى"]
	var texts: Array=[
		["Different MRI acquisition contrasts highlight different tissue properties. Switch FLAIR, T1, T1ce and T2 on the same linked voxel.","تُبرز تباينات الرنين خصائص نسيجية مختلفة. بدّل FLAIR وT1 وT1ce وT2 عند الفوكسل نفسه."],
		["A pixel samples a plane. A voxel samples a physical volume. In this case each spatial step is 1 mm on all three axes.","البكسل عينة في مستوى، والفوكسل عينة في حجم. المسافة بين العينات هنا 1 مم على المحاور الثلاثة."],
		["Whole tumor contains the tumor core. In this BraTS label scheme the enhancing core sits within TC.","الورم الكامل يحتوي على القلب، والجزء المعزز يقع داخل القلب حسب تسميات BraTS لهذه الحالة."],
		["Dice divides twice the intersection by the sum of both areas. Move the overlap in this educational example.","يقسم Dice ضعف مساحة التقاطع على مجموع المساحتين. غيّر التداخل في المثال التعليمي."],
		["HD95 summarizes large surface distances using the 95th percentile. Every distance is measured in millimeters in the source report.","يلخص HD95 مسافات السطح الكبيرة باستخدام المئين 95، بالملليمتر في تقرير المصدر."],
		["Binary entropy reaches one bit at p = 0.5. On this case the entropy is evaluated within brain support.","تصل الإنتروبيا الثنائية إلى بت واحد عند p = 0.5، ويُقيَّم عدم اليقين داخل دعم الدماغ."],
		["Risk–coverage examines errors among the retained voxels after sorting by uncertainty.","يدرس منحنى المخاطر والتغطية الخطأ بين الفوكسلات الباقية بعد ترتيبها حسب عدم اليقين."],
		["Diffusion redistributes model density. The reaction term increases it as a function of local density. Try changing one coefficient while holding the other fixed.","يعيد الانتشار توزيع الكثافة، ويزيدها التفاعل محليًا تبعًا للكثافة. غيّر معاملًا واحدًا وثبّت الآخر."],
		["Threshold occupancy counts only voxels whose model density meets the threshold. Lower-density values can remain after the occupied volume reaches zero.","الحجم فوق العتبة يحسب فقط الفوكسلات التي تبلغ كثافتها العتبة. قد تبقى قيم أدنى من العتبة عندما يكون الحجم فوقها صفرًا."],
		["Time Machine shows two measured visits. Simulation Lab explores mathematical time. Synthetic RTDOSE demonstrates a generated dose field.","تعرض المتابعة زيارتين مرصودتين. يستخدم المختبر زمنًا رياضيًا. يوضح مثال RTDOSE حقل جرعة اصطناعيًا."]
	]
	var p: VBoxContainer=u.panel(u.workspace)
	u.option(p,arabic if u.ar else en,lesson,func(i:int): lesson=i; u.show_page(11))
	u.header(p,(arabic if u.ar else en)[lesson],t(texts[lesson][0],texts[lesson][1]))
	match lesson:
		3,4,5,8:
			lesson_chart(p,lesson)
		0,1:
			u.button(p,t("Explore MRI","استكشف الرنين"),func(): u.show_page(2))
		2:
			u.button(p,t("Explore the twin","استكشف التوأم"),func(): u.show_page(4))
		6:
			u.button(p,t("Explore the trust map","استكشف خريطة الثقة"),func(): u.show_page(5))
		7:
			u.button(p,t("Run the model","شغّل النموذج"),func(): select_scenario(0))
		9:
			var row: HBoxContainer=u.h(p)
			u.button(row,t("Observed visits","الزيارات المرصودة"),func(): u.show_page(8))
			u.button(row,t("Simulation curves","منحنيات المحاكاة"),func(): u.show_page(6))
			u.button(row,t("Synthetic dose","الجرعة الاصطناعية"),func(): u.show_page(9))

func lesson_chart(parent: Node,kind: int) -> void:
	var pts:=PackedVector2Array()
	for i in 101:
		var x:=i/100.0
		pts.append(Vector2(x,lesson_value(kind,x)))
	var titles: Dictionary={3:["Intersection fraction","Dice"],4:["Surface sample rank","Distance (mm)"],5:["p","Entropy (bits)"],8:["Threshold c","Occupancy fraction"]}
	var chart: Control=u.chart(parent,260,[u.trace(t("Illustration","مثال تعليمي"),pts,S.CYAN)],titles[kind][0],titles[kind][1])
	var result: Label=u.label(parent,"",15,S.MINT)
	var fn:=func(x:float): chart.marker=x; chart.queue_redraw(); result.text="%.2f  →  %.4f" % [x,lesson_value(kind,x)]
	u.slider(parent,0,1,.5,.01,fn,190)
	fn.call(.5)

func lesson_value(kind: int,x:float) -> float:
	match kind:
		3: return x
		4: return 2+pow(x,8)*9
		5: return (-x*log(x)-(1-x)*log(1-x))/log(2) if x>0 and x<1 else 0.0
		8: return maxf(0.0,1-x*2.6)
	return 0.0

func experiments() -> void:
	var card: VBoxContainer=u.panel(u.workspace)
	var top: HBoxContainer=u.h(card)
	u.header(top,t("Local experiment history","سجل التجارب المحلي"))
	u.gap(top)
	u.button(top,t("Export research report","تصدير تقرير البحث"),export_report)
	if u.active_pid>0:
		u.button(top,t("Cancel active job","ألغ المهمة النشطة"),u.cancel_job)
	var line:=LineEdit.new()
	line.placeholder_text=t("Filter by experiment ID, scenario or source","تصفية بالمعرف أو السيناريو أو المصدر")
	card.add_child(line)
	var list: VBoxContainer=u.v(card,5)
	line.text_changed.connect(func(query:String): experiment_rows(list,query))
	experiment_rows(list,"")

func experiment_rows(list: VBoxContainer,query:String) -> void:
	u.clear(list)
	var dirs:=DirAccess.get_directories_at(u.experiments_path)
	var found:=0
	for id in dirs:
		var folder: String=u.experiments_path.path_join(id)
		var request:=Store.job_request(folder)
		var state:=Store.json_file(folder.path_join("status.json"))
		var result:=Store.json_file(folder.path_join("result.json"))
		var case_id:=String(result.get("case_id",request.get("case_id","")))
		var title:=String(result.get("scenario",request.get("scenario",request.get("kind","local job"))))
		var term:=query.strip_edges().to_lower()
		var q: String=(id+" "+title+" "+String(state.get("state",""))+" "+case_id).to_lower()
		if not term.is_empty() and not term in q:
			continue
		found+=1
		var row: HBoxContainer=u.h(list)
		u.label(row,id.substr(0,8),12,S.FAINT)
		u.label(row,title,13,S.TEXT)
		u.label(row,case_id.left(22),12,S.MUTED)
		u.label(row,state.get("state","unknown"),13,S.MINT)
		u.gap(row)
		u.button(row,t("Open files","افتح الملفات"),func(): OS.shell_open(folder))
		if not result.is_empty() and (result.has("occupancy_mm3") or result.has("counts")):
			u.button(row,t("Report","التقرير"),func(): export_report_for(folder))
		if case_id.begins_with("local-"):
			for entry: Dictionary in u.db.imported_cases():
				if entry["case_id"]==case_id:
					u.button(row,t("Open case","افتح الحالة"),func(): u.imported.choose(entry))
					break
			continue
		if not result.is_empty() and request.get("kind")=="simulate":
			u.button(row,t("View run","اعرض النتيجة"),func(): u.latest=result; u.latest_folder=folder; live_mode=true; u.frame_cursor=0; u.show_page(6))
			u.button(row,t("Duplicate settings","انسخ المعاملات"),func():
				run_settings=result["parameters"].duplicate()
				u.scenario=result["scenario"]
				u.show_page(6)
				live_dialog())
		if not result.is_empty() and request.get("kind")=="inference" and FileAccess.file_exists(folder.path_join("combined.u8")):
			u.button(row,t("View live mask","اعرض القناع الحي"),func(): u.live_mask=folder.path_join("combined.u8"); u.mri_mask="live"; u.show_page(3))
	if found==0:
		u.label(list,t("No local experiment matches.","لا توجد تجربة محلية مطابقة."),13,S.MUTED)

func export_report() -> void:
	export_report_for("" if u.demo>=0 else u.latest_folder)

func export_report_for(folder: String) -> void:
	var destination: String=u.db.path("dist")
	var args:=PackedStringArray([u.db.path("backend/report.py"),"--language","ar" if u.ar else "en"])
	if not folder.is_empty():
		args.append_array(["--experiment",folder])
	var pid:=OS.create_process(u.python_path(),args)
	u.job_caption=t("Creating reports in dist","يجري إنشاء التقارير في مجلد dist") if pid>0 else t("Report process could not start","تعذر تشغيل التقارير")
	u.refresh_status()
	if pid>0:
		OS.shell_open(destination)

func demo_header(parent: Node) -> void:
	u.button(parent,t("Previous","السابق"),func(): demo_move(-1))
	u.button(parent,t("Next","التالي"),func(): demo_move(1))
	u.label(parent,"%02d / %02d   ·   %s" % [u.demo+1,DEMO.size(),(DEMO_CUE_AR if u.ar else DEMO_CUE)[u.demo]],14,S.MINT)
	if u.demo in [6,7,8]:
		u.label(parent,t("Verified archive · offline","أرشيف متحقق منه · دون إنترنت"),12,S.WT)
	u.gap(parent)
	if u.demo==11:
		u.button(parent,t("Export research report","تصدير التقرير"),export_report)
	u.button(parent,t("Exit demo","إنهاء العرض"),end_demo)

func demo_move(delta: int) -> void:
	u.demo=clampi(u.demo+delta,0,DEMO.size()-1)
	var target: int=DEMO[u.demo]
	if target==6:
		u.scenario="resection" if u.demo==7 else "baseline"
		u.frame_cursor=2 if u.demo==7 else 0
		live_mode=false
	elif target==7:
		compare_ids=["baseline","combined"]
		compare_sources=["ai","ai"]
		saved_compare=[{},{}]
	elif target in [0,2,3]:
		u.mask="ai"
	u.show_page(target)
	if target==6 and u.demo==6:
		u.timeline_timer.start()

func end_demo() -> void:
	u.demo=-1
	u.nav_open=true
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	u.build()


func spatial_compare() -> void:
	var files: Dictionary=u.db.state.get("final_fields",{})
	var fields: Array=[]
	for i in 2:
		var saved: Dictionary=saved_compare[i]
		var source: String="v16_ai" if compare_sources[i]=="v16" else compare_sources[i]
		var key: String=source+"/"+compare_ids[i]
		var path: String=files.get(key,"")
		if not saved.is_empty():
			path=String(saved["folder"]).path_join(saved["result"]["keyframes"][-1]["file"])
		if path.is_empty():
			message(t("Spatial comparison","المقارنة المكانية"),t("Validated final field is unavailable.","حقل الكثافة النهائي المتحقق غير متاح."))
			return
		var raw: PackedByteArray=u.db.bytes(path)
		if raw.size()!=3776136:
			message(t("Spatial comparison","المقارنة المكانية"),t("Density data length is invalid.","حجم بيانات الكثافة غير صالح."))
			return
		fields.append(raw.to_float32_array())
	var diff:=PackedFloat32Array()
	diff.resize(91*114*91)
	for i in diff.size():
		diff[i]=fields[1][i]-fields[0][i]
	fields.append(diff)
	var mri: PackedByteArray=u.db.bytes(u.db.state["views"]["flair"]["cache"])
	var pop:=dialog(t("Final spatial comparison · A / B / B − A","المقارنة المكانية النهائية · أ / ب / ب − أ"),Vector2i(925,501))
	var panel: VBoxContainer=u.panel(pop)
	u.header(panel,t("Final axial density fields","حقول الكثافة المحورية النهائية"),
		t("A, B: c ≥ 0.1 · Difference: |Δc| ≥ 0.05 · Mint increase · Purple decrease","أ، ب: الكثافة ≥ 0.1 · الفرق المطلق ≥ 0.05 · زيادة بالأخضر وانخفاض بالبنفسجي"))
	var titles: HBoxContainer=u.h(panel)
	var region: HBoxContainer=u.h(panel)
	var displays:Array=[]
	for name in ["A","B","B − A"]:
		u.label(titles,name,15,S.MINT).size_flags_horizontal=Control.SIZE_EXPAND_FILL
		var view:=SliceView.new()
		view.ar=u.ar
		view.custom_minimum_size.y=330
		u.expanding(view)
		region.add_child(view)
		displays.append(view)
	var readout: Label=u.label(panel,"",13,S.MUTED)
	var shared_cursor: Vector3i=u.cursor
	var clear_overlay:=PackedByteArray()
	var update:=func(value:float):
		var voxel:=shared_cursor
		voxel.z=int(value)
		for i in 3:
			var item: Control=displays[i]
			item.cursor=voxel
			item.paint(mri,clear_overlay,"signed_difference" if i==2 else "none",1,.5,.05 if i==2 else .1,fields[i],str(value))
		readout.text="FLAIR · RAS z = %d mm" % voxel.z
	u.slider(panel,0,154,shared_cursor.z,1,update,250)
	update.call(shared_cursor.z)
	pop.popup_centered()



func update_volume() -> void:
	if not is_instance_valid(sim_twin) or frames().is_empty():
		return
	volume_toggle.set_pressed_no_signal(volume_on)
	sim_title.text=t("3D density field","حقل الكثافة ثلاثي الأبعاد") if volume_on else t("Final surfaces","الأسطح النهائية")
	var entry: Dictionary=frames()[u.frame_cursor]
	var asset: String=""
	if live_mode:
		asset=u.latest_folder.path_join(String(entry["file"]).get_basename()+".u8")
	else:
		var key: String=texture_index.get(entry["file"],"")
		if not key.is_empty():
			asset="data/cache/"+key
	var pixels: PackedByteArray=u.db.bytes(asset) if volume_on and not asset.is_empty() else PackedByteArray()
	sim_twin.paint_volume(pixels,u.threshold,volume_opacity,volume_on,asset)
	if sim_twin.actual.has("scenario"):
		sim_twin.actual["scenario"].visible=not volume_on
func select_dose_file() -> void:
	var chooser:=FileDialog.new()
	chooser.title=t("Select authorized de-identified RT Dose","اختر ملف جرعة مصرحًا به ومنزوع الهوية")
	chooser.file_mode=FileDialog.FILE_MODE_OPEN_FILE
	chooser.access=FileDialog.ACCESS_FILESYSTEM
	chooser.add_filter("*.dcm,*.dicom","DICOM RT Dose")
	u.add_child(chooser)
	chooser.file_selected.connect(func(path:String): u.start_job("recorded_dose",{},path); chooser.queue_free())
	chooser.canceled.connect(chooser.queue_free)
	chooser.popup_centered_ratio(.62)

func post_treatment() -> void:
	var pop:=dialog(t("Post-treatment anatomy","تشريح ما بعد العلاج"),Vector2i(730,550))
	var view: VBoxContainer=u.panel(pop)
	u.header(view,"BraTS-GLI-03014-100",t("Observed resection cavity from the post-treatment source bundle","تجويف استئصال مرصود من حزمة ما بعد العلاج"))
	var twin:=preload("res://scripts/twin.gd").new()
	twin.custom_minimum_size=Vector2(600,435)
	u.expanding(twin)
	view.add_child(twin)
	var folder:=POST+"meshes/"
	twin.layer("brain",u.db.mesh(folder+"brain_shell.glb"),Color("62b7da"),true,true)
	twin.layer("cavity",u.db.mesh(folder+"rc.glb"),S.MINT)
	twin.layer("wt",u.db.mesh(folder+"wt.glb"),S.WT)
	var row: HBoxContainer=u.h(view)
	u.toggle(row,t("Cavity (RC)","التجويف (RC)"),true,func(x:bool): twin.layer("cavity",u.db.mesh(folder+"rc.glb"),S.MINT,x))
	u.toggle(row,"WT",true,func(x:bool): twin.layer("wt",u.db.mesh(folder+"wt.glb"),S.WT,x))
	pop.popup_centered()


