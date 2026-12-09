#!/bin/sh
# Starts what procd would: ubusd, rpcd, Asterisk and uhttpd.
mkdir -p /var/run /var/lock /tmp/luci-indexcache
sh /etc/uci-defaults/90-yunapbx >/dev/null 2>&1
rm -f /etc/uci-defaults/90-yunapbx
cp /usr/local/share/yunapbx-test/pbx.uci /etc/config/yunapbx 2>/dev/null
# A GSM modem trunk (yunapbx-dongle) for the trunk editor and SMS page.
uci -q batch <<UCI
set yunapbx.gsm=trunk
set yunapbx.gsm.name=GSM
set yunapbx.gsm.mode=dongle
set yunapbx.gsm.imei=358123456789012
commit yunapbx
UCI
yunapbx-gen apply >/dev/null 2>&1
# One received SMS, through the script the dialplan runs.
/usr/libexec/yunapbx/sms-in gsm sms +420777000333 "$(ucode -e 'print(b64enc("Hello from GSM"))')"
# A sound for the playback test (smoke.js).
sox_ng -n -r 8000 -c 1 -b 16 /etc/yunapbx/sounds/welcome.wav synth 1 sine 440 2>/dev/null
mkdir -p /var/run/asterisk /var/log/asterisk /var/lib/asterisk /var/spool/asterisk
# Asterisk logs to the system log: ubusd and logd first.
ubusd &
sleep 1
logd -S 256 2>/dev/null &
asterisk
# Package uci-defaults normally run at first boot.
(cd /etc/uci-defaults && for f in *; do [ "$f" = 90-yunapbx ] || sh "./$f" >/dev/null 2>&1; done)
# collectd as luci_statistics starts it (yunapbx-statistics graphs), a value
# every 5 seconds.
uci set luci_statistics.collectd.Interval=5 && uci commit luci_statistics
mkdir -p /var/run/collectd /var/etc
/usr/libexec/stat-genconfig > /var/etc/collectd.conf
ucode /usr/local/bin/fake-system.uc &
rpcd &
# yunapbx-live (a procd instance of /etc/init.d/yunapbx) and a parked call
# for Status -> Telephony.
/usr/libexec/yunapbx/yunapbx-live &
collectd -C /var/etc/collectd.conf -f >/dev/null 2>&1 &
(i=0; until asterisk -rx 'core waitfullybooted' 2>/dev/null | grep -q booted || [ $i -gt 30 ]; do i=$((i+1)); sleep 1; done
 asterisk -rx 'channel originate Local/70@yuna-int application Wait 86400' >/dev/null 2>&1) &
sleep 1
uhttpd -f -h /www -r OpenWrt -x /cgi-bin -u /ubus -t 60 -T 30 -p 0.0.0.0:80
