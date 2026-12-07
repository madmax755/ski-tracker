#!/usr/bin/env bash
# Decides the version this Build should stamp, and whether the run should
# merge a claude/* branch into main, publish a Release, or deploy the server
# (the last only after a GITHUB_TOKEN merge, which does not start other workflows).
#
# Expected environment (set by the workflow):
#   EVENT_NAME  github.event_name
#   REF         github.ref
#   SHA         github.sha
#   BEFORE      github.event.before (push only)
#   DISPATCH_TAG  workflow_dispatch inputs.tag (may be empty)
#
# Outputs, written to $GITHUB_OUTPUT (or stdout):
#   build_name, build_number, release_tag   (via tool/ci_version.sh)
#   should_release, should_merge, should_deploy  (true/false)
set -euo pipefail

event="${EVENT_NAME:-}"
ref="${REF:-}"
sha="${SHA:-}"
before="${BEFORE:-}"
dispatch_tag="${DISPATCH_TAG:-}"

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

is_app_path() {
  case "$1" in
    lib/*|android/*|ios/*|assets/*|pubspec.yaml|pubspec.lock) return 0 ;;
    *) return 1 ;;
  esac
}

is_server_path() {
  case "$1" in
    server/*) return 0 ;;
    *) return 1 ;;
  esac
}

app_changed=false
server_changed=false
mark_changed() {
  local path
  while IFS= read -r path; do
    [[ -z "$path" ]] && continue
    if is_app_path "$path"; then app_changed=true; fi
    if is_server_path "$path"; then server_changed=true; fi
  done
}

# Zero SHA GitHub sends for a newly created branch.
zero=0000000000000000000000000000000000000000

list_changed() {
  if [[ "$event" == "push" && "$ref" == refs/heads/claude/* ]]; then
    git fetch --quiet origin main
    git diff --name-only "origin/main...${sha}"
  elif [[ "$event" == "push" && "$ref" == refs/heads/main ]]; then
    if [[ -z "$before" || "$before" == "$zero" ]]; then
      git diff --name-only "${sha}^" "$sha"
    else
      git diff --name-only "$before" "$sha"
    fi
  elif [[ "$event" == "pull_request" ]]; then
    git fetch --quiet origin "${GITHUB_BASE_REF:-main}"
    git diff --name-only "origin/${GITHUB_BASE_REF:-main}...${sha}"
  fi
}

changed="$(list_changed || true)"
if [[ -n "$changed" ]]; then
  mark_changed <<<"$changed"
fi

should_merge=false
if [[ "$event" == "push" && "$ref" == refs/heads/claude/* ]]; then
  should_merge=true
fi

# Deploy-server.yml already runs on a normal push to main that touches server/.
# A merge performed with GITHUB_TOKEN does not start that workflow, so this
# Build must deploy itself after a successful claude/* merge of server changes.
should_deploy=false
if [[ "$should_merge" == true && "$server_changed" == true ]]; then
  should_deploy=true
fi

explicit_tag=""
if [[ "$ref" == refs/tags/v* ]]; then
  explicit_tag="${ref#refs/tags/}"
elif [[ "$event" == "workflow_dispatch" && -n "$dispatch_tag" ]]; then
  explicit_tag="$dispatch_tag"
fi

should_release=false
if [[ -n "$explicit_tag" ]]; then
  should_release=true
  export RELEASE_TAG="$explicit_tag"
  # An explicit tag/dispatch is already the release; do not also merge or deploy.
  should_merge=false
  should_deploy=false
elif [[ "$event" == "push" && ( "$ref" == refs/heads/main || "$ref" == refs/heads/claude/* ) && "$app_changed" == true ]]; then
  should_release=true
  git fetch --tags --force --quiet origin
  latest="$(git tag -l 'v*' --sort=-v:refname | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | head -1 || true)"
  if [[ -z "$latest" ]]; then
    latest="v$(sed -n 's/^version:[[:space:]]*\([0-9]*\.[0-9]*\.[0-9]*\).*/\1/p' pubspec.yaml)"
  fi
  if [[ ! "$latest" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "::error::Could not work out the latest vX.Y.Z tag (got '${latest:-none}')." >&2
    exit 1
  fi
  version="${latest#v}"
  IFS=. read -r major minor patch <<<"$version"
  major=$((10#$major)); minor=$((10#$minor)); patch=$((10#$patch))
  if (( patch >= 99 )); then
    patch=0
    minor=$((minor + 1))
    if (( minor > 99 )); then
      minor=0
      major=$((major + 1))
    fi
  else
    patch=$((patch + 1))
  fi
  export RELEASE_TAG="v${major}.${minor}.${patch}"
else
  # PRs, docs-only / server-only pushes, blank workflow_dispatch: build with pubspec.
  export RELEASE_TAG=""
fi

out="${GITHUB_OUTPUT:-/dev/stdout}"
{
  echo "should_release=$should_release"
  echo "should_merge=$should_merge"
  echo "should_deploy=$should_deploy"
} >>"$out"

echo "should_release=$should_release should_merge=$should_merge should_deploy=$should_deploy app_changed=$app_changed server_changed=$server_changed" >&2

# Stamps build_name / build_number / release_tag (empty when not releasing).
exec "$root/tool/ci_version.sh"
