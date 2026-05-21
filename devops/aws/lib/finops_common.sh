#!/usr/bin/env sh
# Shared FinOps helpers (dry-run / confirm). Sourced by finops-cleanup.sh and prune scripts.

finops_dry_run_enabled() {
  case "${dry_run:-${FINOPS_DRY_RUN:-true}}" in
    1|true|yes|on|TRUE|YES|ON) return 0 ;;
    *) return 1 ;;
  esac
}

finops_confirm_ok() {
  case "${confirm:-${FINOPS_CONFIRM:-}}" in
    yes|YES|true|1) return 0 ;;
    *) return 1 ;;
  esac
}

finops_mode_label() {
  if finops_dry_run_enabled; then
    printf '%s' 'dry-run'
  elif finops_confirm_ok; then
    printf '%s' 'apply'
  else
    printf '%s' 'preview-only'
  fi
}

# Run a destructive command, or print what would run.
finops_exec() {
  if finops_dry_run_enabled; then
    echo "[dry-run] $*"
    return 0
  fi
  if ! finops_confirm_ok; then
    echo "[preview] $*  (set confirm=yes dry_run=false to apply)"
    return 0
  fi
  echo "[exec] $*"
  "$@"
}

# ISO-8601 UTC timestamp N days ago (GNU date or BSD date).
finops_cutoff_iso() {
  _days="${1:?days required}"
  if date -u -d "@0" +%Y >/dev/null 2>&1; then
    date -u -d "-${_days} days" +%Y-%m-%dT%H:%M:%SZ
  else
    date -u -v-"${_days}"d +%Y-%m-%dT%H:%M:%SZ
  fi
}
