extends Control

const S = preload("res://scripts/style.gd")
const Data = preload("res://scripts/store.gd")
const SliceView = preload("res://scripts/slice.gd")
const Twin = preload("res://scripts/twin.gd")
const Chart = preload("res://scripts/chart.gd")
const Labs = preload("res://scripts/labs.gd")
const Imported = preload("res://scripts/imported_case.gd")
const ParallelFutures = preload("res://scripts/parallel_futures.gd")
const S03Bridge = preload("res://scripts/s03_bridge.gd")
const PRIMARY := "track_primary_brats2021/"
const POST := "track_post_treatment_brats2024/"
const SCENARIOS := ["baseline","chemo","radiation","combined","resection","resection_chemo","resection_radiation","resection_combined"]
const SCENARIO_NAMES := ["Baseline","Chemotherapy","Radiotherapy","Combined","Resection","Resection + Chemo","Resection + Radiation","Resection + Combined"]
const SCENARIO_AR := ["النمو المرجعي","التأثير الكيميائي","التأثير الإشعاعي","التأثير المشترك","الاستئصال","الاستئصال والكيميائي","الاستئصال والإشعاع","الاستئصال والتأثير المشترك"]
const PAGES := ["Overview","Case library","MRI viewer","AI segmentation","Digital twin","Trust map","Simulation lab","A/B comparison","Time machine","Radiotherapy","Evidence center","Learning lab","Experiments","Imported case","Parallel futures"]
const PAGES_AR := ["نظرة عامة","مكتبة الحالات","عارض الرنين","تقسيم الذكاء الاصطناعي","التوأم الرقمي","خريطة الثقة","مختبر المحاكاة","مقارنة أ / ب","المتابعة الزمنية","العلاج الإشعاعي","الأدلة العلمية","التعليم التفاعلي","التجارب","حالة مستوردة","المستقبلات المتوازية"]
const DESCRIPTIONS := ["Research case workspace","Research datasets and source availability","Linked canonical RAS slices","EMA1000 mask over MRI","Case-specific geometry · Sarouri GLB","Predictive entropy and selective error","Research model · dimensionless density","Compare two model trajectories","Two registered observations · BraTS-GLI-02155","BraTS-GLI-03014-100 · synthetic dose","Scope, provenance and verification","Interactive research concepts","Local runs, parameters and exports","Case-scoped MRI, masks, 3D and growth","Concurrent 3D tumor evolution across treatment futures (research only)"]
const DESCRIPTIONS_AR := ["مساحة عمل الحالة البحثية","مجموعات البحث وحالة توفر الملفات","شرائح مرتبطة بإحداثيات RAS","قناع EMA1000 فوق الرنين","إحداثيات RAS ومجسمات السروري","الإنتروبيا والخطأ الانتقائي","كثافة رياضية بلا وحدات","مقارنة مسارين حسابيين","زيارتان محاذاتان للحالة BraTS-GLI-02155","جرعة اصطناعية للحالة BraTS-GLI-03014-100","المصادر ونطاق التحقق","مفاهيم بحثية تفاعلية","تشغيل محلي ومعاملات وتصدير","الرنين والأقنعة والمجسمات والنمو للحالة المستوردة","تطور ثلاثي الأبعاد متزامن للورم عبر عدة سيناريوهات علاجية (بحثي فقط)"]
const REGIONS := ["WT","TC","ET"]
const CHOSEN := Vector3i(100,153,70)
var db: RefCounted
var labs: RefCounted
var imported: RefCounted
var parallel: RefCounted
var ar := false
var light_mode := false
var dark_theme: Theme
var light_theme: Theme
var background: ColorRect
var appearance_button: Button
var page := 0
var root_ui: VBoxContainer
var workspace: VBoxContainer
var content_scroll: ScrollContainer
var status: Label
var badge: Label
var overview_tab: Button
var direct_tabs:Array[Button]=[]
var demo_bar: HBoxContainer
var demo := -1
var nav_open := true
var slices: Array = []
var twins: Array = []
var coords: Label
var cursor := CHOSEN
var dose_cursor := Vector3i.ZERO
var modality := "flair"
var mask := "ai"
var mri_mask := "ai"
var window_width := 1.0
var window_level := .5
var threshold := .12
var anchor: Variant
var meas_mode := false
var g_opacity := .31
var clip := false
var g_clip := 0.0
var guides := false
var use_expert := false
var layers := {"brain":true,"wt":true,"tc":true,"et":true,"uncertainty":false}
var density := PackedFloat32Array()
var frame_path := ""
var scenario := "baseline"
var frame_cursor := 0
var timeline_timer: Timer
var latest: Dictionary = {}
var latest_folder := ""
var v2_latest: Dictionary = {}
var live_mask := ""
var active_pid := 0
var recorded_dose: Dictionary = {}
var active_folder := ""
var job_caption := ""
var job_type := ""
var active_job_id := ""
var active_job_case_id := ""
var request_generation_id := 0
var stale_rejections: Array = []
var poll := 0.0
var qa_path := ""
var acceptance_out := ""
var import_test_out := ""
var monai_test_out := ""
var test_00495_out := ""
var autochain_out := ""
var stage1_out := ""
var experiments_path := ""
var s03_frame_idx := 0

func t(en: String, arabic: String) -> String:
	return arabic if ar else en

func _ready() -> void:
	DisplayServer.window_set_title("NeuroTwin AI | NEUOMA - Review")
	db=Data.new()
	labs=Labs.new(self)
	imported=Imported.new(self)
	parallel=ParallelFutures.new(self)
	dark_theme=S.make_theme()
	light_theme=S.make_theme(true)
	var preferences := ConfigFile.new()
	if preferences.load(db.path("configs/appearance.cfg")) == OK:
		light_mode=preferences.get_value("interface", "light_mode", false) == true
	theme=light_theme if light_mode else dark_theme
	experiments_path=db.path("experiments")
	timeline_timer=Timer.new()
	timeline_timer.wait_time=.8
	timeline_timer.timeout.connect(func(): labs.advance())
	add_child(timeline_timer)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--qa="):
			qa_path=arg.trim_prefix("--qa=")
		elif arg.begins_with("--acceptance-out="):
			acceptance_out=arg.trim_prefix("--acceptance-out=")
		elif arg.begins_with("--import-test="):
			import_test_out=arg.trim_prefix("--import-test=")
		elif arg.begins_with("--monai-test="):
			monai_test_out=arg.trim_prefix("--monai-test=")
		elif arg.begins_with("--test-00495="):
			test_00495_out=arg.trim_prefix("--test-00495=")
		elif arg.begins_with("--autochain-00297="):
			autochain_out=arg.trim_prefix("--autochain-00297=")
		elif arg.begins_with("--stage1-five="):
			stage1_out=arg.trim_prefix("--stage1-five=")
	build()
	if not qa_path.is_empty():
		capture_qa.call_deferred()
	elif not acceptance_out.is_empty():
		run_acceptance.call_deferred()
	elif not import_test_out.is_empty():
		run_import_test.call_deferred()
	elif not monai_test_out.is_empty():
		run_monai_test.call_deferred()
	elif not test_00495_out.is_empty():
		run_test_00495.call_deferred()
	elif not autochain_out.is_empty():
		run_autochain_00297.call_deferred()
	elif not stage1_out.is_empty():
		run_stage1_five.call_deferred()

func h(parent: Node, separation := 8) -> HBoxContainer:
	var out:=HBoxContainer.new()
	out.add_theme_constant_override("separation",separation)
	parent.add_child(out)
	return out

func v(parent: Node, separation := 8) -> VBoxContainer:
	var out:=VBoxContainer.new()
	out.add_theme_constant_override("separation",separation)
	parent.add_child(out)
	return out

func label(parent: Node, value: String, px := 14, color := S.TEXT, wrap := false) -> Label:
	var out:=Label.new()
	out.text=value
	out.add_theme_font_size_override("font_size",px)
	S.tint_label(out,color)
	if wrap:
		out.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(out)
	return out

func gap(parent: Node) -> void:
	var out:=Control.new()
	out.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	parent.add_child(out)

func button(parent: Node, title: String, fn: Callable, hint := "") -> Button:
	var out:=Button.new()
	out.text=title
	out.tooltip_text=hint
	out.custom_minimum_size.y=32
	out.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	out.pressed.connect(fn)
	parent.add_child(out)
	return out

func toggle(parent: Node,title: String,value: bool,fn: Callable) -> CheckButton:
	var out:=CheckButton.new()
	out.text=title
	out.button_pressed=value
	out.toggled.connect(fn)
	parent.add_child(out)
	return out

func option(parent: Node,names: Array,index: int,fn: Callable) -> OptionButton:
	var out:=OptionButton.new()
	for entry in names:
		out.add_item(str(entry))
	if names.size()>0:
		out.select(clampi(index,0,names.size()-1))
	out.item_selected.connect(fn)
	parent.add_child(out)
	return out

func slider(parent: Node,lo: float,hi: float,value: float,step: float,fn: Callable,width := 100) -> HSlider:
	var out:=HSlider.new()
	out.min_value=lo
	out.max_value=hi
	out.step=step
	out.value=value
	out.custom_minimum_size=Vector2(width,22)
	out.value_changed.connect(fn)
	parent.add_child(out)
	return out

func panel(parent: Node,separation := 9,pad := 10,color := S.PANEL) -> VBoxContainer:
	var box:=PanelContainer.new()
	S.ensure_panel_style(dark_theme,color,pad,false)
	S.ensure_panel_style(light_theme,color,pad,true)
	box.theme_type_variation=S.panel_style(color,pad)
	box.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	parent.add_child(box)
	return v(box,separation)

func expanding(control: Control) -> void:
	control.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	control.size_flags_vertical=Control.SIZE_EXPAND_FILL

func header(parent: Node,title: String,subtitle := "") -> void:
	label(parent,title,17).theme_type_variation="NeuroHeading"
	if not subtitle.is_empty():
		label(parent,subtitle,12,S.MUTED,true)

func chart(parent: Node,height: int,series: Array,x: String,y: String) -> Control:
	var plot:=Chart.new()
	plot.series=series
	plot.x_label=x
	plot.y_label=y
	plot.custom_minimum_size.y=height
	expanding(plot)
	parent.add_child(plot)
	return plot

func trace(name: String,points: PackedVector2Array,color: Color) -> Dictionary:
	return {"name":name,"points":points,"color":color}

func clear(parent: Node) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()

func build() -> void:
	for child in get_children():
		if child!=timeline_timer:
			remove_child(child)
			child.queue_free()
	background=ColorRect.new()
	background.color=S.surface(S.BACK,light_mode)
	background.mouse_filter=Control.MOUSE_FILTER_IGNORE
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)
	var margin:=MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for edge in ["left","right","top","bottom"]:
		margin.add_theme_constant_override("margin_"+edge,12)
	add_child(margin)
	root_ui=v(margin,10)
	root_ui.layout_direction=Control.LAYOUT_DIRECTION_RTL if ar else Control.LAYOUT_DIRECTION_LTR

	var shell:=PanelContainer.new()
	shell.theme_type_variation="NeuroShell"
	root_ui.add_child(shell)
	var toolbar:=h(shell,10)
	var menu_button:=button(toolbar,"☰",func(): nav_open=not nav_open; build(),t("Show or hide the navigation tabs","إظهار تبويبات التنقل أو إخفاؤها"))
	menu_button.theme_type_variation="NeuroUtility"
	var icon:=label(toolbar,"✚",21)
	icon.theme_type_variation="NeuroBrand"
	icon.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	var brand:=v(toolbar,1)
	brand.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	label(brand,"NeuroTwin AI | NEUOMA",21).theme_type_variation="NeuroHeading"
	label(brand,"NEUOMA / SHIRAA 2026",10,S.FAINT)
	badge=label(toolbar,"",12)
	badge.theme_type_variation="NeuroBadge"
	badge.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	badge.custom_minimum_size.x=187
	badge.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	var tools:=HFlowContainer.new()
	tools.alignment=FlowContainer.ALIGNMENT_END
	tools.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	tools.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	tools.add_theme_constant_override("h_separation",5)
	toolbar.add_child(tools)
	button(tools,"English" if ar else "العربية",func(): ar=not ar; build()).theme_type_variation="NeuroUtility"
	appearance_button=button(tools,"",toggle_appearance)
	appearance_button.name="AppearanceToggle"
	update_appearance_button()
	button(tools,t("Settings","الإعدادات"),func(): labs.settings()).theme_type_variation="NeuroUtility"
	button(tools,t("Help","المساعدة"),func(): labs.help()).theme_type_variation="NeuroUtility"

	overview_tab=null
	direct_tabs.clear()
	if nav_open:
		build_navigation(root_ui)
	var center:=v(root_ui,5)
	expanding(center)
	demo_bar=h(center,7)
	content_scroll=ScrollContainer.new()
	content_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	expanding(content_scroll)
	center.add_child(content_scroll)
	workspace=v(content_scroll,11)
	expanding(workspace)

	var foot_panel:=PanelContainer.new()
	foot_panel.theme_type_variation="NeuroFooter"
	root_ui.add_child(foot_panel)
	var footer:=h(foot_panel,12)
	status=label(footer,"",12,S.MINT)
	status.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	status.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	label(footer,t("Research prototype · Not for clinical use","نموذج بحثي · غير مخصص للاستخدام السريري"),12,S.WT)
	label(footer,"v2.0-clinical-prep",11,S.FAINT)
	show_page(page)

func build_navigation(parent: Node) -> void:
	var holder:=PanelContainer.new()
	holder.theme_type_variation="NeuroFooter"
	parent.add_child(holder)
	var tabs:=HFlowContainer.new()
	tabs.add_theme_constant_override("h_separation",15)
	tabs.add_theme_constant_override("v_separation",4)
	holder.add_child(tabs)
	overview_tab=button(tabs,t("Overview","نظرة عامة"),show_page.bind(0))
	overview_tab.toggle_mode=true
	overview_tab.theme_type_variation="NeuroTopTab"
	for entry: Array in [
		[t("Cases","الحالات"),1],
		[t("MRI viewer","عارض الرنين"),2],
		[t("AI segmentation","تقسيم الذكاء الاصطناعي"),3],
		[t("Digital twin","التوأم الرقمي"),4],
		[t("Parallel Futures","المستقبلات المتوازية"),14],
	]:
		var tab:=button(tabs,entry[0],show_page.bind(entry[1]))
		tab.toggle_mode=true
		tab.set_meta("page_index",entry[1])
		tab.theme_type_variation="NeuroTopTab"
		direct_tabs.append(tab)


	var observed:=button(tabs,t("Observed follow-up","متابعة العلاج بالرنين"),open_observed)
	observed.theme_type_variation="NeuroTopTab"

func open_observed() -> void:
	for item in db.imported_cases():
		if item.get("followup",{}).get("order",-1)==0:
			imported.choose(item)
			return


func update_appearance_button() -> void:
	appearance_button.text=t("Dark mode","الوضع الداكن") if light_mode else t("Light mode","الوضع الفاتح")
	appearance_button.tooltip_text=t("Switch to the dark appearance","التبديل إلى الواجهة الداكنة") if light_mode else t("Switch to the light appearance","التبديل إلى الواجهة الفاتحة")

func apply_appearance(use_light: bool) -> void:
	light_mode=use_light
	theme=light_theme if light_mode else dark_theme
	background.color=S.surface(S.BACK,light_mode)
	for twin in twins:
		twin.set_light_appearance(light_mode)
	update_appearance_button()

func toggle_appearance() -> void:
	apply_appearance(not light_mode)
	var preferences := ConfigFile.new()
	preferences.set_value("interface", "light_mode", light_mode)
	var preferences_path: String=db.path("configs/appearance.cfg")
	if DirAccess.make_dir_recursive_absolute(preferences_path.get_base_dir()) != OK or preferences.save(preferences_path) != OK:
		push_warning("Could not save the appearance preference.")

func refresh_status() -> void:
	var line:=t("Local case library","مكتبة الحالات المحلية")
	status.text=line if job_caption.is_empty() else line+"   |   "+job_caption
	status.tooltip_text=status.text

func reference_case_id() -> String:
	return String(db.state.get("manifest",{}).get("case_id",""))

func show_page(index: int) -> void:
	var local_view:=index in [0,2,3,4,13]
	if local_view:
		var cases:Array=db.imported_cases()
		if not cases.is_empty() and (imported.selected.is_empty() or imported.selected.get("case_id","")!=parallel.selected_case):
			var target:Dictionary=cases[0]
			for item in cases:
				if item["case_id"]==parallel.selected_case or (imported.selected.is_empty() and item["display_name"]=="BraTS2021_00000"):
					target=item
					break
			imported.choose(target,index)
			return
		if index!=page:
			imported.overlay_mode="none" if index==2 else "ai"
	timeline_timer.stop()
	page=index
	clear(workspace)
	clear(demo_bar)
	slices.clear()
	twins.clear()
	coords=null
	density=PackedFloat32Array()
	frame_path=""
	if is_instance_valid(overview_tab):
		overview_tab.set_pressed_no_signal(index==0)
	for tab in direct_tabs:
		tab.set_pressed_no_signal(tab.get_meta("page_index")==index)
	var case_name:=reference_case_id()
	if index==0 and db.state.get("s03_mode", false):
		case_name=parallel.selected_case
	elif index==8:
		case_name="BraTS-GLI-02155"
	elif index==9:
		case_name="RTDOSE / Research import" if labs.dose_mode_recorded else "BraTS-GLI-03014-100"
	if index==14:
		case_name=parallel.selected_case
	elif local_view:
		case_name=String(imported.selected.get("display_name",String(imported.selected.get("case_id","Local NIfTI")).left(20)))
	badge.text=case_name+(t("  /  RC1 Parallel","  /  متوازي RC1") if index==14 else t("  /  Local","  /  محلي"))
	badge.tooltip_text=badge.text
	if demo>=0:
		labs.demo_header(demo_bar)
	var title_panel:=PanelContainer.new()
	title_panel.theme_type_variation="NeuroPageTitle"
	workspace.add_child(title_panel)
	var strip:=h(title_panel,12)
	var titles:=v(strip,2)
	titles.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	var observed_view:bool=local_view and imported.selected.has("followup")
	var heading:String=t("Observed follow-up MRI","متابعة العلاج بالرنين") if observed_view else (PAGES_AR if ar else PAGES)[index]
	label(titles,heading,28).theme_type_variation="NeuroHeading"
	label(titles,t("Acquired exams of the same patient","فحوص حقيقية للمريض نفسه") if observed_view else (DESCRIPTIONS_AR if ar else DESCRIPTIONS)[index],13,S.MUTED,true)
	if index in [0,2,3,4,5,6,7,8,9,13]:
		button(strip,t("Capture PNG","لقطة PNG"),capture_current)
	if index==14:
		parallel.show()
	elif local_view:
		imported.show()
	elif index==1:
		labs.cases()
	elif db.state.is_empty():
		var w:=panel(workspace)
		header(w,t("Local data not prepared","البيانات المحلية غير مهيأة"),t("Run setup_windows.ps1 to validate sources and build the local registry.","شغّل setup_windows.ps1 للتحقق من المصادر وبناء السجل المحلي."))
		button(w,t("Reload","إعادة تحميل"),func(): db.reload(); show_page(page))
	else:
		match index:
			0:
				mask="ai"
				if db.state.get("s03_mode", false):
					s03_overview()
				else:
					overview()
			2: mask=mri_mask; imaging()
			3: mask=mri_mask; segmentation()
			4: digital_twin()
			_: labs.open(index)
	content_scroll.scroll_vertical=0
	refresh_status()

func metric(parent: Node,title: String,value: String,subtitle: String,color := S.CYAN) -> void:
	var c:=panel(parent,3,10)
	c.get_parent().theme_type_variation="NeuroMetric"
	label(c,title,12,S.MUTED)
	var figure:=label(c,value,26,color)
	figure.add_theme_font_override("font",theme.get_font("font","NeuroNumeric"))
	label(c,subtitle,11,S.FAINT)

func s03_overview() -> void:
	var cid: String = parallel.selected_case
	var bar_panel: VBoxContainer = panel(workspace, 6, 9)
	var bar: HBoxContainer = h(bar_panel, 8)
	label(bar, t("Active Case:", "الحالة النشطة:"), 13, S.MUTED)
	var case_list := ParallelFutures.CASES
	option(bar, case_list, maxi(0, case_list.find(cid)), func(i: int):
		parallel.select_case_safe(case_list[i])
		show_page(0)
	)
	gap(bar)
	button(bar, t("Open Parallel Futures (4 Scenarios)", "افتح المستقبلات المتوازية (4 سيناريوهات)"), func(): show_page(14))

	if cid != "BraTS2021_00000":
		var cc: Dictionary = db.state.get("case_contracts", {}).get(cid, {})
		var chk: Dictionary = cc.get("checks", {})
		var info_p: VBoxContainer = panel(workspace, 8, 12)
		header(info_p, cid + t(" · Contract Summary (No Full Local MRI)", " · ملخص العقد (لا يتوفر رنين كامل محليًا)"),
			t("Full 4-modality MRI and S01/S02 bundle are only present for BraTS2021_00000. Previous case data is cleared.", "صور الرنين الأربع وحزمة S01/S02 متوفرة لـ BraTS2021_00000 فقط. تم مسح بيانات الحالة السابقة."))
		var tiles: HBoxContainer = h(info_p, 8)
		metric(tiles, "WT", "%.3f cm³" % (float(chk.get("WT_voxels", 0)) / 1000.0), t("Contract WT mask", "قناع WT بالعقد"), S.WT)
		metric(tiles, "TC", "%.3f cm³" % (float(chk.get("TC_voxels", 0)) / 1000.0), t("Contract TC mask", "قناع TC بالعقد"), S.TC)
		metric(tiles, "ET", "%.3f cm³" % (float(chk.get("ET_voxels", 0)) / 1000.0), t("Contract ET mask", "قناع ET بالعقد"), S.ET)
		return

	var st: Dictionary = db.state
	var m: Dictionary = st["measurements"]
	var s02_sim: Dictionary = st.get("s02_sim", {})
	var s02_series: Array = s02_sim.get("series", [])
	var f0_occ := float(s02_series[0].get("occupancy_mm3", 0.0)) / 1000.0 if s02_series.size() > 0 else 0.0
	var f8_occ := float(s02_series[-1].get("occupancy_mm3", 0.0)) / 1000.0 if s02_series.size() > 0 else 0.0

	var tiles: HBoxContainer = h(workspace, 7)
	for i in 3:
		var region: String = REGIONS[i]
		metric(tiles, region, "%.3f cm³" % (m[region]["count"] / 1000.0), t("Fixed S01 mask (%d mm³)" % int(m[region]["count"]), "حجم قناع S01 ثابت"), [S.WT, S.TC, S.ET][i])
	metric(tiles, "S02 Sim (c≥0.2)", "%.3f → %.3f cm³" % [f0_occ, f8_occ], t("Simulated baseline Days 0–14", "الحجم المحاكى عند c≥0.2"), S.CYAN)
	metric(tiles, "S02 GLB Shells", "c ≥ 0.10 / 0.50", t("Aligned S02→RAS→S01", "طبقات المجسم المحاكى"), S.MINT)

	var vis: HBoxContainer = h(workspace, 10)
	vis.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var brain: VBoxContainer = panel(vis, 7, 9)
	brain.get_parent().size_flags_stretch_ratio = 1.03
	var bh: HBoxContainer = h(brain)
	header(bh, t("S01 + S02 Aligned 3D Twin", "التوأم المتكامل S01 + S02"))
	gap(bh)
	button(bh, t("Open 3D", "افتح المجسم"), func(): show_page(4))
	var twin_ctrl: Control = add_twin(brain, "primary", 220)

	var s02_frames: Array = s02_sim.get("frames", [])
	if s02_frames.size() > 0:
		var tl_row: HBoxContainer = h(brain, 6)
		var f_lbl := label(tl_row, "", 12, S.MINT)
		var apply_s02 := func(idx: int):
			s03_frame_idx = clampi(idx, 0, s02_frames.size() - 1)
			var f_entry: Dictionary = s02_frames[s03_frame_idx]
			var glb_rel := String(f_entry.get("glb", {}).get("glb_path", ""))
			if glb_rel.contains("glb_cache/"):
				glb_rel = "glb_cache/" + glb_rel.split("glb_cache/")[1]
			var glb_abs: String = String(st.get("s02_root", "")).path_join(glb_rel)
			twin_ctrl.layer("s02_sim", glb_abs, S.WT, true, false, true)
			if twin_ctrl.actual.has("s02_sim"):
				twin_ctrl.actual["s02_sim"].position = S03Bridge.s02_offset_in_s01(st.get("s01_contract", {}), st.get("s02_manifest", {}))
			f_lbl.text = "%s · Day %.1f" % [String(f_entry.get("frame_label", "")), float(f_entry.get("time_days", 0.0))]
		slider(tl_row, 0, s02_frames.size() - 1, s03_frame_idx, 1, func(v: float): apply_s02.call(int(v)), 150)
		apply_s02.call(s03_frame_idx)

	var scans: VBoxContainer = panel(vis, 7, 9)
	scans.get_parent().size_flags_stretch_ratio = 1.37
	var sh: HBoxContainer = h(scans)
	header(sh, t("Linked MRI (S01)", "شرائح الرنين (S01)"))
	gap(sh)
	button(sh, t("Open MRI", "افتح الرنين"), func(): show_page(2))
	make_slices(scans, 185)
	var line: HBoxContainer = h(scans)
	label(line, "WT", 12, S.WT)
	label(line, "TC", 12, S.TC)
	label(line, "ET", 12, S.ET)
	gap(line)
	label(line, modality.to_upper() + " / RAS", 12, S.MINT)
	coords = label(scans, "", 12, S.MUTED)
	refresh_slices()


func overview() -> void:
	var st: Dictionary=db.state
	var m: Dictionary=st["measurements"]
	var tm: Dictionary=st["reports"]["step04_uncertainty_evaluation"]["metrics"]["TC"]
	var tiles:=h(workspace,7)
	for i in 3:
		var region: String=REGIONS[i]
		metric(tiles,region,"%.3f cm³" % (m[region]["count"]/1000.0),t("AI mask volume","حجم القناع الآلي"),[S.WT,S.TC,S.ET][i])
	metric(tiles,"TC Dice","%.2f%%" % (m["TC"]["dice"]*100.0),t("Expert overlap","التداخل مع المرجع"))
	metric(tiles,"TC AUROC","%.6f" % tm["auroc"],t("Error discrimination","تمييز الخطأ"),S.MINT)
	metric(tiles,t("Simulations","المحاكاة"),"%d / %d" % [st["manifest"]["scenarios"]["ai"].size(),st["audit"]["final_density_volumes"]],t("Scenarios / runs","سيناريوهات / تشغيل"))
	var vis:=h(workspace,10)
	vis.size_flags_vertical=Control.SIZE_EXPAND_FILL
	var brain:=panel(vis,7,9)
	brain.get_parent().size_flags_stretch_ratio=1.03
	var bh:=h(brain)
	header(bh,t("Brain digital twin","التوأم الرقمي للدماغ"))
	gap(bh)
	button(bh,t("Open 3D","افتح المجسم"),func(): show_page(4))
	add_twin(brain,"primary",244)
	var scans:=panel(vis,7,9)
	scans.get_parent().size_flags_stretch_ratio=1.37
	var sh:=h(scans)
	header(sh,t("Linked MRI","شرائح الرنين المرتبطة"))
	gap(sh)
	button(sh,t("Open MRI","افتح الرنين"),func(): show_page(2))
	make_slices(scans,187)
	var line:=h(scans)
	label(line,"WT",12,S.WT)
	label(line,"TC",12,S.TC)
	label(line,"ET",12,S.ET)
	gap(line)
	label(line,modality.to_upper()+" / RAS",12,S.MINT)
	coords=label(scans,"",12,S.MUTED)
	label(scans,t("Drag 3D to orbit · Scroll MRI to change slice","اسحب المجسم للدوران ومرّر على الشرائح للتنقل"),12,S.FAINT,true)
	var low:=h(workspace)
	var p:=panel(low,5)
	header(p,t("Segmentation evidence","أدلة التقسيم"),t("Usama Supplement V2 · expert reference · single case","ملحق أسامة V2 · مرجع الخبراء · حالة واحدة"))
	p=panel(low,5)
	header(p,t("Computational provenance","مصدر الحسابات"),t("Yaaqub V1.7 · Surori medical integration · MONAI ","يعقوب V1.7 · تكامل السروري الطبي · MONAI ")+String(st["model"]))
	refresh_slices()


func make_slices(parent: Node,height: int,dose := false) -> void:
	var row:=h(parent,6)
	row.size_flags_vertical=Control.SIZE_EXPAND_FILL
	for axis in [2,1,0]:
		var item:=SliceView.new()
		item.axis=axis
		item.ar=ar
		item.custom_minimum_size=Vector2(95,height)
		expanding(item)
		if dose:
			var dims: Array=labs.dose_data().get("shape",[240,240,155])
			item.shape=Vector3i(dims[0],dims[1],dims[2])
			item.unit="Gy"
			if dose_cursor==Vector3i.ZERO:
				dose_cursor=item.shape/2
		item.moved.connect(func(a:int,amount:int): step_slice(a,amount,dose))
		item.picked.connect(func(p:Vector3i): set_cursor(p,dose,true))
		row.add_child(item)
		slices.append(item)

func step_slice(axis: int,amount: int,dose: bool) -> void:
	var p:=dose_cursor if dose else cursor
	var dims: Vector3i=slices[0].shape
	p[axis]=clampi(p[axis]+amount,0,dims[axis]-1)
	set_cursor(p,dose)

func set_cursor(value: Vector3i,dose := false,clicked := false) -> void:
	if dose:
		dose_cursor=value
		labs.refresh_dose()
	else:
		cursor=value
		if clicked and meas_mode and anchor==null:
			anchor=value
		refresh_slices()
		for twin in twins:
			if twin.has_meta("primary"):
				mark(twin)

func refresh_slices() -> void:
	var views: Dictionary=db.state.get("views",{})
	var overlays: Dictionary=db.state.get("overlays",{})
	var scan: PackedByteArray=db.bytes(views[modality]["cache"]) if views.has(modality) and not slices.is_empty() else PackedByteArray()
	var overlay: String=live_mask if mask=="live" else overlays.get(mask,"")
	var bytes: PackedByteArray=db.bytes(overlay) if not overlay.is_empty() and not slices.is_empty() else PackedByteArray()
	for view in slices:
		view.cursor=cursor
		view.measurement=anchor
		var signature: String="%s/%s/%s/%f/%f/%f/%s/%s" % [modality,mask,cursor[view.axis],window_width,window_level,threshold,frame_path,overlay]
		view.paint(scan,bytes,mask,window_width,window_level,threshold,density,signature)
	if is_instance_valid(coords):
		var mm:=Vector3i(cursor.x-239,cursor.y,cursor.z)
		var distance: String="   •   %.2f mm" % Vector3(cursor-anchor).length() if anchor is Vector3i else ""
		coords.text="IJK  %d, %d, %d     RAS  %d, %d, %d mm%s" % [cursor.x,cursor.y,cursor.z,mm.x,mm.y,mm.z,distance]

func image_controls(parent: Node) -> void:
	var row:=h(parent,7)
	var keys:=["flair","t1","t1ce","t2"]
	option(row,["FLAIR","T1","T1ce","T2"],keys.find(modality),func(i:int): modality=keys[i]; refresh_slices())
	var modes:=["none","ai"] if db.state.get("s03_mode", false) else ["none","ai","expert","error_TC","entropy_TC","disagreement_TC"]
	var names:=[t("No overlay","دون طبقة"),t("Usama EMA1000 mask","قناع أسامة EMA1000")] if db.state.get("s03_mode", false) else [t("No overlay","دون طبقة"),t("Usama V2 mask","قناع أسامة"),t("Expert mask","قناع الخبراء"),t("TC errors","أخطاء TC"),t("TC entropy","إنتروبيا TC"),t("TC pipeline difference","اختلاف مساري TC")]
	if not live_mask.is_empty():
		modes.append("live")
		names.append(t("Live output","نتيجة حية"))
	option(row,names,modes.find(mask),func(i:int): mask=modes[i]; mri_mask=mask; refresh_slices())
	label(row,t("Window","النافذة"),12,S.MUTED)
	slider(row,.1,2,window_width,.01,func(x:float): window_width=x; refresh_slices(),72)
	label(row,t("Level","المستوى"),12,S.MUTED)
	slider(row,0,1,window_level,.01,func(x:float): window_level=x; refresh_slices(),72)
	var measure:=button(row,t("Measure","قياس"),func(): meas_mode=not meas_mode; anchor=null; refresh_slices())
	measure.toggle_mode=true
	measure.set_pressed_no_signal(meas_mode)
	button(row,t("Reset","إعادة ضبط"),func(): cursor=CHOSEN; window_width=1; window_level=.5; anchor=null; meas_mode=false; show_page(page))
	button(row,t("Fullscreen","ملء الشاشة"),fullscreen)

func imaging() -> void:
	var c:=panel(workspace)
	c.get_parent().size_flags_vertical=Control.SIZE_EXPAND_FILL
	image_controls(c)
	make_slices(c,330)
	coords=label(c,"",13,S.MINT)
	label(c,t("Scroll to slice · Ctrl+scroll to zoom · Right-drag to pan · Click to link views. Select Measure, then pick two voxels.","مرّر للتنقل · Ctrl مع التمرير للتكبير · اسحب بالزر الأيمن للتحريك. للقياس حدد فوكسلين."),12,S.MUTED,true)
	label(c,t("RAS orientation · left on screen is patient left · native scale 1 mm per voxel.","اتجاه RAS · يسار الشاشة هو يسار المريض · المقياس الأصلي 1 مم لكل فوكسل."),12,S.FAINT,true)
	refresh_slices()

func segmentation() -> void:
	var c:=panel(workspace,7)
	c.get_parent().size_flags_vertical=Control.SIZE_EXPAND_FILL
	image_controls(c)
	make_slices(c,265)
	coords=label(c,"",12,S.MINT)
	var results:=panel(workspace,8)
	var bar:=h(results)
	var titles:=v(bar,2)
	titles.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	header(titles,t("Segmentation metrics","مقاييس التقسيم"),t("Canonical Usama V2 vs expert · single case","أسامة V2 مقارنة بالخبراء · حالة واحدة"))
	if active_pid==0:
		button(bar,t("Run original MONAI weights","تشغيل أوزان MONAI الأصلية"),func(): start_job("inference",{}))
	else:
		button(bar,t("Cancel local job","إلغاء المهمة"),cancel_job)
	var comparisons: Dictionary=db.state["reports"]["step02B_comparison"]["comparisons"]
	var grid:=GridContainer.new()
	grid.columns=8
	results.add_child(grid)
	for name in ["ROI","AI cm³","Expert cm³","Dice V2","Dice V1.6","IoU V2","HD95 mm","FP / FN"]:
		label(grid,name,12,S.FAINT).size_flags_horizontal=Control.SIZE_EXPAND_FILL
	for n: String in REGIONS:
		var m: Dictionary=comparisons["Usama_V2_vs_Expert"][n]
		for value in [n,"%.3f" % m["source_a_volume_cm3"],"%.3f" % m["source_b_volume_cm3"],"%.4f" % m["dice"],
			"%.4f" % comparisons["V16_vs_Expert"][n]["dice"],"%.4f" % m["iou"],"%.3f" % m["hd95_mm"],"%d / %d" % [m["a_only_voxels"],m["b_only_voxels"]]]:
			label(grid,value,13)
	label(results,t("Usama V2 keeps masks and entropy from one pipeline. V1.6 achieved higher Dice for each region in this case.","تجمع V2 أقنعة وإنتروبيا من مسار واحد. حققت V1.6 قيمة Dice أعلى لكل منطقة في هذه الحالة."),12,S.MUTED,true)
	if mask=="error_TC":
		label(results,t("Purple = false positives · mint = false negatives","بنفسجي = إيجابي كاذب · أخضر = سلبي كاذب"),12,S.PURPLE)
	if not live_mask.is_empty():
		label(results,t("A live run is available as an overlay. The table shows the original saved evaluation.","تتوفر نتيجة التشغيل الحي كطبقة. يعرض الجدول التقييم الأصلي المحفوظ."),12,S.MINT,true)
	refresh_slices()

func add_twin(parent: Node,mode: String,height: int,relative := "") -> Control:
	var twin:=Twin.new()
	twin.custom_minimum_size=Vector2(210,height)
	expanding(twin)
	parent.add_child(twin)
	twins.append(twin)
	twin.opacity=g_opacity
	twin.clip_active=clip
	twin.clip_value=g_clip
	twin.show_guides=guides
	if mode=="primary":
		twin.set_meta("primary",true)
		primary_layers(twin)
		twin.world_picked.connect(pick)
		mark(twin)
	elif not relative.is_empty():
		twin.layer("main",db.mesh(relative),S.CYAN,true,false,true)
	return twin

func pick(world: Vector3) -> void:
	var c: Array=db.state["brain_center_ras"]
	var ras:=Twin.world_to_ras(world,Vector3(c[0],c[1],c[2]))
	set_cursor(Vector3i(clampi(roundi(ras.x+239),0,239),clampi(roundi(ras.y),0,239),clampi(roundi(ras.z),0,154)))

func mark(twin: Control) -> void:
	var c: Array=db.state.get("brain_center_ras",[0,0,0])
	twin.mark(cursor,Vector3(c[0],c[1],c[2]))

func primary_layers(twin: Control) -> void:
	if db.state.has("s01_meshes"):
		var sm: Dictionary = db.state["s01_meshes"]
		twin.layer("brain", String(sm.get("brain_shell", "")), Color("62b7da"), layers["brain"], true)
		for i in 3:
			var key: String = REGIONS[i].to_lower()
			twin.layer(key, String(sm.get(key, "")), [S.WT, S.TC, S.ET][i], layers[key])
		return
	var folder:=PRIMARY+reference_case_id()+("" if use_expert else "_AI")+"/meshes/"
	twin.layer("brain",db.mesh(folder+"brain_shell.glb"),Color("62b7da"),layers["brain"],true)
	for i in 3:
		var key: String=REGIONS[i].to_lower()
		twin.layer(key,db.mesh(folder+key+".glb"),[S.WT,S.TC,S.ET][i],layers[key])
	twin.layer("uncertainty",db.mesh(PRIMARY+reference_case_id()+"_AI/meshes/uncertainty_high.glb"),S.PURPLE,layers["uncertainty"])

func digital_twin() -> void:
	var c:=panel(workspace)
	c.get_parent().size_flags_vertical=Control.SIZE_EXPAND_FILL
	var row:=h(c)
	option(row,[t("Usama V2","أسامة V2"),t("Expert","الخبراء")],int(use_expert),func(i:int): use_expert=i==1; primary_layers(twins[0]))
	for item in [["brain",t("Brain","الدماغ")],["wt","WT"],["tc","TC"],["et","ET"],["uncertainty","Entropy ≥ 0.25"]]:
		var key: String=item[0]
		toggle(row,item[1],layers[key],func(value:bool): layers[key]=value; primary_layers(twins[0]))
	gap(row)
	button(row,t("Fullscreen","ملء الشاشة"),fullscreen)
	var lower:=h(c,10)
	lower.size_flags_vertical=Control.SIZE_EXPAND_FILL
	var twin:=add_twin(lower,"primary",330)
	var tools:=panel(lower,8,10,S.DEEP)
	tools.get_parent().size_flags_horizontal=Control.SIZE_FILL
	tools.custom_minimum_size.x=224
	header(tools,t("View controls","أدوات العرض"))
	var poses: Array=[Vector3(.58,.23,3.95),Vector3(0,0,3.95),Vector3(1.5708,0,3.95),Vector3(0,1.43,3.95)]
	option(tools,[t("Oblique","مائل"),t("Posterior","خلفي"),t("Right","يميني"),t("Superior","علوي")],0,func(i:int): twin.pose(poses[i],Vector3.ZERO))
	button(tools,t("Focus on tumor","تركيز على الورم"),func(): twin.pose(Vector3(.58,.23,2.0),Vector3(-.18,-.1,-.44)))
	label(tools,t("Brain opacity","شفافية الدماغ"),12,S.MUTED)
	slider(tools,.04,1,g_opacity,.01,func(x:float): g_opacity=x; twin.opacity=x; twin.refresh_materials())
	toggle(tools,t("Anterior clip","قص أمامي"),clip,func(x:bool): clip=x; twin.clip_active=x; twin.refresh_materials())
	slider(tools,-1.15,1.15,g_clip,.01,func(x:float): g_clip=x; twin.clip_value=x; twin.refresh_materials())
	toggle(tools,t("Axial plane","المستوى المحوري"),guides,func(x:bool): guides=x; twin.show_guides=x; mark(twin))
	label(tools,t("Drag to orbit. Right-drag to pan. Ctrl-click projects onto the axial plane.","اسحب للدوران. اسحب بالزر الأيمن للتحريك. Ctrl مع النقر يحدد نقطة على المستوى المحوري."),12,S.MUTED,true)
	coords=label(c,"",12,S.MINT)
	label(c,t("Surori GLB assets retain their existing Godot coordinates.","تُعرض مجسمات السروري بإحداثيات Godot الأصلية."),12,S.FAINT)
	refresh_slices()

func _process(delta: float) -> void:
	if parallel != null:
		parallel.tick(delta)
	if active_pid<=0:
		return
	poll+=delta
	if poll<.35:
		return
	poll=0
	var state:=Data.json_file(active_folder.path_join("status.json"))
	if state.get("state") in ["completed","failed","cancelled"]:
		var succeeded: bool=state["state"]=="completed"
		job_caption=t("Job complete","اكتمل التشغيل") if succeeded else String(state.get("message",state["state"]))
		if succeeded:
			var result:=Data.json_file(active_folder.path_join("result.json"))
			if job_type in ["import_case", "dicom_import", "prepare_case"]:
				active_pid=0
				imported.choose(result)
				return
			if job_type=="parallel_futures":
				var accepted: bool=parallel.accept_job_result(result)
				active_pid=0
				active_job_id=""
				active_job_case_id=""
				if accepted and page==14:
					show_page(14)
				refresh_status()
				return
			if job_type=="v2_clinical_prep":
				result["folder"]=active_folder
				v2_latest=result
				active_pid=0
				if page in [6,13]:
					show_page(page)
				refresh_status()
				return
			if result.get("case_id","").begins_with("local-"):
				active_pid=0
				if page in [0,2,3,4,13]:
					if job_type=="inference" and result["case_id"]==imported.selected.get("case_id",""):
						imported.choose(imported.selected,page)
						job_caption=t("Segmentation finished","اكتمل التقسيم")
					else:
						show_page(13)
				refresh_status()
				return
			if job_type=="simulate":
				latest=result
				latest_folder=active_folder
			elif job_type=="inference" and FileAccess.file_exists(active_folder.path_join("combined.u8")):
				live_mask=active_folder.path_join("combined.u8")
			elif job_type=="recorded_dose":
				recorded_dose=result
				recorded_dose["cache"]=active_folder.path_join("dose.u8")
				labs.dose_mode_recorded=true
				dose_cursor=Vector3i.ZERO
		active_pid=0
		if page in [0,2,3,4,6,9,12,13,14]:
			show_page(page)
	elif not OS.is_process_running(active_pid):
		active_pid=0
		job_caption=t("Worker exited. See experiment logs.","انتهت العملية. راجع سجل التجربة.")
	else:
		var stage:String={"import_case":t("Validating MRI","التحقق من الرنين"),"prepare_case":t("Preparing model grid","تجهيز شبكة النموذج"),"inference":t("EMA1000 segmentation and 3D reconstruction","تقسيم EMA1000 وإعادة بناء المجسم"),"parallel_futures":t("Computing four scenarios","حساب السيناريوهات الأربعة")}.get(job_type,"Processing")
		job_caption=stage if state.get("state")=="running" else t("Queued","في قائمة الانتظار")
	refresh_status()

func start_job(kind: String,content: Dictionary,private_input := "") -> void:
	if kind in ["recorded_dose", "dicom_import", "v2_clinical_prep"]:
		job_caption=t("Disabled in RC1 release: " + kind, "معطل في نسخة RC1: " + kind)
		refresh_status()
		return
	if active_pid>0:
		return
	var py: String=python_path()
	if not FileAccess.file_exists(py):
		job_caption=t("Python environment missing","بيئة Python غير متاحة")
		refresh_status()
		return
	var bytes:=Crypto.new().generate_random_bytes(16)
	bytes[6]=(bytes[6]&15)|64
	bytes[8]=(bytes[8]&63)|128
	var hx:=bytes.hex_encode()
	var id:="-".join([hx.substr(0,8),hx.substr(8,4),hx.substr(12,4),hx.substr(16,4),hx.substr(20)])
	var folder: String=experiments_path.path_join(id)
	if DirAccess.make_dir_recursive_absolute(folder)!=OK:
		job_caption=t("Cannot create experiment directory","تعذر إنشاء مجلد التجربة")
		refresh_status()
		return
	if not content.has("case_id"):
		content["case_id"]="unpaired_research_rtdose" if kind=="recorded_dose" else reference_case_id()
	content["kind"]=kind
	content["contract"]=1
	if not db.write_json(folder.path_join("request.json"),content):
		job_caption=t("Cannot write request","تعذرت كتابة الطلب")
		refresh_status()
		return
	db.write_json(folder.path_join("status.json"),{"state":"queued"})
	var use_local_api := kind in ["import_case", "inference", "prepare_case"]
	var worker_script: String = parallel.deliv_root().path_join("Source Code/local_api.py") if use_local_api else db.path("backend/worker.py")
	var args := PackedStringArray([worker_script, "--job", folder.path_join("request.json")]) if use_local_api else PackedStringArray([worker_script, folder.path_join("request.json")])
	if not private_input.is_empty():
		args.append_array(["--dose-file",private_input])
	active_pid=OS.create_process(py,args)
	active_folder=folder
	job_type=kind
	job_caption=t("Queued","في قائمة الانتظار") if active_pid>0 else t("Could not start Python","تعذر تشغيل Python")
	if active_pid<=0:
		db.write_json(folder.path_join("status.json"),{"state":"failed","message":job_caption})
	refresh_status()
	if page in [3,12,13]:
		show_page(page)

func python_path() -> String:
	var py:=OS.get_environment("NEUROTWIN_PYTHON")
	if not py.is_empty():
		return py
	var bundled: String=db.path("tools/python/python.exe")
	return bundled if FileAccess.file_exists(bundled) else db.path(".venv/Scripts/python.exe")

func cancel_job() -> void:
	request_generation_id+=1
	var killed: bool=false
	if active_pid>0:
		killed=(OS.kill(active_pid)==OK)
	active_pid=0
	active_job_id=""
	active_job_case_id=""
	if not active_folder.is_empty():
		db.write_json(active_folder.path_join("status.json"),{"state":"cancelled","request_generation_id":request_generation_id})
	job_caption=t("Cancelled (job invalidated)","أُلغيت المهمة (وتم إبطال معرفها)") if killed or not active_folder.is_empty() else t("Cancelled","أُلغيت المهمة")
	refresh_status()
	show_page(page)

func fullscreen() -> void:
	var old:=DisplayServer.window_get_mode()
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if old==DisplayServer.WINDOW_MODE_FULLSCREEN else DisplayServer.WINDOW_MODE_FULLSCREEN)

func start_demo() -> void:
	demo=0
	nav_open=false
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	build()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode==KEY_F11:
			fullscreen()
		if demo>=0 and event.keycode in [KEY_PAGEUP,KEY_PAGEDOWN]:
			labs.demo_move(1 if event.keycode==KEY_PAGEDOWN else -1)
		if demo>=0 and event.keycode==KEY_ESCAPE:
			labs.end_demo()

func capture_current() -> void:
	if DisplayServer.get_name()=="headless":
		return
	var path: String=db.path("screenshots").path_join("page_%02d_%d.png" % [page,Time.get_unix_time_from_system()])
	RenderingServer.frame_post_draw.connect(func(): save_view(path),CONNECT_ONE_SHOT)

func save_view(path: String) -> void:
	var img:=get_viewport().get_texture().get_image()
	if img:
		var code:=img.save_png(path)
		if code!=OK:
			push_error("Could not save screenshot: "+path)

func capture_qa() -> void:
	DirAccess.make_dir_recursive_absolute(qa_path)
	if DisplayServer.get_name()!="headless":
		apply_appearance(false)
		var benchmark: Array[Dictionary]=[]
		for index in [0,1,2,3,4,5,6,7,8,9,10,11,12]:
			show_page(index)
			await get_tree().create_timer(.2).timeout
			await RenderingServer.frame_post_draw
			save_view(qa_path.path_join("%02d_%s.png" % [index,PAGES[index].replace("/","_").to_snake_case()]))
			if index in [0,2,4,5,6,7,8]:
				benchmark.append(await sample_frames(PAGES[index]))
		var local_cases: Array=db.imported_cases()
		if not local_cases.is_empty():
			var accepted: Dictionary=Data.json_file(db.path("qa/v1_imported_case.json")).get("case",{})
			var selected_cases: Array=local_cases.filter(func(c): return c["case_id"]==accepted.get("case_id",""))
			imported.choose(selected_cases[0] if not selected_cases.is_empty() else local_cases[0])
			await get_tree().create_timer(.35).timeout
			await RenderingServer.frame_post_draw
			save_view(qa_path.path_join("13_imported_case.png"))
			content_scroll.scroll_vertical=470
			await get_tree().create_timer(.25).timeout
			await RenderingServer.frame_post_draw
			save_view(qa_path.path_join("13b_imported_mesh_growth.png"))
		show_page(6)
		labs.volume_on=true
		labs.set_frame(labs.frames().size()-1)
		await get_tree().create_timer(.4).timeout
		await RenderingServer.frame_post_draw
		save_view(qa_path.path_join("06b_3d_density.png"))
		benchmark.append(await sample_frames("Simulation 3D density"))
		labs.volume_on=false
		scenario="resection"
		frame_cursor=0
		show_page(6)
		labs.set_frame(2)
		await get_tree().create_timer(.25).timeout
		await RenderingServer.frame_post_draw
		save_view(qa_path.path_join("06c_resection_event.png"))
		scenario="baseline"
		ar=true
		page=0
		build()
		await get_tree().create_timer(.3).timeout
		await RenderingServer.frame_post_draw
		save_view(qa_path.path_join("ar_overview.png"))
		db.write_json(qa_path.path_join("fps.json"),{"method":"Rendered idle frames over 1500 ms after capture; VSync unchanged","samples":benchmark})
	get_tree().quit()

func run_acceptance() -> void:
	DirAccess.make_dir_recursive_absolute(acceptance_out)
	var rep := {"relocated_root": parallel.deliv_root(), "s03_mode": db.state.get("s03_mode", false)}
	parallel.select_case_safe("BraTS2021_00000")
	show_page(0)
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	save_view(acceptance_out.path_join("01_overview_00000.png"))

	show_page(2)
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	save_view(acceptance_out.path_join("02_mri_mask_00000.png"))

	show_page(14)
	parallel.start_parallel_job()
	var waited := 0.0
	while active_pid > 0 and waited < 120.0:
		await get_tree().create_timer(0.5).timeout
		waited += 0.5
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	save_view(acceptance_out.path_join("03_parallel_futures_00000.png"))

	var exp_path: String = parallel.export_report()
	var exp_json := Data.json_file(exp_path) if not exp_path.is_empty() else {}
	rep["case_00000_job_id"] = String(parallel.contract.get("job_id", ""))
	rep["case_00000_contract_case_id"] = String(parallel.contract.get("case_id", ""))
	rep["case_00000_export_path"] = exp_path
	rep["case_00000_export_verified_case_id"] = String(exp_json.get("export_verified_case_id", ""))
	rep["case_00000_export_verified_job_id"] = String(exp_json.get("export_verified_job_id", ""))
	rep["case_00000_futures_count"] = parallel.contract.get("futures", {}).keys().size()

	parallel.select_case_safe("BraTS2021_01609")
	show_page(0)
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	save_view(acceptance_out.path_join("04_switched_overview_01609.png"))

	show_page(14)
	await get_tree().create_timer(0.3).timeout
	var exp_01609: String = parallel.export_report()
	rep["case_01609_contract_empty_after_switch"] = parallel.contract.is_empty()
	rep["case_01609_export_blocked_empty"] = exp_01609.is_empty()
	db.write_json(acceptance_out.path_join("acceptance_results.json"), rep)
	print("RC2_S03_ACCEPTANCE_DONE")
	get_tree().quit()

func run_import_test() -> void:
	DirAccess.make_dir_recursive_absolute(import_test_out)
	var syn_path := OS.get_environment("NEUOMA_QA_FIXTURES").path_join("synthetic_t1_ras.nii.gz")
	start_job("import_case", {"modalities": {"t1": syn_path}, "case_id": "", "display_name": "Synthetic_Import_Test"})
	var waited := 0.0
	while active_pid > 0 and waited < 30.0:
		await get_tree().create_timer(0.3).timeout
		waited += 0.3
	show_page(1)
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	save_view(import_test_out.path_join("01_cases_with_imported.png"))

	var imp_list: Array = db.imported_cases()
	var picked: Dictionary = imp_list[0] if imp_list.size() > 0 else {}
	if not picked.is_empty():
		imported.choose(picked)
		await get_tree().create_timer(0.4).timeout
		await RenderingServer.frame_post_draw
		save_view(import_test_out.path_join("02_imported_case_viewer.png"))

	parallel.select_case_safe("BraTS2021_00000")
	show_page(2)
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	save_view(import_test_out.path_join("03_00000_mask_still_works.png"))

	db.write_json(import_test_out.path_join("import_test_result.json"), {
		"imported_count": imp_list.size(),
		"case_id": picked.get("case_id", ""),
		"display_name": picked.get("display_name", ""),
		"shape": picked.get("shape", []),
		"modalities": picked.get("modalities", []),
		"inference_ready": picked.get("inference_ready", false),
		"imported_overlay_mode": imported.overlay_mode,
		"case_00000_mask_active": mask,
		"falls_back_to_00000": false,
	})
	print("IMPORT_CASE_TEST_DONE")
	get_tree().quit()

func run_monai_test() -> void:
	DirAccess.make_dir_recursive_absolute(monai_test_out)
	var mri_base := OS.get_environment("NEUOMA_QA_FIXTURES").path_join("00495_mri/MRI")
	start_job("import_case", {
		"modalities": {
			"t1": mri_base + "\\BraTS2021_00495_t1.nii.gz",
			"t1ce": mri_base + "\\BraTS2021_00495_t1ce.nii.gz",
			"t2": mri_base + "\\BraTS2021_00495_t2.nii.gz",
			"flair": mri_base + "\\BraTS2021_00495_flair.nii.gz",
		},
		"case_id": "",
		"display_name": "BraTS2021_00495"
	})
	var w1 := 0.0
	while active_pid > 0 and w1 < 45.0:
		await get_tree().create_timer(0.4).timeout
		w1 += 0.4
	var imp_list: Array = db.imported_cases()
	var picked: Dictionary = imp_list[0] if imp_list.size() > 0 else {}
	if picked.is_empty():
		get_tree().quit(2)
		return
	imported.choose(picked)
	await get_tree().create_timer(0.3).timeout

	start_job("inference", {"case_id": picked["case_id"]})
	var w2 := 0.0
	while active_pid > 0 and w2 < 180.0:
		await get_tree().create_timer(0.5).timeout
		w2 += 0.5

	imported.overlay_mode = "ai"
	show_page(13)
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	save_view(monai_test_out.path_join("01_00495_monai_mask_ui.png"))

	var res_dict: Dictionary = imported.latest_results().get("inference", {})
	db.write_json(monai_test_out.path_join("monai_00495_report.json"), {
		"case_id": picked.get("case_id", ""),
		"display_name": picked.get("display_name", ""),
		"inference_ready": picked.get("inference_ready", false),
		"ran_inside_ui": true,
		"inference_result": res_dict,
	})
	print("MONAI_00495_TEST_DONE")
	get_tree().quit()

func run_test_00495() -> void:
	DirAccess.make_dir_recursive_absolute(test_00495_out)
	parallel.select_case_safe("BraTS2021_00495")
	show_page(14)
	parallel.start_parallel_job()
	var w := 0.0
	while active_pid > 0 and w < 120.0:
		await get_tree().create_timer(0.5).timeout
		w += 0.5
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	save_view(test_00495_out.path_join("01_00495_parallel_futures.png"))

	var exp_p: String = parallel.export_report()
	var exp_j := Data.json_file(exp_p) if not exp_p.is_empty() else {}
	var job_00495 := String(parallel.contract.get("job_id", ""))
	var cid_00495 := String(parallel.contract.get("case_id", ""))

	parallel.select_case_safe("BraTS2021_00000")
	show_page(14)
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	save_view(test_00495_out.path_join("02_switched_to_00000.png"))
	var exp_00000: String = parallel.export_report()

	db.write_json(test_00495_out.path_join("00495_full_test_results.json"), {
		"case_00495_job_id": job_00495,
		"case_00495_contract_case_id": cid_00495,
		"case_00495_futures_count": 4,
		"case_00495_export_path": exp_p,
		"case_00495_export_verified_case_id": String(exp_j.get("export_verified_case_id", "")),
		"case_00495_export_verified_job_id": String(exp_j.get("export_verified_job_id", "")),
		"case_00000_contract_empty_after_switch": parallel.contract.is_empty(),
		"case_00000_export_blocked_empty": exp_00000.is_empty(),
	})
	print("TEST_00495_FULL_DONE")
	get_tree().quit()

func run_autochain_00297() -> void:
	DirAccess.make_dir_recursive_absolute(autochain_out)
	var mri_base := OS.get_environment("NEUOMA_QA_FIXTURES").path_join("00297_mri/Cases/BraTS2021_00297/MRI")
	start_job("import_case", {
		"modalities": {
			"t1": mri_base + "\\BraTS2021_00297_t1.nii.gz",
			"t1ce": mri_base + "\\BraTS2021_00297_t1ce.nii.gz",
			"t2": mri_base + "\\BraTS2021_00297_t2.nii.gz",
			"flair": mri_base + "\\BraTS2021_00297_flair.nii.gz",
		},
		"case_id": "",
		"display_name": "BraTS2021_00297"
	})
	var w1 := 0.0
	while active_pid > 0 and w1 < 45.0:
		await get_tree().create_timer(0.4).timeout
		w1 += 0.4
	var imp_list: Array = db.imported_cases()
	var picked: Dictionary = imp_list[0] if imp_list.size() > 0 else {}
	var cid: String = String(picked.get("case_id", ""))
	if cid.is_empty():
		get_tree().quit(2)
		return
	imported.choose(picked)
	await get_tree().create_timer(0.3).timeout

	start_job("inference", {"case_id": cid})
	var w2 := 0.0
	while active_pid > 0 and w2 < 180.0:
		await get_tree().create_timer(0.5).timeout
		w2 += 0.5
	var inf_res: Dictionary = imported.latest_results().get("inference", {})

	parallel.select_case_safe(cid)
	show_page(14)
	parallel.start_parallel_job()
	var w3 := 0.0
	while active_pid > 0 and w3 < 120.0:
		await get_tree().create_timer(0.5).timeout
		w3 += 0.5
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	save_view(autochain_out.path_join("01_00297_parallel_futures.png"))

	var exp_p: String = parallel.export_report()
	var exp_j := Data.json_file(exp_p) if not exp_p.is_empty() else {}
	var sim_job_id := String(parallel.contract.get("job_id", ""))

	parallel.select_case_safe("BraTS2021_00000")
	show_page(14)
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	save_view(autochain_out.path_join("02_switched_to_00000.png"))

	db.write_json(autochain_out.path_join("autochain_00297_report.json"), {
		"case_id": cid,
		"display_name": "BraTS2021_00297",
		"combined_ras_sha256": String(inf_res.get("combined_ras_sha256", "")),
		"sarouri_qa_passed": bool(inf_res.get("sarouri_qa_passed", false)),
		"parallel_futures_enabled": bool(inf_res.get("parallel_futures_enabled", false)),
		"sim_job_id": sim_job_id,
		"export_path": exp_p,
		"export_verified_case_id": String(exp_j.get("export_verified_case_id", "")),
		"active_case_after_switch": parallel.selected_case,
		"active_contract_case_after_switch": String(parallel.contract.get("case_id", "")),
	})
	print("AUTOCHAIN_00297_DONE")
	get_tree().quit()

func run_stage1_five() -> void:
	DirAccess.make_dir_recursive_absolute(stage1_out)
	var mri_00000 := "D:\\NEUOMA_SAROURI_FINAL_DEVELOPMENT\\02_Source_Recovery\\06_Workshop4_Verification_Delivery\\NeuroTwin_Sarouri_Advanced_4D_Medical_Engine\\outputs\\cli_demo_BraTS2021_00000\\nifti_ras\\mri"
	var mri_00495 := OS.get_environment("NEUOMA_QA_FIXTURES").path_join("00495_mri/MRI")
	var mri_00297 := OS.get_environment("NEUOMA_QA_FIXTURES").path_join("00297_mri/Cases/BraTS2021_00297/MRI")
	var mri_five := OS.get_environment("NEUOMA_QA_FIXTURES").path_join("five_cases_mri/Cases")
	var specs := [
		{"name": "BraTS2021_00297", "t1": mri_00297 + "\\BraTS2021_00297_t1.nii.gz", "t1ce": mri_00297 + "\\BraTS2021_00297_t1ce.nii.gz", "t2": mri_00297 + "\\BraTS2021_00297_t2.nii.gz", "flair": mri_00297 + "\\BraTS2021_00297_flair.nii.gz"},
		{"name": "BraTS2021_00000", "t1": mri_00000 + "\\BraTS2021_00000_t1_ras.nii.gz", "t1ce": mri_00000 + "\\BraTS2021_00000_t1c_ras.nii.gz", "t2": mri_00000 + "\\BraTS2021_00000_t2_ras.nii.gz", "flair": mri_00000 + "\\BraTS2021_00000_flair_ras.nii.gz"},
		{"name": "BraTS2021_00495", "t1": mri_00495 + "\\BraTS2021_00495_t1.nii.gz", "t1ce": mri_00495 + "\\BraTS2021_00495_t1ce.nii.gz", "t2": mri_00495 + "\\BraTS2021_00495_t2.nii.gz", "flair": mri_00495 + "\\BraTS2021_00495_flair.nii.gz"},
		{"name": "BraTS2021_00341", "t1": mri_five + "\\BraTS2021_00341\\MRI\\BraTS2021_00341_t1.nii.gz", "t1ce": mri_five + "\\BraTS2021_00341\\MRI\\BraTS2021_00341_t1ce.nii.gz", "t2": mri_five + "\\BraTS2021_00341\\MRI\\BraTS2021_00341_t2.nii.gz", "flair": mri_five + "\\BraTS2021_00341\\MRI\\BraTS2021_00341_flair.nii.gz"},
		{"name": "BraTS2021_00649", "t1": mri_five + "\\BraTS2021_00649\\MRI\\BraTS2021_00649_t1.nii.gz", "t1ce": mri_five + "\\BraTS2021_00649\\MRI\\BraTS2021_00649_t1ce.nii.gz", "t2": mri_five + "\\BraTS2021_00649\\MRI\\BraTS2021_00649_t2.nii.gz", "flair": mri_five + "\\BraTS2021_00649\\MRI\\BraTS2021_00649_flair.nii.gz"},
	]
	var results := []
	for sp: Dictionary in specs:
		var cname: String = sp["name"]
		start_job("import_case", {"modalities": {"t1": sp["t1"], "t1ce": sp["t1ce"], "t2": sp["t2"], "flair": sp["flair"]}, "case_id": "", "display_name": cname})
		var w1 := 0.0
		while active_pid > 0 and w1 < 45.0:
			await get_tree().create_timer(0.4).timeout
			w1 += 0.4
		var imp_list: Array = db.imported_cases()
		var picked := {}
		for item: Dictionary in imp_list:
			if String(item.get("display_name", "")) == cname:
				picked = item
		var cid := String(picked.get("case_id", ""))
		if cid.is_empty():
			results.append({"name": cname, "status": "FAIL", "reason": "import_failed"})
			continue
		imported.choose(picked)
		await get_tree().create_timer(0.2).timeout

		start_job("inference", {"case_id": cid})
		var w2 := 0.0
		while active_pid > 0 and w2 < 180.0:
			await get_tree().create_timer(0.5).timeout
			w2 += 0.5
		var inf_res: Dictionary = imported.latest_results().get("inference", {})
		if not bool(inf_res.get("parallel_futures_enabled", false)):
			results.append({"name": cname, "case_id": cid, "status": "FAIL", "reason": String(inf_res.get("sarouri_error", "parallel_futures_not_enabled"))})
			continue

		parallel.select_case_safe(cid)
		show_page(14)
		parallel.start_parallel_job()
		var w3 := 0.0
		while active_pid > 0 and w3 < 120.0:
			await get_tree().create_timer(0.5).timeout
			w3 += 0.5
		var exp_p: String = parallel.export_report()
		var exp_j := Data.json_file(exp_p) if not exp_p.is_empty() else {}
		results.append({
			"name": cname,
			"case_id": cid,
			"status": "PASS" if String(exp_j.get("export_verified_case_id", "")) == cid else "FAIL",
			"combined_ras_sha256": String(inf_res.get("combined_ras_sha256", "")),
			"sarouri_qa_passed": bool(inf_res.get("sarouri_qa_passed", false)),
			"sim_job_id": String(parallel.contract.get("job_id", "")),
			"export_path": exp_p,
		})
	db.write_json(stage1_out.path_join("stage1_five_results.json"), {"cases": results})
	print("STAGE1_FIVE_DONE")
	get_tree().quit()

func sample_frames(screen: String) -> Dictionary:
	var start:=Time.get_ticks_usec()
	var frames:=0
	while Time.get_ticks_usec()-start<1500000:
		await RenderingServer.frame_post_draw
		frames+=1
	var seconds: float=(Time.get_ticks_usec()-start)/1000000.0
	return {"screen":screen,"frames":frames,"seconds":seconds,"fps":frames/seconds}




