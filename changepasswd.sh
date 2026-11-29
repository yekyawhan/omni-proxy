#!/usr/bin/env bash
# Rotate the OmniProxy authentication password on Ubuntu/Debian.
set -Eeuo pipefail

CONFIG_FILE="/etc/omni-proxy/config.json"
SERVICE_NAME="omni-proxy"
fail() { printf '\n[ERROR] %s\n' "$*" >&2; exit 1; }
info() { printf '[INFO] %s\n' "$*"; }

[[ "${EUID}" -eq 0 ]] || fail "Run as root: sudo bash changepasswd.sh"
[[ -r /dev/tty && -w /dev/tty ]] || fail "An interactive terminal is required."
command -v python3 >/dev/null 2>&1 || fail "python3 is required."
command -v systemctl >/dev/null 2>&1 || fail "systemd is required."
systemctl cat "$SERVICE_NAME" >/dev/null 2>&1 || fail "Service '$SERVICE_NAME' was not found."
[[ -f "$CONFIG_FILE" ]] || fail "Configuration not found: $CONFIG_FILE"

printf '\n=== OmniProxy | Change proxy password ===\n'
printf 'Proxy username: '
python3 - "$CONFIG_FILE" <<'PY'
import json,sys
try:
    c=json.load(open(sys.argv[1], encoding='utf-8'))
    print(c['services'][0]['handler']['auth']['username'])
except Exception:
    print('(unable to read)')
PY

read -r -s -p "New password (minimum 16 characters): " NEW_PASSWORD </dev/tty
printf '\n' >/dev/tty
read -r -s -p "Confirm new password: " CONFIRM_PASSWORD </dev/tty
printf '\n' >/dev/tty
[[ "$NEW_PASSWORD" == "$CONFIRM_PASSWORD" ]] || fail "Passwords do not match."
[[ "${#NEW_PASSWORD}" -ge 16 ]] || fail "Password must contain at least 16 characters."
[[ "$NEW_PASSWORD" != *$'\n'* && "$NEW_PASSWORD" != *$'\r'* ]] || fail "Password must be a single line."

BACKUP_FILE="${CONFIG_FILE}.bak.$(date -u +%Y%m%dT%H%M%SZ)"
cp -a -- "$CONFIG_FILE" "$BACKUP_FILE"
chmod 0600 "$BACKUP_FILE"

# Pass the secret through stdin (not command-line arguments or shell history).
printf '%s' "$NEW_PASSWORD" | python3 -c '
import json, os, pathlib, sys, tempfile
path = pathlib.Path(sys.argv[1])
password = sys.stdin.read()
data = json.loads(path.read_text(encoding="utf-8"))
auth = data["services"][0]["handler"]["auth"]
if not isinstance(auth, dict) or "username" not in auth:
    raise SystemExit("Invalid OmniProxy auth configuration")
auth["password"] = password
fd, tmp = tempfile.mkstemp(prefix=".config.json.", dir=str(path.parent))
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
        f.write("\\n")
        f.flush()
        os.fsync(f.fileno())
    os.chmod(tmp, 0o640)
    st = path.stat()
    os.chown(tmp, st.st_uid, st.st_gid)
    os.replace(tmp, path)
except Exception:
    try: os.unlink(tmp)
    except FileNotFoundError: pass
    raise
' "$CONFIG_FILE" || { cp -a "$BACKUP_FILE" "$CONFIG_FILE"; fail "Could not update config; original restored."; }

if ! systemctl restart "$SERVICE_NAME" || ! systemctl is-active --quiet "$SERVICE_NAME"; then
  warn_msg="Service restart failed; restoring the previous configuration."
  printf '[ERROR] %s\n' "$warn_msg" >&2
  cp -a -- "$BACKUP_FILE" "$CONFIG_FILE"
  systemctl restart "$SERVICE_NAME" || true
  fail "Password change was rolled back. Inspect: journalctl -u $SERVICE_NAME"
fi

unset NEW_PASSWORD CONFIRM_PASSWORD
info "Password updated and service is active."
info "Backup: $BACKUP_FILE"
printf 'Update the saved credential in OmniRouter / your secret manager.\n'
