#!/usr/bin/env bash
set -Eeuo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo ./manage.sh"; exit 1; }
D=/etc/omni-proxy; C=$D/config.json; A=$D/allowed-sources.txt; S=omni-proxy
[[ -f "$C" ]] || { echo "Missing $C"; exit 1; }
p(){ python3 -c "import json,re; a=json.load(open('$C'))['services'][0]['addr']; print(re.search(r':(\d+)$',a).group(1))"; }
pause(){ read -r -p "Press Enter..." _; }
restart(){ systemctl restart "$S" && sleep 2 && systemctl is-active --quiet "$S"; }
backup(){ mkdir -p "$D/backups"; local f="$D/backups/omni-proxy-$(date +%Y%m%d-%H%M%S).tar.gz"; tar -czf "$f" -C "$D" config.json $( [[ -f "$A" ]] && echo allowed-sources.txt ) $( [[ -d "$D/tls" ]] && echo tls ); chmod 600 "$f"; echo "$f"; }
status(){ systemctl --no-pager status "$S" || true; ss -ltnp "sport = :$(p)" || true; python3 - "$C" "$A" <<'PY'
import json,sys
s=json.load(open(sys.argv[1]))['services'][0]
print('Address:',s['addr']); print('Username:',s['handler']['auth']['username'])
try: print('Allowed:',open(sys.argv[2]).read())
except OSError: print('Allowed: not recorded')
PY
ufw status verbose 2>/dev/null || true; }
password(){ bash "$(dirname "$0")/changepasswd.sh"; }
username(){
 read -r -p "New username: " u
 [[ "$u" =~ ^[A-Za-z0-9._-]{3,64}$ ]] || { echo "Invalid username"; return; }
 cp -a "$C" "$C.bak"
 python3 - "$C" "$u" <<'PY'
import json,sys
p,u=sys.argv[1:]; d=json.load(open(p)); d['services'][0]['handler']['auth']['username']=u
json.dump(d,open(p,'w'),indent=2)
PY
 if restart; then echo "Username updated"; else cp -a "$C.bak" "$C"; systemctl restart "$S" || true; echo "Rolled back"; fi
}
portchange(){
 old=$(p); read -r -p "New port 1-65535: " n
 [[ "$n" =~ ^[0-9]{1,5}$ ]] && ((n>0 && n<65536)) || { echo "Invalid port"; return; }
 [[ -z "$(ss -H -ltn "sport = :$n")" ]] || { echo "Port occupied"; return; }
 cp -a "$C" "$C.bak"; oldsrc=$(cat "$A" 2>/dev/null || true)
 python3 - "$C" "$n" <<'PY'
import json,re,sys
p,n=sys.argv[1:]; d=json.load(open(p)); s=d['services'][0]; s['addr']=re.sub(r':\d+$',':'+n,s['addr']); json.dump(d,open(p,'w'),indent=2)
PY
 if restart; then
  while read -r c; do [[ -n "$c" ]] && ufw --force delete allow from "$c" to any port "$old" proto tcp >/dev/null 2>&1 || true; done <<< "$oldsrc"
  while read -r c; do [[ -n "$c" ]] && ufw allow from "$c" to any port "$n" proto tcp comment OmniProxy >/dev/null; done <<< "$oldsrc"
  echo "Port changed. Update cloud firewall and OmniRouter."
 else cp -a "$C.bak" "$C"; systemctl restart "$S" || true; echo "Rolled back"; fi
}
allowchange(){
 old=$(cat "$A" 2>/dev/null || true); read -r -p "Allowed CIDRs (comma separated): " raw
 new=$(CIDRS="$raw" python3 - <<'PY'
import ipaddress,os
out=[]
for x in os.environ['CIDRS'].split(','):
 x=x.strip()
 if x:
  n=str(ipaddress.ip_network(x,strict=False))
  if n not in out: out.append(n)
if not out: raise SystemExit('At least one CIDR required')
print('\n'.join(out))
PY
) || { echo "Invalid CIDR"; return; }
cp -a "$A" "$A.bak" 2>/dev/null || true; printf '%s\n' "$new" > "$A"; chmod 640 "$A"
port=$(p)
while read -r c; do [[ -n "$c" ]] && ufw --force delete allow from "$c" to any port "$port" proto tcp >/dev/null 2>&1 || true; done <<< "$old"
while read -r c; do [[ -n "$c" ]] && ufw allow from "$c" to any port "$port" proto tcp comment OmniProxy >/dev/null; done <<< "$new"
if restart; then echo "Allowlist updated. Update cloud firewall."; else cp -a "$A.bak" "$A" 2>/dev/null || true; echo "Restart failed; restore allowlist if required."; fi
}
logs(){ journalctl -u "$S" -n 100 --no-pager; read -r -p "Follow live logs? [y/N] " a; [[ "$a" =~ ^[Yy]$ ]] && journalctl -u "$S" -f; }
connectivity(){ systemctl is-active "$S"; python3 - "$(p)" <<'PY'
import socket,sys
for h in ('127.0.0.1','::1'):
 try:
  s=socket.create_connection((h,int(sys.argv[1])),3); s.close(); print('PASS local TCP',h); break
 except OSError as e: print(h,e)
PY
echo "Also test from an allowlisted remote client."; }
restore(){
 read -r -p "Backup .tar.gz path: " f; [[ -f "$f" ]] || { echo "Not found"; return; }
 tar -tzf "$f" | grep -Ev '^(config\.json|allowed-sources\.txt|tls/?|tls/(fullchain\.pem|privkey\.pem))$' | grep -q . && { echo "Unexpected archive entries"; return; }
 t=$(mktemp -d); tar -xzf "$f" -C "$t"
 python3 - "$t/config.json" <<'PY' || { rm -rf "$t"; echo "Invalid config"; return; }
import json,sys
d=json.load(open(sys.argv[1])); assert d['services'][0]['handler']
PY
 backup >/dev/null; cp -a "$t/config.json" "$C"; [[ -f "$t/allowed-sources.txt" ]] && cp -a "$t/allowed-sources.txt" "$A"; [[ -d "$t/tls" ]] && { rm -rf "$D/tls"; cp -a "$t/tls" "$D/tls"; }
rm -rf "$t"; restart && echo "Restored" || echo "Restore applied but service restart failed; inspect logs."
}
update(){
 arch=$(uname -m); case "$arch" in x86_64) a=amd64;; aarch64) a=arm64;; *) echo "Unsupported architecture"; return;; esac
 v=3.3.3; sum=a702a17e5fad408cea238db930f2973ca5ffb34bda982425aeb924ae4e12433a; base=https://github.com/go-gost/gost/releases/download/v$v; f=gost_${v}_linux_${a}.tar.gz; t=$(mktemp -d)
 curl -fsSL "$base/checksums.txt" -o "$t/checksums" || { rm -rf "$t"; return; }
 [[ "$(sha256sum "$t/checksums" | awk '{print $1}')" == "$sum" ]] || { rm -rf "$t"; echo "Manifest verification failed"; return; }
 curl -fsSL "$base/$f" -o "$t/$f" || { rm -rf "$t"; return; }
 expected=$(awk -v n="$f" '$2==n || $2=="*"n {print $1;exit}' "$t/checksums")
 echo "$expected  $t/$f" | sha256sum -c - || { rm -rf "$t"; return; }
 tar -xzf "$t/$f" -C "$t"; src=$(find "$t" -name gost -type f | head -1); cp -a "$BIN" "$BIN.bak" 2>/dev/null || true; install -m 755 "$src" "$BIN"
 if restart; then echo "Pinned GOST v$v installed"; else cp -a "$BIN.bak" "$BIN"; systemctl restart "$S" || true; echo "Rolled back"; fi
 rm -rf "$t"
}
uninstall(){
 read -r -p "Type UNINSTALL: " c; [[ "$c" == UNINSTALL ]] || return
 read -r -p "Purge credentials/config/TLS? [y/N] " q
 if [[ "$q" =~ ^[Yy]$ ]]; then bash "$(dirname "$0")/uninstall.sh" --purge; else bash "$(dirname "$0")/uninstall.sh"; fi
 exit 0
}
while true; do
 clear 2>/dev/null || true
 cat <<'MENU'
OmniProxy Management
===========================

1. Show Status
2. Change Password
3. Change Username
4. Change Listening Port
5. Update Allowed IP/CIDR
6. Restart Proxy
7. View Logs
8. Test Connectivity
9. Backup Configuration
10. Restore Configuration
11. Update GOST
12. Uninstall
0. Exit
MENU
 read -r -p "Select an option: " x
 case "$x" in
  1) status; pause;; 2) password; pause;; 3) username; pause;; 4) portchange; pause;;
  5) allowchange; pause;; 6) restart && echo "Restarted" || echo "Restart failed"; pause;;
  7) logs; pause;; 8) connectivity; pause;; 9) echo "Backup: $(backup)"; pause;;
  10) restore; pause;; 11) update; pause;; 12) uninstall;; 0) exit 0;;
  *) echo "Invalid option"; pause;;
 esac
done
