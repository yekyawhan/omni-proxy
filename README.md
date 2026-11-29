# OmniProxy

<p align="center">
  <img src="docs/assets/omni-proxy-banner.jpg" alt="OmniProxy cloud proxy security banner" width="100%" />
</p>

<p align="center">
  <strong>Cross-platform authenticated cloud proxy provisioning for OmniRouter.</strong><br />
  Linux · Windows · HTTP · HTTPS · SOCKS5 · UFW · Windows Firewall
</p>

OmniProxy provisions a small, dedicated proxy endpoint on a cloud VM so that it can be registered in the **OmniRouter → Create Proxy** form. It uses the upstream [GOST v3](https://github.com/go-gost/gost) proxy engine and installs a persistent service on Linux or a startup task on Windows.

The installer is interactive: choose the protocol, address family and listening port; provide the client source CIDRs; and review the firewall changes before installation. It checks the port for an existing listener **before installing packages or changing the host**.

> **Security:** OmniProxy does not create anonymous proxies. A username and password are always configured. Use a narrow source-IP allowlist and restrict the same port in the cloud provider firewall. For an Internet-facing proxy, prefer HTTPS with a trusted certificate. HTTP and SOCKS5 modes do not encrypt the proxy transport.

## Features

- Ubuntu/Debian Linux and 64-bit Windows support.
- HTTP, HTTPS (HTTP proxy over TLS), and SOCKS5 proxy listeners.
- User/password authentication; a strong random password is generated when the password prompt is left empty.
- Manual TCP port selection from 1–65535 (Linux service receives only `CAP_NET_BIND_SERVICE` for ports below 1024).
- `auto`, `ipv4`, or `ipv6` listener binding.
- Port-collision detection before installation.
- UFW allow rules on Linux and Windows Defender Firewall rules on Windows.
- Explicit source CIDR allowlist; no implicit `0.0.0.0/0` default.
- Pinned GOST release and SHA-256 verification of the checksum manifest and downloaded platform archive.
- Linux `systemd` service with restart-on-failure.
- Windows Task Scheduler startup task running as `SYSTEM` (GOST is launched by a wrapper; it is not registered as a native Windows SCM service).
- Secure configuration permissions and uninstall scripts.

## Repository layout

```text
omni-proxy/
├── install.sh                 # Ubuntu/Debian interactive installer
├── install.ps1                # Windows PowerShell 5.1+ installer
├── uninstall.sh               # Linux removal; --purge removes credentials/config
├── uninstall.ps1              # Windows removal; -Purge removes credentials/config
├── changepasswd.sh            # Linux proxy password rotation
├── changepasswd.ps1           # Windows proxy password rotation
├── SECURITY.md
├── LICENSE
├── README.md
├── docs/
│   └── assets/omni-proxy-banner.jpg
└── .github/workflows/ci.yml   # Syntax checks
```

## Supported platforms

| Platform | Supported target | Runtime supervision |
|---|---|---|
| Linux | Ubuntu/Debian, `x86_64` or `aarch64`, systemd | `omni-proxy.service` |
| Windows | 64-bit Windows Server / Windows 10 or later | Scheduled Task `OmniProxy`, runs at startup as `SYSTEM` |

The Linux installer uses `apt-get` and UFW. Other Linux distributions are not currently supported by the installer.

## Quick install

### Linux — public repository

Run from an interactive SSH terminal. `sudo` is required. The script reads answers from `/dev/tty`, so the pipe does not consume the prompts.

```bash
curl -fsSL https://raw.githubusercontent.com/yekyawhan/omni-proxy/git-home/install.sh | sudo bash
```

### Linux — private repository

Authenticate GitHub CLI first with `gh auth login`, then run:

```bash
gh api repos/yekyawhan/omni-proxy/contents/install.sh -H 'Accept: application/vnd.github.raw' | sudo bash
```

### Windows — public repository

Open **PowerShell as Administrator** in an interactive console:

```powershell
iwr https://raw.githubusercontent.com/yekyawhan/omni-proxy/git-home/install.ps1 -UseBasicParsing | iex
```

### Windows — private repository

Authenticate GitHub CLI first (`gh auth login`), then run from elevated PowerShell:

```powershell
gh api repos/yekyawhan/omni-proxy/contents/install.ps1 -H 'Accept: application/vnd.github.raw' | powershell.exe -NoProfile -ExecutionPolicy Bypass -Command -
```

For a high-assurance production deployment, review the installer from the repository before executing it. The Linux installer verifies the GOST release artifacts; the install script itself is fetched from your repository.

## Installer prompts

Both installers ask for equivalent settings:

| Prompt | Purpose | Example |
|---|---|---|
| Proxy display name | Label for the OmniRouter record; not the daemon service name | `omni-sg-proxy-01` |
| Proxy type | `http`, `https`, or `socks5` | `https` |
| IP family | Listener binding selection | `auto`, `ipv4`, `ipv6` |
| TCP port | Port for OmniRouter to connect to | `18080` |
| Public host/IP | Value to enter in OmniRouter's Host field | `proxy.example.com` |
| Proxy username | Authentication username | `omni` |
| Proxy password | Enter one or press Enter to generate a random 48-hex-character password | Generated automatically |
| Allowed client source CIDRs | Client source IPs allowed through the host firewall | `198.51.100.20/32,2001:db8:1234::/48` |
| Region | Label for the OmniRouter record | `Singapore` |
| Notes | Free-form record notes | `Cloud VM / provider name` |
| TLS certificate/key | Required for HTTPS mode | Full-chain PEM and matching private key |

`Public host/IP` is prefilled from an external IP check when possible. Replace it with a DNS name or public address reachable from OmniRouter when needed. The detected address may not be the address used by your cloud provider's inbound NAT or floating-IP configuration.

### Protocol selection

| OmniRouter Type | GOST listener | Notes |
|---|---|---|
| HTTP | HTTP handler over TCP | Credentials and proxy traffic are not protected by TLS. Use only with a trusted network or strict source allowlist. |
| HTTPS | HTTP handler over TLS | Requires a trusted certificate and private key matching the Host DNS name. This is the recommended Internet-facing option. |
| SOCKS5 | SOCKS5 handler over TCP | SOCKS5 username/password authentication is enabled. This installer does not enable SOCKS5 UDP or TLS wrapping. |

The installer does not silently generate a self-signed HTTPS certificate. A self-signed certificate is likely to fail verification in clients. Supply a valid certificate (for example, an ACME/Let's Encrypt full-chain certificate) and its matching private key.

## Firewall and port safety

1. The installer validates the chosen port and checks for an existing TCP listener before downloading GOST, installing packages, or modifying firewall rules.
2. If the port is already in use, the installer displays the listener details and exits. Choose another port and rerun it.
3. The installer requires one or more source IP/CIDR entries. Use the actual **OmniRouter egress/source IP**, not automatically the IP of your laptop. When the source is not known, identify it from your network/provider logs before opening access broadly.
4. Linux: UFW allow rules are created for each provided CIDR and the selected TCP port. **UFW is not enabled automatically** because enabling it on a remote VM without an SSH allow rule can lock out the administrator. If UFW is inactive, add an SSH allow rule for your management IP, review `ufw status numbered`, then enable UFW deliberately.
5. Windows: a Windows Defender Firewall inbound rule is created with the selected TCP port and supplied remote addresses.
6. Add an equivalent inbound rule to the cloud provider's Security Group / Network Security Group / cloud firewall. Host firewall rules do not override the cloud perimeter firewall.

Examples of source CIDRs:

```text
198.51.100.27/32       # One IPv4 source
198.51.100.0/24        # One IPv4 subnet
2001:db8:1234::5/128   # One IPv6 source
2001:db8:1234::/48     # One IPv6 subnet
0.0.0.0/0              # All IPv4 sources — avoid unless intentionally required
::/0                   # All IPv6 sources — avoid unless intentionally required
```

The example IP ranges above are documentation-only ranges; replace them with real source addresses.

## HTTPS certificate preparation

For HTTPS mode, have these two files ready on the VM before running the installer:

- Full-chain certificate PEM file (`fullchain.pem` or equivalent).
- Matching unencrypted PEM private key (`privkey.pem` or equivalent).

The certificate must be valid for the DNS name entered in OmniRouter's Host field and trusted by the client. The installer copies the files into its protected application directory and applies restrictive permissions/ACLs. Do not paste the private key into the terminal or commit it to this repository.

Example with Certbot on Ubuntu (obtain the certificate before installing OmniProxy):

```bash
sudo certbot certonly --standalone -d proxy.example.com
```

Certificate renewal and reload automation are not currently configured by OmniProxy. After renewal, restart the proxy to load the renewed certificate:

```bash
sudo systemctl restart omni-proxy
```

## OmniRouter field mapping

After installation, create a proxy record in OmniRouter and copy the values printed at the end of the installer:

| OmniRouter field | Value |
|---|---|
| Name | Proxy display name entered during setup |
| Type | Same protocol selected during setup (`HTTP`, `HTTPS`, or `SOCKS5`) |
| IP family | Same IP family selected during setup |
| Host | Public host/IP shown by the installer |
| Port | TCP port entered during setup |
| Username | Proxy username |
| Password | Proxy password printed once at completion |
| Region | Region label entered during setup |
| Status | `Active` |
| Notes | Notes entered during setup |

The Host field must contain only the host or IP, not a URL scheme. The port is separate. Do not include `http://`, `https://`, or `socks5://` in the Host field.

## Service management

### Linux

```bash
sudo systemctl status omni-proxy
sudo systemctl restart omni-proxy
sudo systemctl stop omni-proxy
sudo systemctl start omni-proxy
sudo journalctl -u omni-proxy -f
sudo ss -ltnp
sudo ufw status numbered
```

Configuration and credentials are stored at `/etc/omni-proxy/config.json` with root/service-group permissions. TLS material is stored under `/etc/omni-proxy/tls/`.

### Windows

Run PowerShell as Administrator:

```powershell
Get-ScheduledTask -TaskName OmniProxy
Get-ScheduledTaskInfo -TaskName OmniProxy
Start-ScheduledTask -TaskName OmniProxy
Stop-ScheduledTask -TaskName OmniProxy
Get-NetTCPConnection -State Listen
Get-NetFirewallRule -DisplayName 'OmniProxy TCP *'
Get-Content "$env:ProgramData\OmniProxy\omni-proxy.stdout.log" -Tail 100
Get-Content "$env:ProgramData\OmniProxy\omni-proxy.stderr.log" -Tail 100
```

Configuration is stored under `%ProgramData%\OmniProxy\`. The executable is stored under `%ProgramFiles%\OmniProxy\`.

## Connectivity tests

Run tests from a client that is included in the source CIDR allowlist.

HTTP proxy:

```bash
curl -v -x "http://USERNAME:PASSWORD@HOST:PORT" https://api.ipify.org
```

HTTPS proxy (with a publicly trusted certificate):

```bash
curl -v -x "https://USERNAME:PASSWORD@HOST:PORT" https://api.ipify.org
```

SOCKS5 proxy:

```bash
curl -v --socks5-hostname "USERNAME:PASSWORD@HOST:PORT" https://api.ipify.org
```

Avoid putting production passwords directly into shell history. Use a temporary test credential or a secure secret manager when testing manually.

## Interactive management console

OmniProxy includes a cross-platform management menu. Run it from a local clone of the repository so the menu can call the password-rotation and uninstall scripts beside it.

### Linux — Ubuntu/Debian

```bash
git clone -b git-home https://github.com/yekyawhan/omni-proxy.git
cd omni-proxy
sudo bash manage.sh
```

### Windows — PowerShell 5.1+

Open PowerShell as Administrator:

```powershell
git clone -b git-home https://github.com/yekyawhan/omni-proxy.git
Set-Location .\omni-proxy
.\manage.ps1
```

The menu provides:

| Option | Function |
|---|---|
| Show Status | Service/task state, listener, username, allowlist and firewall summary |
| Change Password | Calls the existing hidden-input password rotation script |
| Change Username | Updates GOST authentication and restarts the proxy |
| Change Listening Port | Updates the GOST listener and host firewall rule |
| Update Allowed IP/CIDR | Validates and applies the source allowlist |
| Restart Proxy | Restarts the Linux systemd service or Windows Scheduled Task |
| View Logs | Shows recent logs and optionally follows live output |
| Test Connectivity | Checks the local TCP listener; remote testing is still required |
| Backup Configuration | Creates a timestamped archive including config, allowlist and TLS material |
| Restore Configuration | Validates and restores a backup, then restarts the proxy |
| Update GOST | Reinstalls the repository-pinned GOST release after checksum verification |
| Uninstall | Calls the platform uninstall script; asks separately before purging credentials/TLS |

Backups are stored in `/etc/omni-proxy/backups/` on Linux and `%ProgramData%\OmniProxy\backups\` on Windows. Protect these archives as secrets because they contain proxy credentials and may contain TLS private keys.

**Important:** The Update GOST menu item currently reinstalls the pinned release **v3.3.3**; it does not discover or automatically install a newer upstream release. Update the pinned version and checksum-manifest hash in both management scripts and installers only after verifying the official GOST release assets. After changing a port or source CIDR, also update the cloud provider firewall and the corresponding OmniRouter record where applicable. The connectivity test is a local listener check, not an end-to-end external test.

## Change proxy password

Use these commands whenever you need to rotate the proxy authentication password. Run them in an interactive terminal on the proxy host; administrator/root privileges are required. The scripts prompt for the new password without displaying it, require confirmation and a minimum length of 16 characters, create a timestamped configuration backup, update the GOST authentication config, and restart the proxy. If the restart/listener check fails, the previous configuration is restored.

### Linux — Ubuntu/Debian

```bash
curl -fsSL https://raw.githubusercontent.com/yekyawhan/omni-proxy/git-home/changepasswd.sh | sudo bash
```

### Windows — PowerShell 5.1+

Open PowerShell as Administrator:

```powershell
iwr https://raw.githubusercontent.com/yekyawhan/omni-proxy/git-home/changepasswd.ps1 -UseBasicParsing | iex
```

The backup is stored beside the configuration file:

- Linux: `/etc/omni-proxy/config.json.bak.TIMESTAMP`
- Windows: `%ProgramData%\OmniProxy\config.json.bak.TIMESTAMP`

After a successful change, update the password in the OmniRouter proxy record and your password manager/secret store. The scripts do not modify the firewall, username, listener port, protocol, or TLS certificates. They do not change the cloud provider firewall.

For higher-assurance use, inspect the script in this repository before executing it rather than piping remote content directly into a shell.

## Uninstall

Linux — remove the service/binary and firewall rules, but retain the configuration and TLS material:

```bash
curl -fsSL https://raw.githubusercontent.com/yekyawhan/omni-proxy/git-home/uninstall.sh | sudo bash
```

Linux — purge configuration, credentials, TLS material, and the service account too:

```bash
curl -fsSL https://raw.githubusercontent.com/yekyawhan/omni-proxy/git-home/uninstall.sh | sudo bash -s -- --purge
```

Windows — remove task/firewall rule and preserve configuration:

```powershell
& .\uninstall.ps1
```

Windows — also purge the data/configuration directory:

```powershell
& .\uninstall.ps1 -Purge
```

For a private repository, retrieve the uninstall script through `gh api` in the same way as the installer, or clone the repo first.

## Repository branch

The repository is `yekyawhan/omni-proxy` and its current default branch is `git-home`. The public one-line install and uninstall commands in this README use that branch.

Do not store GitHub tokens, generated proxy configuration, passwords, or TLS private keys in this repository.

## Versioning and updates

- Proxy engine: GOST `v3.3.3` (stable release pinned in this repository).
- The installer pins the checksum-manifest SHA-256 and validates the selected OS/architecture archive against that manifest.
- To upgrade GOST, update `GOST_VERSION` and `CHECKSUMS_SHA256` in both installers after verifying the corresponding official release assets. Then run CI and test on clean Linux and Windows VMs before publishing.
- This repository does not automatically update the running GOST binary.

## Troubleshooting

**Port is already listening**

```bash
sudo ss -ltnp 'sport = :PORT'
```

Choose a free port, then rerun the installer. It intentionally does not stop or replace another process.

**Service fails on Linux**

```bash
sudo systemctl status omni-proxy --no-pager
sudo journalctl -u omni-proxy -n 100 --no-pager
sudo /usr/local/bin/gost -V
```

**UFW rule exists but connection times out**

```bash
sudo ufw status verbose
sudo ss -ltnp 'sport = :PORT'
```

Also verify the cloud provider firewall, route table, public IP, and source CIDR. A UFW rule does not open the cloud security group.

**HTTPS certificate error**

Confirm that the certificate SAN contains the Host DNS name, the full certificate chain is supplied, the private key matches the certificate, and the client trusts the issuing CA. Do not disable certificate validation as a workaround.

**Windows task is registered but proxy is not listening**

```powershell
Get-ScheduledTaskInfo -TaskName OmniProxy
Get-Content "$env:ProgramData\OmniProxy\omni-proxy.stdout.log" -Tail 100
Get-Content "$env:ProgramData\OmniProxy\omni-proxy.stderr.log" -Tail 100
```

Check the Windows Firewall remote-address filter and the cloud Security Group rule.

## Upstream references

- [GOST releases](https://github.com/go-gost/gost/releases)
- [GOST quick start](https://v3.gost.run/en/getting-started/quick-start/)
- [GOST configuration format](https://v3.gost.run/en/reference/configuration/file/)
- [GOST authentication](https://v3.gost.run/en/concepts/auth/)
- [GOST HTTPS proxy](https://v3.gost.run/en/tutorials/protocols/http/)
