extends SubViewportContainer

signal camera_moved(view: Vector3, target: Vector3)
signal world_picked(world: Vector3)

const S = preload("res://scripts/style.gd")
const SHADER = preload("res://shaders/anatomy.gdshader")
const REGION_SHADER = preload("res://shaders/region.gdshader")
var view := Vector3(.58,.23,3.45)
var target := Vector3(0,.02,0)
var view_camera: Camera3D
var view_environment: Environment
var grid_material: StandardMaterial3D
var anatomy: Node3D
var scene_root: Node3D
var cross: MeshInstance3D
var plane: MeshInstance3D
var grid: Node3D
var actual := {}
var opacity := .30
var clip_active := false
var clip_value := 0.0
var show_guides := false
var show_grid := true
var cube: Label
var empty: Label
var orientation := true
static var glb_cache: Dictionary = {}

func _ready() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	var vp := SubViewport.new()
	vp.own_world_3d=true
	vp.render_target_update_mode=SubViewport.UPDATE_WHEN_VISIBLE
	vp.msaa_3d=Viewport.MSAA_2X
	add_child(vp)
	scene_root=Node3D.new()
	vp.add_child(scene_root)
	var environment_holder := WorldEnvironment.new()
	view_environment=Environment.new()
	view_environment.background_mode=Environment.BG_COLOR
	view_environment.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	view_environment.ambient_light_color=Color("c0def9")
	view_environment.ambient_light_energy=.61
	environment_holder.environment=view_environment
	scene_root.add_child(environment_holder)
	for rig in [[Vector3(-39,-35,0),Color("ddf5ff"),1.22],[Vector3(-18,145,12),Color("63baff"),.65],[Vector3(30,38,-15),Color("63e4c9"),.28]]:
		var light := DirectionalLight3D.new()
		light.rotation_degrees=rig[0]
		light.light_color=rig[1]
		light.light_energy=rig[2]
		scene_root.add_child(light)
	anatomy=Node3D.new()
	scene_root.add_child(anatomy)
	grid=Node3D.new()
	scene_root.add_child(grid)
	draw_grid()
	var dot_mesh := SphereMesh.new()
	dot_mesh.radius=.022
	dot_mesh.height=.044
	cross=MeshInstance3D.new()
	cross.mesh=dot_mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color=S.CYAN
	cross.material_override=mat
	scene_root.add_child(cross)
	cross.hide()
	plane=MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size=Vector2(2.3,2.2)
	plane.mesh=pm
	var pmaterial := StandardMaterial3D.new()
	pmaterial.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	pmaterial.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
	pmaterial.cull_mode=BaseMaterial3D.CULL_DISABLED
	pmaterial.albedo_color=Color(S.CYAN,.11)
	plane.material_override=pmaterial
	scene_root.add_child(plane)
	plane.hide()
	view_camera=Camera3D.new()
	view_camera.fov=34
	view_camera.near=.04
	scene_root.add_child(view_camera)
	view_camera.make_current()
	cube=Label.new()
	cube.mouse_filter=Control.MOUSE_FILTER_IGNORE
	cube.theme_type_variation="NeuroOrientation"
	add_child(cube)
	cube.position=Vector2(12,12)
	empty=Label.new()
	empty.text="3D assets unavailable"
	empty.mouse_filter=Control.MOUSE_FILTER_IGNORE
	S.tint_label(empty,S.MUTED)
	add_child(empty)
	empty.position=Vector2(16,55)
	set_light_appearance(S.is_light(self))
	update_camera(false)

func set_light_appearance(light: bool) -> void:
	view_environment.background_color=Color("f5ebe3") if light else Color("211a18")
	grid_material.albedo_color=Color("cdb9aa") if light else Color("493730")

func draw_grid() -> void:
	var im := ImmediateMesh.new()
	grid_material=StandardMaterial3D.new()
	grid_material.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	im.surface_begin(Mesh.PRIMITIVE_LINES,grid_material)
	for i in range(-8,9):
		var d := i*.18
		im.surface_add_vertex(Vector3(d,-.94,-1.44))
		im.surface_add_vertex(Vector3(d,-.94,1.44))
		im.surface_add_vertex(Vector3(-1.44,-.94,d))
		im.surface_add_vertex(Vector3(1.44,-.94,d))
	im.surface_end()
	var instance := MeshInstance3D.new()
	instance.mesh=im
	grid.add_child(instance)

func material(tint: Color, shell: bool) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader=SHADER if shell else REGION_SHADER
	mat.set_shader_parameter("tint",Color(tint,opacity if shell else 1.0))
	if shell:
		mat.set_shader_parameter("rim",.42)
	mat.set_shader_parameter("clip_enabled",clip_active)
	mat.set_shader_parameter("clip_plane",Vector4(0,0,-1,clip_value))
	return mat

func style_mesh(node: Node, tint: Color, shell: bool, combined: bool) -> void:
	if node is MeshInstance3D:
		var id := String(node.name).to_lower()
		if combined:
			shell="shell" in id or "brain" in id
			if shell:
				tint=Color("62b7da")
			elif "residual" in id:
				tint=S.PURPLE
			elif "active" in id:
				tint=S.WT
			elif "_wt" in id or "whole" in id:
				tint=S.WT
			elif "_tc" in id or "core" in id:
				tint=S.TC
			elif "_et" in id or "enhanc" in id:
				tint=S.ET
			elif "_rc" in id or "cavity" in id:
				tint=S.MINT
			else:
				tint=S.CYAN
		node.material_override=material(tint,shell)
		node.set_meta("shell",shell)
		node.set_meta("tint",tint)
	for child in node.get_children():
		style_mesh(child,tint,shell,combined)

func load_glb(filename: String) -> Node3D:
	if filename.is_empty() or not FileAccess.file_exists(filename):
		return null
	if glb_cache.has(filename):
		return glb_cache[filename].instantiate() as Node3D
	var doc := GLTFDocument.new()
	var gltf := GLTFState.new()
	var err := doc.append_from_file(filename,gltf)
	if err != OK:
		push_warning("Could not read GLB: "+filename)
		return null
	var instance := doc.generate_scene(gltf) as Node3D
	if instance:
		var packed := PackedScene.new()
		if packed.pack(instance)==OK:
			if glb_cache.size()>=18:
				glb_cache.erase(glb_cache.keys()[0])
			glb_cache[filename]=packed
	return instance

func layer(id: String, filename: String, tint: Color, shown := true, shell := false, combined := false) -> bool:
	if actual.has(id):
		var previous: Node3D=actual[id]
		if previous.get_meta("path","")==filename:
			previous.visible=shown
			return true
		actual.erase(id)
		previous.queue_free()
	var obj := load_glb(filename)
	if not obj:
		empty.visible=actual.is_empty()
		return false
	obj.set_meta("path",filename)
	anatomy.add_child(obj)
	style_mesh(obj,tint,shell,combined)
	actual[id]=obj
	obj.visible=shown
	empty.visible=false
	return true

func clear_layer(id: String) -> void:
	if actual.has(id):
		var previous: Node3D=actual[id]
		actual.erase(id)
		previous.queue_free()
	empty.visible=actual.is_empty()

func parts(id: String, active: bool, residual: bool) -> void:
	if actual.has(id):
		for item in actual[id].find_children("*","MeshInstance3D",true,false):
			var name_lower := String(item.name).to_lower()
			if "active" in name_lower:
				item.visible=active
			if "residual" in name_lower:
				item.visible=residual

func refresh_materials() -> void:
	for node in anatomy.find_children("*","MeshInstance3D",true,false):
		node.material_override=material(node.get_meta("tint",S.CYAN),node.get_meta("shell",false))

func mark(p: Vector3i, center: Vector3) -> void:
	mark_ras(Vector3(p.x-239,p.y,p.z),center)

static func ras_to_world(ras: Vector3, center: Vector3) -> Vector3:
	var offset:=ras-center
	return Vector3(offset.x,offset.z,-offset.y)*.01

static func world_to_ras(world: Vector3, center: Vector3) -> Vector3:
	return Vector3(world.x,-world.z,world.y)*100+center

func mark_ras(ras: Vector3, center: Vector3) -> void:
	var pos := ras_to_world(ras,center)
	cross.position=pos
	plane.position=Vector3(0,pos.y,0)
	cross.visible=show_guides
	plane.visible=show_guides

func pose(value: Vector3, next_target: Vector3, notify := false) -> void:
	view=value
	target=next_target
	update_camera(notify)

func update_camera(notify := true) -> void:
	if not view_camera:
		return
	var look := Vector3(sin(view.x)*cos(view.y),sin(view.y),cos(view.x)*cos(view.y))
	view_camera.position=target+look*view.z
	view_camera.look_at(target,Vector3.UP)
	var axis := look.abs()
	var face := "R" if look.x>=0 else "L"
	if axis.y>=maxf(axis.x,axis.z):
		face="S" if look.y>=0 else "I"
	elif axis.z>=axis.x:
		face="P" if look.z>=0 else "A"
	cube.text="RAS   %s" % face
	cube.visible=orientation
	grid.visible=show_grid
	if notify:
		camera_moved.emit(view,target)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			view.x-=event.relative.x*.009
			view.y=clampf(view.y+event.relative.y*.009,-1.47,1.47)
			update_camera()
		elif event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			target-=view_camera.basis.x*event.relative.x*.0025*view.z
			target+=view_camera.basis.y*event.relative.y*.0025*view.z
			update_camera()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			view.z=clampf(view.z*(.9 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1.11),.9,10)
			update_camera()
			accept_event()
		elif event.button_index==MOUSE_BUTTON_LEFT and event.ctrl_pressed:
			if absf(view_camera.project_ray_normal(event.position).y)>.001:
				var ray := view_camera.project_ray_normal(event.position)
				var origin := view_camera.project_ray_origin(event.position)
				var dist := (cross.position.y-origin.y)/ray.y
				if dist>0:
					world_picked.emit(origin+ray*dist)
					accept_event()

func resection_sphere(ras: Vector3, center: Array, radius_mm: float) -> MeshInstance3D:
	var shifted:=ras-Vector3(center[0],center[1],center[2])
	var mesh:=SphereMesh.new()
	mesh.radius=radius_mm*.01
	mesh.height=2*mesh.radius
	var obj:=MeshInstance3D.new()
	obj.mesh=mesh
	obj.position=Vector3(shifted.x,shifted.z,-shifted.y)*.01
	obj.material_override=material(S.MINT,true)
	obj.visible=false
	scene_root.add_child(obj)
	return obj


func volume_view() -> MeshInstance3D:
	if has_meta("density_mesh"):
		return get_meta("density_mesh")
	var box:=BoxMesh.new()
	box.size=Vector3(.91,.91,1.14)
	var volume:=MeshInstance3D.new()
	volume.mesh=box
	volume.position=Vector3(-.1893299661,-.1049993029,-.4293237849)
	var mat:=ShaderMaterial.new()
	mat.shader=preload("res://shaders/density.gdshader")
	mat.set_shader_parameter("clipping",clip_active)
	mat.set_shader_parameter("clip_limit",clip_value)
	volume.material_override=mat
	volume.hide()
	scene_root.add_child(volume)
	set_meta("density_mesh",volume)
	return volume

func paint_volume(cache: PackedByteArray, threshold: float, strength: float, enabled: bool, asset_id: String) -> void:
	var view_mesh:=volume_view()
	if not enabled or cache.size()!=91*114*91:
		view_mesh.hide()
		return
	var mat: ShaderMaterial=view_mesh.material_override
	if view_mesh.get_meta("asset_id","")!=asset_id:
		var layers: Array[Image]=[]
		var stride:=91*114
		for k in 91:
			layers.append(Image.create_from_data(91,114,false,Image.FORMAT_R8,cache.slice(k*stride,(k+1)*stride)))
		var tex:=ImageTexture3D.new()
		if tex.create(Image.FORMAT_R8,91,114,91,false,layers)!=OK:
			view_mesh.hide()
			return
		mat.set_shader_parameter("field",tex)
		view_mesh.set_meta("asset_id",asset_id)
	mat.set_shader_parameter("threshold",threshold)
	mat.set_shader_parameter("strength",strength)
	view_mesh.show()


