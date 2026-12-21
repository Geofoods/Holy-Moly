extends Node

## Fades a boss health bar out while the pointer is over it or near it (title,
## bar or the gap around them, or a touch resting there), so the fight behind it
## can be seen. The mouse is polled rather
## than caught, so the bar still never swallows a click meant for the game.

const FADED_ALPHA := 0.3
const FADE_TIME := 0.12
## How far past the bar's edges still counts as hovering it, in screen pixels.
const NEAR_MARGIN := 60.0

var _title: Control = null
var _targets: Array[Control] = []
var _faded := false
var _tween: Tween = null

func setup(title: Control, targets: Array[Control]) -> void:
	_title = title
	_targets = targets

func _process(_delta: float) -> void:
	if _title == null or not is_instance_valid(_title) or not _title.is_visible_in_tree():
		return
	var area := _title.get_global_rect()
	for target in _targets:
		if is_instance_valid(target):
			area = area.merge(target.get_global_rect())
	var over := area.grow(NEAR_MARGIN).has_point(_title.get_viewport().get_mouse_position())
	if over == _faded:
		return
	_faded = over
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween().set_parallel(true)
	for target in _targets:
		if is_instance_valid(target):
			_tween.tween_property(target, "modulate:a", FADED_ALPHA if over else 1.0, FADE_TIME)
