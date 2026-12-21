# Holy Moley co-op relay

The small WebSocket service behind the title-screen **CO-OP** mode. The host
presses **HOST** and gets a five-letter room code; friends type the code and
press **JOIN**. Every player connects out to this relay, which forwards game
packets between the players in a room. Nobody needs to share an IP address or
set up port forwarding, and it also works from the Web export.

It keeps nothing on disk: rooms live in memory and vanish when their host
leaves. The protocol is described at the top of `coop_relay.py`; the game side
is `scripts/relay_peer.gd`.

## Run it locally

```sh
pip install -r server/coop/requirements.txt
python server/coop/coop_relay.py --port 8790
```

To point the game at it, temporarily change `RELAY_URL` in `scripts/net.gd` to
`ws://127.0.0.1:8790` and `RELAY_HEALTH_URL` to
`http://127.0.0.1:8790/health`. Two copies of the game on one machine can then
host and join each other.

## Deploy it on Render (free)

`render.yaml` already describes it as the `holy-moley-coop` service. In the
Render Dashboard open the existing Blueprint and **sync** it (or choose
**New > Blueprint** and connect the repo); Render then builds
`server/coop/Dockerfile` and starts the service with a health check at
`/health`. No secrets are needed.

The game is pointed at `wss://holy-moley-coop.onrender.com`. If Render gives the
service a different address, change `RELAY_URL` and `RELAY_HEALTH_URL` in
`scripts/net.gd` to match.

Free-tier notes:

- The service sleeps after 15 minutes with no traffic and takes up to a minute
  to wake. The co-op lobby pings `/health` as soon as it opens and shows
  "WAKING UP THE CO-OP SERVER..." until it answers.
- Free instance hours are shared between all your free Render services
  (750 hours a month). Both services sleep when unused, so normal play stays
  well inside that.
- Everyone's game traffic passes through the relay, so its bandwidth counts
  against Render's free outbound allowance. A co-op session is roughly a few
  kilobytes per second per player.
