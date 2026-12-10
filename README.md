# YunaPBX

A small-office phone system for OpenWrt routers. YunaPBX configures
[Asterisk](https://www.asterisk.org/) entirely from LuCI, the router's web
interface. You never edit an Asterisk configuration file.

It is meant for home labs, small offices (up to about 30 phones) and branch
offices with a SIP provider and/or a GSM USB modem.

## Features

- **Phones:** SIP desk phones and softphones, with a QR code for setting up a
  softphone, live registration status, voicemail with e-mail,
  call forwarding and do-not-disturb from the phone.
- **Trunks:** SIP providers (registration or IP-authenticated), optional
  channel limit per trunk, latency and reachability checks. With
  `yunapbx-dongle`, GSM USB modems as trunks, with SMS and USSD.
- **Outgoing calls:** routes by number pattern, ordered failover between
  trunks, caller ID per route, phone or extension range, optional PIN,
  emergency numbers that always work.
- **Incoming calls:** dialled numbers (DIDs and DID ranges), caller rules
  (block or redirect), timeframes and time switches for office hours.
- **Call handling:** IVR menus, ring groups, conference rooms, call parking,
  call pickup, custom sounds and music on hold (upload, or record from a
  phone).
- **Monitoring:** call history with CSV export, a live Status → Telephony
  dashboard (calls, phones, trunk usage, GSM signal), a diagnostics page, and
  with `yunapbx-statistics`, graphs over time.
- **Security:** SIP over TLS with SRTP, generated strong passwords, inbound
  calls can never reach outgoing routes, and every setting is checked on the
  router before Asterisk sees it.
- **Safe changes:** a change that fails validation or that Asterisk rejects is
  not applied. The previous working configuration stays active and the error
  is shown in LuCI.

## Requirements

- OpenWrt **25.12** (apk). Earlier releases are not supported.
- 128 MB RAM and 32 MB flash at least; 256 MB RAM is recommended.
- A USB drive or extroot for voicemail, call history, recordings and custom
  sounds. Without one, these are kept in RAM and lost on reboot.

## Installation

The packages don't depend on the router's architecture, so one feed serves
every router. On the router, as root:

```sh
wget -O /etc/apk/keys/yunapbx.pem https://dzavy.github.io/yunapbx/yunapbx.pem
echo https://dzavy.github.io/yunapbx/25.12/packages.adb >> /etc/apk/repositories.d/customfeeds.list
apk update
apk add luci-app-yunapbx
```

Then open **Services → PBX** in LuCI. The [user guide](docs/USER_GUIDE.md)
walks through the first phone, trunk and routes.

Optional packages:

| Package | Adds |
|---|---|
| `yunapbx-recording` | call recording for selected phones, played from the call history |
| `yunapbx-dongle` | GSM USB modems (chan_dongle) as trunks, with SMS and USSD |
| `yunapbx-statistics` | graphs of calls, phones, trunks, ring groups and conferences in luci-app-statistics |

Updates arrive with `apk upgrade`. The [feed page](https://dzavy.github.io/yunapbx/)
lists the current package versions.

## Documentation

- [User guide](docs/USER_GUIDE.md): setting up and running the PBX.
- [Development](docs/DEVELOPMENT.md): how it works inside, building, testing,
  and maintaining the package feed.
- [Specification](docs/REWRITE_SPEC.md): the full design, including the UCI
  data model and the generated dialplan.

## History

YunaPBX began as a PHP web application, a fork of Starfish PBX. That code is
kept on the [`legacy`](https://github.com/dzavy/yunapbx/tree/legacy) branch
and is no longer maintained.

## License

GPL-2.0-or-later.
