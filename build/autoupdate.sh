#!/bin/sh
#
# autoupdate.sh — pull the latest source from git and refresh the local signed
# pkg repo, so `pkg upgrade` (or System > Firmware) offers the new version with
# no manual version bumps or build steps. Intended to run from cron (see
# setup-autoupdate.sh). Add --apply to also install the update automatically.
#
# Requirements on the firewall:
#   - git installed (pkg install -y git) and /root/opnsense-theme is a checkout
#     with a remote and NON-INTERACTIVE read auth (deploy key or token URL).
#   - the repo signing key present at repo-keys/repo.key (make-repo.sh made it).
#
set -u
REPO_DIR="${VANTAGE_SRC:-/root/opnsense-theme}"
LOG="${VANTAGE_LOG:-/var/log/vantage-autoupdate.log}"
APPLY=0
[ "${1:-}" = "--apply" ] && APPLY=1

exec >>"$LOG" 2>&1
echo "=== $(date '+%Y-%m-%d %H:%M:%S') autoupdate (apply=$APPLY) ==="
cd "$REPO_DIR" 2>/dev/null || { echo "no checkout at $REPO_DIR"; exit 0; }

before="$(git rev-parse HEAD 2>/dev/null || echo none)"
if ! git pull --ff-only --quiet; then
	echo "git pull failed (check the firewall's git auth)"; exit 1
fi
after="$(git rev-parse HEAD 2>/dev/null || echo none)"
if [ "$before" = "$after" ]; then
	echo "already up to date ($after)"; exit 0
fi
echo "source updated: $before -> $after"

# rebuild the signed repo (auto-versioned from the new commit count)
if ! sh build/make-repo.sh; then
	echo "repo build failed — leaving the previous repo in place"; exit 1
fi
pkg update -q || true

if [ "$APPLY" = "1" ]; then
	echo "installing update…"
	pkg upgrade -y os-theme-vantage os-vantage || { echo "pkg upgrade failed"; exit 1; }
	# refresh the GUI asset cache so browsers pick up new JS/CSS
	rm -f /var/lib/php/tmp/opnsense_menu_cache.xml /var/lib/php/tmp/opnsense_acl_cache.json
	[ -f /usr/local/opnsense/www/index.php ] && touch /usr/local/opnsense/www/index.php
	echo "applied $after"
else
	echo "repo refreshed — run 'pkg upgrade' or use System > Firmware to install"
fi
