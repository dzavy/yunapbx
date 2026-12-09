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
	+ca-bundle \
	+ucode +ucode-mod-uci +ucode-mod-fs +rpcd-mod-ucode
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

	$(INSTALL_DIR) $(1)/usr/sbin $(1)/usr/share/yunapbx
	$(INSTALL_BIN) ./src/sbin/yunapbx-gen $(1)/usr/sbin/yunapbx-gen
	$(INSTALL_DATA) ./src/yunapbx-gen.uc $(1)/usr/share/yunapbx/yunapbx-gen.uc

	$(INSTALL_DIR) $(1)/usr/share/ucode/yunapbx
	$(INSTALL_DATA) ./src/ucode/yunapbx/*.uc $(1)/usr/share/ucode/yunapbx/

	$(INSTALL_DIR) $(1)/usr/share/rpcd/ucode
	$(INSTALL_DATA) ./src/rpcd/yunapbx.uc $(1)/usr/share/rpcd/ucode/yunapbx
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
for f in pjsip.conf extensions.conf rtp.conf manager.conf voicemail.conf cdr.conf cdr_custom.conf musiconhold.conf queues.conf confbridge.conf res_parking.conf; do
	[ -f "/etc/asterisk/$$f.yunapbx-orig" ] && mv "/etc/asterisk/$$f.yunapbx-orig" "/etc/asterisk/$$f"
done
exit 0
endef

$(eval $(call BuildPackage,yunapbx))
