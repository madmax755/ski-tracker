# Ski Tracker friend server

Tiny location-sharing backend for the Ski Tracker app. One file (`server.js`), **zero npm
dependencies** (`node:http`, `node:crypto`, `node:fs`, `node:path`), Node 20+.

- No accounts. A group is identified by a join code; anyone with the code can join.
- State lives in memory with an atomic JSON snapshot (`DATA_DIR/state.json`, written every 30 s when
  something changed and on SIGTERM/SIGINT), so a restart does not drop groups.
- Data is short-lived: latest position + a 15 min trail per member; positions older than 2 h are
  dropped, members idle for 3 days are removed, groups with no writes for 14 days are removed.
- Plain HTTPS JSON polling (no WebSockets) so it behaves on patchy mobile data.

## Configuration (environment)

| Variable | Default | Meaning |
| --- | --- | --- |
| `HOST` | `127.0.0.1` | Listen address |
| `PORT` | `3077` | Listen port |
| `DATA_DIR` | `./data` | Directory for `state.json` (created if missing, file mode 0600) |
| `TRUST_PROXY` | `1` | `1`: rate-limit on the `X-Real-IP` header (set by nginx). Set `0` if the server is exposed directly, otherwise clients can spoof the header |
| `MAX_MEMBERS_PER_GROUP` | `30` | Member cap per group |
| `MAX_GROUPS` | `5000` | Total group cap |

Rate limits per client IP: 10 group creations / hour, 30 joins / 10 min, 60 failed auth attempts /
10 min (then all group requests from that IP get 429 until the window ends), 600 requests / min overall.

## API

All bodies are JSON (max 64 KB). Errors are `{"error": "<code>", "message": "..."}` with a 4xx/5xx
status. Times are epoch milliseconds. Codes are 8 characters of Crockford base32 (no I, L, O, U),
shown as `XXXX-XXXX`; input is case-insensitive, dashes/spaces are ignored and `O→0`, `I/L→1`.

Authentication:

- **Group token** – `Authorization: Bearer <groupToken>` – required for every `/api/groups/{code}/...` request.
- **Member secret** – `X-Member-Secret: <memberSecret>` – additionally required for writes on a member.

A wrong token and an unknown group are indistinguishable (403 `forbidden`).

### `GET /health`
`200 {"ok":true}`

### `POST /api/groups` – create a group
Body: `{"groupName": "Menuires crew", "name": "Max"}` – both optional. If `name` is given the creator
is also added as the first member.

`201 {"code":"7KQ2-M4XD","groupName":"Menuires crew","groupToken":"...","memberId":"a1b2c3d4e5f6","memberSecret":"..."}`

### `POST /api/groups/join` – join with a code
Body: `{"code": "7kq2 m4xd", "name": "Sam"}` (`name` 1–32 chars, required)

`200 {"code":"7KQ2-M4XD","groupName":"Menuires crew","groupToken":"...","memberId":"...","memberSecret":"..."}`

Errors: `400 bad_code|bad_name`, `404 no_such_group`, `409 group_full`, `429 rate_limited`.

### `GET /api/groups/{code}/members[?trail=1]` – list members
Needs the group token.

```json
{
  "serverTime": 1796470000000,
  "group": {"code": "7KQ2-M4XD", "name": "Menuires crew"},
  "members": [
    {
      "id": "a1b2c3d4e5f6",
      "name": "Max",
      "lastSeen": 1796469990000,
      "state": "skiing",
      "battery": 71,
      "position": {"t": 1796469989000, "lat": 45.3212, "lon": 6.5412, "alt": 2104.5,
                   "speed": 13.2, "heading": 181, "accuracy": 6, "battery": 71, "state": "skiing"},
      "trail": [{"t": 1796469900000, "lat": 45.33, "lon": 6.54, "state": "lift"}]
    }
  ]
}
```

- `lastSeen` is the **server** time of the member's last post; compare with `serverTime` for "2 min ago"
  (immune to wrong phone clocks). `position.t` is the phone's GPS fix time (clamped to server time).
- `position` is `null` if the member has not posted in the last 2 h. `trail` only with `?trail=1`.
- `state`: `idle | skiing | lift | unknown`.

### `POST /api/groups/{code}/members/{memberId}/positions` – post position(s)
Needs group token + member secret. Body: `{"positions": [ ... ]}` (1–20 items) or `{"position": {...}}`.

Position: `{"t": ms, "lat": -90..90, "lon": -180..180}` required; optional (nullable) `alt` (m),
`speed` (m/s, 0–200), `heading` (0–360), `accuracy` (m), `battery` (0–100), `state`.

The newest item (by `t`) becomes the latest position unless the server already has a newer one; `state`
and `battery` are always taken from the newest item sent (so re-sending an old fix works as an "I am
still here, now idle" heartbeat). Items from the last 15 min are added to the trail.

`200 {"ok":true,"accepted":2,"serverTime":...,"group":{...},"members":[...]}` – the reply contains the
member list, so a tracking client needs just this one request per cycle.

Errors: `400 bad_positions|bad_position|batch_too_large`, `401 unauthorized`, `403 forbidden`,
`403 member_gone` (the member was purged or left: join again), `413 body_too_large`.

### `PATCH /api/groups/{code}/members/{memberId}` – rename
Group token + member secret. Body `{"name": "New name"}` → `200 {"ok":true,"name":"New name"}`

### `DELETE /api/groups/{code}/members/{memberId}` – leave
Group token + member secret → `200 {"ok":true}`

## Security notes

- The join code is the group's secret (32^8 ≈ 10^12 codes, joins rate-limited per IP). Anyone holding
  it can join and see members' positions. Share it privately.
- Member secrets are stored as SHA-256 hashes. The group token is stored in clear in `state.json`
  because it has to be handed to each new joiner; the file is created with mode 0600.
- Serve only over HTTPS (nginx terminates TLS).

## Run locally

```sh
node server/server.js                       # 127.0.0.1:3077, data in ./data
PORT=4000 DATA_DIR=/tmp/ski node server/server.js
```

## Tests

```sh
node --test server/test/*.test.js
```

## Simulator

Drives N fake phones through create → join → post → poll and asserts that everyone sees everyone
with the correct state, position and last-seen:

```sh
node server/tools/simulate.js https://ski-tracker.maxkendall.com               # 2 clients
node server/tools/simulate.js http://127.0.0.1:3077 --clients 4 --rounds 10 --interval 5
```

It creates one group per run (counts against the 10 creates/hour limit) and leaves it at the end
(`--keep` to skip that).

## Deploy

The service runs as `ski-tracker.service` from `/opt/ski-tracker-server` with
`EnvironmentFile=/etc/ski-tracker.env`, behind nginx at `https://ski-tracker.maxkendall.com`.

Update:

```sh
# from the repo root, on the server (or rsync from your machine)
sudo rsync -a --delete --exclude data/ server/ /opt/ski-tracker-server/
sudo systemctl restart ski-tracker
curl -s http://127.0.0.1:3077/health          # {"ok":true}
journalctl -u ski-tracker -n 20 --no-pager
```

`--exclude data/` matters if `DATA_DIR` is inside the install directory: it keeps the snapshot. On
restart the server gets SIGTERM, writes a final snapshot and reloads it on start, so groups survive.

First-time setup, for reference:

`/etc/ski-tracker.env`
```sh
HOST=127.0.0.1
PORT=3077
DATA_DIR=/var/lib/ski-tracker
```
(`TRUST_PROXY` is left at its default of `1`, which is right behind nginx.)

`/etc/systemd/system/ski-tracker.service`
```ini
[Unit]
Description=Ski Tracker friend server
After=network.target

[Service]
EnvironmentFile=/etc/ski-tracker.env
WorkingDirectory=/opt/ski-tracker-server
ExecStart=/usr/bin/node /opt/ski-tracker-server/server.js
Restart=always
RestartSec=2
User=ski-tracker
StateDirectory=ski-tracker
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
```

nginx for `ski-tracker.maxkendall.com`: requests are limited to 10 per second per client IP with a
burst of 20, and bodies to 1 MB.
```nginx
# http block
limit_req_zone $binary_remote_addr zone=skitracker:10m rate=10r/s;

# server block for ski-tracker.maxkendall.com
location / {
    limit_req zone=skitracker burst=20 nodelay;
    limit_req_status 429;
    client_max_body_size 1m;
    proxy_pass http://127.0.0.1:3077;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
}
```

### What one phone sends

The app stays far below that limit by construction (`lib/core/friends/friend_sync.dart`):

| Traffic | Rate |
| --- | --- |
| Position post while recording | 1 every 20 s (every 60 s under 20 % battery) |
| Member list while the map or Friends tab is open | 1 every 20 s |
| Retries after a failure | exponential backoff: 5 s, 10 s, … capped at 5 min |
| After being offline | the backlog goes out as **one** request with the newest 5 positions (about 1 kB); the rest is dropped on the phone |

On top of that each of the two senders (recorder, screens) has a hard floor of 3 s between any two
requests, so a phone cannot exceed about 0.7 requests/s even in the worst case and normally sends
about 0.1/s. A 429 from nginx (which has no JSON body) is treated like any other failure: back off
and retry. Several phones behind one NAT (chalet Wi-Fi) share the per-IP budget: 20 phones are still
only about 2 requests/s.

`X-Real-IP` must be set by nginx (it overwrites any client-supplied value), since rate limiting keys on it.
