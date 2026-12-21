class_name Mole
extends CharacterBody2D

const TapInteract = preload("res://scripts/tap_interact.gd")
const SPEED = 700.0
const JUMP_VELOCITY = -1400.0
const JUMP_CUT_MULTIPLIER = 0.4
const ACCELERATION = 3600.0
const FRICTION = 3600.0
const AIR_FRICTION = 1600.0
const ICE_ACCELERATION = 900.0
const ICE_FRICTION = 500.0
const TUNNEL_SPEED = 2400.0
const FAST_FALL_SPEED = 1200.0
const AIR_GRAVITY = 2450.0
const TUNNEL_DURATION = 0.2
const HURT_GROUND_DURATION = 0.25
const HURT_AIR_DURATION = 0.35
const KNOCKBACK_X = 260.0
const MIDAIR_SPRITE_DELAY = 0.15
const CAMERA_FOLLOW_SPEED = 8.0
const CAMERA_FOLLOW_SPEED_FAST = 14.0
const CAMERA_MOUSE_INFLUENCE = 0.16
const CAMERA_LOOKAHEAD = 0.18
const CAMERA_LOOKAHEAD_MAX = 240.0
const DIRT_PARTICLE_LIFETIME = 0.45
const DIRT_PARTICLE_AMOUNT = 18
const DASH_ABILITY_DAMAGE := 10.0
const DASH_KNOCKBACK := 900.0
const DASH_HIT_RADIUS := 95.0
const KNOCKBACK_LOCKED_GROUP := &"knockback_locked"
const GROUND_POUND_SPEED := 1800.0
const GROUND_POUND_BOUNCE := -500.0
const GROUND_POUND_MIN_FALL := 80.0
const GROUND_POUND_MAX_FALL := 640.0
const GROUND_POUND_BASE_RADIUS := 0
const GROUND_POUND_MAX_RADIUS := 2
const GROUND_POUND_BASE_HIT_RADIUS := 120.0
const GROUND_POUND_MAX_HIT_RADIUS := 200.0
const GROUND_POUND_BASE_DAMAGE := 8.0
const GROUND_POUND_MAX_DAMAGE := 36.0
const GROUND_POUND_KNOCKBACK := 800.0
const WALL_JUMP_VELOCITY := -1250.0
const WALL_JUMP_PUSHBACK := 620.0
const WALL_JUMP_LOCK_TIME := 0.14
const WALL_COYOTE_TIME := 0.12
## How fast a held wall lets the mole descend. Gravity keeps accumulating every
## frame and this caps it, so holding into a wall is a slow slide rather than a
## free fall - and never a full stop, so there is always a way back down.
const WALL_SLIDE_MAX_FALL := 420.0
const GRAPPLE_MAX_RANGE := 540.0
const GRAPPLE_PULL_SPEED := 1500.0
const GRAPPLE_ACCEL := 4200.0
const GRAPPLE_LATCH_DIST := 42.0
const GRAPPLE_ROPE_COLOR := Color(0.85, 0.65, 0.3, 1.0)
const GRAPPLE_ROPE_WIDTH := 6.0
const GRAPPLE_ITEM := preload("res://resources/grappling_hook.tres")
## The dialogue box is a scene, not an autoload, so it is referenced rather than
## reached by name. Only is_open() is used - see that script for why item use
## cannot be gated on the tree being paused instead.
const DialogueBox := preload("res://scripts/dialogue_box.gd")
const TileBreakSFX := preload("res://scripts/tile_break_sfx.gd")
const GAME_SPEED := 1.2

## Peaceful hub scenes. The mole never carries its shovel in these and cannot
## break blocks, matching the mole village. Set in code so editor re-saves of a
## scene can't re-enable it.
const PEACEFUL_SCENES := [
	"res://scenes/molevillage.tscn",
	"res://scenes/shopkeeper_item.tscn",
	"res://scenes/house1.tscn",
]

## Scenes the mole always arrives at their own default spawn point in, whatever
## position was saved when they last walked out of one of the scene's exits.
## Set in code so editor re-saves of a scene can't re-enable it.
##
## The shop is the one that needs this: it has two exits side by side, and the
## saved position is wherever the mole stood inside the one they left by, so
## coming back dropped them in that doorway again instead of on the shop floor.
const DEFAULT_SPAWN_SCENES := [
	"res://scenes/shopkeeper_item.tscn",
]

@export var can_break := true

var mole_hole_scene := preload("res://scenes/molehole.tscn")
var mole_hole_instance: Node2D = null
var bomb_scene := preload("res://bomb.tscn")
var ice_bomb_scene := preload("res://ice_bomb.tscn")
var drill_scene := preload("res://drill.tscn")
const GoldenBomb := preload("res://scripts/golden_bomb.gd")
const SparkBomb := preload("res://scripts/spark_bomb.gd")
const Mine := preload("res://scripts/mine.gd")
const StinkBomb := preload("res://scripts/stink_bomb.gd")
const Flare := preload("res://scripts/flare.gd")
const CoalLump := preload("res://scripts/coal_lump.gd")
const VacuumJelly := preload("res://scripts/vacuum_jelly.gd")
const BounceMushroom := preload("res://scripts/bounce_mushroom.gd")
const ShinyLure := preload("res://scripts/shiny_lure.gd")
const CompassCharm := preload("res://scripts/compass_charm.gd")
const EnemyDamage := preload("res://scripts/enemy.gd")
const AimPreview := preload("res://scripts/projectile_aim_preview.gd")

## Throw tuning shared by the actual launch and the aim preview, so the dotted
## path can never drift away from where the projectile really goes.
const THROW_SPEED := 600.0
const THROW_START_OFFSET := Vector2(0, -40)
const BOMB_PREVIEW_TIME := 2.5
const DRILL_PREVIEW_SPEED := 1000.0
const DRILL_PREVIEW_TIME := 1.0
const MUSHROOM_PREVIEW_SPEED := 420.0
const MUSHROOM_PREVIEW_GRAVITY := 900.0
const MUSHROOM_PREVIEW_FORWARD := 90.0
const MUSHROOM_PREVIEW_LIFT := Vector2(0, -140)
const MUSHROOM_PREVIEW_TIME := 2.5
const AIM_PREVIEW_MAX_RANGE := 1600.0
## Items that are thrown or launched toward the cursor. Holding the mouse button
## with one of these selected shows the trail; releasing performs the throw.
const AIMED_ITEMS := [
	"Bomb", "Ice Bomb", "Drill", "Golden Bomb", "Spark Bomb", "Mine",
	"Stink Bomb", "Flare", "Coal Lump", "Bounce Mushroom",
]

var _aiming_throw := false
var _aim_slot := -1
var _aim_item_name := ""
var _aim_preview: Node2D = null
## Tracked from the button events instead of polling Input: mobile controls feed
## emulated clicks through Viewport.push_input(), which deliberately does not
## update Input's global mouse-button state.
var _left_mouse_down := false
var was_on_floor := true
var is_sideways_jump := false
var is_digging := false
var is_tunneling := false
var is_ground_pounding := false
var _ground_pound_start_y := 0.0
var _ground_pound_power := 0.0
var tunnel_direction := 1.0
var _dash_hit_enemies: Dictionary = {}
var tunnel_gloves_active := false
var shelled_backpack_active := false
var climbing_talons_active := false
var lantern_charm_active := false
var rebound_hook_active := false
var wax_cache_active := false
var earthquake_boots_active := false
var mol_dozer_active := false
var _mole_light: PointLight2D = null
var _mole_light_base_energy := 1.0
var _mole_light_base_scale := 1.0
var _mol_dozer_hit: Dictionary = {}
var invulnerable := false
var _dash_invulnerable := false
var speed_boost_active := false
var shield_active := false
var hurt_anim_time_left := 0.0
var air_time := 0.0
var launched_from_jump := false
var _coyote_timer := 0.0
var _jump_held := false
var _wall_jump_lock_timer := 0.0
var _wall_coyote_timer := 0.0
var _wall_coyote_dir := 0.0
var slow_timer := 0.0
var _slow_ui: Control = null
var _slow_bar: ColorRect = null
var _slow_label: Label = null
var _normal_collision_mask := 0

var grapple_active := false
var grapple_anchor := Vector2.ZERO
var _grapple_rope: Line2D = null
var _grapple_anchor_sprite: Sprite2D = null

var death_override: Callable = Callable()

## Set by the level editor's playtest. A death then stays inside the host's run:
## `died` is emitted instead of the game over screen being opened, and the host
## puts the mole back on its feet with revive_at() once the death beat has played.
var playtest := false
## Emitted in place of leaving for game_over.tscn while `playtest` is on.
signal died

var _restoring_health := false
var _dying := false

## Set by scene_transition.gd the moment a circle wipe starts. The wipe no
## longer pauses the tree, so the mole would otherwise read keys the player has
## already let go of and slide to a halt behind the closing circle. Instead it
## plays out the movement it had when the wipe began, and takes no further
## input until the scene is swapped out for the next one.
var _gliding_to_next_scene := false
var _glide_direction := 0.0

const MAX_HEALTH := 12.0

var health: float = MAX_HEALTH:
	set(value):
		var old_health := health
		health = clamp(value, 0, MAX_HEALTH)
		if health > 0:
			Inventory.player_health = health
		if is_inside_tree():
			if health > 0:
				var heart_node = get_parent().get_node_or_null("CanvasLayer/heart")
				if heart_node:
					var heart_anim = heart_node.get_node_or_null("AnimatedSprite2D")
					if heart_anim:
						heart_anim.play(_heart_anim_name(health))
					if health < old_health and not _restoring_health:
						_animate_heart_damage(heart_node)
			else:
				# A scripted death (the boss finale) drives itself from outside, so
				# it just freezes the mole; otherwise play the death animation.
				if death_override.is_valid():
					set_physics_process(false)
					death_override.call()
					return
				_die()

var tilemap: TileMap = null
@onready var _sprite: AnimatedSprite2D = $AnimatedSprite2D
var _heart_base_scale := Vector2.ONE

func _heart_anim_name(hp: float) -> String:
	# The heart sprite only has 6 art states; map 0..MAX_HEALTH onto them.
	var level := int(ceil(clampf(hp, 0.0, MAX_HEALTH) / MAX_HEALTH * 6.0))
	return str(clampi(level, 1, 6)) + "hp"

func _animate_heart_damage(heart_node: Node2D) -> void:
	if _heart_base_scale == Vector2.ONE:
		_heart_base_scale = heart_node.scale
	var tween := create_tween()
	tween.tween_property(heart_node, "scale", _heart_base_scale * 0.75, 0.1).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_property(heart_node, "scale", _heart_base_scale * 1.1, 0.15).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(heart_node, "scale", _heart_base_scale, 0.2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)

func _ready() -> void:
	# Register key bindings up front so input works from the very first frame
	# (before the awaited frame below), rather than being dead for a frame.
	_setup_input_actions()
	_normal_collision_mask = collision_mask
	_restore_level_position()
	# Peaceful hubs: no shovel, no block breaking. See PEACEFUL_SCENES.
	if PEACEFUL_SCENES.has(str(get_tree().current_scene.scene_file_path)):
		can_break = false
	await get_tree().process_frame
	_restoring_health = true
	self.health = Inventory.player_health
	_restoring_health = false
	add_to_group("mole")
	var camera := get_node_or_null("Camera2D") as Camera2D
	if camera:
		camera.zoom = Vector2(0.65, 0.65)
	_camera = camera
	_depth_label = get_parent().get_node_or_null("CanvasLayer/DepthLabel") as Label
	tilemap = get_parent().get_node_or_null("TileMap")
	_mole_light = get_node_or_null("MoleLight")
	if _mole_light:
		_mole_light_base_energy = _mole_light.energy
		_mole_light_base_scale = _mole_light.texture_scale
	# A level that arrives silent is faded out rather than started, and the gate
	# lives here rather than on something in the scene: the await above pushes
	# this past every scene node's _ready, so a stop issued from one would already
	# have been undone by the start that follows it here. Also stops the bed
	# carried over from the previous level, which start() would otherwise skip
	# because it reuses an existing player.
	if LevelData.starts_silent(str(get_tree().current_scene.scene_file_path)):
		LevelMusic.stop()
	else:
		LevelMusic.start()
	Inventory.initialize()
	Inventory.selected_slot_changed.connect(_on_selected_slot_changed)
	Inventory.selected_slot = 0
	_setup_held_item_sprites()
	_setup_grapple_visuals()
	Engine.time_scale = GAME_SPEED
	if AudioServer.get_bus_effect_count(0) == 0:
		AudioServer.add_bus_effect(0, AudioEffectReverb.new())
	_reverb = AudioServer.get_bus_effect(0, 0) as AudioEffectReverb
	_setup_level_reverb()
	_setup_slow_ui()
	if not can_break and has_node("Weapon"):
		$Weapon.hide()
	_setup_ranged_weapon()
	_setup_outlines()
	_refresh_weapon_visibility()
	Shop.loadout_changed.connect(_refresh_weapon_visibility)
	_play_respawn_arrival()
	# Deferred so the scene root is settled: pre-warm the dirt burst ring now so
	# the first block broken in the level does not pay the particle setup.
	call_deferred("_ensure_dirt_bursts")

## A death sends the mole back to the banked respawn station, which plays the
## materialise animation. Any other way into a level is instant, so the flag is
## read-and-cleared: only the station actually being arrived at sees it.
##
## Deliberately not awaited - _ready keeps setting the level up while the
## animation plays.
func _play_respawn_arrival() -> void:
	# A playtest never arrives from a banked pad: it starts a level, and its own
	# checkpoint lives inside the run. Leave the campaign's pending flag alone.
	if playtest:
		return
	if not Progress.take_respawn_pending():
		return
	var station := get_tree().get_first_node_in_group("respawn_station")
	if station != null and station.has_method("spawn_mole_in"):
		station.spawn_mole_in(self)

## Restores the position the mole had when it last left this level, if any, so
## re-entering a level drops the player back where they exited. Scenes listed in
## DEFAULT_SPAWN_SCENES opt out and always start from their own spawn point.
func _restore_level_position() -> void:
	var cs := get_tree().current_scene
	if cs == null:
		return
	if cs.scene_file_path in DEFAULT_SPAWN_SCENES:
		return
	var saved = Inventory.get_level_return_position(cs.scene_file_path)
	if saved is Vector2:
		global_position = saved as Vector2
		var cam := get_node_or_null("Camera2D") as Camera2D
		if cam:
			cam.reset_smoothing()

## Registers all keyboard/mouse bindings. Runs once per session (the InputMap is
## global and persists across level changes). Keys are bound by physical_keycode
## (physical key position) instead of keycode, so WASD/E/1-3 work on non-US
## keyboard layouts (AZERTY, QWERTZ, ...) where the same physical key produces a
## different character.
func _setup_input_actions() -> void:

	if not InputMap.has_action("swap_weapon"):
		InputMap.add_action("swap_weapon")
		var ev_q = InputEventKey.new()
		ev_q.physical_keycode = KEY_Q
		InputMap.action_add_event("swap_weapon", ev_q)

	if InputMap.has_action("dig_dash"):
		return

	var ev_w = InputEventKey.new()
	ev_w.physical_keycode = KEY_W
	InputMap.action_add_event("ui_accept", ev_w)

	var ev_up = InputEventKey.new()
	ev_up.physical_keycode = KEY_UP
	InputMap.action_add_event("ui_accept", ev_up)

	var ev_space = InputEventKey.new()
	ev_space.physical_keycode = KEY_SPACE
	InputMap.action_add_event("ui_accept", ev_space)

	var ev_a = InputEventKey.new()
	ev_a.physical_keycode = KEY_A
	InputMap.action_add_event("ui_left", ev_a)

	var ev_d = InputEventKey.new()
	ev_d.physical_keycode = KEY_D
	InputMap.action_add_event("ui_right", ev_d)

	InputMap.add_action("dig_dash")
	var ev_shift = InputEventKey.new()
	ev_shift.physical_keycode = KEY_SHIFT
	InputMap.action_add_event("dig_dash", ev_shift)

	if not InputMap.has_action("dig_slash"):
		InputMap.add_action("dig_slash")
		var ev_click = InputEventMouseButton.new()
		ev_click.button_index = MOUSE_BUTTON_LEFT
		InputMap.action_add_event("dig_slash", ev_click)

	_setup_inventory_actions()

func _setup_inventory_actions() -> void:
	var keys := [KEY_1, KEY_2, KEY_3, KEY_4]
	var actions := ["inventory_1", "inventory_2", "inventory_3", "inventory_4"]
	for i in 4:
		if not InputMap.has_action(actions[i]):
			InputMap.add_action(actions[i])
			var ev = InputEventKey.new()
			ev.physical_keycode = keys[i]
			InputMap.action_add_event(actions[i], ev)

func _is_on_frozen_tile() -> bool:
	if tilemap == null:
		return false
	var feet_pos: Vector2 = global_position + Vector2(0, 30.0)
	var tile_pos: Vector2i = tilemap.local_to_map(tilemap.to_local(feet_pos))
	return FrozenTiles.is_frozen(tile_pos)

const HOLD_ITEM_ORBIT_RADIUS := 60.0
const HOLD_ITEM_SCALE := 0.8

func _setup_held_item_sprites() -> void:
	var bomb_tex := preload("res://scenes/bomb.webp")
	var bomb_sprite := Sprite2D.new()
	bomb_sprite.name = "HeldBomb"
	bomb_sprite.texture = bomb_tex
	bomb_sprite.scale = Vector2(HOLD_ITEM_SCALE, HOLD_ITEM_SCALE)
	bomb_sprite.z_index = 2
	bomb_sprite.hide()
	add_child(bomb_sprite)
	_held_sprites["HeldBomb"] = bomb_sprite

	var drill_tex := preload("res://drill.webp")
	var drill_sprite := Sprite2D.new()
	drill_sprite.name = "HeldDrill"
	drill_sprite.texture = drill_tex
	drill_sprite.scale = Vector2(HOLD_ITEM_SCALE, HOLD_ITEM_SCALE)
	drill_sprite.z_index = 2
	drill_sprite.hide()
	add_child(drill_sprite)
	_held_sprites["HeldDrill"] = drill_sprite

	var ice_sprite := Sprite2D.new()
	ice_sprite.name = "HeldIceBomb"
	ice_sprite.texture = preload("res://sprites/icebomb.png")
	ice_sprite.scale = Vector2(HOLD_ITEM_SCALE, HOLD_ITEM_SCALE)
	ice_sprite.z_index = 2
	ice_sprite.hide()
	add_child(ice_sprite)
	_held_sprites["HeldIceBomb"] = ice_sprite

func _aim_pos() -> Vector2:
	return get_global_mouse_position()

func _aim_direction() -> Vector2:
	var to_mouse := _aim_pos() - global_position
	if to_mouse.length_squared() < 0.0001:
		return Vector2.RIGHT
	return to_mouse.normalized()

## Starts a held throw: the item is not spent yet. The dotted path follows the
## cursor until the button comes back up, and _finish_throw_aim() launches it.
func _begin_throw_aim(slot: int, item_name: String) -> void:
	_aiming_throw = true
	_aim_slot = slot
	_aim_item_name = item_name
	if _aim_preview == null or not is_instance_valid(_aim_preview):
		_aim_preview = AimPreview.new()
		_aim_preview.name = "ThrowAimPreview"
		_aim_preview.top_level = true
		_aim_preview.z_index = 40
		get_parent().add_child(_aim_preview)
		_aim_preview.global_position = Vector2.ZERO
	_update_throw_aim()

func _cancel_throw_aim() -> void:
	_aiming_throw = false
	_aim_slot = -1
	_aim_item_name = ""
	if _aim_preview != null and is_instance_valid(_aim_preview):
		_aim_preview.queue_free()
	_aim_preview = null

func _throw_aim_blocked() -> bool:
	return _dying or _gliding_to_next_scene or DialogueBox.is_open() \
			or is_digging or is_tunneling or is_ground_pounding

## Rebuilds the dotted path every frame while the button is down. Everything
## that would invalidate the throw (selection lost, dialogue open, death, scene
## change, digging) cancels the aim instead of silently throwing later.
func _update_throw_aim() -> void:
	if not _aiming_throw:
		return
	# A pause menu or lost focus can eat the release event. Once the button is
	# genuinely up again, drop the preview instead of leaving it stuck on screen;
	# a deliberate cancel is safer than throwing when play resumes.
	if not _left_mouse_down:
		_cancel_throw_aim()
		return
	if _throw_aim_blocked():
		_cancel_throw_aim()
		return
	var slot := Inventory.selected_slot
	if slot != _aim_slot or slot < 0 or slot >= Inventory.slots.size():
		_cancel_throw_aim()
		return
	var item: ItemData = Inventory.slots[slot]
	if item == null or item.item_name != _aim_item_name:
		_cancel_throw_aim()
		return
	if _aim_preview == null or not is_instance_valid(_aim_preview):
		return
	_aim_preview.call("show_path", _build_aim_path(_aim_item_name), _preview_colour(_aim_item_name))

func _finish_throw_aim() -> void:
	if not _aiming_throw:
		return
	var slot := _aim_slot
	var item_name := _aim_item_name
	_cancel_throw_aim()
	if _throw_aim_blocked():
		return
	if slot < 0 or slot >= Inventory.slots.size() or Inventory.selected_slot != slot:
		return
	var item: ItemData = Inventory.slots[slot]
	if item == null or item.item_name != item_name:
		return
	match item_name:
		"Bomb":
			_throw_bomb()
		"Ice Bomb":
			_throw_ice_bomb()
		"Drill":
			_deploy_drill()
		"Golden Bomb":
			_launch_custom(GoldenBomb)
		"Spark Bomb":
			_launch_custom(SparkBomb)
		"Mine":
			_launch_custom(Mine)
		"Stink Bomb":
			_launch_custom(StinkBomb)
		"Flare":
			_launch_custom(Flare)
		"Coal Lump":
			_launch_custom(CoalLump)
		"Bounce Mushroom":
			if Inventory.use_item(slot):
				_deploy_mushroom()

func _build_aim_path(item_name: String) -> PackedVector2Array:
	if item_name == "Drill":
		# The drill chews through blocks, so its preview ignores terrain and runs
		# the full one-second burst.
		return _straight_preview(global_position + THROW_START_OFFSET, _aim_direction(), DRILL_PREVIEW_SPEED * DRILL_PREVIEW_TIME)
	if item_name == "Bounce Mushroom":
		var direction := _aim_direction()
		var start := global_position + direction * MUSHROOM_PREVIEW_FORWARD + MUSHROOM_PREVIEW_LIFT
		return _ballistic_preview(start, direction * MUSHROOM_PREVIEW_SPEED, Vector2(0, MUSHROOM_PREVIEW_GRAVITY), MUSHROOM_PREVIEW_TIME)
	# Everything else thrown shares the player-bomb launch and gravity.
	return _ballistic_preview(global_position + THROW_START_OFFSET, _aim_direction() * THROW_SPEED, _aim_gravity(), BOMB_PREVIEW_TIME)

func _aim_gravity() -> Vector2:
	var magnitude := float(ProjectSettings.get_setting("physics/2d/default_gravity", 980.0))
	var direction: Vector2 = ProjectSettings.get_setting("physics/2d/default_gravity_vector", Vector2.DOWN)
	if direction == Vector2.ZERO:
		direction = Vector2.DOWN
	return direction.normalized() * magnitude

func _straight_preview(start: Vector2, direction: Vector2, length: float) -> PackedVector2Array:
	return PackedVector2Array([start, start + direction * length])

func _ballistic_preview(start: Vector2, initial_velocity: Vector2, gravity: Vector2, max_time: float) -> PackedVector2Array:
	var points := PackedVector2Array([start])
	var position := start
	var velocity := initial_velocity
	const STEP := 1.0 / 60.0
	var travelled := 0.0
	for _i in maxi(1, int(max_time / STEP)):
		var previous := position
		position += velocity * STEP + gravity * (0.5 * STEP * STEP)
		velocity += gravity * STEP
		if travelled > 12.0:
			var hit = _first_solid_point(previous, position)
			if hit != null:
				points.append(hit as Vector2)
				break
		points.append(position)
		travelled += previous.distance_to(position)
		if travelled >= AIM_PREVIEW_MAX_RANGE:
			break
	return points

func _first_solid_point(from: Vector2, to: Vector2) -> Variant:
	var distance := from.distance_to(to)
	if distance <= 0.0:
		return null
	var samples := maxi(1, int(ceil(distance / 20.0)))
	for i in range(1, samples + 1):
		var point := from.lerp(to, float(i) / samples)
		if _aim_point_is_solid(point):
			return point
	return null

func _aim_point_is_solid(point: Vector2) -> bool:
	if tilemap == null:
		return false
	var tile := tilemap.local_to_map(tilemap.to_local(point))
	return tilemap.get_cell_source_id(0, tile) != -1

func _preview_colour(item_name: String) -> Color:
	match item_name:
		"Ice Bomb":
			return Color(0.55, 0.92, 1.0)
		"Drill":
			return Color(1.0, 0.9, 0.35)
		"Golden Bomb":
			return Color(1.0, 0.8, 0.25)
		"Spark Bomb":
			return Color(0.65, 0.85, 1.0)
		"Mine":
			return Color(0.72, 0.72, 0.78)
		"Stink Bomb":
			return Color(0.55, 0.9, 0.45)
		"Flare":
			return Color(1.0, 0.55, 0.2)
		"Coal Lump":
			return Color(0.82, 0.72, 0.58)
		"Bounce Mushroom":
			return Color(0.95, 0.65, 0.8)
		_:
			return Color(1.0, 0.62, 0.3)

func _is_aimed_item(item_name: String) -> bool:
	return item_name in AIMED_ITEMS

func _press_on_blocking_control(pos: Vector2) -> bool:
	# Hover is refreshed by mouse motion, so a touch tap (or a click that moved
	# and pressed in one frame) can reach _input before gui_get_hovered_control
	# knows where it landed. Walk the visible Controls and hit-test the event
	# position instead: any STOP control under it would consume the click, and
	# throwing over a hotbar slot would both spend the item and swallow the
	# slot press.
	for node in get_tree().root.find_children("*", "Control", true, false):
		var control := node as Control
		if control == null or not control.is_visible_in_tree():
			continue
		if control.mouse_filter == Control.MOUSE_FILTER_STOP and control.get_global_rect().has_point(pos):
			return true
	return false

func _notification(what: int) -> void:
	# Pausing or losing the window can eat the mouse-up. Forget the held state
	# and put the preview away rather than leaving it frozen or throwing later.
	if what == NOTIFICATION_PAUSED or what == NOTIFICATION_UNPAUSED \
			or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_left_mouse_down = false
		_cancel_throw_aim()

func _process(_delta: float) -> void:
	_update_throw_aim()
	var slot := Inventory.selected_slot
	if slot < 0 or slot >= Inventory.slots.size():
		return
	var item: ItemData = Inventory.slots[slot]
	if item == null:
		return
	var sprite_name := ""
	if item.item_name == "Bomb":
		sprite_name = "HeldBomb"
	elif item.item_name == "Ice Bomb":
		sprite_name = "HeldIceBomb"
	elif item.item_name == "Golden Bomb" or item.item_name == "Mine" or item.item_name == "Coal Lump" \
			or item.item_name == "Stink Bomb" or item.item_name == "Flare" or item.item_name == "Spark Bomb":
		sprite_name = "HeldBomb"
	elif item.item_name == "Drill":
		sprite_name = "HeldDrill"
	if sprite_name == "":
		return
	var sprite: Sprite2D = _held_sprites.get(sprite_name)
	if not sprite or not sprite.visible:
		return
	match item.item_name:
		"Golden Bomb":
			sprite.modulate = Color(1.0, 0.82, 0.25, 1.0)
		"Mine":
			sprite.modulate = Color(0.62, 0.62, 0.68, 1.0)
		"Coal Lump":
			sprite.modulate = Color(0.3, 0.27, 0.24, 1.0)
		"Stink Bomb":
			sprite.modulate = Color(0.45, 0.85, 0.35, 1.0)
		"Flare":
			sprite.modulate = Color(1.0, 0.55, 0.2, 1.0)
		"Spark Bomb":
			sprite.modulate = Color(0.65, 0.85, 1.15, 1.0)
		_:
			sprite.modulate = Color.WHITE
	var mouse_dir := (_aim_pos() - global_position).normalized()
	if mouse_dir == Vector2.ZERO:
		mouse_dir = Vector2.RIGHT
	sprite.position = mouse_dir * HOLD_ITEM_ORBIT_RADIUS
	sprite.rotation = mouse_dir.angle()

func _on_selected_slot_changed(slot: int) -> void:
	_update_held_item()

## The flyswatter has no hold sprite: while it is equipped the cursor itself is
## the swatter, and any other state puts the normal cursor back.
const FLYSWATTER_SHEET := preload("res://sprites/flyswatter.png")
const FLYSWATTER_CURSOR_SIZE := 192
const FLYSWATTER_CURSOR_HOTSPOT := Vector2(52, 76)
const FlyswatterScene := preload("res://scenes/flyswatter.tscn")
static var _flyswatter_cursor: ImageTexture = null

func _set_flyswatter_cursor(active: bool) -> void:
	if not active:
		Input.set_custom_mouse_cursor(null, Input.CURSOR_ARROW)
		return
	if _flyswatter_cursor == null:
		var img := FLYSWATTER_SHEET.get_image()
		if img == null:
			return
		img.decompress()
		var frame := img.get_region(Rect2i(0, 0, 600, 600))
		frame.resize(FLYSWATTER_CURSOR_SIZE, FLYSWATTER_CURSOR_SIZE, Image.INTERPOLATE_LANCZOS)
		_flyswatter_cursor = ImageTexture.create_from_image(frame)
	Input.set_custom_mouse_cursor(_flyswatter_cursor, Input.CURSOR_ARROW, FLYSWATTER_CURSOR_HOTSPOT)

func _use_flyswatter(at: Vector2) -> void:
	var swatter := FlyswatterScene.instantiate()
	get_parent().add_child(swatter)
	swatter.global_position = at

func _exit_tree() -> void:
	_set_flyswatter_cursor(false)

func _update_held_item() -> void:
	var held_slot := Inventory.selected_slot
	var held: ItemData = Inventory.slots[held_slot] if held_slot >= 0 and held_slot < Inventory.slots.size() else null
	_set_flyswatter_cursor(held != null and held.item_name == "Flyswatter")
	if is_digging or is_tunneling:
		return

	var slot := Inventory.selected_slot
	var item: ItemData = Inventory.slots[slot] if slot >= 0 and slot < Inventory.slots.size() else null
	# The melee tool is the default action: it stays active whenever nothing
	# usable is equipped (no slot selected, or the selected slot is empty after
	# the item was consumed). Otherwise consuming a bomb/drill/potion would leave
	# the player unable to dig or attack until they re-press a hotbar key.
	var melee_active := slot == 0 or item == null

	if has_node("Weapon"):
		$Weapon.visible = melee_active and Inventory.slots[0] != null and can_break and not Shop.ranged_active
	if has_node("RangedWeapon"):
		$RangedWeapon.visible = Shop.ranged_active and Shop.has_ranged_weapon()

	if has_node("HeldBomb"):
		$HeldBomb.visible = (item != null and item.item_name in ["Bomb", "Golden Bomb", "Mine", "Coal Lump", "Stink Bomb", "Flare", "Spark Bomb"])
	if has_node("HeldIceBomb"):
		$HeldIceBomb.visible = (item != null and item.item_name == "Ice Bomb")
	if has_node("HeldDrill"):
		$HeldDrill.visible = (item != null and item.item_name == "Drill")

## Beige see-through outlines of the mole and its shovel, drawn above the world
## so they stay readable behind terrain (see player_outline.gd).
func _setup_outlines() -> void:
	# Layer 2 sits above the world canvas (and its cave CanvasModulate) and the
	# vignette on layer 1, but below the HUD layers (3 and up). It follows the
	# camera like the world does.
	var layer := CanvasLayer.new()
	layer.name = "OutlineLayer"
	layer.layer = 2
	layer.follow_viewport_enabled = true
	add_child(layer)
	var outline_script: Script = preload("res://scripts/player_outline.gd")
	if has_node("AnimatedSprite2D"):
		outline_script.new().attach($AnimatedSprite2D, layer)
	if has_node("Weapon/Sprite2D"):
		outline_script.new().attach($Weapon/Sprite2D, layer)

func _setup_ranged_weapon() -> void:
	if has_node("RangedWeapon"):
		return
	var ranged_script: Script = preload("res://scripts/ranged_weapon.gd")
	var w := Shop.get_ranged()
	if w and w.id == "wizard_staff":
		ranged_script = preload("res://scripts/wizard_staff.gd")
	var rw: Node2D = ranged_script.new()
	rw.name = "RangedWeapon"
	rw.position = Vector2(0, -40)
	rw.z_index = 1
	add_child(rw)
	rw.visible = false

func _refresh_weapon_visibility() -> void:
	if is_digging or is_tunneling:
		return
	_ensure_ranged_weapon_script()
	_update_held_item()

func _ensure_ranged_weapon_script() -> void:
	var w := Shop.get_ranged()
	if w == null:
		return
	var desired: Script = preload("res://scripts/ranged_weapon.gd")
	if w.id == "wizard_staff":
		desired = preload("res://scripts/wizard_staff.gd")
	var node := get_node_or_null("RangedWeapon")
	if node and node.get_script() == desired:
		return
	if node:
		node.name = "RangedWeapon_old"
		node.queue_free()
	_setup_ranged_weapon()

const SURFACE_Y := 850.0
var _reverb: AudioEffectReverb = null
var _camera: Camera2D = null
var _depth_label: Label = null
var _last_depth := -1
var _held_sprites: Dictionary = {}
var _tunnel_broken_tiles: Array[Vector2i] = []
var _dirt_ramp: GradientTexture1D = null
var _dash_strike_scan_cooldown := 0.0

func update_depth_display() -> void:
	var depth := maxi(0, int(maxf(0.0, global_position.y - SURFACE_Y)))
	if _depth_label and depth != _last_depth:
		_last_depth = depth
		_depth_label.text = "Depth: %dm" % depth

func _setup_level_reverb() -> void:
	if not _reverb:
		return
	var path := get_tree().current_scene.scene_file_path
	var info := LevelData.get_info(path)
	var level := info.get("number", 1) as int
	var t := clampf((level - 1) / 8.0, 0.0, 1.0)
	_reverb.wet = SFX.REVERB_BASE_WET + t * 0.5
	_reverb.room_size = SFX.REVERB_BASE_ROOM_SIZE + t * 0.7

## Latches the movement the mole is making right now so it keeps playing out
## through the closing circle. Only ever called by a scene transition, on the
## level being left - the level being entered starts from its own spawn.
func glide_into_next_scene() -> void:
	_cancel_throw_aim()
	_glide_direction = Input.get_axis("ui_left", "ui_right")
	_gliding_to_next_scene = true

func _physics_process(delta: float) -> void:
	collision_mask = _normal_collision_mask

	if _dying:
		_death_fall(delta)
		return

	# Player input is dead from here to the scene swap: whatever the mole was
	# doing when the transition began is what keeps playing out.
	var taking_input := not _gliding_to_next_scene

	if not grapple_active and not is_on_floor():
		velocity.y += AIR_GRAVITY * delta
		if taking_input and Input.is_action_pressed("ui_down"):
			velocity.y = minf(velocity.y, FAST_FALL_SPEED)

	_handle_inventory_input()

	_handle_grapple(delta)
	if grapple_active:
		_sprite.play("jumpbold")
		_sprite.flip_v = velocity.y > 0
		_sprite.rotation = lerp_angle(_sprite.rotation, 0.0, 0.15)
		update_depth_display()
		_update_camera_position(delta)
		return

	if is_digging:
		velocity.x = move_toward(velocity.x, 0, FRICTION * delta)
		move_and_slide()
		was_on_floor = is_on_floor()
		_update_camera_position(delta)
		return
	elif is_tunneling:
		velocity.x = tunnel_direction * TUNNEL_SPEED
		move_and_slide()
		_dash_ability_strike()
		if tilemap:
			var broken_tiles := _tunnel_broken_tiles
			broken_tiles.clear()
			for i in get_slide_collision_count():
				var collision = get_slide_collision(i)
				var collider = collision.get_collider()
				if collider is TileMap:
					var tm := collider as TileMap
					var contact: Vector2 = collision.get_position()
					var nudged: Vector2 = contact + collision.get_normal() * -8.0
					var tile_pos: Vector2i = tm.local_to_map(tm.to_local(nudged))
					if tile_pos not in broken_tiles:
						broken_tiles.append(tile_pos)
						if tm.get_cell_source_id(0, tile_pos) != -1:
							TileBreakSFX.break_tile(tm, tile_pos, get_parent())
						else:
							TileBreakSFX.break_decoration_tile(tm, tile_pos, get_parent())
						spawn_dirt_particles(contact)
				elif TileBreakSFX.break_opened_chest_from_node(collider):
					spawn_dirt_particles(collision.get_position())
			var front_pos: Vector2 = global_position + Vector2(tunnel_direction * 40.0, 0.0)
			var front_tile: Vector2i = tilemap.local_to_map(tilemap.to_local(front_pos))
			if front_tile not in broken_tiles and tilemap.get_cell_source_id(0, front_tile) != -1:
				TileBreakSFX.break_tile(tilemap, front_tile, get_parent())
				spawn_dirt_particles(tilemap.to_global(tilemap.map_to_local(front_tile)))
			if tunnel_gloves_active:
				for extra_dy in [-1, 1]:
					var side := Vector2i(front_tile.x, front_tile.y + extra_dy)
					if side not in broken_tiles and tilemap.get_cell_source_id(0, side) != -1:
						TileBreakSFX.break_tile(tilemap, side, get_parent())
						spawn_dirt_particles(tilemap.to_global(tilemap.map_to_local(side)))
		was_on_floor = is_on_floor()
		_update_camera_position(delta)
		return

	if is_ground_pounding:
		velocity.x = move_toward(velocity.x, 0, FRICTION * delta)
		velocity.y = minf(velocity.y + AIR_GRAVITY * delta * 1.5, GROUND_POUND_SPEED)
		move_and_slide()
		was_on_floor = is_on_floor()
		if is_on_floor():
			_complete_ground_pound()
		_update_camera_position(delta)
		return

	if taking_input and Input.is_action_just_pressed("dig_dash") and can_break:
		if is_on_floor():
			start_dig_dash()
		else:
			start_ground_pound()
		_update_camera_position(delta)
		return

	if is_on_floor():
		_coyote_timer = ComboManager.get_coyote_time()
	else:
		_coyote_timer -= delta

	var direction := Input.get_axis("ui_left", "ui_right") if taking_input else _glide_direction

	if Shop.has_wall_jump():
		_wall_jump_lock_timer = maxf(0.0, _wall_jump_lock_timer - delta)
		if is_on_floor():
			_wall_coyote_timer = 0.0
		elif is_on_wall() and _wall_jump_lock_timer <= 0.0:
			var toward_wall := -signf(get_wall_normal().x)
			if signf(direction) == toward_wall:
				_wall_coyote_timer = WALL_COYOTE_TIME
				_wall_coyote_dir = toward_wall
				# Holding into the wall slides the mole down it at a crawl instead of
				# pinning it in place, so you can ride a wall down safely and a wall
				# is never a place to get stranded. The downward guard keeps a wall
				# jump's own upward kick from being cancelled out on the way off.
				if velocity.y > 0.0:
					velocity.y = minf(velocity.y, WALL_SLIDE_MAX_FALL)
		else:
			_wall_coyote_timer = maxf(0.0, _wall_coyote_timer - delta)

	var can_jump := is_on_floor() or _coyote_timer > 0.0
	var can_wall_jump := Shop.has_wall_jump() and not can_jump \
			and _wall_jump_lock_timer <= 0.0 and _wall_coyote_timer > 0.0 \
			and not _is_touching_unbreakable_wall()
	if climbing_talons_active and is_on_wall() and direction != 0 \
			and signf(direction) == -signf(get_wall_normal().x) and velocity.y > 0.0:
		velocity.y = 0.0
	var stick_jump: bool = Engine.get_meta(&"stick_jump_held", false)
	var jump_pressed: bool = Input.is_action_just_pressed("ui_accept") \
			or (stick_jump and Input.is_action_pressed("ui_accept"))
	if taking_input and jump_pressed and can_wall_jump:
		velocity.y = WALL_JUMP_VELOCITY
		velocity.x = -_wall_coyote_dir * WALL_JUMP_PUSHBACK
		_jump_held = true
		_wall_jump_lock_timer = WALL_JUMP_LOCK_TIME
		_wall_coyote_timer = 0.0
		SFX.play("jump", global_position, -12.0, 0.25)
		TutorialEvents.wall_jump_done.emit()
		is_sideways_jump = true
		air_time = 1.0
		launched_from_jump = true
	# Holding jump keeps hopping: the mole jumps again the moment it lands.
	# Wall jumps still want a fresh press, so a held button does not climb walls.
	elif taking_input and (jump_pressed or Input.is_action_pressed("ui_accept")) and can_jump:
		velocity.y = JUMP_VELOCITY
		_jump_held = true
		_coyote_timer = 0.0
		SFX.play("jump", global_position, -12.0)
		spawn_mole_hole()
		# Kick a little dirt out from under the mole as it launches, so the jump
		# reads as pushing off the ground rather than just floating upward.
		_spawn_dust_puff(0.3)
		var direction_at_jump := Input.get_axis("ui_left", "ui_right")
		is_sideways_jump = direction_at_jump != 0
		air_time = 1.0
		launched_from_jump = true

	if taking_input and Input.is_action_just_released("ui_accept"):
		_jump_held = false
		if velocity.y < 0:
			velocity.y *= JUMP_CUT_MULTIPLIER

	var effective_speed := SPEED * ComboManager.get_speed_multiplier()
	if speed_boost_active:
		effective_speed *= 1.4
	if slow_timer > 0.0:
		effective_speed *= 0.4

	var on_ice := is_on_floor() and _is_on_frozen_tile()

	if direction:
		var accel = ACCELERATION if is_on_floor() else ACCELERATION * 0.6
		if on_ice:
			accel = ICE_ACCELERATION
		velocity.x = move_toward(velocity.x, direction * effective_speed, accel * delta)
		_sprite.flip_h = direction < 0
	else:
		var friction = FRICTION if is_on_floor() else AIR_FRICTION
		if on_ice:
			friction = ICE_FRICTION
		velocity.x = move_toward(velocity.x, 0, friction * delta)

	if not is_on_floor() and not is_sideways_jump and direction != 0:
		is_sideways_jump = true

	var landing_speed := absf(velocity.y)
	move_and_slide()
	if is_on_floor() and not was_on_floor:
		var landing_impact := minf(landing_speed / GROUND_POUND_SPEED, 1.0)
		velocity.y = 0.0
		SFX.play("land", global_position, lerpf(-16.0, -8.0, landing_impact), 0.12)
		_spawn_dust_puff(landing_impact)
		_squash_landing(landing_impact)
		remove_mole_hole()
		is_sideways_jump = false
		air_time = 0.0
		launched_from_jump = false
		_jump_held = false
	was_on_floor = is_on_floor()
	_push_rocks()
	if mol_dozer_active:
		_dozer_ram()
	if not is_on_floor() and not launched_from_jump:
		air_time += delta

	_update_slow(delta)

	update_depth_display()
	_update_camera_position(delta)

	if hurt_anim_time_left > 0.0:
		hurt_anim_time_left = maxf(0.0, hurt_anim_time_left - delta)
		_sprite.flip_v = false
		_sprite.rotation = lerp_angle(_sprite.rotation, 0.0, 0.25)
		if is_on_floor() or (not launched_from_jump and air_time <= MIDAIR_SPRITE_DELAY):
			_sprite.play("hurtground")
		else:
			_sprite.play("hurt")
	elif not is_on_floor() and (launched_from_jump or air_time > MIDAIR_SPRITE_DELAY):
		if is_sideways_jump:
			_sprite.play("sidewaysjumpbold")
			_sprite.flip_v = false
			var target_angle = atan2(velocity.y, abs(velocity.x))
			target_angle = clamp(target_angle, -PI / 4, PI / 4)
			if _sprite.flip_h:
				target_angle = -target_angle
			_sprite.rotation = lerp_angle(_sprite.rotation, target_angle, 0.15)
		else:
			_sprite.play("jumpbold")
			_sprite.flip_v = velocity.y > 0
			_sprite.rotation = lerp_angle(_sprite.rotation, 0.0, 0.15)
	else:
		_sprite.flip_v = false
		_sprite.rotation = lerp_angle(_sprite.rotation, 0.0, 0.3)
		if direction != 0:
			_sprite.play("walkbold")
		else:
			_sprite.play("idlebold")

func _is_touching_unbreakable_wall() -> bool:
	if tilemap == null or not is_on_wall():
		return false
	for i in get_slide_collision_count():
		var collision := get_slide_collision(i)
		if collision.get_collider() is TileMap:
			var tm := collision.get_collider() as TileMap
			var probe: Vector2 = collision.get_position() + collision.get_normal() * -10.0
			var tile_pos: Vector2i = tm.local_to_map(tm.to_local(probe))
			if tm.get_cell_source_id(0, tile_pos) == -1:
				continue
			var tile_data := tm.get_cell_tile_data(0, tile_pos)
			if tile_data != null and (tile_data.get_custom_data("bedrock") as bool):
				return true
	return false

func _input(event: InputEvent) -> void:
	if event.is_action_pressed("swap_weapon") and not event.echo:
		if Shop.has_ranged_weapon():
			# The active weapon lives on Shop so the HUD and this mole (and the
			# next scene's mole) all read the same value. loadout_changed refreshes
			# the held sprite down here and the weapon slot up in the HUD.
			Shop.ranged_active = not Shop.ranged_active
			Shop.loadout_changed.emit()
			SFX.play_ui("ui_click", -12.0, 1.2)
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_left_mouse_down = event.pressed
		if not event.pressed:
			# The throw waits for the button to come back up so the dotted path
			# has time to follow the cursor. A quick tap still throws normally.
			if _aiming_throw:
				_finish_throw_aim()
				get_viewport().set_input_as_handled()
			return
		# Reading and fighting at the same time is not a thing. NPC conversations
		# keep the tree running on purpose, so this has to be asked of the box
		# directly rather than inherited from the pause state.
		if DialogueBox.is_open():
			return
		# Touches on the mobile controls also arrive as emulated mouse clicks;
		# they belong to the controls, not to the world.
		if MobileControls.is_over_control(event.position):
			return
		# Buttons own presses that land on them, including the hotbar: without
		# this a click to select a bomb would throw the bomb already in hand.
		if _press_on_blocking_control(event.position):
			return
		# A press on an NPC or a chest belongs to that interactable: it must not
		# spend the held item or count as a dig_slash either. Declined only -
		# this runs in _input, ahead of _unhandled_input, and consuming the press
		# here would keep it from ever reaching the interactable itself.
		if TapInteract.is_press_on_any(event):
			return
		var slot := Inventory.selected_slot
		var item: ItemData = Inventory.slots[slot] if slot >= 0 and slot < Inventory.slots.size() else null
		if item == null:
			return
		if not can_break and (item.item_name == "Bomb" or item.item_name == "Ice Bomb" or item.item_name == "Drill" \
				or item.item_name == "Golden Bomb" or item.item_name == "Mine"):
			return
		# Aimed throws do not fire yet: the press begins the preview and the
		# release beneath this function launches the projectile.
		if _is_aimed_item(item.item_name):
			_begin_throw_aim(slot, item.item_name)
			get_viewport().set_input_as_handled()
			return
		match item.item_name:
			"Flyswatter":
				if Inventory.use_item(slot):
					Inventory.selected_slot = -1
					_use_flyswatter(_aim_pos())
				get_viewport().set_input_as_handled()
			"Vacuum Jelly":
				Inventory.use_item(slot)
				_use_vacuum()
				get_viewport().set_input_as_handled()
			"Shop Token":
				Inventory.use_item(slot)
				_use_shop_token()
				get_viewport().set_input_as_handled()
			"Shiny Lure":
				Inventory.use_item(slot)
				_deploy_lure()
				get_viewport().set_input_as_handled()
			"Compass Charm":
				Inventory.use_item(slot)
				_deploy_compass()
				get_viewport().set_input_as_handled()
			"Grub Stick":
				Inventory.use_item(slot)
				_swing_grub_stick()
				get_viewport().set_input_as_handled()
			"Grappling Hook":
				get_viewport().set_input_as_handled()
			"Holy Water":
				if health < MAX_HEALTH:
					Inventory.use_item(slot)
					heal(6)
				Inventory.selected_slot = -1
				get_viewport().set_input_as_handled()
			"Health Potion", "Miner's Rations":
				if health < MAX_HEALTH:
					Inventory.use_item(slot)
					heal(1)
				Inventory.selected_slot = -1
				get_viewport().set_input_as_handled()
			"Potted Honeycomb":
				if health < MAX_HEALTH:
					Inventory.use_item(slot)
					heal(2)
				Inventory.selected_slot = -1
				get_viewport().set_input_as_handled()

func _handle_inventory_input() -> void:
	# Held mid-conversation, a hotkey press would drink a potion or spend a bomb
	# that the player was only reading about. Not consuming is the point: an
	# item in use is gone for good.
	if DialogueBox.is_open():
		return
	# Same reasoning during a scene transition: the wipe carries the movement
	# the mole already had, and a hotkey would change it mid-circle.
	if _gliding_to_next_scene:
		return
	if Input.is_action_just_pressed("inventory_1"):
		_toggle_slot(0)
	elif Input.is_action_just_pressed("inventory_2"):
		_toggle_slot(1)
	elif Input.is_action_just_pressed("inventory_3"):
		_toggle_slot(2)
	elif Input.is_action_just_pressed("inventory_4"):
		_toggle_slot(3)

func _toggle_slot(slot: int) -> void:
	var item: ItemData = Inventory.slots[slot] if slot < Inventory.slots.size() else null
	if item == null:
		return

	if item.item_name == "Holy Water":
		if health < MAX_HEALTH:
			Inventory.use_item(slot)
			heal(6)
			return
		else:
			if Inventory.selected_slot == slot:
				Inventory.selected_slot = -1
			else:
				Inventory.selected_slot = slot
			return
	elif item.item_name == "Health Potion" or item.item_name == "Miner's Rations":
		if health < MAX_HEALTH:
			Inventory.use_item(slot)
			heal(1)
			return
		else:
			if Inventory.selected_slot == slot:
				Inventory.selected_slot = -1
			else:
				Inventory.selected_slot = slot
			return
	elif item.item_name == "Potted Honeycomb":
		if health < MAX_HEALTH:
			Inventory.use_item(slot)
			heal(2)
			return
		else:
			if Inventory.selected_slot == slot:
				Inventory.selected_slot = -1
			else:
				Inventory.selected_slot = slot
			return
	elif item.item_name == "Vacuum Jelly":
		Inventory.use_item(slot)
		_use_vacuum()
		return
	elif item.item_name == "Shop Token":
		Inventory.use_item(slot)
		_use_shop_token()
		return
	elif item.item_name == "Bounce Mushroom":
		Inventory.use_item(slot)
		_deploy_mushroom()
		return
	elif item.item_name == "Shiny Lure":
		Inventory.use_item(slot)
		_deploy_lure()
		return
	elif item.item_name == "Compass Charm":
		Inventory.use_item(slot)
		_deploy_compass()
		return
	elif item.item_name == "Grub Stick":
		Inventory.use_item(slot)
		_swing_grub_stick()
		return
	elif item.item_name == "Speed Boots":
		if not speed_boost_active:
			Inventory.use_item(slot)
			_activate_speed_boost()
		return
	elif item.item_name == "Shield":
		if not shield_active:
			Inventory.use_item(slot)
			_activate_shield()
		return
	elif item.item_name == "Lantern Charm":
		_activate_lantern(slot)
		return
	elif item.item_name == "Wax Cache":
		_activate_wax(slot)
		return
	elif _is_buff_item(item):
		if not get(_buff_flag(item.item_name)):
			Inventory.use_item(slot)
			_start_buff(_buff_flag(item.item_name), _buff_duration(item.item_name), item.item_name)
		return

	if Inventory.selected_slot == slot:
		Inventory.selected_slot = -1
	else:
		Inventory.selected_slot = slot

func _deploy_drill() -> void:
	if not Inventory.use_item(Inventory.selected_slot):
		return
	Inventory.selected_slot = -1
	var drill = drill_scene.instantiate()
	get_parent().add_child(drill)
	drill.global_position = global_position + THROW_START_OFFSET
	drill.setup(_aim_direction())

func _throw_bomb() -> void:
	if not Inventory.use_item(Inventory.selected_slot):
		return
	Inventory.selected_slot = -1
	var bomb = bomb_scene.instantiate()
	get_parent().add_child(bomb)
	bomb.global_position = global_position + THROW_START_OFFSET
	bomb.linear_velocity = _aim_direction() * THROW_SPEED
	bomb.arm()

func _throw_ice_bomb() -> void:
	if not Inventory.use_item(Inventory.selected_slot):
		return
	Inventory.selected_slot = -1
	var bomb = ice_bomb_scene.instantiate()
	get_parent().add_child(bomb)
	bomb.global_position = global_position + THROW_START_OFFSET
	bomb.linear_velocity = _aim_direction() * THROW_SPEED
	bomb.arm()

func heal(amount: float) -> bool:
	if health >= MAX_HEALTH:
		return false
	health += amount
	SFX.play("heal", global_position)
	_spawn_potion_mist()
	return true

func _spawn_potion_mist() -> void:
	var mist := CPUParticles2D.new()
	mist.emitting = true
	mist.one_shot = false
	mist.amount = 24
	mist.lifetime = 0.8
	mist.explosiveness = 0.0
	mist.direction = Vector2(0, -1)
	mist.spread = 60.0
	mist.initial_velocity_min = 40.0
	mist.initial_velocity_max = 100.0
	mist.gravity = Vector2(0, -30)
	mist.damping_min = 20.0
	mist.damping_max = 40.0
	mist.scale_amount_min = 6.0
	mist.scale_amount_max = 14.0
	mist.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	mist.emission_rect_extents = Vector2(30, 40)
	var grad := Gradient.new()
	grad.set_color(0, Color(0.3, 0.55, 1.0, 0.7))
	grad.set_color(1, Color(0.2, 0.4, 0.9, 0.0))
	mist.color_ramp = grad
	mist.z_index = 10
	add_child(mist)
	mist.position = Vector2(0, -20)

	var splash := CPUParticles2D.new()
	splash.emitting = true
	splash.one_shot = true
	splash.amount = 16
	splash.lifetime = 0.5
	splash.explosiveness = 1.0
	splash.direction = Vector2.ZERO
	splash.spread = 180.0
	splash.initial_velocity_min = 60.0
	splash.initial_velocity_max = 160.0
	splash.gravity = Vector2(0, 200)
	splash.scale_amount_min = 3.0
	splash.scale_amount_max = 8.0
	var splash_grad := Gradient.new()
	splash_grad.set_color(0, Color(0.4, 0.7, 1.0, 0.9))
	splash_grad.set_color(1, Color(0.15, 0.3, 0.8, 0.0))
	splash.color_ramp = splash_grad
	splash.z_index = 10
	add_child(splash)
	splash.position = Vector2(0, -30)

	get_tree().create_timer(1.2).timeout.connect(_stop_mist.bind(weakref(mist)))
	get_tree().create_timer(2.5).timeout.connect(_free_respawn_effects.bind(weakref(mist), weakref(splash)))

func _stop_mist(mist_ref: WeakRef) -> void:
	var m := mist_ref.get_ref() as CPUParticles2D
	if m:
		m.emitting = false

func _free_respawn_effects(mist_ref: WeakRef, splash_ref: WeakRef) -> void:
	var m := mist_ref.get_ref() as CPUParticles2D
	if m:
		m.queue_free()
	var s := splash_ref.get_ref() as CPUParticles2D
	if s:
		s.queue_free()

func _activate_speed_boost() -> void:
	speed_boost_active = true
	_sprite.modulate = Color(0.6, 0.8, 1, 1)
	await get_tree().create_timer(5.0).timeout
	speed_boost_active = false
	_sprite.modulate = Color.WHITE

func _activate_shield() -> void:
	shield_active = true
	modulate = Color(0.8, 1, 0.8, 1)
	await get_tree().create_timer(5.0).timeout
	shield_active = false
	modulate = Color.WHITE

func _update_camera_position(delta: float) -> void:
	var camera := _camera
	if camera == null:
		return
	var target_global := global_position + (_aim_pos() - global_position) * CAMERA_MOUSE_INFLUENCE

	var lookahead := velocity * CAMERA_LOOKAHEAD
	if is_digging or is_tunneling or is_ground_pounding:
		lookahead *= 0.35
	if lookahead.length() > CAMERA_LOOKAHEAD_MAX:
		lookahead = lookahead.normalized() * CAMERA_LOOKAHEAD_MAX
	target_global += lookahead

	var target_local := to_local(target_global)
	var speed_ratio := minf(velocity.length() / 1500.0, 1.0)
	var follow_speed := lerpf(CAMERA_FOLLOW_SPEED, CAMERA_FOLLOW_SPEED_FAST, speed_ratio)
	var follow_weight := clampf(follow_speed * delta, 0.0, 1.0)
	camera.position = camera.position.lerp(target_local, follow_weight)

## Shared particle material: tunneling spawns dirt every tile, so avoid
## rebuilding the ParticleProcessMaterial (and its ramp) on each burst.
static var _dirt_material: ParticleProcessMaterial = null

## Dirt bursts are pooled: a fresh GPUParticles2D per break allocated particle
## buffers mid-gameplay and freed them again a moment later - the web build
## hitches on exactly that. The ring is built once per mole and each burst is
## pre-warmed invisible at level start, so the particle setup (and, on web, the
## particle shader compile) is paid at load instead of on the first block
## broken. Breaking a block then only repositions a burst and restarts it.
const DIRT_BURST_POOL := 3
var _dirt_bursts: Array[GPUParticles2D] = []
var _dirt_burst_index := 0

func spawn_dirt_particles(world_position: Vector2) -> void:
	_ensure_dirt_bursts()
	if _dirt_bursts.is_empty():
		return
	_dirt_burst_index = _dirt_burst_index % _dirt_bursts.size()
	var dirt := _dirt_bursts[_dirt_burst_index]
	_dirt_burst_index = (_dirt_burst_index + 1) % _dirt_bursts.size()
	dirt.modulate.a = 1.0
	dirt.global_position = world_position
	dirt.restart()

func _ensure_dirt_bursts() -> void:
	# Bursts live under the scene root, so a scene change frees them - drop the
	# dead entries and rebuild.
	for i in range(_dirt_bursts.size() - 1, -1, -1):
		if not is_instance_valid(_dirt_bursts[i]):
			_dirt_bursts.remove_at(i)
	if _dirt_bursts.size() >= DIRT_BURST_POOL:
		return
	var host := get_tree().current_scene
	if host == null:
		return
	if _dirt_ramp == null:
		var fade_gradient := Gradient.new()
		fade_gradient.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
		fade_gradient.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
		_dirt_ramp = GradientTexture1D.new()
		_dirt_ramp.gradient = fade_gradient
	if _dirt_material == null:
		_dirt_material = ParticleProcessMaterial.new()
		_dirt_material.direction = Vector3(0.0, -1.0, 0.0)
		_dirt_material.spread = 70.0
		_dirt_material.gravity = Vector3(0.0, 980.0, 0.0)
		_dirt_material.initial_velocity_min = 140.0
		_dirt_material.initial_velocity_max = 260.0
		_dirt_material.scale_min = 4.0
		_dirt_material.scale_max = 8.0
		_dirt_material.color = Color(0.45, 0.30, 0.16, 1.0)
		_dirt_material.color_ramp = _dirt_ramp
	while _dirt_bursts.size() < DIRT_BURST_POOL:
		var dirt := GPUParticles2D.new()
		dirt.one_shot = true
		dirt.explosiveness = 1.0
		dirt.amount = DIRT_PARTICLE_AMOUNT
		dirt.lifetime = DIRT_PARTICLE_LIFETIME
		dirt.process_material = _dirt_material
		dirt.z_index = 5
		# The pre-warm burst is invisible but fully simulated.
		dirt.modulate.a = 0.0
		host.add_child(dirt)
		dirt.emitting = true
		_dirt_bursts.append(dirt)


func spawn_mole_hole() -> void:
	remove_mole_hole()
	mole_hole_instance = mole_hole_scene.instantiate()
	mole_hole_instance.global_position = global_position
	get_parent().add_child(mole_hole_instance)


func remove_mole_hole() -> void:
	if mole_hole_instance and is_instance_valid(mole_hole_instance):
		var hole := mole_hole_instance
		mole_hole_instance = null
		var tween := hole.create_tween()
		tween.tween_property(hole, "modulate", Color(1, 1, 1, 0), 0.35)
		tween.tween_callback(hole.queue_free)

func take_damage(amount: float, source_position: Vector2 = Vector2.ZERO, has_source: bool = false, is_projectile: bool = false) -> void:
	if invulnerable or _dash_invulnerable or Inventory.transition_invulnerable or health <= 0:
		return
	if health - amount <= 0.0 and _consume_honeycombs():
		Shop.drop_coins(global_position + Vector2(0, -40), 3, 2)
		_spawn_buff_label("HONEYCOMB SAVES YOU!")
		amount = health - 1.0
	health -= amount
	if health <= 0:
		SFX.play("death", global_position)
	else:
		SFX.play("hurt", global_position)
	invulnerable = true
	_start_invulnerability_blink()
	_damage_flash()
	hurt_anim_time_left = HURT_GROUND_DURATION if is_on_floor() else HURT_AIR_DURATION
	var knockback_direction := -1.0 if _sprite.flip_h else 1.0
	if has_source:
		knockback_direction = sign(global_position.x - source_position.x)
		if knockback_direction == 0.0:
			knockback_direction = -1.0 if _sprite.flip_h else 1.0
	if not shelled_backpack_active:
		velocity.x = knockback_direction * KNOCKBACK_X
	if is_projectile:
		screen_shake(22.0, 0.4)
		hit_freeze(0.06)
	else:
		screen_shake(12.0, 0.3)
		hit_freeze(0.04)
	get_tree().create_timer(1.0).timeout.connect(_end_invulnerability)

## Ends the run: banks the level the mole died in (so PLAY AGAIN returns there),
## tells the HUD to crack its health bar, plays the death animation, and only
## then wipes to the game over screen.
func _die() -> void:
	if _dying:
		return
	_dying = true
	_cancel_throw_aim()
	is_digging = false
	is_tunneling = false
	is_ground_pounding = false
	if grapple_active:
		_end_grapple()
	Inventory.player_health = MAX_HEALTH
	Inventory.current_level_path = get_tree().current_scene.scene_file_path
	# The HUD cracks its bar over on this signal and never un-cracks, which is
	# right for a game over screen but would leave a playtest showing a dead bar
	# after its first respawn - or a co-op player who is only out until their
	# partners reach the next level or boss fight (see Net, spectating).
	if not playtest and not Net.has_living_partner():
		Inventory.player_died.emit()
	_play_death_animation()

## The mole has no death frames, so the death is staged in code: a white flash,
## then the mole topples onto its side and stays down. Mirrors the fall that
## opens the game over screen (game_over.gd) so the two read as one sequence.
func _play_death_animation() -> void:
	set_process(false)
	set_process_input(false)
	velocity.x = 0.0

	_sprite.flip_v = false
	_sprite.rotation = 0.0
	_sprite.play("hurtground")

	var flash := create_tween()
	flash.tween_property(_sprite, "modulate", Color(6.0, 6.0, 6.0, 1.0), 0.06)
	flash.tween_property(_sprite, "modulate", Color.WHITE, 0.12)

	var topple_dir := -1.0 if _sprite.flip_h else 1.0
	var topple := create_tween().set_parallel(true)
	topple.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	topple.tween_property(_sprite, "rotation", deg_to_rad(80.0) * topple_dir, 0.35)
	topple.tween_property(_sprite, "position", Vector2(0.0, 30.0), 0.35)
	topple.tween_property(_sprite, "scale", Vector2(1.15, 0.8), 0.35)
	await topple.finished

	_spawn_dust_puff()
	await get_tree().create_timer(0.45).timeout
	_go_to_game_over()

## Keeps the corpse falling to the ground through the death animation, so a mole
## killed out of the air doesn't freeze mid-flight.
func _death_fall(delta: float) -> void:
	if is_on_floor():
		velocity = Vector2.ZERO
		return
	velocity.x = move_toward(velocity.x, 0.0, FRICTION * delta)
	velocity.y += AIR_GRAVITY * delta
	move_and_slide()

func _go_to_game_over() -> void:
	if playtest:
		died.emit()
		return
	# Co-op with a partner still standing: watch them instead of game over.
	if Net.try_spectate(self):
		return
	var transition := preload("res://scenes/scene_transition.tscn").instantiate()
	get_tree().root.add_child(transition)
	transition.change_to("res://scenes/game_over.tscn")


## Puts a dead mole back on its feet for a host that asked for a respawn instead
## of a game over screen. Undoes everything _die() and its death animation turn
## off or pose: the toppled sprite, the stopped processing and the emptied lungs.
## The health setter banks the refill and repaints the HUD, so the bar comes back
## full with the mole.
func revive_at(point: Vector2) -> void:
	if not _dying:
		return
	_dying = false
	is_digging = false
	is_tunneling = false
	is_ground_pounding = false
	velocity = Vector2.ZERO
	global_position = point
	invulnerable = false
	_stop_invulnerability_blink()
	_sprite.rotation = 0.0
	_sprite.position = Vector2.ZERO
	_sprite.scale = Vector2.ONE
	_sprite.flip_v = false
	_sprite.modulate = Color.WHITE
	_sprite.play("idlebold")
	# A death that came from a hit would otherwise keep playing the hurt frames
	# for the rest of their timer on the revived mole.
	hurt_anim_time_left = 0.0
	# The mole was moved, not walked here, so its floor memory is reset: an
	# arrival that happens to land on the ground must not read as a new landing.
	was_on_floor = true
	set_process(true)
	set_process_input(true)
	set_physics_process(true)
	health = MAX_HEALTH

func _end_invulnerability() -> void:
	invulnerable = false
	_stop_invulnerability_blink()

## Flickers the mole while the i-frames are up so it reads as "this hit did not
## count" instead of the player wondering whether they were hit at all.
func _start_invulnerability_blink() -> void:
	_stop_invulnerability_blink()
	var tween := create_tween().set_loops()
	tween.tween_property(_sprite, "modulate:a", 0.35, 0.09).set_trans(Tween.TRANS_SINE)
	tween.tween_property(_sprite, "modulate:a", 1.0, 0.09).set_trans(Tween.TRANS_SINE)
	_sprite.set_meta("iframe_blink_tween", tween)

func _stop_invulnerability_blink() -> void:
	var tween: Tween = null
	if _sprite.has_meta("iframe_blink_tween"):
		tween = _sprite.get_meta("iframe_blink_tween") as Tween
	if tween and tween.is_valid():
		tween.kill()
	_sprite.set_meta("iframe_blink_tween", null)
	_sprite.modulate.a = 1.0

func _damage_flash() -> void:
	var canvas_layer := CanvasLayer.new()
	canvas_layer.layer = 90
	add_child(canvas_layer)
	var flash := ColorRect.new()
	flash.color = Color(0.8, 0.05, 0.05, 0.3)
	flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	canvas_layer.add_child(flash)
	var tween := create_tween()
	tween.tween_property(flash, "color:a", 0.0, 0.25).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_callback(canvas_layer.queue_free)

## A short-lived puff of dirt. Used on takeoff, landing, and the death topple;
## `impact` scales the particle count and launch speed.
func _spawn_dust_puff(impact: float = 0.0) -> void:
	var dust := CPUParticles2D.new()
	dust.emitting = true
	dust.one_shot = true
	dust.amount = 8 + roundi(impact * 14.0)
	dust.lifetime = 0.35
	dust.explosiveness = 1.0
	dust.direction = Vector2(0, -1)
	dust.spread = 70.0
	dust.initial_velocity_min = lerpf(30.0, 100.0, impact)
	dust.initial_velocity_max = lerpf(80.0, 260.0, impact)
	dust.gravity = Vector2(0, 200)
	dust.scale_amount_min = 3.0
	dust.scale_amount_max = 7.0
	var grad := Gradient.new()
	grad.set_color(0, Color(0.55, 0.4, 0.25, 0.6))
	grad.set_color(1, Color(0.45, 0.3, 0.16, 0.0))
	dust.color_ramp = grad
	dust.z_index = 5
	get_parent().add_child(dust)
	dust.global_position = global_position + Vector2(0, 10)
	get_tree().create_timer(0.8).timeout.connect(dust.queue_free)

func _squash_landing(impact: float) -> void:
	var strength := clampf(impact, 0.0, 1.0)
	var base_scale_y := float(_sprite.get_meta("landing_base_scale_y", _sprite.scale.y))
	_sprite.set_meta("landing_base_scale_y", base_scale_y)
	var old_tween: Tween = null
	if _sprite.has_meta("landing_tween"):
		old_tween = _sprite.get_meta("landing_tween") as Tween
	if old_tween and old_tween.is_valid():
		old_tween.kill()
	var tween := _sprite.create_tween()
	_sprite.set_meta("landing_tween", tween)
	tween.tween_property(_sprite, "scale:y", base_scale_y * (1.0 - 0.16 * strength), 0.06).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(_sprite, "scale:y", base_scale_y, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

func hit_freeze(duration: float) -> void:
	Engine.time_scale = 0.05
	await get_tree().create_timer(duration * 0.05).timeout
	Engine.time_scale = GAME_SPEED

func screen_shake(intensity: float, duration: float) -> void:
	var camera := _shake_camera()
	if not camera:
		return
	var magnitude := intensity * 0.2 * maxf(0.75, intensity / 10.0)
	# The tween rides the shaken camera rather than the mole, so shakes keep
	# running while the mole itself is frozen by a cutscene.
	var tween := camera.create_tween()
	var steps := 10
	var step_time := duration / steps
	for i in steps:
		var offset := Vector2(randf_range(-magnitude, magnitude), randf_range(-magnitude, magnitude))
		magnitude *= 0.9
		tween.tween_property(camera, "offset", offset, step_time).set_trans(Tween.TRANS_SINE)
	tween.tween_property(camera, "offset", Vector2.ZERO, step_time).set_trans(Tween.TRANS_SINE)

## The camera the player is actually looking through. Scripted sequences swap in
## their own camera (the arena overview in "The Arena"), and shaking the mole's
## camera would be invisible while that one is current.
func _shake_camera() -> Camera2D:
	var current := get_viewport().get_camera_2d()
	if current and current != _camera and is_instance_valid(current):
		return current
	return _camera

func _dash_ability_strike() -> void:
	if not Shop.has_dash_ability():
		return
	_dash_strike_scan_cooldown -= get_physics_process_delta_time()
	if _dash_strike_scan_cooldown > 0.0:
		return
	_dash_strike_scan_cooldown = 0.2
	var front := global_position + Vector2(tunnel_direction * DASH_HIT_RADIUS, 0.0)
	for hurtbox in get_tree().get_nodes_in_group("enemy_hurtbox"):
		if not is_instance_valid(hurtbox):
			continue
		var enemy := hurtbox.get_parent()
		if enemy == null or not is_instance_valid(enemy):
			continue
		if _dash_hit_enemies.get(enemy, false):
			continue
		if front.distance_to(enemy.global_position) > DASH_HIT_RADIUS:
			continue
		_dash_hit_enemies[enemy] = true
		var dmg := DASH_ABILITY_DAMAGE * ComboManager.get_damage_multiplier(enemy)
		if enemy.has_method("take_damage"):
			enemy.take_damage(dmg, Vector2(tunnel_direction, 0.0))
			spawn_dirt_particles(enemy.global_position)
		_apply_knockback(enemy, Vector2(tunnel_direction * DASH_KNOCKBACK, -300.0))

## Script-driven bodies opt out of being displaced. The boss snail is moved by
## script each frame, so a dash into it must deal damage without shoving it off
## its autoscroll path. It still takes damage; only the push is skipped.
func _apply_knockback(enemy: Node, knock_velocity: Vector2) -> void:
	if enemy.is_in_group(KNOCKBACK_LOCKED_GROUP):
		return
	if enemy is CharacterBody2D:
		(enemy as CharacterBody2D).velocity = knock_velocity
	if "_stun_timer" in enemy:
		enemy._stun_timer = maxf(enemy._stun_timer, 0.35)
	else:
		var push_dir := knock_velocity.normalized()
		if push_dir == Vector2.ZERO:
			push_dir = Vector2.RIGHT
		var push := create_tween()
		push.tween_property(enemy, "position", enemy.position + push_dir * 70.0, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

func _grant_grapple_hook() -> void:
	if not Shop.has_grappling_hook():
		return
	for slot in Inventory.slots:
		if slot != null and slot.item_name == "Grappling Hook":
			return
	Inventory.add_item_at(GRAPPLE_ITEM, 1)

func _setup_grapple_visuals() -> void:
	_grapple_rope = Line2D.new()
	_grapple_rope.name = "GrappleRope"
	_grapple_rope.width = GRAPPLE_ROPE_WIDTH
	_grapple_rope.default_color = GRAPPLE_ROPE_COLOR
	_grapple_rope.z_index = 5
	_grapple_rope.visible = false
	add_child(_grapple_rope)

	_grapple_anchor_sprite = Sprite2D.new()
	_grapple_anchor_sprite.name = "GrappleAnchor"
	_grapple_anchor_sprite.z_index = 5
	_grapple_anchor_sprite.visible = false
	var img := Image.create(20, 20, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var c := 9.5
	for y in 20:
		for x in 20:
			var dx := float(x) - c
			var dy := float(y) - c
			if dx * dx + dy * dy <= c * c:
				img.set_pixel(x, y, Color(1.0, 0.8, 0.35, 0.95))
	_grapple_anchor_sprite.texture = ImageTexture.create_from_image(img)
	add_child(_grapple_anchor_sprite)

func _handle_grapple(delta: float) -> void:
	var slot := Inventory.selected_slot
	var tool_ready: bool = slot >= 0 and slot < Inventory.slots.size() \
			and Inventory.slots[slot] != null and Inventory.slots[slot].item_name == "Grappling Hook"
	if not tool_ready:
		if grapple_active:
			_end_grapple()
		return
	if not _gliding_to_next_scene and Input.is_action_just_pressed("dig_slash"):
		if is_digging or is_tunneling or is_ground_pounding:
			return
		if not grapple_active:
			_try_start_grapple()
		return
	# A grapple already swinging keeps swinging through the wipe, so letting go
	# of the button is ignored for the same reason the press above is.
	if grapple_active and not _gliding_to_next_scene and Input.is_action_just_released("dig_slash"):
		_end_grapple()
	if not grapple_active:
		return

	var to_anchor := grapple_anchor - global_position
	if to_anchor.length() <= GRAPPLE_LATCH_DIST:
		_end_grapple()
		velocity *= 0.3
		return

	if not _grapple_rope_clear():
		_end_grapple()
		return

	var desired := to_anchor.normalized() * GRAPPLE_PULL_SPEED
	velocity = velocity.move_toward(desired, GRAPPLE_ACCEL * delta)
	move_and_slide()
	was_on_floor = is_on_floor()
	_update_grapple_visuals()

func _try_start_grapple() -> void:
	if not is_inside_tree():
		return
	var space_state := get_world_2d().direct_space_state
	var from := global_position
	var aim_dir := _aim_pos() - from
	if aim_dir.length_squared() < 16.0:
		return
	aim_dir = aim_dir.normalized()
	var to := from + aim_dir * GRAPPLE_MAX_RANGE
	var query := PhysicsRayQueryParameters2D.create(from, to, _normal_collision_mask)
	query.exclude = [get_rid()]
	var result := space_state.intersect_ray(query)
	if result.is_empty():
		if rebound_hook_active:
			_rebound_pull_coin(aim_dir, from)
		return
	grapple_anchor = result.position
	grapple_active = true
	_update_grapple_visuals()
	SFX.play("swing", global_position, -6.0, 0.4)

func _grapple_rope_clear() -> bool:
	if not is_inside_tree():
		return false
	var space_state := get_world_2d().direct_space_state
	var query := PhysicsRayQueryParameters2D.create(global_position, grapple_anchor, _normal_collision_mask)
	query.exclude = [get_rid()]
	var result := space_state.intersect_ray(query)
	return not result.is_empty() and result.position.distance_to(grapple_anchor) <= 8.0

func _update_grapple_visuals() -> void:
	if _grapple_rope == null or _grapple_anchor_sprite == null:
		return
	_grapple_rope.points = PackedVector2Array([to_local(grapple_anchor), Vector2.ZERO])
	_grapple_rope.visible = grapple_active
	_grapple_anchor_sprite.global_position = grapple_anchor
	_grapple_anchor_sprite.visible = grapple_active

func _end_grapple() -> void:
	if not grapple_active:
		return
	grapple_active = false
	_grapple_rope.visible = false
	_grapple_anchor_sprite.visible = false

func start_ground_pound() -> void:
	is_ground_pounding = true
	_dash_invulnerable = Shop.has_dash_ability()
	_ground_pound_start_y = global_position.y
	velocity.y = GROUND_POUND_SPEED
	velocity.x = 0.0
	_sprite.play("jumpbold")
	_sprite.flip_v = true
	_sprite.rotation = 0.0
	SFX.play("dig_dash", global_position)
	spawn_dirt_particles(global_position)

func _complete_ground_pound() -> void:
	is_ground_pounding = false
	_dash_invulnerable = false
	SFX.play("land", global_position)
	TutorialEvents.ground_pound_done.emit()
	var fall_px := global_position.y - _ground_pound_start_y
	_ground_pound_power = clampf((fall_px - GROUND_POUND_MIN_FALL) / (GROUND_POUND_MAX_FALL - GROUND_POUND_MIN_FALL), 0.0, 1.0)
	screen_shake(lerpf(12.0, 32.0, _ground_pound_power), 0.3)
	spawn_dirt_particles(global_position)
	_break_tiles_in_radius()
	if Shop.has_dash_ability():
		_ground_pound_strike()
	velocity.y = GROUND_POUND_BOUNCE
	_sprite.flip_v = false

func _break_tiles_in_radius() -> void:
	if not tilemap:
		return
	var radius: int = roundi(lerpf(GROUND_POUND_BASE_RADIUS, GROUND_POUND_MAX_RADIUS, _ground_pound_power))
	if shelled_backpack_active or earthquake_boots_active:
		radius += 1
	var center_tile := tilemap.local_to_map(tilemap.to_local(global_position))
	for dx in range(-radius, radius + 1):
		for dy in range(0, radius + 1):
			var tp := Vector2i(center_tile.x + dx, center_tile.y + dy)
			if tilemap.get_cell_source_id(0, tp) != -1:
				TileBreakSFX.break_tile(tilemap, tp, get_parent())
			elif tilemap.get_layers_count() > 1 and tilemap.get_cell_source_id(1, tp) != -1:
				TileBreakSFX.break_decoration_tile(tilemap, tp, get_parent())
	var chest_radius := lerpf(GROUND_POUND_BASE_HIT_RADIUS, GROUND_POUND_MAX_HIT_RADIUS, _ground_pound_power)
	TileBreakSFX.break_opened_chests_near(get_parent(), global_position, chest_radius)

func _ground_pound_strike() -> void:
	var boosted := shelled_backpack_active or earthquake_boots_active
	var hit_radius := lerpf(GROUND_POUND_BASE_HIT_RADIUS, GROUND_POUND_MAX_HIT_RADIUS, _ground_pound_power)
	var strike_damage := lerpf(GROUND_POUND_BASE_DAMAGE, GROUND_POUND_MAX_DAMAGE, _ground_pound_power)
	if boosted:
		hit_radius *= 1.35
		strike_damage *= 1.5
	for hurtbox in get_tree().get_nodes_in_group("enemy_hurtbox"):
		if not is_instance_valid(hurtbox):
			continue
		var enemy := hurtbox.get_parent()
		if enemy == null or not is_instance_valid(enemy):
			continue
		if global_position.distance_to(enemy.global_position) > hit_radius:
			continue
		var dmg := strike_damage * ComboManager.get_damage_multiplier(enemy)
		var dir: Vector2 = (enemy as Node2D).global_position - global_position
		dir = dir.normalized()
		if dir == Vector2.ZERO:
			dir = Vector2(1.0, -0.5).normalized()
		if enemy.has_method("take_damage"):
			enemy.take_damage(dmg, dir)
			spawn_dirt_particles(enemy.global_position)
		_apply_knockback(enemy, dir * GROUND_POUND_KNOCKBACK + Vector2(0, -350.0))
		if earthquake_boots_active and "_stun_timer" in enemy:
			enemy._stun_timer = maxf(enemy._stun_timer, 0.9)

func start_dig_dash() -> void:
	SFX.play("dig_dash", global_position)
	screen_shake(18.0, 0.3)
	TutorialEvents.dig_dash_started.emit()
	is_digging = true
	_dash_invulnerable = Shop.has_dash_ability()
	if has_node("Weapon"):
		$Weapon.hide()
	_sprite.play("dig")

	tunnel_direction = -1.0 if _sprite.flip_h else 1.0

	await _sprite.animation_finished

	if not is_digging:
		return

	is_digging = false
	is_tunneling = true
	_sprite.play("tunnel")

	var tunnel_elapsed := 0.0
	var tunnel_total := TUNNEL_DURATION * (1.5 if tunnel_gloves_active else 1.0)
	while tunnel_elapsed < tunnel_total:
		await get_tree().process_frame
		if not is_tunneling:
			return
		tunnel_elapsed += get_process_delta_time()
		if not _gliding_to_next_scene and Input.is_action_just_pressed("dig_slash"):
			_dash_cancel_into_attack()
			return

	if not is_tunneling:
		return

	_end_dig_dash()

func _dash_cancel_into_attack() -> void:
	is_tunneling = false
	_dash_invulnerable = false
	_dash_hit_enemies.clear()
	velocity.x = tunnel_direction * SPEED * 0.5
	velocity.y = -200.0
	_update_held_item()
	if Shop.ranged_active:
		return
	if has_node("Weapon") and $Weapon.visible:
		if $Weapon.has_method("dig_slash"):
			$Weapon.dig_slash()
	screen_shake(18.0, 0.3)
	spawn_dirt_particles(global_position)
	_sprite.play("jumpbold")

func _end_dig_dash() -> void:
	is_tunneling = false
	_dash_invulnerable = false
	_dash_hit_enemies.clear()
	velocity.x = 0
	velocity.y = JUMP_VELOCITY
	screen_shake(14.0, 0.25)
	_update_held_item()
	_sprite.play("jumpbold")

func apply_slow(duration: float) -> void:
	slow_timer = maxf(slow_timer, duration)
	if _slow_ui:
		_slow_ui.visible = true

func _update_slow(delta: float) -> void:
	if slow_timer <= 0.0:
		return
	slow_timer -= delta
	if slow_timer <= 0.0:
		slow_timer = 0.0
		if _slow_ui:
			_slow_ui.visible = false
	elif _slow_ui and _slow_ui.visible:
		_slow_label.text = "SLOWED %.1fs" % slow_timer
		var ratio := slow_timer / 3.0
		_slow_bar.anchor_right = ratio

func _setup_slow_ui() -> void:
	var canvas := CanvasLayer.new()
	canvas.layer = 95
	add_child(canvas)

	_slow_ui = Control.new()
	_slow_ui.set_anchors_preset(Control.PRESET_FULL_RECT)
	_slow_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_slow_ui.visible = false
	canvas.add_child(_slow_ui)

	var panel := PanelContainer.new()
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -200
	panel.offset_right = -20
	panel.offset_top = -40
	panel.offset_bottom = 40
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.0, 0.0, 0.0, 0.6)
	style.corner_radius_top_left = 6
	style.corner_radius_top_right = 6
	style.corner_radius_bottom_left = 6
	style.corner_radius_bottom_right = 6
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	panel.add_theme_stylebox_override("panel", style)
	_slow_ui.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	panel.add_child(vbox)

	_slow_label = Label.new()
	_slow_label.text = "SLOWED 3.0s"
	_slow_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var font := load("res://Baby Doll.otf") as Font
	_slow_label.add_theme_font_override("font", font)
	_slow_label.add_theme_font_size_override("font_size", 24)
	_slow_label.add_theme_color_override("font_color", Color(1.0, 0.5, 0.0, 1.0))
	_slow_label.add_theme_constant_override("outline_size", 3)
	_slow_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	vbox.add_child(_slow_label)

	var bar_bg := ColorRect.new()
	bar_bg.custom_minimum_size = Vector2(160, 14)
	bar_bg.color = Color(0.2, 0.2, 0.2, 0.9)
	bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(bar_bg)

	_slow_bar = ColorRect.new()
	_slow_bar.set_anchors_preset(Control.PRESET_FULL_RECT)
	_slow_bar.color = Color(1.0, 0.5, 0.0, 0.9)
	_slow_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar_bg.add_child(_slow_bar)

func show_inventory_full_message() -> void:
	var canvas := get_parent().get_node_or_null("CanvasLayer")
	if not canvas:
		return
	
	var existing = canvas.get_node_or_null("InventoryFullLabel")
	if existing:
		existing.queue_free()
		
	var label := Label.new()
	label.name = "InventoryFullLabel"
	label.text = "Inventory Full!"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	
	label.add_theme_color_override("font_color", Color(1.0, 0.1, 0.1, 1.0))
	label.add_theme_font_size_override("font_size", 32)
	var font := load("res://Baby Doll.otf") as Font
	if font:
		label.add_theme_font_override("font", font)
	
	label.anchor_left = 0.5
	label.anchor_right = 0.5
	label.anchor_top = 0.5
	label.anchor_bottom = 0.5
	label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	label.grow_vertical = Control.GROW_DIRECTION_BOTH
	label.offset_left = -150
	label.offset_right = 150
	label.offset_top = -20
	label.offset_bottom = 20
	
	canvas.add_child(label)
	
	var tween := create_tween()
	label.scale = Vector2(0.8, 0.8)
	label.pivot_offset = Vector2(150, 20)
	tween.tween_property(label, "scale", Vector2(1.1, 1.1), 0.15).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(label, "scale", Vector2(1.0, 1.0), 0.1)
	tween.tween_interval(1.0)
	tween.tween_property(label, "modulate:a", 0.0, 0.5)
	tween.tween_callback(label.queue_free)

func _launch_custom(script: Script) -> void:
	if not Inventory.use_item(Inventory.selected_slot):
		return
	Inventory.selected_slot = -1
	var obj: RigidBody2D = script.new()
	get_parent().add_child(obj)
	obj.global_position = global_position + THROW_START_OFFSET
	obj.linear_velocity = _aim_direction() * THROW_SPEED
	obj.arm()

func _use_vacuum() -> void:
	Inventory.selected_slot = -1
	var vac: Node2D = VacuumJelly.new()
	get_parent().add_child(vac)
	vac.global_position = global_position

func _use_shop_token() -> void:
	Inventory.selected_slot = -1
	Shop.open_shop()

func _deploy_mushroom() -> void:
	Inventory.selected_slot = -1
	var shroom: CharacterBody2D = BounceMushroom.new()
	get_parent().add_child(shroom)
	var dir := _aim_direction()
	shroom.global_position = global_position + dir * MUSHROOM_PREVIEW_FORWARD + MUSHROOM_PREVIEW_LIFT
	shroom.velocity = dir * MUSHROOM_PREVIEW_SPEED

func _deploy_lure() -> void:
	Inventory.selected_slot = -1
	var lure: Node2D = ShinyLure.new()
	get_parent().add_child(lure)
	lure.global_position = global_position + Vector2(0, -30)

func _deploy_compass() -> void:
	Inventory.selected_slot = -1
	var compass: Node2D = CompassCharm.new()
	get_parent().add_child(compass)
	compass.global_position = global_position + Vector2(0, -90)

func _swing_grub_stick() -> void:
	Inventory.selected_slot = -1
	_spawn_buff_label("GRUB WHACK!")
	SFX.play("enemy_hit", global_position, -8.0, 0.1, 1.4)
	var face := -1.0 if _sprite.flip_h else 1.0
	var origin := global_position + Vector2(0, -35)
	var hit := false
	for hurtbox in get_tree().get_nodes_in_group("enemy_hurtbox"):
		if not is_instance_valid(hurtbox):
			continue
		var enemy := hurtbox.get_parent()
		if enemy == null or not is_instance_valid(enemy):
			continue
		var rel: Vector2 = enemy.global_position - origin
		if rel.length() > 125.0:
			continue
		if rel.x != 0.0 and signf(rel.x) != face:
			continue
		hit = true
		var dir := Vector2(face, -0.35).normalized()
		if enemy.has_method("take_damage"):
			enemy.take_damage(8.0, dir)
		if enemy is CharacterBody2D:
			(enemy as CharacterBody2D).velocity = dir * 700.0
		if "_stun_timer" in enemy:
			enemy._stun_timer = maxf(enemy._stun_timer, 0.35)
	for hurtbox in get_tree().get_nodes_in_group("npc_hurtbox"):
		if not is_instance_valid(hurtbox):
			continue
		var npc := hurtbox.get_parent()
		if npc == null or not is_instance_valid(npc):
			continue
		var rel_np: Vector2 = npc.global_position - origin
		if rel_np.length() > 125.0:
			continue
		if rel_np.x != 0.0 and signf(rel_np.x) != face:
			continue
		if npc is CharacterBody2D:
			if npc.has_method("apply_knockback"):
				(npc as CharacterBody2D).apply_knockback(Vector2(face, -0.5).normalized() * 700.0)
			else:
				(npc as CharacterBody2D).velocity = Vector2(face, -0.5).normalized() * 700.0
		SFX.play("enemy_hit", npc.global_position)
	_spawn_grub_swish(face, hit)
	if not hit:
		heal(1)

func _spawn_grub_swish(face: float, hit: bool) -> void:
	var arc := Line2D.new()
	arc.width = 10.0
	arc.default_color = Color(0.6, 0.75, 0.35, 0.9) if hit else Color(0.85, 0.8, 0.6, 0.8)
	arc.z_index = 6
	arc.antialiased = true
	var pts := PackedVector2Array()
	for i in 7:
		var ang := lerpf(-1.5, 1.5, float(i) / 6.0)
		var dirv := Vector2(cos(ang), sin(ang) * 0.7)
		if face < 0.0:
			dirv.x = -dirv.x
		pts.append(dirv * 85.0 + Vector2(0, -35))
	arc.points = pts
	var scene := get_tree().current_scene
	scene.add_child(arc)
	arc.global_position = global_position
	var tw := arc.create_tween()
	tw.tween_property(arc, "modulate:a", 0.0, 0.22)
	tw.tween_callback(arc.queue_free)

func _is_buff_item(item: ItemData) -> bool:
	match item.item_name:
		"Tunnel Gloves", "Shelled Backpack", "Climbing Talons", "Rebound Hook", "Earthquake Boots", "Mol-dozer Ram":
			return true
	return false

func _buff_flag(item_name: String) -> String:
	match item_name:
		"Tunnel Gloves":
			return "tunnel_gloves_active"
		"Shelled Backpack":
			return "shelled_backpack_active"
		"Climbing Talons":
			return "climbing_talons_active"
		"Rebound Hook":
			return "rebound_hook_active"
		"Earthquake Boots":
			return "earthquake_boots_active"
		"Mol-dozer Ram":
			return "mol_dozer_active"
	return ""

func _buff_duration(item_name: String) -> float:
	match item_name:
		"Tunnel Gloves":
			return 60.0
		"Shelled Backpack", "Earthquake Boots":
			return 30.0
		"Climbing Talons":
			return 10.0
		"Rebound Hook":
			return 60.0
		"Mol-dozer Ram":
			return 15.0
	return 20.0

func _start_buff(flag: String, duration: float, label_text: String) -> void:
	if get(flag):
		return
	set(flag, true)
	if flag == "mol_dozer_active":
		_mol_dozer_hit.clear()
	_spawn_buff_label("%s +%.0fs" % [label_text, duration])
	await get_tree().create_timer(duration).timeout
	if is_instance_valid(self):
		set(flag, false)

func _activate_lantern(slot: int) -> void:
	if lantern_charm_active:
		return
	if not Inventory.use_item(slot):
		return
	Inventory.selected_slot = -1
	lantern_charm_active = true
	_spawn_buff_label("LANTERN CHARM +60s")
	if _mole_light:
		_mole_light.energy = maxf(_mole_light_base_energy * 1.8, _mole_light.energy + 0.8)
		_mole_light.texture_scale = _mole_light_base_scale + 2.0
	await get_tree().create_timer(60.0).timeout
	if is_instance_valid(self):
		lantern_charm_active = false
		if _mole_light:
			_mole_light.energy = _mole_light_base_energy
			_mole_light.texture_scale = _mole_light_base_scale

func _activate_wax(slot: int) -> void:
	if wax_cache_active:
		return
	if not Inventory.use_item(slot):
		return
	Inventory.selected_slot = -1
	wax_cache_active = true
	Inventory.refund_chance = 0.25
	_spawn_buff_label("WAX CACHE +60s")
	await get_tree().create_timer(60.0).timeout
	if is_instance_valid(self):
		wax_cache_active = false
		Inventory.refund_chance = 0.0

func _spawn_buff_label(text: String) -> void:
	var scene := get_tree().current_scene
	if not scene:
		return
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.z_index = 55
	label.add_theme_font_size_override("font_size", 24)
	label.add_theme_color_override("font_color", Color(1.0, 0.95, 0.6, 1.0))
	label.add_theme_constant_override("outline_size", 4)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	scene.add_child(label)
	label.global_position = global_position + Vector2(-110, -170)
	var tw := label.create_tween()
	tw.set_parallel(true)
	tw.tween_property(label, "position:y", label.position.y - 34.0, 1.0).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(label, "modulate:a", 0.0, 0.5).set_delay(0.8)
	tw.chain().tween_callback(label.queue_free)

func _dozer_ram() -> void:
	var face := -1.0 if _sprite.flip_h else 1.0
	for i in get_slide_collision_count():
		var collision := get_slide_collision(i)
		var collider := collision.get_collider()
		if collider == null or collider.is_in_group("mole") or collider.is_in_group("pushable"):
			continue
		if not collider.has_method("take_damage") and not collider.has_method("die"):
			continue
		if _mol_dozer_hit.get(collider, false):
			continue
		_mol_dozer_hit[collider] = true
		if collider.has_method("take_damage"):
			collider.take_damage(12.0, Vector2(face, -0.3).normalized())
		if collider is CharacterBody2D:
			(collider as CharacterBody2D).velocity = Vector2(face * 850.0, -300.0)
		if "_stun_timer" in collider:
			collider._stun_timer = maxf(collider._stun_timer, 0.4)
		spawn_dirt_particles(collider.global_position)

func _rebound_pull_coin(aim_dir: Vector2, from: Vector2) -> void:
	var best: Node = null
	var best_dist := INF
	for c in get_tree().get_nodes_in_group("coin"):
		if not is_instance_valid(c):
			continue
		var coin_pos: Vector2 = (c as Node2D).global_position
		var to_c := coin_pos - from
		var lenv := to_c.length()
		if lenv > 360.0 or lenv <= 0.0:
			continue
		if to_c.normalized().dot(aim_dir) < 0.7:
			continue
		if lenv < best_dist:
			best_dist = lenv
			best = c
	if best:
		var b := best as RigidBody2D
		b.sleeping = false
		b.linear_velocity = (global_position - best.global_position).normalized() * 1800.0
		SFX.play("coin", best.global_position, -12.0, 0.1, 1.5)

func _consume_honeycombs() -> bool:
	for i in Inventory.MAX_SLOTS:
		if Inventory.slots[i] != null and Inventory.slots[i].item_name == "Potted Honeycomb":
			if Inventory.use_item(i):
				return true
			break
	return false

func _push_rocks() -> void:
	for i in get_slide_collision_count():
		var collision := get_slide_collision(i)
		var collider := collision.get_collider()
		if collider != null and collider.is_in_group("pushable") and collider.has_method("push"):
			var dir_x := -signf(collision.get_normal().x)
			if dir_x != 0.0:
				collider.push(Vector2(dir_x, 0.0))
