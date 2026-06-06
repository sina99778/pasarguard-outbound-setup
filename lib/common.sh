#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  Shared helpers for the VPN-panel setup scripts.
#  This file is SOURCED by phase1..phase5; do not execute it directly.
# ─────────────────────────────────────────────────────────────

# Strict mode for any script that sources this.
set -euo pipefail

# ── Paths ──────────────────────────────────────────────────────
VPN_DIR="/etc/vpn-panel"
BACKUP_DIR="${VPN_DIR}/backups"
GENERATED_DIR="${VPN_DIR}/generated"
REGISTRY="${VPN_DIR}/registry.json"
MANAGER_CONF="${VPN_DIR}/manager.conf"
MANAGER_BIN="/usr/local/bin/vpn-panel-manager"

# Locate the project directory (where .env lives) relative to this library.
LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
PROJECT_DIR="$(dirname "${LIB_DIR}")"
ENV_FILE="${ENV_FILE:-${PROJECT_DIR}/.env}"

# ── Logging ────────────────────────────────────────────────────
log()  { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
info() { printf '\033[1;34m[i]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
err()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; }
die()  { err "$*"; exit 1; }

hr() { printf '%s\n' "────────────────────────────────────────────────────────────"; }

# Print a phase banner.
banner() {
  echo
  hr
  printf '  %s\n' "$*"
  hr
}

# ── Guards ─────────────────────────────────────────────────────
require_root() {
  [ "$(id -u)" -eq 0 ] || die "Must run as root. Re-run with: sudo $0"
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 \
    || die "Required command '$1' not found. Run phase1_system_prep.sh first."
}

# Pause and require an explicit 'yes' before a destructive / next-phase action.
# Honors AUTO_CONFIRM=1 for non-interactive runs.
confirm() {
  local prompt="${1:-Proceed?}"
  if [ "${AUTO_CONFIRM:-0}" = "1" ]; then
    info "AUTO_CONFIRM=1 -> auto-accepting: ${prompt}"
    return 0
  fi
  local reply=""
  printf '\033[1;36m[?]\033[0m %s  type "yes" to continue: ' "${prompt}"
  read -r reply || true
  case "${reply}" in
    yes|YES|y|Y) return 0 ;;
    *) die "Aborted by user (you typed '${reply}'). Nothing further was changed." ;;
  esac
}

# ── Config (.env) ──────────────────────────────────────────────
# Load .env and refuse to run if any {{ placeholder }} remains.
load_env() {
  [ -f "${ENV_FILE}" ] \
    || die ".env not found at ${ENV_FILE} — copy .env.example to .env and fill it in."
  if grep -Eq '\{\{[^}]*\}\}' "${ENV_FILE}"; then
    err "The .env file still has unfilled placeholders:"
    grep -nE '\{\{[^}]*\}\}' "${ENV_FILE}" >&2 || true
    die "Fill in the values above before continuing."
  fi
  # Export every assignment in .env.
  set -a
  # shellcheck disable=SC1090
  . "${ENV_FILE}"
  set +a
}

require_env() {
  local name
  for name in "$@"; do
    local val="${!name:-}"
    [ -n "${val}" ] || die "Required variable '${name}' is empty in ${ENV_FILE}."
  done
}

# ── Filesystem helpers ─────────────────────────────────────────
ensure_dirs() {
  install -d -m 0700 "${VPN_DIR}"
  install -d -m 0700 "${BACKUP_DIR}"
  install -d -m 0700 "${GENERATED_DIR}"
}

# Back up a file (if present) to a timestamped copy before modifying it.
backup_file() {
  local f="$1"
  if [ ! -e "${f}" ]; then
    info "No existing ${f} to back up (first run)."
    return 0
  fi
  ensure_dirs
  local ts base dest
  ts="$(date +%Y%m%d-%H%M%S)"
  base="$(basename "${f}")"
  dest="${BACKUP_DIR}/${base}.${ts}.bak"
  cp -a "${f}" "${dest}"
  log "Backed up ${f} -> ${dest}"
}

# Write a secret to a file with mode 600.
write_secret() {
  local path="$1" content="$2"
  ensure_dirs
  local dir
  dir="$(dirname "${path}")"
  install -d -m 0700 "${dir}"
  umask 077
  printf '%s' "${content}" > "${path}"
  chmod 600 "${path}"
}

# Resolve the manager CLI: prefer an installed copy, else the one in this repo.
manager_cmd() {
  if command -v vpn-panel-manager >/dev/null 2>&1; then
    command -v vpn-panel-manager
  elif [ -x "${PROJECT_DIR}/vpn-panel-manager" ]; then
    printf '%s' "${PROJECT_DIR}/vpn-panel-manager"
  else
    die "vpn-panel-manager not found (expected installed or at ${PROJECT_DIR}/vpn-panel-manager). Run phase2 first."
  fi
}
