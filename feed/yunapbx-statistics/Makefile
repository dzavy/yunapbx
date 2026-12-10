# SPDX-License-Identifier: GPL-2.0-or-later
#
# collectd and luci-app-statistics are only needed on the router, so they
# are runtime dependencies (EXTRA_DEPENDS); as DEPENDS the SDK would build
# collectd with every module from source, with all of yunapbx.

include $(TOPDIR)/rules.mk

PKG_NAME:=yunapbx-statistics
PKG_VERSION:=0.0.1
PKG_RELEASE:=1

PKG_LICENSE:=GPL-2.0-or-later

include $(INCLUDE_DIR)/package.mk

define Package/yunapbx-statistics
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=Telephony
  TITLE:=YunaPBX graphs in luci-app-statistics
  DEPENDS:=+yunapbx
  # Inside the package definition: package.mk resets it per package.
  EXTRA_DEPENDS:=luci-app-statistics (>=0), collectd-mod-exec (>=0), collectd-mod-rrdtool (>=0)
  PKGARCH:=all
endef

define Package/yunapbx-statistics/description
  Graphs of calls, phones, trunks, ring groups and conferences over time
  under Statistics -> Graphs -> Telephony. collectd samples what
  yunapbx-live knows (Status -> Telephony) every collectd interval.
endef

define Package/yunapbx-statistics/install
	$(INSTALL_DIR) $(1)/usr/libexec/yunapbx $(1)/etc/uci-defaults $(1)/usr/share/acl.d
	$(INSTALL_BIN) ./src/collectd-yunapbx $(1)/usr/libexec/yunapbx/collectd-yunapbx
	$(INSTALL_BIN) ./files/yunapbx-statistics.uci-defaults $(1)/etc/uci-defaults/93-yunapbx-statistics
	$(INSTALL_DATA) ./files/acl.json $(1)/usr/share/acl.d/yunapbx-statistics.json
	$(INSTALL_DIR) $(1)/www/luci-static/resources/statistics/rrdtool/definitions
	$(INSTALL_DATA) ./files/yunapbx.js $(1)/www/luci-static/resources/statistics/rrdtool/definitions/yunapbx.js
endef

# ubusd reads its ACLs again on SIGHUP (the collector runs as nobody).
define Package/yunapbx-statistics/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || killall -HUP ubusd 2>/dev/null
exit 0
endef

define Package/yunapbx-statistics/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
uci -q delete luci_statistics.yunapbx && uci commit luci_statistics
/etc/init.d/luci_statistics enabled 2>/dev/null && /etc/init.d/luci_statistics restart >/dev/null 2>&1
exit 0
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Configure
endef

define Build/Compile
endef

$(eval $(call BuildPackage,yunapbx-statistics))
