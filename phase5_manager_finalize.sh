#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  PHASE 5 — Management helper CLI: finalize & verify
#
#  The vpn-panel-manager CLI is installed in phase 2 (phases 3-4 depend on it).
#  This phase (re)installs the latest copy, ensures the registry exists,
#  verifies panel auth, and prints the command reference.
# ─────────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=lib/common.sh
. "${SCRIPT_DIR}/lib/common.sh"

banner "PHASE 5 — Management CLI finalize"
require_root
require_cmd python3

# (re)install the manager
install -m 0755 "${SCRIPT_DIR}/vpn-panel-manager" "${MANAGER_BIN}"
log "Installed/updated ${MANAGER_BIN}"

ensure_dirs
if [ ! -f "${REGISTRY}" ]; then
  write_secret "${REGISTRY}" '{"version":1,"outbounds":{}}'
  log "Initialized empty registry at ${REGISTRY}."
fi
[ -f "${MANAGER_CONF}" ] || die "manager.conf missing (${MANAGER_CONF}). Run phase 2 first."

banner "Panel connectivity"
"${MANAGER_BIN}" doctor || die "Panel auth/config check failed — see error above."

banner "Configured outbounds"
"${MANAGER_BIN}" list

banner "Live tunnel status"
"${MANAGER_BIN}" status || warn "status probe returned non-zero (tunnels may need a moment)."

banner "PHASE 5 COMPLETE — command reference"
cat <<'EOF'
  vpn-panel-manager list                                  list outbounds (tag/protocol/endpoint)
  vpn-panel-manager status                                probe each tunnel, show exit IPs
  vpn-panel-manager add-nord --location GB                add a NordVPN WireGuard outbound
  vpn-panel-manager add-windscribe-wg --config FILE.conf  add a Windscribe WG outbound
  vpn-panel-manager add-freedom --tag T --inbound-tag I \
        --send-through <ip> --iface <dev>                 bind a freedom outbound to an interface
  vpn-panel-manager remove --tag wg-nord-us               remove an outbound + its routing rule
  vpn-panel-manager reload                                reload xray-core config
  vpn-panel-manager doctor                                check panel auth + API routes

  Registry:   /etc/vpn-panel/registry.json
  Config:     /etc/vpn-panel/manager.conf   (panel URL, creds, API routes)
  Backups:    /etc/vpn-panel/backups/
EOF
hr
log "All phases scaffolded. Your panel + outbounds are managed via vpn-panel-manager."
