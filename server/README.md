# Fall Line: Ski Tracker friend server

Tiny location-sharing backend for the Fall Line: Ski Tracker app. One file (`server.js`), **zero npm
dependencies** (`node:http`, `node:crypto`, `node:fs`, `node:path`, `node:zlib`), Node 20+. It also
serves OpenStreetMap piste and lift data on a fixed grid, so the app's map does not have to ask
Overpass itself (see [Piste tiles](#piste-tiles-feature-pistes)).

- No accounts. A group is identified by a join code; anyone with the code can join.
- State lives in memory with an atomic JSON snapshot (`DATA_DIR/state.json`, written every 30 s when
  something changed and on SIGTERM/SIGINT), so a restart does not drop groups.
- Data is short-lived: latest position + a 15 min trail per member; positions older than 2 h are
  dropped (and the member's day summary with them), a meet-up point goes after about 3 h, a quick
  status after 30 min, members idle for 3 days are removed, groups with no writes for 14 days are
  removed.
- Plain HTTPS JSON polling (no WebSockets) so it behaves on patchy mobile data.
- Every addition to the API is optional in both directions: see [Compatibility](#compatibility).

## Configuration (environment)

| Variable | Default | Meaning |
| --- | --- | --- |
| `HOST` | `127.0.0.1` | Listen address |
| `PORT` | `3077` | Listen port |
| `DATA_DIR` | `./data` | Directory for `state.json` (created if missing, file mode 0600) |
| `TRUST_PROXY` | `1` | `1`: rate-limit on the `X-Real-IP` header (set by nginx). Set `0` if the server is exposed directly, otherwise clients can spoof the header |
| `MAX_MEMBERS_PER_GROUP` | `30` | Member cap per group |
| `MAX_GROUPS` | `5000` | Total group cap |
| `APP_URL` | *(none)* | Optional `https://` link shown on the invite page as "Get the app" |
| `STRAVA_CLIENT_ID` | *(none)* | Optional: the Strava API application's Client ID. With `STRAVA_CLIENT_SECRET`, switches on `/strava/*` (see "Strava" below) |
| `STRAVA_CLIENT_SECRET` | *(none)* | Optional: that application's Client Secret. Keep it in `/etc/ski-tracker.env` only |
| `PISTES` | `1` | `0` switches piste tiles off: `/api/pistes/...` is a 404 and `pistes` leaves `features` |
| `PISTE_SEED` | `1` | `0`: do not fill Europe's ski areas by itself; tiles are then only fetched when an app asks for them |
| `PISTE_SPACING_S` | `10` | Seconds between two Overpass requests (at least 10) |

Rate limits per client IP: 10 group creations / hour, 30 joins / 10 min, 60 invite page views /
10 min, 60 failed auth attempts / 10 min (then all group requests from that IP get 429 until the
window ends), 600 requests / min overall. Per member (so phones behind one chalet Wi-Fi do not share
them): 20 meet-up changes / 10 min, 30 status changes / 10 min, 20 group renames / 10 min.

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

### `GET /api/groups/{code}/members[?trail=1[&trailSince=ms]]` – list members
Needs the group token.

```json
{
  "serverTime": 1796470000000,
  "features": ["trail", "stats", "meetup", "status", "invite", "groupname"],
  "group": {"code": "7KQ2-M4XD", "name": "Menuires crew"},
  "meetup": {"lat": 45.2936, "lon": 6.5106, "label": "Masse 1 top", "time": 1796472000000,
             "by": "0f9e8d7c6b5a", "byName": "Sam", "at": 1796469000000, "expiresAt": 1796479800000},
  "members": [
    {
      "id": "a1b2c3d4e5f6",
      "name": "Max",
      "lastSeen": 1796469990000,
      "state": "skiing",
      "battery": 71,
      "position": {"t": 1796469989000, "lat": 45.3212, "lon": 6.5412, "alt": 2104.5,
                   "speed": 13.2, "heading": 181, "accuracy": 6, "battery": 71, "state": "skiing"},
      "stats": {"day": 20261207, "runs": 7, "vertical": 4210, "distance": 23850, "topSpeed": 21.37,
                "at": 1796469990000},
      "status": {"text": "Lunch at Chalet 2000", "at": 1796469000000, "expiresAt": 1796470800000},
      "trail": [{"t": 1796469900000, "lat": 45.33, "lon": 6.54, "state": "lift"}]
    }
  ]
}
```

This member list is also the reply to every write below (positions, meet-up, status, group name), so a client
rarely needs to ask for it separately.

- `lastSeen` is the **server** time of the member's last post; compare with `serverTime` for "2 min ago"
  (immune to wrong phone clocks). `position.t` is the phone's GPS fix time (clamped to server time).
- `position` is `null` if the member has not posted in the last 2 h.
- `state`: `idle | skiing | lift | unknown`.
- `group.name` is the group's current name: a rename by any member reaches everyone with their
  next member list.
- `features`: what this server can do. A client should offer meet-up, status, the invite link and
  renaming the group only when they are listed (a server from before this list existed sends no `features` at all).
- `meetup`: the group's meeting point or `null` (see below). `stats`: the member's day summary or
  `null` (see positions). `status`: the member's quick status or `null` (see below). `at` and
  `expiresAt` are server times.
- `trail` only with `?trail=1`: the member's last 15 minutes (at most 60 points), oldest first.
  With `&trailSince=<ms>` only the points the server **received** at or after that server time are
  sent: pass the `serverTime` of your previous answer and merge what comes back into what you hold
  (by `t`), dropping points older than 15 min. A phone that uploads a backlog after a dead zone is
  covered, because the filter is on arrival time, not fix time. Invalid values mean "everything".

### `POST /api/groups/{code}/members/{memberId}/positions` – post position(s)
Needs group token + member secret. Body: `{"positions": [ ... ]}` (1–20 items) or `{"position": {...}}`,
optionally with `"stats": {...}`.

Position: `{"t": ms, "lat": -90..90, "lon": -180..180}` required; optional (nullable) `alt` (m),
`speed` (m/s, 0–200), `heading` (0–360), `accuracy` (m), `battery` (0–100), `state`.

The newest item (by `t`) becomes the latest position unless the server already has a newer one; `state`
and `battery` are always taken from the newest item sent (so re-sending an old fix works as an "I am
still here, now idle" heartbeat). Items from the last 15 min are added to the trail.

Stats (optional, for the group leaderboard): the member's day so far.
`{"day": 20261207, "runs": 7, "vertical": 4210, "distance": 23850, "topSpeed": 21.37}`

| Field | Meaning | Range |
| --- | --- | --- |
| `day` (required) | the phone's local calendar day the numbers belong to, as the integer `yyyymmdd` | a real date, 2000–2199 |
| `runs` | runs so far | 0–999 |
| `vertical` | metres of descent skied | 0–200 000 |
| `distance` | metres skied | 0–2 000 000 |
| `topSpeed` | m/s | 0–200 |

The four numbers are optional and nullable. The server keeps the latest summary per member (a post
without `stats` leaves it as it was), returns it as the member's `stats` with `at` = the server time
it arrived, and forgets it 36 h after it arrived or when the member leaves: longer than the position
(2 h), so the leaderboard still stands in the evening. Clients rank only summaries whose `day` is the day they are showing.

`200 {"ok":true,"accepted":2,"serverTime":...,"group":{...},"members":[...]}` – the reply contains the
member list, so a tracking client needs just this one request per cycle.

Errors: `400 bad_positions|bad_position|batch_too_large|bad_stats`, `401 unauthorized`, `403 forbidden`,
`403 member_gone` (the member was purged or left: join again), `413 body_too_large`. A request with
a bad `stats` changes nothing; send the positions again without it.

### `PUT /api/groups/{code}/members/{memberId}/meetup` – set the group's meet-up point
Group token + member secret (`POST` works too). Any member can set it; there is one per group and a
new one replaces the old.

Body: `{"lat": 45.2936, "lon": 6.5106, "label": "Masse 1 top", "time": 1796472000000}`

- `lat`, `lon` required. `label` optional: a short place name, cleaned like a member name and cut to
  40 characters; blank means none.
- `time` optional: when to meet, epoch ms, from 15 min ago (slack for phone clocks) to 12 h ahead.
- It expires by itself 3 h after it was set, or 1 h after `time` if that is later.

`200 {"ok":true, ...member list...}` with `meetup` = `{lat, lon, label, time, by, byName, at, expiresAt}`
(`by`/`byName`: the member who set it; the name follows renames and is kept if they leave).

Errors: `400 bad_meetup`, `401`/`403` as for positions, `429 rate_limited`.

### `DELETE /api/groups/{code}/members/{memberId}/meetup` – clear it
Group token + member secret. Any member may clear it, not only the one who set it.
`200 {"ok":true, ...member list...}` with `"meetup": null` (also when there was none).

### `PUT /api/groups/{code}/members/{memberId}/status` – quick status
Group token + member secret (`POST` works too). A short message from this member to the group, such
as "At the top of Masse 1", "Lunch at Chalet 2000" or "Heading down".

Body: `{"text": "Lunch at Chalet 2000", "ttlMin": 45}` – `text` 1–60 characters (cleaned like a
name); `ttlMin` optional, 1–240, default 30.

`200 {"ok":true, ...member list...}` where this member has `status` = `{text, at, expiresAt}`. It
replaces the member's previous status and disappears at `expiresAt`. It does not touch `lastSeen`
or the position. `DELETE` on the same URL clears it.

Errors: `400 bad_status`, `401`/`403` as for positions, `429 rate_limited`.

### `PUT /api/groups/{code}/members/{memberId}/groupname` – rename the group
Group token + member secret (`PATCH` works too). Any member may rename the group, not only the one
who created it. Listed in `features` as `groupname`.

Body: `{"groupName": "Val Thorens 2027"}` – cleaned like a name, 1–40 characters (longer is cut), as
at creation.

`200 {"ok":true, "groupName":"Val Thorens 2027", ...member list...}` with `group.name` the new name.
Everyone else sees it in their next member list (and anyone joining in the join answer's
`groupName`); there is nothing to do on their side. It is kept in `state.json` in the group's
existing `name` field.

Errors: `400 bad_group_name`, `401`/`403` as for positions, `429 rate_limited`.

### `GET /j/{code}` – invite page (HTML)
The page behind an invite link such as `https://ski-tracker.maxkendall.com/j/7KQ2-M4XD`: it shows the
code large with a copy button and the three steps to join. No authentication.

- The server does not look the group up, so the page is the same whether or not the code exists:
  it reveals nothing about any group, and visiting it creates nothing. Joining still goes through
  `POST /api/groups/join` from the app.
- The code is shown normalised (`/j/7kq2m4xd` shows `7KQ2-M4XD`). Something that cannot be a code
  gets a `404` page explaining what a code looks like; nothing from the URL is echoed.
- One self-contained document: no external scripts, styles, fonts or images, and nothing is
  loaded after it. Works without JavaScript (the code is selectable; only the copy button needs it).
- Headers: `Content-Security-Policy` (`default-src 'none'`, the one inline style and script allowed
  by hash, `frame-ancestors 'none'`, `base-uri 'none'`, `form-action 'none'`),
  `Referrer-Policy: no-referrer` and `X-Robots-Tag: noindex, nofollow` (the code is in the URL),
  `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Cache-Control: no-store`,
  `Cross-Origin-Opener-Policy`, `Permissions-Policy`. HSTS belongs in nginx, which terminates TLS.
- Limited to 60 views / 10 min per client IP (`429` page with `Retry-After`), on top of the overall
  limit. `GET` and `HEAD` only.
- Set `APP_URL` to add a "Get the app" link.

### Compatibility

Phones in the field are not all on the same app version, and the server may be older or newer than
any of them. The rules that keep that working:

- **Additions only.** New things are new optional request fields, new response fields and new routes.
  Nothing that existed changes meaning, type or status code.
- **Older app, newer server.** Old requests are valid as they are. Answers carry extra fields
  (`features`, `meetup`, `stats`, `status`) that an older app does not read. A group renamed from a
  newer app shows up where an older app always read the name (`group.name`, join's `groupName`).
- **Newer app, older server.** Extra request fields (`stats`, `trailSince`) are ignored by a server
  that does not know them. The answer then lacks `features`, which is how the app knows not to offer
  meet-up, status or the invite link. A call to a route the server does not have gets
  `404 {"error":"not_found"}`: a permanent answer the app treats as "not supported here" and does
  not retry.
- **Snapshots.** `state.json` stays `version: 1`; everything added is optional on load. A file
  written by the previous server loads here, and a file written here loads in the previous server
  (which ignores what it does not know), so a release can be rolled back.

`test/compat.test.js` checks all of this against `test/fixtures/server-v1.js`, a frozen copy of the
server as deployed before these additions.

### `PATCH /api/groups/{code}/members/{memberId}` – rename
Group token + member secret. Body `{"name": "New name"}` → `200 {"ok":true,"name":"New name"}`

### `DELETE /api/groups/{code}/members/{memberId}` – leave
Group token + member secret → `200 {"ok":true}`

## Strava (optional)

Off unless both `STRAVA_CLIENT_ID` and `STRAVA_CLIENT_SECRET` are set; then every `/strava/...` path
is a 404, exactly as before. Strava requires the client secret both to turn the code from its consent
page into tokens and to refresh them (it offers no PKCE), and an app cannot keep a secret, so this
server makes those calls. Tokens pass through memory only: never written to `state.json`, never
logged. Uploads go from the phone straight to Strava, not through here.

- `GET /strava/config` → `200 {"clientId":"12345","scope":"activity:write"}`
- `POST /strava/begin` → `200 {"clientId","state","key"}`. The app opens Strava's authorize page with
  `state` and `redirect_uri=<this server>/strava/callback`, and keeps `key`. A pending connection
  lasts 15 minutes.
- `GET /strava/callback?state&code|error` – where Strava sends the browser back. Swaps the code for
  tokens and shows a short page ("Connected to Strava. Go back to Fall Line").
- `POST /strava/claim {"state","key"}` → `202` while waiting; `200 {access_token, refresh_token,
  expires_at, scope, athlete:{id,firstname,lastname}}` once (then forgotten); `403 denied` if the
  skier said no on Strava; `404` unknown or expired; `403 forbidden` for a wrong key.
- `POST /strava/refresh {"refresh_token"}` → `200` the new tokens; `401 strava_refused` when Strava
  no longer accepts it.
- `POST /strava/revoke {"token"}` → `200 {"ok":true}` (Strava's `/oauth/revoke`, with the secret).

60 of these POSTs per IP per 10 minutes.

To switch it on:

1. At https://www.strava.com/settings/api create an API application (name, website, and an icon of
   your own: it may not be a Strava logo). Set **Authorization Callback Domain** to this server's
   host name, `ski-tracker.maxkendall.com` (no scheme, no path).
2. Add `STRAVA_CLIENT_ID=...` and `STRAVA_CLIENT_SECRET=...` to `/etc/ski-tracker.env` and restart.
3. `curl -s https://ski-tracker.maxkendall.com/strava/config` shows the client id.
4. In the app: Settings, Strava, Connect with Strava.

A new Strava application is in "Single Player Mode": only the account that created it can connect.
Up to 10 athletes is a self-serve upgrade in the API settings; more needs Strava's review.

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

`server.test.js` covers the original API, `features.test.js` trails-since, stats, meet-up, status,
renaming the group and the invite page, `compat.test.js` old and new versions against each other, `strava.test.js` the
optional Strava connection against a fake Strava, `pistes.test.js` piste tiles against a fake Overpass
(no test reaches the network).

## Simulator

Drives N fake phones through create → join → post → poll and asserts that everyone sees everyone
with the correct state, position and last-seen:

```sh
node server/tools/simulate.js https://ski-tracker.maxkendall.com               # 2 clients
node server/tools/simulate.js http://127.0.0.1:3077 --clients 4 --rounds 10 --interval 5
```

It creates one group per run (counts against the 10 creates/hour limit) and leaves it at the end
(`--keep` to skip that). Against a server that lists them in `features` it also exercises day stats,
incremental trails, the meet-up point, quick statuses and the invite page; against an older server
it says which of those it skipped.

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

Nothing else is needed for an update: no new dependency, no data migration, and the nginx `location /`
below already passes the invite page (`/j/...`) and piste tiles (`/api/pistes/...`) through. Piste
tiles live in `DATA_DIR/pistes/`, which the service creates itself (`StateDirectory=` makes
`/var/lib/ski-tracker` writable by the service user even under `ProtectSystem=strict`). Optional: add `APP_URL=https://...` to
`/etc/ski-tracker.env` for a "Get the app" link on the invite page.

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
Description=Fall Line: Ski Tracker friend server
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
| Member list while the map or Friends tab is open | 1 every 20 s (with trails: the first answer carries each member's 15 min, later ones only new points) |
| Day summary for the leaderboard | rides on the position post (about 70 bytes), no extra request |
| Meet-up point, quick status, group name | 1 request each time the user sets or clears one |
| Retries after a failure | exponential backoff: 5 s, 10 s, … capped at 5 min |
| After being offline | the backlog goes out as **one** request with the newest 5 positions (about 1 kB); the rest is dropped on the phone |

On top of that each of the two senders (recorder, screens) has a hard floor of 3 s between any two
requests, so a phone cannot exceed about 0.7 requests/s even in the worst case and normally sends
about 0.1/s. The only requests outside that floor are the ones a person makes by hand (setting a
meet-up point or a status), which the server limits per member. A 429 from nginx (which has no JSON body) is treated like any other failure: back off
and retry. Several phones behind one NAT (chalet Wi-Fi) share the per-IP budget: 20 phones are still
only about 2 requests/s.

`X-Real-IP` must be set by nginx (it overwrites any client-supplied value), since rate limiting keys on it.

## Piste tiles (feature `pistes`)

OpenStreetMap pistes, lifts and the places beside them (villages, restaurants, huts), cut into
slippy-map tiles at zoom 9: 512 × 512 tiles over the world, about 50 km square in the Alps (less
further north). The app fetches the tiles its Map tab is looking at; it no longer has to ask the
public Overpass servers itself, which are slow and rate limited.

### `GET /api/pistes/9/{x}/{y}`
No group, no token. `x` and `y` are 0–511; any other zoom or coordinate is `404 not_found`, any
method but `GET`/`HEAD` `405`.

- **200**: the tile, as JSON in the format the app stores a downloaded piste map in:

  ```json
  {"v": 1, "bounds": [45.089036, 6.328125, 45.58329, 7.03125],
   "ways": [{"id": 22461970, "k": "l", "n": "Cascades", "d": "chair_lift", "c": [45.29, 6.58, 45.3, 6.59]},
            {"id": 31234567, "k": "p", "n": "Jérusalem", "d": "intermediate", "c": [45.325, 6.54, 45.322, 6.539]}],
   "places": [{"n": "Chalet 2000", "t": "food", "la": 45.3215, "lo": 6.5395}]}
  ```

  `k` is `p` (downhill piste) or `l` (lift, funicular included); `n` the name (for a piste
  `piste:name`, `name`, `piste:ref`, `ref`; for a lift `name`, `ref`); `d` the `piste:difficulty`
  or the `aerialway` type; `c` the line as lat, lon, lat, lon, ... rounded to 6 decimals. A way that
  crosses a tile edge is in both tiles, whole, with the same id. `t` of a place is `village`, `food`
  or `hut`; only places within about 2 km of a piste or lift are kept. A tile with nothing to ski is
  a valid 200 with empty `ways`.
  Sent gzipped (`Content-Encoding: gzip`) to clients that accept it, with `ETag` (`If-None-Match`
  → `304`, weak or strong), `Cache-Control: public, max-age=604800` and `Vary: Accept-Encoding`.
- **202** `{"status":"queued","retryAfter":12}` with `Retry-After` (seconds): the tile is not held
  yet; it has been queued. Ask again after that long. A tile whose fetch just failed answers 202 too,
  with the time until it is tried again (30 min).
- **503** `{"status":"busy"}` with `Retry-After`: 300 tiles are already waiting.
  **429** `{"status":"rate_limited"}` with `Retry-After`: this IP has queued 120 new tiles in the
  last 10 minutes. Tiles already held are served regardless (within the general 600/min limit).

Older servers answer `404 not_found` for the whole path, which the app takes as "ask Overpass
yourself", as it did before.

### How tiles get filled

- **One worker, one Overpass request at a time**, at least 10 s between requests (`PISTE_SPACING_S`),
  trying `overpass-api.de`, `overpass.private.coffee`, `overpass.openstreetmap.fr` in turn (the
  same list as the app). After a `429` or `504` (or a query Overpass gave up on) it waits 1 min,
  doubling to at most 30 min, before the next request. A tile that failed is not retried for 30
  min; nothing is stored for it, so a failure never shows up as an empty tile. A failure is logged,
  never thrown.
- **Order**: tiles an app asked for (first come, first served), then seeding, then refreshing.
- **Seeding** (`PISTE_SEED`, on unless `0`; off in tests): the tiles touching a hardcoded list of
  boxes around Europe's ski areas (`EUROPE_SKI_AREAS` in `server.js`: the Alps, Jura, Vosges, Black
  Forest, Massif Central, Pyrenees, the Spanish and Portuguese ranges, Apennines, Etna, Norway,
  Sweden, Finnish Lapland, Scotland, German and Czech uplands, Tatras and Beskids, the Carpathians,
  Bulgaria, the Dinaric Alps, Greece, the Caucasus, Turkey's resorts, Iceland): 643 tiles. Tiles
  already on disk are skipped, so a restart carries on where it stopped: progress is the files.
  The rest of the world is fetched the first time an app looks at it.
- **Refreshing**: at start and every 6 h the worker restarts the seeding pass (fetching only what
  is missing) and queues every tile older than 30 days, at the lowest priority. A tile asked for
  that is older than that is served as it is and queued for a refresh.
- Logging is sparse: start, every 100 seeded tiles, the end of a pass, the first 20 tiles asked
  for and the first 5 failures (then every 50th).

### Storage and disk use

`DATA_DIR/pistes/9/<x>/<y>.json.gz`, one gzipped file per tile, written atomically (temporary file,
rename). Nothing of it is in `state.json` or kept in memory: every request reads the file.
Deleting the directory (or a tile) is safe; it is fetched again.

Measured on a real extract of Les Menuires, Val Thorens and part of Méribel (921 ways, about
230 km² of dense skiing): 577 kB of JSON, 178 kB gzipped. A z9 tile over the Tarentaise holds
several such areas, so expect up to about 1 MB for the densest Alpine tiles, tens of kB for a
small resort and about 100 bytes for a tile with nothing. Europe in all is in the order of 20 to
50 MB; the whole world, if apps ask for all of it, perhaps two to three times that.
The 643 seed tiles take a few hours on a quiet Overpass (10 s apart plus the query), up to a day
or two when Overpass is busy.

### Attribution

The data is © OpenStreetMap contributors, available under the Open Database License (ODbL 1.0,
https://www.openstreetmap.org/copyright). The tiles are a derived database: anyone who gets them
may use them under the same licence, and whatever shows them (the app's map) credits OpenStreetMap.

## Infrastructure and deploys

How the service is hosted on server1, how to deploy it, and how GitHub Actions does it automatically: [README-infra.md](README-infra.md).

### Lift speeds (feature `liftspeeds`)

How fast each lift runs, learned from recorded rides. Kept per lift (the OpenStreetMap way id of its
line), not per member or group: the newest 30 measurements of every lift, in `state.json` under `lifts`.

`POST /api/groups/{code}/members/{id}/liftspeeds` (group token and member secret) with
`{"rides":[{"id":123456,"v":4.85}]}`: up to 60 rides, `v` in m/s along the line while the lift ran
(0.5–15; others are skipped). `200 {"ok":true,"accepted":1}`. 10 posts per member in 10 minutes.

`GET /api/groups/{code}/liftspeeds?since={serverTime}` (group token) answers
`{"serverTime":...,"lifts":[[id, median m/s, measurements], ...]}`: every lift, or with `since` only
those that got a measurement after that server time.
