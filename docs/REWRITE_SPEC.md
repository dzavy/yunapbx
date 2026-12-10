# YunaPBX for OpenWrt — Specification

Status: draft v0.2 (LuCI edition). It supersedes v0.1, the standalone-app draft, which is in git history.
Source material: the legacy PHP codebase (fork of Starfish PBX), now on the [`legacy`](https://github.com/dzavy/yunapbx/tree/legacy) branch, in particular `db/sql-full/schema.sql`, `admin/`, `agi/` and `generator/`. User documentation is in [USER_GUIDE.md](USER_GUIDE.md), build and test instructions in [DEVELOPMENT.md](DEVELOPMENT.md).

---

## 1. Product definition

**YunaPBX** turns an OpenWrt router into a small-office PBX that is configured entirely from **LuCI**.

**Context.** OpenWrt ships Asterisk in its telephony feed, but there has been no maintained GUI for it: `luci-app-asterisk` has been deprecated since Asterisk 17. YunaPBX fills that gap.

### 1.1 Decisions already taken

- **Admin only.** The only user is the LuCI administrator. There is no end-user portal. Per-user actions (DND, call forwarding, voicemail) are done **from the phone** with feature codes.
- **OpenWrt only.** There is no standalone web server and no non-OpenWrt support.
- **Configuration lives in UCI.** Asterisk config files are generated from it, and nobody edits them by hand.
- **PJSIP only.**
- **Pure static dialplan.** No AGI and no PHP. Nothing runs per call except Asterisk itself.

### 1.2 Target users and hardware

- **Users:** home labs, small offices (≤ 30 extensions), and branch offices with a SIP trunk and/or a GSM/LTE dongle.
- **Minimum hardware:** 128 MB RAM and 32 MB flash, or extroot. 256 MB RAM is recommended.
- **Storage:** recordings, voicemail, custom sounds and call history **require persistent storage**, either USB or extroot. See §7.

### 1.3 Non-goals

- An end-user portal.
- Multi-tenancy.
- Queues with agent login.
- Fax.
- Billing.
- Phone auto-provisioning (candidate for v2).
- SCCP.
- Running on anything that isn't OpenWrt.

---

## 2. Packaging and architecture

The project ships as two architecture-independent OpenWrt packages. They are published as a signed apk feed on GitHub Pages (built by CI from `master`) that routers add to `/etc/apk/repositories.d/`, usable as a source feed (`src-git`) for buildroots. Submitting the packages to the public OpenWrt feeds is not planned for now.

| Package | Contents | Depends |
|---|---|---|
| `yunapbx` | UCI defaults, procd init script, ucode config generator, rpcd ucode plugin, helper scripts | `asterisk` and the needed `asterisk-*` module packages, `ucode`, `ucode-mod-uci`, `ucode-mod-fs`, `rpcd-mod-ucode` |
| `luci-app-yunapbx` | LuCI JavaScript views, menu, ACL, translations | `yunapbx`, `luci-base` |

The backend is usable without LuCI: edit `/etc/config/yunapbx` with `uci` and run `/etc/init.d/yunapbx reload`. This also makes it testable without a browser.

Optional modules are separate packages, so the base stays small:

- `yunapbx-dongle`: chan_dongle support and SMS.
- `yunapbx-statistics`: graphs over time in luci-app-statistics (§4.5).
- `yunapbx-recording`: call recording with MixMonitor, per phone (`record`: in, out or both). Recordings are WAV files in `<storage>/recordings/YYYY/MM/DD/`, never in RAM or flash; a nightly cron job deletes them after `recording.keep_days` (default 90). They are played from the call history.

Each optional package installs a marker file in `/usr/share/yunapbx/modules/`; the generator renders a module's configuration only when its marker is present, and validation warns about settings for a module that is not installed.

### 2.1 Repository layout (new)

```
feed/
  yunapbx/
    Makefile
    files/
      yunapbx.config          → /etc/config/yunapbx   (defaults)
      yunapbx.init            → /etc/init.d/yunapbx
      yunapbx.uci-defaults    → /etc/uci-defaults/90-yunapbx (first-boot setup)
    src/
      sbin/yunapbx-gen        → /usr/sbin/yunapbx-gen            (sh wrapper, see below)
      yunapbx-gen.uc          → /usr/share/yunapbx/yunapbx-gen.uc (CLI: check/render/apply/revert/report)
      ucode/yunapbx/*.uc      → /usr/share/ucode/yunapbx/        (validate, render, apply, netinfo, asterisk, util)
      rpcd/yunapbx.uc         → /usr/share/rpcd/ucode/yunapbx
  luci-app-yunapbx/
    Makefile                  (include ../../luci.mk)
    htdocs/luci-static/resources/view/yunapbx/*.js
    root/usr/share/luci/menu.d/luci-app-yunapbx.json
    root/usr/share/rpcd/acl.d/luci-app-yunapbx.json
    po/
tests/
  run.sh  bootstrap-host.sh  unit/  golden/<case>/{config,expected}/  errors/<case>/  integration/
```

**Target release:** OpenWrt 25.12 (apk). Older releases are not supported. The host test toolchain is pinned to the ucode, uci and libubox revisions 25.12 ships.

### 2.2 Runtime flow

```
LuCI view (JS) ──uci set/commit──▶ /etc/config/yunapbx
      │                                   │ procd reload trigger
      │                                   ▼
      │                     /etc/init.d/yunapbx reload
      │                       1. ucode generator: validate + render → staging dir
      │                       2. on error: keep last good config, write error report
      │                       3. swap staging → live dir
      │                       4. asterisk -rx "<module> reload" for changed files only
      │
      └──ubus call yunapbx.* ──▶ rpcd ucode plugin
                                  status, last apply result, call log, sound upload,
                                  voicemail list, secret generation, test call
```

**Generated files** (the generator is written directly in ucode, not as `.ut` templates, so output stays exact for golden tests):

- They go to **`/var/etc/yunapbx/`**, which is tmpfs. This avoids flash wear, and the files are regenerated at boot.
- The yunapbx init script must run **before** Asterisk starts. It uses `START=45`; the `asterisk` package uses `START=99`.
- First-boot setup adds `#include /var/etc/yunapbx/<file>.conf` stubs to the Asterisk config files it manages, backing up the originals once.
- The installer also enables the asterisk service by setting `asterisk.general.enabled=1`; the `asterisk` package refuses to start without it.

| Generated file | Contents |
|---|---|
| `pjsip.conf` | transport(s), phone endpoints/auths/aors, trunk registrations/endpoints/identify |
| `tls-<hash>.crt`, `tls-<hash>.key` | copies of the TLS certificate and key (§3.3), 0640 root:asterisk |
| `rtp.conf` | RTP port range |
| `manager.conf` | AMI for `yunapbx-live` (§4.4): localhost only, one user `yunapbx-live` with a random secret (kept across applies, shown masked in LuCI), read `call,agent,system`, write `call,reporting,system` (`system` for the contact and endpoint queries); 0640 root:asterisk |
| `logger.conf` | notices, warnings, errors and security events to syslog (`local0`): `logread`, LuCI's System Log and OpenWrt's remote syslog setting. No log files in RAM; `queue_log` off. |
| `extensions.conf` | full dialplan (§5) |
| `voicemail.conf` | mailboxes, email settings |
| `musiconhold.conf` | MOH classes |
| `confbridge.conf` | conference profiles |
| `queues.conf` | simple queues / ring groups |
| `features.conf` | transfer, parking, pickup codes |
| `cdr*.conf` | call history backend (§6) |
| `dongle.conf` | only with `yunapbx-dongle` |
| `msmtprc` | SMTP account for voicemail e-mail (not an Asterisk file; 0600, owned by `asterisk`) |

Files with secrets (`pjsip.conf`, `voicemail.conf`) are written `0640 root:asterisk`. The permissions are set before any content is written.

### 2.3 Apply semantics and errors

- **LuCI's own Save & Apply** (with its connectivity rollback) is the commit mechanism. No custom staging UI is needed.
- **The generator re-checks every value**, because UCI can be edited outside LuCI. LuCI checking forms client-side is not enough. On any error it **does not touch the live config**. It writes `/var/run/yunapbx/last_apply.json` with status, errors and a timestamp.
- **Error display:** every YunaPBX page calls `ubus yunapbx.last_apply` and shows a red banner if the last apply failed. The banner lists each error with a link to the offending section.
- **Rollback:** the previous good config set is kept in `/var/etc/yunapbx.prev/`. A **"Revert generated config"** action restores it, and it does not change UCI.

---

## 3. UCI data model (`/etc/config/yunapbx`)

### 3.1 Conventions

- **Entities are named sections**, e.g. `config phone 'alice'`. **References use section names**, never numeric IDs.
- **Section names** are `[a-z0-9_]{1,24}`. LuCI generates them from the display name.
- **Order matters** where noted. **Section order in the file is the evaluation order** (rules, IVR actions). LuCI uses sortable `GridSection`s.
- **Lists** use `list` options.
- **Booleans** are `'0'`/`'1'`.

### 3.2 Destinations

A single string format is used wherever a call is sent somewhere. It replaces the legacy mix of `TimeoutExtension varchar`, `CallbackExtension`, `FK_Menu_*`+`FK_Action_*`, `TargetNumber` and so on.

```
phone:<name>        ring a phone (with its DND/forward/voicemail logic)
ringgroup:<name>    ring group / simple queue
ivr:<name>          IVR menu (entry)
voicemail:<name>    a phone's mailbox (optional ':busy' / ':unavail' greeting)
conference:<name>   conference room
external:<number>   dial out through the outgoing routes (all of them, in order)
hangup:<busy|congestion|hangup>
timeswitch:<name>   route by timeframe (§3.12)
```

**Rules for destinations:**

- LuCI provides **one reusable destination widget**: a type dropdown plus a target dropdown.
- The generator resolves every destination to a `Goto()` target.
- A destination that points to a missing section is an **apply error**.
- Deleting a section in LuCI first warns which sections reference it.
- `ringgroup`, `ivr` and `conference` arrive in Phase 2; until then the generator rejects them with an apply error.

### 3.3 Global settings

```
config settings 'settings'
    option country_code        '44'
    option intl_prefix         '00'
    option natl_prefix         '0'
    option timezone            'Europe/London'   # default: system timezone
    option sound_language      'en'
    option storage             '/mnt/usb/yunapbx' # voicemail, recordings, sounds, CDR; empty = volatile (warn)
    option ext_min_len         '3'
    option ext_max_len         '4'
    option sip_message         '1'                # SIP MESSAGE between phones

config sip 'sip'
    option sip_port            '5060'
    option sip_tls_port        ''                 # empty = TLS off
    option tls_cert            ''                 # existing PEM certificate, e.g. from ACME
    option tls_key             ''                 # its PEM private key
    option rtp_start           '10000'
    option rtp_end             '10200'
    option external_address    ''                 # only when the router itself is behind another NAT

config smtp 'smtp'
    option host '' / port '587' / tls '1' / user '' / password '' / from ''

config voicemail 'voicemail'
    option max_msg_secs '180'
    option attach '1'
    option delete_after_email '0'
    option email_subject '…'
    option email_body '…'                         # placeholders: ${VM_NAME} ${VM_DUR} ${VM_MSGNUM} ${VM_MAILBOX} ${VM_CALLERID} ${VM_DATE}
```

**Router network settings are not duplicated.** Interfaces, addresses and firewall rules stay where they are in LuCI (Network → Interfaces / Firewall). YunaPBX reads them:

- **Local networks** (PJSIP `local_net`) are the IPv4 subnets of interfaces that are up and in a firewall zone without masquerading (lan, guest, VPN, …).
- **Behind NAT:** if every WAN address (interfaces in masquerading zones) is private or CGNAT, the router is itself behind another NAT device. YunaPBX then shows a warning until `sip.external_address` is set. This is the one network setting that cannot be detected.
- **Reachability from the internet** is a firewall decision. The SIP settings page links to Network → Firewall; YunaPBX never creates firewall rules.
- **Regeneration:** configuration is regenerated on interface events and on commits of the `firewall` config.

**SIP over TLS.** Setting `sip_tls_port`, `tls_cert` and `tls_key` adds a TLS transport (TLS 1.2). The certificate and key must already be on the router (ACME, uploaded, …); obtaining and renewing them is out of scope. Asterisk runs as `asterisk` and usually can't read the key (ACME keeps it root-only), so apply copies both into the generated files under names that contain a hash of their content. A renewed certificate therefore changes `pjsip.conf`, and the reload rebuilds the transport (`allow_reload`). Renewals are expected to come from OpenWrt's ACME client (package `acme`; certificates in `/etc/ssl/acme/`): yunapbx installs `/etc/hotplug.d/acme/50-yunapbx`, which runs apply on its `issued` and `renewed` events. Apply changes nothing unless the copied files differ, and the hook does nothing while TLS is off. A replaced certificate also restarts Asterisk once no calls are active, because phones' existing TLS connections can't be used after the transport is rebuilt. Certificates from elsewhere need `yunapbx-gen apply` after each renewal. Unreadable or non-PEM files drop TLS and produce a warning. LuCI never shows the key. Phones and trunks choose `transport udp|tls`; `srtp` (SDES) requires TLS, because SDES sends keys in the signalling. PJSIP's endpoint `transport` only applies to requests the PBX sends, so a phone set to TLS could still register over UDP; SRTP then fails, because the PBX requires it.

### 3.4 Phones (legacy `Ext_SipPhones`)

```
config phone 'alice'
    option enabled      '1'
    option number       '201'
    option name         'Alice Smith'
    option secret       '<generated, ≥16 chars>'
    option transport    'udp'          # udp | tls
    option srtp         '0'            # SDES-SRTP, only with tls
    list   codec        'g722'
    list   codec        'alaw'
    option dtmf_mode    'rfc4733'      # rfc4733 | inband | info | auto
    option nat          '1'            # rewrite_contact/rtp_symmetric/force_rport
    option max_contacts '1'
    option cid_name     ''             # internal CID override
    option outbound_cid ''             # external CID override (else trunk/rule CID)
    list   route        'local'        # outgoing rules this phone may use (§3.7); emergency always allowed
    list   pickup_group 'office'       # named call/pickup groups
    option ring_timeout '25'
    option voicemail    '1'
    option vm_pin       '<generated digits>'
    option vm_email     'alice@example.com'
    option allow_forward '1'           # may set call forwarding via feature codes
    option allow_dnd    '1'
    option record       '0'            # with yunapbx-recording: 0 | in | out | both
```

**Defaults section.** A `config phone_defaults 'defaults'` section holds the default values LuCI pre-fills when a phone is created: codecs, DTMF, NAT, routes, voicemail, ring timeout. It replaces the legacy `Templates` tables. It only *stamps* values on creation, so the generator doesn't need inheritance logic.

**Bulk create.** LuCI offers bulk creation from a number range, with generated secrets and PINs.

### 3.5 Trunks (legacy `SipProviders`)

```
config trunk 'provider1'
    option enabled        '1'
    option name           'My SIP Provider'
    option mode           'register'     # register | ip (peer, IP-authenticated)
    option host           'sip.example.com'
    option port           '5060'
    option outbound_proxy ''
    option transport      'udp'          # udp | tls
    option srtp           '0'            # SDES-SRTP, only with tls
    option username       ''
    option auth_user      ''             # if different from username
    option secret         ''
    option expiry         '300'
    list   match          ''             # ip mode: source IPs/CIDRs for 'identify'
    list   codec          'alaw'
    option dtmf_mode      'rfc4733'
    option cid_number     ''             # outbound CID override
    option cid_name       ''
    option cid_method     'from'         # from | pai | rpid  (legacy CallerIDMethod)
    option trust_rpid     '0'
    option from_user      ''             # legacy LocalUser / UserEqPhone / Voicepulse equivalents
    option from_domain    ''
    option user_eq_phone  '0'
    option qualify        '60'           # seconds, 0 = off
    option max_calls      ''             # simultaneous calls, both directions; unset = no limit
    option cid_normalize  '1'            # +CC… / 00CC… → national format (§5.3)
    option inbound        'did'          # did = use incoming routes | dest = send everything to 'inbound_dest'
    option inbound_dest   'ivr:main'
```

**Capacity** (`max_calls`): the channels the provider allows, incoming and outgoing together.
- Every call on a trunk joins `GROUP(yuna-trunk)=<trunk>`: incoming calls in `tr-<trunk>-main`, outgoing ones on the trunk channel (`yuna-predial`).
- An outgoing call skips a trunk whose `GROUP_COUNT` has reached `max_calls` and goes on to the route's next trunk, as if the trunk were unavailable. Incoming calls are not refused; the provider enforces its own limit.
- A GSM modem carries one call; `max_calls` on one is ignored with a warning.
- Status → Telephony and the statistics show the share in use.

**GSM dongles** (`yunapbx-dongle` only) are trunks with `mode 'dongle'`, so routes, emergency numbers and incoming destinations treat them like any trunk:

```
config trunk 'gsm'
    option name           'GSM'
    option mode           'dongle'
    option imei           '358123456789012'   # chan_dongle finds the modem's ports by IMEI
    option rxgain         '0'                 # -20..20
    option txgain         '0'
    option inbound        'dest'              # the DID is the SIM's number, if the network sends it
    option inbound_dest   'phone:alice'
    list   sms_email      'office@example.com'
```

- Calls go out with `Dial(Dongle/<trunk>/<number>,,b(yuna-predial…))`. The network sets the caller ID, so the caller ID options do not apply. When the modem is missing, the route goes on to its next trunk.
- Received SMS and USSD replies go to `sms`/`ussd` in `tr-<trunk>-in`. `/usr/libexec/yunapbx/sms-in` gets the text base64-encoded; only base64 and dial characters reach the shell. It runs as the asterisk user and cannot read UCI, so the generator writes its settings to `/var/etc/yunapbx/yunapbx-sms.json`.
- Every message goes to `<storage or /etc/yunapbx>/sms/sms.log`: JSON lines, mode 0640, cut to the newest 500 lines once it reaches 256 KiB. SMS (not USSD) are also e-mailed to `sms_email` through the voicemail mailer.
- The SMS page lists the log and sends SMS and USSD codes (`dongle sms` / `dongle ussd`, with the text as one quoted CLI argument).
- Forwarding SMS to phones as SIP MESSAGE is not done yet.
- RSSI, operator and status are read live (§6) and never stored.
- Without the package, dongle trunks are disabled with a warning.
- The package adds the asterisk user to group `dialout` (serial ports are `root:dialout 0660`) and restarts Asterisk.

### 3.6 Emergency numbers (legacy `EmergencyNumbers`)

```
config emergency
    option number '112'
    option trunk  'provider1'          # preferred; falls back to any up trunk/dongle
```

**Behaviour:**

- Emergency numbers are reachable from **every** phone.
- They bypass routes, DND, PINs and timeframes.
- They are placed first in every phone context.

### 3.7 Outgoing rules (legacy `OutgoingRules`, `OutgoingCIDRules`)

These are evaluated in section order: the first route whose pattern matches wins, and its trunk list is the failover order (the next trunk is tried only when one is unavailable or congested). Internal numbers are always reachable and need no route; a phone can only dial the external routes listed in its `route` option.

```
config route 'national'
    option name     'National'
    option prefix   '0'                 # dialled number starts with…
    option min_len  '9'                 # digits after the prefix (legacy RestBetweenLow/High)
    option max_len  '10'
    option strip    '0'                 # legacy TrimFront
    option prepend  ''                  # legacy PrependDigits
    list   trunk    'provider1'         # ordered failover list (resolves legacy ProviderType GROUP)
    list   trunk    'dongle1'
    option cid_number ''                # CID for calls using this rule
    option pin      ''                  # optional PIN prompt (e.g. for international)
```

**Caller ID on outgoing calls**, most specific first: the route's `cid_number`, the phone's `outbound_cid` (or its `cid_map` range), the trunk's `cid_number`. It is set only on the outgoing trunk leg (a pre-dial handler sets the connected line), so call history keeps the extension as the source.

**Per-extension DIDs.** Outgoing caller ID per extension (legacy `OutgoingCIDRules`) is handled by:

- `phone.outbound_cid`; and
- an optional `config cid_map` section, which sets `cid_number = prefix + extension + offset` for a range of extensions.

### 3.8 Incoming routing (legacy `IncomingRoutes`, `IncomingRules`)

```
config caller_rule                       # evaluated first, in order
    option match    '0900'              # caller number prefix or exact
    option exact    '0'
    option timeframe ''                 # optional: only active inside this timeframe
    option action   'block'             # block | dest
    option block    'busy'              # busy | congestion | hangup
    option dest     ''

config did
    option trunk    ''                  # empty = any trunk/dongle
    option did      '442071234567'      # single
    option did_end  ''                  # if set: range did..did_end
    option strip    '8'                 # range mapping: strip N digits…
    option add      '0'                 # …add offset → extension number
    option dest     'phone:alice'       # used for single DIDs (ranges map to the resulting extension)
```

After caller rules, the DID is matched. If nothing matches, the call goes to the trunk's `inbound_dest`.

### 3.9 Ring groups / simple queues (subset of legacy `Ext_Queues`)

```
config ringgroup 'sales'
    option number    '600'
    option name      'Sales'
    option strategy  'ringall'          # ringall | rrmemory | leastrecent | fewestcalls | random | linear
    list   member    'alice'
    list   member    'bob'
    option member_timeout '20'
    option timeout   '60'
    option moh       'default'          # empty = ringback
    option announce_position '0'
    option dest_timeout 'voicemail:alice'
    option dest_empty   'voicemail:alice'
```

**Implementation:** Asterisk `Queue()` with static members. Agent login/logout (legacy `Ext_Agent`, `Ext_AgentLogin`) is **out of scope for v1**.

### 3.10 IVR (legacy `IVR_Menus`, `IVR_Options`, `IVR_Actions`, `IVR_Action_Params`)

```
config ivr 'main'
    option number     '700'             # optional: dialable internally
    option name       'Main menu'
    option dial_ext   '1'               # allow dialling extensions directly
    option timeout    '5'
    option retries    '3'
    option sound_invalid ''             # sound name; empty = Asterisk default
    option dest_timeout  'phone:alice'
    option dest_fail     'voicemail:alice'

config ivr_action                       # ordered list of actions run on menu entry
    option ivr   'main'
    option type  'play'
    option sound 'welcome'
    option interruptible '1'

config ivr_option
    option ivr  'main'
    option key  '1'                     # 0-9 * #
    option dest 'ringgroup:sales'
```

**IVR action types.** The legacy action set is reduced to what makes sense without AGI. Every action compiles to dialplan.

| type | options | notes |
|---|---|---|
| `play` | `sound`, `interruptible` | `Background()` or `Playback()` |
| `wait` | `seconds`, `interruptible` | |
| `say_digits` / `say_number` | `value` (literal or `${VAR}`) | |
| `set_var` | `name`, `value` | |
| `set_cid` | `part` (name/number), `mode` (set/prepend/append), `value` | legacy `alter_callerid` |
| `read_digits` | `var`, `max`, `beep` | legacy `record_digits` |
| `if` | `var`, `op` (`=`,`!=`,`<`,`>`), `value`, `dest` | legacy `conditional_clause` |
| `if_time` | `timeframe`, `dest` | legacy `time_clause` |
| `pin` | `pin`, `dest_fail` | legacy `gatekeeper` |
| `goto` | `dest` | legacy `goto_context`, `dial_extension`, `send_to_voicemail` all become this |
| `hangup` | `cause` (normal/busy/congestion) | legacy `hang_up`, `give_busy` |

**Deferred to v2:** `record_sound`, `playback_rec_sound`, `email_rec_sound` (recording a message and emailing it — this needs storage and a mail helper), and `play_digits` (DTMF out).

**Generated dialplan:** one context per menu. Actions run in order, then `WaitExten(timeout)`. Options and the `i`/`t` handlers are generated with a retry counter.

### 3.11 Conferences (legacy `Ext_ConfCenter*`)

```
config conference 'board'
    option number   '800'
    option name     'Board room'
    option pin      ''
    option admin_pin ''
    option moh_when_alone '1'
    option announce_join  '0'
    option wait_for_admin '0'           # legacy NoTalkTillAdmin
    option end_when_admin_leaves '0'    # legacy HangupIfNoAdmin
    option admin_only_talk '0'
```

**Implementation:** ConfBridge. The legacy "conference centre that prompts for a room number" is dropped. Each room has its own number.

### 3.12 Timeframes (legacy `Timeframes`, `Timeframe_Intervals`)

```
config timeframe 'office_hours'
    option name 'Office hours'
    list   interval 'mon-fri 09:00-17:30'
    list   interval 'sat 09:00-12:00'
    list   exclude  '12-25'             # holidays (date or date range, optional year)
    list   exclude  '2027-01-01'
```

**Format and matching:**

- Interval syntax: `<weekday or range> <HH:MM-HH:MM>`, or a date or date range, in **24-hour time**. This drops the legacy AM/PM enum.
- A timeframe matches if any `interval` matches and no `exclude` matches.
- It compiles to `GotoIfTime()`.

**Using a timeframe as a destination.** A time switch is its own section, so destinations never need nesting:

```
config timeswitch 'daynight'
    option timeframe 'office_hours'
    option dest_in   'ivr:main'
    option dest_out  'voicemail:alice'
```

Destinations refer to it as `timeswitch:daynight`. There is deliberately no inline time-based destination syntax.

### 3.13 Sounds and music on hold (legacy `Sound*`, `Moh_*`)

**Sounds:**

- Custom sounds are files in `<storage>/sounds/<lang>/<name>.<fmt>`.
- They are **not stored in UCI**. The list is read from disk by rpcd.
- Uploads go through LuCI's `cgi-upload` into `/tmp`. An rpcd method then validates the file and converts it with `sox` (packaged as `sox_ng` on 25.12) to 8 kHz wav, plus a 16 kHz `wav16` for wideband phones. It generates a safe file name and moves the file into storage.
- **Record by phone:** feature code `*55<name-number>` records a prompt into `custom/<n>`.
- System prompts are those of the installed `asterisk-sounds-*` packages. The legacy sound-packs/folders model is dropped.

**Music on hold** uses `config moh '<name>'`, with options `name`, `random`, and the directory `<storage>/moh/<name>`. Files are uploaded and converted as above. `default` always exists.

### 3.14 Feature codes

Feature codes have built-in defaults and are overridable in `config features 'features'`.

| Code | Function | Legacy equivalent |
|---|---|---|
| `*97` | own voicemail | `FC_Voicemail` |
| `*98` | any voicemail (asks mailbox) | `Ext_Voicemail` |
| `*72<dest>` / `*73` | unconditional forward on/off | `forward_calls` feature |
| `*90<dest>` / `*91` | forward on busy on/off | |
| `*92<dest>` / `*93` | forward on no answer on/off | |
| `*78` / `*79` | DND on/off | |
| `*8` | group pickup (own pickup groups) | `Ext_GroupPickup` |
| `**<ext>` | directed pickup | `FC_DirectedPickup` |
| `*55<n>` | record custom sound n | |
| `70` | parking lot (`features.conf`) | `unpark_calls` feature |
| `*69<ext>` | ChanSpy listen | `FC_CallMonitor`. **Off by default**, enabled per phone with `option can_spy '1'` |

**Storage of runtime state:**

- Forward and DND state is runtime state, stored in **AstDB**, not UCI.
- It survives reboot only if `astdb.sqlite3` lives on persistent storage. Every apply links `/var/lib/asterisk/astdb.sqlite3` (OpenWrt's `astdbdir` is `/var/lib/asterisk`) to `<storage>/db/` (a directory of its own that Asterisk can write, for SQLite's journal), the voicemail spool and the call history directory into `<storage>`, moving anything recorded before the storage was available. If the storage directory is missing (disk not mounted), nothing is linked and LuCI shows a warning.
- LuCI shows this state on the phones page and lets the admin clear it, via rpcd → `asterisk -rx "database del …"`.

---

## 4. LuCI application

### 4.1 Menu (`Services → PBX`)

1. **Overview:**
   - Asterisk running/version;
   - last apply result;
   - phones registered (n/m) and trunk registration states;
   - active calls;
   - storage free space.

   It auto-refreshes with `poll.add`.
2. **Phones:**
   - a grid with number, name, registration status (live), IP and user agent;
   - forward and DND badges;
   - edit in a modal with tabs (General / Media / Routing / Voicemail / Features);
   - bulk create;
   - a "Softphone" button with the account details and a QR code (Grandstream Wave account XML, or a `sip:user:password@host:port` address).
3. **Trunks:** SIP trunks with live registration and latency, and dongles (with the module) with RSSI and operator.
4. **Outgoing rules:** a sortable grid of routes, plus emergency numbers and CID mapping.
5. **Incoming:** caller rules (sortable), DIDs and time switches.
6. **Ring groups.**
7. **IVR:** menu list; editing a menu shows a sortable actions grid and an options grid.
8. **Conferences.**
9. **Timeframes:** an interval editor with weekday checkboxes and time inputs, which writes the compact syntax.
10. **Sounds & MOH:** upload, play in the browser, delete.
11. **Call history:** filterable table (date, phone, trunk, direction, disposition) and CSV export.
12. **Voicemail:**
    - list messages per mailbox (count, date, caller);
    - play or download via `cgi-download`, and delete.
    - Admin access to voicemail is an intentional, documented admin capability.
13. **Settings:** global, SIP (ports, optional public address, detected local networks, links to Network → Interfaces / Firewall), SMTP (with a "send test email" button), voicemail and feature codes.
14. **Diagnostics:**
    - view generated config files (read-only);
    - Asterisk log tail, from `logread` (Asterisk's lines only). This works with logd and with another syslog daemon's `logread` wrapper, such as syslog-ng's; nothing depends on logd;
    - "originate test call to phone X";
    - SIP debug toggle;
    - "revert generated config".

### 4.2 UI requirements

- **Forms:** use `form.Map`/`GridSection`/`TypedSection` and LuCI datatypes for client-side checks. The custom widgets are:
  - a **destination picker**;
  - a **timeframe interval editor**;
  - a **sound picker** (with a play button);
  - **secret fields** with generate and show/hide.
- **Live data** comes only through `rpc.declare` calls into the `yunapbx` ubus object.
- **Strings:** every string is wrapped in `_()` for translation; English comes first.
- **Browsers:** must work in the LuCI-supported browsers and with the default Bootstrap theme, and must not break other themes.

### 4.3 rpcd ubus API (`yunapbx`)

| Method | Returns / does |
|---|---|
| `status` | asterisk up/version, uptime, active channels, storage usage |
| `endpoints` | per phone: registered contacts (IP, UA, RTT), state |
| `trunks` | per trunk: registration state, qualify RTT; per dongle: state, RSSI, operator |
| `last_apply` | contents of `last_apply.json` |
| `revert` | restore previous generated set and reload |
| `generated_files` / `generated_file {name}` | list / read generated configs |
| `runtime_state` / `clear_state {phone,key}` | forward/DND from AstDB |
| `calls {from,to,phone,trunk,direction,limit,offset}` | call history query |
| `voicemail_list {mailbox}` / `voicemail_delete {mailbox,id}` | voicemail management |
| `sounds` / `system_sounds` / `sound_import {name,format}` / `sound_delete {name}` | sound management; imports read the LuCI upload at `/tmp/yunapbx-upload` |
| `moh_list` / `moh_import {class,filename,format}` / `moh_delete {class,file}` | MOH management |
| `gen_secret {kind}` | random SIP secret or numeric PIN |
| `test_email {to}` / `test_call {number}` / `sip_debug {enabled}` | diagnostics; SIP logging switches itself off after 15 minutes |
| `log_tail {log,lines}` | Asterisk log (`messages`) or SIP trace (`sip`) |

**Implementation:**

- Prefer **AMI** over `asterisk -rx` + text parsing where the output format is unstable. Use AMI if a ucode socket module is available on the target; `asterisk -rx` is acceptable for v1.
- AMI is bound to `127.0.0.1` with a random secret generated by the first apply; only `yunapbx-live` (§4.4) uses it.
- The ACL file grants these methods, the `yunapbx` UCI config, and `cgi-io` upload/download only for the YunaPBX storage paths.

### 4.4 Real-time state (`yunapbx-live`, Status → Telephony)

- **Service:** `/usr/libexec/yunapbx/yunapbx-live`, a procd instance of `/etc/init.d/yunapbx`, written in ucode (`socket`, `uloop`, `ubus`).
  - It keeps one AMI connection and reconnects by itself (1–5 s) when Asterisk restarts.
  - AMI events (channels, queues, registrations, device state) only mark the state as stale. The queries of `dashboard.uc` then run again, **at most once a second**, and every 10 s without events (round-trip times and signal strength change without them):
    - `CoreShowChannels`, `QueueStatus`, `ConfbridgeListRooms`, `ParkedCalls`, `ExtensionStateList` (the hints in `yuna-int`), `PJSIPShowRegistrationsOutbound`;
    - `PJSIPShowContacts` (phones), `PJSIPShowEndpoint` for each SIP trunk (its static contact is not in the contact list), `DBGetTree` of family `YUNA` (DND and forwarding), `CoreStatus`, `CoreSettings`;
    - `DongleShowDevices` when there are GSM modems.
  - The configuration is read again after every apply (`/var/run/yunapbx/last_apply.json` changed) and at least once a minute.
  - The last snapshot is served as ubus `yunapbx.live` `snapshot`. LuCI's read-only ACL can call it.
- **Snapshot:**
  - calls grouped by `Linkedid`, without Local channels: from, to (phone, trunk, ring group, conference, parking space, mailbox), state (talking, ringing, dialing, queue, conference, parked, voicemail, ivr…) and duration;
  - phone state from the hints (idle, in use, busy, ringing, on hold, offline); for each registration the address, the phone's software (User-Agent), qualify status and round trip; DND and call forwarding;
  - trunk registration, qualify status and round trip, the calls on each trunk and, with a capacity (`max_calls`; 1 for a GSM modem), the share in use;
  - GSM modems: state, network registration, operator, network mode, signal (RSSI 0–31 → dBm → 0–4 bars; none while the modem is not connected), number, model;
  - Asterisk version, start and last reload time, calls handled since start;
  - ring groups with members, waiting callers and answered/abandoned counts;
  - conferences with participants;
  - parked calls with space and time left.
- **LuCI:** Status → Telephony polls the snapshot every 2 s, and durations count up in the browser in between. The phone list is folded (one summary line) since there can be many phones; it stays open across refreshes once opened. A card on Status → Overview shows the totals, calls today and each modem's signal; it is hidden without permission.
- **Call counters:** the snapshot also has `totals`, the calls that have ended since the service started. Each call is counted once, when it ends, with what was known about it at any point:
  - direction: inbound (from a trunk), outbound (to a trunk) or internal;
  - its trunk;
  - answered (talked to a person) or not.

  Calls shorter than one round of queries (about a second) are not counted.

  `today` counts the same since local midnight. It is kept in `/var/run/yunapbx-live.today.json`, so a restart of the service does not reset it; a reboot does.

### 4.5 Statistics (`yunapbx-statistics`)

Historical graphs reuse luci-app-statistics (collectd + RRD) instead of a second store.

- **Collection:**
  - collectd's exec plugin runs `/usr/libexec/yunapbx/collectd-yunapbx` as `nobody`. An ubus ACL in `/usr/share/acl.d` lets it call `yunapbx.live snapshot` and nothing else.
  - The package's uci-defaults adds the `luci_statistics.yunapbx` exec input and enables the exec plugin; removing the package deletes it again.
  - The collector samples the snapshot once per collectd interval (30 s by default) and prints `PUTVAL` lines (`statistics.uc`). It prints nothing while `yunapbx-live` has no AMI connection, so the graphs show a gap rather than zeros.
- **Values** (collectd plugin `yunapbx`; the plugin instance groups them):

  | Instance | Gauges | Counters (drawn per hour) |
  |---|---|---|
  | `calls` | active, parked | inbound, outbound, internal, answered, unanswered |
  | `phones` | online, busy | |
  | `trunk-<name>` | calls; registered (register mode only); `percent-usage` (with a capacity); rssi in dBm (connected GSM modems) | inbound, outbound |
  | `ringgroup-<name>` | waiting, holdtime | completed, abandoned (Asterisk's queue counters) |
  | `conferences` | participants | |

- **Graphs:** Statistics → Graphs → Telephony. The definition is `statistics/rrdtool/definitions/yunapbx.js`.
- **Packaging:** its own source package, `feed/yunapbx-statistics`. luci-app-statistics and the collectd modules are runtime-only dependencies (`EXTRA_DEPENDS`); as `DEPENDS`, the SDK would build collectd and every module's libraries from source.
- **Why not res_statsd:** the agreed design was dialplan `StatsD()` → collectd statsd, which was rejected after checking OpenWrt 25.12:
  - luci-app-statistics has no statsd plugin and no `Include` of extra collectd configuration;
  - statsd values would all land under plugin `statsd`, with no LuCI graphs for them;
  - the real-time state already exists in `yunapbx-live`.

---

## 5. Dialplan design

### 5.1 Context structure

- `ph-<name>`: each phone's PJSIP `context`. It includes, in this order:
  1. emergency;
  2. feature codes (only those the phone is allowed);
  3. internal extensions;
  4. the phone's routes in route order.
- `int`: all internal numbers (phones, ring groups, IVRs, conferences, parking).
- `route-<name>`: patterns for one outgoing rule. There is one pattern per allowed length (`_<prefix>XXXX…`), as in the legacy generator. It tries the trunks in order with `Dial()`, and continues to the next rule unless `final` is set.
- `tr-<name>-in`: each trunk's inbound context, in this order:
  1. CID normalisation;
  2. caller rules;
  3. DIDs;
  4. the trunk's default destination.

  **Inbound contexts never include route contexts.** This is a toll-fraud guard and is verified by tests.
- `ivr-<name>`, `rg-<name>`, `conf-<name>`, `ts-<name>`: one context per entity.

### 5.2 Ringing a phone

There is one `Gosub(yuna-dial-phone,s,1(<name>))` subroutine. Do not use the deprecated `Macro`. It does, in order:

1. DND check;
2. unconditional forward;
3. recording (if enabled);
4. `Dial(PJSIP/<name>, ring_timeout)`;
5. on BUSY, the busy forward or voicemail;
6. on NOANSWER, the no-answer forward or voicemail.

**Loop guard.** Forwards to external numbers go through the `external:` path with the *forwarding* phone's routes and CID. A forward-hop counter stops loops.

### 5.3 Caller-ID normalisation

This is driven by `settings.country_code`, `intl_prefix` and `natl_prefix`, and is applied to inbound calls from trunks that have `cid_normalize` on:

- `+CCxxx` or `<intl>CCxxx` (own country) → `<natl>xxx`;
- `+yyxxx` (other country) → `<intl>yyxxx`.

This replaces the legacy hard-coded UK macro (`0044`).

### 5.4 Other

- **Hints:** every phone and parking slot gets a hint, for BLF.
- **SIP MESSAGE:** when `settings.sip_message=1`, `msg`-prefixed routing between phones is kept as in the legacy design, and only between phones.
- **Channel variables** are prefixed `YUNA_`. In particular `YUNA_DIR` is set to `in`/`out`/`local` so call history can classify calls.
- **Legacy bugs not to repeat:**
  - incoming-route template using the outgoing-rule variable;
  - hard-coded country code;
  - MixMonitor post-command shelling out to `lame` and `rm`.

---

## 6. Call history

- **Backend:** Asterisk writes CDRs with `cdr_custom` to CSV at `<storage>/cdr/Master.csv`. If the target build has the module, `cdr_sqlite3_custom` is an option instead. CEL is **not** used in v1.
- **Required fields:** `start`, `answer`, `end`, `duration`, `billsec`, `src`, `dst`, `channel`, `dstchannel`, `disposition`, `uniqueid`, `linkedid`, `${YUNA_DIR}`, and the trunk name.
- **Trunks:** `yuna_trunk` is the trunk the call used last. `yuna_in_trunk` is the trunk it came in on. They differ for a call that came in on one trunk and was forwarded out on another (e.g. a GSM call sent to an `external:` destination). The call history shows these as "Forwarded", with both trunks.
- **Format changes:** columns are only ever appended, so lines written before a change still parse; their missing fields read as empty.
- **Reading:** rpcd `calls` reads the file in reverse, then filters and paginates.
- **Rotation:** monthly, done by a cron entry the package installs. Keep N months; the default is 12.
- **No storage:** with no storage configured, CDR goes to `/tmp` with a 1 MB cap, and LuCI shows a "history is volatile" warning.

---

## 7. Storage

Flash wear and RAM are the main constraints on routers.

- `settings.storage` is the root for `voicemail/`, `recordings/`, `sounds/`, `moh/`, `cdr/` and `astdb/`.
- **Asterisk paths:** the installer configures Asterisk's `astspooldir` (voicemail) and `astdbdir` to point there.
- **Default `/var/spool/asterisk` is tmpfs on OpenWrt, which means voicemail is lost on reboot.** LuCI must show a persistent warning until storage is configured.
- **When storage is missing at boot** (e.g. USB not mounted), YunaPBX starts with features that need storage disabled, and reports this on the Overview page. It never fills tmpfs.
- **Backups:** `/etc/config/yunapbx` is included in OpenWrt's backup and sysupgrade automatically. `<storage>` is not, and this is documented. An optional "Backup storage" button creates a tar archive for download.

---

## 8. Security requirements

LuCI handles authentication, sessions and CSRF. YunaPBX is responsible for the rest.

1. **Server-side validation in the generator** for every UCI value. LuCI checks are not sufficient on their own.
   - Each option has a strict pattern: names `[A-Za-z0-9 ._-]`, numbers `[0-9*#+]`, hostnames, CIDRs.
   - Values that could inject Asterisk config (newline, `[`, `;`, `,` and `)` in application arguments) are **rejected**, not escaped.
2. **Secrets:**
   - SIP secrets are generated at ≥ 16 chars, and the extension number is never used as the secret.
   - The generator **refuses** secrets shorter than 12 characters or equal to the username.
   - Voicemail PINs are separate from SIP secrets.
3. **Asterisk exposure:**
   - PJSIP binds to all addresses; reachability is controlled by the OpenWrt firewall, which rejects input from wan by default. YunaPBX never opens ports itself.
   - The SIP settings page explains which ports to open in Network → Firewall for remote phones or providers, and recommends TLS and `ip` mode trunks with `match`.
   - AMI is bound to localhost with a random secret, for `yunapbx-live` only. Its user cannot reach the `system`, `command`, `config` or `originate` write classes.
4. **Toll-fraud guards:**
   - inbound contexts can never reach routes (§5.1), and tests check this;
   - an optional PIN per route (for international routes);
   - a limit on concurrent outbound calls per phone (`GROUP_COUNT`) and globally;
   - Banning addresses after repeated SIP authentication failures is out of scope: that is the router's job, done with OpenWrt's own firewall tools as for any other service.
5. **File handling:**
   - The rpcd file methods accept only temporary files from `cgi-upload` and names generated by the server.
   - They never build paths from user input outside the YunaPBX storage folders.
   - They check file content with `sox`/`file` before conversion.
   - Playback in the browser never exposes the media folders through the ACL: they belong to the asterisk user, and cgi-download follows symbolic links. rpcd `media_fetch` checks the file (strict name, real path inside the folder, regular file) and copies it to a root-only folder, `/tmp/yunapbx-download`, which is the only path the ACL lets LuCI read.
6. **ACL:** a read-only ACL group (`luci-app-yunapbx-ro`) for status pages, and a read-write group for configuration.

---

## 9. Non-functional requirements

| Area | Requirement |
|---|---|
| OpenWrt | Current stable release and the previous one, plus snapshot. Build for the package architectures that have Asterisk in the telephony feed. |
| Asterisk | The version shipped by the targeted OpenWrt branch. The feed master is currently on 23.x; the generator must support the 22 LTS and 23 config syntax. Check the version at runtime and show a warning outside the tested range. |
| Footprint | `yunapbx` + `luci-app-yunapbx` < 300 KB installed, excluding Asterisk. No resident daemon besides Asterisk. |
| Apply time | Generate + reload < 3 s for 30 phones on a MT7621-class router. |
| Robustness | Never leave Asterisk with a half-written config. A failed apply keeps the previous config running. |
| i18n | English first. `.po` files are in the standard LuCI layout. |
| Licence | GPLv2-or-later. Not Apache-2.0 like most LuCI apps, because of legacy-derived code. Confirm this if no legacy code ends up being reused. |

---

## 10. Testing

1. **Generator unit and golden tests** run on the host with `ucode`. Each UCI fixture produces expected `.conf` files. This is the primary test layer, run on every commit.
2. **Validation tests** feed every option with injection payloads (newline, `[`, `;`, `,`, `)`, `${…}`) and assert the apply is rejected.
3. **Integration tests** use the OpenWrt rootfs container image or an x86-64 QEMU image with the packages from the build:
   1. install the packages;
   2. apply the fixture configs;
   3. assert Asterisk loads them with no errors (`dialplan show`, `pjsip show endpoints`);
   4. place calls with SIPp: phone→phone, phone→trunk (a second Asterisk acts as the "provider"), DID→IVR→ring group, no answer→voicemail, blocked caller, emergency bypass, and **inbound call trying an outbound number must fail**.
4. **Build test:** `luci-app-yunapbx` and `yunapbx` must build in the OpenWrt SDK in CI for at least one architecture.
5. **UI smoke test** (optional): Playwright against the container's LuCI. Log in, create a phone, apply, and see it appear in the generated config.

---

## 11. Delivery phases

**Phase 0 — foundation:**
- feed/repo layout, with the PHP code moved aside (later to the `legacy` branch);
- SDK build in CI;
- the init script and generator skeleton with validation, staging, swap, reload and the last-apply report;
- rpcd plugin skeleton;
- LuCI Overview and Settings pages;
- the integration-test container.

**Phase 1 — MVP:**
- phones;
- SIP trunks;
- outgoing rules and emergency numbers;
- DIDs and caller rules;
- timeframes and time switches;
- voicemail with SMTP;
- feature codes for forward, DND, voicemail and pickup;
- call history;
- live status;
- storage handling.

**Phase 2:**
- IVR;
- sounds and MOH upload;
- ring groups;
- conferences;
- parking;
- diagnostics page.

**Phase 3:**
- `yunapbx-dongle` (incl. SMS);
- `yunapbx-recording`;
- softphone QR.

**Follow-ups:** Asterisk logs to syslog; SIP over TLS with an existing certificate; `yunapbx-live` with Status → Telephony; `yunapbx-statistics`.

**Phase 1 is done when:**
- on a fresh OpenWrt image with USB storage, everything is configured only through LuCI;
- two phones call each other;
- a SIP trunk carries inbound and outbound calls;
- a DID routes to a phone during office hours and to voicemail outside them;
- the voicemail email arrives;
- the call shows in call history;
- the integration suite covers all of it.

---

## 12. Open questions

| # | Question | Recommendation |
|---|---|---|
| 1 | Call history store: `cdr_custom` CSV vs `cdr_sqlite3_custom` | CSV for v1. It needs no extra package, and ucode reads it easily. Revisit if filtering gets slow. |
| 2 | Status via AMI or `asterisk -rx` | `asterisk -rx` in v1, and switch to AMI once a ucode socket module is confirmed on the targets |
| 3 | Should the yunapbx init script own starting/reloading Asterisk, or only signal it? | **Decided (Phase 0):** it only reloads a running Asterisk. Boot order is handled by `START=45` vs Asterisk's `START=99`. |
| 4 | Upstream into OpenWrt feeds, or stay a third-party feed | Third-party feed until Phase 2 is stable, then propose upstream |
| 5 | Name | Keep "YunaPBX" (`luci-app-yunapbx`) |

---

## Appendix A — Legacy → new mapping

| Legacy | New | Notes |
|---|---|---|
| `Admins` | — | LuCI/root login |
| `Extensions` + `Ext_SipPhones(+_Codecs,_Features)` | `config phone` | features become boolean options |
| `Ext_Agent`, `Ext_AgentLogin` | — | v2 at earliest |
| `Ext_Queues`, `Ext_Queue_Members` | `config ringgroup` | static members only |
| `Ext_IVR`, `IVR_*` | `config ivr`, `ivr_action`, `ivr_option` | reduced action set |
| `Ext_ConfCenter*` | `config conference` | one number per room |
| `Ext_Virtual` | DID/forward destinations | an alias is a DID or a forward |
| `Ext_Voicemail`, `FC_Voicemail` | feature codes `*97`/`*98` | |
| `Ext_DialTone` (DISA) | — | dropped (toll-fraud risk) |
| `Ext_GroupPickup*`, `FC_DirectedPickup*` | `pickup_group` lists + `*8` / `**` | |
| `FC_CallMonitor*` | `can_spy` + `*69` | off by default |
| `Groups`, `Templates*` | `phone_defaults` | stamp-on-create |
| `SipProviders*` | `config trunk` | |
| `Dongles*` | `config trunk` with `mode 'dongle'` | module |
| `OutgoingRules`, `*_Rules` | `config route` + `phone.route` list | |
| `OutgoingCIDRules` | `phone.outbound_cid`, `config cid_map` | |
| `EmergencyNumbers` | `config emergency` | |
| `IncomingRules`, `IncomingRoutes` | `config caller_rule`, `config did` | |
| `Timeframes`, `Timeframe_Intervals` | `config timeframe`, `config timeswitch` | 24 h syntax |
| `Sound*` | files under `<storage>/sounds` | no DB model |
| `Moh_*` | `config moh` + files | |
| `RecordingRules*`, `RecordingLog` | `phone.record` + files | module |
| `CDR`, `CEL`, `CallLog*` | CSV CDR + rpcd query | no CEL |
| `*_Status` tables | live via rpcd | |
| `Codecs`, `DTMFModes`, `NATTypes`, `RingStrategies`, `Features` | fixed value lists in LuCI | |
| `Settings` | `settings`, `network`, `smtp`, `voicemail`, `features` sections | |
| `Backups`, `Version` | OpenWrt backup / package version | |
