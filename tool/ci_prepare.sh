#!/usr/bin/env bash
# Decides the version this Build should stamp and publish.
#
# The Build workflow only runs on a manual workflow_dispatch or when a GitHub
# Release is published, and every such run publishes a release:
#   - an explicit tag (the published Release's tag, a pushed v* tag, or the
#     workflow_dispatch tag input) is used as is;
#   - a manual run with the tag left blank publishes the next version after the
#     latest vX.Y.Z tag, bumped by the workflow_dispatch bump input:
#       patch (default) 1.0.13 -> 1.0.14, minor 1.0.13 -> 1.1.0, major 1.0.13 -> 2.0.0.
#     Minor and patch stay 0-99 (see tool/ci_version.sh): patch 99 carries into
#     the next minor (.0) and minor 99 into the next major (.0.0).
#     The tag input is an optional advanced override; when it is set, bump is ignored.
# Pushes and pull requests run the Tests workflow instead, which does not use
# this script.
#
# Expected environment (set by the workflow):
#   EVENT_NAME    github.event_name
#   REF           github.ref
#   DISPATCH_TAG  workflow_dispatch inputs.tag (may be empty)
#   BUMP          workflow_dispatch inputs.bump: patch, minor or major
#                 (empty, e.g. on a release event, means patch)
#   RELEASE_EVENT_TAG  release event github.event.release.tag_name (may be empty)
#
# Outputs, written to $GITHUB_OUTPUT (or stdout):
#   build_name, build_number, release_tag   (via tool/ci_version.sh)
#   should_release  (always true for the events above)
set -euo pipefail

event="${EVENT_NAME:-}"
ref="${REF:-}"
dispatch_tag="${DISPATCH_TAG:-}"
bump="${BUMP:-patch}"
case "$bump" in
  patch|minor|major) ;;
  *) echo "::error::Unknown bump input '$bump' (expected patch, minor or major)." >&2; exit 1 ;;
esac

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

explicit_tag=""
source_desc=""
if [[ "$event" == "release" && -n "${RELEASE_EVENT_TAG:-}" ]]; then
  explicit_tag="$RELEASE_EVENT_TAG"
  source_desc="published GitHub Release tag $explicit_tag (bump not used)"
elif [[ "$ref" == refs/tags/v* ]]; then
  explicit_tag="${ref#refs/tags/}"
  source_desc="run from tag ref $explicit_tag (bump '$bump' ignored)"
elif [[ "$event" == "workflow_dispatch" && -n "$dispatch_tag" ]]; then
  explicit_tag="$dispatch_tag"
  source_desc="tag input $explicit_tag (advanced override; bump '$bump' ignored)"
fi

should_release=true
latest=""
if [[ -n "$explicit_tag" ]]; then
  export RELEASE_TAG="$explicit_tag"
else
  # Manual run with the tag left blank: bump the latest vX.Y.Z tag. Read the
  # tags now, not at checkout, so a tag pushed by an earlier run counts. A tag
  # whose Release is still a draft counts too, as long as the git tag exists.
  git fetch --tags --force --quiet origin
  latest="$(git tag -l 'v*' --sort=-v:refname | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | head -1 || true)"
  latest_desc="latest tag $latest"
  if [[ -z "$latest" ]]; then
    latest="v$(sed -n 's/^version:[[:space:]]*\([0-9]*\.[0-9]*\.[0-9]*\).*/\1/p' pubspec.yaml)"
    latest_desc="no vX.Y.Z tag, pubspec.yaml version ${latest}"
  fi
  if [[ ! "$latest" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "::error::Could not work out the latest vX.Y.Z tag (got '${latest:-none}')." >&2
    exit 1
  fi
  version="${latest#v}"
  IFS=. read -r major minor patch <<<"$version"
  major=$((10#$major)); minor=$((10#$minor)); patch=$((10#$patch))
  case "$bump" in
    major)
      major=$((major + 1)); minor=0; patch=0
      ;;
    minor)
      minor=$((minor + 1)); patch=0
      ;;
    patch)
      patch=$((patch + 1))
      ;;
  esac
  # Keep minor and patch within 0-99 (build_number = X*10000 + Y*100 + Z).
  if (( patch > 99 )); then
    patch=0
    minor=$((minor + 1))
  fi
  if (( minor > 99 )); then
    minor=0; patch=0
    major=$((major + 1))
  fi
  export RELEASE_TAG="v${major}.${minor}.${patch}"
  source_desc="bump $bump from $latest_desc -> $RELEASE_TAG"
fi

out="${GITHUB_OUTPUT:-/dev/stdout}"
echo "should_release=$should_release" >>"$out"

# Stamps build_name / build_number / release_tag via tool/ci_version.sh, then
# passes its outputs on and logs the versionCodes they give.
version_out="$(mktemp)"
trap 'rm -f "$version_out"' EXIT
GITHUB_OUTPUT="$version_out" "$root/tool/ci_version.sh"
cat "$version_out" >>"$out"
build_name="$(sed -n 's/^build_name=//p' "$version_out")"
build_number="$(sed -n 's/^build_number=//p' "$version_out")"

{
  echo "Event:            ${event:-none}"
  echo "Bump:             $bump${explicit_tag:+ (not used: explicit tag)}"
  echo "Latest tag:       ${latest:-not read (explicit tag)}"
  echo "Version from:     $source_desc"
  echo "Release tag:      $RELEASE_TAG"
  echo "Version name:     $build_name"
  echo "build_number:     $build_number (universal APK versionCode)"
  echo "arm64 APK / Play AAB versionCode: $((2000 + build_number)) (2000 + build_number)"
  echo "should_release:   $should_release"
} >&2
echo "::notice title=Version::$RELEASE_TAG ($source_desc); versionCode $build_number, arm64/Play $((2000 + build_number))" >&2
