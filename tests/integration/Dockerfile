# Integration test: YunaPBX backend + real Asterisk on an OpenWrt rootfs.
# Build from the repository root:
#   docker build -f tests/integration/Dockerfile -t yunapbx-it .
#   docker run --rm yunapbx-it
ARG OPENWRT_IMAGE=openwrt/rootfs:x86-64-openwrt-25.12
FROM ${OPENWRT_IMAGE}

# Install exactly the dependencies the packages declare (yunapbx and its
# optional yunapbx-* packages), so a dependency missing from the Makefile
# fails these tests instead of a router.
# yunapbx-statistics declares its runtime-only dependencies in EXTRA_DEPENDS.
COPY feed/yunapbx/Makefile /tmp/yunapbx.Makefile
COPY feed/yunapbx-statistics/Makefile /tmp/yunapbx-statistics.Makefile
RUN mkdir -p /var/lock /var/run && \
    PKGS=$( (sed -n '/^define Package\/yunapbx\(-[a-z]*\)\{0,1\}$/,/^endef/p' /tmp/yunapbx.Makefile /tmp/yunapbx-statistics.Makefile \
            | tr ' \t\\' '\n\n\n' | sed -n 's/^+//p'; \
         sed -n 's/^ *EXTRA_DEPENDS:=//p' /tmp/yunapbx-statistics.Makefile | tr ',' '\n' | awk '{ print $1 }') \
        | grep -vx yunapbx | sort -u) && \
    [ -n "$PKGS" ] && echo "package dependencies:" $PKGS && \
    TEST_PKGS="asterisk-res-clioriginate asterisk-app-milliwatt" && \
    apk update && apk add $PKGS $TEST_PKGS && rm /tmp/yunapbx.Makefile /tmp/yunapbx-statistics.Makefile

# Same layout as feed/yunapbx/Makefile installs.
COPY feed/yunapbx/files/yunapbx.config        /etc/config/yunapbx
COPY feed/yunapbx/files/yunapbx.init          /etc/init.d/yunapbx
COPY feed/yunapbx/files/yunapbx.uci-defaults  /etc/uci-defaults/90-yunapbx
COPY feed/yunapbx/files/yunapbx.acme-hotplug  /etc/hotplug.d/acme/50-yunapbx
COPY feed/yunapbx/src/sbin/yunapbx-gen        /usr/sbin/yunapbx-gen
COPY feed/yunapbx/src/yunapbx-gen.uc          /usr/share/yunapbx/yunapbx-gen.uc
COPY feed/yunapbx/src/ucode/yunapbx/          /usr/share/ucode/yunapbx/
COPY tests/integration/run-in-container.sh    /usr/local/bin/run-tests
# What yunapbx-recording and yunapbx-dongle install besides their
# dependencies; the dongle's uci-defaults puts asterisk in group dialout.
COPY feed/yunapbx/src/libexec/sms-in          /usr/libexec/yunapbx/sms-in
COPY feed/yunapbx/src/libexec/yunapbx-live    /usr/libexec/yunapbx/yunapbx-live
# yunapbx-statistics (collectd runs the collector).
COPY feed/yunapbx-statistics/src/collectd-yunapbx /usr/libexec/yunapbx/collectd-yunapbx
COPY feed/yunapbx-statistics/files/yunapbx-statistics.uci-defaults /etc/uci-defaults/93-yunapbx-statistics
COPY feed/yunapbx-statistics/files/acl.json /usr/share/acl.d/yunapbx-statistics.json
COPY feed/yunapbx-statistics/files/yunapbx.js /www/luci-static/resources/statistics/rrdtool/definitions/yunapbx.js
RUN mkdir -p /usr/share/yunapbx/modules && \
    touch /usr/share/yunapbx/modules/recording /usr/share/yunapbx/modules/dongle && \
    . /lib/functions.sh && group_add_user dialout asterisk
COPY tests/golden/pbx/config/yunapbx          /usr/local/share/yunapbx-test/pbx.uci
COPY tests/integration/e2e.uci                /usr/local/share/yunapbx-test/e2e.uci
# Certificate for SIP over TLS, root-only like acme keeps it; renewed.* is
# what a renewal puts there.
COPY tests/integration/tls/                   /etc/yunapbx-test/tls/
COPY tests/integration/e2e.sh                 /usr/local/bin/e2e
COPY tests/integration/peer/                  /etc/peer/

RUN chmod 0600 /etc/yunapbx-test/tls/*.key && chmod 0755 /usr/libexec/yunapbx/sms-in /usr/libexec/yunapbx/yunapbx-live /usr/libexec/yunapbx/collectd-yunapbx /etc/uci-defaults/93-yunapbx-statistics /etc/init.d/yunapbx /etc/uci-defaults/90-yunapbx /usr/sbin/yunapbx-gen /usr/local/bin/run-tests /usr/local/bin/e2e

CMD ["/bin/sh", "/usr/local/bin/run-tests"]
