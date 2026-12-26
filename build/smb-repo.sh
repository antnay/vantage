#!/bin/sh
#
# smb-repo.sh — host the signed Vantage pkg repo on an SMB share.
#
# pkg(8) cannot read smb:// URLs, so the firewall MOUNTS the SMB share locally
# (mount_smbfs) and the pkg repo config points at file://<mountpoint>/.../repo.
# This script has two subcommands:
#
#   publish         copy the already-built repo/ (+ repo-keys/repo.pub) onto the
#                   SMB share. Run from wherever the share is reachable AND where
#                   you ran build/make-repo.sh (the repo/ dir must exist locally).
#
#   firewall-setup  on the firewall: write a protected credentials file, mount
#                   the share, install a boot-persistent mount hook, and drop in
#                   the SMB repo config + public key. Run as root on OPNsense.
#
# Build note: the .pkg files themselves must be built on FreeBSD/OPNsense with
# build/make-repo.sh — that is unchanged. This script only moves the finished
# repo/ onto SMB and wires the firewall to read it.
#
# Everything is parameterized. Set these via flags or environment variables
# (flags win). Placeholders you must fill in:
#
#   SMB_HOST        SMB server host or IP            (e.g. nas.lan / 192.168.1.10)
#   SMB_SHARE       share name on that server        (e.g. repos)
#   SMB_SUBPATH     subdir within the share, no slashes around it, "" for root
#                                                    (e.g. vantage)
#   SMB_USER        read-only SMB account username   (e.g. pkgro)
#   SMB_MOUNT       local mountpoint on the firewall (e.g. /mnt/vantage-repo)
#   SMB_PASSFILE    path to the nsmb credentials file (default ~/.nsmbrc)
#
# The password is NEVER passed on the command line or stored in this script or
# the repo config. It lives only in SMB_PASSFILE (0600). Use a read-only account.
#
# Validate syntax without running:  sh -n build/smb-repo.sh
#
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="${ROOT}/repo"
KEYS="${ROOT}/repo-keys"

# ---- parameters (env defaults; overridable by --flags below) ----------------
SMB_HOST="${SMB_HOST:-CHANGE-ME-smb-host}"
SMB_SHARE="${SMB_SHARE:-CHANGE-ME-share}"
SMB_SUBPATH="${SMB_SUBPATH:-}"            # "" = share root; else e.g. vantage
SMB_USER="${SMB_USER:-CHANGE-ME-user}"
SMB_MOUNT="${SMB_MOUNT:-/mnt/vantage-repo}"
SMB_PASSFILE="${SMB_PASSFILE:-${HOME:-/root}/.nsmbrc}"

PKG_REPO_CONF=/usr/local/etc/pkg/repos/vantage.conf
PKG_REPO_PUB=/usr/local/etc/pkg/repos/vantage.pub
BOOT_HOOK=/usr/local/etc/rc.syshook.d/start/55-vantage-smb

usage() {
	cat >&2 <<USAGE
usage: sh $0 <command> [options]

commands:
  publish          copy repo/ and repo-keys/repo.pub onto the SMB share
                   (run where the share is reachable, after make-repo.sh)
  firewall-setup   mount the share + install repo config (run on the firewall)

options (or set as env vars; flags win):
  --host H         SMB server host/IP        (SMB_HOST)
  --share S        share name                (SMB_SHARE)
  --subpath P      subdir in share, "" root  (SMB_SUBPATH)
  --user U         read-only SMB username    (SMB_USER)
  --mount M        local mountpoint          (SMB_MOUNT)
  --passfile F     nsmb credentials file     (SMB_PASSFILE, default ~/.nsmbrc)

example:
  sh $0 publish        --host nas.lan --share repos --subpath vantage --user pkgro
  sh $0 firewall-setup --host nas.lan --share repos --subpath vantage \\
                       --user pkgro --mount /mnt/vantage-repo
USAGE
	exit 2
}

[ $# -ge 1 ] || usage
CMD="$1"; shift

while [ $# -gt 0 ]; do
	case "$1" in
	--host)     SMB_HOST="$2"; shift 2 ;;
	--share)    SMB_SHARE="$2"; shift 2 ;;
	--subpath)  SMB_SUBPATH="$2"; shift 2 ;;
	--user)     SMB_USER="$2"; shift 2 ;;
	--mount)    SMB_MOUNT="$2"; shift 2 ;;
	--passfile) SMB_PASSFILE="$2"; shift 2 ;;
	-h|--help)  usage ;;
	*) echo "error: unknown option: $1" >&2; usage ;;
	esac
done

check_params() {
	for v in SMB_HOST SMB_SHARE SMB_USER; do
		eval "val=\${$v}"
		case "$val" in
		CHANGE-ME*|"")
			flag="$(printf '%s' "${v#SMB_}" | tr '[:upper:]' '[:lower:]')"
			echo "error: $v is not set (pass --${flag} or export $v)" >&2; exit 1 ;;
		esac
	done
}

# subpath joined with a leading slash only when non-empty, trailing stripped
subpath_slash() {
	s="$SMB_SUBPATH"
	s="${s#/}"; s="${s%/}"
	[ -n "$s" ] && printf '/%s' "$s" || printf ''
}

# =============================================================================
# publish — copy the built repo/ onto the SMB share
# =============================================================================
# Runs wherever the share is reachable. We mount the share, mirror repo/ and
# repo.pub into <share>/<subpath>/, then unmount. Works on FreeBSD (mount_smbfs)
# or, if present, uses a plain cp when the share is already mounted at SMB_MOUNT.
do_publish() {
	check_params
	[ -d "$REPO" ] || { echo "error: ${REPO} not found — run build/make-repo.sh first" >&2; exit 1; }
	[ -f "${KEYS}/repo.pub" ] || { echo "error: ${KEYS}/repo.pub not found — run build/make-repo.sh first" >&2; exit 1; }

	sp="$(subpath_slash)"
	dest="${SMB_MOUNT}${sp}"

	# If SMB_MOUNT is already a mounted SMB share, publish straight into it.
	if mount 2>/dev/null | grep -q " on ${SMB_MOUNT} "; then
		echo "==> ${SMB_MOUNT} already mounted; copying into ${dest}"
	else
		echo "==> mounting //${SMB_USER}@${SMB_HOST}/${SMB_SHARE} at ${SMB_MOUNT}"
		ensure_creds
		mkdir -p "$SMB_MOUNT"
		mount_smbfs -N "//${SMB_USER}@${SMB_HOST}/${SMB_SHARE}" "$SMB_MOUNT"
		trap 'umount "$SMB_MOUNT" 2>/dev/null || true' EXIT INT TERM
	fi

	mkdir -p "${dest}/repo"
	echo "==> copying repo/ -> ${dest}/repo"
	cp -R "${REPO}/." "${dest}/repo/"
	echo "==> copying repo.pub -> ${dest}/repo.pub"
	cp "${KEYS}/repo.pub" "${dest}/repo.pub"

	echo
	echo "Published to the SMB share: ${SMB_HOST}/${SMB_SHARE}${sp}/repo"
	echo "Next, on the firewall:"
	echo "  sh build/smb-repo.sh firewall-setup --host ${SMB_HOST} --share ${SMB_SHARE} \\"
	echo "       --subpath '${SMB_SUBPATH}' --user ${SMB_USER} --mount ${SMB_MOUNT}"
}

# =============================================================================
# credentials — a protected ~/.nsmbrc (or /etc/nsmb.conf) so no plaintext in cmds
# =============================================================================
# mount_smbfs reads the password from an nsmbrc section keyed by SERVER:USER
# (both uppercased). -N tells it NOT to prompt, using that stored password.
# We create the file 0600 if missing and leave a placeholder for the user to
# fill the password in by hand — we never write a real password here.
ensure_creds() {
	if [ ! -f "$SMB_PASSFILE" ]; then
		echo "==> creating credentials file ${SMB_PASSFILE} (0600) — EDIT IN THE PASSWORD" >&2
		umask 077
		HOST_UC="$(printf '%s' "$SMB_HOST" | tr '[:lower:]' '[:upper:]')"
		USER_UC="$(printf '%s' "$SMB_USER" | tr '[:lower:]' '[:upper:]')"
		{
			printf '# nsmbrc for the Vantage SMB pkg repo. Mode 0600. Read-only account.\n'
			printf '# Fill in password= below (no quotes). Section key is SERVER:USER, uppercased.\n'
			printf '[default]\n'
			printf '[%s]\n' "$HOST_UC"
			printf '[%s:%s]\n' "$HOST_UC" "$USER_UC"
			printf 'password=CHANGE-ME-smb-password\n'
		} > "$SMB_PASSFILE"
		chmod 0600 "$SMB_PASSFILE"
	fi
	# enforce restrictive perms even if it already existed
	chmod 0600 "$SMB_PASSFILE" 2>/dev/null || true
	if grep -q 'CHANGE-ME-smb-password' "$SMB_PASSFILE" 2>/dev/null; then
		echo "error: ${SMB_PASSFILE} still has the placeholder password — edit it, then rerun" >&2
		exit 1
	fi
}

# =============================================================================
# firewall-setup — mount the share + persist at boot + install repo config
# =============================================================================
# Run as root on OPNsense/FreeBSD.
do_firewall_setup() {
	check_params
	command -v mount_smbfs >/dev/null 2>&1 || { echo "error: mount_smbfs not found — run on OPNsense/FreeBSD" >&2; exit 1; }
	[ "$(id -u)" = "0" ] || echo "warning: not root; mount/boot-hook steps will likely fail" >&2

	sp="$(subpath_slash)"
	mountspec="//${SMB_USER}@${SMB_HOST}/${SMB_SHARE}"
	repo_path="${SMB_MOUNT}${sp}/repo"

	ensure_creds
	mkdir -p "$SMB_MOUNT"

	# mount now (idempotent: skip if already mounted)
	if mount 2>/dev/null | grep -q " on ${SMB_MOUNT} "; then
		echo "==> ${SMB_MOUNT} already mounted"
	else
		echo "==> mounting ${mountspec} at ${SMB_MOUNT}"
		mount_smbfs -N "$mountspec" "$SMB_MOUNT"
	fi

	# boot-persistent mount hook. OPNsense runs rc.syshook.d/start/ hooks late in
	# boot (after networking), so the share's server is reachable. The hook waits
	# briefly for the host, then mounts if not already mounted. Uses the same
	# protected nsmbrc via HOME.
	echo "==> installing boot-persistent mount hook: ${BOOT_HOOK}"
	mkdir -p "$(dirname "$BOOT_HOOK")"
	{
		printf '#!/bin/sh\n'
		printf '# 55-vantage-smb — mount the Vantage SMB pkg repo at boot (networking is up here).\n'
		printf '# Generated by build/smb-repo.sh firewall-setup. Reads password from %s (0600).\n' "$SMB_PASSFILE"
		printf 'set -u\n'
		printf 'MOUNT=%s\n' "$SMB_MOUNT"
		printf 'SPEC=%s\n' "$mountspec"
		printf 'HOST=%s\n' "$SMB_HOST"
		printf 'export HOME=%s\n' "${HOME:-/root}"
		printf 'mount | grep -q " on ${MOUNT} " && exit 0\n'
		printf 'mkdir -p "${MOUNT}"\n'
		printf '# wait up to ~30s for the SMB host to answer (network/DNS may lag at boot)\n'
		printf 'i=0; while [ $i -lt 15 ]; do\n'
		printf '  /sbin/ping -c1 -t2 "${HOST}" >/dev/null 2>&1 && break\n'
		printf '  i=$((i+1)); sleep 2\n'
		printf 'done\n'
		printf '/sbin/mount_smbfs -N "${SPEC}" "${MOUNT}" || logger -t vantage-smb "mount of ${SPEC} failed"\n'
	} > "$BOOT_HOOK"
	chmod 0755 "$BOOT_HOOK"

	# install the public key and the SMB repo config, with the url pointing at
	# the real mountpoint path. Keep signature_type: pubkey.
	if [ -f "${KEYS}/repo.pub" ]; then
		echo "==> installing public key -> ${PKG_REPO_PUB}"
		mkdir -p "$(dirname "$PKG_REPO_PUB")"
		cp "${KEYS}/repo.pub" "$PKG_REPO_PUB"
	elif [ -f "${repo_path}/../repo.pub" ]; then
		echo "==> installing public key from share -> ${PKG_REPO_PUB}"
		cp "${repo_path}/../repo.pub" "$PKG_REPO_PUB"
	else
		echo "warning: repo.pub not found locally or on the share; install it at ${PKG_REPO_PUB} manually" >&2
	fi

	echo "==> writing pkg repo config -> ${PKG_REPO_CONF} (url file://${repo_path})"
	mkdir -p "$(dirname "$PKG_REPO_CONF")"
	{
		printf '# Vantage private pkg repo (SMB-mount variant). Generated by smb-repo.sh.\n'
		printf '# Source template: distrib/vantage-smb.conf. Signature stays pubkey.\n'
		printf 'vantage: {\n'
		printf '  url: "file://%s",\n' "$repo_path"
		printf '  signature_type: "pubkey",\n'
		printf '  pubkey: "%s",\n' "$PKG_REPO_PUB"
		printf '  enabled: yes,\n'
		printf '  priority: 10\n'
		printf '}\n'
	} > "$PKG_REPO_CONF"

	echo
	echo "Firewall configured. The repo is mounted at ${repo_path}."
	echo "Boot persistence: ${BOOT_HOOK} (runs after networking is up)."
	echo
	echo "Install or update now:"
	echo "  pkg update && pkg install os-theme-vantage os-vantage   # first time"
	echo "  pkg update && pkg upgrade                               # later updates"
	echo
	echo "Manual mount fallback (if the share was not mounted before updating):"
	echo "  mount_smbfs -N '${mountspec}' '${SMB_MOUNT}'"
	echo "  umount '${SMB_MOUNT}'    # when done, if you prefer not to leave it mounted"
}

case "$CMD" in
publish)        do_publish ;;
firewall-setup) do_firewall_setup ;;
-h|--help)      usage ;;
*) echo "error: unknown command: $CMD" >&2; usage ;;
esac
