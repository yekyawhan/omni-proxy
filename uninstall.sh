#!/usr/bin/env bash
# Remove the OmniProxy service and firewall rules. Configuration is preserved unless --purge is supplied.
set -Eeuo pipefail
PURGE=0
[[ "${1:-}" == "--purge" ]] && PURGE=1
[[ "${EUID}" -eq 0 ]] || { echo 'Run as root: sudo bash uninstall.sh [--purge]' >&2; exit 1; }
SERVICE=omni-proxy
CONFIG_DIR=/etc/omni-proxy
UNIT=/etc/systemd/system/${SERVICE}.service

if [[ -f "$CONFIG_DIR/config.json" && -f "$CONFIG_DIR/allowed-sources.txt" ]]; then
  PORT="$(python3 - "$CONFIG_DIR/config.json" <<'PY'
import json,sys
try:
    addr=json.load(open(sys.argv[1], encoding='utf-8'))['services'][0]['addr']
    print(addr.rsplit(':',1)[1].rstrip(']'))
except Exception:
    print('')
PY
)"
  if [[ -n "$PORT" ]] && command -v ufw >/dev/null 2>&1; then
    IFS=',' read -r -a CIDRS < "$CONFIG_DIR/allowed-sources.txt"
    for CIDR in "${CIDRS[@]}"; do
      ufw --force delete allow from "$CIDR" to any port "$PORT" proto tcp >/dev/null 2>&1 || true
    done
  fi
fi

systemctl disable --now "$SERVICE" >/dev/null 2>&1 || true
rm -f "$UNIT" /usr/local/bin/gost
systemctl daemon-reload
if (( PURGE )); then
  rm -rf "$CONFIG_DIR"
  userdel omniproxy >/dev/null 2>&1 || true
  echo 'OmniProxy removed, including credentials and TLS material.'
else
  echo 'OmniProxy service and binary removed. Configuration/TLS material retained in /etc/omni-proxy.'
  echo 'Run with --purge to remove the retained credentials and TLS material.'
fi
