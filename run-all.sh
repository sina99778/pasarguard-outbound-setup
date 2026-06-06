#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  run-all.sh — run phases 1..5 in order, with a confirmation gate
#  at each phase boundary (in addition to each phase's own internal
#  prompts before destructive steps).
#
#  Stops immediately if any phase fails (no silent continue).
#  Set AUTO_CONFIRM=1 to skip the interactive gates (CI / unattended):
#      sudo AUTO_CONFIRM=1 ./run-all.sh
# ─────────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=lib/common.sh
. "${SCRIPT_DIR}/lib/common.sh"

banner "VPN PANEL — FULL SETUP (phases 1 → 5)"
require_root
# Pre-flight: refuse to start if .env is missing or still has placeholders.
load_env
log "Config OK: ${ENV_FILE}"

PHASES=(
  "phase1_system_prep.sh"
  "phase2_pasarguard_install.sh"
  "phase3_nordvpn_wireguard.sh"
  "phase4_windscribe.sh"
  "phase5_manager_finalize.sh"
)
TOTAL=${#PHASES[@]}

idx=0
for p in "${PHASES[@]}"; do
  idx=$((idx + 1))
  banner "==> PHASE ${idx}/${TOTAL}: ${p}"
  [ -x "${SCRIPT_DIR}/${p}" ] || die "Missing/!executable: ${SCRIPT_DIR}/${p} (run: chmod +x *.sh)"
  # set -e (from common.sh) means a failing phase aborts the whole run.
  "${SCRIPT_DIR}/${p}"
  log "PHASE ${idx}/${TOTAL} (${p}) finished successfully."
  if [ "${idx}" -lt "${TOTAL}" ]; then
    confirm "Phase ${idx} complete. Proceed to phase $((idx + 1))?"
  fi
done

banner "ALL ${TOTAL} PHASES COMPLETE"
"${MANAGER_BIN}" list 2>/dev/null || true
echo
echo "  Manage with:  sudo vpn-panel-manager status   |   sudo vpn-panel-manager --help"
