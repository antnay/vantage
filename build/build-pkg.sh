#!/bin/sh
#
# build-pkg.sh — build the Vantage plugins into real FreeBSD .pkg files,
# directly on an OPNsense firewall (or any FreeBSD host with pkg(8)).
#
#   sh build/build-pkg.sh            # build both plugins into ./dist
#   sh build/build-pkg.sh theme      # only os-theme-vantage
#   sh build/build-pkg.sh vantage   # only os-vantage
#
# It writes packages to ./dist and prints the install command. It does NOT
# touch the running system — install is a separate, explicit `pkg add` step.
#
# Install:    pkg add ./dist/os-theme-vantage-<ver>.pkg
#             pkg add ./dist/os-vantage-<ver>.pkg
# Activate:   System > Settings > General > Theme > vantage   (or pkg handles the pages)
# Remove:     pkg delete os-vantage os-theme-vantage
#
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${ROOT}/dist"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/vantage-build.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM

command -v pkg >/dev/null 2>&1 || { echo "error: pkg(8) not found — run this on OPNsense/FreeBSD" >&2; exit 1; }
mkdir -p "$OUT"

mkval() {
	# read a PLUGIN_* value from a Makefile
	sed -n "s/^$2=[[:space:]]*//p" "$1" | head -n 1
}

# escape a file's contents for a UCL here-doc that ends on a line with just EOD/EOS
# (UCL multiline strings are literal; no escaping needed, we only guard the terminator)

build_one() {
	# build_one <plugin-dir> <category> <pkg-name> <origin>
	pdir="$1"; category="$2"; name="$3"; origin="$4"
	mk="${pdir}/Makefile"
	version="$(mkval "$mk" PLUGIN_VERSION)"
	# auto-version from git: keep major.minor from the Makefile, use the commit
	# count as the patch number so every pushed commit is a higher version and
	# `pkg upgrade` picks it up with no manual bumping. Falls back to the static
	# Makefile version outside a git checkout.
	if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
		gc="$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo '')"
		if [ -n "$gc" ]; then
			version="$(printf '%s' "$version" | cut -d. -f1-2).${gc}"
		fi
	fi
	comment="$(mkval "$mk" PLUGIN_COMMENT)"
	maintainer="$(mkval "$mk" PLUGIN_MAINTAINER)"
	www="$(mkval "$mk" PLUGIN_WWW)"
	[ -n "$version" ] || { echo "error: no PLUGIN_VERSION in $mk" >&2; exit 1; }

	echo "==> staging ${name} ${version}"
	stage="${WORK}/${name}/stage"
	meta="${WORK}/${name}/meta"
	mkdir -p "${stage}/usr/local" "$meta"
	# src/ maps to /usr/local (OPNsense convention: src/opnsense -> /usr/local/opnsense)
	cp -R "${pdir}/src/." "${stage}/usr/local/"
	# never ship build artifacts
	find "$stage" \( -name '__pycache__' -type d -o -name '*.pyc' -o -name '.DS_Store' \) -exec rm -rf {} + 2>/dev/null || true

	# lint PHP where an interpreter is present (the firewall has one)
	if command -v php >/dev/null 2>&1; then
		find "$stage" -name '*.php' -print | while read -r f; do
			php -l "$f" >/dev/null || { echo "error: PHP syntax error in ${f#$stage}" >&2; exit 1; }
		done
	fi

	# packing list: every staged file, as its absolute installed path
	plist="${meta}/plist"
	( cd "$stage" && find . -type f | sed 's/^\.//' | sort ) > "$plist"
	files="$(wc -l < "$plist" | tr -d ' ')"
	echo "    ${files} files"

	# description from pkg-descr (strip the trailing "WWW:" line pkg adds itself)
	desc="${pdir}/pkg-descr"

	# lifecycle scripts from the plugin's +*.post files (standard cache refresh
	# is baked into those files already)
	post_install="${pdir}/+POST_INSTALL.post"
	post_deinstall="${pdir}/+POST_DEINSTALL.post"
	pre_deinstall="${pdir}/+PRE_DEINSTALL.post"

	manifest="${meta}/+MANIFEST"
	{
		printf 'name: %s\n' "$name"
		printf 'version: "%s"\n' "$version"
		printf 'origin: %s\n' "$origin"
		printf 'comment: "%s"\n' "$comment"
		printf 'maintainer: %s\n' "${maintainer:-root@localhost}"
		printf 'www: %s\n' "${www:-https://opnsense.org}"
		printf 'prefix: /usr/local\n'
		printf 'categories: [%s]\n' "$category"
		printf 'licenselogic: single\n'
		printf 'licenses: [BSD2CLAUSE]\n'
		printf 'desc: <<EOD\n'
		cat "$desc"
		printf '\nEOD\n'
		printf 'scripts: {\n'
		if [ -f "$post_install" ]; then
			printf '  post-install: <<EOS\n'; cat "$post_install"; printf '\nEOS\n'
		fi
		if [ -f "$pre_deinstall" ]; then
			printf '  pre-deinstall: <<EOS\n'; cat "$pre_deinstall"; printf '\nEOS\n'
		fi
		if [ -f "$post_deinstall" ]; then
			printf '  post-deinstall: <<EOS\n'; cat "$post_deinstall"; printf '\nEOS\n'
		fi
		printf '}\n'
	} > "$manifest"

	echo "==> pkg create ${name}${VANTAGE_ABI:+ (ABI ${VANTAGE_ABI})}"
	# VANTAGE_ABI lets the CI (which runs on an older FreeBSD) stamp packages with
	# the firewall's ABI (e.g. FreeBSD:15:amd64). Empty = use the build host's ABI
	# (correct when building directly on the firewall).
	if [ -n "${VANTAGE_ABI:-}" ]; then
		pkg -o ABI="$VANTAGE_ABI" create -r "$stage" -M "$manifest" -p "$plist" -o "$OUT"
	else
		pkg create -r "$stage" -M "$manifest" -p "$plist" -o "$OUT"
	fi
	# pkg names the file <name>-<version>.pkg (or .txz on older pkg)
	echo "    -> $(ls -1 "${OUT}/${name}-${version}".* 2>/dev/null | tr '\n' ' ')"
}

do_theme()    { build_one "${ROOT}/plugins/www/os-theme-vantage" www os-theme-vantage www/os-theme-vantage; }
do_vantage() { build_one "${ROOT}/plugins/sysutils/os-vantage"   sysutils os-vantage sysutils/os-vantage; }

case "${1:-all}" in
theme)    do_theme ;;
vantage) do_vantage ;;
all)      do_theme; do_vantage ;;
*) echo "usage: $0 [all|theme|vantage]" >&2; exit 2 ;;
esac

echo
echo "Done. Packages are in: ${OUT}"
echo "Install with:  pkg add ${OUT}/os-theme-vantage-*.pkg"
echo "               pkg add ${OUT}/os-vantage-*.pkg"
