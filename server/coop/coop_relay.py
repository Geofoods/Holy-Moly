#!/usr/bin/env python3
"""Holy Moley co-op relay.

Lets friends play together with a short room code instead of IP addresses and
port forwarding. Every player opens one WebSocket to this service; the host asks
for a room and gets a code, friends join with that code, and from then on the
service just forwards each game packet to the players it is addressed to.

The game never talks player-to-player, so nobody's address is shared and no
router setup is needed. It also works from the Web export, which cannot open
the UDP sockets direct connections need.

Protocol (the game side is scripts/relay_peer.gd):
  text frames are JSON control messages
    client -> {"op": "host"}                  open a room
    client -> {"op": "join", "code": "ABCDE"} join one
    server -> {"op": "hosted", "code": ..., "id": 1}
    server -> {"op": "joined", "id": n, "peers": [ids already in the room]}
    server -> {"op": "peer_joined", "id": n} / {"op": "peer_left", "id": n}
    server -> {"op": "error", "message": ...}   then the socket is closed
  binary frames are game packets
    client -> int32 little-endian target, then the payload
              target > 0: that player; 0: everyone else; < 0: everyone but -target
    server -> int32 little-endian sender id, then the same payload

The host is always player 1. When the host leaves, the room closes and everyone
else is disconnected (the game then carries on solo).

Run locally:
    pip install -r server/coop/requirements.txt
    python server/coop/coop_relay.py --port 8790
"""

from __future__ import annotations

import argparse
import asyncio
import json
import os
import secrets
import struct
from http import HTTPStatus

from websockets.asyncio.server import ServerConnection, broadcast, serve

## Host plus three friends, matching Net.MAX_CLIENTS in scripts/net.gd.
MAX_PLAYERS = 4
## No 0/O or 1/I, so a code read out loud or off a screen cannot be misheard.
CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
CODE_LENGTH = 5
MAX_ROOMS = 500
## Generous for a mole's state packet and a level's tile log, small enough that
## one client cannot push huge frames through everyone else's connection.
MAX_MESSAGE_BYTES = 512 * 1024
HEADER = struct.Struct("<i")


class Room:
    def __init__(self, code: str) -> None:
        self.code = code
        self.peers: dict[int, ServerConnection] = {}
        self.next_id = 2


ROOMS: dict[str, Room] = {}


def new_code() -> str:
    while True:
        code = "".join(secrets.choice(CODE_ALPHABET) for _ in range(CODE_LENGTH))
        if code not in ROOMS:
            return code


async def send_json(ws: ServerConnection, payload: dict) -> None:
    await ws.send(json.dumps(payload))


async def fail(ws: ServerConnection, message: str) -> None:
    try:
        await send_json(ws, {"op": "error", "message": message})
    finally:
        await ws.close()


async def handle(ws: ServerConnection) -> None:
    room: Room | None = None
    peer_id = 0
    try:
        async for message in ws:
            if isinstance(message, str):
                if room is not None:
                    continue
                try:
                    data = json.loads(message)
                except ValueError:
                    continue
                op = data.get("op")
                if op == "host":
                    if len(ROOMS) >= MAX_ROOMS:
                        await fail(ws, "THE SERVER IS FULL, TRY AGAIN SOON")
                        return
                    room = Room(new_code())
                    ROOMS[room.code] = room
                    peer_id = 1
                    room.peers[peer_id] = ws
                    await send_json(ws, {"op": "hosted", "code": room.code, "id": peer_id})
                elif op == "join":
                    code = str(data.get("code", "")).strip().upper()
                    target = ROOMS.get(code)
                    if target is None:
                        await fail(ws, "NO ROOM WITH THAT CODE")
                        return
                    if len(target.peers) >= MAX_PLAYERS:
                        await fail(ws, "THAT ROOM IS FULL")
                        return
                    room = target
                    peer_id = room.next_id
                    room.next_id += 1
                    others = list(room.peers.keys())
                    room.peers[peer_id] = ws
                    await send_json(ws, {"op": "joined", "id": peer_id, "peers": others})
                    broadcast(
                        [room.peers[i] for i in others],
                        json.dumps({"op": "peer_joined", "id": peer_id}),
                    )
                continue

            if room is None or len(message) < HEADER.size:
                continue
            (target_id,) = HEADER.unpack_from(message, 0)
            packet = HEADER.pack(peer_id) + message[HEADER.size:]
            if target_id > 0:
                dest = room.peers.get(target_id)
                if dest is not None and target_id != peer_id:
                    broadcast([dest], packet)
            else:
                excluded = -target_id
                broadcast(
                    [w for i, w in room.peers.items() if i != peer_id and i != excluded],
                    packet,
                )
    except Exception:
        # A dropped connection ends up here as often as a clean close does.
        pass
    finally:
        if room is not None and room.peers.get(peer_id) is ws:
            del room.peers[peer_id]
            if peer_id == 1:
                ROOMS.pop(room.code, None)
                for other in list(room.peers.values()):
                    try:
                        await other.close(1000, "host left")
                    except Exception:
                        pass
                room.peers.clear()
            else:
                broadcast(
                    list(room.peers.values()),
                    json.dumps({"op": "peer_left", "id": peer_id}),
                )


def process_request(connection: ServerConnection, request):
    # Plain HTTP (Render's health check, the game's wake-up ping) gets a quick OK
    # instead of a failed WebSocket handshake.
    if request.headers.get("Upgrade", "").lower() != "websocket":
        return connection.respond(HTTPStatus.OK, "OK\n")
    return None


async def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=int(os.environ.get("PORT", "8790")))
    args = parser.parse_args()
    async with serve(
        handle,
        args.host,
        args.port,
        process_request=process_request,
        max_size=MAX_MESSAGE_BYTES,
        ping_interval=20,
        ping_timeout=20,
    ) as server:
        print(f"Holy Moley co-op relay on {args.host}:{args.port}", flush=True)
        await server.serve_forever()


if __name__ == "__main__":
    asyncio.run(main())
