extends Sprite2D

## A beige, slightly see-through outline of a Sprite2D / AnimatedSprite2D that is
## drawn above the whole world (but below the UI canvas layers), so the mole and
## its weapon stay readable behind terrain. It only draws the ring around the
## silhouette; the sprite itself is untouched.
##
## It lives on its own camera-following CanvasLayer rather than under the
## sprite: cave levels darken the world canvas with a CanvasModulate, which
## would otherwise dim the outline along with everything else.

const OUTLINE_SHADER := preload("res://shaders/player_outline.gdshader")
const OUTLINE_COLOR := Color(0.93, 0.85, 0.66, 0.7)
## Outline width on screen, in pixels. Converted to texels from the source scale.
const SCREEN_WIDTH := 3.0
## How far past the screen edge (in screen pixels) a sprite still counts as on
## screen, so big sprites and the glow never pop in at the border.
const OFFSCREEN_MARGIN := 600.0

## Tints computed from sprite art, keyed by texture, so each kind of thing only
## samples its pixels once.
static var _tints: Dictionary = {}

var _source: CanvasItem = null
var _color := OUTLINE_COLOR
## Set for enemies: the colour is read off the sprite on the first frame, once
## any tint the enemy applies in its own _ready (the ice goblin's) is in place.
var _match_source_color := false
var _pad := 0
var _thickness := 4.0
var _last_xform := Transform2D()
var _last_region := Rect2()
var _last_texture: Texture2D = null

## Puts this outline on `layer` and starts following `source`.
func attach(source: CanvasItem, layer: CanvasLayer) -> void:
	name = "Outline"
	_source = source
	layer.add_child(self)

## Outlines a sprite (an enemy, NPC, chest or dropped item) in a glowing
## version of its own colour. The layer is the owner's child, so the outline is
## freed along with it.
func attach_colored(owner_node: Node, visual: CanvasItem) -> void:
	if visual == null:
		free()
		return
	var layer := CanvasLayer.new()
	layer.name = "OutlineLayer"
	layer.layer = 2
	layer.follow_viewport_enabled = true
	owner_node.add_child(layer)
	_match_source_color = true
	attach(visual, layer)

func _ready() -> void:
	# Run after the mole and weapon have moved and animated this frame.
	process_priority = 100
	light_mask = 0
	region_enabled = true
	var shader_material := ShaderMaterial.new()
	shader_material.shader = OUTLINE_SHADER
	shader_material.set_shader_parameter("outline_color", _color)
	material = shader_material
	_update_thickness()

func _update_thickness() -> void:
	var s := absf(_source.global_scale.x) if _source != null else 1.0
	# Whole texels, so a swinging or squashing sprite keeps a steady width.
	var t := clampf(roundf(SCREEN_WIDTH / maxf(s, 0.05)), 1.0, 16.0)
	if absf(t - _thickness) < 0.01 and _pad > 0:
		return
	_thickness = t
	_pad = int(ceil(t * 4.2)) + 2
	(material as ShaderMaterial).set_shader_parameter("thickness", _thickness)

func _process(_delta: float) -> void:
	if _source == null or not is_instance_valid(_source):
		return
	var shown := _source.is_visible_in_tree() and _near_screen()
	if visible != shown:
		visible = shown
	if not shown:
		return
	# Sprite2D's setters redraw even when handed the value it already has, so
	# everything below is only written when it actually changed.
	var xform := _source.get_global_transform()
	if xform != _last_xform:
		_last_xform = xform
		global_transform = xform
	# Follow fades (a dying enemy, the mole flickering) on the sprite and its owner.
	var fade := _source.modulate.a * _source.self_modulate.a
	var owner_item := _source.get_parent() as CanvasItem
	if owner_item != null:
		fade *= owner_item.modulate.a
	if modulate.a != fade:
		modulate.a = fade
	_update_thickness()
	var src_texture: Texture2D = null
	var src_centered := true
	var src_offset := Vector2.ZERO
	var src_flip_h := false
	var src_flip_v := false
	var frame := Rect2()
	if _source is AnimatedSprite2D:
		var animated := _source as AnimatedSprite2D
		if animated.sprite_frames != null:
			src_texture = animated.sprite_frames.get_frame_texture(animated.animation, animated.frame)
		if src_texture != null:
			frame = Rect2(Vector2.ZERO, src_texture.get_size())
		src_centered = animated.centered
		src_offset = animated.offset
		src_flip_h = animated.flip_h
		src_flip_v = animated.flip_v
	elif _source is Sprite2D:
		var sprite := _source as Sprite2D
		src_texture = sprite.texture
		if src_texture != null:
			frame = sprite.region_rect if sprite.region_enabled else Rect2(Vector2.ZERO, src_texture.get_size())
			if sprite.hframes > 1 or sprite.vframes > 1:
				var cell := frame.size / Vector2(sprite.hframes, sprite.vframes)
				frame = Rect2(frame.position + Vector2(sprite.frame_coords) * cell, cell)
		src_centered = sprite.centered
		src_offset = sprite.offset
		src_flip_h = sprite.flip_h
		src_flip_v = sprite.flip_v
	# Draw straight from the sheet an atlas frame lives on, so no padded copy of
	# the frame (and no slow GPU readback) is ever needed.
	if src_texture is AtlasTexture:
		var atlas_tex := src_texture as AtlasTexture
		if atlas_tex.atlas != null and not (atlas_tex.atlas is AtlasTexture) and atlas_tex.margin == Rect2():
			frame.position += atlas_tex.region.position
			src_texture = atlas_tex.atlas
	if _match_source_color and src_texture != null:
		_match_source_color = false
		_color = _tint_for(src_texture, _source.modulate * _source.self_modulate)
		(material as ShaderMaterial).set_shader_parameter("outline_color", _color)
	if src_texture != texture:
		texture = src_texture
	if src_texture == null:
		return
	if centered != src_centered:
		centered = src_centered
	var want_offset := src_offset if src_centered else src_offset - Vector2(_pad, _pad)
	if offset != want_offset:
		offset = want_offset
	if flip_h != src_flip_h:
		flip_h = src_flip_h
	if flip_v != src_flip_v:
		flip_v = src_flip_v
	# Room for the ring and glow past the art; the shader treats anything
	# outside the frame itself as empty.
	var drawn := frame.grow(_pad)
	if drawn != _last_region or src_texture != _last_texture:
		_last_region = drawn
		_last_texture = src_texture
		region_rect = drawn
		var size := src_texture.get_size()
		(material as ShaderMaterial).set_shader_parameter("uv_bounds",
			Vector4(frame.position.x / size.x, frame.position.y / size.y, frame.end.x / size.x, frame.end.y / size.y))

## Whether the source is on screen or close to it. Most outlined enemies in a
## level are far away at any moment, and they skip all their work until they
## come near the view.
func _near_screen() -> bool:
	var screen_pos := _source.get_global_transform_with_canvas().origin
	return get_viewport_rect().grow(OFFSCREEN_MARGIN).has_point(screen_pos)

## The sprite's average opaque colour, brightened and saturated so it glows
## rather than reading as a dark smudge, at the same see-through alpha.
func _tint_for(src: Texture2D, tint: Color) -> Color:
	var base: Color
	if _tints.has(src):
		base = _tints[src]
	else:
		base = OUTLINE_COLOR
		var image := src.get_image()
		if image != null:
			if image.is_compressed():
				image.decompress()
			var total := Vector3.ZERO
			var weight := 0.0
			var step := maxi(1, maxi(image.get_width(), image.get_height()) / 48)
			for y in range(0, image.get_height(), step):
				for x in range(0, image.get_width(), step):
					var c := image.get_pixel(x, y)
					if c.a > 0.5:
						total += Vector3(c.r, c.g, c.b)
						weight += 1.0
			if weight > 0.0:
				total /= weight
				base = Color(total.x, total.y, total.z)
		_tints[src] = base
	var c := base * Color(tint.r, tint.g, tint.b)
	return Color.from_hsv(c.h, minf(c.s * 1.25, 0.85), maxf(c.v, 0.9), OUTLINE_COLOR.a)
