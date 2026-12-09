# YunaPBX

A small-office PBX for OpenWrt: configure Asterisk entirely from LuCI.

> **Status: early development (Phase 3).** Phones, SIP trunks, outgoing
> routes with failover, emergency numbers, DIDs, caller rules, timeframes,
> voicemail with e-mail, call forwarding/DND feature codes, call history,
> live status, IVR menus, ring groups, conferences, call parking, sound and
> music on hold uploads (or recording a sound by phone with `*55<n>`), a
> diagnostics page and softphone set-up with a QR code work. Optional
> packages add call recording and GSM USB modems with SMS. See
> [the specification](docs/REWRITE_SPEC.md).

## How it works

* All configuration lives in UCI (`/etc/config/yunapbx`).
* `yunapbx-gen` validates it, renders the Asterisk config files into
  `/var/etc/yunapbx/` (tmpfs), swaps them in and reloads only the affected
  Asterisk modules. If validation or a reload fails, the previous configuration
  stays active and the error is shown in LuCI.
* Router networking is not configured here: local networks are read from
  Network → Interfaces and the firewall zones, and opening SIP/RTP ports to the
  internet is done in Network → Firewall.
* The Asterisk files it manages (`pjsip.conf`, `extensions.conf`, `rtp.conf`,
  `manager.conf`, `voicemail.conf`, `cdr.conf`, `cdr_custom.conf`) are replaced with `#tryinclude` stubs on install. The originals
  are kept as `*.yunapbx-orig` and restored when the package is removed.

## Repository layout

| Path | Contents |
|---|---|
| `feed/yunapbx/` | backend package: UCI defaults, init script, ucode generator, rpcd plugin |
| `feed/luci-app-yunapbx/` | LuCI web interface (Services → PBX) |
| `tools/make-feed.sh` | builds the signed apk feed index from built packages |
| `tests/` | host tests (unit, golden files, validation, apply/rollback), integration and end-to-end call tests with real Asterisk, LuCI smoke test |
| `docs/REWRITE_SPEC.md` | specification |
| `legacy/` | the original PHP application (Starfish PBX fork), kept as reference only |

## Building

The packages live under `feed/`. In an OpenWrt buildroot or SDK, link that
directory as a feed:

```sh
echo "src-link yunapbx /path/to/yunapbx/feed" >> feeds.conf
./scripts/feeds update yunapbx && ./scripts/feeds install -a -p yunapbx
make package/luci-app-yunapbx/compile
```

CI builds both packages with the OpenWrt SDK on `master`, and on other
branches and pull requests when a package Makefile changes. That build takes
30-45 minutes because the SDK first compiles Asterisk and its dependencies.

## Installing from the package feed

Both packages are architecture-independent, so one feed serves every router.
CI publishes it to GitHub Pages from `master` once all tests pass. On an
OpenWrt 25.12 router, as root:

```sh
wget -O /etc/apk/keys/yunapbx.pem https://dzavy.github.io/yunapbx/yunapbx.pem
echo https://dzavy.github.io/yunapbx/25.12/packages.adb >> /etc/apk/repositories.d/customfeeds.list
apk update
apk add luci-app-yunapbx
```

Optional extras, each a separate package:

- `apk add yunapbx-recording`: record calls of selected phones to the storage
  device;
- `apk add yunapbx-dongle`: GSM USB modems (chan_dongle) as trunks, with SMS
  and USSD;
- `apk add yunapbx-statistics`: graphs of calls, phones, trunks, ring groups
  and conferences over time, under Statistics → Graphs → Telephony
  (luci-app-statistics).

Later releases arrive with `apk upgrade`. The feed page lists the exact
commands and package versions.

### Setting up the feed (maintainers, once)

1. Generate the signing key. Keep the private key safe; whoever has it can
   publish packages that routers trust.

   ```sh
   openssl ecparam -name prime256v1 -genkey -noout -out yunapbx-feed.key
   ```

2. Add the private key as the repository secret `APK_SIGNING_KEY`
   (Settings → Secrets and variables → Actions), e.g.
   `gh secret set APK_SIGNING_KEY < yunapbx-feed.key`.
3. Enable GitHub Pages with "GitHub Actions" as the source
   (Settings → Pages).

The `feed` CI job refuses to publish without the key. Changing the key later
means every router has to install the new public key.

To build a feed locally from packages built in the SDK:

```sh
tools/make-feed.sh bin/packages/x86_64/yunapbx /tmp/feed yunapbx-feed.key
```

## Testing

Host tests need ucode with the `uci` and `fs` modules. The bootstrap script
builds them (with libubox and libuci) into `.host/`, pinned to the versions in
OpenWrt 25.12, the supported release:

```sh
tests/bootstrap-host.sh
tests/run.sh            # add --update to regenerate golden files
```

Integration test against Asterisk on an OpenWrt rootfs container. It loads a
full configuration, then a second Asterisk in the same container plays two
phones and a SIP provider and places real calls: internal, outgoing through
the trunk, incoming via DIDs, caller rules, forwarding, DND, emergency and
voicemail.

```sh
docker build -f tests/integration/Dockerfile -t yunapbx-it .
docker run --rm --network none yunapbx-it
```

LuCI smoke test: opens every page in a headless browser and fails on
JavaScript errors (needs Node.js with Playwright).

```sh
docker build -f tests/luci/Dockerfile --build-arg BASE_IMAGE=yunapbx-it -t yunapbx-luci .
docker run -d -p 127.0.0.1:8080:80 yunapbx-luci
node tests/luci/smoke.js http://127.0.0.1:8080 /tmp/screenshots
```

## Command line

```sh
yunapbx-gen check     # validate /etc/config/yunapbx, print errors as JSON
yunapbx-gen apply     # what the init script runs on every config commit
yunapbx-gen revert    # restore the previously generated configuration
yunapbx-gen report    # show the last apply result
```

## License

GPL-2.0-or-later.
