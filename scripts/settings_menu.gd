extends CanvasLayer

## The settings screen. Reached from the title screen and from the pause menu, so
## it lives on its own always-running layer above both rather than inside either
## scene. Opening pauses the tree and shows the panel; closing hands the pause
## back the way it was found, so opening it from the pause menu leaves that menu
## standing when it is dismissed.
##
## It carries the on-screen touch controls toggle and a pair of volume sliders.
## Auto-detection picks the controls' starting state on a fresh save (see
## mobile_controls.gd); once the switch is used the choice is saved through
## Progress, so it survives a restart. The sliders drive the SFX and Music buses
## and the levels they land on are saved through Progress too.

## Buses the volume sliders drive. Created at startup by _ensure_buses().
const SFX_BUS := &"SFX"
const MUSIC_BUS := &"Music"

## Slider floor treated as silence. A slider all the way down mutes the bus
## outright rather than asking for -inf dB (see _apply_bus_volume).
const VOLUME_MUTED := 0.0001

## Destinations for the debug level selector, in the order the dropdown lists them.
const DEBUG_LEVELS: Array[Array] = [
	["Mole Village", "res://scenes/molevillage.tscn"],
	["Surface Caves", "res://scenes/tutorial.tscn"],
	["Level 1 - The Surface Tunnels", "res://scenes/level1.tscn"],
	["Level 2 - Ant Outskirts", "res://scenes/level_02.tscn"],
	["Level 3 - Ant Nest", "res://scenes/level_03.tscn"],
	["Level 4 - Goblin Outpost", "res://scenes/level_04.tscn"],
	["Level 5 - Beetle Hollow", "res://scenes/level_05.tscn"],
	["Level 6 - The Tangled Depths", "res://scenes/level_06.tscn"],
	["Level 7 - The Slime Pits", "res://scenes/level_07.tscn"],
	["Level 8 - Goblin Stronghold", "res://scenes/level_08.tscn"],
	["Level 9 - The Queen's Hive", "res://scenes/level_hive.tscn"],
	["Level 9 - The Corrupted Core", "res://scenes/level_09.tscn"],
	["Level 10 - Crystal Switchback", "res://scenes/level_10.tscn"],
	["Slime Valley", "res://scenes/Slime Valley.tscn"],
	["The Arena", "res://scenes/The Arena.tscn"],
]

var is_open := false
## The tree's paused flag before this screen raised it. Opening from the pause
## menu happens on an already-paused tree, and that menu expects to still own the
## pause when the settings screen is dismissed.
var _was_paused_before := false

@onready var _dim: ColorRect = $DimBackground
@onready var _panel: Control = $CenterContainer/Panel
@onready var _mobile_check: CheckBox = $CenterContainer/Panel/Margin/VBox/MobileControlsCheck
@onready var _sfx_slider: HSlider = $CenterContainer/Panel/Margin/VBox/SoundEffectsRow/SoundEffectsSlider
@onready var _music_slider: HSlider = $CenterContainer/Panel/Margin/VBox/MusicRow/MusicSlider
@onready var _level_select: OptionButton = $CenterContainer/Panel/Margin/VBox/DebugRow/LevelSelect

var _low_perf_check: CheckBox = null
## Only offered from the title screen: wiping the save from inside a level would
## pull the run out from under the player.
var _clear_save_btn: Button = null
const TITLE_SCENE := "res://scenes/intro.tscn"

func _ready() -> void:
	# Keep processing while the tree is paused: this screen is what pauses it
	# when opened from a level, and its own Buttons still have to work.
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_dim.modulate.a = 0.0
	_panel.modulate.a = 0.0
	_panel.scale = Vector2(0.9, 0.9)
	_panel.call_deferred("set", "pivot_offset", _panel.size / 2.0)
	_dim.gui_input.connect(_on_dim_input)
	for entry in DEBUG_LEVELS:
		_level_select.add_item(entry[0])
	_style_level_popup()
	_low_perf_check = _mobile_check.duplicate(Node.DUPLICATE_GROUPS | Node.DUPLICATE_SCRIPTS) as CheckBox
	_low_perf_check.name = "LowPerformanceCheck"
	_low_perf_check.text = "LOW PERFORMANCE MODE"
	_low_perf_check.tooltip_text = "Turns off light shadows and decorative lights and thins out particle effects to help slower devices. The choice is saved."
	_low_perf_check.button_pressed = false
	_mobile_check.custom_minimum_size.y = 64
	_low_perf_check.custom_minimum_size.y = 64
	_mobile_check.get_parent().add_child(_low_perf_check)
	_mobile_check.get_parent().move_child(_low_perf_check, _mobile_check.get_index() + 1)
	_low_perf_check.toggled.connect(_on_low_performance_toggled)
	# Same red as CLOSE, sitting just above it.
	var close_btn := $CenterContainer/Panel/Margin/VBox/CloseButton as Button
	_clear_save_btn = close_btn.duplicate(Node.DUPLICATE_GROUPS | Node.DUPLICATE_SCRIPTS) as Button
	_clear_save_btn.name = "ClearSaveButton"
	_clear_save_btn.text = " CLEAR SAVE DATA "
	_clear_save_btn.custom_minimum_size.y = 64
	close_btn.add_sibling(_clear_save_btn)
	close_btn.get_parent().move_child(_clear_save_btn, close_btn.get_index())
	_clear_save_btn.pressed.connect(_on_clear_save_pressed)
	# Prime the sliders before connecting, so setting them does not fire the
	# change handlers, then apply the mix once at startup so it is right before
	# this screen is ever opened. Progress has not read the save yet (see below),
	# so these are the defaults until _on_audio_settings_loaded corrects them.
	_style_slider(_sfx_slider)
	_style_slider(_music_slider)
	_sfx_slider.value = Progress.sfx_volume
	_music_slider.value = Progress.music_volume
	_sfx_slider.value_changed.connect(_on_sfx_volume_changed)
	_music_slider.value_changed.connect(_on_music_volume_changed)
	_sfx_slider.drag_ended.connect(_on_sfx_drag_ended)
	_ensure_buses()
	_apply_volumes()
	# Progress owns the saved levels and reads them in its own _ready, which runs
	# after this one (autoload order), so adopt them once they have arrived.
	Progress.audio_settings_loaded.connect(_on_audio_settings_loaded)

## Dresses a volume slider in the parchment-and-brown look of the rest of the UI:
## a tan groove with a brown outline, a gold fill up to the handle, and a round
## cream knob that lights up under the cursor.
func _style_slider(slider: HSlider) -> void:
	var outline := Color(0.42, 0.28, 0.14, 1)
	slider.add_theme_stylebox_override("slider", _slider_box(Color(0.8, 0.68, 0.46, 1), outline))
	slider.add_theme_stylebox_override("grabber_area", _slider_box(Color(0.85, 0.58, 0.18, 1), outline))
	slider.add_theme_stylebox_override("grabber_area_highlight", _slider_box(Color(0.95, 0.7, 0.25, 1), outline))
	slider.add_theme_icon_override("grabber", _knob_texture(Color(0.97, 0.91, 0.78, 1), outline))
	slider.add_theme_icon_override("grabber_highlight", _knob_texture(Color(1.0, 0.97, 0.88, 1), outline))
	slider.add_theme_icon_override("grabber_disabled", _knob_texture(Color(0.8, 0.68, 0.46, 1), outline))
	slider.custom_minimum_size.y = 44

## Dresses the level dropdown's list in the same parchment look as the rest of
## the menu, with tall rows and big text so each entry is an easy touch target.
func _style_level_popup() -> void:
	var text := Color(0.32, 0.2, 0.08, 1)
	var outline := Color(0.42, 0.28, 0.14, 1)
	var popup := _level_select.get_popup()
	var font: Font = _level_select.get_theme_font("font")
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color(0.97, 0.91, 0.78, 1)
	panel.border_color = outline
	panel.set_border_width_all(3)
	panel.set_corner_radius_all(10)
	panel.set_content_margin_all(8)
	var hover := StyleBoxFlat.new()
	hover.bg_color = Color(0.85, 0.58, 0.18, 1)
	hover.border_color = outline
	hover.set_border_width_all(2)
	hover.set_corner_radius_all(8)
	popup.add_theme_stylebox_override("panel", panel)
	popup.add_theme_stylebox_override("hover", hover)
	popup.add_theme_stylebox_override("separator", StyleBoxEmpty.new())
	popup.add_theme_font_override("font", font)
	popup.add_theme_font_size_override("font_size", 36)
	for color_name in ["font_color", "font_hover_color", "font_accelerator_color"]:
		popup.add_theme_color_override(color_name, text)
	popup.add_theme_constant_override("v_separation", 30)
	popup.add_theme_constant_override("item_start_padding", 20)
	popup.add_theme_constant_override("item_end_padding", 20)
	popup.add_theme_constant_override("outline_size", 0)
	_level_select.add_theme_font_size_override("font_size", 32)
	_level_select.custom_minimum_size.y = 80
	popup.min_size.x = 0

func _slider_box(fill: Color, outline: Color) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.set_border_width_all(3)
	box.border_color = outline
	box.set_corner_radius_all(10)
	box.content_margin_top = 11
	box.content_margin_bottom = 11
	return box

func _knob_texture(fill: Color, outline: Color) -> Texture2D:
	const SIZE := 40
	var image := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	var center := Vector2(SIZE, SIZE) / 2.0
	for y in SIZE:
		for x in SIZE:
			var d := Vector2(x + 0.5, y + 0.5).distance_to(center)
			var color := Color(0, 0, 0, 0)
			if d <= SIZE / 2.0 - 0.5:
				color = outline if d > SIZE / 2.0 - 4.5 else fill
			image.set_pixel(x, y, color)
	return ImageTexture.create_from_image(image)

## Adopts the levels Progress read from disk. Needed because that autoload's
## _ready runs after this one, so the sliders were primed from the defaults.
func _on_audio_settings_loaded() -> void:
	_sfx_slider.set_value_no_signal(Progress.sfx_volume)
	_music_slider.set_value_no_signal(Progress.music_volume)
	_apply_volumes()

func _input(event: InputEvent) -> void:
	if not is_open:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()

func open() -> void:
	if is_open:
		return
	is_open = true
	_was_paused_before = get_tree().paused
	get_tree().paused = true
	# Start from the state the controls are actually in, silently, so opening the
	# screen does not fire the toggled handler and its click sound.
	_mobile_check.set_pressed_no_signal(MobileControls.enabled)
	_low_perf_check.set_pressed_no_signal(Progress.low_performance)
	var scene := get_tree().current_scene
	_clear_save_btn.visible = scene != null and scene.scene_file_path == TITLE_SCENE
	_clear_save_btn.disabled = false
	visible = true
	_dim.modulate.a = 0.0
	_panel.modulate.a = 0.0
	_panel.pivot_offset = _panel.size / 2.0
	_panel.scale = Vector2(0.9, 0.9)
	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(_dim, "modulate:a", 1.0, 0.2).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(_panel, "modulate:a", 1.0, 0.2).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(_panel, "scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_mobile_check.call_deferred("grab_focus")

func close() -> void:
	if not is_open:
		return
	is_open = false
	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(_dim, "modulate:a", 0.0, 0.15)
	tween.tween_property(_panel, "modulate:a", 0.0, 0.15)
	tween.tween_property(_panel, "scale", Vector2(0.92, 0.92), 0.15)
	await tween.finished
	visible = false
	# Only lift the pause this screen raised. Opened from the pause menu, the
	# pause outlives this screen and unpausing here would leave that menu showing
	# over a running level.
	get_tree().paused = _was_paused_before

func toggle() -> void:
	if is_open:
		close()
	else:
		open()

func _on_dim_input(event: InputEvent) -> void:
	if is_open and event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		close()

func _on_close_pressed() -> void:
	SFX.play_ui("ui_click", -10.0, 1.15)
	close()

## Turns the on-screen touch controls on or off by hand and remembers the
## choice. Until this is used once (or the Level Editor switch is),
## auto-detection picks the starting state on a mobile device; after it, the
## saved preference wins on every launch - a touchscreen desktop can switch
## them on, a phone can switch them off.
func _on_mobile_controls_toggled(pressed: bool) -> void:
	SFX.play_ui("ui_click", -6.0, 1.2)
	MobileControls.set_enabled(pressed)
	Progress.set_mobile_controls_override(pressed)

func _on_clear_save_pressed() -> void:
	SFX.play_ui("ui_click", -6.0, 1.2)
	var confirmation := ConfirmationDialog.new()
	confirmation.title = "Clear Save Data?"
	confirmation.dialog_text = "This will permanently erase your progress, unlocks, coins, and last-level save. This cannot be undone."
	confirmation.ok_button_text = "Clear Save Data"
	confirmation.cancel_button_text = "Cancel"
	confirmation.confirmed.connect(_clear_save_data)
	confirmation.confirmed.connect(confirmation.queue_free)
	confirmation.canceled.connect(confirmation.queue_free)
	add_child(confirmation)
	confirmation.popup_centered()

func _clear_save_data() -> void:
	Progress.clear_save_data()
	Shop.clear_save_data()
	Inventory.reset()
	_clear_save_btn.disabled = true
	SFX.play_ui("ui_click", -6.0, 1.2)

func _on_low_performance_toggled(pressed: bool) -> void:
	SFX.play_ui("ui_click", -6.0, 1.2)
	Progress.set_low_performance(pressed)

## Debug level selector: jumps straight to the chosen scene.
func _on_debug_go_pressed() -> void:
	var idx := _level_select.selected
	if idx < 0 or idx >= DEBUG_LEVELS.size():
		return
	SFX.play_ui("ui_click", -6.0, 1.2)
	Progress.begin_debug_session()
	is_open = false
	visible = false
	get_tree().paused = false
	Progress.clear_respawn()
	Inventory.level_return_positions.clear()
	Inventory.level_return_orders.clear()
	var transition := preload("res://scenes/scene_transition.tscn").instantiate()
	get_tree().root.add_child(transition)
	transition.change_to(DEBUG_LEVELS[idx][1])

## Backfills the SFX and Music buses if the bus layout does not already carry
## them, both routed to Master.
##
## The real definitions live in default_bus_layout.tres, which the engine loads
## before any autoload runs. They have to come from there: the web export's Web
## Audio driver wires a bus that is added at runtime into a loop that never
## reaches the speakers, which silences the whole game. Loading the layout takes
## the driver's own bus-setup path instead, which routes correctly. This stays as
## a safety net for a layout that lost a bus, so the volume sliders still have a
## target to drive.
func _ensure_buses() -> void:
	for bus_name in [SFX_BUS, MUSIC_BUS]:
		if AudioServer.get_bus_index(bus_name) != -1:
			continue
		var idx := AudioServer.bus_count
		AudioServer.add_bus(idx)
		AudioServer.set_bus_name(idx, bus_name)
		AudioServer.set_bus_send(idx, &"Master")

## Pushes the stored slider levels onto their buses, so the mix is applied the
## moment the game starts rather than only once a slider is touched.
func _apply_volumes() -> void:
	_apply_bus_volume(SFX_BUS, Progress.sfx_volume)
	_apply_bus_volume(MUSIC_BUS, Progress.music_volume)

## A slider at zero mutes the bus rather than asking for -inf dB; anything above
## it maps through the usual logarithm, so the travel feels even across the
## range instead of doing all of its work near the top.
func _apply_bus_volume(bus_name: StringName, linear: float) -> void:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx < 0:
		return
	if linear <= VOLUME_MUTED:
		AudioServer.set_bus_mute(idx, true)
		return
	AudioServer.set_bus_mute(idx, false)
	AudioServer.set_bus_volume_db(idx, linear_to_db(linear))

func _on_sfx_volume_changed(value: float) -> void:
	Progress.set_sfx_volume(value)
	_apply_bus_volume(SFX_BUS, value)

func _on_music_volume_changed(value: float) -> void:
	Progress.set_music_volume(value)
	_apply_bus_volume(MUSIC_BUS, value)

## Blips once the sound-effects slider is let go, so the new level can be heard
## without leaving the screen. On release rather than on every step of the drag,
## which would machine-gun the click all the way across.
func _on_sfx_drag_ended(value_changed: bool) -> void:
	if value_changed:
		SFX.play_ui("ui_click", -6.0, 1.2)
