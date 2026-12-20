#!/usr/bin/env bash
set -euo pipefail

before=${1:-${BEFORE:-}}
after=${2:-${GITHUB_SHA:-HEAD}}

is_site_only() {
  if [[ ! "$before" =~ ^[0-9a-f]{40}$ ]]
  then
    return 1
  fi

  # GitHub sends an all-zero SHA when a branch is created.
  if [[ "$before" =~ ^0+$ ]]
  then
    return 1
  fi

  if [[ "$after" != HEAD && ! "$after" =~ ^[0-9a-f]{40}$ ]]
  then
    return 1
  fi

  # A shallow checkout can lack the base of a multi-commit push.
  if ! git cat-file -e "$before^{commit}" 2>/dev/null
  then
    if ! git fetch --no-tags --depth=1 origin "$before"
    then
      return 1
    fi
  fi

  # Count both sides of moves across the site boundary.
  git diff --quiet --no-renames "$before" "$after" -- . \
    ':(top,exclude)website/**' \
    ':(top,exclude)docs/slides/**'
}

# Any unavailable history or diff error leaves application checks enabled.
site_only=false
if is_site_only
then
  site_only=true
fi

printf 'site-only=%s\n' "$site_only" >> "${GITHUB_OUTPUT:-/dev/stdout}"
