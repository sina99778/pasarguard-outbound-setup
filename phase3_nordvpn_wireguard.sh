#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  PHASE 3 — NordVPN multi-location WireGuard outbounds
#
#  Correct method (differs from the original brief):
#    - Fetch the account's NordLynx PRIVATE key once from
#      GET /v1/users/services/credentials   (no key generation/registration).
#    - For each country, pair it with a recommended server's PUBLIC key from
#      /v1/servers/recommendations. Client address is always 10.5.0.2/32.
#  All heavy lifting is done by: vpn-panel-manager add-nord
# ─────────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=lib/common.sh
. "${SCRIPT_DIR}/lib/common.sh"

banner "PHASE 3 — NordVPN WireGuard outbounds"
require_root
load_env
require_env NORDVPN_ACCESS_TOKEN NORD_COUNTRIES
require_cmd curl
require_cmd jq

MANAGER="$(manager_cmd)"
export NORDVPN_ACCESS_TOKEN   # the manager reads this to fetch/cache the NordLynx key

# Verify the panel is reachable and we can authenticate BEFORE making changes.
info "Checking panel connectivity + auth..."
"${MANAGER}" doctor || die "Panel check failed. Fix phase 2 / manager.conf before phase 3."

IFS=',' read -r -a COUNTRIES <<< "${NORD_COUNTRIES}"
echo
info "Will create NordVPN WireGuard outbounds for: ${COUNTRIES[*]}"
echo "    Each adds outbound 'wg-nord-<cc>' and routing rule 'inbound-nord-<cc>' -> that outbound."
confirm "Create ${#COUNTRIES[@]} NordVPN outbound(s) now?"

# Pre-fetch the NordLynx key once (fails loudly if the token is bad).
"${MANAGER}" add-nord --location "${COUNTRIES[0]// /}" --no-reload \
  || die "First NordVPN outbound failed (see error above) — stopping."

for cc in "${COUNTRIES[@]:1}"; do
  cc="${cc// /}"
  [ -n "${cc}" ] || continue
  log "Adding NordVPN outbound for ${cc}..."
  "${MANAGER}" add-nord --location "${cc}" --no-reload \
    || die "Adding NordVPN outbound for ${cc} failed (see error above) — stopping."
done

log "Reloading xray-core once for all new outbounds..."
"${MANAGER}" reload || warn "Reload returned non-zero; check 'vpn-panel-manager doctor'."

banner "PHASE 3 COMPLETE — current outbounds"
"${MANAGER}" list
echo
echo "  Verify exit IPs anytime with:  sudo vpn-panel-manager status"
echo "  Next:  sudo ./phase4_windscribe.sh"
