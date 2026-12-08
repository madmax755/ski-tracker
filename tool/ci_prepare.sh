#!/usr/bin/env bash
# Decides the version this Build should stamp and publish.
#
# The Build workflow only runs on a manual workflow_dispatch or when a GitHub
# Release is published, and every such run publishes a release:
#   - an explicit tag (the published Release's tag, a pushed v* tag, or the
#     workflow_dispatch tag input) is used as is;
#   - a manual run with the tag left blank publishes the next patch version
#     after the latest vX.Y.Z tag (what an app-changing merge into main used to do).
# Pushes and pull requests run the Tests workflow instead, which does not use
# this script.
#
# Expected environment (set by the workflow):
#   EVENT_NAME    github.event_name
#   REF           github.ref
#   DISPATCH_TAG  workflow_dispatch inputs.tag (may be empty)
#   RELEASE_EVENT_TAG  release event github.event.release.tag_name (may be empty)
#
# Outputs, written to $GITHUB_OUTPUT (or stdout):
#   build_name, build_number, release_tag   (via tool/ci_version.sh)
#   should_release  (always true for the events above)
set -euo pipefail

event="${EVENT_NAME:-}"
ref="${REF:-}"
dispatch_tag="${DISPATCH_TAG:-}"

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

explicit_tag=""
if [[ "$event" == "release" && -n "${RELEASE_EVENT_TAG:-}" ]]; then
  explicit_tag="$RELEASE_EVENT_TAG"
elif [[ "$ref" == refs/tags/v* ]]; then
  explicit_tag="${ref#refs/tags/}"
elif [[ "$event" == "workflow_dispatch" && -n "$dispatch_tag" ]]; then
  explicit_tag="$dispatch_tag"
fi

should_release=true
if [[ -n "$explicit_tag" ]]; then
  export RELEASE_TAG="$explicit_tag"
else
  # Manual run with the tag left blank: next patch after the latest vX.Y.Z tag.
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
fi

out="${GITHUB_OUTPUT:-/dev/stdout}"
echo "should_release=$should_release" >>"$out"

echo "should_release=$should_release release_tag=$RELEASE_TAG" >&2

# Stamps build_name / build_number / release_tag (empty when not releasing).
exec "$root/tool/ci_version.sh"
