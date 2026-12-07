# ski-tracker-server infrastructure

Public URL: `https://ski-tracker.maxkendall.com` (Cloudflare-proxied HTTPS).

`ski.maxkendall.com` is already the live ski-trip participant/organiser app (`ski-trip.service` on port 4317). Do not reuse that hostname.

## Layout

| What | Where |
|------|--------|
| App code | `/opt/ski-tracker-server` |
| systemd unit | `ski-tracker.service` |
| Service user | `ski-tracker` (group `ski-tracker`; `max-kendall` is a member) |
| Environment / secrets | `/etc/ski-tracker.env` (root-only, mode 600; systemd `EnvironmentFile`) |
| Data directory | `/var/lib/ski-tracker` (writable by the service; `state.json` holds groups) |
| Listen address | `127.0.0.1:3077` |
| Node | `/usr/bin/node` (v20 on server1) |
| nginx site | `/etc/nginx/sites-available/ski-tracker.maxkendall.com` |
| Rate-limit zone | `/etc/nginx/conf.d/ski-tracker-limit.conf` (`ski_tracker`, 10r/s) |
| TLS | Cloudflare Origin wildcard `/etc/ssl/cert-sterling.pem` (same as other `*.maxkendall.com` sites). No extra certbot cert. Auto-renew is not needed for the Origin cert (valid to 2040); Cloudflare Universal SSL covers the public hostname. |
| DNS | CNAME `ski-tracker.maxkendall.com` → `ms.maxkendall.com`, proxied (orange cloud). `ms` is the A record updated by `cloudflare-ddns`. |
| Health monitor | Uptime Kuma on `https://status.maxkendall.com`, monitor 59, `Public | ski-tracker /health` |
| Deploy script | `/usr/local/sbin/ski-tracker-deploy` (source in this repo: `server/tools/ski-tracker-deploy.sh`) |
| Code backups | `/var/backups/ski-tracker-server/<UTC stamp>/` (plus a copy of `state.json` beside it, for disaster recovery only) |
| GitHub runner | `server1-ski-tracker` (user `ski-tracker-gha`, `/opt/ski-tracker-gha`), labels `self-hosted`, `server1`, `ski-tracker` |

## Automatic deploys

A push to **`main`** that changes anything under `server/` (or `.github/workflows/deploy-server.yml`) runs the **Deploy server** workflow: it tests the server on server1, then deploys. You can also use *Actions → Deploy server → Run workflow* and pick a branch.

A green push to a `claude/**` branch is merged into `main` by the **Build** workflow using `GITHUB_TOKEN`. That merge push does **not** start Deploy server (GitHub does not run workflows for `GITHUB_TOKEN` pushes or tags). If the branch also changed `server/`, the same Build run deploys after the merge succeeds, so the server still updates. Direct (human or PAT) pushes to `main` are unchanged and still use this workflow.

The job runs on a **repo-scoped self-hosted runner** on server1. It never opens SSH to the internet and there is no deploy key or Tailscale key in GitHub secrets. The runner user can only `sudo /usr/local/sbin/ski-tracker-deploy` (see `/etc/sudoers.d/ski-tracker-deploy`).

The deploy script is idempotent: it backs up `/opt/ski-tracker-server`, copies the new `server/` tree, restarts `ski-tracker.service`, waits for `GET /health` to return `{"ok":true}`, and **rolls the code back** if health fails or group identities change. It never writes into `/var/lib/ski-tracker` on a successful deploy, so existing groups survive.

To ship a server change:

```bash
# on main (or merge the change into main), then:
git push origin main
```

Or *Run workflow*. App-only changes that do not touch `server/` do not deploy.

To update the deploy script itself, install the new copy on server1 first, then push:

```bash
sudo install -o root -g root -m 755 server/tools/ski-tracker-deploy.sh /usr/local/sbin/ski-tracker-deploy
```

## Manual deploy

From a checkout, as someone who can SSH to server1 and sudo:

```bash
# run tests first, from the repo:
node --test server/test/*.test.js

# copy the tree and run the same script CI uses:
rsync -a --delete --exclude node_modules ./server/ server1:/tmp/ski-tracker-src/server/
ssh server1 "sudo /usr/local/sbin/ski-tracker-deploy /tmp/ski-tracker-src \$(git rev-parse HEAD)"
```

Do not `chown -R max-kendall` `/opt/ski-tracker-server` — that breaks the service user. Keep ownership `ski-tracker:ski-tracker` and mode `2775` on the directory.

`GET /health` must return JSON `{ok:true}` with HTTP 200, both at `http://127.0.0.1:3077/health` and `https://ski-tracker.maxkendall.com/health`.

A two-client smoke test (does not keep a leftover group unless you pass `--keep`):

```bash
ssh server1 'node /opt/ski-tracker-server/tools/simulate.js http://127.0.0.1:3077 --clients 2 --rounds 4 --interval 0'
```

## Restart and logs

```bash
sudo systemctl restart ski-tracker.service
sudo systemctl reload nginx          # only if the vhost changed; run nginx -t first
journalctl -u ski-tracker.service -f
journalctl -u ski-tracker.service -n 100 --no-pager
```

The `DEPLOYED` file in `/opt/ski-tracker-server` records the commit and UTC time of the last successful deploy.

## SideStore / iOS source

Unsigned IPAs and the AltStore-format source JSON are served as static files, not through the
Node service:

| What | Where |
|------|--------|
| Files | `/var/www/ski-tracker-ios` (owner `ski-tracker-gha`, mode 755; nginx reads as `www-data`) |
| Public source | `https://ski-tracker.maxkendall.com/ios/source.json` |
| Public IPA | `https://ski-tracker.maxkendall.com/ios/ski-tracker-<version>.ipa` |
| Icon | `https://ski-tracker.maxkendall.com/ios/icon.png` |
| nginx | `location /ios/` and `location = /ios/source.json` on the existing vhost (CORS enabled; `source.json` cached 60s) |
| Publisher | `tool/publish-ios-source.py` (run by the self-hosted runner; no sudo) |

A Build that publishes a Release (an automatic release from `main` after a green app change,
a version tag, or *Run workflow* with a tag) builds the IPA on GitHub's macOS runner, then the
`server1-ski-tracker` runner publishes it and updates `source.json`, keeping the last five
versions. To publish an already-cut Release without rebuilding, run **Publish iOS
source** and pass the tag (for example `v1.0.4`).

The directory is writable only by `ski-tracker-gha`. Do not point `/ios/` at `/opt/ski-tracker-server`.

## CI runners

| Job | Where | Labels |
|------|--------|--------|
| Android tests + APK, server tests | `action-runner` (100.92.207.53), user `ski-tracker-runner` | `self-hosted`, `ski-tracker-linux` |
| iOS unsigned IPA | GitHub-hosted `macos-latest` | (GitHub-hosted) |
| Deploy server, publish SideStore source | `server1`, user `ski-tracker-gha` | `self-hosted`, `server1`, `ski-tracker` |

The action-runner box also hosts the Sterling (DealerOS) and Groundwork runners; do not change those. The ski-tracker runners are a separate user and separate directories under `/home/ski-tracker-runner`. Flutter 3.50.2, JDK 21 and the Android SDK live in `/opt/ski-tracker-ci` and are shared by the two `ski-tracker-linux` runners, with `PUB_CACHE` and `GRADLE_USER_HOME` there too so later builds stay warm.

## Privacy policy

Public URL: `https://ski-tracker.maxkendall.com/privacy` (and `/privacy/`). Contact email
`kendallmdk2005@gmail.com`.

| What | Where |
|------|--------|
| HTML | `/var/www/ski-tracker-public/privacy/index.html` (mode 644, directory 755) |
| Source in repo | `docs/privacy/index.html` (from `docs/privacy-policy.md`) |
| Publish | `tool/publish-privacy.sh` (from the checkout, copies the HTML to server1) |
| nginx | `/privacy` 301s to `/privacy/`; `/privacy/` is an alias to that directory (headers re-stated, cache 300s) |

`/privacy/` is static; it does not go through the Node friend server. After editing the HTML, run
`tool/publish-privacy.sh`. The nginx location is in `sites-available/ski-tracker.maxkendall.com`.
A `<!--email_off-->` comment around the contact address stops Cloudflare email obfuscation.

