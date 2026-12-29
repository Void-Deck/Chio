#!/usr/bin/env bash
# Bootstrap the existing Noble jobs before Python is available.
set -euo pipefail

run_apt() {
  local operation="$1" next="$2" cause=unknown status
  shift 2
  if { timeout --kill-after=10s 300s apt-get "$@"; } >/dev/null 2>&1; then
    return 0
  else
    status=$?
  fi
  case "$status" in
    124) cause=timeout-300s ;;
    125) cause=timeout-tool-failed; next=check-coreutils ;;
    126|127) cause=launch-failed; next=check-apt-and-coreutils ;;
  esac
  printf 'CI setup failed operation=%s exit=%s cause=%s next=%s\n' \
    "$operation" "$status" "$cause" "$next" >&2
  exit "$status"
}

# A transient feed error otherwise permits installation from stale indexes.
run_apt package-index check-configured-feeds update --error-on=any
run_apt package-install check-package-availability install -y --no-install-recommends "$@"
