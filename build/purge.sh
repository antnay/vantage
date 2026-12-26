#!/bin/sh
#
# purge.sh — completely remove the Vantage fork from an OPNsense firewall,
# however it was installed (pkg add, or direct file copies during iteration).
# Safe to run before switching to the private repo for a clean reinstall.
#
#   sh purge.sh            # remove everything (keeps saved device names in config)
#   sh purge.sh --all      # also remove saved device names / map layout from config
#
# Run as root on the firewall.
set -u

PURGE_CONFIG=0
[ "${1:-}" = "--all" ] && PURGE_CONFIG=1
PHP=/usr/local/bin/php
BASE=/usr/local/opnsense

echo "==> removing the packages (runs their uninstall hooks: theme revert, cron, GeoIP)"
# new (vantage) and legacy (unisense) package names, so an old install is cleaned too
pkg delete -y os-vantage os-theme-vantage 2>/dev/null || true
pkg delete -y os-unisense os-theme-unisense 2>/dev/null || true

echo "==> clearing any leftover cron jobs"
if [ -x "$BASE/scripts/vantage/setup_cron.php" ]; then
	"$BASE/scripts/vantage/setup_cron.php" remove >/dev/null 2>&1 || true
fi
if [ -x "$BASE/scripts/unisense/setup_cron.php" ]; then
	"$BASE/scripts/unisense/setup_cron.php" remove >/dev/null 2>&1 || true
fi

echo "==> switching the GUI theme back to opnsense if it is still Vantage (or legacy Unisense)"
if [ -f /conf/config.xml ] && grep -qE '<theme>(vantage|unisense)</theme>' /conf/config.xml; then
	[ -x "$PHP" ] && "$PHP" -r '$c=simplexml_load_file("/conf/config.xml"); if($c){$n=0;foreach($c->xpath("//theme") as $t){$t[0]="opnsense";$n++;} if($n){$c->asXML("/conf/config.xml");}}' 2>/dev/null || true
fi

echo "==> deleting any leftover files (new vantage paths and legacy unisense paths)"
rm -rf "$BASE/www/themes/vantage" "$BASE/www/themes/unisense"
rm -rf "$BASE/www/js/vantage" "$BASE/www/css/vantage" "$BASE/www/js/unisense" "$BASE/www/css/unisense"
rm -rf "$BASE/scripts/vantage" "$BASE/scripts/unisense"
rm -rf "$BASE/mvc/app/controllers/OPNsense/Vantage" \
       "$BASE/mvc/app/models/OPNsense/Vantage" \
       "$BASE/mvc/app/views/OPNsense/Vantage" \
       "$BASE/mvc/app/controllers/OPNsense/Unisense" \
       "$BASE/mvc/app/models/OPNsense/Unisense" \
       "$BASE/mvc/app/views/OPNsense/Unisense"
rm -f  "$BASE/service/conf/actions.d/actions_vantage.conf" "$BASE/service/conf/actions.d/actions_unisense.conf"
rm -rf /var/db/vantage /tmp/vantage-trafficmap.json /var/db/unisense /tmp/unisense-trafficmap.json
# upstream-only leftovers, in case this box ever ran the curl|sh installer
rm -f  /usr/local/etc/rc.syshook.d/update/50-vantage /usr/local/etc/rc.syshook.d/start/50-vantage
rm -f  /usr/local/etc/rc.syshook.d/update/50-unisense /usr/local/etc/rc.syshook.d/start/50-unisense

if [ "$PURGE_CONFIG" = "1" ] && [ -x "$PHP" ] && [ -f /conf/config.xml ]; then
	echo "==> removing saved device names / map layout from the config (vantage and legacy unisense)"
	"$PHP" -r '$c=simplexml_load_file("/conf/config.xml"); if($c){foreach(array_merge($c->xpath("//OPNsense/Vantage"), $c->xpath("//OPNsense/Unisense")) as $n){$d=dom_import_simplexml($n); $d->parentNode->removeChild($d);} $c->asXML("/conf/config.xml");}' 2>/dev/null || true
fi

echo "==> refreshing GUI caches and reloading backend"
rm -f /var/lib/php/tmp/opnsense_menu_cache.xml /var/lib/php/tmp/opnsense_acl_cache.json
[ -f "$BASE/www/index.php" ] && touch "$BASE/www/index.php"
service configd restart >/dev/null 2>&1 || true
configctl cron restart >/dev/null 2>&1 || true

echo
echo "Done. Pick a theme in System > Settings > General if needed, and hard-reload the browser (Ctrl+F5)."
echo "Verify nothing is left:  pkg info | grep -iE 'vantage|unisense'   (should print nothing)"
