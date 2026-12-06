extends Control

signal moved(axis: int, amount: int)
signal picked(voxel: Vector3i)

const S = preload("res://scripts/style.gd")
const PLANE := ["Sagittal","Coronal","Axial"]
const PLANE_AR := ["سهمي","إكليلي","محوري"]
const MARKS := [["P","A","S","I"],["L","R","S","I"],["L","R","A","P"]]
var axis := 2
var ar := false
var shape := Vector3i(240,240,155)
var cursor := Vector3i(100,153,70)
var texture: ImageTexture
var zoom := 1.0
var shift := Vector2.ZERO
var dragging := false
var unit := "mm"
var last_signature := ""
var measurement: Variant = null

func _ready() -> void:
	focus_mode = Control.FOCUS_CLICK
	clip_contents = true
	mouse_default_cursor_shape = Control.CURSOR_CROSS

func image_size() -> Vector2i:
	return Vector2i(shape.y,shape.z) if axis==0 else (Vector2i(shape.x,shape.z) if axis==1 else Vector2i(shape.x,shape.y))

func ijk(x: int, y: int) -> Vector3i:
	if axis == 0:
		return Vector3i(cursor.x,x,shape.z-1-y)
	if axis == 1:
		return Vector3i(x,cursor.y,shape.z-1-y)
	return Vector3i(x,shape.y-1-y,cursor.z)

func display_point(p: Vector3i) -> Vector2:
	if axis == 0:
		return Vector2(p.y,shape.z-1-p.z)
	if axis == 1:
		return Vector2(p.x,shape.z-1-p.z)
	return Vector2(p.x,shape.y-1-p.y)

func image_rect() -> Rect2:
	var dim := Vector2(image_size())
	var available := Vector2(maxf(1,size.x-35),maxf(1,size.y-52))
	var scale_factor := minf(available.x/dim.x,available.y/dim.y)*zoom
	var extent := dim*scale_factor
	return Rect2(Vector2(size.x/2,(size.y+12)/2)-extent/2+shift,extent)

func paint(scan: PackedByteArray, overlay: PackedByteArray, kind: String, width: float, level: float,
	threshold: float, density: PackedFloat32Array, signature: String) -> void:
	if signature == last_signature:
		queue_redraw()
		return
	last_signature = signature
	var dim := image_size()
	if scan.size() != shape.x*shape.y*shape.z:
		texture = null
		queue_redraw()
		return
	var bytes := PackedByteArray()
	bytes.resize(dim.x*dim.y*3)
	var mask := overlay.size() == scan.size()
	var crop := density.size()==91*114*91
	var inv_width := 1.0/maxf(width,.01)
	var line := shape.y*shape.z
	var palette := [Color.TRANSPARENT,S.TC,S.WT,Color.TRANSPARENT,S.ET]
	var errors := [Color.TRANSPARENT,S.PURPLE,S.MINT,S.CYAN]
	for y in dim.y:
		for x in dim.x:
			var p := ijk(x,y)
			var i := p.x*line+p.y*shape.z+p.z
			var gray := clampf((scan[i]/255.0-level)*inv_width+.5,0,1)
			var color := Color(gray,gray,gray)
			if kind == "dose":
				color = Color("0b1a30").lerp(S.PURPLE,gray).lerp(S.WT,gray*gray)
			elif mask and overlay[i]>0:
				var code := int(overlay[i])
				if kind.begins_with("entropy"):
					var h := code/255.0
					if h >= threshold:
						color = color.lerp(S.PURPLE.lerp(S.WT,h),.7*h+.1)
				elif kind.begins_with("error") or kind.begins_with("disagreement"):
					color = color.lerp(errors[code],.75)
				else:
					color = color.lerp(palette[code],.58)
			if crop and p.x>=54 and p.x<145 and p.y>=96 and p.y<210 and p.z>=25 and p.z<116:
				var d := density[((p.x-54)*114+p.y-96)*91+p.z-25]
				if kind=="signed_difference" and absf(d)>=threshold:
					color=color.lerp(S.PURPLE if d<0 else S.MINT,.35+.55*absf(d))
				elif d>=threshold:
					color = color.lerp(S.CYAN.lerp(S.WT,d*d),.32+.48*d)
			var j := (y*dim.x+x)*3
			bytes[j]=color.r8
			bytes[j+1]=color.g8
			bytes[j+2]=color.b8
	var img := Image.create_from_data(dim.x,dim.y,false,Image.FORMAT_RGB8,bytes)
	texture = ImageTexture.create_from_image(img)
	queue_redraw()

func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		queue_redraw()

func _draw() -> void:
	var light := S.is_light(self)
	draw_style_box(get_theme_stylebox("panel","NeuroViewport"),Rect2(Vector2.ZERO,size))
	var font := get_theme_default_font()
	draw_line(Vector2(9,28),Vector2(size.x-9,28),S.surface(S.BORDER,light))
	var title: String=PLANE_AR[axis] if ar else PLANE[axis]
	var count: String="%03d / %03d" % [cursor[axis]+1,shape[axis]]
	var title_width:=font.get_string_size(title,HORIZONTAL_ALIGNMENT_LEFT,-1,13).x
	var count_width:=font.get_string_size(count,HORIZONTAL_ALIGNMENT_LEFT,-1,11).x
	draw_string(font,Vector2(size.x-11-title_width if ar else 11,19),title,HORIZONTAL_ALIGNMENT_LEFT,-1,13,S.ink(S.TEXT,light))
	draw_string(font,Vector2(11 if ar else size.x-11-count_width,19),count,HORIZONTAL_ALIGNMENT_LEFT,-1,11,S.ink(S.MUTED,light))
	if not texture:
		draw_string(font,Vector2(11,size.y/2),"البيانات غير متاحة" if ar else "Data unavailable",HORIZONTAL_ALIGNMENT_LEFT,-1,13,S.ink(S.FAINT,light))
		return
	var rect := image_rect()
	draw_texture_rect(texture,rect,false)
	var dim := Vector2(image_size())
	var center := rect.position+(display_point(cursor)+Vector2(.5,.5))/dim*rect.size
	var sight := Color(S.CYAN,.60)
	draw_dashed_line(Vector2(rect.position.x,center.y),Vector2(rect.end.x,center.y),sight,1,5)
	draw_dashed_line(Vector2(center.x,rect.position.y),Vector2(center.x,rect.end.y),sight,1,5)
	draw_circle(center,2.5,S.CYAN,false,1)
	var mark: Array = MARKS[axis]
	for i in 4:
		var pos := [Vector2(5,center.y-4),Vector2(size.x-14,center.y-4),Vector2(size.x/2+5,35),Vector2(size.x/2+5,size.y-7)]
		draw_string(font,pos[i],mark[i],HORIZONTAL_ALIGNMENT_LEFT,-1,11,S.ink(S.MINT,light))
	if unit == "mm":
		var bar := 25*rect.size.x/dim.x
		var y := size.y-15
		if light and rect.end.y > y-15:
			draw_rect(Rect2(8,y-16,maxf(bar+8,36),19), S.surface(S.DEEP,true))
		draw_line(Vector2(12,y),Vector2(12+bar,y),S.ink(S.TEXT,light),2)
		draw_string(font,Vector2(12,y-5),"25 mm",HORIZONTAL_ALIGNMENT_LEFT,-1,10,S.ink(S.TEXT,light))
	if measurement is Vector3i and measurement[axis]==cursor[axis]:
		var origin := rect.position+(display_point(measurement)+Vector2(.5,.5))/dim*rect.size
		draw_line(origin,center,S.WT,2)
		draw_circle(origin,3,S.WT)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index==MOUSE_BUTTON_RIGHT:
			dragging=event.pressed
		if event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			var sign_value := 1 if event.button_index==MOUSE_BUTTON_WHEEL_UP else -1
			if event.ctrl_pressed:
				zoom=clampf(zoom*pow(1.12,sign_value),.5,4)
				queue_redraw()
			else:
				moved.emit(axis,sign_value)
			accept_event()
		elif event.pressed and event.button_index==MOUSE_BUTTON_LEFT:
			grab_focus()
			var rect := image_rect()
			if texture and rect.has_point(event.position):
				var px := Vector2i((event.position-rect.position)/rect.size*Vector2(image_size()))
				picked.emit(ijk(px.x,px.y))
	elif event is InputEventMouseMotion and dragging:
		shift+=event.relative
		queue_redraw()
	elif event is InputEventKey and event.pressed and event.keycode in [KEY_UP,KEY_DOWN,KEY_RIGHT,KEY_LEFT]:
		moved.emit(axis,1 if event.keycode in [KEY_UP,KEY_RIGHT] else -1)
		accept_event()

