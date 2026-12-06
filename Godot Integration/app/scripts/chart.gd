extends Control

const S = preload("res://scripts/style.gd")
var series: Array = []
var x_label := ""
var y_label := ""
var hover := Vector2(-1,-1)
var base_zero := true
var limit_y := 0.0
var xmin := 0.0
var xmax := 1.0
var ymax := 1.0
var plot := Rect2()
var marker := -1.0
var events: Array = []

func _ready() -> void:
	mouse_exited.connect(func(): hover=Vector2(-1,-1); queue_redraw())

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		hover=event.position
		queue_redraw()

func xy(point: Vector2) -> Vector2:
	return plot.position+Vector2(inverse_lerp(xmin,xmax,point.x)*plot.size.x,(1.0-point.y/ymax)*plot.size.y)

func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		queue_redraw()

func _draw() -> void:
	var light := S.is_light(self)
	var border := S.surface(S.BORDER, light)
	var faint := S.ink(S.FAINT, light)
	var muted := S.ink(S.MUTED, light)
	var font := get_theme_default_font()
	plot=Rect2(51,28,maxf(5,size.x-70),maxf(5,size.y-61))
	draw_style_box(get_theme_stylebox("panel","NeuroViewport"),Rect2(Vector2.ZERO,size))
	xmin=INF if not base_zero else 0.0
	xmax=-INF
	ymax=limit_y
	for trace: Dictionary in series:
		for p: Vector2 in trace["points"]:
			xmin=minf(xmin,p.x)
			xmax=maxf(xmax,p.x)
			ymax=maxf(ymax,p.y)
	if xmin==INF:
		xmin=0.0
	if xmax<=xmin:
		xmax=xmin+1.0
	ymax=maxf(ymax,0.00001)
	for i in 5:
		var f := float(i)/4
		var x := plot.position.x+plot.size.x*f
		var y := plot.end.y-plot.size.y*f
		draw_line(Vector2(x,plot.position.y),Vector2(x,plot.end.y),border)
		draw_line(Vector2(plot.position.x,y),Vector2(plot.end.x,y),border)
		draw_string(font,Vector2(7,y+4),"%.2f" % (ymax*f),HORIZONTAL_ALIGNMENT_LEFT,-1,10,faint)
		draw_string(font,Vector2(x-6,plot.end.y+14),"%.2f" % lerpf(xmin,xmax,f),HORIZONTAL_ALIGNMENT_LEFT,-1,10,faint)
	draw_string(font,Vector2(11,17),y_label,HORIZONTAL_ALIGNMENT_LEFT,-1,12,muted)
	draw_string(font,Vector2(plot.end.x-84,size.y-7),x_label,HORIZONTAL_ALIGNMENT_LEFT,-1,11,muted)
	var ev_idx := 0
	for event: Dictionary in events:
		var event_time: float=event["time"]
		if event_time>=xmin and event_time<=xmax:
			var position:=xy(Vector2(event_time,0))
			var ev_color: Color=S.ink(event["color"],light)
			draw_dashed_line(position,Vector2(position.x,plot.position.y),Color(ev_color,.72),1.5,4)
			draw_circle(Vector2(position.x,plot.position.y+3),3.0,ev_color)
			var ev_label := String(event.get("label",""))
			if not ev_label.is_empty():
				draw_string(font,Vector2(position.x+5,plot.position.y+12+float(ev_idx*12)),ev_label,HORIZONTAL_ALIGNMENT_LEFT,-1,10,ev_color)
				ev_idx += 1
	if marker>=xmin and marker<=xmax:
		var pos := xy(Vector2(marker,0))
		draw_dashed_line(pos,Vector2(pos.x,plot.position.y),S.ink(S.WT,light),1,5)
	var legend_x := maxf(15,size.x-120)
	for trace: Dictionary in series:
		var points := PackedVector2Array()
		var color := S.ink(trace["color"],light)
		for p: Vector2 in trace["points"]:
			points.append(xy(p))
		if points.size()>1:
			draw_polyline(points,color,2.5,true)
		draw_string(font,Vector2(legend_x,17),str(trace.get("name","")),HORIZONTAL_ALIGNMENT_LEFT,-1,11,color)
		legend_x -= 111.0
	if plot.has_point(hover) and not series.is_empty():
		var nearest := Vector2.ZERO
		var delta := INF
		for point: Vector2 in series[0]["points"]:
			var d := absf(xy(point).x-hover.x)
			if d<delta:
				delta=d
				nearest=point
		var probe := xy(nearest)
		draw_dashed_line(Vector2(probe.x,plot.position.y),Vector2(probe.x,plot.end.y),muted,1,4)
		draw_circle(probe,4,S.ink(S.CYAN,light))
		draw_string(font,Vector2(clampf(probe.x+5,52,size.x-90),clampf(probe.y-9,24,size.y-32)),"%.4f  |  %.4f" % [nearest.x,nearest.y],HORIZONTAL_ALIGNMENT_LEFT,-1,12,S.ink(S.TEXT,light))

