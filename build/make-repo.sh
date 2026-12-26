#!/bin/sh
#
# make-repo.sh — build the plugins AND a signed FreeBSD pkg repository you can
# host privately, so OPNsense installs/updates them like any other plugin.
#
# Run on the firewall (or any FreeBSD/OPNsense host with pkg):
#   sh build/make-repo.sh
#
# It produces:
#   dist/                     the .pkg files (via build-pkg.sh)
#   repo/                     the .pkg files + a signed catalog  <-- serve this
#   repo-keys/repo.key        the private signing key  (keep safe, never publish)
#   repo-keys/repo.pub        the public key           (install on each firewall)
#
# Then (one time, per firewall):
#   1. Serve the repo/ directory over HTTP(S) from somewhere the firewall can
#      reach (a NAS, a small box, a VPS, or even the firewall itself). For a
#      quick test on the firewall:   (cd repo && python3 -m http.server 8080)
#   2. Copy repo-keys/repo.pub to the firewall: /usr/local/etc/pkg/repos/vantage.pub
#   3. Copy distrib/vantage.conf to /usr/local/etc/pkg/repos/vantage.conf and
#      edit its url: to point at where you serve repo/.
#   4. pkg update && pkg install os-theme-vantage os-vantage
#
# To release an update: bump PLUGIN_VERSION in the two Makefiles, re-run this
# script, re-publish repo/, then on the firewall: System > Firmware (check for
# updates) or `pkg upgrade`.
#
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${ROOT}/dist"
REPO="${ROOT}/repo"
KEYS="${ROOT}/repo-keys"

command -v pkg >/dev/null 2>&1 || { echo "error: pkg(8) not found — run this on OPNsense/FreeBSD" >&2; exit 1; }
command -v openssl >/dev/null 2>&1 || { echo "error: openssl not found" >&2; exit 1; }

# 1. build the packages
sh "${ROOT}/build/build-pkg.sh" all

# 2. a signing key (generated once; reused on later runs so the pubkey stays valid)
mkdir -p "$KEYS"
if [ ! -f "${KEYS}/repo.key" ]; then
	echo "==> generating a repo signing key (repo-keys/repo.key — keep this private)"
	openssl genrsa -out "${KEYS}/repo.key" 2048
	chmod 0400 "${KEYS}/repo.key"
	openssl rsa -in "${KEYS}/repo.key" -pubout -out "${KEYS}/repo.pub"
fi

# 3. assemble the repo directory and sign the catalog
rm -rf "$REPO"
mkdir -p "$REPO"
cp "${OUT}"/*.pkg "$REPO"/ 2>/dev/null || cp "${OUT}"/*.txz "$REPO"/
echo "==> generating signed repo catalog"
pkg repo "$REPO" "${KEYS}/repo.key"

echo
echo "Repository ready: ${REPO}"
echo "  packages: $(ls -1 "${REPO}"/*.pkg "${REPO}"/*.txz 2>/dev/null | wc -l | tr -d ' ')"
echo "  public key to install on firewalls: ${KEYS}/repo.pub"
echo
echo "Next: serve ${REPO} over HTTP(S), install repo.pub + distrib/vantage.conf on the"
echo "firewall (edit the url), then: pkg update && pkg install os-theme-vantage os-vantage"
