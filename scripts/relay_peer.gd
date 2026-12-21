extends MultiplayerPeerExtension
## A MultiplayerPeer that reaches the other players through the co-op relay
## (server/coop/coop_relay.py) instead of connecting to them directly.
##
## The host asks the relay for a room and gets a short code; friends join with
## that code. Everything above this - RPCs, the roster, net.gd - works exactly as
## it would over ENet, because Godot's SceneMultiplayer only ever sees a peer.
##
## Every player is told about every other player in the room, the way a mesh
## peer works, so a client can address another client and the relay delivers it
## without the host having to pass it along.

signal room_hosted(code: String)

const HEADER_SIZE := 4

var error_message := ""
var room_code := ""

var _ws := WebSocketPeer.new()
var _status := MultiplayerPeer.CONNECTION_DISCONNECTED
var _hosting := false
var _join_code := ""
var _hello_sent := false
var _id := 0
var _peers: Dictionary = {}
var _target := 0
var _channel := 0
var _mode := MultiplayerPeer.TRANSFER_MODE_RELIABLE
var _refusing := false
## [sender id, payload] in arrival order.
var _incoming: Array = []


func host_room(url: String) -> Error:
	_hosting = true
	return _open(url)


func join_room(url: String, code: String) -> Error:
	_hosting = false
	_join_code = code.strip_edges().to_upper()
	return _open(url)


func _open(url: String) -> Error:
	_ws.inbound_buffer_size = 1 << 20
	_ws.outbound_buffer_size = 1 << 20
	_ws.max_queued_packets = 4096
	var err := _ws.connect_to_url(url)
	if err != OK:
		error_message = "COULD NOT REACH THE CO-OP SERVER"
		return err
	_status = MultiplayerPeer.CONNECTION_CONNECTING
	return OK


func _poll() -> void:
	if _status == MultiplayerPeer.CONNECTION_DISCONNECTED:
		return
	_ws.poll()
	var state := _ws.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		if not _hello_sent:
			_hello_sent = true
			if _hosting:
				_ws.send_text(JSON.stringify({"op": "host"}))
			else:
				_ws.send_text(JSON.stringify({"op": "join", "code": _join_code}))
		while _ws.get_available_packet_count() > 0:
			var packet := _ws.get_packet()
			if _ws.was_string_packet():
				_on_control(packet.get_string_from_utf8())
			elif packet.size() >= HEADER_SIZE and _status == MultiplayerPeer.CONNECTION_CONNECTED:
				_incoming.append([packet.decode_s32(0), packet.slice(HEADER_SIZE)])
	elif state == WebSocketPeer.STATE_CLOSED:
		if error_message.is_empty() and _status == MultiplayerPeer.CONNECTION_CONNECTING:
			error_message = "COULD NOT REACH THE CO-OP SERVER"
		_drop_everyone()


func _on_control(text: String) -> void:
	var data = JSON.parse_string(text)
	if not data is Dictionary:
		return
	match str(data.get("op", "")):
		"hosted":
			_id = 1
			room_code = str(data.get("code", ""))
			_status = MultiplayerPeer.CONNECTION_CONNECTED
			room_hosted.emit(room_code)
		"joined":
			_id = int(data.get("id", 0))
			_status = MultiplayerPeer.CONNECTION_CONNECTED
			for id in data.get("peers", []):
				_add_peer(int(id))
		"peer_joined":
			_add_peer(int(data.get("id", 0)))
		"peer_left":
			var id := int(data.get("id", 0))
			if _peers.erase(id):
				peer_disconnected.emit(id)
		"error":
			error_message = str(data.get("message", "SOMETHING WENT WRONG"))


func _add_peer(id: int) -> void:
	if id <= 0 or id == _id or _peers.has(id):
		return
	_peers[id] = true
	peer_connected.emit(id)


func _drop_everyone() -> void:
	_status = MultiplayerPeer.CONNECTION_DISCONNECTED
	for id in _peers.keys():
		peer_disconnected.emit(id)
	_peers.clear()
	_incoming.clear()


func _close() -> void:
	if _ws.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		_ws.close()
	_peers.clear()
	_incoming.clear()
	_status = MultiplayerPeer.CONNECTION_DISCONNECTED


func _disconnect_peer(_peer: int, _force: bool) -> void:
	# Players leave by closing their own connection; the relay has no kick.
	pass


func _get_available_packet_count() -> int:
	return _incoming.size()


func _get_packet_script() -> PackedByteArray:
	if _incoming.is_empty():
		return PackedByteArray()
	return _incoming.pop_front()[1]


func _get_packet_peer() -> int:
	return int(_incoming[0][0]) if not _incoming.is_empty() else 0


func _get_packet_channel() -> int:
	return 0


func _get_packet_mode() -> MultiplayerPeer.TransferMode:
	return MultiplayerPeer.TRANSFER_MODE_RELIABLE


func _put_packet_script(buffer: PackedByteArray) -> Error:
	if _status != MultiplayerPeer.CONNECTION_CONNECTED:
		return ERR_UNCONFIGURED
	var frame := PackedByteArray()
	frame.resize(HEADER_SIZE)
	frame.encode_s32(0, _target)
	frame.append_array(buffer)
	return _ws.send(frame, WebSocketPeer.WRITE_MODE_BINARY)


func _get_max_packet_size() -> int:
	return 1 << 19


func _set_target_peer(peer: int) -> void:
	_target = peer


func _set_transfer_channel(channel: int) -> void:
	_channel = channel


func _get_transfer_channel() -> int:
	return _channel


func _set_transfer_mode(mode: MultiplayerPeer.TransferMode) -> void:
	_mode = mode


func _get_transfer_mode() -> MultiplayerPeer.TransferMode:
	return _mode


func _get_unique_id() -> int:
	return _id


func _get_connection_status() -> MultiplayerPeer.ConnectionStatus:
	return _status


func _is_server() -> bool:
	return _id == 1


func _is_server_relay_supported() -> bool:
	return false


func _set_refuse_new_connections(enable: bool) -> void:
	_refusing = enable


func _is_refusing_new_connections() -> bool:
	return _refusing
