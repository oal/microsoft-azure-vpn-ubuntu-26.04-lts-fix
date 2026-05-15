# Azure VPN Client on Linux — DNS fix

Microsoft's `microsoft-azurevpnclient` package ships a polkit rule that
doesn't work on recent systemd/polkit. The OpenVPN tunnel comes up, but
DNS setup fails with:

```
Failure connecting profile: Failure in setting DNS: Permission denied
```

This repo replaces the broken rule with a working one. Verified on
Ubuntu 26.04 / polkit 127 / systemd 259.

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

- `install.sh` — idempotent installer. Prerequisite check, optional
  `.deb` install, polkit rule deploy, post-install validation.
- `49-azurevpn-resolved.rules` — the polkit rule that gets dropped into
  `/etc/polkit-1/rules.d/`. See the comment at the top for the root cause.

## Troubleshooting

- **DNS still fails after install.** Watch polkit while reconnecting:
  `sudo journalctl -u polkit -f`. If you see no entry at all, the
  action IDs may differ on your distro — run `pkaction | grep resolve1`
  and update the rule.
- **Tunnel won't establish (TLS errors, connection reset).** Not a DNS
  issue. Check `/var/log/azurevpnclient/AzureVPNClient.log` for the real
  cause (stale `.xml` profile, account not authorised on the gateway).
- **Connected but Azure portal says "not allowed by RBAC".** Unrelated
  to the VPN. The VPN gives you network reach to private endpoints; it
  doesn't grant Azure role assignments. In the portal: resource →
  Access control (IAM) → View my access.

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
