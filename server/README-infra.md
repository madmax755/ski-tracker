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
| Data directory | `/var/lib/ski-tracker` (writable by the service; `state.json` holds groups; once accounts are switched on, `accounts.json` and `accounts/` hold the accounts and their backed-up ski days) |
| Piste tiles | `/var/lib/ski-tracker/pistes/9/<x>/<y>.json.gz`, created by the service itself (systemd `StateDirectory=ski-tracker` keeps the data directory writable under `ProtectSystem=strict`). Rebuilt from Overpass if lost, so not backed up. Deploys never write to the data directory, so they keep the tiles. `PISTE_SEED=0` / `PISTES=0` in `/etc/ski-tracker.env` stop seeding / switch tiles off (see `server/README.md`) |
| Listen address | `127.0.0.1:3077` |
| Node | `/usr/bin/node` (v20 on server1) |
| nginx site | `/etc/nginx/sites-available/ski-tracker.maxkendall.com` |
| Rate-limit zone | `/etc/nginx/conf.d/ski-tracker-limit.conf` (`ski_tracker`, 10r/s) |
| TLS | Cloudflare Origin wildcard `/etc/ssl/cert-sterling.pem` (same as other `*.maxkendall.com` sites). No extra certbot cert. Auto-renew is not needed for the Origin cert (valid to 2040); Cloudflare Universal SSL covers the public hostname. |
| DNS | CNAME `ski-tracker.maxkendall.com` → `ms.maxkendall.com`, proxied (orange cloud). `ms` is the A record updated by `cloudflare-ddns`. |
| Health monitor | Uptime Kuma on `https://status.maxkendall.com`, monitor 59, `Public | ski-tracker /health` |
| Deploy script | `/usr/local/sbin/ski-tracker-deploy` (source in this repo: `server/tools/ski-tracker-deploy.sh`) |
| Code backups | `/var/backups/ski-tracker-server/<UTC stamp>/` (plus a copy of `state.json` beside it, for disaster recovery only; not of `accounts.json` or `accounts/`, which need a backup of `/var/lib/ski-tracker` of their own, see "Accounts" in [README.md](README.md)) |
| GitHub runner | `server1-ski-tracker` (user `ski-tracker-gha`, `/opt/ski-tracker-gha`), labels `self-hosted`, `server1`, `ski-tracker` |

## Automatic deploys

A push to **`main`** that changes anything under `server/` (or `.github/workflows/deploy-server.yml`) runs the **Deploy server** workflow: it tests the server on server1, then deploys. You can also use *Actions → Deploy server → Run workflow* and pick a branch.

A green push to a `claude/**` branch is merged into `main` by the **Tests** workflow using `GITHUB_TOKEN` (since 8 Dec 2026; the Build workflow did this before). That merge push does **not** start Deploy server (GitHub does not run workflows for `GITHUB_TOKEN` pushes or tags). If the branch also changed `server/`, the same Tests run deploys after the merge succeeds, so the server still updates. Direct (human or PAT) pushes to `main` are unchanged and still use this workflow.

The job runs on a **repo-scoped self-hosted runner** on server1. It never opens SSH to the internet and there is no deploy key or Tailscale key in GitHub secrets. The runner user can only `sudo /usr/local/sbin/ski-tracker-deploy` (see `/etc/sudoers.d/ski-tracker-deploy`).

The deploy script is idempotent: it backs up `/opt/ski-tracker-server`, copies the new `server/` tree, restarts `ski-tracker.service`, waits for `GET /health` to return `{"ok":true}`, and **rolls the code back** if health fails or group identities change. It never writes into `/var/lib/ski-tracker` on a successful deploy, so existing groups survive; the accounts' files there (`accounts.json`, `accounts/`) are not touched by a deploy or a rollback at all.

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

When a Build publishes a Release (a manual *Run workflow*, with the tag blank for the next
patch version or set to a specific one, or a GitHub Release published by hand), its **Start iOS build** job starts the separate
**iOS release** workflow. That workflow builds the IPA on GitHub's macOS runner, attaches it to
the Release, and then the `server1-ski-tracker` runner publishes it and updates `source.json`,
keeping the last five versions. See "When the iOS IPA is built" below. To publish an already-cut
Release's IPA to the feed again without rebuilding, run **Publish iOS source** and pass the tag
(for example `v1.0.4`).

The directory is writable only by `ski-tracker-gha`. Do not point `/ios/` at `/opt/ski-tracker-server`.

## CI runners

| Job | Where | Labels |
|------|--------|--------|
| Every **Build** job: Version and plan, Android tests + APK, server tests, GitHub Release, Google Play internal track, Start iOS build | `action-runner` (100.92.207.53), user `ski-tracker-runner`, two runners: `ski-tracker-linux-1` and `ski-tracker-linux-2` | `self-hosted`, `Linux`, `X64`, `ski-tracker-linux` |
| iOS unsigned IPA (separate **iOS release** workflow) | GitHub-hosted `macos-latest` | (GitHub-hosted) |
| Deploy server, publish SideStore source | `server1`, user `ski-tracker-gha` | `self-hosted`, `server1`, `ski-tracker` |

Since 8 Dec 2026 all Build jobs except the macOS iOS IPA (which is in the separate **iOS release**
workflow) run on `ski-tracker-linux`. Until then the small plan, Release, Play and Start iOS jobs
used GitHub-hosted `ubuntu-latest`; they moved because the GitHub-hosted minutes ran out and GitHub
stopped starting hosted jobs at all. The GitHub Release and Start iOS build jobs call `gh` (GitHub
CLI), so the runner host needs `gh` on `PATH` (it is installed in `/usr/local/bin` on
`action-runner`). Those jobs do not check out the repo and the runners keep their `_work` folders,
so the Release and Play jobs empty `dist/` before downloading this run's artifacts.

The action-runner box also hosts the Sterling (DealerOS) and Groundwork runners; do not change those. The ski-tracker runners are a separate user and separate directories under `/home/ski-tracker-runner`. Flutter 3.50.2, JDK 21 and the Android SDK live in `/opt/ski-tracker-ci` and are shared by the two `ski-tracker-linux` runners, with `PUB_CACHE` and `GRADLE_USER_HOME` there too so later builds stay warm.

### Runner layout (checked 7 Dec 2026)

| Runner | Host | Directory | systemd unit | Labels |
|--------|------|-----------|--------------|--------|
| `ski-tracker-linux-1` | `action-runner` (10 vCPU, 10 GB RAM) | `/home/ski-tracker-runner/ski-tracker-linux-1` | `actions.runner.madmax755-ski-tracker.ski-tracker-linux-1.service` | `self-hosted`, `Linux`, `X64`, `ski-tracker-linux` |
| `ski-tracker-linux-2` | `action-runner` | `/home/ski-tracker-runner/ski-tracker-linux-2` | `actions.runner.madmax755-ski-tracker.ski-tracker-linux-2.service` | `self-hosted`, `Linux`, `X64`, `ski-tracker-linux` |
| `server1-ski-tracker` | `server1` | `/opt/ski-tracker-gha` | `actions.runner.madmax755-ski-tracker.server1-ski-tracker.service` | `self-hosted`, `Linux`, `X64`, `server1`, `ski-tracker` |

All three units are enabled, so they come back after a reboot. Each runner has its own `_work` folder.

Inside one Build run, `prepare` runs first; then `android` and `server` go to different
`ski-tracker-linux` runners and run at the same time (`server` takes seconds); then Release and Play
(in parallel), then Start iOS build.

Separate Build runs (manual runs and published GitHub Releases) are serialised on purpose by
the `ski-tracker-build-release` concurrency group, so two releases cannot get the same version. Until 7 Dec 2026 the `ios` job was part of Build, so
when it waited for a GitHub Mac (that day at least three `ios` jobs waited about 15 minutes and
were cancelled with "The job was not acquired by Runner of type hosted even after multiple
attempts"), later Build runs waited behind it. The iOS build now lives in its own workflow.

### When tests run and when builds run (since 8 Dec 2026)

Pushes to `main` and `claude/**` and pull requests only run tests. Builds, version bumps,
GitHub Releases, the Play upload and the iOS IPA only happen when someone runs Build by hand or
publishes a GitHub Release. Before 8 Dec 2026 every app-changing push to `main` or `claude/**`
cut a release, and pushes to a `claude/**` branch whose workflow still had the macOS `ios` job
built the IPA too.

| Workflow | Trigger | Concurrency group |
|----------|---------|-------------------|
| **Tests** (`.github/workflows/tests.yml`): flutter analyze + test, server tests, merge `claude/**` into `main`, deploy server after such a merge | pushes to `main` / `claude/**`, PRs, manual; skipped for docs-only changes (`docs/**`, `**/*.md`) | `ski-tracker-tests-<pr or ref>`, newer runs cancel older ones |
| **Build** (`.github/workflows/ios.yml`): prepare, android, server, Release, Play, start iOS, all on `ski-tracker-linux` | manual `workflow_dispatch` (inputs `bump`, `tag`, `platforms`, `publish`), GitHub Release `published` | `ski-tracker-build-release` |
| **iOS release** (`.github/workflows/ios-release.yml`): iOS IPA on `macos-latest`, attach to Release, publish SideStore feed | only `workflow_dispatch` (started by Build or by hand) | `ski-tracker-ios-release` |
| **Deploy server** (`.github/workflows/deploy-server.yml`): server tests + deploy on server1 | pushes to `main` touching `server/`, manual | `ski-tracker-server-deploy` |
| **Publish iOS source** (`.github/workflows/publish-ios-source.yml`) | manual | none |

- A manual Build run with the tag left blank publishes the next version after the latest
  `vX.Y.Z` tag, bumped by the `bump` input. The tags are fetched when the run starts, so a tag
  pushed a moment ago (even one whose Release is still a draft) counts:
  - `patch` (default): `1.0.13` -> `1.0.14`
  - `minor`: `1.0.13` -> `1.1.0`
  - `major`: `1.0.13` -> `2.0.0`

  Minor and patch must stay 0-99 because `build_number` is `X*10000 + Y*100 + Z`; a patch bump
  from `.99` carries into the next minor (`1.0.99` -> `1.1.0`) and a minor overflow into the next
  major. The "Version and plan" log shows the bump, the latest tag found, the new version, its
  `build_number` (universal APK versionCode) and `2000 + build_number` (arm64 APK and Play AAB
  versionCode). The scheme stays strictly increasing across patch, minor and major bumps, e.g.
  `1.0.13` -> 10013/12013, `1.1.0` -> 10100/12100, `2.0.0` -> 20000/22000.
- `tag` is an optional advanced override and is normally left blank. When set, Build publishes
  exactly that tag and ignores `bump`. A published GitHub Release always uses its own tag. If the
  Release already exists, Build only uploads the Android assets to it (`gh release upload
  --clobber`) and leaves its notes alone.
- A manual Build run has two more inputs, `platforms` and `publish` (a published GitHub Release has none and always behaves
  like `platforms=all`, `publish=true`):
  - `platforms` (`all` by default): `all` does everything described here. `android` builds
    Android, creates/updates the GitHub Release and uploads to Play, but does **not** start the iOS
    release workflow, so it uses no macOS minutes. `ios` skips the Android build and the Play
    upload, still creates the GitHub Release (without Android assets) or reuses an existing one,
    since that is where the IPA is attached, and starts iOS release.
  - `publish` (`true` by default): `false` makes the run a build-only test. No GitHub Release or
    tag is created or changed, nothing is uploaded to Google Play and iOS release is not started.
    The Android build (unless `platforms=ios`) and server tests still run; the APKs/AAB are kept
    only as run artifacts. With the tag blank the build is stamped with the next version (by
    `bump`), but no tag is made.

  ```bash
  # Patch release (default; Android, Play, iOS):
  gh workflow run ios.yml -R madmax755/ski-tracker --ref main
  # Minor release:
  gh workflow run ios.yml -R madmax755/ski-tracker --ref main -f bump=minor
  # Major release:
  gh workflow run ios.yml -R madmax755/ski-tracker --ref main -f bump=major
  # Android-only variants (no macOS minutes) add -f platforms=android, e.g.:
  gh workflow run ios.yml -R madmax755/ski-tracker --ref main -f platforms=android
  gh workflow run ios.yml -R madmax755/ski-tracker --ref main -f bump=minor -f platforms=android
  # Build-only test that publishes nothing:
  gh workflow run ios.yml -R madmax755/ski-tracker --ref main -f platforms=android -f publish=false
  # Advanced: publish one exact tag (bump ignored):
  gh workflow run ios.yml -R madmax755/ski-tracker --ref main -f tag=v1.0.13
  ```
- A Release that Build creates with `GITHUB_TOKEN` does not start Build again. Pushing a bare
  `v*` tag no longer starts anything.
- After the **GitHub Release** job succeeds, Build's **Start iOS build** job runs
  `gh workflow run ios-release.yml --ref main -f tag=<tag>` (only for `platforms` `all` or `ios`
  with `publish=true`).
- **iOS release** with a tag checks out that tag, builds the IPA, uploads it to the Release
  (`gh release upload --clobber`) and checks it is listed there. Only then does **Publish
  SideStore source** run on server1. It downloads the IPA from the Release and runs
  `tool/publish-ios-source.py`, which copies the IPA into `/var/www/ski-tracker-ios` before it
  rewrites `source.json`. So the feed never points at an IPA that is not on the server, and it is
  only updated once the IPA is on the Release.
- The iOS workflow is always started from `main`, so it also works for older tags that do not
  contain `ios-release.yml`.
- If GitHub's Mac queue cancels the iOS job, the Android Release is already out. To fill in the
  IPA and the feed, run *Actions → Build → Run workflow* with the tag (or *Actions → iOS release*
  with the tag; Build with `-f platforms=ios` skips rebuilding Android). A manual Build run with a
  tag starts iOS even if its own Release job did not succeed, as long as that Release exists, but
  never with `platforms=android` or `publish=false`.
- `ski-tracker-ios-release` runs one iOS release at a time, so a newer release's feed entry is not
  overwritten by an older one. As with any GitHub concurrency group, if two runs are already
  waiting, a third cancels the older waiting one. If a release ends up without an IPA, start iOS
  for that tag by hand.

The two `ski-tracker-linux` runners share `PUB_CACHE` and `GRADLE_USER_HOME` under `/opt/ski-tracker-ci`.
Both caches lock their files, so sharing them is safe. Within one run only `android` uses them, and
the workflow concurrency group stops two non-PR runs from overlapping. If more than one Android build
regularly has to run at the same time (for example overlapping pull-request runs), give each runner
its own `GRADLE_USER_HOME` and `PUB_CACHE` in its `.env` file. `action-runner` also runs the Sterling
runners, and one Android build already uses about 1.3 GB for the Kotlin daemon plus Gradle, so more
`ski-tracker-linux` runners would mostly add load.

List the runners with `gh api repos/madmax755/ski-tracker/actions/runners`. From the Grok Bot box,
SSH straight to `action-runner` is refused (its key is not accepted there). Go through server1 and
use quotes so the whole command runs on `action-runner`:
`ssh server1 "ssh root@100.92.207.53 'systemctl status actions.runner.madmax755-ski-tracker.ski-tracker-linux-2.service'"`.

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

