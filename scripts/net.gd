extends Node
## Co-op session for the story mode: friends join one host and play the campaign
## levels together.
##
## Players find each other with a room code. Everyone connects out to the co-op
## relay (server/coop/coop_relay.py) over a WebSocket, the host gets a code, and
## friends join with it - no IP addresses or port forwarding, and it works from
## the Web export too. relay_peer.gd plugs the relay into Godot's multiplayer, so
## the RPCs below are the same as they would be over a direct connection.
##
## How a session plays:
##   - every player keeps their own save, inventory, shop and hearts, and runs
##     their own copy of each level. Nothing here takes over the campaign.
##   - the host leads. Whenever the host arrives in a level, everyone else is
##     pulled into the same level and dropped next to the host. Anyone can still
##     wander off through a door on their own.
##   - each player streams their mole's position and animation, and everyone in
##     the same level sees the others as a tinted, name-tagged mole (see
##     coop_puppet.gd).
##   - dug tiles and killed enemies are shared between players in the same level.
##     The host keeps a log of both per level, so someone arriving later sees the
##     level as the others left it. A level's log is dropped once nobody is in it,
##     so walking back into an empty level starts it fresh, as in single player.

const TileBreakSFX := preload("res://scripts/tile_break_sfx.gd")
const Puppet := preload("res://scripts/coop_puppet.gd")
const RelayPeer := preload("res://scripts/relay_peer.gd")

## The co-op relay (the holy-moley-coop service in render.yaml).
const RELAY_URL := "wss://holy-moley-coop.onrender.com"
## Plain HTTP on the same service. A free Render service sleeps when idle, so
## the lobby pings this on open to have it awake by the time anyone hosts.
const RELAY_HEALTH_URL := "https://holy-moley-coop.onrender.com/health"
## Clients, on top of the host. The relay enforces the same cap.
const MAX_CLIENTS := 3
const MENU_SCENE := "res://scenes/multiplayer_menu.tscn"
const TITLE_SCENE := "res://scenes/intro.tscn"
const START_SCENE := "res://scenes/molevillage.tscn"
const TRANSITION_SCENE := "res://scenes/scene_transition.tscn"
const DEFAULT_NAME := "MOLE"
const FONT_PATH := "res://Baby Doll.otf"

## Scenes the party never travels to together: menus, the editor and the end
## screens. A host dying does not drag everyone to the game over screen.
const SOLO_SCENES := [
	"res://scenes/intro.tscn",
	"res://scenes/multiplayer_menu.tscn",
	"res://scenes/game_over.tscn",
	"res://scenes/win_screen.tscn",
	"res://scenes/credits.tscn",
	"res://scenes/level_editor.tscn",
	"res://scenes/level_browser.tscn",
]

## Custom levels all run in this one scene, built from a level file. The host
## sends that file to everyone before pulling them in (see Custom levels below).
const COMMUNITY_SCENE := "res://scenes/community_play.tscn"
const BROWSER_SCENE := "res://scenes/level_browser.tscn"
const COOP_LEVEL_PATH := "user://coop_community_level.json"
## Compressed size cap, under the relay's 512 KB message limit.
const MAX_LEVEL_PACKET := 400 * 1024
const MAX_LEVEL_TEXT := 8 * 1024 * 1024

## Mole state packets per second.
const STATE_RATE := 20.0
## How often enemies are rescanned (new ones spawn) and empty levels' logs pruned.
const SCAN_INTERVAL := 1.0
## Frames to let a freshly loaded level settle before catching it up.
const ARRIVAL_SETTLE_FRAMES := 3

## Distinct tints so the moles in one level stay tellable apart. Each joiner
## takes the lowest free slot, so a colour is only reused once someone leaves.
const PLAYER_COLORS: Array[Color] = [
	Color(1.0, 1.0, 1.0),
	Color(1.0, 0.6, 0.6),
	Color(0.6, 0.82, 1.0),
	Color(0.72, 1.0, 0.6),
]

signal roster_changed
signal session_ended(reason: String)
signal relay_awake

## The current room's code, once the relay has handed one out.
var room_code := ""
var relay_is_awake := false
var _waking := false

## peer id -> {"name": String, "color_idx": int}. Server-authoritative: clients
## only ever replace it wholesale from a roster broadcast.
var players: Dictionary = {}
var local_name := DEFAULT_NAME
var last_error := ""

var _bound := false
## Set while this peer is the one tearing the session down, so its own hang-up
## does not come back as a "the host left" message.
var _leaving := false

var _send_clock := 0.0
var _scan_clock := 0.0
## peer id -> coop_puppet node in the current scene.
var _puppets: Dictionary = {}
var _tracked_scene_id := 0
var _arrival_frames := -1
## The player this peer should fly to once both are in the same level: the host
## after being pulled along, or the partner a revived spectator was watching.
## 0 for nobody.
var _snap_target := 0
var _following := false
var _follow_target := ""

## Boss fights this player is already part of in the current level, keyed
## "scene|boss path". Keeps a fight from being announced back and forth: one a
## player was pulled into is not re-announced, and nobody already in it is pulled.
var _boss_fights_seen: Dictionary = {}
## A partner's boss fight in another level, waiting for this player to get there.
var _pending_boss: Dictionary = {}

## Every peer. peer id -> {"path": scene, "alive": bool} from their latest state
## packet, so a dead player knows who is still standing and where.
var _peer_status: Dictionary = {}

## Host only. peer id -> scene path that peer last reported being in.
var _peer_scenes: Dictionary = {}
## Host only. scene path -> {"tiles": Array, "enemies": Dictionary}
var _scene_logs: Dictionary = {}

var _toast_layer: CanvasLayer = null
var _toast_label: Label = null
var _toast_tween: Tween = null


func _ready() -> void:
	# Packets keep flowing while a level is paused behind the pause menu.
	process_mode = Node.PROCESS_MODE_ALWAYS


# --- Queries -----------------------------------------------------------------

func is_online() -> bool:
	var peer := multiplayer.multiplayer_peer
	return _in_session(peer) \
		and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func is_connecting() -> bool:
	var peer := multiplayer.multiplayer_peer
	return _in_session(peer) \
		and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTING


func _in_session(peer: MultiplayerPeer) -> bool:
	return peer != null and not peer is OfflineMultiplayerPeer


func is_host() -> bool:
	return is_online() and multiplayer.is_server()


func local_id() -> int:
	return multiplayer.get_unique_id()


func player_name_of(id: int) -> String:
	return str(players.get(id, {}).get("name", "PLAYER %d" % id))


func player_color_of(id: int) -> Color:
	var index := int(players.get(id, {}).get("color_idx", 0))
	return PLAYER_COLORS[index % PLAYER_COLORS.size()]


## Peer ids in a stable order, for the lobby list.
func peer_ids() -> Array[int]:
	var ids: Array[int] = []
	for id in players:
		ids.append(int(id))
	ids.sort()
	return ids


func is_party_scene(path: String) -> bool:
	return not path.is_empty() and not path in SOLO_SCENES and ResourceLoader.exists(path)


# --- Session -----------------------------------------------------------------

## Opens a room on the relay. The code arrives a moment later through
## roster_changed (see _on_room_hosted).
func host_room() -> Error:
	close_session()
	var peer := RelayPeer.new()
	peer.room_hosted.connect(_on_room_hosted)
	# The connection is started before the peer is handed to the multiplayer
	# API: Godot rejects a peer that is not already connecting.
	var err: Error = peer.host_room(RELAY_URL)
	if err != OK:
		last_error = peer.error_message
		return err
	_begin(peer)
	roster_changed.emit()
	return OK


func join_room(code: String) -> Error:
	var clean := code.strip_edges().to_upper()
	if clean.is_empty():
		last_error = "ENTER A ROOM CODE FIRST"
		return ERR_INVALID_PARAMETER
	close_session()
	var peer := RelayPeer.new()
	var err: Error = peer.join_room(RELAY_URL, clean)
	if err != OK:
		last_error = peer.error_message
		return err
	_begin(peer)
	roster_changed.emit()
	return OK


func _begin(peer: MultiplayerPeer) -> void:
	close_session()
	_reset_state()
	# Every player hears about every other player straight from the relay, so
	# Godot's own host-relays-for-clients layer stays out of the way.
	(multiplayer as SceneMultiplayer).server_relay = false
	multiplayer.multiplayer_peer = peer
	_bind_signals()
	_leaving = false


func _on_room_hosted(code: String) -> void:
	room_code = code
	_add_player(1, _clean_name(local_name))
	roster_changed.emit()


func set_local_name(player_name: String) -> void:
	local_name = _clean_name(player_name)


func close_session() -> void:
	_leaving = true
	var peer := multiplayer.multiplayer_peer
	if _in_session(peer):
		peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	room_code = ""
	_clear_puppets()
	if _spectating:
		_stop_spectate()


## A free Render service sleeps after a while with no traffic and takes up to a
## minute to wake. The lobby calls this when it opens, so the relay is usually
## up before anyone presses HOST or JOIN. relay_awake fires once it answers.
func wake_relay() -> void:
	if relay_is_awake or _waking:
		return
	_waking = true
	var http := HTTPRequest.new()
	http.timeout = 90.0
	add_child(http)
	http.request_completed.connect(_on_wake_completed.bind(http))
	if http.request(RELAY_HEALTH_URL) != OK:
		_waking = false
		http.queue_free()


func _on_wake_completed(result: int, code: int, _headers: PackedStringArray,
		_body: PackedByteArray, http: HTTPRequest) -> void:
	_waking = false
	http.queue_free()
	if result == HTTPRequest.RESULT_SUCCESS and code == 200:
		relay_is_awake = true
		relay_awake.emit()


## The relay's reason for a failed or dropped connection, when it gave one.
func _relay_error() -> String:
	var peer := multiplayer.multiplayer_peer
	if peer != null and peer.get_script() == RelayPeer:
		return str(peer.get("error_message"))
	return ""


func quit_to_title() -> void:
	close_session()
	_reset_state()
	_change_scene(TITLE_SCENE)


## Host only: leaves the lobby for the campaign. Everyone already connected is
## pulled along when the host arrives (see _on_scene_arrived).
func start_game() -> bool:
	if not is_host():
		last_error = "Only the host can start."
		return false
	_prepare_run()
	_change_scene(START_SCENE)
	return true


# --- Per frame ---------------------------------------------------------------

func _process(delta: float) -> void:
	var scene := get_tree().current_scene
	_watch_scene(scene)
	if not is_online():
		return
	if _arrival_frames >= 0:
		_arrival_frames -= 1
		if _arrival_frames < 0:
			_catch_up(scene)
	if not _pending_boss.is_empty() and scene != null \
			and scene.scene_file_path == _pending_boss["path"] \
			and _arrival_frames < 0 and _local_mole() != null:
		_join_boss_fight(scene, _pending_boss["rel"], _pending_boss["at"])
	if _spectating:
		_update_spectate(delta)
	_send_clock += delta
	if _send_clock >= 1.0 / STATE_RATE:
		_send_clock = 0.0
		_send_state(scene)
	_scan_clock += delta
	if _scan_clock >= SCAN_INTERVAL:
		_scan_clock = 0.0
		_track_enemies(scene)
		if is_host():
			_prune_logs()


func _watch_scene(scene: Node) -> void:
	var id := scene.get_instance_id() if scene != null else 0
	if id == _tracked_scene_id:
		return
	_tracked_scene_id = id
	_puppets.clear()
	_end_spirit(false)
	# Reaching a new level brings a spectator back: the mole that loads with it
	# is alive and at full health.
	if _spectating:
		_stop_spectate()
	# A level's boss fights reset when the level does.
	_boss_fights_seen.clear()
	# Damage dealt to bosses elsewhere no longer counts; damage partners already
	# dealt to a fight in this level (one this player is travelling to) does.
	var entered: String = scene.scene_file_path if scene != null else ""
	for key in _boss_damage.keys():
		if not str(key).begins_with(entered + "|"):
			_boss_damage.erase(key)
	if scene != null:
		_on_scene_arrived(scene)


func _on_scene_arrived(scene: Node) -> void:
	var path := scene.scene_file_path
	if path == TITLE_SCENE and _in_session(multiplayer.multiplayer_peer):
		# Back on the title screen means out of the session.
		close_session()
		_reset_state()
		return
	if not is_online() or not is_party_scene(path):
		return
	_arrival_frames = ARRIVAL_SETTLE_FRAMES
	if is_host():
		_peer_scenes[1] = path
		if path == COMMUNITY_SCENE and not _share_custom_level(0):
			return
		_party_travel.rpc(path)


func _local_mole() -> Node2D:
	var scene := get_tree().current_scene
	if scene == null:
		return null
	var mole := get_tree().get_first_node_in_group("mole") as Node2D
	if mole == null or not scene.is_ancestor_of(mole):
		return null
	return mole


func _send_state(scene: Node) -> void:
	var path := scene.scene_file_path if scene != null else ""
	if is_host():
		_peer_scenes[1] = path
	var data: Array = []
	var mole := _local_mole()
	if mole != null and is_party_scene(path):
		var sprite := mole.get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
		if sprite != null:
			data = [
				mole.global_position, mole.scale,
				sprite.animation, sprite.frame, sprite.flip_h,
				sprite.position, sprite.scale, sprite.rotation,
				# The whole colour, so a partner's spirit form shows up here too.
				sprite.modulate, mole.visible and sprite.visible,
				# Dead (dying, or spectating): partners stop counting this player
				# as someone a spectator can watch.
				_spectating or bool(mole.get("_dying")),
			]
	_player_state.rpc(path, data)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _player_state(path: String, data: Array) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if is_host():
		_peer_scenes[sender] = path
	_peer_status[sender] = {
		"path": path,
		"alive": not data.is_empty() and not (data.size() > 10 and bool(data[10])),
	}
	var scene := get_tree().current_scene
	if scene == null or data.is_empty() or scene.scene_file_path != path:
		_remove_puppet(sender)
		return
	var puppet := _puppet_for(sender, scene)
	if puppet == null:
		return
	puppet.apply_state(data)
	if _snap_target == sender and not _spectating and _spirit_to(data[0]):
		_snap_target = 0


## Instant placement, for when there is no time for the spirit flight.
func _place_at(target: Vector2) -> bool:
	var mole := _local_mole()
	if mole == null:
		return false
	# Exactly on the target: any sideways offset could land inside a wall.
	mole.global_position = target
	if mole is CharacterBody2D:
		(mole as CharacterBody2D).velocity = Vector2.ZERO
	var camera := mole.get_node_or_null("Camera2D") as Camera2D
	if camera != null:
		camera.reset_smoothing()
	return true


# --- Spirit flight -------------------------------------------------------------
#
# How a co-op teleport looks: the mole flashes and turns into a see-through,
# glowing spirit, floats up, sails along an arc to where it is going with a
# trail of fading afterimages, then pops back into a solid mole. The camera
# rides along with it. While it is a spirit the mole takes no input, cannot be
# hurt and touches nothing (its collision layer is cleared), so it cannot set
# off a trigger or a pickup on the way past.

const SPIRIT_COLOR := Color(0.62, 0.92, 1.0, 0.55)
const SPIRIT_FLASH := Color(3.0, 3.0, 3.0, 1.0)
const SPIRIT_RISE := 70.0
const SPIRIT_TRANSFORM_TIME := 0.4
const SPIRIT_ARRIVE_TIME := 0.35
const SPIRIT_SPEED := 1400.0
const SPIRIT_MIN_FLIGHT := 0.6
const SPIRIT_MAX_FLIGHT := 1.8
const SPIRIT_TRAIL_INTERVAL := 0.045
## Closer than this and the mole is simply set down: a flight would only wobble.
const SPIRIT_MIN_DISTANCE := 24.0

var _spirit_tween: Tween = null
var _spirit_mole: Node2D = null
var _spirit_restore: Dictionary = {}
var _spirit_trail_clock := 0.0


## Flies the local mole to `target` as a spirit, then runs `on_arrive`. False
## when there is no local mole yet (callers retry), true once the flight is
## under way - or done already, if the target is right here.
func _spirit_to(target: Vector2, on_arrive: Callable = Callable()) -> bool:
	var mole := _local_mole()
	if mole == null:
		return false
	_end_spirit(false)
	if mole.global_position.distance_to(target) < SPIRIT_MIN_DISTANCE:
		_place_at(target)
		if on_arrive.is_valid():
			on_arrive.call()
		return true
	var sprite := mole.get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
	_spirit_mole = mole
	_spirit_restore = {
		"physics": mole.is_physics_processing(),
		"input": mole.is_processing_input(),
		"layer": (mole as CollisionObject2D).collision_layer if mole is CollisionObject2D else 0,
		"modulate": sprite.modulate if sprite != null else Color.WHITE,
		"scale": sprite.scale if sprite != null else Vector2.ONE,
		"on_arrive": on_arrive,
	}
	mole.set_physics_process(false)
	mole.set_process_input(false)
	if mole is CollisionObject2D:
		(mole as CollisionObject2D).collision_layer = 0
	if mole is CharacterBody2D:
		(mole as CharacterBody2D).velocity = Vector2.ZERO
	Inventory.transition_invulnerable = true
	if sprite != null and sprite.sprite_frames != null and sprite.sprite_frames.has_animation(&"jump"):
		sprite.play(&"jump")
	SFX.play("heal", mole.global_position, -6.0, 0.05, 1.3)

	var start := mole.global_position
	var lifted := start + Vector2(0.0, -SPIRIT_RISE)
	var distance := lifted.distance_to(target)
	# The arc peaks above both ends, higher for a longer trip, like a soul being
	# carried rather than a straight slide.
	var peak := (lifted + target) * 0.5 + Vector2(0.0, -clampf(distance * 0.35, 140.0, 600.0))
	var flight := clampf(distance / SPIRIT_SPEED, SPIRIT_MIN_FLIGHT, SPIRIT_MAX_FLIGHT)
	_spirit_trail_clock = 0.0

	_spirit_tween = create_tween()
	# A boss cutscene can pause the tree; the flight has to keep going.
	_spirit_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	# 1. Turn into a spirit: a white flash, then fade to a pale glow and rise.
	if sprite != null:
		_spirit_tween.tween_property(sprite, "modulate", SPIRIT_FLASH, 0.08)
		_spirit_tween.tween_property(sprite, "modulate", SPIRIT_COLOR, SPIRIT_TRANSFORM_TIME - 0.08) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		_spirit_tween.parallel().tween_property(sprite, "scale", _spirit_restore["scale"] * Vector2(0.85, 1.15), SPIRIT_TRANSFORM_TIME - 0.08)
	_spirit_tween.parallel().tween_method(_spirit_set_position, start, lifted, SPIRIT_TRANSFORM_TIME - 0.08) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	# 2. Fly along the arc.
	_spirit_tween.tween_method(_spirit_fly.bind(lifted, peak, target), 0.0, 1.0, flight) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	# 3. Pop back into a solid mole.
	if sprite != null:
		_spirit_tween.tween_property(sprite, "modulate", SPIRIT_FLASH, 0.07)
		_spirit_tween.parallel().tween_property(sprite, "scale", _spirit_restore["scale"] * Vector2(1.25, 0.8), 0.07)
		_spirit_tween.tween_property(sprite, "modulate", _spirit_restore["modulate"], SPIRIT_ARRIVE_TIME - 0.07)
		_spirit_tween.parallel().tween_property(sprite, "scale", _spirit_restore["scale"], SPIRIT_ARRIVE_TIME - 0.07) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_spirit_tween.tween_callback(_end_spirit.bind(true))
	return true


func _spirit_set_position(pos: Vector2) -> void:
	if is_instance_valid(_spirit_mole):
		_spirit_mole.global_position = pos


## One step along the quadratic arc, plus the afterimage trail.
func _spirit_fly(t: float, from: Vector2, peak: Vector2, to: Vector2) -> void:
	if not is_instance_valid(_spirit_mole):
		return
	var u := 1.0 - t
	var pos := from * (u * u) + peak * (2.0 * u * t) + to * (t * t)
	var sprite := _spirit_mole.get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
	if sprite != null and absf(pos.x - _spirit_mole.global_position.x) > 0.5:
		sprite.flip_h = pos.x < _spirit_mole.global_position.x
	_spirit_mole.global_position = pos
	_spirit_trail_clock += get_process_delta_time()
	if _spirit_trail_clock >= SPIRIT_TRAIL_INTERVAL:
		_spirit_trail_clock = 0.0
		_spawn_spirit_echo(sprite)


func _spawn_spirit_echo(sprite: AnimatedSprite2D) -> void:
	if sprite == null or sprite.sprite_frames == null:
		return
	var scene := get_tree().current_scene
	if scene == null:
		return
	var texture := sprite.sprite_frames.get_frame_texture(sprite.animation, sprite.frame)
	if texture == null:
		return
	var echo := Sprite2D.new()
	echo.texture = texture
	echo.flip_h = sprite.flip_h
	echo.z_index = 1
	echo.modulate = Color(SPIRIT_COLOR.r, SPIRIT_COLOR.g, SPIRIT_COLOR.b, 0.4)
	var additive := CanvasItemMaterial.new()
	additive.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	echo.material = additive
	scene.add_child(echo)
	echo.global_position = sprite.global_position
	echo.global_scale = sprite.global_scale
	var fade := echo.create_tween()
	fade.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	fade.set_parallel(true)
	fade.tween_property(echo, "modulate:a", 0.0, 0.35)
	fade.tween_property(echo, "scale", echo.scale * 0.7, 0.35)
	fade.chain().tween_callback(echo.queue_free)


## Hands the mole back. `arrived` is false when a flight is cut short (a scene
## change, or a newer flight), in which case the arrival callback is dropped.
func _end_spirit(arrived: bool) -> void:
	if _spirit_tween != null and _spirit_tween.is_valid():
		_spirit_tween.kill()
	_spirit_tween = null
	var mole := _spirit_mole
	var restore := _spirit_restore
	_spirit_mole = null
	_spirit_restore = {}
	if restore.is_empty():
		return
	if is_instance_valid(mole):
		var sprite := mole.get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
		if sprite != null:
			sprite.modulate = restore["modulate"]
			sprite.scale = restore["scale"]
		mole.set_physics_process(bool(restore["physics"]))
		mole.set_process_input(bool(restore["input"]))
		if mole is CollisionObject2D:
			(mole as CollisionObject2D).collision_layer = int(restore["layer"])
		if mole is CharacterBody2D:
			(mole as CharacterBody2D).velocity = Vector2.ZERO
		if arrived:
			SFX.play("land", mole.global_position, -6.0, 0.1, 1.2)
	# A scene wipe raises this too; it lowers it itself when it is done.
	if not _transition_in_flight():
		Inventory.transition_invulnerable = false
	var on_arrive: Callable = restore["on_arrive"]
	if arrived and on_arrive.is_valid():
		on_arrive.call()


func _puppet_for(id: int, scene: Node) -> Puppet:
	var existing = _puppets.get(id)
	if existing != null and is_instance_valid(existing) and existing.get_parent() == scene:
		return existing
	var mole := _local_mole()
	if mole == null:
		return null
	var sprite := mole.get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
	if sprite == null:
		return null
	var puppet := Puppet.new()
	puppet.name = "CoopPlayer%d" % id
	puppet.setup(sprite.sprite_frames, mole.get_node_or_null("MoleLight") as PointLight2D,
		player_name_of(id), player_color_of(id))
	scene.add_child(puppet)
	_puppets[id] = puppet
	return puppet


func _remove_puppet(id: int) -> void:
	var puppet = _puppets.get(id)
	_puppets.erase(id)
	if puppet != null and is_instance_valid(puppet):
		puppet.queue_free()


func _clear_puppets() -> void:
	for id in _puppets.keys():
		_remove_puppet(id)


# --- Custom levels -------------------------------------------------------------
#
# The host picks a level in the Level Browser (opened from the lobby) and plays
# it. On arriving, the host sends the level file to everyone - compressed, since
# it goes through the relay - and then pulls them in the usual way. Everyone's
# community_play.tscn is built from the same file, so dug tiles and defeated
# enemies line up exactly as they do in the story levels.

## Hash of the custom level this player last loaded or was sent, so a retry of
## the same level keeps its checkpoint and a new one is told apart.
var _custom_level_hash := 0
## Set when the host switched to a different custom level while this player is
## still in the old one: both use the same scene, so "already here" is not.
var _custom_level_changed := false


## Host only: opens the Level Browser without leaving the room. Whatever level
## is played from there, the room is brought along.
func open_custom_levels() -> void:
	if is_host():
		_change_scene(BROWSER_SCENE)


## Host only: sends the level being played to one peer (or everyone, for 0).
## False when there is nothing that can be sent, so nobody is pulled into a
## level they could not build.
func _share_custom_level(to: int) -> bool:
	var path := LevelShare.community_play_level()
	if path.is_empty() or not FileAccess.file_exists(path):
		return false
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return false
	var payload := text.to_utf8_buffer().compress(FileAccess.COMPRESSION_GZIP)
	if payload.size() > MAX_LEVEL_PACKET:
		toast("THIS LEVEL IS TOO BIG TO SHARE IN CO-OP")
		return false
	var level_hash := text.hash()
	if level_hash != _custom_level_hash:
		# A different level in the same scene: the last one's digs and kills
		# must not be replayed onto it.
		_scene_logs.erase(COMMUNITY_SCENE)
		_custom_level_hash = level_hash
	if to == 0:
		_receive_custom_level.rpc(payload)
	else:
		_receive_custom_level.rpc_id(to, payload)
	return true


@rpc("authority", "call_remote", "reliable")
func _receive_custom_level(payload: PackedByteArray) -> void:
	if payload.size() > MAX_LEVEL_PACKET:
		return
	var bytes := payload.decompress_dynamic(MAX_LEVEL_TEXT, FileAccess.COMPRESSION_GZIP)
	if bytes.is_empty():
		return
	var text := bytes.get_string_from_utf8()
	var parsed = JSON.parse_string(text)
	if not (parsed is Dictionary) or not (parsed.has("blocks") and parsed.has("enemies")):
		return
	var level_hash := text.hash()
	if level_hash == _custom_level_hash and LevelShare.community_play_level() == COOP_LEVEL_PATH:
		# The same level again (a retry, or a late joiner's resend): keep any
		# checkpoint banked in it.
		return
	var file := FileAccess.open(COOP_LEVEL_PATH, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(text)
	file.close()
	var scene := get_tree().current_scene
	_custom_level_changed = level_hash != _custom_level_hash and scene != null \
			and scene.scene_file_path == COMMUNITY_SCENE
	_custom_level_hash = level_hash
	LevelShare.begin_community_play(COOP_LEVEL_PATH)


# --- Party travel --------------------------------------------------------------

@rpc("authority", "call_remote", "reliable")
func _party_travel(path: String) -> void:
	_follow(path)


func _follow(target: String) -> void:
	if not is_party_scene(target):
		return
	_follow_target = target
	if _following:
		return
	_following = true
	while _transition_in_flight():
		await get_tree().process_frame
	_following = false
	var path := _follow_target
	if not is_online():
		return
	var scene := get_tree().current_scene
	# Already here (the host walked in on us): stay put - unless it is a custom
	# level and the host has moved on to a different one in the same scene.
	var reload := _custom_level_changed and path == COMMUNITY_SCENE
	_custom_level_changed = false
	if scene != null and scene.scene_file_path == path and not reload:
		return
	if scene != null and scene.scene_file_path == MENU_SCENE:
		_prepare_run()
	_snap_target = 1
	_change_scene(path)


## The same fresh-run reset the title screen's PLAY does.
func _prepare_run() -> void:
	Inventory.reset()
	Progress.clear_respawn()


func _change_scene(path: String) -> void:
	while _transition_in_flight():
		await get_tree().process_frame
	var transition = load(TRANSITION_SCENE).instantiate()
	get_tree().root.add_child(transition)
	transition.change_to(path)


## True while a circle wipe is still on screen. That node frees itself once the
## incoming scene has settled, so its presence is the signal.
func _transition_in_flight() -> bool:
	for child in get_tree().root.get_children():
		if child is CanvasLayer and child.has_method("change_to"):
			return true
	return false


# --- Shared tiles ------------------------------------------------------------

## Called by tile_break_sfx.gd for every break that started on this peer.
func report_tile_break(tilemap: TileMap, tile_pos: Vector2i, force: bool, layer: int) -> void:
	if not is_online():
		return
	var scene := get_tree().current_scene
	if scene == null or not scene.is_ancestor_of(tilemap):
		return
	var path := scene.scene_file_path
	if not is_party_scene(path):
		return
	var map_path := str(scene.get_path_to(tilemap))
	_tile_broken.rpc(path, map_path, tile_pos, force, layer)
	if is_host():
		_log_tile(path, map_path, tile_pos, force, layer)


@rpc("any_peer", "call_remote", "reliable")
func _tile_broken(path: String, map_path: String, tile_pos: Vector2i, force: bool, layer: int) -> void:
	if is_host():
		_log_tile(path, map_path, tile_pos, force, layer)
	var scene := get_tree().current_scene
	if scene == null or scene.scene_file_path != path:
		return
	_apply_break(scene, map_path, tile_pos, force, layer, false)


func _apply_break(scene: Node, map_path: String, tile_pos: Vector2i, force: bool, layer: int, quiet: bool) -> void:
	var tilemap := scene.get_node_or_null(map_path) as TileMap
	if tilemap == null:
		return
	TileBreakSFX.applying_remote = true
	TileBreakSFX.silent = quiet
	if layer < 0:
		TileBreakSFX.break_tile(tilemap, tile_pos, tilemap.get_parent(), force)
	else:
		TileBreakSFX.break_decoration_tile(tilemap, tile_pos, tilemap.get_parent(),
			TileBreakSFX.DEBRIS_Z, Vector2.ZERO, false, layer)
	TileBreakSFX.applying_remote = false
	TileBreakSFX.silent = false


# --- Spectating ----------------------------------------------------------------
#
# A player who dies while a partner is still standing does not get the game over
# screen. Their mole disappears and the camera follows a living partner instead
# (left / right switch between them), until the party reaches the next level or
# starts a boss fight, either of which brings them back at full health. If the
# partners being watched all leave for another level, the spectator follows
# them there. Only when nobody is left standing does the game over screen come.

const SPECTATE_CAMERA_SPEED := 6.0

var _spectating := false
var _spectate_mole: Node2D = null
var _spectate_target := 0
var _spectate_camera: Camera2D = null
var _spectate_layer: CanvasLayer = null
var _spectate_name: Label = null
var _spectate_arrows: Array[Button] = []
var _spectate_travelling := false
var _spectate_saved_layer := 0


## Whether someone else in the session is still alive in a level.
func has_living_partner() -> bool:
	return is_online() and not _living_partners("").is_empty()


## Living partners, optionally only those in `path`, in a stable order.
func _living_partners(path: String) -> Array[int]:
	var ids: Array[int] = []
	for id in _peer_status:
		var status: Dictionary = _peer_status[id]
		if not bool(status.get("alive", false)) or not players.has(id) or id == local_id():
			continue
		if not is_party_scene(str(status.get("path", ""))):
			continue
		if path.is_empty() or status["path"] == path:
			ids.append(int(id))
	ids.sort()
	return ids


## Called by mole.gd once its death animation has played. True when the death
## was turned into spectating, so the mole must not head for game over.
func try_spectate(mole: Node2D) -> bool:
	if _spectating or not has_living_partner():
		return false
	_spectating = true
	_spectate_mole = mole
	_spectate_target = 0
	_spectate_travelling = false
	mole.visible = false
	mole.set_physics_process(false)
	if mole is CollisionObject2D:
		_spectate_saved_layer = (mole as CollisionObject2D).collision_layer
		(mole as CollisionObject2D).collision_layer = 0
	_build_spectate_ui()
	var scene := get_tree().current_scene
	_spectate_camera = Camera2D.new()
	_spectate_camera.name = "SpectatorCamera"
	_spectate_camera.process_mode = Node.PROCESS_MODE_ALWAYS
	var mole_camera := mole.get_node_or_null("Camera2D") as Camera2D
	_spectate_camera.zoom = mole_camera.zoom if mole_camera != null else Vector2(0.65, 0.65)
	_spectate_camera.global_position = mole.global_position
	scene.add_child(_spectate_camera)
	_spectate_camera.make_current()
	_update_spectate(0.0)
	return true


func _update_spectate(delta: float) -> void:
	if not is_instance_valid(_spectate_mole):
		_stop_spectate()
		return
	var scene := get_tree().current_scene
	var here := _living_partners(scene.scene_file_path if scene != null else "")
	if not here.is_empty():
		if not _spectate_target in here:
			_set_spectate_target(here[0])
		if Input.is_action_just_pressed("ui_right"):
			_cycle_spectate(1)
		elif Input.is_action_just_pressed("ui_left"):
			_cycle_spectate(-1)
		var puppet = _puppets.get(_spectate_target)
		if puppet != null and is_instance_valid(puppet) and is_instance_valid(_spectate_camera):
			var weight := 1.0 if delta <= 0.0 else clampf(SPECTATE_CAMERA_SPEED * delta, 0.0, 1.0)
			_spectate_camera.global_position = _spectate_camera.global_position.lerp(
				(puppet as Node2D).global_position, weight)
		return
	# Nobody left standing in this level.
	var anywhere := _living_partners("")
	if anywhere.is_empty():
		_give_up_spectating()
		return
	# They have moved on to the next level: follow them there.
	if not _spectate_travelling:
		_spectate_travelling = true
		var target: int = anywhere[0] if not _spectate_target in anywhere else _spectate_target
		_snap_target = target
		if _spectate_name != null:
			_spectate_name.text = "FOLLOWING %s..." % player_name_of(target)
		_change_scene(str(_peer_status[target]["path"]))


func _cycle_spectate(step: int) -> void:
	var scene := get_tree().current_scene
	var here := _living_partners(scene.scene_file_path if scene != null else "")
	if here.size() < 2:
		return
	var index := here.find(_spectate_target)
	_set_spectate_target(here[posmod(index + step, here.size())])


func _set_spectate_target(id: int) -> void:
	_spectate_target = id
	if _spectate_name != null:
		_spectate_name.text = player_name_of(id)
		_spectate_name.add_theme_color_override("font_color", player_color_of(id))
	var scene := get_tree().current_scene
	var several := _living_partners(scene.scene_file_path if scene != null else "").size() > 1
	for arrow in _spectate_arrows:
		arrow.visible = several


## Tears down the spectator view. The mole itself is left alone: on a level
## change it is gone with the old level, and a revive brings it back separately.
func _stop_spectate() -> void:
	_spectating = false
	_spectate_travelling = false
	if is_instance_valid(_spectate_camera):
		_spectate_camera.queue_free()
	_spectate_camera = null
	if is_instance_valid(_spectate_layer):
		_spectate_layer.queue_free()
	_spectate_layer = null
	_spectate_name = null
	_spectate_arrows.clear()
	_spectate_mole = null


## Back on its feet where it fell, for a boss fight starting in this level. The
## boss join that follows flies it to the fight.
func _revive_from_spectate() -> void:
	var mole := _spectate_mole
	_stop_spectate()
	if not is_instance_valid(mole):
		return
	mole.visible = true
	if mole is CollisionObject2D:
		(mole as CollisionObject2D).collision_layer = _spectate_saved_layer
	if mole.has_method("revive_at"):
		mole.call("revive_at", mole.global_position)
	var camera := mole.get_node_or_null("Camera2D") as Camera2D
	if camera != null:
		camera.make_current()
		camera.reset_smoothing()
	toast("BACK IN THE FIGHT!")


## Nobody is left to watch (or the session ended): the death plays out as it
## does in single player, on the game over screen.
func _give_up_spectating() -> void:
	var mole := _spectate_mole
	_stop_spectate()
	if is_instance_valid(mole) and mole.has_method("_go_to_game_over"):
		mole.call("_go_to_game_over")


func _build_spectate_ui() -> void:
	var font := load(FONT_PATH) as Font
	_spectate_layer = CanvasLayer.new()
	_spectate_layer.name = "SpectatorUI"
	_spectate_layer.layer = 90
	_spectate_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_spectate_layer)

	# A soft dark wash over the world, so it is obvious this player is out.
	var tint := ColorRect.new()
	tint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tint.color = Color(0.05, 0.05, 0.12, 0.25)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_spectate_layer.add_child(tint)

	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	column.offset_left = -360.0
	column.offset_right = 360.0
	column.offset_top = 24.0
	column.add_theme_constant_override("separation", 2)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_spectate_layer.add_child(column)
	column.add_child(_spectate_label("SPECTATING", 26, Color(0.85, 0.85, 0.9), font))

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 18)
	column.add_child(row)
	var left := _spectate_arrow("<", -1, font)
	row.add_child(left)
	_spectate_name = _spectate_label("", 44, Color.WHITE, font)
	row.add_child(_spectate_name)
	var right := _spectate_arrow(">", 1, font)
	row.add_child(right)
	_spectate_arrows = [left, right]

	var note := _spectate_label("YOU'LL BE BACK AT THE NEXT LEVEL OR BOSS FIGHT", 20, Color(1.0, 0.9, 0.6), font)
	column.add_child(note)


func _spectate_label(text: String, size: int, color: Color, font: Font) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	label.add_theme_constant_override("outline_size", 8)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


## On-screen arrows as well as the keys, for touch players.
func _spectate_arrow(text: String, step: int, font: Font) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(56.0, 56.0)
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_override("font", font)
	button.add_theme_font_size_override("font_size", 34)
	button.visible = false
	button.pressed.connect(_cycle_spectate.bind(step))
	return button


# --- Boss fights ---------------------------------------------------------------

## Called by a boss (boss.gd, snail_dialogue.gd) the moment this player starts
## its fight. Everyone else is brought to `at` - travelling to this level first
## if they are somewhere else - and their own copy of the fight starts too.
func report_boss_fight(boss: Node, at: Vector2) -> void:
	if not is_online():
		return
	var scene := get_tree().current_scene
	if scene == null or not scene.is_ancestor_of(boss):
		return
	var path := scene.scene_file_path
	var rel := str(scene.get_path_to(boss))
	var key := path + "|" + rel
	# Pulled into this one by a partner: they already told everyone.
	if _boss_fights_seen.has(key):
		return
	_boss_fights_seen[key] = true
	_boss_fight_started.rpc(path, rel, at)


@rpc("any_peer", "call_remote", "reliable")
func _boss_fight_started(path: String, rel: String, at: Vector2) -> void:
	if not is_party_scene(path):
		return
	var scene := get_tree().current_scene
	if scene != null and scene.scene_file_path == path:
		if _boss_fights_seen.has(path + "|" + rel):
			return
		toast("%s STARTED A BOSS FIGHT!" % player_name_of(multiplayer.get_remote_sender_id()))
		# A boss fight is a new stage: a spectator in this level comes back for it.
		if _spectating:
			_revive_from_spectate()
		_join_boss_fight(scene, rel, at)
		return
	toast("%s STARTED A BOSS FIGHT - JOINING!" % player_name_of(multiplayer.get_remote_sender_id()))
	_pending_boss = {"path": path, "rel": rel, "at": at}
	# The host's own arrival would otherwise pull everyone after it.
	_snap_target = 0
	_travel_for_boss(path)


func _travel_for_boss(path: String) -> void:
	while _transition_in_flight():
		await get_tree().process_frame
	var scene := get_tree().current_scene
	if scene != null and scene.scene_file_path == path:
		return
	if scene != null and scene.scene_file_path == MENU_SCENE:
		_prepare_run()
	_change_scene(path)


## Flies the local mole, as a spirit, to where the partner started the fight,
## and starts this player's copy of the boss once it lands. A player already at
## this boss (reading its dialogue themselves) is not flown anywhere; their copy
## is just moved on to the fight.
func _join_boss_fight(scene: Node, rel: String, at: Vector2) -> void:
	_pending_boss = {}
	_boss_fights_seen[scene.scene_file_path + "|" + rel] = true
	var boss := scene.get_node_or_null(rel)
	if boss != null and boss.has_method("coop_already_at_boss") and bool(boss.call("coop_already_at_boss")):
		boss.call("coop_join_boss_fight")
		return
	if not _spirit_to(at, _start_joined_boss.bind(boss)):
		_place_at(at)
		_start_joined_boss(boss)


## Untyped: the boss may have been freed during the flight.
func _start_joined_boss(boss) -> void:
	if is_instance_valid(boss) and boss.has_method("coop_join_boss_fight"):
		boss.call("coop_join_boss_fight")


# --- Shared boss health --------------------------------------------------------
#
# Every player fights their own copy of a boss, but the copies share one health
# pool: each player broadcasts the running total of damage they have dealt to
# it, and every copy's health is its maximum minus everyone's totals. Sending
# totals rather than single hits means nothing is lost if a hit lands before a
# partner's copy has started, and nothing is counted twice.

## "scene|boss path" -> {peer id: total damage that player has dealt}.
var _boss_damage: Dictionary = {}


## How many times its single-player health a boss gets: one boss's worth per
## player in the session.
func boss_health_multiplier() -> float:
	if not is_online():
		return 1.0
	return float(maxi(players.size(), 1))


## Called by a boss when this player hits it, after it has taken the damage.
func report_boss_damage(boss: Node, amount: float) -> void:
	if not is_online() or amount <= 0.0:
		return
	var key := _boss_key(boss)
	if key.is_empty():
		return
	var totals: Dictionary = _boss_damage.get(key, {})
	var total := float(totals.get(local_id(), 0.0)) + amount
	totals[local_id()] = total
	_boss_damage[key] = totals
	var split := key.split("|", true, 1)
	_boss_damage_total.rpc(split[0], split[1], total)


## Damage partners have already dealt to this boss, for a copy that starts its
## fight after they did.
func boss_damage_from_partners(boss: Node) -> float:
	var key := _boss_key(boss)
	var sum := 0.0
	for id in _boss_damage.get(key, {}):
		if id != local_id():
			sum += float(_boss_damage[key][id])
	return sum


@rpc("any_peer", "call_remote", "reliable")
func _boss_damage_total(path: String, rel: String, total: float) -> void:
	var sender := multiplayer.get_remote_sender_id()
	var key := path + "|" + rel
	var totals: Dictionary = _boss_damage.get(key, {})
	var previous := float(totals.get(sender, 0.0))
	if total <= previous:
		return
	totals[sender] = total
	_boss_damage[key] = totals
	var scene := get_tree().current_scene
	if scene == null or scene.scene_file_path != path:
		return
	var boss := scene.get_node_or_null(rel)
	if boss != null and boss.has_method("coop_apply_partner_damage"):
		boss.call("coop_apply_partner_damage", total - previous)


func _boss_key(boss: Node) -> String:
	var scene := get_tree().current_scene
	if scene == null or boss == null or not scene.is_ancestor_of(boss):
		return ""
	return scene.scene_file_path + "|" + str(scene.get_path_to(boss))


# --- Shared enemy deaths -------------------------------------------------------

## Hooks every enemy whose node path is the same on every peer (those placed in
## the level, not spawned at runtime with generated names). Bosses run scripted
## fights per player and are left alone.
func _track_enemies(scene: Node) -> void:
	if scene == null or not is_party_scene(scene.scene_file_path):
		return
	for hurtbox in get_tree().get_nodes_in_group("enemy_hurtbox"):
		var enemy := (hurtbox as Node).get_parent()
		if enemy == null or enemy.has_meta("_coop_tracked") or not scene.is_ancestor_of(enemy):
			continue
		enemy.set_meta("_coop_tracked", true)
		var rel := str(scene.get_path_to(enemy))
		if "@" in rel or _is_boss(enemy):
			continue
		enemy.tree_exiting.connect(_on_enemy_exiting.bind(enemy, rel, scene.scene_file_path))


func _is_boss(node: Node) -> bool:
	if node.is_in_group("boss"):
		return true
	var script := node.get_script() as Script
	if script == null:
		return false
	var file := script.resource_path.get_file()
	return file.contains("boss") or file.contains("snail")


## An enemy that freed itself died (or despawned). One freed with the whole level
## on a scene change is not queued itself, so it is not reported.
func _on_enemy_exiting(enemy: Node, rel: String, path: String) -> void:
	if not is_online() or enemy.has_meta("_coop_remote_kill"):
		return
	if not enemy.is_queued_for_deletion():
		return
	_enemy_killed.rpc(path, rel)
	if is_host():
		_log_enemy(path, rel)


@rpc("any_peer", "call_remote", "reliable")
func _enemy_killed(path: String, rel: String) -> void:
	if is_host():
		_log_enemy(path, rel)
	var scene := get_tree().current_scene
	if scene == null or scene.scene_file_path != path:
		return
	_apply_enemy_death(scene, rel, false)


func _apply_enemy_death(scene: Node, rel: String, quiet: bool) -> void:
	var enemy := scene.get_node_or_null(rel)
	if enemy == null or enemy.is_queued_for_deletion() or enemy.has_meta("_coop_remote_kill"):
		return
	enemy.set_meta("_coop_remote_kill", true)
	if quiet or not enemy.has_method("die"):
		enemy.queue_free()
		return
	# Already on its way down from a hit on this side.
	if "health" in enemy and float(enemy.get("health")) <= 0.0:
		return
	if "health" in enemy:
		enemy.set("health", 0.0)
	enemy.call("die")


# --- Level logs (host) -----------------------------------------------------------

func _log_for(path: String) -> Dictionary:
	if not _scene_logs.has(path):
		_scene_logs[path] = {"tiles": [], "enemies": {}}
	return _scene_logs[path]


func _log_tile(path: String, map_path: String, tile_pos: Vector2i, force: bool, layer: int) -> void:
	_log_for(path)["tiles"].append([map_path, tile_pos, force, layer])


func _log_enemy(path: String, rel: String) -> void:
	_log_for(path)["enemies"][rel] = true


## A level nobody is in any more starts fresh next time, as in single player.
func _prune_logs() -> void:
	var occupied := {}
	for id in _peer_scenes:
		if id == 1 or players.has(id):
			occupied[_peer_scenes[id]] = true
	for path in _scene_logs.keys():
		if not occupied.has(path):
			_scene_logs.erase(path)


func _catch_up(scene: Node) -> void:
	if scene == null:
		return
	var path := scene.scene_file_path
	if is_host():
		var entry: Dictionary = _scene_logs.get(path, {})
		if not entry.is_empty():
			_apply_log(scene, entry["tiles"], (entry["enemies"] as Dictionary).keys())
	else:
		_request_log.rpc_id(1, path)


@rpc("any_peer", "call_remote", "reliable")
func _request_log(path: String) -> void:
	if not is_host():
		return
	var entry: Dictionary = _scene_logs.get(path, {})
	if entry.is_empty():
		return
	_receive_log.rpc_id(multiplayer.get_remote_sender_id(), path,
		entry["tiles"], (entry["enemies"] as Dictionary).keys())


@rpc("authority", "call_remote", "reliable")
func _receive_log(path: String, tiles: Array, enemies: Array) -> void:
	var scene := get_tree().current_scene
	if scene == null or scene.scene_file_path != path:
		return
	_apply_log(scene, tiles, enemies)


func _apply_log(scene: Node, tiles: Array, enemies: Array) -> void:
	for entry in tiles:
		_apply_break(scene, str(entry[0]), entry[1], bool(entry[2]), int(entry[3]), true)
	for rel in enemies:
		_apply_enemy_death(scene, str(rel), true)


# --- Connection events -------------------------------------------------------

func _bind_signals() -> void:
	if _bound:
		return
	_bound = true
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func _on_connected_to_server() -> void:
	# The host's own room opening can come through here too; it has no one to
	# announce itself to.
	if is_host():
		return
	_announce_name.rpc_id(1, local_name)
	roster_changed.emit()


func _on_connection_failed() -> void:
	if _leaving:
		return
	var reason := _relay_error()
	close_session()
	_reset_state()
	session_ended.emit(reason if not reason.is_empty() else "COULD NOT REACH THE CO-OP SERVER")


func _on_server_disconnected() -> void:
	if _leaving:
		return
	# Only the host is handed a code.
	var was_host := not room_code.is_empty()
	# A spectator has nobody left to watch: their death plays out as in single
	# player, on the game over screen.
	var spectating_mole: Node2D = _spectate_mole if _spectating else null
	close_session()
	_reset_state()
	if is_instance_valid(spectating_mole) and spectating_mole.has_method("_go_to_game_over"):
		spectating_mole.call("_go_to_game_over")
	if was_host:
		toast("LOST THE CO-OP CONNECTION - PLAYING SOLO")
		session_ended.emit("LOST THE CONNECTION TO THE CO-OP SERVER")
	else:
		toast("THE HOST LEFT - PLAYING SOLO")
		session_ended.emit("THE HOST LEFT")


func _on_peer_connected(id: int) -> void:
	if not is_host():
		return
	# The roster entry is added once the joiner announces its name, so the
	# "joined" line shows the real name. Someone joining mid-game goes straight
	# to wherever the host is.
	var scene := get_tree().current_scene
	if scene != null and is_party_scene(scene.scene_file_path):
		if scene.scene_file_path == COMMUNITY_SCENE and not _share_custom_level(id):
			return
		_party_travel.rpc_id(id, scene.scene_file_path)


func _on_peer_disconnected(id: int) -> void:
	var leaving_name := player_name_of(id)
	_remove_puppet(id)
	_peer_scenes.erase(id)
	_peer_status.erase(id)
	if players.has(id):
		players.erase(id)
		toast("%s LEFT" % leaving_name)
	if is_host():
		_broadcast_roster()
	else:
		roster_changed.emit()


func _reset_state() -> void:
	players.clear()
	_peer_scenes.clear()
	_scene_logs.clear()
	_snap_target = 0
	_peer_status.clear()
	_arrival_frames = -1
	_pending_boss = {}
	_boss_fights_seen.clear()
	_boss_damage.clear()
	_custom_level_hash = 0
	_custom_level_changed = false
	_clear_puppets()


func _add_player(id: int, player_name: String) -> void:
	if players.has(id):
		players[id]["name"] = player_name
		return
	players[id] = {
		"name": player_name,
		"color_idx": _free_color(),
	}


func _free_color() -> int:
	var used := {}
	for id in players:
		used[int(players[id].get("color_idx", 0))] = true
	var index := 0
	while used.has(index) and index < PLAYER_COLORS.size() - 1:
		index += 1
	return index


func _clean_name(raw: String) -> String:
	var trimmed := raw.strip_edges()
	if trimmed.is_empty():
		return DEFAULT_NAME
	return trimmed.left(16)


func _broadcast_roster() -> void:
	var payload := {}
	for id in players:
		payload[id] = (players[id] as Dictionary).duplicate()
	_apply_roster.rpc(payload)
	_apply_roster(payload)


@rpc("authority", "call_remote", "reliable")
func _apply_roster(payload: Dictionary) -> void:
	var before := players.keys()
	var next := {}
	for id in payload:
		next[int(id)] = payload[id]
	players = next
	for id in players:
		if not is_host() and not id in before and id != local_id() and not before.is_empty():
			toast("%s JOINED" % player_name_of(id))
	# Names and colours may have changed under a puppet that already exists.
	for id in _puppets.keys():
		var puppet = _puppets[id]
		if is_instance_valid(puppet):
			puppet.set_identity(player_name_of(id), player_color_of(id))
	roster_changed.emit()


@rpc("any_peer", "call_remote", "reliable")
func _announce_name(player_name: String) -> void:
	if not is_host():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender <= 0:
		return
	var is_new := not players.has(sender)
	_add_player(sender, _clean_name(player_name))
	_broadcast_roster()
	if is_new:
		toast("%s JOINED" % player_name_of(sender))


# --- Toast -------------------------------------------------------------------

## A short line at the top of the screen for joins, leaves and the host leaving.
func toast(text: String) -> void:
	if _toast_layer == null:
		_toast_layer = CanvasLayer.new()
		_toast_layer.layer = 115
		add_child(_toast_layer)
		_toast_label = Label.new()
		_toast_label.add_theme_font_override("font", load(FONT_PATH) as Font)
		_toast_label.add_theme_font_size_override("font_size", 30)
		_toast_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.6))
		_toast_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
		_toast_label.add_theme_constant_override("outline_size", 8)
		_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_toast_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
		_toast_label.offset_left = -400.0
		_toast_label.offset_right = 400.0
		_toast_label.offset_top = 70.0
		_toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_toast_layer.add_child(_toast_label)
	_toast_label.text = text
	_toast_label.modulate.a = 1.0
	if _toast_tween != null and _toast_tween.is_valid():
		_toast_tween.kill()
	_toast_tween = _toast_label.create_tween()
	_toast_tween.tween_interval(2.5)
	_toast_tween.tween_property(_toast_label, "modulate:a", 0.0, 0.6)
