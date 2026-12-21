extends Node2D
## A co-op partner's mole as seen on this screen.
##
## Purely visual: it has no body, takes no input and is never hit. Net feeds it
## the partner's latest state (see net.gd _send_state for the packet layout) and
## it mirrors the real mole's node layout - a scaled root carrying the sprite and
## the light - so the copied values land exactly as they do on the partner's own
## mole. Position is eased toward the latest packet so movement reads smoothly
## between updates.

const FONT_PATH := "res://Baby Doll.otf"
const PlayerOutline := preload("res://scripts/player_outline.gd")
const SMOOTHING := 16.0
## Further than this from the newest packet (a door, a respawn) and it jumps
## there instead of sliding across the level.
const SNAP_DISTANCE := 600.0
const NAMEPLATE_GAP := 24.0

var _sprite: AnimatedSprite2D = null
var _nameplate_holder: Node2D = null
var _nameplate: Label = null
var _target := Vector2.ZERO
var _has_state := false


func setup(frames: SpriteFrames, light_template: PointLight2D, display_name: String, tint: Color) -> void:
	z_index = 1
	visible = false
	if light_template != null:
		var light := light_template.duplicate() as PointLight2D
		add_child(light)
	_sprite = AnimatedSprite2D.new()
	_sprite.name = "AnimatedSprite2D"
	_sprite.sprite_frames = frames
	_sprite.light_mask = 2
	add_child(_sprite)
	_setup_outline()

	_nameplate_holder = Node2D.new()
	_nameplate_holder.z_index = 5
	add_child(_nameplate_holder)
	_nameplate = Label.new()
	_nameplate.add_theme_font_override("font", load(FONT_PATH) as Font)
	_nameplate.add_theme_font_size_override("font_size", 26)
	_nameplate.add_theme_color_override("font_outline_color", Color(0, 0, 0, 1))
	_nameplate.add_theme_constant_override("outline_size", 6)
	_nameplate.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_nameplate.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_nameplate.size = Vector2(320.0, 40.0)
	_nameplate.position = Vector2(-160.0, -40.0)
	_nameplate_holder.add_child(_nameplate)
	set_identity(display_name, tint)


## The same beige see-through outline the local mole wears (mole.gd
## _setup_outlines), so a partner stays readable behind terrain too.
func _setup_outline() -> void:
	var layer := CanvasLayer.new()
	layer.name = "OutlineLayer"
	layer.layer = 2
	layer.follow_viewport_enabled = true
	add_child(layer)
	PlayerOutline.new().attach(_sprite, layer)


func set_identity(display_name: String, tint: Color) -> void:
	_sprite.self_modulate = tint
	_nameplate.text = display_name
	_nameplate.add_theme_color_override("font_color", tint)


func apply_state(data: Array) -> void:
	if data.size() < 10:
		return
	_target = data[0]
	if not _has_state or global_position.distance_to(_target) > SNAP_DISTANCE:
		global_position = _target
	_has_state = true
	scale = data[1]
	var anim: StringName = data[2]
	if _sprite.sprite_frames != null and _sprite.sprite_frames.has_animation(anim):
		if _sprite.animation != anim:
			_sprite.animation = anim
		_sprite.frame = int(data[3])
	_sprite.flip_h = bool(data[4])
	_sprite.position = data[5]
	_sprite.scale = data[6]
	_sprite.rotation = float(data[7])
	if data[8] is Color:
		_sprite.modulate = data[8]
	else:
		_sprite.modulate.a = float(data[8])
	visible = bool(data[9])
	_place_nameplate()


## Keeps the name a constant on-screen size above the head, whatever the mole's
## own scale and current frame.
func _place_nameplate() -> void:
	var root_scale := Vector2(maxf(absf(scale.x), 0.001), maxf(absf(scale.y), 0.001))
	_nameplate_holder.scale = Vector2.ONE / root_scale
	var half_height := 150.0
	var frames := _sprite.sprite_frames
	if frames != null and frames.has_animation(_sprite.animation):
		var texture := frames.get_frame_texture(_sprite.animation, _sprite.frame)
		if texture != null:
			half_height = texture.get_height() * absf(_sprite.scale.y) * 0.5
	_nameplate_holder.position = Vector2(0.0, -half_height - NAMEPLATE_GAP / root_scale.y)


func _process(delta: float) -> void:
	if _has_state:
		global_position = global_position.lerp(_target, clampf(SMOOTHING * delta, 0.0, 1.0))
