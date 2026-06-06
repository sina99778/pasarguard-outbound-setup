#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  PHASE 2 — PasarGuard panel install & configuration
#    - install PasarGuard via its official script (Docker Compose)
#    - set panel port + TLS in /opt/pasarguard/.env
#    - enable on boot, restart, create the sudo admin
#    - install the vpn-panel-manager CLI + write manager.conf
#    - verify the panel is up; print panel + xray-core versions
# ─────────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=lib/common.sh
. "${SCRIPT_DIR}/lib/common.sh"

PG_DIR="/opt/pasarguard"
PG_ENV="${PG_DIR}/.env"

banner "PHASE 2 — PasarGuard panel installation"
require_root
load_env
require_env DOMAIN_OR_IP PANEL_PORT PANEL_ADMIN_USER PANEL_ADMIN_PASS PG_DATABASE PANEL_TLS
require_cmd curl
require_cmd openssl

# Replace/append `KEY = value` in a python-dotenv style env file.
set_env_kv() {
  local file="$1" key="$2" value="$3"
  touch "${file}"
  sed -i -E "/^[[:space:]]*#?[[:space:]]*${key}[[:space:]]*=.*/d" "${file}"
  printf '%s = %s\n' "${key}" "${value}" >> "${file}"
}

# ── 1. Install PasarGuard ──────────────────────────────────────
if [ -d "${PG_DIR}" ] && [ -f "${PG_ENV}" ]; then
  warn "PasarGuard already installed at ${PG_DIR}. Skipping fresh install."
  info "To update later: sudo bash /tmp/pg.sh update   (or: pasarguard update)"
else
  DB_FLAG=()
  if [ "${PG_DATABASE}" != "sqlite" ]; then
    DB_FLAG=(--database "${PG_DATABASE}")
  fi
  info "Installing PasarGuard (database: ${PG_DATABASE})."
  info "Installer source: https://github.com/PasarGuard/scripts/raw/main/pasarguard.sh"
  confirm "Download and run the official PasarGuard installer now?"
  curl -fsSL https://github.com/PasarGuard/scripts/raw/main/pasarguard.sh -o /tmp/pg.sh \
    || die "Failed to download the PasarGuard installer."
  bash /tmp/pg.sh install "${DB_FLAG[@]}" \
    || die "PasarGuard installer failed. Read the output above and resolve before retrying."
  [ -f "${PG_ENV}" ] || die "Install finished but ${PG_ENV} is missing — installer layout changed; stop and inspect ${PG_DIR}."
fi

require_cmd docker

# ── 2. Configure /opt/pasarguard/.env ──────────────────────────
banner "Configuring panel: port ${PANEL_PORT}, TLS '${PANEL_TLS}'"
backup_file "${PG_ENV}"

set_env_kv "${PG_ENV}" "UVICORN_HOST" '"0.0.0.0"'
set_env_kv "${PG_ENV}" "UVICORN_PORT" "${PANEL_PORT}"
set_env_kv "${PG_ENV}" "DASHBOARD_PATH" '"/dashboard/"'
# Keep Swagger (/docs) enabled so API routes can be verified by the manager.
set_env_kv "${PG_ENV}" "DOCS" "True"

case "${PANEL_TLS}" in
  auto-selfsigned)
    install -d -m 0755 "$(dirname "${PANEL_TLS_CERT}")"
    if [[ "${DOMAIN_OR_IP}" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
      SAN="IP:${DOMAIN_OR_IP}"
    else
      SAN="DNS:${DOMAIN_OR_IP}"
    fi
    log "Generating self-signed certificate (CN=${DOMAIN_OR_IP}, SAN=${SAN})..."
    openssl req -x509 -nodes -newkey rsa:2048 \
      -keyout "${PANEL_TLS_KEY}" -out "${PANEL_TLS_CERT}" \
      -days 825 -subj "/CN=${DOMAIN_OR_IP}" -addext "subjectAltName=${SAN}" \
      || die "openssl certificate generation failed."
    chmod 644 "${PANEL_TLS_CERT}"; chmod 600 "${PANEL_TLS_KEY}"
    set_env_kv "${PG_ENV}" "UVICORN_SSL_CERTFILE" "\"${PANEL_TLS_CERT}\""
    set_env_kv "${PG_ENV}" "UVICORN_SSL_KEYFILE"  "\"${PANEL_TLS_KEY}\""
    PANEL_SCHEME="https"; VERIFY_TLS="false"
    ;;
  provided)
    [ -f "${PANEL_TLS_CERT}" ] && [ -f "${PANEL_TLS_KEY}" ] \
      || die "PANEL_TLS=provided but cert/key not found at ${PANEL_TLS_CERT} / ${PANEL_TLS_KEY}."
    set_env_kv "${PG_ENV}" "UVICORN_SSL_CERTFILE" "\"${PANEL_TLS_CERT}\""
    set_env_kv "${PG_ENV}" "UVICORN_SSL_KEYFILE"  "\"${PANEL_TLS_KEY}\""
    PANEL_SCHEME="https"; VERIFY_TLS="true"
    ;;
  none)
    warn "PANEL_TLS=none -> the panel will serve plain HTTP. Only do this behind a trusted tunnel."
    sed -i -E '/^[[:space:]]*#?[[:space:]]*UVICORN_SSL_(CERTFILE|KEYFILE)[[:space:]]*=.*/d' "${PG_ENV}"
    PANEL_SCHEME="http"; VERIFY_TLS="false"
    ;;
  *)
    die "Unknown PANEL_TLS='${PANEL_TLS}' (use auto-selfsigned | provided | none)."
    ;;
esac

# ── 3. Enable on boot + restart ────────────────────────────────
systemctl enable docker >/dev/null 2>&1 || true   # compose uses restart:always; docker must come up on boot
log "Restarting PasarGuard to apply config..."
if command -v pasarguard >/dev/null 2>&1; then
  pasarguard restart -n 2>/dev/null || pasarguard restart || die "pasarguard restart failed."
else
  ( cd "${PG_DIR}" && docker compose down && docker compose up -d ) || die "docker compose restart failed."
fi

# ── 4. Create the sudo admin (password fed via stdin, never argv) ──
banner "Creating panel admin '${PANEL_ADMIN_USER}'"
ADMIN_OK=0
if command -v pasarguard >/dev/null 2>&1; then
  if printf '%s\n%s\n' "${PANEL_ADMIN_PASS}" "${PANEL_ADMIN_PASS}" \
       | pasarguard cli admins --create "${PANEL_ADMIN_USER}" --sudo 2>/dev/null; then
    ADMIN_OK=1
  fi
fi
if [ "${ADMIN_OK}" -ne 1 ]; then
  warn "Could not create the admin non-interactively (CLI prompts may differ in your version)."
  warn "Create it manually, then continue:"
  echo  "    sudo pasarguard cli admins --create ${PANEL_ADMIN_USER} --sudo"
else
  log "Admin '${PANEL_ADMIN_USER}' created (sudo)."
fi

# ── 5. Install the manager CLI + write its config ──────────────
banner "Installing vpn-panel-manager"
install -m 0755 "${SCRIPT_DIR}/vpn-panel-manager" "${MANAGER_BIN}"
log "Installed ${MANAGER_BIN}"

ensure_dirs
PANEL_BASE_URL="${PANEL_SCHEME}://127.0.0.1:${PANEL_PORT}"
PANEL_PUBLIC_URL="${PANEL_SCHEME}://${DOMAIN_OR_IP}:${PANEL_PORT}"
backup_file "${MANAGER_CONF}"
write_secret "${MANAGER_CONF}" "$(cat <<EOF
# vpn-panel-manager configuration — mode 600, written by phase2.
# Secrets live here, never on a command line.
PANEL_BASE_URL=${PANEL_BASE_URL}
PANEL_PUBLIC_URL=${PANEL_PUBLIC_URL}
PANEL_ADMIN_USER=${PANEL_ADMIN_USER}
PANEL_ADMIN_PASS=${PANEL_ADMIN_PASS}
PANEL_VERIFY_TLS=${VERIFY_TLS}

# API routes — Marzban-compatible defaults. If auth or config calls fail,
# open ${PANEL_PUBLIC_URL}/docs (Swagger) and correct these paths.
API_TOKEN_PATH=/api/admin/token
API_CORE_CONFIG_PATH=/api/core/config
API_CORE_RESTART_PATH=/api/core/restart

# NordVPN token is read from the environment / .env at add-nord time, not stored here.
EOF
)"
log "Wrote ${MANAGER_CONF} (mode 600)."

if [ ! -f "${REGISTRY}" ]; then
  write_secret "${REGISTRY}" '{"version":1,"outbounds":{}}'
  log "Initialized empty registry at ${REGISTRY}."
fi

# ── 6. Verify + versions ───────────────────────────────────────
banner "Verifying panel"
sleep 3
CURL_TLS=()
[ "${VERIFY_TLS}" = "false" ] && CURL_TLS=(-k)
CODE="$(curl "${CURL_TLS[@]}" -sS -o /dev/null -w '%{http_code}' --max-time 10 "${PANEL_BASE_URL}/" 2>/dev/null || echo 000)"
if [ "${CODE}" = "000" ]; then
  warn "Panel did not answer on ${PANEL_BASE_URL} yet. Check: pasarguard logs   /   docker ps"
else
  log "Panel responding on ${PANEL_BASE_URL} (HTTP ${CODE})."
fi

PANEL_VER="$(pasarguard --version 2>/dev/null || pasarguard version 2>/dev/null || echo 'unknown')"
PG_CONTAINER="$(docker ps --format '{{.Names}}' 2>/dev/null | grep -i pasarguard | head -n1 || true)"
XRAY_VER="unknown"
if [ -n "${PG_CONTAINER}" ]; then
  XRAY_VER="$(docker exec "${PG_CONTAINER}" xray version 2>/dev/null | head -n1 || echo 'unknown')"
fi

banner "PHASE 2 COMPLETE"
echo "  Panel URL:    ${PANEL_PUBLIC_URL}/dashboard/"
echo "  Admin user:   ${PANEL_ADMIN_USER}"
echo "  Admin pass:   (as set in .env)"
echo "  Panel ver:    ${PANEL_VER}"
echo "  Xray-core:    ${XRAY_VER}"
echo "  Manager:      ${MANAGER_BIN}  (config: ${MANAGER_CONF})"
[ "${PANEL_TLS}" = "auto-selfsigned" ] && echo "  TLS:          self-signed — your browser will warn; that's expected for an IP."
hr
echo
echo "  Sanity-check the manager can authenticate before phase 3:"
echo "      sudo vpn-panel-manager doctor"
echo
echo "  Next:  sudo ./phase3_nordvpn_wireguard.sh"
