extends Node

signal slots_changed(slot_indices: Array)
signal selected_slot_changed(slot: int)
## Emitted the instant the mole dies and the game over sequence begins. The HUD
## listens for this because the mole banks player_health back to full up front
## (so a retry starts healed), which would otherwise hide the death from the
## health bar.
signal player_died

const MAX_SLOTS := 4
const MAX_HEALTH := 12.0
const SHOVEL_ITEM := preload("res://resources/shovel.tres")

var slots: Array = [null, null, null, null]
var slot_counts: Array = [0, 0, 0, 0]

var current_level_path: String = "res://scenes/level1.tscn"

## Player health is persistent across level transitions, so the mole carries
## damage (and healed hearts) from one level into the next.
var player_health: float = MAX_HEALTH

## Raised only while the circle wipe is running between scenes. The wipe no
## longer pauses the tree, so both the level being left and the level being
## entered keep ticking behind it - the mole reads this in take_damage() and
## ignores every source of damage until the circle has opened on the new scene.
var transition_invulnerable := false

## Remembers where the mole left each level so re-entering that level restores
## the same position instead of the scene's default spawn point.
var level_return_positions: Dictionary = {}

## The order each saved position was recorded in, newest last. Lets a rewind
## judge scenes that sit outside the campaign level list (houses, the village,
## Slime Valley, the arena) by *when* the mole was last there instead of by a
## list position they will never have, so a stale exit spot there resets too.
var level_return_orders: Dictionary = {}
var _return_sequence := 0

func set_level_return_position(path: String, pos: Vector2) -> void:
	if not path.is_empty() and not Progress.debug_session:
		level_return_positions[path] = pos
		level_return_orders[path] = _return_sequence
		_return_sequence += 1

func get_level_return_position(path: String) -> Variant:
	return level_return_positions.get(path, null)

## Rewinds the saved positions that come after `path` in the campaign, so
## re-entering them starts from their normal spawn point again. Called when a
## teleport (map travel or a death retry) delivers the mole to a station: that
## is the moment the levels past it go back to their default spawns. Banking a
## station only remembers where things stood, and the wipe waits until the mole
## actually comes back to it.
##
## A scene on the level list is judged against the checkpoint's place in the
## list. A scene off it (a hub, a house, Slime Valley, the arena) has no list
## position, so it is judged by when it was last saved: anything recorded after
## the checkpoint scene's own last save counts as past it.
func clear_level_return_positions_after(path: String) -> void:
	var checkpoint_index: int = Progress.ACORN_LEVELS.find(path)
	var boundary_order: int = level_return_orders.get(path, 0)
	for saved_path in level_return_positions.keys():
		var after := false
		var saved_index: int = Progress.ACORN_LEVELS.find(str(saved_path))
		if saved_index >= 0:
			after = checkpoint_index < 0 or saved_index > checkpoint_index
		else:
			after = level_return_orders.get(saved_path, 0) > boundary_order
		if after:
			level_return_positions.erase(saved_path)
			level_return_orders.erase(saved_path)

var selected_slot: int = -1:
	set(value):
		selected_slot = value
		selected_slot_changed.emit(value)
		SFX.play_ui("ui_click", -12.0, 1.5)

## Chance (0..1) that any consumable is refunded back into the inventory when
## used. Used by the Wax Cache item; 0 by default.
var refund_chance := 0.0

var _initialized := false

func initialize() -> void:
	var first_time := not _initialized
	_initialized = true
	if _ensure_shovel() and first_time:
		SFX.play_ui("item_pickup")


## Slot 0 is the weapon slot: the mole hides its held tool when that slot is
## empty. A borrowed playtest inventory can put the hotbar back to all-empty
## while `_initialized` stays true, so re-check the weapon slot on every
## initialize rather than only on the first one; otherwise the next playtest
## starts with no shovel in hand.
func _ensure_shovel() -> bool:
	if slots.size() < MAX_SLOTS:
		slots.resize(MAX_SLOTS)
	if slot_counts.size() < MAX_SLOTS:
		slot_counts.resize(MAX_SLOTS)
	if slots[0] == null:
		slots[0] = SHOVEL_ITEM
		slot_counts[0] = 1
		slots_changed.emit([0])
		return true
	return false

func reset() -> void:
	clear()
	level_return_positions.clear()
	level_return_orders.clear()
	_return_sequence = 0
	player_health = MAX_HEALTH
	_initialized = false

func add_item(item: ItemData) -> bool:
	for i in MAX_SLOTS:
		if slots[i] == null:
			slots[i] = item
			slot_counts[i] = 1
			slots_changed.emit([i])
			SFX.play_ui("item_pickup")
			return true
	return false

func add_n_items(item: ItemData, count: int) -> void:
	for _j in count:
		add_item(item)

func add_item_at(item: ItemData, idx: int) -> bool:
	if idx < 0 or idx >= MAX_SLOTS:
		return false
	for i in range(MAX_SLOTS - 1, idx, -1):
		slots[i] = slots[i - 1]
		slot_counts[i] = slot_counts[i - 1]
	slots[idx] = item
	slot_counts[idx] = 1
	slots_changed.emit([idx])
	SFX.play_ui("item_pickup")
	return true

func remove_item(slot: int) -> void:
	if slot >= 0 and slot < MAX_SLOTS:
		slots[slot] = null
		slot_counts[slot] = 0
		slots_changed.emit([slot])

## Takes a single unit out of a slot, clearing it only once the stack runs out.
## The shop's sell tab calls this rather than remove_item() so selling one of a
## stack of bombs leaves the rest of the stack in place.
func remove_one(slot: int) -> void:
	if slot < 0 or slot >= MAX_SLOTS or slots[slot] == null:
		return
	slot_counts[slot] -= 1
	if slot_counts[slot] <= 0:
		remove_item(slot)
	else:
		slots_changed.emit([slot])

func use_item(slot: int) -> bool:
	if slot < 0 or slot >= MAX_SLOTS or slots[slot] == null:
		return false
	var item: ItemData = slots[slot]
	if not item.consumable:
		return false
	TutorialEvents.item_used.emit()
	slot_counts[slot] -= 1
	if slot_counts[slot] <= 0:
		remove_item(slot)
	else:
		slots_changed.emit([slot])
	if refund_chance > 0.0 and item.stackable and randf() < refund_chance:
		add_item(item)
	return true

func clear() -> void:
	for i in MAX_SLOTS:
		slots[i] = null
		slot_counts[i] = 0
	slots_changed.emit(range(MAX_SLOTS))

func has_empty_slot() -> bool:
	for i in MAX_SLOTS:
		if slots[i] == null:
			return true
	return false
