#!/usr/bin/env bash
# Bootstrap the existing Noble jobs before Python is available.
set -euo pipefail

cancel_setup() {
  local signal="$1"
  if [[ -z "$monitor" ]]; then
    # A signal can arrive between starting timeout and assigning $!.
    pending="$signal"
    return
  fi
  trap '' HUP INT TERM
  # GNU timeout forwards TERM to the package group and enforces --kill-after.
  kill -TERM "$monitor" 2>/dev/null || true
  wait "$monitor" 2>/dev/null || true
  stop_package_helpers "$monitor"
  printf 'CI setup failed operation=%s signal=%s cause=cancelled next=check-job-cancellation\n' \
    "$operation" "$signal" >&2
  exit "$((128 + signal))"
}

stop_package_helpers() {
  # GNU timeout leads its own group. It can finish before a helper that
  # ignored TERM, even with --kill-after, once apt-get has exited.
  kill -KILL -- "-$1" 2>/dev/null || true
}

run_apt() {
  local operation="$1" next="$2" cause=unknown status=0 monitor='' pending=''
  shift 2
  trap 'cancel_setup 1' HUP
  trap 'cancel_setup 2' INT
  trap 'cancel_setup 15' TERM
  timeout --kill-after=10s 300s apt-get "$@" >/dev/null 2>&1 &
  monitor=$!
  if [[ -n "$pending" ]]; then
    cancel_setup "$pending"
  fi
  wait "$monitor" 2>/dev/null || status=$?
  stop_package_helpers "$monitor"
  trap - HUP INT TERM
  if [[ "$status" -eq 0 ]]; then
    return 0
  fi
  case "$status" in
    124) cause=timeout-300s ;;
    125) cause=timeout-tool-failed; next=check-coreutils ;;
    126|127) cause=launch-failed; next=check-apt-and-coreutils ;;
    137) cause=timeout-or-sigkill; next=check-job-deadline-and-resources ;;
  esac
  printf 'CI setup failed operation=%s exit=%s cause=%s next=%s\n' \
    "$operation" "$status" "$cause" "$next" >&2
  exit "$status"
}

# A transient feed error otherwise permits installation from stale indexes.
run_apt package-index check-configured-feeds update --error-on=any
run_apt package-install check-package-availability install -y --no-install-recommends "$@"
