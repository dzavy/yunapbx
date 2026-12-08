# Integration test: YunaPBX backend + real Asterisk on an OpenWrt rootfs.
# Build from the repository root:
#   docker build -f tests/integration/Dockerfile -t yunapbx-it .
#   docker run --rm yunapbx-it
ARG OPENWRT_IMAGE=openwrt/rootfs:x86-64-openwrt-25.12
FROM ${OPENWRT_IMAGE}

# OpenWrt 25.12+ uses apk, older releases opkg.
RUN mkdir -p /var/lock /var/run && \
    PKGS="asterisk asterisk-pjsip asterisk-res-rtp-asterisk asterisk-bridge-simple asterisk-bridge-native-rtp asterisk-bridge-builtin-features asterisk-res-musiconhold asterisk-app-stack asterisk-app-exec asterisk-app-authenticate asterisk-app-directed-pickup asterisk-app-voicemail asterisk-func-db asterisk-func-cut asterisk-func-dialplan asterisk-cdr asterisk-format-wav asterisk-format-gsm asterisk-codec-gsm asterisk-codec-alaw asterisk-codec-ulaw asterisk-codec-g722 asterisk-sounds msmtp ca-bundle ucode ucode-mod-uci ucode-mod-fs" && \
    TEST_PKGS="asterisk-res-clioriginate asterisk-app-milliwatt" && \
    if command -v apk >/dev/null 2>&1; then \
        apk update && apk add $PKGS $TEST_PKGS; \
    else \
        opkg update && opkg install $PKGS $TEST_PKGS; \
    fi

# Same layout as feed/yunapbx/Makefile installs.
COPY feed/yunapbx/files/yunapbx.config        /etc/config/yunapbx
COPY feed/yunapbx/files/yunapbx.init          /etc/init.d/yunapbx
COPY feed/yunapbx/files/yunapbx.uci-defaults  /etc/uci-defaults/90-yunapbx
COPY feed/yunapbx/src/sbin/yunapbx-gen        /usr/sbin/yunapbx-gen
COPY feed/yunapbx/src/yunapbx-gen.uc          /usr/share/yunapbx/yunapbx-gen.uc
COPY feed/yunapbx/src/ucode/yunapbx/          /usr/share/ucode/yunapbx/
COPY tests/integration/run-in-container.sh    /usr/local/bin/run-tests
COPY tests/golden/pbx/config/yunapbx          /usr/local/share/yunapbx-test/pbx.uci
COPY tests/integration/e2e.uci                /usr/local/share/yunapbx-test/e2e.uci
COPY tests/integration/e2e.sh                 /usr/local/bin/e2e
COPY tests/integration/peer/                  /etc/peer/

RUN chmod 0755 /etc/init.d/yunapbx /etc/uci-defaults/90-yunapbx /usr/sbin/yunapbx-gen /usr/local/bin/run-tests /usr/local/bin/e2e

CMD ["/bin/sh", "/usr/local/bin/run-tests"]
