# LuCI smoke test: the integration image plus LuCI and luci-app-yunapbx.
# Build after tests/integration/Dockerfile (tagged yunapbx-it):
#   docker build -f tests/luci/Dockerfile -t yunapbx-luci .
#   docker run --rm -p 8080:80 yunapbx-luci
#   node tests/luci/smoke.js http://127.0.0.1:8080
ARG BASE_IMAGE=yunapbx-it
FROM ${BASE_IMAGE}

RUN PKGS="uhttpd uhttpd-mod-ubus rpcd rpcd-mod-ucode rpcd-mod-luci rpcd-mod-file luci-base luci-mod-admin-full luci-theme-bootstrap ucode-mod-ubus ucode-mod-uloop" && \
    if command -v apk >/dev/null 2>&1; then apk add $PKGS; else opkg install $PKGS; fi

COPY feed/luci-app-yunapbx/htdocs/              /www/
COPY feed/luci-app-yunapbx/root/                /
COPY feed/yunapbx/src/rpcd/yunapbx.uc           /usr/share/rpcd/ucode/yunapbx
COPY tests/luci/start.sh                        /usr/local/bin/start-luci
COPY tests/luci/fake-system.uc                  /usr/local/bin/fake-system.uc

CMD ["/bin/sh", "/usr/local/bin/start-luci"]
