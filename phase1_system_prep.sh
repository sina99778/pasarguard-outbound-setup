#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  PHASE 1 — System preparation
#    - update + install packages
#    - confirm kernel WireGuard support (+ load on boot)
#    - enable IP forwarding permanently
#    - configure UFW firewall (SSH-safe ordering)
#    - report OS / kernel / disk / RAM
#  Idempotent: safe to re-run.
# ─────────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=lib/common.sh
. "${SCRIPT_DIR}/lib/common.sh"

banner "PHASE 1 — System preparation"
require_root
load_env
require_env PANEL_PORT SSH_PORT

# This phase assumes a Debian/Ubuntu (apt) host.
require_cmd apt-get

PKGS=(curl jq python3 python3-pip wireguard-tools openvpn git unzip ufw ca-certificates openssl iproute2 dnsutils)

info "About to:"
echo "    1. apt-get update && apt-get upgrade -y"
echo "    2. install: ${PKGS[*]}"
echo "    3. load + persist the 'wireguard' kernel module"
echo "    4. enable IPv4/IPv6 forwarding (drop-in: /etc/sysctl.d/99-vpn-panel.conf)"
echo "    5. UFW: allow SSH(${SSH_PORT}/tcp), panel(${PANEL_PORT}/tcp), 51820/udp, 1194/udp, then enable"
confirm "Run phase 1 system preparation now?"

# ── 1 + 2. Packages ────────────────────────────────────────────
log "Updating package lists..."
export DEBIAN_FRONTEND=noninteractive
apt-get update
log "Upgrading installed packages (this can take a while)..."
apt-get upgrade -y
log "Installing required packages..."
apt-get install -y "${PKGS[@]}"

# ── 3. WireGuard kernel module ─────────────────────────────────
log "Checking kernel WireGuard support..."
if modprobe wireguard 2>/dev/null; then
  log "wireguard module loaded OK ($(uname -r))."
  # Persist across reboots.
  echo "wireguard" > /etc/modules-load.d/wireguard.conf
else
  warn "Could not load the 'wireguard' kernel module with modprobe."
  warn "On most modern kernels (>=5.6) WireGuard is built in. Verify with: wg --version"
  if wg --version >/dev/null 2>&1; then
    info "wireguard-tools present ($(wg --version)). Continuing — kernel may have WG built-in."
  else
    die "WireGuard appears unavailable. Stop and check your kernel before continuing."
  fi
fi

# ── 4. IP forwarding (permanent) ───────────────────────────────
# Brief asked for /etc/sysctl.conf; a drop-in is the modern, idempotent equivalent.
SYSCTL_FILE="/etc/sysctl.d/99-vpn-panel.conf"
backup_file "${SYSCTL_FILE}"
cat > "${SYSCTL_FILE}" <<'EOF'
# Enabled by the VPN-panel setup (phase 1). Required so Xray/OpenVPN can route traffic.
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
EOF
sysctl --system >/dev/null
log "IP forwarding enabled: net.ipv4.ip_forward=$(sysctl -n net.ipv4.ip_forward)"

# ── 5. Firewall (UFW) ──────────────────────────────────────────
# IMPORTANT ordering: allow SSH *before* enabling UFW or you can lock yourself out.
log "Configuring UFW firewall..."
ufw allow "${SSH_PORT}/tcp"   comment 'SSH'                 >/dev/null
ufw allow OpenSSH             >/dev/null 2>&1 || true
ufw allow "${PANEL_PORT}/tcp" comment 'PasarGuard panel'    >/dev/null
# NOTE: the next two are only needed if you run WireGuard/OpenVPN *inbounds*.
#       Pure outbound VPN client tunnels do not require open inbound UDP ports.
ufw allow 51820/udp comment 'WireGuard inbound (optional)'  >/dev/null
ufw allow 1194/udp  comment 'OpenVPN inbound (optional)'    >/dev/null

if ufw status | grep -q "Status: active"; then
  log "UFW already active; rules updated."
else
  warn "Enabling UFW now. SSH (${SSH_PORT}/tcp) is allowed above, so your session should survive."
  confirm "Enable the firewall?"
  ufw --force enable
fi
ufw status verbose || true

# ── 6. System report ───────────────────────────────────────────
banner "PHASE 1 COMPLETE — system report"
. /etc/os-release 2>/dev/null || true
echo "  OS:        ${PRETTY_NAME:-unknown}"
echo "  Kernel:    $(uname -r)"
echo "  Arch:      $(uname -m)"
echo "  WireGuard: $(wg --version 2>/dev/null || echo 'tools n/a')"
echo "  Disk (/):  $(df -h / | awk 'NR==2{print $4" free of "$2" ("$5" used)"}')"
echo "  RAM:       $(free -h | awk '/^Mem:/{print $7" available of "$2}')"
echo "  Uptime:    $(uptime -p 2>/dev/null || true)"
hr
log "Phase 1 done. Review the report above."
echo
echo "  Next:  sudo ./phase2_pasarguard_install.sh"
