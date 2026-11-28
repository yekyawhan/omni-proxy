# Security Policy

## Supported deployment posture

- Always configure a proxy username and password. Anonymous proxy mode is not supported.
- Provide explicit source IP/CIDR allowlists. Do not expose the listener to the whole Internet unless that is an intentional, documented requirement.
- Prefer `https` mode with a certificate issued for the DNS name entered in OmniRouter. Plain HTTP and SOCKS5 do not encrypt the proxy transport.
- Restrict the same TCP port in the cloud provider security group/network firewall. Host firewall rules alone do not control a cloud perimeter firewall.
- Keep `/etc/omni-proxy/config.json` readable only by root and the dedicated `omniproxy` service group. On Windows, the installer restricts the configuration directory to SYSTEM and Administrators.
- Do not commit generated configuration files, passwords, private keys, or tokens.

## Reporting a vulnerability

Do not open a public issue containing credentials, private keys, or exploit details. Contact the repository owner privately through GitHub security reporting, when enabled, or a private repository contact channel.

## Scope

This project installs the upstream GOST binary from its official GitHub release and verifies the release checksum manifest against a pinned SHA-256 before verifying the selected platform archive. It does not implement the proxy protocol itself.
