#!/usr/bin/env bash
# Checks that the tag being released (v1.2.3) matches pubspec.yaml and that its
# commit is on main, then prints the version and build number as job outputs.
set -euo pipefail

tag=${GITHUB_REF_NAME:?}
full=$(sed -n 's/^version: *//p' pubspec.yaml)
version=${full%%+*}
build=${full##*+}

if ! [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $build =~ ^[0-9]+$ ]]; then
  echo "pubspec.yaml has no usable version (expected 1.2.3+4)" >&2
  exit 1
fi
if [ "$tag" != "v$version" ]; then
  echo "Tag $tag does not match pubspec.yaml ($version)" >&2
  exit 1
fi
if ! git merge-base --is-ancestor HEAD origin/main; then
  echo "Tag $tag is not on main" >&2
  exit 1
fi
{
  echo "version=$version"
  echo "build=$build"
} >>"${GITHUB_OUTPUT:-/dev/stdout}"
