#!/usr/bin/env bash
# Publish docs/privacy/index.html to https://ski-tracker.maxkendall.com/privacy
# on server1. Nginx must already have the /privacy/ location (see
# server/README-infra.md).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
src="$root/docs/privacy/index.html"
test -f "$src"
host="${1:-server1}"
dest=/var/www/ski-tracker-public/privacy
ssh "$host" "mkdir -p '$dest' && chmod 755 /var/www/ski-tracker-public '$dest'"
scp -q "$src" "$host:$dest/index.html"
ssh "$host" "chmod 644 '$dest/index.html'"
echo "Published $src to $host:$dest/index.html"
