extends Control

const MOLE_SIZE := Vector2(180.0, 240.0)
const HOP_COUNT := 4
const HOP_HEIGHT := 90.0
const HOP_DURATION := 1.7
const GROUND_RATIO := 0.72
const VERSION := "v1.0.0"
## The community level browser, where players like and play what other people
## have published from the Level Editor.
const BROWSER_SCENE := "res://scenes/level_browser.tscn"
## The credits roll. Reachable from here as well as from the win screen, so the
## roll can be watched without having to finish the game to find it.
const CREDITS_SCENE := "res://scenes/credits.tscn"
## The in-game Level Editor, where players build their own
## levels out of blocks and enemies and playtest them in place.
const EDITOR_SCENE := "res://scenes/level_editor.tscn"
## The co-op lobby, where friends host or join a game and play the story together.
const COOP_SCENE := "res://scenes/multiplayer_menu.tscn"

var _coop_btn: Button = null

var _last_hop_index := -1
var _intro_music: AudioStreamPlayer = null
var _menu_revealed := false

func _ready():
	# Start waking the community service while the title screen is still
	# appearing, and keep it warm for the rest of this game session.
	LevelShare.start_service_keepalive()
	LevelMusic.stop()
	var vp_size: Vector2 = get_viewport_rect().size
	size = vp_size
	$Background.size = vp_size
	$CenterContainer.size = vp_size
	
	var vbox = $CenterContainer/VBoxContainer
	vbox.modulate.a = 0.0
	vbox.scale = Vector2(0.85, 0.85)
	vbox.call_deferred("set", "pivot_offset", vbox.size / 2.0)
	_set_buttons_enabled(false)
	$MoleShadow.hide()

	var play_btn = $CenterContainer/VBoxContainer/ButtonContainer/PlayButton
	var field_guide_btn = $CenterContainer/VBoxContainer/ButtonContainer/FieldGuideButton
	var browser_btn = $CenterContainer/VBoxContainer/ButtonContainer/LevelBrowserButton
	var quit_btn = $CenterContainer/VBoxContainer/BottomRow/QuitButton
	var credits_btn = $CenterContainer/VBoxContainer/BottomRow/CreditsButton
	# Quitting only makes sense for the downloadable build. A web page cannot
	# close its own tab from the game, so the browser version leaves the button
	# out entirely (hidden controls are skipped by the container layout).
	quit_btn.visible = not OS.has_feature("web")
	quit_btn.mouse_entered.connect(_on_button_hover.bind(quit_btn))
	quit_btn.mouse_exited.connect(_on_button_unhover.bind(quit_btn))
	play_btn.mouse_entered.connect(_on_button_hover.bind(play_btn))
	play_btn.mouse_exited.connect(_on_button_unhover.bind(play_btn))
	browser_btn.mouse_entered.connect(_on_button_hover.bind(browser_btn))
	browser_btn.mouse_exited.connect(_on_button_unhover.bind(browser_btn))
	field_guide_btn.mouse_entered.connect(_on_button_hover.bind(field_guide_btn))
	field_guide_btn.mouse_exited.connect(_on_button_unhover.bind(field_guide_btn))
	credits_btn.mouse_entered.connect(_on_button_hover.bind(credits_btn))
	credits_btn.mouse_exited.connect(_on_button_unhover.bind(credits_btn))
	var editor_btn = $CenterContainer/VBoxContainer/BottomRow/EditorButton
	editor_btn.mouse_entered.connect(_on_button_hover.bind(editor_btn))
	editor_btn.mouse_exited.connect(_on_button_unhover.bind(editor_btn))
	var settings_btn = $CenterContainer/VBoxContainer/BottomRow/SettingsButton
	settings_btn.mouse_entered.connect(_on_button_hover.bind(settings_btn))
	settings_btn.mouse_exited.connect(_on_button_unhover.bind(settings_btn))
	_add_coop_button(play_btn)

	_add_version_label()

	animate_intro()

	# Safety net for the reveal below. The menu starts fully transparent and is
	# faded in once the mole's opening hop finishes. If that chain is interrupted
	# (for example the app is suspended or the tween never completes on a
	# platform), the title screen would sit there with no logo and no buttons at
	# all. The timer is PROCESS_MODE_ALWAYS so it still fires while paused, and
	# animate_menu_reveal() ignores the second call in the normal case.
	var reveal_guard := Timer.new()
	reveal_guard.one_shot = true
	reveal_guard.wait_time = 6.0
	reveal_guard.process_mode = Node.PROCESS_MODE_ALWAYS
	reveal_guard.timeout.connect(animate_menu_reveal)
	add_child(reveal_guard)
	reveal_guard.start()

## A CO-OP button next to PLAY, styled like it. ENet needs real UDP sockets, which
## the browser build does not have, so it is left out there.
func _add_coop_button(play_btn: Button) -> void:
	if OS.has_feature("web"):
		return
	# Groups and scripts only: copying signals would also copy PLAY's handler.
	_coop_btn = play_btn.duplicate(Node.DUPLICATE_GROUPS | Node.DUPLICATE_SCRIPTS) as Button
	_coop_btn.name = "CoopButton"
	_coop_btn.text = "CO-OP"
	_coop_btn.tooltip_text = "Play the story with friends"
	_coop_btn.disabled = true
	play_btn.add_sibling(_coop_btn)
	_coop_btn.pressed.connect(_on_coop_pressed)
	_coop_btn.mouse_entered.connect(_on_button_hover.bind(_coop_btn))
	_coop_btn.mouse_exited.connect(_on_button_unhover.bind(_coop_btn))

func _on_coop_pressed() -> void:
	SFX.play_ui("ui_click", -6.0, 1.2)
	_fade_out_menu_music()
	_coop_btn.disabled = true
	var transition := preload("res://scenes/scene_transition.tscn").instantiate()
	get_tree().root.add_child(transition)
	transition.change_to(COOP_SCENE)

func _add_version_label() -> void:
	var font := load("res://Baby Doll.otf") as Font
	var label := Label.new()
	label.name = "VersionLabel"
	label.text = VERSION
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", 18)
	label.add_theme_color_override("font_color", Color(0.8, 0.8, 0.8, 0.6))
	label.add_theme_constant_override("outline_size", 3)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	label.offset_left = -160.0
	label.offset_top = -44.0
	label.offset_right = -16.0
	label.offset_bottom = -16.0
	label.modulate.a = 0.0
	add_child(label)

func animate_intro():
	_intro_music = AudioStreamPlayer.new()
	_intro_music.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	_intro_music.process_mode = Node.PROCESS_MODE_ALWAYS
	_intro_music.bus = &"Music"
	_intro_music.stream = preload("res://ivan_luzan-epic-hybrid-logo-157092.mp3")
	_intro_music.volume_db = -4.0
	add_child(_intro_music)
	_intro_music.play()
	await animate_mole_hop()
	await get_tree().create_timer(0.15).timeout
	_fade_out_intro_music()
	animate_menu_reveal()

func _fade_out_intro_music() -> void:
	if not _intro_music:
		return
	var tween := create_tween()
	tween.tween_property(_intro_music, "volume_db", -40.0, 0.5)
	tween.tween_callback(_intro_music.queue_free)
	_start_menu_music()

func _start_menu_music() -> void:
	var music := AudioStreamPlayer.new()
	music.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	music.process_mode = Node.PROCESS_MODE_ALWAYS
	music.bus = &"Music"
	music.stream = preload("res://pink_sound-neon-symphony-phonk-house-background-music-for-video-21-second-533504.mp3")
	music.volume_db = -14.0
	music.pitch_scale = 0.8
	music.name = "MenuMusic"
	add_child(music)
	music.finished.connect(music.play)
	music.play()

func animate_mole_hop() -> void:
	var mole = $MoleAnimation
	var shadow = $MoleShadow
	var viewport_size: Vector2 = get_viewport_rect().size

	mole.size = MOLE_SIZE
	mole.pivot_offset = Vector2(MOLE_SIZE.x / 2.0, MOLE_SIZE.y)
	shadow.show()

	var start_x := -MOLE_SIZE.x - 100.0
	var end_x := viewport_size.x + MOLE_SIZE.x + 100.0
	var ground_y := viewport_size.y * GROUND_RATIO - MOLE_SIZE.y

	mole.position = Vector2(start_x, ground_y)
	shadow.position = Vector2(start_x + MOLE_SIZE.x / 2.0, ground_y + MOLE_SIZE.y)

	var tween := create_tween()
	tween.set_trans(Tween.TRANS_SINE)
	tween.set_ease(Tween.EASE_IN_OUT)
	tween.tween_method(
		func(t: float): _update_mole_hop(mole, shadow, t, start_x, end_x, ground_y),
		0.0, 1.0, HOP_DURATION
	)
	await tween.finished

	shadow.hide()

func _update_mole_hop(mole: Control, shadow: ColorRect, t: float, start_x: float, end_x: float, ground_y: float) -> void:
	var x: float = lerp(start_x, end_x, t)

	var hop_index := int(t * HOP_COUNT)
	if hop_index != _last_hop_index and hop_index < HOP_COUNT:
		_last_hop_index = hop_index
		SFX.play_ui("jump")

	var hop_phase := fmod(t * HOP_COUNT, 1.0)
	var arc := sin(hop_phase * PI)
	var y := ground_y - HOP_HEIGHT * arc

	mole.position = Vector2(x, y)
	mole.scale = Vector2(lerp(1.15, 0.9, arc), lerp(0.85, 1.15, arc))
	mole.rotation_degrees = sin(t * HOP_COUNT * PI * 2.0) * 6.0

	var shadow_squash: float = lerp(1.5, 0.6, arc)
	shadow.position = Vector2(x + MOLE_SIZE.x / 2.0, ground_y + MOLE_SIZE.y + 4.0)
	shadow.scale = Vector2(shadow_squash, 1.0 / shadow_squash)
	shadow.modulate.a = lerp(0.0, 0.4, 1.0 - arc)

func animate_menu_reveal() -> void:
	if _menu_revealed:
		return
	_menu_revealed = true
	var vbox = $CenterContainer/VBoxContainer
	_set_buttons_enabled(true)

	var tween := create_tween()
	tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tween.set_parallel(true)
	tween.tween_property(vbox, "modulate:a", 1.0, 0.55).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(vbox, "scale", Vector2(1.0, 1.0), 0.55).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

	var version_label := get_node_or_null("VersionLabel")
	if version_label:
		tween.tween_property(version_label, "modulate:a", 1.0, 0.55).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

func _set_buttons_enabled(enabled: bool) -> void:
	var play_btn = $CenterContainer/VBoxContainer/ButtonContainer/PlayButton
	var field_guide_btn = $CenterContainer/VBoxContainer/ButtonContainer/FieldGuideButton
	var browser_btn = $CenterContainer/VBoxContainer/ButtonContainer/LevelBrowserButton
	var quit_btn = $CenterContainer/VBoxContainer/BottomRow/QuitButton
	var credits_btn = $CenterContainer/VBoxContainer/BottomRow/CreditsButton
	var editor_btn = $CenterContainer/VBoxContainer/BottomRow/EditorButton
	var settings_btn = $CenterContainer/VBoxContainer/BottomRow/SettingsButton
	play_btn.disabled = not enabled
	field_guide_btn.disabled = not enabled
	browser_btn.disabled = not enabled
	quit_btn.disabled = not enabled
	credits_btn.disabled = not enabled
	editor_btn.disabled = not enabled
	settings_btn.disabled = not enabled
	if _coop_btn != null:
		_coop_btn.disabled = not enabled
	if enabled:
		if _coop_btn != null:
			_coop_btn.pivot_offset = _coop_btn.size / 2.0
		play_btn.pivot_offset = play_btn.size / 2.0
		browser_btn.pivot_offset = browser_btn.size / 2.0
		field_guide_btn.pivot_offset = field_guide_btn.size / 2.0
		quit_btn.pivot_offset = quit_btn.size / 2.0
		credits_btn.pivot_offset = credits_btn.size / 2.0
		editor_btn.pivot_offset = editor_btn.size / 2.0
		settings_btn.pivot_offset = settings_btn.size / 2.0

func _on_button_hover(button: Button) -> void:
	if button.disabled:
		return
	SFX.play_ui("ui_hover", -18.0, 1.8)
	var tween := create_tween()
	tween.tween_property(button, "scale", Vector2(1.08, 1.08), 0.12).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(button, "modulate:a", 1.1, 0.12)

func _on_button_unhover(button: Button) -> void:
	var tween := create_tween()
	tween.tween_property(button, "scale", Vector2(1.0, 1.0), 0.1).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(button, "modulate:a", 1.0, 0.1)

func _fade_out_menu_music() -> void:
	var music = get_node_or_null("MenuMusic")
	if music:
		# Bound to the player rather than to this screen: the player is
		# PROCESS_MODE_ALWAYS, so the fade still runs after the wipe pauses the
		# tree. A tween bound to this screen would freeze mid-fade and the music
		# would be cut off abruptly by the scene change.
		var tween := music.create_tween()
		tween.tween_property(music, "volume_db", -40.0, 0.8)
		tween.tween_callback(music.queue_free)

func _on_play_pressed() -> void:
	SFX.play_ui("ui_click", -6.0, 1.2)
	_fade_out_menu_music()
	var play_btn = $CenterContainer/VBoxContainer/ButtonContainer/PlayButton
	play_btn.disabled = true
	Inventory.reset()
	# A banked station belongs to the run that banked it, so a fresh game from
	# the title screen must not inherit the last one's checkpoint.
	Progress.clear_respawn()
	var target := "res://scenes/molevillage.tscn"
	var transition := preload("res://scenes/scene_transition.tscn").instantiate()
	get_tree().root.add_child(transition)
	transition.change_to(target)

## Opens the community level browser. It has no campaign state of its own; PLAY
## in that screen hands a downloaded level to the Level Editor through a
## one-shot launch request and keeps the author's own editor autosave separate.
func _on_level_browser_pressed() -> void:
	SFX.play_ui("ui_click", -6.0, 1.2)
	_fade_out_menu_music()
	var browser_btn = $CenterContainer/VBoxContainer/ButtonContainer/LevelBrowserButton
	browser_btn.disabled = true
	var transition := preload("res://scenes/scene_transition.tscn").instantiate()
	get_tree().root.add_child(transition)
	transition.change_to(BROWSER_SCENE)

func _on_field_guide_pressed() -> void:
	SFX.play_ui("ui_click", -6.0, 1.2)
	var info_popup = get_node_or_null("InfoPopup")
	if info_popup:
		info_popup.open()

## Closes the downloadable game. The button is hidden in the browser build,
## where the page owns the tab and quitting is not ours to do.
func _on_quit_pressed() -> void:
	SFX.play_ui("ui_click", -6.0, 1.2)
	_fade_out_menu_music()
	get_tree().quit()

## Opens the credits roll. The same scene the win screen plays, reached from the
## title screen so it can be watched without finishing the game first. The menu
## music is faded out first for the same reason as the other exits: the roll brings
## its own track, and two at once would sit on top of each other.
func _on_credits_pressed() -> void:
	SFX.play_ui("ui_click", -6.0, 1.2)
	_fade_out_menu_music()
	var credits_btn = $CenterContainer/VBoxContainer/BottomRow/CreditsButton
	credits_btn.disabled = true
	var transition := preload("res://scenes/scene_transition.tscn").instantiate()
	get_tree().root.add_child(transition)
	transition.change_to(CREDITS_SCENE)

## Opens the level editor. It is a self-contained scene: it brings its own
## TileSet palette, enemy roster and playtest camera, so the only campaign state
## it touches is the mole it borrows for a playtest.
func _on_editor_pressed() -> void:
	SFX.play_ui("ui_click", -6.0, 1.2)
	_fade_out_menu_music()
	var editor_btn = $CenterContainer/VBoxContainer/BottomRow/EditorButton
	editor_btn.disabled = true
	var transition := preload("res://scenes/scene_transition.tscn").instantiate()
	get_tree().root.add_child(transition)
	transition.change_to(EDITOR_SCENE)

## Opens the settings screen, which owns the on-screen touch controls toggle (and
## anything else added there later). Like the pause menu's SETTINGS button, this
## just hands the screen over; the screen restores the previous pause state when
## it closes.
func _on_settings_pressed() -> void:
	SFX.play_ui("ui_click", -6.0, 1.2)
	SettingsMenu.open()
