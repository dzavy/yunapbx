# SPDX-License-Identifier: GPL-2.0-or-later

include $(TOPDIR)/rules.mk

PKG_NAME:=yunapbx
PKG_VERSION:=0.0.1
PKG_RELEASE:=1

PKG_LICENSE:=GPL-2.0-or-later
PKG_LICENSE_FILES:=

include $(INCLUDE_DIR)/package.mk

define Package/yunapbx
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=Telephony
  TITLE:=YunaPBX Asterisk configuration generator
  # Package names checked against the telephony feed (Asterisk 23.x).
  DEPENDS:= \
	+asterisk \
	+asterisk-pjsip \
	+asterisk-res-rtp-asterisk \
	+asterisk-res-srtp \
	+asterisk-bridge-simple \
	+asterisk-bridge-native-rtp \
	+asterisk-bridge-builtin-features \
	+asterisk-res-musiconhold \
	+asterisk-app-stack \
	+asterisk-app-exec \
	+asterisk-app-authenticate \
	+asterisk-app-directed-pickup \
	+asterisk-app-voicemail \
	+asterisk-app-queue \
	+asterisk-app-confbridge \
	+asterisk-bridge-softmix \
	+asterisk-res-parking \
	+asterisk-app-read \
	+asterisk-app-record \
	+asterisk-res-clioriginate \
	+sox_ng \
	+asterisk-func-db \
	+asterisk-func-cut \
	+asterisk-func-dialplan \
	+asterisk-cdr \
	+asterisk-format-wav \
	+asterisk-format-gsm \
	+asterisk-codec-gsm \
	+asterisk-codec-alaw \
	+asterisk-codec-ulaw \
	+asterisk-codec-g722 \
	+asterisk-sounds \
	+msmtp \
	+qrencode \
	+ca-bundle \
	+ucode +ucode-mod-uci +ucode-mod-fs +rpcd-mod-ucode \
	+ucode-mod-socket +ucode-mod-uloop +ucode-mod-ubus
  PKGARCH:=all
endef

define Package/yunapbx/description
  Generates Asterisk PBX configuration from /etc/config/yunapbx.
  Use luci-app-yunapbx for a web interface.
endef

define Package/yunapbx/conffiles
/etc/config/yunapbx
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/yunapbx/install
	$(INSTALL_DIR) $(1)/etc/config $(1)/etc/init.d $(1)/etc/uci-defaults
	$(INSTALL_CONF) ./files/yunapbx.config $(1)/etc/config/yunapbx
	$(INSTALL_BIN) ./files/yunapbx.init $(1)/etc/init.d/yunapbx
	$(INSTALL_BIN) ./files/yunapbx.uci-defaults $(1)/etc/uci-defaults/90-yunapbx
	$(INSTALL_DIR) $(1)/etc/hotplug.d/acme
	$(INSTALL_DATA) ./files/yunapbx.acme-hotplug $(1)/etc/hotplug.d/acme/50-yunapbx

	$(INSTALL_DIR) $(1)/usr/sbin $(1)/usr/share/yunapbx
	$(INSTALL_BIN) ./src/sbin/yunapbx-gen $(1)/usr/sbin/yunapbx-gen
	$(INSTALL_DATA) ./src/yunapbx-gen.uc $(1)/usr/share/yunapbx/yunapbx-gen.uc

	$(INSTALL_DIR) $(1)/usr/share/ucode/yunapbx
	$(INSTALL_DATA) ./src/ucode/yunapbx/*.uc $(1)/usr/share/ucode/yunapbx/

	$(INSTALL_DIR) $(1)/usr/share/rpcd/ucode
	$(INSTALL_DATA) ./src/rpcd/yunapbx.uc $(1)/usr/share/rpcd/ucode/yunapbx

	$(INSTALL_DIR) $(1)/usr/libexec/yunapbx
	$(INSTALL_BIN) ./src/libexec/yunapbx-live $(1)/usr/libexec/yunapbx/yunapbx-live
endef

define Package/yunapbx/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || /etc/init.d/rpcd reload
exit 0
endef

# Put the original Asterisk files back when the package is removed.
define Package/yunapbx/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
/etc/init.d/yunapbx disable
for f in pjsip.conf extensions.conf rtp.conf manager.conf voicemail.conf cdr.conf cdr_custom.conf musiconhold.conf queues.conf confbridge.conf res_parking.conf dongle.conf logger.conf; do
	[ -f "/etc/asterisk/$$f.yunapbx-orig" ] && mv "/etc/asterisk/$$f.yunapbx-orig" "/etc/asterisk/$$f"
done
exit 0
endef

# --- optional packages ------------------------------------------------------
# Each installs a marker in /usr/share/yunapbx/modules; the generator only
# renders a module's configuration when its marker is there.

define Package/yunapbx-recording
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=Telephony
  TITLE:=YunaPBX call recording
  DEPENDS:=+yunapbx +asterisk-app-mixmonitor +asterisk-func-env
  PKGARCH:=all
endef

define Package/yunapbx-recording/description
  Records calls of the phones set to record, to the storage device.
  Recordings are deleted after a configurable number of days.
endef

define Package/yunapbx-recording/install
	$(INSTALL_DIR) $(1)/usr/share/yunapbx/modules $(1)/etc/uci-defaults
	touch $(1)/usr/share/yunapbx/modules/recording
	$(INSTALL_BIN) ./files/yunapbx-recording.uci-defaults $(1)/etc/uci-defaults/91-yunapbx-recording
endef

# Drop the daily cleanup job; regenerate without recording once removed.
define Package/yunapbx-recording/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
grep -v 'yunapbx-gen cleanup' /etc/crontabs/root > /tmp/yunapbx-crontab 2>/dev/null && \
	cat /tmp/yunapbx-crontab > /etc/crontabs/root
rm -f /tmp/yunapbx-crontab
/etc/init.d/cron restart 2>/dev/null
exit 0
endef

define Package/yunapbx-recording/postrm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || /usr/sbin/yunapbx-gen apply >/dev/null 2>&1
exit 0
endef

define Package/yunapbx-dongle
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=Telephony
  TITLE:=YunaPBX GSM dongle trunks and SMS
  DEPENDS:=+yunapbx +asterisk-chan-dongle +asterisk-app-system +kmod-usb-serial-option +usb-modeswitch
  PKGARCH:=all
endef

define Package/yunapbx-dongle/description
  Use Huawei-style GSM USB modems with voice support (chan_dongle) as
  trunks. Received SMS are logged and can be sent on by e-mail; SMS and
  USSD requests can be sent from the web interface.
endef

define Package/yunapbx-dongle/install
	$(INSTALL_DIR) $(1)/usr/share/yunapbx/modules $(1)/etc/uci-defaults $(1)/usr/libexec/yunapbx
	touch $(1)/usr/share/yunapbx/modules/dongle
	$(INSTALL_BIN) ./src/libexec/sms-in $(1)/usr/libexec/yunapbx/sms-in
	$(INSTALL_BIN) ./files/yunapbx-dongle.uci-defaults $(1)/etc/uci-defaults/92-yunapbx-dongle
endef

# Regenerate without the dongles once removed.
define Package/yunapbx-dongle/postrm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || /usr/sbin/yunapbx-gen apply >/dev/null 2>&1
exit 0
endef

define Package/yunapbx-statistics
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=Telephony
  TITLE:=YunaPBX graphs in luci-app-statistics
  DEPENDS:=+yunapbx +luci-app-statistics +collectd-mod-exec +collectd-mod-rrdtool
  PKGARCH:=all
endef

define Package/yunapbx-statistics/description
  Graphs of calls, phones, trunks, ring groups and conferences over time
  under Statistics -> Graphs -> Telephony. collectd samples what
  yunapbx-live knows (Status -> Telephony) every collectd interval.
endef

define Package/yunapbx-statistics/install
	$(INSTALL_DIR) $(1)/usr/libexec/yunapbx $(1)/etc/uci-defaults $(1)/usr/share/acl.d
	$(INSTALL_BIN) ./src/libexec/collectd-yunapbx $(1)/usr/libexec/yunapbx/collectd-yunapbx
	$(INSTALL_BIN) ./files/yunapbx-statistics.uci-defaults $(1)/etc/uci-defaults/93-yunapbx-statistics
	$(INSTALL_DATA) ./files/statistics/acl.json $(1)/usr/share/acl.d/yunapbx-statistics.json
	$(INSTALL_DIR) $(1)/www/luci-static/resources/statistics/rrdtool/definitions
	$(INSTALL_DATA) ./files/statistics/yunapbx.js $(1)/www/luci-static/resources/statistics/rrdtool/definitions/yunapbx.js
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

$(eval $(call BuildPackage,yunapbx))
$(eval $(call BuildPackage,yunapbx-recording))
$(eval $(call BuildPackage,yunapbx-dongle))
$(eval $(call BuildPackage,yunapbx-statistics))
