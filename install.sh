#!/usr/bin/env bash
# OmniProxy installer for Ubuntu/Debian Linux. Installs GOST with auth + UFW rules.
set -Eeuo pipefail

readonly APP_NAME="OmniProxy"
readonly SERVICE_NAME="omni-proxy"
readonly APP_USER="omniproxy"
readonly GOST_VERSION="3.3.3"
readonly CHECKSUMS_SHA256="a702a17e5fad408cea238db930f2973ca5ffb34bda982425aeb924ae4e12433a"
readonly GOST_RELEASE="https://github.com/go-gost/gost/releases/download/v${GOST_VERSION}"
readonly CONFIG_DIR="/etc/omni-proxy"
readonly CONFIG_FILE="${CONFIG_DIR}/config.json"
readonly BIN_FILE="/usr/local/bin/gost"
readonly UNIT_FILE="/etc/systemd/system/${SERVICE_NAME}.service"

fail() { printf '\n[ERROR] %s\n' "$*" >&2; exit 1; }
info() { printf '[INFO] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }

[[ "${EUID}" -eq 0 ]] || fail "Run as root: curl ... | sudo bash"
[[ -r /dev/tty && -w /dev/tty ]] || fail "An interactive terminal is required. Do not run this installer in a non-interactive pipeline."
command -v systemctl >/dev/null 2>&1 || fail "systemd is required."
command -v python3 >/dev/null 2>&1 || fail "python3 is required for CIDR validation. Install python3 and rerun."
[[ -r /etc/os-release ]] || fail "Cannot identify Linux distribution."
# shellcheck disable=SC1091
. /etc/os-release
case "${ID:-}" in ubuntu|debian) ;; *) fail "Supported Linux distributions: Ubuntu and Debian. Detected: ${PRETTY_NAME:-unknown}" ;; esac

prompt_value() {
  local variable="$1" label="$2" default_value="${3:-}" value
  if [[ -n "$default_value" ]]; then
    printf '%s [%s]: ' "$label" "$default_value" >/dev/tty
  else
    printf '%s: ' "$label" >/dev/tty
  fi
  IFS= read -r value </dev/tty || fail "Unable to read input."
  printf -v "$variable" '%s' "${value:-$default_value}"
}

prompt_secret() {
  local variable="$1" label="$2" value
  printf '%s (press Enter to generate a strong random password): ' "$label" >/dev/tty
  IFS= read -r -s value </dev/tty || fail "Unable to read password."
  printf '\n' >/dev/tty
  printf -v "$variable" '%s' "$value"
}

printf '\n=== OmniProxy | Cloud proxy setup for OmniRouter ===\n'
printf 'GOST version: %s\n\n' "$GOST_VERSION"

prompt_value PROXY_NAME 'Proxy display name' 'omni-cloud-proxy'
prompt_value PROXY_TYPE 'Proxy type (http / https / socks5)' 'http'
PROXY_TYPE="${PROXY_TYPE,,}"
case "$PROXY_TYPE" in http|https|socks5) ;; *) fail "Proxy type must be http, https, or socks5." ;; esac

prompt_value IP_FAMILY 'IP family (auto / ipv4 / ipv6)' 'auto'
IP_FAMILY="${IP_FAMILY,,}"
case "$IP_FAMILY" in auto|ipv4|ipv6) ;; *) fail "IP family must be auto, ipv4, or ipv6." ;; esac

prompt_value PORT 'TCP listening port (1-65535)' '8080'
[[ "$PORT" =~ ^[0-9]{1,5}$ ]] && (( PORT >= 1 && PORT <= 65535 )) || fail "Invalid TCP port: $PORT"

PUBLIC_IP=""
if command -v curl >/dev/null 2>&1; then
  case "$IP_FAMILY" in
    ipv6) PUBLIC_IP="$(curl -6fsS --max-time 3 https://api64.ipify.org 2>/dev/null || true)" ;;
    *) PUBLIC_IP="$(curl -4fsS --max-time 3 https://api.ipify.org 2>/dev/null || true)" ;;
  esac
fi
prompt_value PUBLIC_HOST 'Public host/IP for the OmniRouter Host field' "${PUBLIC_IP:-<enter-public-ip-or-dns>}"
[[ -n "$PUBLIC_HOST" && "$PUBLIC_HOST" != '<enter-public-ip-or-dns>' && "$PUBLIC_HOST" != *[[:space:]]* ]] || fail "Enter a valid public IP address or DNS name."

prompt_value PROXY_USER 'Proxy username (letters, digits, dot, underscore, hyphen)' 'omni'
[[ "$PROXY_USER" =~ ^[A-Za-z0-9._-]{3,64}$ ]] || fail "Username must be 3-64 characters: letters, digits, dot, underscore, hyphen only."
prompt_secret PROXY_PASSWORD 'Proxy password'
prompt_value ALLOWED_CIDRS 'Allowed client source CIDRs (comma-separated; e.g. 203.0.113.10/32)' ''
[[ -n "$ALLOWED_CIDRS" ]] || fail "A source CIDR allowlist is mandatory. Use 0.0.0.0/0 only if you intentionally allow all IPv4 sources."
prompt_value REGION 'Region label (optional)' ''
prompt_value NOTES 'Notes (optional)' ''

TLS_CERT_SOURCE=""
TLS_KEY_SOURCE=""
if [[ "$PROXY_TYPE" == https ]]; then
  prompt_value TLS_CERT_SOURCE 'Full-chain TLS certificate path' ''
  prompt_value TLS_KEY_SOURCE 'TLS private key path' ''
  [[ -f "$TLS_CERT_SOURCE" && -f "$TLS_KEY_SOURCE" ]] || fail "HTTPS requires existing certificate and private-key files. Use a valid certificate for the Host DNS name."
fi

# Normalize and validate all CIDRs before making system changes.
NORMALIZED_CIDRS="$(CIDR_INPUT="$ALLOWED_CIDRS" IP_FAMILY="$IP_FAMILY" python3 - <<'PY'
import ipaddress, os, sys
items = [x.strip() for x in os.environ['CIDR_INPUT'].split(',') if x.strip()]
if not items:
    raise SystemExit('No source CIDRs supplied')
networks = []
for item in items:
    try:
        net = ipaddress.ip_network(item, strict=False)
    except ValueError:
        raise SystemExit(f'Invalid CIDR/IP: {item}')
    family = os.environ['IP_FAMILY']
    if family == 'ipv4' and net.version != 4:
        raise SystemExit(f'{item} is IPv6 but IP family is ipv4')
    if family == 'ipv6' and net.version != 6:
        raise SystemExit(f'{item} is IPv4 but IP family is ipv6')
    if str(net) not in networks:
        networks.append(str(net))
print(','.join(networks))
PY
)" || fail "Source CIDR validation failed."

# Port check is deliberately performed before package installation or file changes.
if command -v ss >/dev/null 2>&1; then
  if [[ -n "$(ss -H -ltn "sport = :${PORT}" 2>/dev/null || true)" ]]; then
    printf '\nPort %s is already listening:\n' "$PORT" >&2
    ss -ltnp "sport = :${PORT}" >&2 || true
    fail "Port collision detected. Choose another port and rerun. Nothing has been installed."
  fi
else
  python3 - "$PORT" "$IP_FAMILY" <<'PY' || fail "Port $PORT is already occupied or cannot be bound. Nothing has been installed."
import socket, sys
port, family = int(sys.argv[1]), sys.argv[2]
for af, addr in ([(socket.AF_INET, '0.0.0.0')] if family == 'ipv4' else
                 ([(socket.AF_INET6, '::')] if family == 'ipv6' else
                  [(socket.AF_INET, '0.0.0.0'), (socket.AF_INET6, '::')])):
    s = socket.socket(af, socket.SOCK_STREAM)
    try:
        if af == socket.AF_INET6:
            s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
        s.bind((addr, port))
    except OSError as e:
        print(f'{addr}:{port}: {e}', file=sys.stderr)
        raise SystemExit(1)
    finally:
        s.close()
PY
fi

printf '\nThe installer will now make these changes:\n'
printf '  Type: %s | Bind family: %s | TCP port: %s\n' "$PROXY_TYPE" "$IP_FAMILY" "$PORT"
printf '  Allowed sources: %s\n' "$NORMALIZED_CIDRS"
printf '  Install GOST %s, create a systemd service, and add UFW allow rules.\n' "$GOST_VERSION"
printf '  Existing SSH/UFW defaults will NOT be changed, and UFW will NOT be enabled automatically.\n\n'
printf 'Continue? [y/N]: ' >/dev/tty
IFS= read -r CONFIRM </dev/tty || fail "Unable to read confirmation."
[[ "$CONFIRM" =~ ^[Yy]$ ]] || { info "Cancelled. No changes made."; exit 0; }

# Pick the official upstream binary for supported architectures.
case "$(uname -m)" in
  x86_64|amd64) ASSET="gost_${GOST_VERSION}_linux_amd64.tar.gz" ;;
  aarch64|arm64) ASSET="gost_${GOST_VERSION}_linux_arm64.tar.gz" ;;
  *) fail "Unsupported architecture: $(uname -m). Supported: x86_64 and aarch64." ;;
esac

command -v apt-get >/dev/null 2>&1 || fail "apt-get is required on Ubuntu/Debian."
info "Installing required packages..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y --no-install-recommends ca-certificates curl tar python3 ufw

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT
info "Downloading GOST ${GOST_VERSION} (${ASSET})..."
curl -fLsS --retry 3 --connect-timeout 15 "${GOST_RELEASE}/checksums.txt" -o "${TMP_DIR}/checksums.txt"
ACTUAL_CHECKSUMS_SHA="$(sha256sum "${TMP_DIR}/checksums.txt" | awk '{print $1}')"
[[ "$ACTUAL_CHECKSUMS_SHA" == "$CHECKSUMS_SHA256" ]] || fail "Upstream checksums.txt SHA-256 did not match the pinned value."
curl -fLsS --retry 3 --connect-timeout 15 "${GOST_RELEASE}/${ASSET}" -o "${TMP_DIR}/${ASSET}"
EXPECTED_SHA="$(awk -v name="$ASSET" '$2 == name || $2 == "*" name {print $1; exit}' "${TMP_DIR}/checksums.txt")"
[[ "$EXPECTED_SHA" =~ ^[a-fA-F0-9]{64}$ ]] || fail "Could not find the expected SHA-256 for ${ASSET}."
printf '%s  %s\n' "$EXPECTED_SHA" "${TMP_DIR}/${ASSET}" | sha256sum -c -
tar -xzf "${TMP_DIR}/${ASSET}" -C "$TMP_DIR"
GOST_SOURCE="$(find "$TMP_DIR" -maxdepth 3 -type f -name gost -print -quit)"
[[ -n "$GOST_SOURCE" ]] || fail "The GOST archive did not contain the expected binary."
install -o root -g root -m 0755 "$GOST_SOURCE" "$BIN_FILE"
"$BIN_FILE" -V

if ! id "$APP_USER" >/dev/null 2>&1; then
  useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin "$APP_USER"
fi
install -d -o root -g "$APP_USER" -m 0750 "$CONFIG_DIR"
if [[ "$PROXY_TYPE" == https ]]; then
  install -d -o root -g "$APP_USER" -m 0750 "${CONFIG_DIR}/tls"
  install -o root -g "$APP_USER" -m 0640 "$TLS_CERT_SOURCE" "${CONFIG_DIR}/tls/fullchain.pem"
  install -o root -g "$APP_USER" -m 0640 "$TLS_KEY_SOURCE" "${CONFIG_DIR}/tls/privkey.pem"
fi

if [[ -z "$PROXY_PASSWORD" ]]; then PROXY_PASSWORD="$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')"; fi
case "$IP_FAMILY" in
  auto) BIND_ADDR=":${PORT}" ;;
  ipv4) BIND_ADDR="0.0.0.0:${PORT}" ;;
  ipv6) BIND_ADDR="[::]:${PORT}" ;;
esac
if [[ "$PROXY_TYPE" == socks5 ]]; then HANDLER_TYPE=socks5; else HANDLER_TYPE=http; fi
if [[ "$PROXY_TYPE" == https ]]; then LISTENER_TYPE=tls; else LISTENER_TYPE=tcp; fi
export CONFIG_FILE BIND_ADDR HANDLER_TYPE LISTENER_TYPE PROXY_USER PROXY_PASSWORD PROXY_TYPE
python3 - <<'PY'
import json, os
listener = {'type': os.environ['LISTENER_TYPE']}
if os.environ['PROXY_TYPE'] == 'https':
    listener['tls'] = {
        'certFile': '/etc/omni-proxy/tls/fullchain.pem',
        'keyFile': '/etc/omni-proxy/tls/privkey.pem',
    }
config = {
    'services': [{
        'name': 'omni-proxy',
        'addr': os.environ['BIND_ADDR'],
        'handler': {
            'type': os.environ['HANDLER_TYPE'],
            'auth': {
                'username': os.environ['PROXY_USER'],
                'password': os.environ['PROXY_PASSWORD'],
            },
        },
        'listener': listener,
    }]
}
with open(os.environ['CONFIG_FILE'], 'w', encoding='utf-8') as f:
    json.dump(config, f, indent=2)
    f.write('\n')
PY
chown root:"$APP_USER" "$CONFIG_FILE"
chmod 0640 "$CONFIG_FILE"

# Add UFW rules only for the explicit source allowlist. Do not enable UFW automatically.
if [[ "$NORMALIZED_CIDRS" == *:* ]] && grep -Eq '^[[:space:]]*IPV6=no' /etc/default/ufw 2>/dev/null; then
  fail "IPv6 CIDRs were supplied, but UFW has IPV6=no. Set IPV6=yes in /etc/default/ufw, review the rules, and rerun."
fi
IFS=',' read -r -a CIDR_ARRAY <<< "$NORMALIZED_CIDRS"
for CIDR in "${CIDR_ARRAY[@]}"; do
  ufw allow from "$CIDR" to any port "$PORT" proto tcp comment 'OmniProxy' >/dev/null
done
printf '%s\n' "$NORMALIZED_CIDRS" > "${CONFIG_DIR}/allowed-sources.txt"
chown root:"$APP_USER" "${CONFIG_DIR}/allowed-sources.txt"
chmod 0640 "${CONFIG_DIR}/allowed-sources.txt"

cat > "$UNIT_FILE" <<UNIT
[Unit]
Description=OmniProxy authenticated cloud proxy (GOST ${GOST_VERSION})
Documentation=https://github.com/yekyawhan/omni-proxy
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=${APP_USER}
Group=${APP_USER}
ExecStart=${BIN_FILE} -C ${CONFIG_FILE}
Restart=on-failure
RestartSec=5s
LimitNOFILE=65535
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_BIND_SERVICE
NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectSystem=strict
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
LockPersonality=true
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6

[Install]
WantedBy=multi-user.target
UNIT
chmod 0644 "$UNIT_FILE"
systemctl daemon-reload
systemctl enable --now "$SERVICE_NAME"
sleep 2
if ! systemctl is-active --quiet "$SERVICE_NAME"; then
  journalctl -u "$SERVICE_NAME" -n 60 --no-pager >&2 || true
  fail "OmniProxy did not become active. Review: journalctl -u ${SERVICE_NAME} -e"
fi

UFW_STATUS="$(ufw status 2>/dev/null | head -n1 || true)"
printf '\n=== OmniProxy installation complete ===\n'
printf 'Service:      systemctl status %s\n' "$SERVICE_NAME"
printf 'Logs:         journalctl -u %s -f\n' "$SERVICE_NAME"
printf 'Name:         %s\n' "$PROXY_NAME"
printf 'Proxy type:   %s\n' "${PROXY_TYPE^^}"
printf 'Host:         %s\n' "$PUBLIC_HOST"
printf 'Port:         %s\n' "$PORT"
printf 'Username:     %s\n' "$PROXY_USER"
printf 'Password:     %s\n' "$PROXY_PASSWORD"
printf 'Allowed from: %s\n' "$NORMALIZED_CIDRS"
printf 'Region:       %s\n' "${REGION:-not set}"
printf 'Notes:        %s\n' "${NOTES:-not set}"
case "$PROXY_TYPE" in
  http) printf 'OmniRouter URI: http://%s:%s\n' "$PUBLIC_HOST" "$PORT" ;;
  https) printf 'OmniRouter URI: https://%s:%s\n' "$PUBLIC_HOST" "$PORT" ;;
  socks5) printf 'OmniRouter URI: socks5://%s:%s\n' "$PUBLIC_HOST" "$PORT" ;;
esac
printf '\nUFW: %s\n' "${UFW_STATUS:-status unavailable}"
if [[ "$UFW_STATUS" != *active* ]]; then
  warn "UFW is not active. Rules were added, but they are not enforced until UFW is enabled. Enable it only after confirming SSH is allowed."
fi
warn "Also allow TCP/${PORT} from the same source CIDRs in your cloud provider security group/firewall."
if [[ "$PROXY_TYPE" == http || "$PROXY_TYPE" == socks5 ]]; then
  warn "${PROXY_TYPE^^} transport is not TLS-encrypted. Use HTTPS for internet-facing deployments whenever possible."
fi
printf '\nCopy the credentials into OmniRouter and store the password securely.\n'
