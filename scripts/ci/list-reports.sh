#!/usr/bin/env bash
set -euo pipefail

run_id=${1:-${RUN_ID:-}}

if [[ ! "$run_id" =~ ^[0-9]+$ ]]
then
  echo "Expected a numeric workflow run ID" >&2
  exit 1
fi

if [[ -z "${GITHUB_REPOSITORY:-}" ]]
then
  echo "GITHUB_REPOSITORY must be set" >&2
  exit 1
fi

# Only known suites with downloadable reports belong in the reporting matrix.
endpoint="repos/$GITHUB_REPOSITORY/actions/runs/$run_id/artifacts?per_page=100"
suites=$(
  gh api --paginate "$endpoint" | jq -cs '
    [
      .[].artifacts[]
      | select(.expired == false)
      | .name
      | select(startswith("e2e-report-"))
      | ltrimstr("e2e-report-")
      | select(IN("api", "cluster", "web", "k8s"))
    ] | unique
  '
)

printf 'suites=%s\n' "$suites" >> "${GITHUB_OUTPUT:-/dev/stdout}"
