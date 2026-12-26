#!/bin/sh
#
# setup-autoupdate.sh — ONE-TIME setup on the firewall. After this you never
# run build scripts by hand again: an hourly cron pulls the latest source from
# git and rebuilds the local signed repo, so `pkg upgrade` / System > Firmware
# offers the new version (auto-versioned from git — no manual bumps).
#
#   sh build/setup-autoupdate.sh            # cron refreshes the repo; you click/CLI the upgrade
#   sh build/setup-autoupdate.sh --apply    # cron ALSO installs updates automatically (fully hands-off)
#   sh build/setup-autoupdate.sh remove     # undo (remove the action + cron)
#
# Prereqs: `pkg install -y git`, /root/opnsense-theme is a git checkout with a
# remote + non-interactive read auth, and make-repo.sh has run once (so the
# signing key + local file:// repo config exist).
#
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
BASE=/usr/local/opnsense
ACTION_FILE="${BASE}/service/conf/actions.d/actions_vantageupdate.conf"

if [ "${1:-install}" = "remove" ]; then
	[ -x "${HERE}/autoupdate_cron.php" ] && "${HERE}/autoupdate_cron.php" remove || true
	rm -f "$ACTION_FILE"
	service configd restart >/dev/null 2>&1 || true
	configctl cron restart >/dev/null 2>&1 || true
	echo "auto-update removed"
	exit 0
fi

MODE=""
EXTRA=""
if [ "${1:-}" = "--apply" ]; then
	MODE=" --apply"
	EXTRA=" + pkg upgrade"
fi

# 1. a configd action that runs autoupdate.sh (cron can only call configd actions)
cat > "$ACTION_FILE" <<EOF
[run]
command:/bin/sh ${HERE}/autoupdate.sh${MODE}
parameters:
type:script
message:Vantage: pull latest and refresh the local repo
description:Vantage: auto-update (git pull + rebuild repo${EXTRA})
EOF

# 2. load the action so the cron model can validate it
service configd restart >/dev/null 2>&1 || true

# 3. register the hourly cron job via OPNsense's Cron model
if "${HERE}/autoupdate_cron.php" install; then
	configctl cron restart >/dev/null 2>&1 || true
	echo "auto-update scheduled hourly${EXTRA:+ (auto-installs)}."
	echo "Logs: /var/log/vantage-autoupdate.log"
else
	echo "error: could not register the cron job (is configd up? run: service configd restart)" >&2
	exit 1
fi
