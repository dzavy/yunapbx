# YunaPBX user guide

This guide covers installing YunaPBX on an OpenWrt 25.12 router and setting up
phones, a SIP provider and call routing. All pages are under
**Services → PBX** in LuCI. The live dashboard is under **Status → Telephony**.

- [Installing](#installing)
- [How changes are applied](#how-changes-are-applied)
- [First settings](#first-settings)
- [Phones](#phones)
- [Trunks](#trunks)
- [Outgoing calls](#outgoing-calls)
- [Incoming calls](#incoming-calls)
- [Ring groups, conferences, IVR menus and parking](#ring-groups-conferences-ivr-menus-and-parking)
- [Sounds and music on hold](#sounds-and-music-on-hold)
- [Voicemail and e-mail](#voicemail-and-e-mail)
- [Feature codes](#feature-codes)
- [Monitoring](#monitoring)
- [GSM USB modems](#gsm-usb-modems)
- [Call recording](#call-recording)
- [Remote phones, firewall and NAT](#remote-phones-firewall-and-nat)
- [SIP over TLS](#sip-over-tls)
- [Backups and upgrades](#backups-and-upgrades)
- [Troubleshooting](#troubleshooting)
- [Removing YunaPBX](#removing-yunapbx)

## Installing

On the router, as root:

```sh
wget -O /etc/apk/keys/yunapbx.pem https://dzavy.github.io/yunapbx/yunapbx.pem
echo https://dzavy.github.io/yunapbx/25.12/packages.adb >> /etc/apk/repositories.d/customfeeds.list
apk update
apk add luci-app-yunapbx
```

The first command installs the feed's public key, so that apk trusts its
packages. The installation pulls in Asterisk and the modules it needs, and
enables the Asterisk service.

Optional packages, installable at any time:

```sh
apk add yunapbx-recording     # call recording
apk add yunapbx-dongle        # GSM USB modems, SMS
apk add yunapbx-statistics    # graphs in luci-app-statistics
```

YunaPBX takes over these Asterisk files: `pjsip.conf`, `extensions.conf`,
`rtp.conf`, `manager.conf`, `voicemail.conf`, `cdr.conf` and
`cdr_custom.conf`, among others. The originals are kept as `*.yunapbx-orig`
and restored when the package is removed. Don't edit these files by hand: the
next change made in LuCI overwrites them.

## How changes are applied

YunaPBX pages use LuCI's normal **Save & Apply**. On every apply the router:

1. checks the whole configuration;
2. writes the Asterisk configuration files;
3. reloads only the Asterisk modules whose files changed.

Calls in progress are not dropped.

If a check fails, nothing is changed: Asterisk keeps running with the previous
configuration, and every PBX page shows a banner listing the errors. Warnings,
such as "no storage set", don't block the change; they are listed on the
Overview page.

**Services → PBX → Overview** shows the result of the last change and the
generated files, and has a button that restores the previously generated
configuration.

## First settings

Open **Settings → General** first:

- **Country code**, **international prefix** and **national prefix**: used
  to turn incoming caller numbers such as `+44 20…` into the national form
  (`020…`), so that they can be called back as shown.
- **Time zone**: used for timeframes and the call history. Empty means the
  router's time zone.
- **Storage directory**: a directory on a USB drive or extroot, for example
  `/mnt/usb/yunapbx`. Voicemail, call history, recordings, custom sounds and
  the phones' forwarding and do-not-disturb state are kept there. Without it
  they live in RAM and are lost on reboot, and a warning stays visible until
  storage is set. If the drive is missing at boot, the PBX still starts and
  the Overview page says so.
- **Extension length**: the minimum and maximum number of digits of internal
  numbers (default 3 to 4).

## Phones

**Phones** lists every phone with its registration status and address, and
forwarding or do-not-disturb set from the phone. Add a phone with a number, a name and a password. A strong password
is generated for you, and short passwords or the extension number as password
are refused.

The editor's tabs:

- **General**: number, name, password, transport (UDP or TLS), how many
  devices may use the account at once (all of them ring).
- **Media**: codecs, DTMF mode, NAT handling, SRTP (with TLS only).
- **Routing**: the outgoing routes this phone may use, its caller ID on
  outgoing calls, pickup groups, ring timeout.
- **Voicemail**: mailbox on or off, PIN, e-mail address for new messages.
- **Features**: whether the phone may set call forwarding and do-not-disturb,
  call recording (with `yunapbx-recording`).

To set up a phone, use:

| Phone setting | Value |
|---|---|
| SIP server / registrar | the router's LAN address, e.g. `192.168.1.1` |
| Port | `5060` (UDP) or the TLS port, see [SIP over TLS](#sip-over-tls) |
| User name, authentication ID | the extension number |
| Password | the phone's password |

The **Softphone** button shows these details and a QR code that softphones
such as Grandstream Wave can scan. The QR code contains the password: don't
share it.

Phones on the router's local networks (interfaces in firewall zones without
masquerading, for example lan, guest or a VPN) are detected automatically.

## Trunks

A trunk is a connection to the outside world: a SIP provider or a GSM modem.

- **Registration** mode: the PBX logs in to the provider with a user name and
  password. This is what most providers want.
- **IP** mode: the provider sends calls from known addresses and accepts calls
  from the router's address without a login. List the provider's addresses or
  subnets under *Match*.

The tabs:

- **General**: host, port, credentials, transport.
- **Caller ID**: the caller ID sent on outgoing calls and how it is sent
  (`From`, `P-Asserted-Identity` or `Remote-Party-ID`), and normalising
  incoming caller numbers.
- **Incoming calls**: either route calls by the dialled number (see
  [Incoming calls](#incoming-calls)), or send every call on this trunk to one
  destination.
- **Advanced**: codecs, `From` user and domain, keep-alive interval, and
  **Maximum simultaneous calls**. If your provider allows a fixed number
  of channels, set it there: outgoing calls then skip a full trunk and try
  the route's next trunk, and the dashboard shows how much of the capacity is
  in use. Incoming calls are never refused by the PBX; the provider enforces
  its own limit.

## Outgoing calls

Phones can always call each other. To call outside, a phone needs a **route**,
and the route must be listed in the phone's *Routing* tab.

**Outgoing → Routes** are checked from top to bottom; the first one whose
pattern matches the dialled number is used. A route has:

- a **prefix** and a length range, e.g. prefix `0`, 9 to 10 more digits;
- digits to **strip** from the front and digits to **prepend**, if the
  provider wants another format;
- an ordered list of **trunks**: the next trunk is tried only if one is
  unavailable, congested or full;
- an optional **caller ID** and an optional **PIN** (useful for international
  routes).

The caller ID of an outgoing call is the route's caller ID if it has one,
otherwise the phone's (or its range in **Caller ID by extension**), otherwise
the trunk's.

**Emergency numbers** work from every phone, whatever its routes, and bypass
do-not-disturb, PINs and timeframes. They go out on the chosen trunk, or on
any trunk that is up.

## Incoming calls

An incoming call goes through, in order:

1. **Caller rules**: match the caller's number (a prefix or an exact number),
   optionally only within a timeframe, and either block the call (busy,
   congestion or hang up) or send it somewhere.
2. **Dialled numbers (DIDs)**: match the number the caller dialled. A single
   DID goes to a destination. A DID range maps to extensions: for example,
   the range `442071234500` to `442071234599` with *strip 10* sends
   `…34521` to extension `21`, and *add* shifts that number by an offset.
3. The trunk's **incoming destination**, if nothing matched.

A **destination** is any of: a phone, a ring group, an IVR menu, a phone's
voicemail, a conference room, an external number (dialled through the
outgoing routes), a time switch, or hang up / busy / congestion.

**Timeframes** describe periods such as office hours (weekdays and times in
24-hour format, or dates). A **time switch** sends a call to one destination
inside a timeframe and to another outside it.

Inbound calls can never use the outgoing routes, except for an explicit
*external number* destination. This prevents callers from making calls at
your expense.

## Ring groups, conferences, IVR menus and parking

**Groups & conferences**:

- **Ring groups** ring several phones at once or in turn, with music on hold
  while waiting, and a destination for when nobody answers.
- **Conference rooms** each have their own number, an optional PIN and an
  optional admin PIN.
- **Call parking**: park a call by transferring it to the parking number
  (`70` by default), then pick it up from any phone with the number of the
  slot that is announced. It is off by default.

**IVR menus** play a greeting and act on the caller's key presses. Each menu
has a list of actions (play a sound, read digits, check a timeframe or a
value, ask for a PIN, go somewhere, hang up) and options that map keys to
destinations, plus what to do on a wrong key or no key.

## Sounds and music on hold

**Sounds** lists the system prompts and your own sounds. Upload a recording
(it is converted for Asterisk), play it in the browser, or record it from a
phone: dial `*55` followed by the sound's number, speak after the beep and
press `#`.

**Music on hold** classes are sets of music files. The `default` class is
played to callers on hold and in parking; a ring group can play another class
to waiting callers instead of ringing.

Custom sounds and music need the storage directory.

## Voicemail and e-mail

Each phone can have a mailbox with its own PIN. Callers reach it when the
phone is busy, doesn't answer or is in do-not-disturb mode.

- `*97` from a phone opens its own mailbox, `*98` asks for a mailbox number.
- With an e-mail address on the phone and **Settings → E-mail (SMTP)** filled
  in, new messages are sent by e-mail, with the recording attached by
  default. **Settings → Voicemail** sets the maximum message length, the
  subject and text, and whether a message is deleted after it was sent.
- **Diagnostics → Tests** sends a test e-mail.

## Feature codes

Dial these from a phone:

| Code | Function |
|---|---|
| `*97` | own voicemail |
| `*98` | any mailbox (asks for the number) |
| `*72<number>` / `*73` | forward all calls / cancel |
| `*90<number>` / `*91` | forward when busy / cancel |
| `*92<number>` / `*93` | forward when not answered / cancel |
| `*78` / `*79` | do-not-disturb on / off |
| `*8` | pick up a call ringing in one of the phone's pickup groups |
| `**<extension>` | pick up a call ringing at that extension |
| `*55<n>` | record custom sound number n |
| `70` | call parking (when enabled) |

Forwarding and do-not-disturb can be turned off per phone. Their current
state is shown on the **Phones** page, where it can also be cleared, and on
the dashboard.

## Monitoring

- **Status → Telephony** updates live:
  - active calls;
  - phones with their addresses, software, forwarding and do-not-disturb
    (folded, for long lists);
  - trunks with status, latency and capacity in use;
  - GSM modems with signal strength and operator;
  - ring groups, conferences and parked calls;
  - the Asterisk version, uptime and the number of calls today.

  A summary also appears on LuCI's main **Status → Overview** page.
- **Call history** lists calls with date, phones, trunk, direction and
  result, with filters and CSV export. Calls that came in on one trunk and
  were forwarded out on another show both trunks. Recordings are played from
  here.
- **Statistics** (with `yunapbx-statistics`): **Statistics → Graphs →
  Telephony** shows calls, registered phones, trunk usage and GSM signal over
  time.

## GSM USB modems

With `yunapbx-dongle`, a GSM/LTE USB modem supported by chan_dongle (with
voice firmware) becomes a trunk:

1. Plug in the modem and add a trunk with mode **GSM USB modem** and the modem's
   IMEI.
2. Use the trunk in routes like any other. The mobile network sets the caller
   ID, so the caller ID options don't apply. A modem carries one call at a
   time.
3. Set where incoming calls go: the network usually doesn't send the dialled
   number, so a single destination is typical.

Received SMS appear on the **SMS** page and can be e-mailed to the addresses
listed on the trunk. The same page sends SMS and USSD codes (for example
`*100#` for the balance); USSD replies appear in the list.

## Call recording

With `yunapbx-recording`, choose per phone whether incoming, outgoing or all
calls are recorded. Recordings are stored in the storage directory, never in
RAM or flash, are played from the call history, and are deleted after the
number of days set in **Settings → Call recording** (90 by default).

Check the law where you are: recording calls usually requires telling the
other party.

## Remote phones, firewall and NAT

YunaPBX never changes the firewall. Phones on the router's local networks
work without any firewall change. For phones outside, or providers that send
calls without a registration, open in **Network → Firewall**, from the WAN
zone:

- the SIP port (UDP `5060`, or the TLS port), and
- the RTP port range (UDP `10000`–`10200` by default),

and preferably allow only the addresses that need them. Use TLS for remote
phones.

If the router itself is behind another NAT device (its WAN address is a
private or carrier-grade NAT address), set the public address in
**Settings → SIP → Public address**. YunaPBX warns when it detects this
case.

Banning addresses after failed login attempts is not part of YunaPBX: use
OpenWrt's own firewall tools, as for any other service.

## SIP over TLS

TLS encrypts the signalling; with it, phones and trunks can also use SRTP to
encrypt the audio.

1. Get a certificate for the router's name onto the router, for example with
   OpenWrt's ACME client (`luci-app-acme`), which stores it in
   `/etc/ssl/acme/`.
2. In **Settings → SIP**, set the TLS port (usually `5061`) and the paths of
   the certificate and its private key.
3. Set the phones (and trunks) that should use it to transport **TLS**, and
   optionally turn on SRTP.

Certificates renewed by the ACME client are picked up automatically; Asterisk
restarts once no call is active, so phones reconnect with the new
certificate. A certificate renewed in another way needs `yunapbx-gen apply`
on the router afterwards.

## Backups and upgrades

- The PBX configuration is `/etc/config/yunapbx`. It is included in
  **System → Backup / Flash Firmware** backups and kept across sysupgrades.
- The storage directory (voicemail, history, recordings, sounds) is **not**
  in those backups. Copy it separately.
- A sysupgrade replaces the installed packages. Afterwards, repeat the
  [installation](#installing) commands (skip the feed line if
  `/etc/apk/repositories.d/customfeeds.list` still lists it) and the optional
  packages you use. The configuration from the backup is applied on install.

- `apk upgrade` installs new YunaPBX releases.

## Troubleshooting

**Diagnostics** has:

- the Asterisk log (Asterisk's lines from `logread`);
- a test call to a phone;
- a SIP debug switch, which logs SIP messages; turn it off afterwards;
- a test e-mail.

Asterisk logs to the system log, so Asterisk's messages also appear in
**Status → System Log**, and are sent to a remote syslog server if one is
configured in **System → System → Logging**.

Common problems:

| Problem | Check |
|---|---|
| A phone doesn't register | Number and password; the phone uses the router's LAN address and port; the Asterisk log shows failed logins. |
| Calls connect but there is no audio, or audio in one direction | NAT: the phone's *NAT* option, **Settings → SIP → Public address** when the router is behind another NAT, and the RTP port range in the firewall for remote phones. |
| A trunk shows as unreachable | Host and port; the provider's latency on the dashboard; for IP mode, that the provider's addresses are in *Match*. |
| Outgoing calls fail | The phone's *Routing* tab lists the route; the route's pattern matches the number as dialled; the trunk is registered and not full. |
| A change doesn't take effect | The red banner on PBX pages, or **Overview → Last configuration change**. |
| Voicemail is lost after reboot | Storage directory not set, or the drive was not mounted. |

On the command line:

```sh
yunapbx-gen check      # check /etc/config/yunapbx, print errors and warnings as JSON
yunapbx-gen apply      # check and apply the configuration (what Save & Apply runs)
yunapbx-gen report     # the result of the last apply
yunapbx-gen revert     # restore the previously generated configuration
asterisk -rx 'pjsip show endpoints'
logread -e asterisk
```

The configuration can also be changed with `uci` and applied with
`/etc/init.d/yunapbx reload`. The UCI options are described in the
[specification](REWRITE_SPEC.md#3-uci-data-model-etcconfigyunapbx).

## Removing YunaPBX

Remove the optional packages first, then:

```sh
apk del luci-app-yunapbx yunapbx
```

The original Asterisk configuration files are restored. `/etc/config/yunapbx`
and the storage directory are kept.
