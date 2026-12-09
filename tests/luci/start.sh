#!/bin/sh
# Starts what procd would: ubusd, rpcd, Asterisk and uhttpd.
mkdir -p /var/run /var/lock /tmp/luci-indexcache
sh /etc/uci-defaults/90-yunapbx >/dev/null 2>&1
rm -f /etc/uci-defaults/90-yunapbx
cp /usr/local/share/yunapbx-test/pbx.uci /etc/config/yunapbx 2>/dev/null
yunapbx-gen apply >/dev/null 2>&1
# A sound for the playback test (smoke.js).
sox_ng -n -r 8000 -c 1 -b 16 /etc/yunapbx/sounds/welcome.wav synth 1 sine 440 2>/dev/null
mkdir -p /var/run/asterisk /var/log/asterisk /var/lib/asterisk /var/spool/asterisk
asterisk
# Package uci-defaults normally run at first boot.
(cd /etc/uci-defaults && for f in *; do [ "$f" = 90-yunapbx ] || sh "./$f" >/dev/null 2>&1; done)
ubusd &
sleep 1
ucode /usr/local/bin/fake-system.uc &
rpcd &
sleep 1
uhttpd -f -h /www -r OpenWrt -x /cgi-bin -u /ubus -t 60 -T 30 -p 0.0.0.0:80
