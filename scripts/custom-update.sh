#!/bin/bash
# Merge an upstream macOS release into the current custom branch and build locally.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 ]]; then
  echo "Usage: $0 [upstream-tag]" >&2
  exit 1
fi
branch="$(git branch --show-current)"
if [[ "$branch" != custom/* ]]; then
  echo "Run this script on a custom/* branch." >&2
  exit 1
fi
if [[ -n "$(git status --porcelain)" ]]; then
  echo "Please commit or stash your changes before merging." >&2
  exit 1
fi
git fetch upstream --tags
tag="${1:-}"
if [[ -z "$tag" ]]; then
  # Stable version tags containing the Mac app's plist.
  while IFS= read -r candidate; do
    if git cat-file -e "$candidate:Resources/Info.plist" 2>/dev/null; then
      tag="$candidate"
      break
    fi
  done < <(git tag --list 'v*' --sort=-version:refname | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' || true)
fi
if [[ -z "$tag" ]] || ! git rev-parse --verify "refs/tags/$tag^{commit}" >/dev/null 2>&1; then
  echo "No matching upstream release tag found." >&2
  exit 1
fi
echo "Merging $tag into $(git branch --show-current)"
git merge --no-edit "refs/tags/$tag"
./build.sh
echo "Built build.noindex/DigUp.app. Installation and pushing are manual."
