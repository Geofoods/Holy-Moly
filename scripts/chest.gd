extends Area2D

signal opened

const TileBreakSFX := preload("res://scripts/tile_break_sfx.gd")
const TapInteract := preload("res://scripts/tap_interact.gd")

const ChestChunks := 8  # number of chest-sized break pieces

const CHEST_CHUNKS := 8

var is_open := false
var is_breaking := false
var player_nearby := false
@export var item: ItemData = null

@onready var chest_base: Control = _first(["Interaction/Base", "Base"]) as Control
@onready var chest_band: Control = _first(["Interaction/Band", "Band"]) as Control
@onready var chest_lock: Control = _first(["Interaction/Lock", "Lock"]) as Control
@onready var chest_lid: Node2D = _first(["Interaction/Lid", "Lid"]) as Node2D
@onready var chest_prompt: Label = $PromptLabel
## The chest body's sprite (a sibling of this Area2D): what a press must land
## on to count as "pressing the chest".
@onready var chest_sprite: AnimatedSprite2D = get_node_or_null("../AnimatedSprite2D") as AnimatedSprite2D

func _ready() -> void:
	TapInteract.register(chest_sprite)
	preload("res://scripts/player_outline.gd").new().attach_colored(self, chest_sprite)
	# Registered while still closed, so a blast or a drill bit can find an
	# untouched chest and crack it without the player pressing the interact key.
	# Membership moves to "opened_chest" once it is open (see _open_chest).
	add_to_group("chest")

func _first(candidates: Array[String]) -> Node:
	for path in candidates:
		var node := get_node_or_null(path)
		if node:
			return node
	return null

func _input(event: InputEvent) -> void:
	if not player_nearby or is_open:
		return
	# The "interact" action covers both the E key and the mobile E button
	# (which injects a synthetic E key press).
	if event.is_action_pressed("interact"):
		_open_chest()

## Pressing on the chest works like the interact key - a click on desktop, a
## tap on mobile (taps arrive as emulated mouse clicks). _unhandled_input, so
## any UI under the cursor keeps its click. The old Area2D _input_event path is
## gone: physics picking is off in this project, so it never fired, and this
## Area2D is the wide proximity zone, not the chest itself - the press must
## land on the sprite.
func _unhandled_input(event: InputEvent) -> void:
	# An opened chest is breakable loot furniture, not an interactable. Let a
	# press through to the shovel; otherwise clicking the empty chest would be
	# swallowed by the old interaction target and it could never be smashed.
	if is_open or is_breaking:
		return
	if not TapInteract.is_press_on(event, chest_sprite):
		return
	# The press is spent on the chest even when the player is out of reach:
	# pressing a closed chest never swings a shovel at it.
	TapInteract.consume(event, self)
	if not player_nearby:
		return
	_open_chest()

const QUERY_INTERVAL := 0.1
var _query_timer := 0.0

func _process(delta: float) -> void:
	if is_open:
		if chest_prompt:
			chest_prompt.visible = false
		return
	_query_timer -= delta
	if _query_timer > 0.0:
		return
	_query_timer = QUERY_INTERVAL
	var bodies := get_overlapping_bodies()
	player_nearby = false
	for b in bodies:
		if b.is_in_group("mole"):
			if _has_line_of_sight(b):
				player_nearby = true
			break
	if chest_prompt:
		chest_prompt.visible = player_nearby

func _has_line_of_sight(target: Node2D) -> bool:
	if not is_inside_tree():
		return false
	var space_state := get_world_2d().direct_space_state
	var query := PhysicsRayQueryParameters2D.create(global_position, target.global_position, 1)
	query.exclude = [self]
	var result := space_state.intersect_ray(query)
	if result.is_empty():
		return true
	return result.collider == target

func _open_chest() -> void:
	is_open = true
	TapInteract.unregister(chest_sprite)
	TutorialEvents.chest_opened.emit()
	add_to_group("opened_chest")
	remove_from_group("chest")
	SFX.play("chest_open", global_position)
	var spr = get_node_or_null("../AnimatedSprite2D")
	if spr is AnimatedSprite2D:
		spr.stop()
		spr.frame = 1
	_play_open_animation()
	var mole := get_tree().get_first_node_in_group("mole")
	if mole and mole.has_method("screen_shake"):
		mole.screen_shake(6.0, 0.15)
	opened.emit()
	_grant_item()

func break_as_block() -> void:
	if not is_open or is_breaking:
		return
	is_breaking = true
	TapInteract.unregister(chest_sprite)
	remove_from_group("opened_chest")
	var mole := get_tree().get_first_node_in_group("mole")
	if mole and mole.has_method("screen_shake"):
		mole.screen_shake(10.0, 0.2)
	set_deferred("monitoring", false)
	set_deferred("monitorable", false)
	var chest_body := get_parent()
	if chest_body is CollisionObject2D:
		chest_body.set_deferred("collision_layer", 0)
		chest_body.set_deferred("collision_mask", 0)
	if chest_prompt:
		chest_prompt.visible = false
	SFX.play("break_wood", global_position, -4.0, 0.08)

	_play_break_shatter()

## Cracks the chest open from the outside - a bomb blast or a drill bit instead
## of the interact key. Same result as _open_chest: the lid flips and the loot
## drops. Chests already open (or already coming apart) are left alone, so a
## blast can sweep a whole level's closed chests without double-firing on one it
## has just cracked.
func force_open() -> void:
	if is_open or is_breaking:
		return
	_open_chest()

func _get_loot_item() -> ItemData:
	if item != null:
		return item
	var drill := preload("res://resources/drill.tres")
	var holy_water := preload("res://resources/holy_water.tres")
	if _is_final_stage():
		return drill if randf() < 0.7 else holy_water
	var bomb := preload("res://resources/bomb.tres")
	var ice_bomb := preload("res://resources/ice_bomb.tres")
	var roll := randf()
	if roll < 0.4:
		return ice_bomb
	if roll < 0.65:
		return bomb
	if roll < 0.85:
		return drill
	return holy_water

func _is_final_stage() -> bool:
	var current_scene := get_tree().current_scene
	return current_scene != null and current_scene.scene_file_path.ends_with("level_09.tscn")

func _grant_item() -> void:
	var loot := _get_loot_item()
	var dropped_item_scene := preload("res://scenes/dropped_item.tscn")
	var dropped_item = dropped_item_scene.instantiate()
	dropped_item.item_data = loot
	var chest_body := get_parent()
	var chest_scene_parent := chest_body.get_parent() if chest_body else null
	if chest_scene_parent == null:
		chest_scene_parent = get_tree().current_scene
	chest_scene_parent.add_child(dropped_item)
	dropped_item.global_position = global_position + Vector2(0, -20)

	SFX.play("coin", global_position, -6.0, 0.1)

func _play_break_shatter() -> void:
	if chest_lid:
		chest_lid.visible = false
	if chest_base:
		chest_base.visible = false
	if chest_band:
		chest_band.visible = false
	if chest_lock:
		chest_lock.visible = false

	var chest_body := get_parent()
	var scene_root := get_tree().current_scene

	var spr := get_node_or_null("../AnimatedSprite2D")
	var chest_tex: Texture2D = null
	if spr is AnimatedSprite2D:
		var animated := spr as AnimatedSprite2D
		chest_tex = animated.sprite_frames.get_frame_texture("default", animated.frame)
		animated.visible = false

	var chest_dim := chest_tex.get_size() if chest_tex else Vector2(56, 52)
	# Keep the shards a touch undersized so they read as splinters, not chunks.
	var piece_lo := maxf(chest_dim.x * 0.085, 7.0)
	var piece_hi := maxf(chest_dim.x * 0.135, piece_lo + 3.5)

	TileBreakSFX.spawn_texture_break_particles(
		chest_tex,
		Rect2(Vector2.ZERO, chest_tex.get_size()) if chest_tex else Rect2(),
		global_position,
		scene_root,
		ChestChunks,
		piece_lo,
		piece_hi)

	chest_body.queue_free()


func _play_open_animation() -> void:
	var lid := chest_lid
	var glow := _first(["Interaction/Glow", "Glow"])

	if lid:
		var tween := create_tween()
		tween.set_parallel(true)
		tween.tween_property(lid, "rotation_degrees", -110.0, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tween.tween_property(lid, "position:y", lid.position.y - 6.0, 0.25).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

	if glow:
		glow.show()
		glow.modulate.a = 0.0
		glow.scale = Vector2(0.4, 0.4)
		var glow_tween := create_tween()
		glow_tween.set_parallel(true)
		glow_tween.tween_property(glow, "modulate:a", 0.9, 0.15)
		glow_tween.tween_property(glow, "scale", Vector2(1.3, 1.3), 0.4).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		glow_tween.chain().tween_property(glow, "modulate:a", 0.0, 0.4)

	var particles := CPUParticles2D.new()
	particles.emitting = true
	particles.one_shot = true
	particles.amount = 16
	particles.lifetime = 0.6
	particles.explosiveness = 1.0
	particles.direction = Vector2(0, -1)
	particles.spread = 180.0
	particles.initial_velocity_min = 80.0
	particles.initial_velocity_max = 200.0
	particles.gravity = Vector2(0, 400)
	particles.scale_amount_min = 2.0
	particles.scale_amount_max = 5.0
	particles.color = Color(1.0, 0.85, 0.3, 1.0)
	var fade := Gradient.new()
	fade.set_color(0, Color(1.0, 0.9, 0.4, 1.0))
	fade.set_color(1, Color(1.0, 0.7, 0.1, 0.0))
	particles.color_ramp = fade
	particles.z_index = 10
	add_child(particles)
	get_tree().create_timer(1.0).timeout.connect(particles.queue_free)
