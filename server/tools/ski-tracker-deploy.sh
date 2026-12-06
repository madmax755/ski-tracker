#!/bin/bash
# Idempotent deploy of the ski-tracker friend server on server1.
# Usage: ski-tracker-deploy /path/to/repo-checkout [commit-sha]
# Copies repo/server/* into /opt/ski-tracker-server, restarts ski-tracker.service,
# health-checks, and rolls back the code (not group data) if health fails.
set -euo pipefail

SRC_ROOT="${1:-}"
COMMIT="${2:-unknown}"
APP_DIR=/opt/ski-tracker-server
DATA_DIR=/var/lib/ski-tracker
BACKUP_ROOT=/var/backups/ski-tracker-server
SERVICE=ski-tracker.service
HEALTH_URL=http://127.0.0.1:3077/health
HEALTH_RETRIES=15
HEALTH_SLEEP=0.4

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
die() { log "ERROR: $*"; exit 1; }

[[ $EUID -eq 0 ]] || die "must run as root (via sudo)"
[[ -n "$SRC_ROOT" && -d "$SRC_ROOT" ]] || die "usage: ski-tracker-deploy /path/to/repo-checkout [commit-sha]"

SRC="$SRC_ROOT/server"
if [[ ! -f "$SRC/server.js" ]]; then
  # Allow passing the server/ directory itself.
  if [[ -f "$SRC_ROOT/server.js" ]]; then
    SRC="$SRC_ROOT"
  else
    die "no server.js under $SRC_ROOT/server or $SRC_ROOT"
  fi
fi
[[ -f "$SRC/server.js" ]] || die "missing $SRC/server.js"

command -v rsync >/dev/null || die "rsync is required"
command -v curl >/dev/null || die "curl is required"
command -v /usr/bin/node >/dev/null || die "/usr/bin/node is required"

fingerprint_state() {
  if [[ -f "$DATA_DIR/state.json" ]]; then
    sha256sum "$DATA_DIR/state.json" | awk '{print $1}'
  else
    echo "missing"
  fi
}

group_summary() {
  python3 - <<'PY'
import json
from pathlib import Path
p = Path("/var/lib/ski-tracker/state.json")
if not p.exists():
    print("groups=0 state=missing")
    raise SystemExit
d = json.loads(p.read_text())
groups = d.get("groups") or []
n = len(groups)
# hash identities only — never print codes or tokens
import hashlib
ids = []
if isinstance(groups, list):
    for g in groups:
        if isinstance(g, dict):
            ids.append(str(g.get("id") or g.get("code") or ""))
        else:
            ids.append("")
elif isinstance(groups, dict):
    ids = list(groups.keys())
    n = len(ids)
h = hashlib.sha256("\n".join(sorted(ids)).encode()).hexdigest()[:16]
print(f"groups={n} id_hash={h} version={d.get('version')} bytes={p.stat().st_size}")
PY
}

health_ok() {
  local body
  body="$(curl -sS -m 3 --noproxy '*' "$HEALTH_URL" || true)"
  [[ "$body" == '{"ok":true}' ]]
}

wait_health() {
  local i
  for i in $(seq 1 "$HEALTH_RETRIES"); do
    if health_ok; then
      return 0
    fi
    sleep "$HEALTH_SLEEP"
  done
  return 1
}

restore_from() {
  local bak="$1"
  log "rolling back code from $bak"
  rsync -a --delete --exclude 'DEPLOYED' "$bak/" "$APP_DIR/"
  chown -R ski-tracker:ski-tracker "$APP_DIR"
  chmod 2775 "$APP_DIR"
  systemctl restart "$SERVICE"
  if wait_health; then
    log "rollback health check passed"
  else
    log "rollback health check FAILED"
  fi
}

# Record pre-deploy group data so we can confirm it survived. Never modify DATA_DIR.
pre_fp="$(fingerprint_state)"
pre_sum="$(group_summary)"
log "pre-deploy state $pre_sum sha256=$pre_fp"

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BAK="$BACKUP_ROOT/$STAMP"
mkdir -p "$BACKUP_ROOT"
# Backup current code only (not group data).
rsync -a --delete "$APP_DIR/" "$BAK/"
log "backed up $APP_DIR -> $BAK"

# Optional: also snapshot state.json next to the backup, for disaster recovery only.
if [[ -f "$DATA_DIR/state.json" ]]; then
  mkdir -p "$BAK.data"
  cp -a "$DATA_DIR/state.json" "$BAK.data/state.json"
  chmod 600 "$BAK.data/state.json"
fi

# Stage into a temp dir then rsync, so a partial copy cannot leave a broken tree mid-way.
STAGE="$(mktemp -d /tmp/ski-tracker-stage.XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT
rsync -a --exclude 'node_modules' --exclude '.git' "$SRC/" "$STAGE/"
# Keep existing local-only files (placeholder backups, old package.json) if the
# incoming tree has no replacement.
if [[ ! -f "$STAGE/package.json" && -f "$APP_DIR/package.json" ]]; then
  cp -a "$APP_DIR/package.json" "$STAGE/package.json"
fi
printf 'commit=%s\ndeployed_at=%s\n' "$COMMIT" "$STAMP" > "$STAGE/DEPLOYED"
chown -R ski-tracker:ski-tracker "$STAGE"
chmod 2775 "$STAGE"

rsync -a --delete \
  --exclude 'DEPLOYED' \
  --exclude '*.placeholder-bak' \
  "$STAGE/" "$APP_DIR/"
cp -a "$STAGE/DEPLOYED" "$APP_DIR/DEPLOYED"
chown -R ski-tracker:ski-tracker "$APP_DIR"
chmod 2775 "$APP_DIR"
# State dir must stay exclusive to the service.
# (We never rsync into DATA_DIR.)

log "restarting $SERVICE"
systemctl restart "$SERVICE"

if ! wait_health; then
  log "health check failed after deploy of $COMMIT"
  restore_from "$BAK"
  die "deploy of $COMMIT failed health check; rolled back to $BAK"
fi

post_fp="$(fingerprint_state)"
post_sum="$(group_summary)"
log "post-deploy state $post_sum sha256=$post_fp"
if [[ "$pre_fp" != "$post_fp" ]]; then
  # A rewrite on startup can change whitespace/key order but must keep the same groups.
  pre_n="${pre_sum##*groups=}"; pre_n="${pre_n%% *}"
  post_n="${post_sum##*groups=}"; post_n="${post_n%% *}"
  pre_h="$(echo "$pre_sum" | sed -n 's/.*id_hash=\([^ ]*\).*/\1/p')"
  post_h="$(echo "$post_sum" | sed -n 's/.*id_hash=\([^ ]*\).*/\1/p')"
  if [[ "$pre_n" != "$post_n" || -n "$pre_h" && "$pre_h" != "$post_h" ]]; then
    log "group data changed unexpectedly after deploy"
    restore_from "$BAK"
    # Restore the state snapshot only if the running server rewrote it badly.
    if [[ -f "$BAK.data/state.json" ]]; then
      cp -a "$BAK.data/state.json" "$DATA_DIR/state.json"
      chown ski-tracker:ski-tracker "$DATA_DIR/state.json"
      chmod 600 "$DATA_DIR/state.json"
      systemctl restart "$SERVICE"
      wait_health || true
    fi
    die "deploy of $COMMIT changed group data; rolled back"
  fi
  log "state.json bytes changed but group identities are intact"
fi

# Keep a handful of code backups.
ls -1dt "$BACKUP_ROOT"/20* 2>/dev/null | tail -n +8 | xargs -r rm -rf

log "deploy $COMMIT ok"
log "local health: $(curl -sS -m 3 --noproxy '*' "$HEALTH_URL")"
