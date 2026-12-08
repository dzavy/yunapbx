# SPDX-License-Identifier: GPL-2.0-or-later

include $(TOPDIR)/rules.mk

LUCI_TITLE:=LuCI support for YunaPBX
LUCI_DEPENDS:=+luci-base +yunapbx
LUCI_PKGARCH:=all

PKG_LICENSE:=GPL-2.0-or-later

# In a third-party feed luci.mk comes from the luci feed.
include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
