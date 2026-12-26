# Vantage (private fork) — OPNsense theme + maps

A clean, UniFi-OS-style setup for OPNsense, packaged as **two real FreeBSD
plugins** you build and install yourself. This is a private fork of
[UniSense](https://github.com/ox1d3x3/unisense) with **every firewall-, DNS-
and NAT-writing feature removed** — see [`NOTICE.md`](NOTICE.md).

| Package | What it adds | Touches the firewall? |
|---|---|---|
| **os-theme-vantage** | UniFi-OS-style GUI theme (light/dark/auto, 6 accents) | No — pure skin |
| **os-vantage** | Lobby → **Network Map** + **Traffic Map** (read-only) | No — reads only; downloads GeoIP data on a cron |

## Layout

```
plugins/www/os-theme-vantage/       # the theme plugin
plugins/sysutils/os-vantage/        # the maps plugin
  <plugin>/Makefile                 # opnsense/plugins-style metadata
  <plugin>/pkg-descr                # package description
  <plugin>/+POST_INSTALL.post ...   # lifecycle hooks
  <plugin>/src/opnsense/...         # files installed under /usr/local/opnsense
build/build-pkg.sh                  # build .pkg on the firewall (pkg create)
scripts/build-theme.mjs             # recompile the theme SCSS -> build/css (needs Node)
```

## Build and install (on the firewall)

The theme ships with its CSS prebuilt, so you only need `pkg` (always present
on OPNsense). As **root** (console option 8, or SSH):

```sh
# copy this repo onto the firewall, then:
cd opnsense-theme
sh build/build-pkg.sh                 # writes ./dist/os-theme-vantage-*.pkg and os-vantage-*.pkg

pkg add dist/os-theme-vantage-*.pkg   # install the theme first
pkg add dist/os-vantage-*.pkg         # then the maps
```

Then: **System → Settings → General → Theme → `vantage`**, and reload the
browser (Ctrl+F5). The maps appear under **Lobby → Network Map / Traffic Map**.

> The Traffic Map needs IP-to-country data; `os-vantage` starts that ~40 MB
> background download at install and refreshes it daily (01:00) via a normal
> cron job (System → Settings → Cron, origin "Vantage"). Delete that job to
> stop all outbound traffic.

## Update / uninstall

```sh
pkg delete os-vantage os-theme-vantage   # clean removal (reverts theme, drops cron, clears GeoIP data)
```
To update, rebuild and `pkg add -f dist/<pkg>` the new file.

## Private plugin repo (install & update from the GUI)

Instead of copying `.pkg` files around, host your own signed pkg repository so
OPNsense installs and updates the plugins like any other. On the firewall:

```sh
sh build/make-repo.sh          # builds the pkgs + a signed repo/ + a signing key
```

Then, once:
1. Serve the `repo/` directory over HTTP(S) from anywhere the firewall can reach
   (NAS, a small box, a VPS, or the firewall itself for testing:
   `cd repo && python3 -m http.server 8080`).
2. Install the key and config on the firewall:
   - `repo-keys/repo.pub` → `/usr/local/etc/pkg/repos/vantage.pub`
   - `distrib/vantage.conf` → `/usr/local/etc/pkg/repos/vantage.conf` (edit its `url:`)
3. `pkg update && pkg install os-theme-vantage os-vantage`

Release an update by bumping `PLUGIN_VERSION` in the two Makefiles, re-running
`make-repo.sh`, and re-publishing `repo/`. The firewall then offers the update via
**System → Firmware** (check for updates) or `pkg upgrade`. Keep `repo-keys/repo.key`
private; reuse it across releases so the installed `repo.pub` stays valid.

> Note: already-installed plugins show under installed packages and their updates
> are detected normally. OPNsense's **Firmware → Plugins** discovery grid is driven
> by the official catalog, so your plugins may not appear there as "available to
> install" — install them once by name (step 3); updates then flow through the GUI.

## Hosting the repo on SMB

If you keep the signed `repo/` on an SMB share (e.g. a dedicated "repos" share
on a NAS), there are two routes. Build the `.pkg` files + signed `repo/` with
`build/make-repo.sh` on FreeBSD/OPNsense as usual — that step is unchanged.
Only the *hosting* differs.

**Placeholders** you fill in: `SMB_HOST` (server IP/host), `SMB_SHARE` (share
name), `SMB_SUBPATH` (subdir in the share, or empty for root), `SMB_USER` (a
**read-only** SMB account), `SMB_MOUNT` (local mountpoint on the firewall). The
password is never typed on a command line or stored in a script/config — it
lives only in a `0600` credentials file.

### Route 1 — SMB mount (primary)

`pkg` cannot read `smb://` URLs, so the firewall **mounts the share locally**
and the repo `url:` is a `file://` path at that mountpoint.

1. **Publish** (run where the share is reachable, after `make-repo.sh`):
   ```sh
   sh build/smb-repo.sh publish \
     --host nas.lan --share repos --subpath vantage --user pkgro \
     --mount /mnt/vantage-repo
   ```
   This copies `repo/` and `repo-keys/repo.pub` to `<share>/<subpath>/`. If the
   creds file (`~/.nsmbrc`) is missing it is created `0600` with a placeholder
   password for you to fill in; a read-only account is strongly recommended.

2. **Firewall setup** (run as root on OPNsense):
   ```sh
   sh build/smb-repo.sh firewall-setup \
     --host nas.lan --share repos --subpath vantage --user pkgro \
     --mount /mnt/vantage-repo
   ```
   This mounts the share at `SMB_MOUNT`, installs a **boot-persistent** mount
   hook at `/usr/local/etc/rc.syshook.d/start/55-vantage-smb` (it runs after
   networking is up and waits briefly for the SMB host), installs `repo.pub` to
   `/usr/local/etc/pkg/repos/vantage.pub`, and writes
   `/usr/local/etc/pkg/repos/vantage.conf` with
   `url: "file:///mnt/vantage-repo/vantage/repo"` (keeping
   `signature_type: pubkey`). A template is in [`distrib/vantage-smb.conf`](distrib/vantage-smb.conf).

3. **Install / update** on the firewall:
   ```sh
   pkg update && pkg install os-theme-vantage os-vantage   # first time
   pkg update && pkg upgrade                               # later updates
   ```
   To release an update: bump `PLUGIN_VERSION`, re-run `make-repo.sh`, re-run
   `publish`; the firewall sees it on the next `pkg update`.

   **Manual "mount before updating" fallback** (if the boot hook did not run or
   you unmount between updates):
   ```sh
   mount_smbfs -N '//pkgro@nas.lan/repos' /mnt/vantage-repo
   pkg update && pkg upgrade
   ```

**Credentials & security.** `mount_smbfs -N` reads the password from an `nsmbrc`
section keyed by `SERVER:USER` (uppercased), so nothing is on the command line.
The file (`~/.nsmbrc`, or `/etc/nsmb.conf` for a system-wide one) must be `0600`
and owned by root. Use a **read-only** SMB account so a compromised firewall
cannot write to your repo share. The pkg signature (`pubkey`) still verifies the
catalog regardless of transport — do not disable it.

### Route 2 — HTTP(S) over the same box (simpler, more robust)

If the SMB server can also serve that folder over HTTP(S), skip mounting
entirely: point `distrib/vantage.conf`'s `url:` at `https://nas.lan/vantage`
(the `repo/` directory) and run `pkg update`. No mount, no creds file, no boot
hook, and no dependency on `mount_smbfs` surviving firmware upgrades — just a
URL. Trade-off: you need an HTTP(S) server on the box (and ideally TLS). The
pkg signature protects integrity either way, so plain HTTP on a trusted LAN is
acceptable; HTTPS is better. Prefer this route when available.

## Editing the theme

```sh
npm install            # one-time, pulls `sass`
npm run build          # recompile assets/stylesheets -> build/css
npm run check          # verify build/ is in sync (CI-style)
```
Edit the SCSS under
`plugins/www/os-theme-vantage/src/opnsense/www/themes/vantage/assets/stylesheets/`
(design tokens live in `config/_tokens.scss`), rebuild, then rebuild the pkg.

## Notes & caveats

- **Not from the public plugin repo.** Because these packages aren't in an
  OPNsense firmware repo, a **major firmware upgrade** (e.g. 25.7 → 26.1) can
  drop them; just `pkg add` them again afterwards. Minor updates keep them.
- The Network Map is **read-only** in this fork: no "block device" button, no
  access-point management, no per-device DNS panel (those needed the removed
  Shield/Privacy/profiles code). Topology, per-device traffic, custom
  names/icons and drag-to-arrange all work.
- Licensing: BSD-2-Clause, upstream copyright retained in [`LICENSE`](LICENSE).
