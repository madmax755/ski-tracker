#!/usr/bin/env bash
# Send a one-shot ntfy alert. Needs NTFY_URL and NTFY_TOPIC; NTFY_TOKEN if the
# topic is protected. Never force-merge on the back of a failed alert.
# Usage: tool/ci_alert.sh "Title" "body"
set -euo pipefail

title="${1:-ski-tracker CI}"
body="${2:-}"

if [[ -z "${NTFY_URL:-}" || -z "${NTFY_TOPIC:-}" ]]; then
  echo "::warning::NTFY_URL or NTFY_TOPIC is not set; cannot send alert: $title" >&2
  exit 0
fi

url="${NTFY_URL%/}/${NTFY_TOPIC}"
headers=(
  -A "ski-tracker-ci/1.0"
  -H "Title: ${title}"
  -H "Priority: high"
  -H "Tags: warning,ski-tracker"
  -H "Content-Type: text/plain; charset=utf-8"
)
if [[ -n "${NTFY_TOKEN:-}" ]]; then
  headers+=(-H "Authorization: Bearer ${NTFY_TOKEN}")
fi

if curl -sS --fail -o /dev/null "${headers[@]}" -d "$body" "$url"; then
  echo "Sent ntfy alert: $title" >&2
else
  echo "::warning::ntfy alert failed to send: $title" >&2
fi
exit 0
