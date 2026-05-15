# Azure VPN Client on Linux — DNS fixes

Microsoft's `microsoft-azurevpnclient` package on Linux has two DNS
problems out of the box:

1. **DNS configuration fails with "Permission denied".** The polkit rule
   shipped in the .deb doesn't work on recent systemd/polkit, so the
   client can't call SetLinkDNS over D-Bus. The OpenVPN tunnel comes up,
   but DNS never gets configured on the tunnel link.

2. **Even after #1 is fixed, private endpoints still resolve to public
   IPs.** The client sets a DNS server on the link but not a routing
   domain, so systemd-resolved keeps sending queries to your wifi/ethernet
   DNS in parallel. The wifi DNS responds first with the public IP, so
   apps connect to the public endpoint — which Azure rejects when "deny
   public network access" is on. You see errors like *"Connection was
   denied because Deny Public Network Access is set to Yes"*.

This repo fixes both. Verified on Ubuntu 26.04 / polkit 127 / systemd 259.

## Install

The Azure VPN client only knows how to set DNS via **systemd-resolved**.
On Ubuntu 22.04+ that's the default. If you're on a minimal install or a
distro that doesn't use it by default, enable it first:

```bash
sudo systemctl enable --now systemd-resolved
sudo ln -sf ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
```

Then:

```bash
# 1. Download the Azure VPN client .deb from Microsoft:
#    https://learn.microsoft.com/en-us/azure/vpn-gateway/point-to-site-entra-vpn-client-linux

# 2. Run install.sh (it installs the .deb if you pass its path,
#    drops the polkit rule, and validates).
sudo ./install.sh ~/Downloads/microsoft-azurevpnclient_*_amd64.deb

# Or, if the client is already installed:
sudo ./install.sh
```

`install.sh` refuses to run if systemd-resolved isn't active and prints
the enable commands above — so you can skip the prerequisite section if
you're not sure whether you need it.

Then launch "Azure VPN Client" from your applications menu, import your
`.xml` profile (**+** → Import), and connect. A browser window opens for
Entra ID sign-in.

## Files

- `install.sh` — idempotent installer. Prereq check, optional `.deb`
  install, deploys both fixes, validates.
- `49-azurevpn-resolved.rules` — the polkit rule. Goes to
  `/etc/polkit-1/rules.d/`. See its top comment for the root cause.
- `azvpn-routing-domain` — a small script that applies a catch-all
  routing domain (`~.`) to any tun interface that has DNS configured
  but no routing domains. Installed to `/usr/local/sbin/`.
- `azvpn-routing-domain.path` + `azvpn-routing-domain.service` — a
  systemd path unit watching `/run/systemd/resolve/netif/` and a
  oneshot service that runs the script. The path unit fires whenever
  systemd-resolved gets a new link configuration, so the routing domain
  is applied automatically on every VPN connect — no daemon needed.

## Troubleshooting

- **DNS still fails after install ("Permission denied").** Watch polkit
  while reconnecting: `sudo journalctl -u polkit -f`. If you see no
  entry at all, the action IDs may differ on your distro — run
  `pkaction | grep resolve1` and update the rule to match.
- **Tunnel up, but Azure resources resolve to public IPs.** Check that
  the routing-domain service ran: `systemctl status
  azvpn-routing-domain.service`. Then `resolvectl status` and confirm
  your tunnel link has `DNS Domain: ~.`. If not, run the service
  manually with `sudo systemctl start azvpn-routing-domain.service` and
  re-check.
- **Tunnel won't establish (TLS errors, connection reset).** Not a DNS
  issue. Check `/var/log/azurevpnclient/AzureVPNClient.log` for the real
  cause (stale `.xml` profile, account not authorised on the gateway).
- **Connected, DNS resolves to private IPs, but Azure portal says
  "not allowed by RBAC".** Unrelated to the VPN. The VPN gives you
  network reach; it doesn't grant Azure role assignments. In the
  portal: resource → Access control (IAM) → View my access.

## Re-applying after package updates

Microsoft's `.deb` re-installs the broken rule on upgrade. Either re-run
`sudo ./install.sh`, or divert the vendor rule once:

```bash
sudo dpkg-divert --add --rename --divert \
    /usr/share/polkit-1/rules.d/microsoft-azurevpnclient.rules.dpkg-orig \
    /usr/share/polkit-1/rules.d/microsoft-azurevpnclient.rules
```

## License

Public domain / CC0.
