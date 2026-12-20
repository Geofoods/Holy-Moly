extends Node2D

const TapInteract := preload("res://scripts/tap_interact.gd")

var is_swinging := false
const SWING_ARC := 2.4
const WINDUP_DURATION := 0.15
const SWING_DURATION := 0.3
const WINDUP_PULLBACK := 0.2
var hit_enemies := []
var _mouse_held := false

const GHOST_COUNT := 16
const GHOST_SPAWN_INTERVAL := 0.02
const GHOST_HOLD_DURATION := 0.08
const GHOST_FADE_DURATION := 0.8
const GHOST_SCALE := 0.3
const GHOST_ALPHA := 0.25
const GHOST_Z_INDEX := 0

@onready var hitbox: Area2D = $Hitbox
@onready var sprite: Sprite2D = $Sprite2D

var _ghosts: Array[Sprite2D] = []
var _ghost_tweens: Dictionary = {}
var _ghost_accum := 0.0
var _ghost_index := 0

## Built once and reused, so swapping weapons back and forth does not churn a new
## ShaderMaterial every time the loadout changes.
var _polish_material: ShaderMaterial = null

const HIGHLIGHT_MINEABLE := Color(0.15, 1.0, 0.35, 1.0)
const HIGHLIGHT_UNMINEABLE := Color(1.0, 0.15, 0.15, 1.0)
const HIGHLIGHT_AIR := Color(1.0, 1.0, 1.0, 1.0)
const HIGHLIGHT_WIDTH := 6.0
const HIGHLIGHT_MIN_ALPHA := 0.35
const HIGHLIGHT_FLASH_TIME := 0.35

enum BlockState { AIR, MINEABLE, UNMINEABLE }

var tile_highlight: Sprite2D
var _highlight_tween: Tween = null
var _highlight_dig_size := 0

func _ready() -> void:
	_tilemap_refresh()
	_setup_tile_highlight()
	_setup_ghosts()
	Shop.loadout_changed.connect(_apply_weapon_visual)
	_apply_weapon_visual()

func get_damage(target: Node = null) -> float:
	var w := Shop.get_melee()
	var base := randf_range(w.min_damage, w.max_damage) if w else randf_range(5.0, 10.0)
	return base * ComboManager.get_damage_multiplier(target)

## How hard the equipped melee tool shoves whatever it hits. Every tool lands at
## 1x except the pickaxe, whose heavy head doubles the knockback. Read by the
## hurtbox handlers here and on the enemies so a swing's push always matches the
## tool that landed it.
func get_knockback_multiplier() -> float:
	var w := Shop.get_melee()
	return w.knockback_multiplier if w else 1.0

func _apply_weapon_visual() -> void:
	if not sprite:
		return
	var w := Shop.get_melee()
	sprite.self_modulate = w.icon_color if w else Color.WHITE
	_apply_polish(w != null and w.polished)
	# A wider tool needs a wider grid cursor, so the outline is rebuilt whenever
	# the equipped melee footprint changes.
	if tile_highlight and _highlight_dig_size != _dig_size():
		_refresh_highlight_texture()

## How many tiles across the equipped melee tool digs. Falls back to a single
## tile so an unknown or missing weapon always behaves like the shovel.
func _dig_size() -> int:
	var w := Shop.get_melee()
	return maxi(1, w.dig_size) if w else 1

## Puts the shine on, or takes it back off again. Anything else - swapping back to
## the trusty shovel mid-run - has to drop the material rather than just leave it,
## or the trusty shovel would come out looking equally precious.
func _apply_polish(on: bool) -> void:
	if not on:
		sprite.material = null
		return
	if _polish_material == null:
		_polish_material = ShaderMaterial.new()
		_polish_material.shader = preload("res://shaders/gold_shine.gdshader")
	sprite.material = _polish_material

func _setup_ghosts() -> void:
	var world := get_parent().get_parent()
	for i in GHOST_COUNT:
		var ghost := Sprite2D.new()
		ghost.name = "SwingGhost%d" % i
		ghost.texture = sprite.texture
		ghost.centered = true
		ghost.modulate = Color(1.0, 1.0, 1.0, 0.0)
		ghost.z_index = GHOST_Z_INDEX
		ghost.z_as_relative = false
		world.add_child.call_deferred(ghost)
		_ghosts.append(ghost)

func _tilemap_refresh() -> TileMap:
	var tilemap := get_parent().get_parent().get_node_or_null("TileMap") as TileMap
	return tilemap

func _setup_tile_highlight() -> void:
	var tilemap := _tilemap_refresh()
	if not tilemap:
		return
	var world := get_parent().get_parent()
	tile_highlight = Sprite2D.new()
	tile_highlight.name = "TileHighlight"
	tile_highlight.centered = true
	tile_highlight.z_index = 0
	tile_highlight.z_as_relative = false
	tile_highlight.modulate = Color.WHITE
	world.add_child.call_deferred(tile_highlight)
	tile_highlight.hide()

	_refresh_highlight_texture()

	_highlight_tween = create_tween().set_loops()
	_highlight_tween.tween_property(tile_highlight, "modulate:a", HIGHLIGHT_MIN_ALPHA, HIGHLIGHT_FLASH_TIME).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_highlight_tween.tween_property(tile_highlight, "modulate:a", 1.0, HIGHLIGHT_FLASH_TIME).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)

## Outlines the block a strike would break: a single tile for the shovel, a 2x2
## block for the pickaxe. Rebuilt on a weapon swap so the cursor always matches
## the tool's actual footprint.
func _refresh_highlight_texture() -> void:
	if not tile_highlight:
		return
	var tilemap := _tilemap_refresh()
	if not tilemap:
		return
	var dig := _dig_size()
	_highlight_dig_size = dig
	var tile_world := Vector2(tilemap.tile_set.tile_size) * tilemap.scale
	var tex_size := Vector2i(maxi(1, roundi(tile_world.x * dig)), maxi(1, roundi(tile_world.y * dig)))
	var border := maxi(2, roundi(HIGHLIGHT_WIDTH))
	var image := Image.create(tex_size.x, tex_size.y, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for y in tex_size.y:
		for x in tex_size.x:
			if x < border or x >= tex_size.x - border or y < border or y >= tex_size.y - border:
				image.set_pixel(x, y, Color.WHITE)
	tile_highlight.texture = ImageTexture.create_from_image(image)

func _update_tile_highlight() -> void:
	if not tile_highlight:
		return
	# Show the grid cursor whenever the mole can act on tiles, regardless of
	# which aim-based item (shovel, staff, bomb, drill) is currently selected.
	var mole := get_parent()
	if not is_instance_valid(mole) or not mole.get("can_break") or mole.get("is_digging") or mole.get("is_tunneling"):
		tile_highlight.hide()
		return
	if is_swinging:
		tile_highlight.hide()
		return
	var tilemap := _tilemap_refresh()
	if not tilemap:
		tile_highlight.hide()
		return
	var mouse_global := _aim_pos()
	var tile_pos := tilemap.local_to_map(tilemap.to_local(mouse_global))
	var col := _highlight_color(tilemap, tile_pos)
	var tinted := Color(col.r, col.g, col.b, tile_highlight.modulate.a)
	if tile_highlight.modulate != tinted:
		tile_highlight.modulate = tinted
	# The strike breaks cells starting at the aimed tile minus a half-footprint,
	# so the outline is nudged to sit over that whole swath (equal for a 1x1, half
	# a block across for a 2x2).
	var dig := _dig_size()
	var lo := (dig - 1) / 2
	var offset := (dig - 1) / 2.0 - lo
	var center := Vector2(tilemap.map_to_local(tile_pos)) + Vector2(tilemap.tile_set.tile_size) * offset
	tile_highlight.global_position = tilemap.to_global(center)
	tile_highlight.show()

func _highlight_color(tilemap: TileMap, tile_pos: Vector2i) -> Color:
	match _block_state(tilemap, tile_pos):
		BlockState.AIR:
			return HIGHLIGHT_AIR
		BlockState.UNMINEABLE:
			return HIGHLIGHT_UNMINEABLE
		_:
			return HIGHLIGHT_MINEABLE

func _block_state(tilemap: TileMap, tile_pos: Vector2i) -> int:
	var source_id := tilemap.get_cell_source_id(0, tile_pos)
	var has_decoration := tilemap.get_layers_count() >= 2 and tilemap.get_cell_source_id(1, tile_pos) != -1
	if source_id == -1 and not has_decoration:
		return BlockState.AIR
	if source_id != -1:
		var tile_data := tilemap.get_cell_tile_data(0, tile_pos)
		# Some tilesets (the houses') have no bedrock field at all; asking for it
		# anyway logs an error on every frame the cursor is over a tile.
		if tile_data and tile_data.has_custom_data("bedrock") and tile_data.get_custom_data("bedrock"):
			return BlockState.UNMINEABLE
	return BlockState.MINEABLE

func _aim_pos() -> Vector2:
	return get_global_mouse_position()

func _process(delta: float) -> void:
	_update_tile_highlight()

	if is_swinging:
		_capture_ghost(delta)
		return

	var dir := (_aim_pos() - global_position).normalized()
	rotation = atan2(dir.y, dir.x)

	sprite.flip_h = false
	if dir.x < 0:
		sprite.flip_v = true
		sprite.rotation_degrees = -45.0
		hitbox.rotation_degrees = -45.0
	else:
		sprite.flip_v = false
		sprite.rotation_degrees = 45.0
		hitbox.rotation_degrees = 45.0

	if _mouse_held:
		_do_attack()

func _capture_ghost(delta: float) -> void:
	_ghost_accum += delta
	if _ghost_accum < GHOST_SPAWN_INTERVAL:
		return
	_ghost_accum = 0.0

	_spawn_one_ghost(sprite.global_position)

func _spawn_one_ghost(pos: Vector2) -> void:
	var ghost := _ghosts[_ghost_index]
	_ghost_index = (_ghost_index + 1) % _ghosts.size()

	ghost.global_position = pos
	ghost.global_rotation = sprite.global_rotation
	ghost.scale = sprite.scale * GHOST_SCALE
	ghost.flip_h = sprite.flip_h
	ghost.flip_v = sprite.flip_v
	ghost.offset = sprite.offset
	var ghost_color := sprite.self_modulate
	ghost_color.a = GHOST_ALPHA
	ghost.modulate = ghost_color

	var prev = _ghost_tweens.get(ghost)
	if prev is Tween and prev.is_valid():
		prev.kill()
	var tween := create_tween()
	tween.tween_interval(GHOST_HOLD_DURATION)
	tween.tween_property(ghost, "modulate:a", 0.0, GHOST_FADE_DURATION).set_ease(Tween.EASE_OUT)
	_ghost_tweens[ghost] = tween

func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			# A press on an NPC or a chest is an interaction, not a swing.
			# Declined only - the interactable consumes the press when it acts
			# on it; consuming here could swallow it first.
			if TapInteract.is_press_on_any(event):
				return
			_mouse_held = true
			_do_attack()
		else:
			_mouse_held = false

func _do_attack() -> void:
	if not visible:
		return
	# Digging rides the swing, so a tool cannot chew through tiles faster than it
	# attacks: the pickaxe's slow, heavy swing paces its 2x2 dig just as the
	# shovel's quick jab paces its single tile.
	if is_swinging:
		return
	_break_tile_at_mouse()
	swing()

func swing() -> void:
	var w := Shop.get_melee()
	var arc: float = w.swing_arc if w else SWING_ARC
	var dur: float = w.swing_duration if w else SWING_DURATION
	SFX.play("swing", global_position)
	var mole := get_parent()
	if mole and mole.has_method("screen_shake"):
		mole.screen_shake(6.0, 0.1)
	is_swinging = true
	hitbox.monitoring = true
	hit_enemies = []

	hitbox.area_entered.connect(_on_hitbox_area_entered)

	if _is_aerial():
		_swing_aerial(rotation, dur)
	else:
		_swing_ground(rotation, arc, dur)

func _is_aerial() -> bool:
	var mole := get_parent() as CharacterBody2D
	return mole != null and not mole.is_on_floor()

func _swing_ground(aim: float, arc: float, dur: float) -> void:
	var start_angle := aim - arc / 2.0
	var end_angle := aim + arc / 2.0

	if cos(aim) < 0:
		start_angle = aim + arc / 2.0
		end_angle = aim - arc / 2.0

	var windup_angle := start_angle - (end_angle - start_angle) * WINDUP_PULLBACK
	rotation = start_angle

	var tween := create_tween()
	tween.tween_property(self, "rotation", windup_angle, WINDUP_DURATION).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_SINE)
	tween.tween_property(self, "rotation", end_angle, dur).set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_CUBIC)
	tween.tween_callback(_end_swing)

func _swing_aerial(aim: float, dur: float) -> void:
	rotation = aim
	var spin_to := aim + TAU
	if cos(aim) < 0:
		spin_to = aim - TAU
	var tween := create_tween()
	tween.tween_property(self, "rotation", spin_to, dur).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tween.tween_callback(_end_swing)

func _end_swing() -> void:
	is_swinging = false
	hitbox.monitoring = false
	hitbox.area_entered.disconnect(_on_hitbox_area_entered)

func _on_hitbox_area_entered(area: Area2D) -> void:
	if area.is_in_group("opened_chest"):
		area.call("break_as_block")
		return
	if area.is_in_group("npc_hurtbox"):
		var npc = area.get_parent()
		if npc not in hit_enemies:
			hit_enemies.append(npc)
			SFX.play("enemy_hit", npc.global_position)
			var mole = get_parent()
			if npc is CharacterBody2D and mole:
				var knockback_dir = (npc.global_position - mole.global_position).normalized()
				var kb := get_knockback_multiplier()
				if npc.has_method("apply_knockback"):
					npc.apply_knockback((knockback_dir * 700.0 + Vector2(0, -80.0)) * kb)
				else:
					npc.velocity = knockback_dir * (700.0 * kb)
					npc.velocity.y = -250.0 * kb
		return
	if area.is_in_group("enemy_hurtbox"):
		var enemy = area.get_parent()
		if enemy not in hit_enemies:
			hit_enemies.append(enemy)
			TutorialEvents.enemy_attacked.emit()
			var mole = get_parent()
			if mole.has_method("screen_shake"):
				mole.screen_shake(8.0, 0.15)
			if enemy is CharacterBody2D:
				var knockback_dir = (enemy.global_position - mole.global_position).normalized()
				var kb := get_knockback_multiplier()
				enemy.velocity = knockback_dir * (600.0 * kb)
				enemy.velocity.y = -250.0 * kb

func dig_slash() -> void:
	if is_swinging:
		return
	SFX.play("swing", global_position)
	is_swinging = true
	visible = true
	hitbox.monitoring = true
	hit_enemies = []

	hitbox.area_entered.connect(_on_hitbox_area_entered)

	var dir := (_aim_pos() - global_position).normalized()
	var aim := atan2(dir.y, dir.x)
	var arc := SWING_ARC * 1.4
	var start_angle := aim - arc / 2.0
	var end_angle := aim + arc / 2.0

	if cos(aim) < 0:
		start_angle = aim + arc / 2.0
		end_angle = aim - arc / 2.0

	rotation = start_angle

	var tween := create_tween()
	tween.tween_property(self, "rotation", end_angle, SWING_DURATION * 0.6).set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_CUBIC)
	tween.tween_callback(_end_swing)

func _break_tile_at_mouse() -> void:
	var world := get_parent().get_parent()
	var mouse_global = _aim_pos()
	var sfx = load("res://scripts/tile_break_sfx.gd")
	if sfx.break_opened_chest_at_point(world, mouse_global):
		return
	var tilemap := world.get_node_or_null("TileMap") as TileMap
	if not tilemap:
		return
	var tile_pos = tilemap.local_to_map(tilemap.to_local(mouse_global))
	# The aimed tile is the top-left of the footprint, so a 2x2 pickaxe digs the
	# aimed block and the three to its right and below.
	var dig := _dig_size()
	var lo := (dig - 1) / 2
	var broke_tile := false
	for dy in dig:
		for dx in dig:
			var cell := Vector2i(tile_pos.x - lo + dx, tile_pos.y - lo + dy)
			if _break_cell(tilemap, cell, sfx, world):
				broke_tile = true
	if broke_tile:
		TutorialEvents.block_broken.emit()
		var mole = get_parent()
		if mole and mole.has_method("spawn_dirt_particles"):
			var tile_world = tilemap.to_global(tilemap.map_to_local(tile_pos))
			mole.spawn_dirt_particles(tile_world)

## Breaks one block (or the decoration on it) in place. Split out so a wide tool
## can sweep several cells with the same rule the shovel used for one.
func _break_cell(tilemap: TileMap, cell: Vector2i, sfx, world) -> bool:
	if tilemap.get_cell_source_id(0, cell) != -1:
		sfx.break_tile(tilemap, cell, world)
		return true
	if tilemap.get_layers_count() >= 2 and tilemap.get_cell_source_id(1, cell) != -1:
		sfx.break_decoration_tile(tilemap, cell, world)
		return true
	return false
