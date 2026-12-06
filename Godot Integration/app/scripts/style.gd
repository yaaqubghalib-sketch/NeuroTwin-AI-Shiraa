extends RefCounted

const BACK := Color("191615")
const PANEL := Color("25201f")
const DEEP := Color("1c1817")
const RAISED := Color("392b27")
const BORDER := Color("4b3c37")
const TEXT := Color("f7eee9")
const MUTED := Color("d7c1b7")
const FAINT := Color("b89f95")
const ACCENT := Color("f3bca4")
const CYAN := Color("45d9ec")
const MINT := Color("5ce0bd")
const WT := Color("f6bd68")
const TC := Color("f38b7b")
const ET := Color("f25d8c")
const PURPLE := Color("af92ff")

const LIGHT_SURFACES := {
	BACK: Color("f1ebe3"), PANEL: Color("fffcf7"), DEEP: Color("f5eee7"),
	RAISED: Color("f2e3d8"), BORDER: Color("e0d0c3"),
}
const LIGHT_INK := {
	TEXT: Color("30231e"), MUTED: Color("635249"), FAINT: Color("715e54"),
	ACCENT: Color("83442e"), CYAN: Color("006d81"), MINT: Color("08674f"),
	WT: Color("8d5300"), TC: Color("a13835"), ET: Color("ae275a"), PURPLE: Color("6244a8"),
}
const LABEL_STYLES := {
	MUTED: "NeuroMutedLabel", FAINT: "NeuroFaintLabel", ACCENT: "NeuroAccentLabel",
	CYAN: "NeuroCyanLabel", MINT: "NeuroMintLabel", WT: "NeuroAmberLabel",
	TC: "NeuroCoralLabel", ET: "NeuroRoseLabel", PURPLE: "NeuroPurpleLabel",
}

static func surface(color: Color, light: bool) -> Color:
	return LIGHT_SURFACES.get(color,color) if light else color

static func ink(color: Color, light: bool) -> Color:
	return LIGHT_INK.get(color,color) if light else color

static func is_light(control: Control) -> bool:
	return control.get_theme_constant("light_mode","NeuroPalette")==1

static func tint_label(label: Label, color: Color) -> void:
	if LABEL_STYLES.has(color):
		label.theme_type_variation=LABEL_STYLES[color]
	elif color!=TEXT:
		label.add_theme_color_override("font_color",color)

static func panel_style(color: Color, pad: int) -> StringName:
	return StringName(("NeuroInsetPanel" if color==DEEP else "NeuroPanel")+str(pad))

static func box(color: Color, border := BORDER, radius := 12, pad := 0) -> StyleBoxFlat:
	var out := StyleBoxFlat.new()
	out.bg_color=color
	out.border_color=border
	out.set_border_width_all(1)
	out.set_corner_radius_all(radius)
	for side in [SIDE_LEFT,SIDE_TOP,SIDE_RIGHT,SIDE_BOTTOM]:
		out.set_content_margin(side,pad)
	return out

static func flat(color: Color, radius: int, horizontal: float, vertical: float) -> StyleBoxFlat:
	var out := box(color,Color.TRANSPARENT,radius)
	out.set_border_width_all(0)
	out.set_content_margin(SIDE_LEFT,horizontal)
	out.set_content_margin(SIDE_RIGHT,horizontal)
	out.set_content_margin(SIDE_TOP,vertical)
	out.set_content_margin(SIDE_BOTTOM,vertical)
	return out

static func make_theme(light := false) -> Theme:
	var theme := Theme.new()
	var font := SystemFont.new()
	font.font_names=PackedStringArray(["Segoe UI Variable","Segoe UI","Tahoma"])
	theme.default_font=font
	theme.default_font_size=14
	theme.set_constant("light_mode","NeuroPalette",int(light))
	theme.set_color("font_color","Label",ink(TEXT,light))
	for color: Color in LABEL_STYLES:
		var variation: StringName=LABEL_STYLES[color]
		theme.set_type_variation(variation,"Label")
		theme.set_color("font_color",variation,ink(color,light))
	var heading := SystemFont.new()
	heading.font_names=font.font_names
	heading.font_weight=650
	theme.set_type_variation("NeuroHeading","Label")
	theme.set_font("font","NeuroHeading",heading)
	var numbers := SystemFont.new()
	numbers.font_names=PackedStringArray(["Bahnschrift","Segoe UI","Tahoma"])
	numbers.font_weight=600
	theme.set_font("font","NeuroNumeric",numbers)

	var border := surface(BORDER,light)
	var accent := ink(ACCENT,light)
	var tint := Color("efddce") if light else Color("51352a")
	var hover := Color("f4e7dc") if light else Color("392c27")
	var selected := Color("8d4932") if light else Color("f3bca4")
	var on_selected := Color("ffffff") if light else Color("3e231a")
	var focus := box(Color.TRANSPARENT,accent,8)
	focus.set_border_width_all(2)
	for type in ["Button","OptionButton","CheckButton","CheckBox"]:
		theme.set_color("font_color",type,ink(TEXT,light))
		theme.set_color("font_hover_color",type,accent)
		theme.set_color("font_focus_color",type,ink(TEXT,light))
		theme.set_color("font_pressed_color",type,accent)
		theme.set_color("font_hover_pressed_color",type,accent)
		theme.set_color("font_disabled_color",type,ink(FAINT,light))
		theme.set_stylebox("normal",type,box(surface(PANEL,light),border,8,6))
		theme.set_stylebox("hover",type,box(hover,border,8,6))
		theme.set_stylebox("pressed",type,box(tint,accent,8,6))
		theme.set_stylebox("hover_pressed",type,box(tint,accent,8,6))
		theme.set_stylebox("disabled",type,box(surface(DEEP,light),border,8,6))
		theme.set_stylebox("focus",type,focus)
	for state in ["normal","hover","pressed","disabled"]:
		theme.set_stylebox(state+"_mirrored","OptionButton",theme.get_stylebox(state,"OptionButton"))
	theme.set_type_variation("NeuroUtility","Button")
	theme.set_stylebox("normal","NeuroUtility",flat(Color.TRANSPARENT,8,8,4))
	theme.set_stylebox("hover","NeuroUtility",flat(hover,8,8,4))
	theme.set_type_variation("NeuroPrimary","Button")
	theme.set_stylebox("normal","NeuroPrimary",flat(selected,8,11,5))
	theme.set_stylebox("hover","NeuroPrimary",flat(selected.lerp(hover,.14),8,11,5))
	theme.set_color("font_color","NeuroPrimary",on_selected)
	theme.set_color("font_hover_color","NeuroPrimary",on_selected)
	theme.set_color("font_focus_color","NeuroPrimary",on_selected)

	for spec in [
		["NeuroShell",PANEL,12,9],
		["NeuroPageTitle",RAISED,12,12],["NeuroFooter",DEEP,8,5],
		["NeuroMetric",PANEL,11,10],
	]:
		theme.set_type_variation(spec[0],"PanelContainer")
		theme.set_stylebox("panel",spec[0],box(surface(spec[1],light),border,spec[2],spec[3]))
	theme.set_stylebox("panel","PanelContainer",box(surface(PANEL,light),border))
	theme.set_stylebox("panel","NeuroViewport",box(surface(DEEP,light),border,10))
	theme.set_type_variation("NeuroBrand","Label")
	theme.set_color("font_color","NeuroBrand",on_selected)
	theme.set_stylebox("normal","NeuroBrand",flat(selected,10,10,4))
	theme.set_type_variation("NeuroBadge",LABEL_STYLES[ACCENT])
	theme.set_stylebox("normal","NeuroBadge",flat(tint,7,9,4))
	theme.set_type_variation("NeuroOrientation",LABEL_STYLES[MINT])
	theme.set_stylebox("normal","NeuroOrientation",flat(surface(RAISED,light),7,8,4))

	theme.set_stylebox("normal","LineEdit",box(surface(DEEP,light),border,8,7))
	theme.set_stylebox("read_only","LineEdit",box(surface(DEEP,light),border,8,7))
	theme.set_stylebox("focus","LineEdit",focus)
	theme.set_color("font_color","LineEdit",ink(TEXT,light))
	theme.set_color("font_uneditable_color","LineEdit",ink(MUTED,light))
	theme.set_color("font_placeholder_color","LineEdit",ink(MUTED,light))
	theme.set_color("caret_color","LineEdit",accent)
	theme.set_color("selection_color","LineEdit",tint)
	theme.set_color("font_selected_color","LineEdit",ink(TEXT,light))
	theme.set_stylebox("panel","PopupMenu",box(surface(PANEL,light),border,8,6))
	theme.set_stylebox("hover","PopupMenu",flat(tint,6,6,4))
	theme.set_color("font_color","PopupMenu",ink(TEXT,light))
	theme.set_color("font_hover_color","PopupMenu",accent)
	theme.set_stylebox("panel","TooltipPanel",box(surface(RAISED,light),border,6,7))
	theme.set_color("font_color","TooltipLabel",ink(TEXT,light))

	var track := Color("e7d8cb") if light else Color("493933")
	theme.set_stylebox("slider","HSlider",flat(track,3,2,2))
	theme.set_stylebox("grabber_area","HSlider",flat(accent,3,2,2))
	theme.set_stylebox("grabber_area_highlight","HSlider",flat(accent,3,2,2))
	for type in ["VScrollBar","HScrollBar"]:
		theme.set_stylebox("scroll",type,flat(Color.TRANSPARENT,4,3,3))
		theme.set_stylebox("grabber",type,flat(track,4,3,3))
		theme.set_stylebox("grabber_highlight",type,flat(accent,4,3,3))
		theme.set_stylebox("grabber_pressed",type,flat(accent,4,3,3))
	var defaults := ThemeDB.get_default_theme()
	for entry in [
		["Window","close",MUTED],["Window","close_pressed",TEXT],
		["OptionButton","arrow",MUTED],["HSlider","grabber",ACCENT],
		["HSlider","grabber_highlight",TEXT],["HSlider","grabber_disabled",FAINT],
		["CheckButton","checked",ACCENT],["CheckButton","unchecked",FAINT],
		["CheckButton","checked_mirrored",ACCENT],["CheckButton","unchecked_mirrored",FAINT],
		["CheckBox","checked",ACCENT],["CheckBox","unchecked",FAINT],
	]:
		if defaults.has_icon(entry[1],entry[0]):
			theme.set_icon(entry[1],entry[0],tinted_icon(defaults.get_icon(entry[1],entry[0]),ink(entry[2],light)))
	for dialog in ["AcceptDialog","FileDialog"]:
		theme.set_stylebox("panel",dialog,box(surface(PANEL,light),border,9,10))
	for style in ["embedded_border","embedded_unfocused_border"]:
		var frame := defaults.get_stylebox(style,"Window").duplicate() as StyleBoxFlat
		frame.bg_color=surface(PANEL,light)
		frame.border_color=border
		theme.set_stylebox(style,"Window",frame)
	theme.set_color("title_color","Window",ink(TEXT,light))
	for spec in [["NeuroShell",PANEL],["NeuroPageTitle",PANEL],["NeuroFooter",DEEP],["NeuroMetric",PANEL]]:
		theme.set_stylebox("panel",spec[0],box(surface(spec[1],light),border,6,9))
	theme.set_type_variation("NeuroTopTab","Button")
	theme.set_stylebox("normal","NeuroTopTab",flat(Color.TRANSPARENT,4,15,5))
	theme.set_stylebox("hover","NeuroTopTab",flat(hover,4,15,5))
	var active := flat(hover,4,15,5)
	active.border_color=accent
	active.set_border_width(SIDE_BOTTOM,2)
	theme.set_stylebox("pressed","NeuroTopTab",active)
	theme.set_stylebox("hover_pressed","NeuroTopTab",active)
	theme.set_color("font_pressed_color","NeuroTopTab",accent)
	theme.set_color("font_hover_pressed_color","NeuroTopTab",accent)
	theme.set_type_variation("NeuroGroup","OptionButton")
	theme.set_stylebox("normal","NeuroGroup",flat(Color.TRANSPARENT,4,12,5))
	theme.set_stylebox("normal_mirrored","NeuroGroup",theme.get_stylebox("normal","NeuroGroup"))
	theme.set_stylebox("hover","NeuroGroup",flat(hover,4,12,5))
	theme.set_stylebox("hover_mirrored","NeuroGroup",theme.get_stylebox("hover","NeuroGroup"))
	theme.set_type_variation("NeuroGroupActive","NeuroGroup")
	var group_active:=flat(hover,4,12,5)
	group_active.border_color=accent
	group_active.set_border_width(SIDE_BOTTOM,2)
	for state in ["normal","hover","pressed","hover_pressed"]:
		theme.set_stylebox(state,"NeuroGroupActive",group_active)
		theme.set_stylebox(state+"_mirrored","NeuroGroupActive",group_active)
	for property in ["font_color","font_hover_color","font_pressed_color","font_hover_pressed_color","font_focus_color"]:
		theme.set_color(property,"NeuroGroupActive",accent)
	return theme

static func ensure_panel_style(target: Theme, color: Color, pad: int, light: bool) -> void:
	var variation := panel_style(color,pad)
	if not target.has_stylebox("panel",variation):
		target.set_type_variation(variation,"PanelContainer")
		target.set_stylebox("panel",variation,box(surface(color,light),surface(BORDER,light),12,pad))

static func tinted_icon(source: Texture2D, color: Color) -> ImageTexture:
	var icon := source.get_image()
	icon.convert(Image.FORMAT_RGBA8)
	for y in icon.get_height():
		for x in icon.get_width():
			icon.set_pixel(x,y,Color(color,icon.get_pixel(x,y).a))
	return ImageTexture.create_from_image(icon)
