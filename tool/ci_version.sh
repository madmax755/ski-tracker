#!/usr/bin/env bash
# Works out the version CI builds with and writes it to $GITHUB_OUTPUT (or stdout).
#
#   build_name    X.Y.Z (versionName / CFBundleShortVersionString)
#   build_number  X*10000 + Y*100 + Z (versionCode before Flutter's --split-per-abi offset;
#                 arm64 becomes build_number*1000 + 2)
#   release_tag   vX.Y.Z when this run should publish a GitHub Release, otherwise empty
#
# The version comes from RELEASE_TAG if set (a pushed v* tag or the workflow_dispatch input),
# otherwise from the `version:` line in pubspec.yaml (its +build part is ignored).
set -euo pipefail

tag="${RELEASE_TAG:-}"
if [[ -n "$tag" ]]; then
  version="$tag"
  if [[ ! "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "::error::Release tag '$version' is not of the form vX.Y.Z (e.g. v1.0.2)." >&2
    exit 1
  fi
  version="${version#v}"
else
  version="$(sed -n 's/^version:[[:space:]]*\([0-9]*\.[0-9]*\.[0-9]*\).*/\1/p' pubspec.yaml)"
  if [[ -z "$version" ]]; then
    echo "::error::Could not read X.Y.Z from the version: line in pubspec.yaml." >&2
    exit 1
  fi
fi

IFS=. read -r major minor patch <<<"$version"
# 10# forces base 10 so a leading zero is not read as octal.
major=$((10#$major)); minor=$((10#$minor)); patch=$((10#$patch))
if (( minor > 99 || patch > 99 )); then
  echo "::error::Minor and patch must be 0-99 to keep versionCode increasing (got $version)." >&2
  exit 1
fi
build_name="$major.$minor.$patch"
build_number=$((major * 10000 + minor * 100 + patch))

out="${GITHUB_OUTPUT:-/dev/stdout}"
{
  echo "build_name=$build_name"
  echo "build_number=$build_number"
  echo "release_tag=${tag}"
} >>"$out"
echo "Version $build_name, build number $build_number${tag:+, release $tag}" >&2
