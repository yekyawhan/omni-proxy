# OmniProxy

<p align="center">
  <img src="docs/assets/omni-proxy-banner.jpg" alt="OmniProxy — secure proxy infrastructure" width="100%" />
</p>

<p align="center">
  <strong>Secure, authenticated proxy provisioning for OmniRouter.</strong>
  <br />
  Linux · Windows · HTTP · HTTPS · SOCKS5 · GOST
</p>

<p align="center">
  <a href="https://github.com/yekyawhan/omni-proxy/actions"><img src="https://github.com/yekyawhan/omni-proxy/actions/workflows/ci.yml/badge.svg?branch=git-home" alt="CI status" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/yekyawhan/omni-proxy" alt="License" /></a>
  <a href="https://github.com/yekyawhan/omni-proxy"><img src="https://img.shields.io/badge/platform-Linux%20%7C%20Windows-blue" alt="Platforms" /></a>
  <a href="https://github.com/go-gost/gost"><img src="https://img.shields.io/badge/engine-GOST%20v3.3.3-0f766e" alt="GOST version" /></a>
</p>

OmniProxy deploys a dedicated, authenticated proxy endpoint on a Linux or Windows host and prepares it for registration in **OmniRouter → Create Proxy**. It uses [GOST v3](https://github.com/go-gost/gost) as the proxy engine and configures persistent service supervision, host firewall rules, and an explicit client source-IP allowlist.

The interactive installers guide you through protocol, address family, listening port, authentication, and allowed source CIDRs. A management console is also provided for routine administration after installation.

> [!IMPORTANT]
> OmniProxy is not an anonymous or open-proxy deployment tool. Authentication is mandatory. Restrict access to known source IPs, and apply the same restriction at your cloud provider firewall or security group. For Internet-facing deployments, use HTTPS with a trusted certificate. Plain HTTP and standard SOCKS5 mode do not encrypt the proxy transport.

## Contents

- [Highlights](#highlights)
- [Architecture and supported platforms](#architecture-and-supported-platforms)
- [Requirements](#requirements)
- [Installation](#installation)
- [Configuration](#configuration)
- [Firewall and network security](#firewall-and-network-security)
- [HTTPS certificate setup](#https-certificate-setup)
- [Register in OmniRouter](#register-in-omnirouter)
- [Management console](#management-console)
- [Manual service operations](#manual-service-operations)
- [Connectivity tests](#connectivity-tests)
- [Password rotation](#password-rotation)
- [Upgrade policy](#upgrade-policy)
- [Uninstallation](#uninstallation)
- [Troubleshooting](#troubleshooting)
- [Repository layout](#repository-layout)
- [Security](#security)
- [References](#references)

## Highlights

- **Cross-platform:** Ubuntu/Debian Linux and 64-bit Windows.
- **Three proxy modes:** HTTP, HTTPS (HTTP proxy over TLS), and SOCKS5.
- **Mandatory authentication:** username/password authentication; an automatically generated strong password is available when the password prompt is left blank.
- **Explicit source allowlisting:** requires one or more IPv4/IPv6 addresses or CIDRs; does not default to unrestricted access.
- **Firewall integration:** UFW rules on Linux and Windows Defender Firewall rules on Windows.
- **Port collision protection:** checks for an existing listener before installing packages or changing firewall configuration.
- **Pinned proxy engine:** installs GOST v3.3.3 and verifies downloaded release artifacts using SHA-256 checks.
- **Persistent execution:** systemd service on Linux and a Task Scheduler startup task on Windows.
- **Administration tools:** password rotation, configuration backup/restore, listener and service checks, and other management operations.
- **Removal controls:** standard uninstall preserves configuration; purge mode removes credentials and configuration as well.

## Architecture and supported platforms

| Platform | Supported target | Runtime supervision | Application data |
|---|---|---|---|
| Linux | Ubuntu/Debian, x86_64 or aarch64, systemd | `omni-proxy.service` | `/etc/omni-proxy/` |
| Windows | 64-bit Windows Server / Windows 10 or later | Scheduled Task `OmniProxy`, running as SYSTEM | `%ProgramData%\OmniProxy\` |

The Linux installer uses `apt-get` and UFW. Other Linux distributions are not currently supported by the installer.

On Windows, GOST is launched by a wrapper through Task Scheduler. It is not installed as a native Windows Service Control Manager service.

## Requirements

**Linux**
- Ubuntu or Debian on x86_64 or aarch64.
- systemd and an interactive SSH/local terminal.
- Root or sudo access.
- UFW available. The installer creates rules but does not automatically enable an inactive UFW firewall.

**Windows**
- 64-bit Windows Server or Windows 10 and later.
- Windows PowerShell 5.1 or later.
- An interactive PowerShell console opened as Administrator.

**Network**
- A public IP address or DNS name reachable by OmniRouter.
- The OmniRouter egress/source IP address or CIDR ranges.
- An inbound TCP rule in the cloud firewall/security group for the selected port and approved sources.

## Installation

Run the installer in an interactive terminal. Review the script and repository contents before executing them on production systems.

### Linux — Ubuntu/Debian

**Option A: clone the repository (recommended for review and ongoing management)**

```bash
git clone -b git-home https://github.com/yekyawhan/omni-proxy.git
cd omni-proxy
sudo bash install.sh
```

**Option B: run the public installer directly**

```bash
curl -fsSL https://raw.githubusercontent.com/yekyawhan/omni-proxy/git-home/install.sh | sudo bash
```

**Private repository**

Authenticate GitHub CLI first using `gh auth login`, then:

```bash
gh api repos/yekyawhan/omni-proxy/contents/install.sh \
  -H 'Accept: application/vnd.github.raw' | sudo bash
```

### Windows — PowerShell

Open PowerShell as Administrator.

**Option A: clone the repository (recommended)**

```powershell
git clone -b git-home https://github.com/yekyawhan/omni-proxy.git
Set-Location .\omni-proxy
.\install.ps1
```

**Option B: run the public installer directly**

```powershell
iwr https://raw.githubusercontent.com/yekyawhan/omni-proxy/git-home/install.ps1 -UseBasicParsing | iex
```

**Private repository**

Authenticate GitHub CLI first using `gh auth login`, then run in elevated PowerShell:

```powershell
gh api repos/yekyawhan/omni-proxy/contents/install.ps1 `
  -H 'Accept: application/vnd.github.raw' |
  powershell.exe -NoProfile -ExecutionPolicy Bypass -Command -
```

> [!TIP]
> Cloning the repository is recommended. It makes the management and uninstall scripts available locally and allows you to inspect the exact version of every script before running it.

## Configuration

The installers prompt for the following settings:

| Setting | Description | Example |
|---|---|---|
| Proxy display name | Label for the OmniRouter record; not the OS service name | `omni-sg-proxy-01` |
| Proxy type | `http`, `https`, or `socks5` | `https` |
| IP family | Listener binding mode | `auto`, `ipv4`, `ipv6` |
| TCP port | Proxy listening port | `18080` |
| Public host/IP | Address to enter in the OmniRouter Host field | `proxy.example.com` |
| Username | Proxy authentication username | `omni` |
| Password | Set a password or press Enter to generate one | Generated automatically |
| Allowed source CIDRs | Client source addresses permitted by the host firewall | `198.51.100.20/32` |
| Region | Region label for the OmniRouter record | `Singapore` |
| Notes | Optional deployment notes | `Cloud VM / provider` |
| TLS certificate/key | Required for HTTPS mode | Full-chain PEM and matching private key |

The public host/IP may be prefilled using an external IP lookup. Verify that it is the address reachable from OmniRouter, particularly when using NAT, a floating IP, or a cloud load balancer.

### Proxy modes

| Mode | Listener | Transport security |
|---|---|---|
| HTTP | HTTP proxy over TCP | No TLS encryption. Use only across a trusted network or with a strict source allowlist. |
| HTTPS | HTTP proxy over TLS | Encrypts proxy credentials and traffic in transit. Requires a trusted certificate and matching private key. |
| SOCKS5 | SOCKS5 over TCP | Username/password authentication is enabled. This configuration does not enable SOCKS5 UDP or TLS wrapping. |

For HTTPS, the certificate must be trusted by the client and valid for the DNS name entered in the OmniRouter Host field. OmniProxy does not silently create a self-signed certificate.

## Firewall and network security

1. **Use the correct source address.** Allow the actual OmniRouter egress/source IP, not automatically the IP address of your workstation.
2. **Keep the allowlist narrow.** Prefer individual addresses (`/32` for IPv4 and `/128` for IPv6) or the smallest required subnet.
3. **Protect SSH before enabling UFW.** On Linux, OmniProxy adds proxy allow rules but does not enable an inactive UFW firewall. Before enabling UFW remotely, add an SSH allow rule for your management source and review `sudo ufw status numbered`.
4. **Apply cloud firewall rules.** Add an inbound TCP rule for the selected proxy port and the same approved source CIDRs to the cloud Security Group, Network Security Group, or provider firewall.
5. **Avoid unrestricted exposure.** Do not use `0.0.0.0/0` or `::/0` unless unrestricted source access is an explicit, reviewed requirement.

Example CIDR formats (documentation-only IP ranges):

```text
198.51.100.27/32       # One IPv4 address
198.51.100.0/24        # IPv4 subnet
2001:db8:1234::5/128   # One IPv6 address
2001:db8:1234::/48     # IPv6 subnet
0.0.0.0/0              # All IPv4 sources — avoid
::/0                   # All IPv6 sources — avoid
```

The installer checks whether the selected TCP port is already in use before installing packages or changing firewall rules. If another process owns the port, the installer exits rather than stopping or replacing that process.

## HTTPS certificate setup

Prepare the following files on the proxy host before selecting HTTPS mode:

- A full-chain certificate in PEM format (for example, `fullchain.pem`).
- The matching unencrypted PEM private key (for example, `privkey.pem`).

The certificate must contain the DNS name used in the OmniRouter Host field and chain to a CA trusted by the connecting client. The installer places the certificate and private key in the protected application directory and applies restrictive permissions/ACLs.

Example using Certbot on Ubuntu:

```bash
sudo certbot certonly --standalone -d proxy.example.com
```

Certificate renewal and automatic reload are not currently configured by OmniProxy. After renewal, restart the proxy to load the renewed certificate:

```bash
sudo systemctl restart omni-proxy
```

Do not commit private keys or certificates containing private key material to this repository.

## Register in OmniRouter

After installation, use the values printed by the installer to create the proxy record in **OmniRouter → Create Proxy**.

| OmniRouter field | Value |
|---|---|
| Name | Proxy display name selected during installation |
| Type | Selected protocol: HTTP, HTTPS, or SOCKS5 |
| IP family | Selected listener address family |
| Host | Public DNS name or IP address |
| Port | Selected TCP listening port |
| Username | Configured proxy username |
| Password | Configured proxy password |
| Region | Region label entered during setup |
| Status | Set according to your deployment workflow |
| Notes | Optional deployment notes |

Enter only the hostname or IP address in the Host field. Do not include a URL scheme such as `http://`, `https://`, or `socks5://`; the port belongs in its separate field.

## Management console

The interactive management console provides the same operational menu on Linux and Windows:

| Option | Operation |
|---:|---|
| 1 | Show Status |
| 2 | Change Password |
| 3 | Change Username |
| 4 | Change Listening Port |
| 5 | Update Allowed IP/CIDR |
| 6 | Restart Proxy |
| 7 | View Logs |
| 8 | Test Connectivity |
| 9 | Backup Configuration |
| 10 | Restore Configuration |
| 11 | Update GOST |
| 12 | Uninstall |
| 0 | Exit |

Run the console from a local repository clone so it can invoke the related password and uninstall scripts.

### Linux

```bash
git clone -b git-home https://github.com/yekyawhan/omni-proxy.git
cd omni-proxy
sudo bash manage.sh
```

### Windows

Open PowerShell as Administrator:

```powershell
git clone -b git-home https://github.com/yekyawhan/omni-proxy.git
Set-Location .\omni-proxy
.\manage.ps1
```

**Operational notes**
- Configuration backups include sensitive proxy settings and may include TLS private keys. Store backup archives securely and restrict access.
- The GOST update operation reinstalls the repository-pinned version **v3.3.3** after checksum verification; it does not automatically discover the newest upstream release.
- The connectivity option checks the local TCP listener. Confirm end-to-end connectivity separately from an allowed remote client.
- After changing the listening port or source CIDRs, update the cloud firewall and the OmniRouter record to match.

## Manual service operations

Use these commands if you prefer native operating-system tools instead of the management menu.

### Linux

```bash
sudo systemctl status omni-proxy
sudo systemctl start omni-proxy
sudo systemctl stop omni-proxy
sudo systemctl restart omni-proxy
sudo journalctl -u omni-proxy -n 100 --no-pager
sudo journalctl -u omni-proxy -f
sudo ss -ltnp
sudo ufw status numbered
```

The Linux configuration is stored at `/etc/omni-proxy/config.json`; TLS files are stored under `/etc/omni-proxy/tls/`.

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

The Windows application data is stored under `%ProgramData%\OmniProxy\`; the executable is stored under `%ProgramFiles%\OmniProxy\`.

## Connectivity tests

Run tests from a client whose public source IP is included in the allowlist. Replace the placeholders with the proxy's actual values.

**HTTP**

```bash
curl -v -x "http://USERNAME:PASSWORD@HOST:PORT" https://api.ipify.org
```

**HTTPS**

```bash
curl -v -x "https://USERNAME:PASSWORD@HOST:PORT" https://api.ipify.org
```

**SOCKS5**

```bash
curl -v --socks5-hostname "USERNAME:PASSWORD@HOST:PORT" https://api.ipify.org
```

Avoid placing production passwords directly in shell history or process arguments. Prefer a temporary test credential or a secure secret-management workflow for manual tests.

## Password rotation

Use the platform-specific script to change the proxy authentication password. Run it interactively on the proxy host with root/Administrator privileges. The script prompts for the new password without echoing it, requires confirmation and a minimum length of 16 characters, creates a timestamped configuration backup, updates the GOST authentication configuration, and restarts the proxy. If the restart or listener check fails, it attempts to restore the previous configuration.

### Linux

```bash
curl -fsSL https://raw.githubusercontent.com/yekyawhan/omni-proxy/git-home/changepasswd.sh | sudo bash
```

### Windows

Open PowerShell as Administrator:

```powershell
iwr https://raw.githubusercontent.com/yekyawhan/omni-proxy/git-home/changepasswd.ps1 -UseBasicParsing | iex
```

Backups are stored beside the configuration file:

- Linux: `/etc/omni-proxy/config.json.bak.TIMESTAMP`
- Windows: `%ProgramData%\OmniProxy\config.json.bak.TIMESTAMP`

After rotation, update the password in the OmniRouter record and your password manager/secret store. Password rotation does not change the username, listener port, protocol, firewall rules, cloud firewall, or TLS certificates.

## Upgrade policy

- Current pinned proxy engine: **GOST v3.3.3**.
- The installers pin the checksum-manifest SHA-256 and validate the selected platform archive against that manifest.
- GOST is not automatically upgraded in the background.
- To change the pinned version, update the version and checksum references in both installers and management scripts after verifying the official release assets. Run CI and test on clean Linux and Windows VMs before deploying the change.

## Uninstallation

A standard uninstall removes the proxy runtime and related service/task and host firewall rules while preserving configuration and TLS material. Purge mode additionally removes the application configuration and credentials.

### Linux — preserve configuration

```bash
curl -fsSL https://raw.githubusercontent.com/yekyawhan/omni-proxy/git-home/uninstall.sh | sudo bash
```

### Linux — purge configuration and credentials

```bash
curl -fsSL https://raw.githubusercontent.com/yekyawhan/omni-proxy/git-home/uninstall.sh | sudo bash -s -- --purge
```

### Windows — preserve configuration

Run from an elevated PowerShell session in the cloned repository:

```powershell
.\uninstall.ps1
```

### Windows — purge configuration and credentials

```powershell
.\uninstall.ps1 -Purge
```

For a private repository, retrieve the uninstall script through GitHub CLI or clone the repository first. Review the uninstall script before running it on a production host.

## Troubleshooting

### Port is already in use

Linux:

```bash
sudo ss -ltnp 'sport = :PORT'
```

Identify the owning process and choose another port. OmniProxy intentionally does not stop or replace an unrelated listener.

### Linux service fails to start

```bash
sudo systemctl status omni-proxy --no-pager
sudo journalctl -u omni-proxy -n 100 --no-pager
sudo /usr/local/bin/gost -V
```

### Connection times out

Check all of the following:
- The proxy service/task is running and listening on the expected address and TCP port.
- The client public source IP is included in the host firewall allowlist.
- The cloud provider firewall/security group permits the same source and port.
- The public DNS record/IP and routing/NAT configuration point to the correct host.

Linux firewall checks:

```bash
sudo ufw status verbose
sudo ss -ltnp 'sport = :PORT'
```

### HTTPS certificate validation fails

Verify the certificate SAN includes the Host DNS name, the full chain is installed, the private key matches the certificate, and the client trusts the issuing CA. Do not disable certificate validation to bypass the error.

### Windows task exists but the proxy is not listening

```powershell
Get-ScheduledTaskInfo -TaskName OmniProxy
Get-Content "$env:ProgramData\OmniProxy\omni-proxy.stdout.log" -Tail 100
Get-Content "$env:ProgramData\OmniProxy\omni-proxy.stderr.log" -Tail 100
```

Also verify the Windows Firewall remote-address filter and the cloud security-group rule.

## Repository layout

```text
omni-proxy/
├── install.sh                 # Linux installer
├── install.ps1                # Windows installer
├── manage.sh                  # Linux interactive management console
├── manage.ps1                 # Windows interactive management console
├── changepasswd.sh            # Linux password rotation
├── changepasswd.ps1           # Windows password rotation
├── uninstall.sh               # Linux uninstaller
├── uninstall.ps1              # Windows uninstaller
├── SECURITY.md                # Security policy and reporting
├── LICENSE
├── README.md
├── docs/
│   └── assets/
│       └── omni-proxy-banner.jpg
└── .github/
    └── workflows/
        └── ci.yml             # Shell and PowerShell syntax checks
```

## Security

Treat the proxy credentials, configuration files, backup archives, and TLS private keys as secrets. Do not commit them to Git or expose them in logs, screenshots, support requests, or shell history.

For vulnerability reports and security-related disclosures, follow the instructions in [SECURITY.md](SECURITY.md).

## References

- [GOST project and releases](https://github.com/go-gost/gost)
- [GOST v3 documentation](https://v3.gost.run/)
- [GOST quick start](https://v3.gost.run/en/getting-started/quick-start/)
- [GOST configuration](https://v3.gost.run/en/reference/configuration/file/)
- [GOST authentication](https://v3.gost.run/en/concepts/auth/)
- [GOST HTTP/HTTPS proxy](https://v3.gost.run/en/tutorials/protocols/http/)
