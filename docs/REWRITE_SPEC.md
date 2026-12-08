# YunaPBX Rewrite — Specification

Status: draft v0.1
Source material: the legacy PHP codebase in this repository (fork of Starfish PBX), in particular `db/sql-full/schema.sql`, `admin/`, `user/`, `agi/` and `generator/`.

This document describes **what** the new YunaPBX must do and the constraints it must respect. It uses the legacy code as a requirements source, not as a design to copy. Where the legacy design is wrong, the spec says so explicitly.

---

## 1. Goals and non-goals

### 1.1 Goals

1. A **small, secure, modern** web UI for configuring an Asterisk PBX for a small office (1–100 extensions).
2. Runs comfortably on **low-end hardware**: a Raspberry Pi, a small VPS, or an OpenWRT-class router with ~256 MB RAM. Single process, no mandatory external database server.
3. **PJSIP only.** `chan_sip` is removed from current Asterisk and is not supported.
4. **The database is the source of truth.** Asterisk config files are generated from it, and nobody edits them by hand.
5. A complete dialplan that is **generated statically**. No PHP/AGI process is spawned per call.
6. Two portals: **admin** (full configuration) and **user** (self-service for an extension owner).
7. GPLv2-compatible licence. The legacy code is GPLv2, so **GPLv2-or-later** is recommended.

### 1.2 Non-goals for v1

- Multi-tenancy.
- Clustering or high availability.
- FreeSWITCH or other engines.
- Billing or rating.
- Phone provisioning (auto-config of handsets). This is a candidate for v2.
- Fax.
- A WebRTC softphone in the UI. This is a candidate for v2 and needs little more than a PJSIP WSS transport.
- Network and time configuration of the host OS. The legacy code did this for OpenWRT only. In v1 it moves to an optional OpenWRT plugin (see §12).

---

## 2. Recommended architecture

These are recommendations. Confirm them in §14 before implementation starts.

| Concern | Recommendation | Rationale |
|---|---|---|
| Backend | **Go**, single static binary | Low RAM, trivial deployment on ARM/MIPS, good AMI/ARI libraries, easy cross-compile for OpenWRT. |
| Storage | **SQLite** (WAL mode) by default; optional PostgreSQL/MySQL | No DB server on small boxes. Asterisk can write CDR/CEL to the same SQLite file or to a separate one. |
| Migrations | Embedded, versioned SQL migrations (e.g. goose/atlas) | Replaces the legacy `Version` table and ad-hoc `install_upgrade_db.php`. |
| UI | Server-rendered HTML + **htmx** + a small CSS framework (e.g. Pico/Simple.css) | No JS build chain and tiny payload. jQuery 1.3 and Smarty go away entirely. |
| Templates | Go `text/template` for Asterisk configs, `html/template` for UI | `html/template` escapes context-aware by default. |
| Asterisk control | **AMI** for reload, status and events; ARI optional later | AMI covers reload, device/registration state and queue status, and is available everywhere. |
| API | JSON REST API under `/api/v1`, used by the UI where helpful and documented with OpenAPI | Enables scripting and future SPA or mobile clients. |

### 2.1 Process layout

```
yunapbx (single binary)
 ├─ HTTP server (admin UI, user UI, REST API)
 ├─ Config generator  → /etc/asterisk/yunapbx/*.conf  (included from the main confs)
 ├─ AMI client        → reloads, live status, event stream
 └─ Background jobs   → recording retention, voicemail cleanup, backups, CDR import if needed
```

### 2.2 Config generation pipeline

This is the core of the product and must be robust.

1. The admin edits entities, which are saved to the DB and mark the config as **dirty**.
2. The UI shows a persistent **"Apply changes"** banner listing the changed entities.
3. On Apply:
   1. Render all managed files into a **staging directory**.
   2. Show a **diff** against the live files (optional preview).
   3. **Validate.** Run every generated file through structural checks. Where possible, also run an Asterisk syntax check, e.g. load the files into a disposable Asterisk in CI or use `asterisk -rx "dialplan reload"` against staging. As a minimum, run golden tests and static validation of references.
   4. **Atomically swap** staging and live (rename the directory or a symlink).
   5. Reload only the affected modules via AMI (`pjsip reload`, `dialplan reload`, `module reload app_queue.so`, etc.).
   6. If a reload fails, **roll back** to the previous files and report the error.
4. Keep the last N applied config sets (default 10) for rollback.

Managed files live in their own directory and are pulled in with `#include` from stub files. YunaPBX never overwrites hand-written Asterisk config.

| File | Contents |
|---|---|
| `pjsip.conf` | transports, phone endpoints/auths/aors, trunk registrations/endpoints/identify |
| `extensions.conf` | full dialplan (see §6) |
| `queues.conf` | queues and static members |
| `confbridge.conf` | bridge/user/menu profiles |
| `voicemail.conf` | mailboxes, email settings |
| `musiconhold.conf` | MOH classes |
| `dongle.conf` | chan_dongle devices (optional module) |
| `features.conf` | feature codes, parking |
| `cdr*.conf` / `cel*.conf` | CDR/CEL backend config |

---

## 3. Domain model

The legacy schema has 78 tables. The model below keeps the domain concepts, fixes the structural problems, and drops what was redundant.

### 3.1 Cross-cutting rules

- Every table has `id INTEGER PRIMARY KEY`, `created_at` and `updated_at`. There are no `PK_`/`FK_` naming prefixes and no MyISAM-style missing foreign keys: all FKs are declared with `ON DELETE` behaviour.
- Times are stored in UTC, and the system has one configured IANA timezone.
- Lookup tables such as `Codecs`, `DTMFModes`, `NATTypes` and `RingStrategies` become **enums in code**. They are fixed by Asterisk and not user data.
- The legacy pattern `*_Editable` (`Name_Editable`, `Password_Editable`, `Email_Editable`) becomes a single **user-permissions** set on the extension (§3.3).

### 3.2 Destinations (new, unifying concept)

The legacy code points at "where a call goes" in at least six inconsistent ways. Examples: `TimeoutExtension varchar(20)`, `CallbackExtension`, `FK_Menu_Invalid` + `FK_Action_Invalid`, `Extension varchar(10)` in routes, and `TargetNumber`.

The new model uses a single typed **Destination**, stored as `(dest_type, dest_id, dest_data)`:

| dest_type | dest_id refers to | dest_data |
|---|---|---|
| `extension` | any extension (phone, queue, IVR, voicemail, conference, …) | — |
| `ivr_menu` | IVR menu | optional entry action |
| `voicemail` | extension's mailbox | `unavail` / `busy` greeting |
| `external` | — | E.164 or dial string, routed through outgoing rules |
| `hangup` | — | `hangup` / `busy` / `congestion` |
| `timeframe_switch` | timeframe | destination when matched, destination when not matched |

Every place that sends a call somewhere uses a Destination. This includes IVR options and timeouts, queue overflow, incoming routes, trunk fallbacks, forwarding, and the operator extension. The generator resolves each Destination to a `Goto()` target, and the UI offers one consistent picker.

### 3.3 Extensions

`extensions` is the shared table: `number` (unique, digits only), `name`, `kind`, `ivr_dialable` (callable from IVR "extension dialing"), `is_feature_code`.

Each kind has a 1:1 detail table:

| Kind | Legacy table | Purpose / key fields |
|---|---|---|
| `phone` | `Ext_SipPhones` | PJSIP endpoint. SIP secret (generated, ≥ 16 chars), web/voicemail PIN (separate), email, DTMF mode, NAT profile, codecs (ordered), template, outgoing-rule set, feature flags, CID override, max contacts, recording policy. |
| `agent` | `Ext_Agent` | A person who logs into queues from any phone. Same personal fields as a phone, without a device. |
| `agent_login` | `Ext_AgentLogin` | Feature extension to log in or out of queues: require password, toggle mode, ask for agent number. |
| `queue` | `Ext_Queues` | See §3.8. |
| `ivr` | `Ext_IVR` | Entry point into an IVR menu (menu + optional start action). |
| `voicemail` | `Ext_Voicemail` | Voicemail access ("main voicemail"): require PIN. |
| `conference` | `Ext_ConfCenter` | Conference centre: invalid-retry count, transfer-on-fail destination. Rooms in §3.9. |
| `virtual` | `Ext_Virtual` | Alias or forward: internal target extension **or** external number (a Destination). |
| `dial_tone` | `Ext_DialTone` | DISA: PIN-protected outside dial tone (**must** require PIN and be rate-limited). |
| `group_pickup` | `Ext_GroupPickup` | Pick up a ringing call within a set of members/groups, with admins who may use it. |
| `directed_pickup` | `FC_DirectedPickup` | Feature code: `*8<ext>`-style pickup, with ACL of who may pick up whom. |
| `call_monitor` | `FC_CallMonitor` | Feature code: listen/whisper/barge via ChanSpy, with ACL of monitors vs. monitored. |
| `voicemail_fc` | `FC_Voicemail` | Feature code to reach your own mailbox directly. |

**User-editable permissions** per phone/agent replace `*_Editable`: `can_edit_name`, `can_edit_pin`, `can_edit_email`, `can_use_web_portal` (the legacy feature `web_tool_access`).

**Per-extension features** (legacy `Features` table): `voicemail`, `block_calls`, `forward_calls`, `voicemail_forwarding` (email), `web_tool_access`, `unpark_calls`. Store them as booleans or a bitset on the phone/agent, not as a join table.

### 3.4 Groups and templates

- **Group** (`Groups`, `Extension_Groups`): a named set of extensions. Used by recording rules, pickup/monitor ACLs, and outgoing rules (rules may target a "group" of trunks — see §3.6; the legacy `ProviderType='GROUP'` is ambiguous, see §14).
- **Template** (`Templates` + `Template_*`): a named profile with defaults for new phones. It covers NAT, DTMF, codecs, features, outgoing-rule set, groups, IVR-dialable and permissions.
  - **Decision needed:** does a template *stamp* values on creation (legacy behaviour), or is it *live-linked* so phones inherit later changes? Recommendation: live-linked, with per-field override.

### 3.5 Trunks

**SIP trunk** (legacy `SipProviders`):

| Field group | Fields |
|---|---|
| Identity | name, mode `register` (provider) or `peer` (IP-authenticated, legacy `HostType`) |
| Network | host, port, outbound proxy, transport (UDP/TCP/TLS) |
| Auth | username, auth user, secret, registration expiry |
| Caller ID | CID override (name, number), CID method: From / P-Asserted-Identity / Remote-Party-ID |
| Media | codecs (ordered), DTMF mode, direct media (replaces `Reinvite`), jitterbuffer, early media |
| Inbound | `identify` match IPs (for peer mode), "trust remote party id" (legacy `AlwaysTrust`), apply incoming rules (bool), default inbound Destination (legacy `CallbackExtension`) |
| Health | qualify on/off and frequency |
| Misc | `user=phone`, send from-user/from-domain overrides. The legacy `Voicepulse`, `LocalAddrFrom` and `LocalUser` flags map to PJSIP `from_user`/`from_domain` and are reviewed per field. |

**GSM dongle** (legacy `Dongles`, optional module): name, IMEI, IMSI, MSISDN, default inbound Destination, apply incoming rules, SMS enabled. Status comes live from AMI and is not stored in a table.

### 3.6 Outbound routing

**Outgoing rule** (legacy `OutgoingRules`), evaluated in `order`:

| Field | Meaning |
|---|---|
| `name` | label |
| `prefix` | dialled digits must start with this (legacy `BeginWith`) |
| `min_len` / `max_len` | number of digits **after** the prefix (legacy `RestBetweenLow/High`) |
| `strip` | digits removed from the front (legacy `TrimFront`) |
| `prepend` | digits added in front (legacy `PrependDigits`) |
| `target` | internal extensions, a SIP trunk, a dongle, or an ordered **trunk list** for failover |
| `final` | stop evaluating further rules if the call fails on this one |
| `protected` | system rule (e.g. emergency) that users cannot delete |

The generator emits dialplan patterns with an explicit length (`_<prefix>XXXX…`), one per length, as the legacy code did.

- **Rule sets:** phones, templates and trunks reference a set of outgoing rules (legacy `Extension_Rules`, `Template_Rules`, `SipProvider_Rules`). The trunk set applies to calls arriving from that trunk when incoming rules are off.
- **Emergency numbers** (`EmergencyNumbers`): always routable from every phone regardless of rule set, and never blocked by DISA/PIN, call-blocking or timeframes.
- **Outgoing caller-ID rules** (`OutgoingCIDRules`): for an extension or range of extensions, on a given outgoing rule, set CID name/number. The number is either fixed or derived as *prefix + extension + offset* (legacy `Add`/`PrependDigits`), which gives DID-per-extension setups.

### 3.7 Inbound routing

- **Incoming route (DID)** (legacy `IncomingRoutes`):
  - Matches on: trunk (any / specific SIP / specific dongle), and a DID either single or as a range `start..end`.
  - Number manipulation: strip N leading digits and add an offset (maps DID ranges onto extension ranges).
  - Then sends the call to a Destination.
- **Incoming rule** (legacy `IncomingRules`), evaluated in order before DID routing:
  - Matches on caller ID by exact number or prefix, optionally only within a timeframe.
  - Action is `transfer` to a Destination, or `block` with busy / congestion / hangup.
  - This is the global blocklist/allowlist.
- **Caller-ID normalisation**, configurable per trunk and replacing the legacy hard-coded UK `macro-fix-international-code`:
  - `+` → international prefix.
  - Strip own country code → national prefix.
  - Country and prefixes come from system settings.

### 3.8 Queues and agents (legacy `Ext_Queues`, `Ext_Queue_Members`)

- **Strategy:** ringall, rrmemory, leastrecent, fewestcalls, random. Add `linear` and `wrandom`, which modern Asterisk also supports.
- **Ringing behaviour:** ring-in-use, member ring time, retry wait, wrap-up time, max length, timeout.
- **Overflow destinations:** timeout, join-empty, max-length, max-cycles, operator (key 0). All are Destinations.
- **Music and announcements:**
  - MOH class, and whether to play MOH (or ringback) while waiting.
  - Position/hold-time announcements and their frequency.
  - Custom announcement sounds (pickup announcement, you-are-next, there-are, calls-waiting, hold-time, minutes, thank-you).
- **Agent call handling:** ack-call (agent must press a key) and missed-calls-allowed before auto-logout.
- **Members:** phones or agents, with order/penalty and "login required" (dynamic) vs. static.
- **Live member status** comes from AMI (`QueueStatus`, `QueueMember*` events). The legacy `*_Status` tables are not used.

### 3.9 Conferences (legacy `Ext_ConfCenter_*`) → ConfBridge

- A conference centre extension prompts for a **room number**.
- **Room settings:** number, owner, admins (extensions), entry sound, MOH when alone, operator/transfer Destination, admins-only-talk, hang up when last admin leaves, mute until admin joins, optional PIN.
- Room owners can edit their rooms from the user portal.

### 3.10 IVR

- **Menu** (legacy `IVR_Menus`):
  - name and description;
  - allow direct extension dialing (only for `ivr_dialable` extensions);
  - digit timeout and retries;
  - three handlers, each a prompt sound plus a Destination: **invalid** input, **timeout**, and **retries exhausted**.
- **Options** (legacy `IVR_Options`): key `0-9`, `*`, `#` → Destination (another menu, or a specific action within a menu).
- **Actions** (legacy `IVR_Actions` + `IVR_Action_Params`) are an **ordered** list per menu. They run on entry and then the menu waits for input.

  Replace the key/value param table with a typed `params JSON` column, validated per action type by the backend. Many params may be a literal **or** a channel variable (the legacy `Var[...]` fields). Model them as `{ "value": "…" }` or `{ "var": "NAME" }`.

| Action type | Params |
|---|---|
| `play_sound` | sound, language, interruptible |
| `wait` | seconds, interruptible |
| `say_digits` | digits (lit/var) |
| `say_number` | number (lit/var) |
| `play_digits` | digits (lit/var), tone duration, gap (DTMF playback) |
| `record_digits` | variable name, max length, beep |
| `record_sound` | variable name (recording path stored in var) |
| `playback_rec_sound` | sound (var) |
| `email_rec_sound` | email address, sound (var) |
| `set_variable` | name, value |
| `alter_callerid` | section (name/number), method (set/prepend/append), text (lit/var) |
| `dial_extension` | extension (lit/var) |
| `send_to_voicemail` | extension (lit/var) |
| `goto_context` | menu, entry action |
| `conditional_clause` | variable, operator, value; Destination if true |
| `time_clause` | timeframe; Destination if inside |
| `gatekeeper` | PIN variable or fixed PIN; continue or fail |
| `give_busy` | — |
| `hang_up` | — |

IVRs compile to **pure dialplan**: one context per menu, with a priority per action. The legacy design ran IVRs in a per-call PHP AGI (`agi/Extension_IVR.php`), and that is explicitly rejected.

The UI should offer an ordered action list with drag-to-reorder. A visual flow view is a v2 nice-to-have.

### 3.11 Timeframes (legacy `Timeframes`, `Timeframe_Intervals`)

- **A timeframe** is a name, optionally owned by an extension so users can manage their own.
- **Each interval** has:
  - an optional date range;
  - an optional weekday range (Mon–Sun, may wrap);
  - an optional time-of-day range in **24-hour `HH:MM`** (legacy stored `"9:00"` + `AM/PM` enum — drop this).
- A timeframe matches if **any** interval matches.
- Timeframes generate `GotoIfTime()` / `IFTIME` conditions in the system timezone.
- **Used by:** incoming rules, IVR time clauses, the `timeframe_switch` Destination, and user call-forwarding schedules.
- **Holidays:** model them as timeframes with date-only intervals. Optional iCal import is a v2 feature.

### 3.12 Sounds and music on hold

- **Sound folders**, **sound entries**, **sound files** per **language**, plus **sound packs** (legacy `SoundFolders/Entries/Files/Languages/Packs`).
  - A *sound entry* is a logical prompt ("welcome"), and it has one file per language.
  - System entries (shipped Asterisk prompts) are read-only, and user entries can be uploaded or recorded.
- **Uploads:**
  - Accept wav/mp3/ogg.
  - Convert server-side (sox/ffmpeg) to formats Asterisk plays natively (`wav` 8 kHz, plus `g722`/`sln16` when wideband is enabled).
  - Enforce size limits.
  - Sanitise filenames (generate them; never trust the client name).
- **Record by phone:** a feature code that records a prompt into a sound entry.
- **MOH groups** (legacy `Moh_Groups`, `Moh_Files`): name, description, volume, ordered or random playback, protected default class. Uploaded files are converted as above.

### 3.13 Voicemail

- **Per-mailbox settings:** PIN, email, attach audio, delete after email, greeting management.
- **Global settings** (legacy `Settings` `Voicemail_*`): from address, operator extension, allow web login, external notify, and email template with placeholders (`%VM_NAME%`, `%VM_DUR%`, `%VM_MSGNUM%`, `%VM_MAILBOX%`, `%VM_CALLERID%`, `%VM_DATE%`, download links).
- **Email delivery** uses SMTP settings in the app (host, port, TLS, auth), and Asterisk's `mailcmd` points at a small helper or at sendmail.
- **One-click email links** (download, mark read, delete) must use **signed, expiring tokens**, not guessable IDs.

### 3.14 Call recording (legacy `RecordingRules*`, `RecordingLog`)

- **A rule** applies to extensions and/or groups, for incoming, outgoing and/or queue calls.
- **The rule's lifetime:** ends after N recordings or at a date; set a minimum length to keep (discard shorter).
- **Retention:** keep at most N recordings or N MB; there is also a backup flag.
- **Storage:** recordings are made by `MixMonitor` into a configured directory and optionally converted to mp3/opus by a background job. The legacy code shells out to `lame` inside MixMonitor, which is a fragile post-command.
- **The recording log** links each recording to its call (linkedid).
- **Access:**
  - Admins see all recordings.
  - Users see recordings of their own calls only, if the feature is enabled.
  - Downloads are authorised and streamed with range support.
- **Legal notice:** optional "this call may be recorded" announcement per rule.

### 3.15 Call log, CDR and CEL

- Asterisk writes **CDR and CEL** to the DB using its own backend (`cdr_adaptive_odbc`/`cdr_sqlite3_custom`, `cel_*`).
- YunaPBX builds a **friendly call log** (legacy `CallLog`, `CallLog_Details`): direction (LOCAL/IN/OUT), caller and callee resolved to extension/trunk/name, duration, billsec, disposition, and an event timeline per call (from CEL, grouped by `linkedid`).
  - Build it on read or with an incremental background job.
  - Do **not** write it from AGI.
- **Admin:** full call log with filters (date, extension, trunk, direction, disposition) and CSV export.
- **User:** own calls only.

### 3.16 System settings (legacy `Settings`)

A typed settings model, not free-form key/value:

- **Network:** external IP/hostname for NAT, local networks, SIP/RTP ports, TLS certificate (ACME support desirable).
- **Locale:** timezone, country, international/national prefixes, default sound language.
- **Voicemail and SMTP** (see §3.13).
- **Agents:** default ack-call and missed-calls-before-logout.
- **Backups** (see §8).

### 3.17 Accounts

- **Admin users** (legacy `Admins`, md5 passwords): username, **argon2id/bcrypt** hash, role (`admin` | `readonly`), optional TOTP 2FA, last login.
- **Extension users** sign into the user portal with **extension number + web PIN/password**. This is separate from the SIP secret and the voicemail PIN. The user portal can be disabled per extension.

---

## 4. Admin portal — functional requirements

The menu mirrors the legacy admin structure (`admin/*.php`). Every list supports search, sort and pagination.

1. **Dashboard / System status:**
   - registered phones (UA, IP, status) and trunk registrations (status, latency);
   - dongles (RSSI, operator);
   - active calls and queue status;
   - disk, CPU, memory and uptime, read from `/proc` and syscalls. No `exec('ifconfig')`.
2. **Extensions:** list grouped by kind, and create using a type picker plus optional template. Edit and delete; delete warns if the extension is referenced by any Destination and blocks it until the references are fixed. Bulk create phones from a CSV or a number range.
3. **Groups.**
4. **Templates.**
5. **Trunks:** SIP and dongles.
6. **Outgoing rules:** ordered, with drag-to-reorder. Also outgoing CID rules and emergency numbers.
7. **Incoming rules and routes.**
8. **IVR:** menus, options and actions.
9. **Queues:** includes a live member and caller view.
10. **Conferences.**
11. **Timeframes.**
12. **Sounds and music on hold.**
13. **Voicemail settings.**
14. **Recording:** rules and log, with a player.
15. **Call log:** includes a details timeline.
16. **Settings.**
17. **Backups:** create, download, restore, schedule.
18. **Admin users.**
19. **Apply changes:** diff, apply and roll back (§2.2).
20. **Audit log:** who changed what and when, for every mutation.

## 5. User portal — functional requirements

From legacy `user/*.php`, plus small additions:

1. Sign in with extension and password.
2. **My account:** change name, email and PINs, subject to the permissions in §3.3. View SIP credentials and connection details, with a QR code for softphones as a v1.1 item.
3. **Voicemail:** list, play in the browser, download, mark read and delete; change greetings.
4. **Call log:** own calls only.
5. **Call forwarding and DND:** unconditional, busy and no-answer destinations, optionally gated by a personal timeframe.
6. **Personal blocklist:** caller numbers/prefixes, if the `block_calls` feature is enabled.
7. **My timeframes.**
8. **My conference rooms:** for owners.
9. **My recordings:** if permitted.

---

## 6. Dialplan design

Requirements for the generated `extensions.conf`:

- **Context-per-entity** naming with stable IDs, as in the legacy design:
  - `ext<id>-in`: calls placed *by* the extension;
  - `ext<id>-out`: calls delivered *to* the extension;
  - `trunk<id>-in`;
  - `rule<id>`;
  - `ivr<id>`;
  - `queue<id>`;
  - and so on.
- **Phones:** each phone's endpoint `context` is its own `ext<id>-in`. That context includes:
  - internal extensions;
  - emergency numbers;
  - feature codes the phone is entitled to;
  - the phone's outgoing-rule contexts, in rule order.

  This gives **per-extension dialing permissions without runtime lookups**.
- **Inbound:** each trunk's inbound context runs CID normalisation, then incoming rules, then DID routes, then the trunk's default Destination.
- **Every extension delivery path** handles, in this order:
  1. DND;
  2. forwarding (unconditional/busy/no-answer, timeframe-aware);
  3. recording rules;
  4. ringing via `Dial()` with a ring timeout;
  5. voicemail on busy or no answer.

  Implement this as a `Gosub` subroutine, not a deprecated `Macro`.
- **SIP MESSAGE** (instant messaging between phones): keep the legacy `msg<number>` → `MessageSend` routing, gated by a setting.
- **Hints** for every phone and for parking slots, for BLF.
- **Channel variables** are prefixed `YUNA_` (legacy: `YUNA_CALLDIRECTION`), so the call log can classify calls.
- **Runtime state** lives in AstDB rather than in regenerated config, so it takes effect without a reload. This covers DND, forwarding, queue login and call-block lists. The web UI writes it via AMI `DBPut`.
- **Security:** inbound trunk contexts must **never** be able to reach outgoing rules unless explicitly configured. This prevents toll fraud. DISA requires a PIN and logs every use.
- **Legacy bugs not to repeat:**
  - The incoming-route template references `$OutgoingRule` inside the incoming loop.
  - The CID macro hard-codes `0044` (UK).
  - MixMonitor shells out to `lame` and `rm`.

---

## 7. Security requirements

Non-negotiable. The legacy code fails nearly all of these.

1. **Database access:** parameterised queries only, with no string-built SQL anywhere.
2. **Passwords:** hashed with argon2id or bcrypt. Admin login is rate-limited, with optional TOTP.
3. **Sessions:** secure, HttpOnly, SameSite cookies, rotated on login and with an idle timeout. CSRF tokens are required on every state-changing request.
4. **Output escaping:** context-aware for every value placed in HTML. Values placed in Asterisk config files are validated against strict per-field patterns, so a name containing `\n[evil]` cannot inject a context or option. **Config injection is the PBX equivalent of SQL injection.**
5. **Credentials:**
   - SIP secrets are generated, ≥ 16 chars, and never set to the extension number.
   - Web, voicemail and SIP credentials are separate.
   - Warn about weak secrets.
6. **Install defaults:**
   - The installer sets a random admin password, a random AMI secret, and AMI bound to localhost only.
   - The installer sets a DB user with least privilege, or uses SQLite with file permissions.
   - There are no `admin/admin` or `root`/empty defaults (the legacy `config/yunapbx.php` has both).
7. **Least privilege:** the web process runs as an unprivileged user and only writes its own config directory, sounds and recordings. Reloads go through AMI, not `sudo`/`exec`.
8. **File handling:** uploads are validated by content type, size-limited, renamed server-side and stored outside the web root. There is no path built from user input.
9. **Fraud guardrails:**
   - per-extension and global limits on concurrent outbound calls;
   - optional international-call PIN;
   - alerting on unusual outbound volume (v1.1);
   - an optional built-in fail2ban-style block for repeated SIP auth failures, read from the AMI security events.
10. **TLS:** HTTPS by default, using a self-signed certificate or ACME.
11. **Audit log:** of all configuration changes and logins.

---

## 8. Backup and restore

- **Contents:** a backup is a single archive holding a DB snapshot (SQLite `VACUUM INTO` or a dump), custom sounds, MOH files and settings. Recordings and voicemail are optional and can be large (legacy `Backups.Optionals`).
- **When:** manual, or scheduled (daily/weekly) with a retention count.
- **Where:** local disk or remote (SFTP/S3-compatible, v1.1).
- **Restore:** restore validates the schema version, migrates forward, regenerates configs, then applies them.

## 9. API

- REST + JSON, versioned under `/api/v1`, covering every entity in §3, plus `POST /apply` and `GET /status`.
- **Auth:** session cookie for the UI, and **API tokens** (scoped, revocable) for scripts.
- An OpenAPI document is generated from the code.

## 10. Non-functional requirements

| Area | Requirement |
|---|---|
| Footprint | < 50 MB RSS idle with 50 extensions; binary < 30 MB; runs on ARMv7/ARM64/x86-64 (MIPS best-effort). |
| Asterisk versions | Asterisk **20 LTS and 22 LTS**. Detect the version at startup and refuse unsupported ones. |
| Performance | Apply (generate + reload) < 3 s for 100 extensions on a Raspberry Pi 4. |
| Browser support | Last two versions of evergreen browsers; usable on mobile for the user portal. |
| Accessibility | Semantic HTML, keyboard navigable, labelled forms. |
| i18n | All UI strings externalised; English first. Sound languages are independent of UI language. |
| Logging | Structured logs to stdout/syslog. No `die(print_r($db->errorInfo()))`: never leak SQL or internals to the browser. |
| Packaging | `.deb`, Docker image (with Asterisk, for evaluation), OpenWRT package (§12). |

## 11. Testing strategy

1. **Unit tests** for validation, rule evaluation (outgoing rule matching, DID-range math, CID rules) and timeframe matching.
2. **Golden-file tests** for the generator: a fixture DB in, expected `.conf` files out. This is the most important test layer.
3. **Integration tests** in CI against a real Asterisk container:
   - apply the config and assert there are no load errors;
   - use `dialplan show` and `pjsip show endpoints`;
   - place test calls with SIPp or `originate` through local channels, covering internal call, outbound via a test trunk, DID → IVR → queue, voicemail on no answer, and a blocked caller.
4. **Security tests:** a CSRF check on every POST route; a config-injection fuzz test that feeds every text field with newline, `[`, `;`, `,` and `)` and asserts the generated config is either rejected or safely escaped; and an authorisation matrix (user A cannot read user B's voicemail, recordings or calls).
5. **Migration test:** import from the legacy YunaPBX/Starfish MySQL schema (§13).

## 12. Optional modules

These ship as separate build tags or plugins so the core stays small:

- **chan_dongle:** dongles, SMS inbox/outbox, USSD.
- **OpenWRT host integration:** network interface, NAT and NTP/timezone through UCI. This replaces the legacy `Network*`/`Time*` admin pages.
- **SCCP:** listed as "planned" in the legacy README. Recommendation: drop it unless there is real demand.

## 13. Legacy data import (nice-to-have)

A one-shot CLI command, `yunapbx import-legacy --mysql-dsn …`. It maps legacy tables onto the new model:

- converts AM/PM times;
- turns extension-number strings into Destinations;
- converts `IVR_Action_Params` rows into typed JSON;
- **forces a password reset** for all admins, because md5 hashes cannot be migrated safely.

Unmappable rows go to a report.

## 14. Open decisions

| # | Question | Recommendation |
|---|---|---|
| 1 | Language/stack | Go + SQLite + htmx (§2) |
| 2 | Templates stamp vs. live-link | Live-link with per-field override |
| 3 | Meaning of legacy outgoing rule target `GROUP` | Interpret as an ordered **trunk group** for failover |
| 4 | Keep SIP MESSAGE support | Yes, behind a setting |
| 5 | Agents as a separate extension kind, or "any phone user can log into queues" | Keep agents as a kind (hot-desking value), but let phones be queue members directly |
| 6 | Asterisk realtime (DB-backed PJSIP via sorcery) vs. generated files | Generated files for v1: simpler, diffable, and no ODBC dependency on small boxes. Revisit if reload latency becomes a problem. |
| 7 | Licence | GPLv2-or-later |
| 8 | Project name | Keep "YunaPBX" or rebrand; it no longer needs to reference Starfish |

## 15. Delivery phases

**Phase 0 — skeleton (foundation):**
- repo, CI, migrations;
- auth (admin + user), CSRF, audit log;
- settings;
- the AMI client;
- the generator pipeline with apply/diff/rollback (§2.2);
- the Docker dev environment with Asterisk.

**Phase 1 — a usable office PBX (MVP):**
- phones, groups and templates;
- SIP trunks;
- outgoing rules, CID rules and emergency numbers;
- incoming routes and rules;
- timeframes;
- voicemail (with email);
- music on hold;
- the call log;
- status dashboard;
- user portal: account, voicemail, call log, forwarding/DND;
- backups (manual).

**Phase 2 — call-centre and auto-attendant:**
- IVR (all actions in §3.10);
- sounds management;
- queues and agents;
- conferences;
- pickup and monitor feature codes;
- call recording;
- scheduled backups.

**Phase 3 — extras:**
- dongle module;
- the OpenWRT module;
- legacy import;
- API tokens and OpenAPI docs;
- fraud alerting;
- remote backup targets;
- softphone QR provisioning.

**Phase 1 is done** when a fresh install on a Raspberry Pi can be configured entirely from the UI, with:
- two phones that call each other;
- one SIP trunk carrying inbound and outbound calls;
- a DID that routes to a phone, with an after-hours timeframe that sends calls to voicemail;
- a voicemail email received and played from the user portal;
- all of this verified by the integration test suite.

---

## Appendix A — Legacy → new mapping

| Legacy table(s) | New |
|---|---|
| `Admins` | `admin_users` |
| `Extensions` + `Ext_*` | `extensions` + per-kind detail tables (§3.3) |
| `Ext_SipPhones_Codecs/_Features`, `Ext_Agent_Features` | columns or ordered arrays on the phone/agent |
| `Ext_SipPhones_Status`, `SipProvider_Status`, `Dongle_Status`, `Ext_Queue_Members_Status` | **dropped**; live from AMI |
| `Groups`, `Extension_Groups` | `groups`, `group_members` |
| `Templates`, `Template_*` | `templates` (+ arrays) |
| `SipProviders`, `SipProvider_*` | `sip_trunks` |
| `Dongles`, `Dongle_Rules` | `dongles` (module) |
| `OutgoingRules`, `*_Rules` join tables | `outgoing_rules`, `rule_set_members` |
| `OutgoingCIDRules` | `outgoing_cid_rules` |
| `EmergencyNumbers` | `emergency_numbers` |
| `IncomingRoutes`, `IncomingRules` | `incoming_routes`, `incoming_rules` |
| `IVR_Menus`, `IVR_Options`, `IVR_Actions`, `IVR_Action_Params` | `ivr_menus`, `ivr_options`, `ivr_actions(params JSON)` |
| `Ext_Queues`, `Ext_Queue_Members` | `queues`, `queue_members` |
| `Ext_ConfCenter*` | `conference_centres`, `conference_rooms`, `conference_room_admins` |
| `Ext_GroupPickup*`, `FC_DirectedPickup*`, `FC_CallMonitor*` | `pickup_groups`, `feature_acl` (unified admin/member ACL) |
| `Timeframes`, `Timeframe_Intervals` | `timeframes`, `timeframe_intervals` (24 h) |
| `Sound*` | `sound_folders`, `sound_entries`, `sound_files`, `sound_languages`, `sound_packs` |
| `Moh_Groups`, `Moh_Files` | `moh_classes`, `moh_files` |
| `RecordingRules*`, `RecordingLog` | `recording_rules`, `recording_rule_targets`, `recordings` |
| `CDR`, `CEL` | Asterisk-managed `cdr`, `cel` |
| `CallLog`, `CallLog_Details` | derived `call_log` (view or incremental table) |
| `Codecs`, `DTMFModes`, `NATTypes`, `RingStrategies`, `Features` | enums in code |
| `Settings` | typed `settings` |
| `Backups` | `backups` |
| `Version` | migration tool's own table |
