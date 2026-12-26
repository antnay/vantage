# OPNsense plugin: os-vantage
#
# Lobby > Network Map (read-only) and Traffic Map. A private fork of Vantage
# with all firewall-, DNS- and NAT-writing features removed.
#
# Official build path (FreeBSD build host with the opnsense/plugins tree):
#   place this directory at plugins/sysutils/os-vantage and run `make package`.
# Standalone build path (directly on the firewall): use ../../../build/build-pkg.sh
#
# Install the theme package first (it provides the matching GUI skin):
#   pkg add os-theme-vantage-<ver>.pkg && pkg add os-vantage-<ver>.pkg

PLUGIN_NAME=		vantage
PLUGIN_VERSION=		1.0.0
PLUGIN_COMMENT=		Lobby Network Map and Traffic Map (read-only) for OPNsense
PLUGIN_MAINTAINER=	tadbadgad@gmail.com
PLUGIN_WWW=		https://github.com/ox1d3x3/vantage
PLUGIN_NO_ABI=		yes

.include "../../Mk/plugins.mk"
