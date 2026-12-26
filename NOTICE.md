# NOTICE

This is a **private fork** of [UniSense](https://github.com/ox1d3x3/unisense)
by Ox1d3x3 (BSD 2-Clause). It keeps only the parts that **do not modify the
firewall, DNS or NAT**:

- **os-theme-vantage** — the UniFi-OS-style GUI theme (with local polish).
- **os-vantage** — Lobby → Network Map and Traffic Map (read-only views).

**Intentionally removed from upstream** (they write firewall/DNS/NAT state or
reach external services in ways we didn't want on this network):

- Shield (firewall rules/aliases from threat-intel feeds)
- Privacy (Unbound/AdGuard/Pi-hole/Technitium policy, NAT port-forwards, VIPs)
- Wi-Fi / access-point management, block page + its CA
- Device profiles (bedtime/pause/quarantine), notifications
- The self-updater and dev-logging
- The map's one-click "block/allow device" action (it wrote firewall rules);
  the maps here are strictly read-only.

Upstream copyright and the BSD-2 license are retained in `LICENSE`.
GeoIP data for the Traffic Map (DB-IP Lite, iptoasn.com) is still downloaded
to the firewall on a schedule — that is the only outbound traffic these
plugins make, and it can be disabled by removing the cron job.
