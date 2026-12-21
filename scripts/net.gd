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
	"res://scenes/community_play.tscn",
]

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
## Set when this peer was pulled along by the host; the next state packet from
## the host in the same level moves the local mole next to them.
var _snap_to_host := false
var _following := false
var _follow_target := ""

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
				sprite.modulate.a, mole.visible and sprite.visible,
			]
	_player_state.rpc(path, data)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _player_state(path: String, data: Array) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if is_host():
		_peer_scenes[sender] = path
	var scene := get_tree().current_scene
	if scene == null or data.is_empty() or scene.scene_file_path != path:
		_remove_puppet(sender)
		return
	var puppet := _puppet_for(sender, scene)
	if puppet == null:
		return
	puppet.apply_state(data)
	if _snap_to_host and sender == 1 and _place_next_to(data[0]):
		_snap_to_host = false


## False until the local mole exists, so the snap is retried on the next packet.
func _place_next_to(host_position: Vector2) -> bool:
	var mole := _local_mole()
	if mole == null:
		return false
	# Exactly on the host: any sideways offset could land inside a wall.
	mole.global_position = host_position
	if mole is CharacterBody2D:
		(mole as CharacterBody2D).velocity = Vector2.ZERO
	var camera := mole.get_node_or_null("Camera2D") as Camera2D
	if camera != null:
		camera.reset_smoothing()
	return true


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
	# Already here (the host walked in on us): stay put.
	if scene != null and scene.scene_file_path == path:
		return
	if scene != null and scene.scene_file_path == MENU_SCENE:
		_prepare_run()
	_snap_to_host = true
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
	close_session()
	_reset_state()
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
		_party_travel.rpc_id(id, scene.scene_file_path)


func _on_peer_disconnected(id: int) -> void:
	var leaving_name := player_name_of(id)
	_remove_puppet(id)
	_peer_scenes.erase(id)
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
	_snap_to_host = false
	_arrival_frames = -1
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
