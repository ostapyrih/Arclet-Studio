#!/bin/bash
# Publish the signed files in a folder to the release of this commit's tag. Every system
# runs this by itself when it is built, so any of them may come first or a day later.
set -euo pipefail
tag=$1 folder=$2; shift 2   # the rest goes to gh release create
repo="repos/$GITHUB_REPOSITORY"
target() {  # the commit of the tag, through annotated tags
  local ref; ref=$(gh api "$repo/git/ref/tags/$tag" --jq '.object|.type+" "+.sha' 2>/dev/null) || return 1
  while [[ $ref == tag\ * ]]; do ref=$(gh api "$repo/git/tags/${ref#* }" --jq '.object|.type+" "+.sha'); done
  echo "${ref#* }"
}
target >/dev/null || gh api -X POST "$repo/git/refs" -f "ref=refs/tags/$tag" -f "sha=$GITHUB_SHA" >/dev/null || sleep 5
test "$(target)" = "$GITHUB_SHA" || { echo "$tag points to a different commit"; exit 1; }
gh release view "$tag" -R "$GITHUB_REPOSITORY" >/dev/null 2>&1 ||
  gh release create "$tag" --verify-tag -R "$GITHUB_REPOSITORY" "$@" || sleep 5
# The updater offers a release once it sees the signature, so that goes last. Files
# with a signature never change; an upload that broke off before it may be repeated.
sig=$(basename "$folder"/*.sig)
if gh release view "$tag" -R "$GITHUB_REPOSITORY" --json assets -q '.assets[].name' | grep -qxF "$sig"; then
  echo "$sig is already published"; exit 1
fi
mapfile -t files < <(find "$folder" -maxdepth 1 -type f ! -name '*.sig')
for try in 1 2 3; do  # a large upload may break off
  gh release upload "$tag" "${files[@]}" --clobber -R "$GITHUB_REPOSITORY" && break
  [ "$try" -lt 3 ] || exit 1
  sleep 10
done
gh release upload "$tag" "$folder/$sig" -R "$GITHUB_REPOSITORY"
