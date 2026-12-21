extends RefCounted

## Look shared by the boss health bars: the same parchment panels, brown outlines
## and rounded corners as the pause menu and settings, with a red fill like the
## player's heart bar and a gold trail that drains behind it.

const PANEL_BG := Color(0.93, 0.85, 0.66, 1.0)
const BORDER := Color(0.42, 0.28, 0.14, 1.0)
const GROOVE_BG := Color(0.8, 0.68, 0.46, 1.0)
const FILL := Color(0.86, 0.24, 0.28, 1.0)
const TEXT := Color(0.32, 0.2, 0.08, 1.0)

static func panel_style() -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = PANEL_BG
	s.border_color = BORDER
	s.set_border_width_all(4)
	s.set_corner_radius_all(14)
	s.shadow_color = Color(0, 0, 0, 0.35)
	s.shadow_size = 6
	return s

## The recessed track the fill slides in.
static func groove() -> Panel:
	var s := StyleBoxFlat.new()
	s.bg_color = GROOVE_BG
	s.border_color = BORDER
	s.set_border_width_all(3)
	s.set_corner_radius_all(10)
	return _panel(s)

## A rounded fill or trail bar. Recolour it with set_color().
static func bar(color: Color) -> Panel:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.set_corner_radius_all(7)
	return _panel(s)

static func set_color(target: Panel, color: Color) -> void:
	if target == null or not is_instance_valid(target):
		return
	var s := target.get_theme_stylebox("panel") as StyleBoxFlat
	if s != null:
		s.bg_color = color

static func _panel(s: StyleBoxFlat) -> Panel:
	var p := Panel.new()
	p.add_theme_stylebox_override("panel", s)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p
