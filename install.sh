#!/bin/bash
# Installs the polkit rule that fixes the Azure VPN client's "Failure in
# setting DNS: Permission denied" error on modern Linux. Optionally
# installs the Azure VPN client .deb if a path is given as the first arg.
#
#   sudo ./install.sh                                  # rule only
#   sudo ./install.sh ~/Downloads/microsoft-azurevpnclient_*.deb
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
RULE_SRC="$SCRIPT_DIR/49-azurevpn-resolved.rules"
RULE_DST="/etc/polkit-1/rules.d/49-azurevpn-resolved.rules"
CLIENT_BIN="/opt/microsoft/microsoft-azurevpnclient/microsoft-azurevpnclient"
VENDOR_RULE="/usr/share/polkit-1/rules.d/microsoft-azurevpnclient.rules"
ROUTING_SCRIPT_SRC="$SCRIPT_DIR/azvpn-routing-domain"
ROUTING_SCRIPT_DST="/usr/local/sbin/azvpn-routing-domain"
ROUTING_PATH_SRC="$SCRIPT_DIR/azvpn-routing-domain.path"
ROUTING_PATH_DST="/etc/systemd/system/azvpn-routing-domain.path"
ROUTING_SVC_SRC="$SCRIPT_DIR/azvpn-routing-domain.service"
ROUTING_SVC_DST="/etc/systemd/system/azvpn-routing-domain.service"

fail()   { echo "ERROR: $*" >&2; exit 1; }
ok()     { echo "  OK   $*"; }
info()   { echo "  --   $*"; }

[ "$EUID" -eq 0 ] || fail "run as root: sudo $0 $*"
[ -f "$RULE_SRC" ] || fail "missing $RULE_SRC — run from the repo directory"

echo "[1/4] Prerequisites"
command -v systemctl >/dev/null || fail "systemctl not found — needs a systemd distro"
if ! systemctl is-active --quiet systemd-resolved; then
    fail "systemd-resolved is not active.

  The Azure VPN client only configures DNS via systemd-resolved's D-Bus
  API; nothing else will work. Enable it and make it the system resolver:

      sudo systemctl enable --now systemd-resolved
      sudo ln -sf ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf

  Then re-run this installer."
fi
ok "systemd-resolved is active"
if [ "$(readlink /etc/resolv.conf)" != "../run/systemd/resolve/stub-resolv.conf" ]; then
    info "/etc/resolv.conf is not the systemd-resolved stub — DNS pushed by"
    info "the VPN will land on the tun link but may not be visible system-wide."
    info "Fix with: sudo ln -sf ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf"
fi
pkaction --action-id org.freedesktop.resolve1.set-dns-servers >/dev/null 2>&1 \
    || fail "polkit action org.freedesktop.resolve1.set-dns-servers not found"
ok "polkit recognises the resolve1 actions"

echo "[2/4] Azure VPN client"
if [ -n "${1:-}" ]; then
    [ -f "$1" ] || fail "deb file not found: $1"
    apt install -y "$1"
    ok "installed $(basename "$1")"
elif [ -x "$CLIENT_BIN" ]; then
    ok "client already installed at $CLIENT_BIN"
else
    fail "client not installed. Download from
       https://learn.microsoft.com/en-us/azure/vpn-gateway/point-to-site-entra-vpn-client-linux
     and re-run as: sudo $0 /path/to/microsoft-azurevpnclient_*.deb"
fi

echo "[3/5] Install polkit rule"
install -m 644 -o root -g root "$RULE_SRC" "$RULE_DST"
ok "installed $RULE_DST"
if [ -f "$VENDOR_RULE" ]; then
    info "vendor rule still present at $VENDOR_RULE (harmless — /etc wins)"
fi

echo "[4/5] Install routing-domain auto-applier"
# Microsoft's client sets DNS on the tunnel link but no routing domain,
# so systemd-resolved keeps sending queries to the wifi/ethernet DNS.
# This watches systemd-resolved's link state and applies '~.' (catch-all
# routing domain) to any tun interface that comes up with DNS configured.
install -m 755 -o root -g root "$ROUTING_SCRIPT_SRC" "$ROUTING_SCRIPT_DST"
install -m 644 -o root -g root "$ROUTING_PATH_SRC"   "$ROUTING_PATH_DST"
install -m 644 -o root -g root "$ROUTING_SVC_SRC"    "$ROUTING_SVC_DST"
systemctl daemon-reload
systemctl enable --now azvpn-routing-domain.path
ok "installed and enabled azvpn-routing-domain.path"
# Fire once now in case a tunnel is already up.
systemctl start azvpn-routing-domain.service || true

echo "[5/5] Verify"
[ -r "$RULE_DST" ] || fail "rule file not readable by polkitd"
ok "rule file in place"
# pkcheck can't simulate a third-party D-Bus subject, so we settle for a
# syntax smoke-test: polkitd parses rules.d lazily — a malformed rule
# would already have shown up in journalctl. Surface anything recent.
RECENT_ERR=$(journalctl -u polkit --since "1 minute ago" --no-pager 2>/dev/null \
                | grep -iE 'parse|error|fail' || true)
if [ -n "$RECENT_ERR" ]; then
    echo "$RECENT_ERR"
    fail "polkit reported errors — check the rule file syntax"
fi
ok "polkit shows no parse errors"

cat <<EOF

Done. Next steps (as your normal user, not root):

  1. Launch "Azure VPN Client" from your applications menu.
  2. + → Import → select your .xml profile.
  3. Click the profile → Connect → sign in via the browser tab.
  4. Verify:
       resolvectl status                    # check tunnel link has your DNS + '~.'
       resolvectl query <some-private-name> # should resolve via the tunnel link

If DNS still fails, follow logs while reconnecting:
  sudo journalctl -u polkit -u azvpn-routing-domain.service -f
EOF
