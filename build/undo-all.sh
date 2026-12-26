#!/bin/sh
#
# undo-all.sh — reverse EVERYTHING this project put on the firewall, back to a
# clean OPNsense. Covers: the auto-update cron/action, the plugins + theme +
# their cron/GeoIP/config (via purge.sh), the pkg repo config + signing pubkey,
# and the SMB mount + boot hook. Run as root on the firewall.
#
#   sh build/undo-all.sh          # reverse system changes (keeps the git checkout)
#   sh build/undo-all.sh --all    # also drop saved device names / map groups from config
#
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
BASE=/usr/local/opnsense
EXTRA=""
[ "${1:-}" = "--all" ] && EXTRA="--all"

echo "==> 1/6 removing the auto-update cron + action"
[ -x "${HERE}/autoupdate_cron.php" ] && "${HERE}/autoupdate_cron.php" remove >/dev/null 2>&1 || true
rm -f "${BASE}/service/conf/actions.d/actions_vantageupdate.conf"

echo "==> 2/6 removing plugins, theme, their cron + GeoIP + pages (purge.sh)"
if [ -x "${HERE}/purge.sh" ]; then
	sh "${HERE}/purge.sh" ${EXTRA} || true
else
	pkg delete -y os-vantage os-theme-vantage os-unisense os-theme-unisense 2>/dev/null || true
fi

echo "==> 3/6 removing the pkg repo config + signing pubkey"
rm -f /usr/local/etc/pkg/repos/vantage.conf \
      /usr/local/etc/pkg/repos/vantage-smb.conf \
      /usr/local/etc/pkg/repos/vantage.pub

echo "==> 4/6 undoing the SMB mount + boot hook"
for m in /mnt/vantage-repo /mnt/repos /mnt/pub; do umount "$m" 2>/dev/null || true; done
rm -f /usr/local/etc/rc.syshook.d/start/55-vantage-smb

echo "==> 5/6 reloading backend + refreshing pkg catalog"
rm -f /var/lib/php/tmp/opnsense_menu_cache.xml /var/lib/php/tmp/opnsense_acl_cache.json
[ -f "${BASE}/www/index.php" ] && touch "${BASE}/www/index.php"
service configd restart >/dev/null 2>&1 || true
configctl cron restart >/dev/null 2>&1 || true
pkg update >/dev/null 2>&1 || true

echo "==> 6/6 done"
echo
echo "Left in place on purpose (remove by hand if you want a total wipe):"
echo "  - git checkout + built repo:  rm -rf /root/opnsense-theme"
echo "  - SMB credentials:            the SERVER:USER section in ~/.nsmbrc or /etc/nsmb.conf"
echo "  - on the SMB LXC:             the [repos] share you added to smb.conf"
echo "Verify nothing is left:  pkg info | grep -iE 'vantage|unisense'   (should print nothing)"
echo "Then pick a theme in System > Settings > General and hard-reload the browser."
