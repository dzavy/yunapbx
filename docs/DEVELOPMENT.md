# Developing YunaPBX

How YunaPBX works inside, and how to build, test and publish it. The design
in full, including every UCI option and the generated dialplan, is in the
[specification](REWRITE_SPEC.md).

## How it works

```
LuCI views (JS) ──uci set/commit──▶ /etc/config/yunapbx
      │                                   │ procd reload trigger
      │                                   ▼
      │                       /etc/init.d/yunapbx reload → yunapbx-gen apply
      │                         1. validate: schema.uc, then semantic.uc
      │                         2. render the Asterisk files into a staging dir
      │                         3. on error: keep the live files, write the report
      │                         4. swap staging → /var/etc/yunapbx/
      │                         5. reload only the Asterisk modules that changed
      │
      ├──ubus call yunapbx.* ──▶ rpcd ucode plugin (status, history, sounds,
      │                          diagnostics, softphone QR, SMS …)
      │
      └──ubus call yunapbx-live ─▶ yunapbx-live (AMI client, procd service):
                                   Status → Telephony, yunapbx-statistics
```

- All configuration lives in UCI (`/etc/config/yunapbx`). The Asterisk files
  are generated from it and never edited by hand.
- Generated files go to `/var/etc/yunapbx/` (tmpfs), so there is no flash wear;
  they are regenerated at boot. The previous set is kept in
  `/var/etc/yunapbx.prev/` for `yunapbx-gen revert`.
- On install, the Asterisk files YunaPBX manages are replaced with
  `#tryinclude` stubs pointing to the generated files; the originals are kept
  as `*.yunapbx-orig` and restored on removal.
- Every apply writes `/var/run/yunapbx/last_apply.json` (status, errors,
  warnings), which LuCI shows.
- The dialplan is static: no AGI, nothing runs per call except Asterisk.
- Router networking is read, never configured: local networks come from the
  interfaces and firewall zones, and opening ports is left to the firewall.
- Optional packages install a marker in `/usr/share/yunapbx/modules/`; the
  generator renders a module's configuration only when the marker exists.

## Repository layout

| Path | Contents |
|---|---|
| `feed/yunapbx/` | backend: UCI defaults, init script, ucode generator (`src/ucode/yunapbx/`), rpcd plugin, `yunapbx-live`, helper scripts. Also builds `yunapbx-recording` and `yunapbx-dongle`. |
| `feed/yunapbx-statistics/` | collectd exec plugin and luci-app-statistics graph definitions |
| `feed/luci-app-yunapbx/` | LuCI views (Services → PBX, Status → Telephony), menu, ACLs |
| `tests/unit/`, `tests/golden/`, `tests/errors/` | host tests: unit tests, golden files (UCI fixture → expected Asterisk files), validation error cases |
| `tests/integration/` | OpenWrt container with real Asterisk; a second Asterisk plays phones and a provider and places calls |
| `tests/luci/` | LuCI smoke test with Playwright |
| `tools/make-feed.sh` | builds the signed apk feed index |
| `docs/` | user guide, this file, the specification |

The generator modules in `feed/yunapbx/src/ucode/yunapbx/`:

| Module | Role |
|---|---|
| `validate.uc`, `schema.uc`, `checks.uc` | per-option checks and defaults; values that could inject Asterisk syntax are rejected |
| `semantic.uc` | checks between options and sections (references, clashes) and warnings |
| `render.uc`, `conf.uc`, `model.uc` | turn the validated model into Asterisk files |
| `pjsip.uc`, `tls.uc` | `pjsip.conf`: transports, phones, trunks; TLS certificate copies |
| `dialplan.uc`, `dest.uc`, `ivr.uc`, `timeframe.uc` | `extensions.conf` |
| `apps.uc`, `voicemail.uc`, `media.uc`, `dongle.uc` | ring groups, conferences, parking, voicemail and e-mail, sounds and music on hold, GSM modems |
| `apply.uc` | staging, swap, reload, storage links, the last-apply report |
| `netinfo.uc` | local networks and NAT detection from the router's own configuration |
| `asterisk.uc`, `live.uc`, `cdr.uc`, `diag.uc`, `softphone.uc` | used by the rpcd plugin: CLI access, live state, call history, diagnostics, QR codes |
| `ami.uc`, `dashboard.uc`, `statistics.uc` | `yunapbx-live` (Status → Telephony) and the statistics collector |
| `util.uc` | file and process helpers |

The original PHP application is on the
[`legacy`](https://github.com/dzavy/yunapbx/tree/legacy) branch, for
reference only. Appendix A of the specification maps its tables to the new
UCI sections.

## Building

The packages are under `feed/`. In an OpenWrt 25.12 buildroot or SDK, add it
as a feed:

```sh
echo "src-link yunapbx /path/to/yunapbx/feed" >> feeds.conf
./scripts/feeds update yunapbx && ./scripts/feeds install -a -p yunapbx
make package/luci-app-yunapbx/compile
```

All packages are architecture-independent (`PKGARCH:=all`).

## Testing

### Host tests

They need ucode with the `uci` and `fs` modules. The bootstrap script builds
them (with libubox and libuci) into `.host/`, pinned to the versions in
OpenWrt 25.12:

```sh
tests/bootstrap-host.sh
tests/run.sh            # add --update to regenerate the golden files
```

`tests/run.sh` runs the unit tests, renders every golden case and compares it
with the expected files, checks that every error case is rejected with the
expected message, and runs apply/rollback scenarios against a fake root.
After `--update`, review the golden diff: it is the exact change to the
generated Asterisk configuration.

### Integration and end-to-end calls

Against Asterisk on an OpenWrt 25.12 rootfs container. It loads a full
configuration, then a second Asterisk in the same container plays phones and
a SIP provider and places real calls: internal, outgoing through the trunk,
incoming via DIDs, caller rules, forwarding, DND, emergency, voicemail, IVR,
ring groups, conferences, parking, trunk capacity and the dashboard.

```sh
docker build -f tests/integration/Dockerfile -t yunapbx-it .
docker run --rm --network none yunapbx-it
```

### LuCI smoke test

Opens every page in a headless browser, fails on JavaScript errors, and checks
a few interactions. Needs Node.js with Playwright.

```sh
docker build -f tests/luci/Dockerfile --build-arg BASE_IMAGE=yunapbx-it -t yunapbx-luci .
docker run -d -p 127.0.0.1:8080:80 yunapbx-luci
node tests/luci/smoke.js http://127.0.0.1:8080 /tmp/screenshots
```

### CI

`.github/workflows/ci.yml` runs once per commit: on pull requests and on
pushes to `master` (and by hand with "Run workflow"). Lint, host tests,
integration and the LuCI smoke test always run.

The OpenWrt SDK build, and on `master` publishing the feed, runs only when
something under `feed/` or `tools/`, or the workflow itself, changed. All
packages are architecture-independent, so it doesn't compile their
dependencies: `tools/runtime-depends.py` first turns `DEPENDS` into
runtime-only `EXTRA_DEPENDS` in the CI checkout, and after the build it
checks that every package still depends on exactly what its Makefile lists.
Without that the SDK would compile Asterisk, LuCI and about a hundred other
packages first, which takes about an hour. The Makefiles themselves keep
`DEPENDS`, so a buildroot still selects the dependencies into an image.

## Command line

```sh
yunapbx-gen check     # validate /etc/config/yunapbx, print errors as JSON
yunapbx-gen apply     # what the init script runs on every config commit
yunapbx-gen revert    # restore the previously generated configuration
yunapbx-gen report    # show the last apply result
```

## Package feed

CI publishes a signed apk feed to GitHub Pages from `master` once all tests
pass:

```
https://dzavy.github.io/yunapbx/yunapbx.pem          public key → /etc/apk/keys/
https://dzavy.github.io/yunapbx/25.12/packages.adb   signed index
https://dzavy.github.io/yunapbx/25.12/index.json     package versions, read by owut
https://dzavy.github.io/yunapbx/25.12/*.apk
```

### Setting it up (maintainers, once)

1. Generate the signing key. Keep the private key safe: whoever has it can
   publish packages that routers trust.

   ```sh
   openssl ecparam -name prime256v1 -genkey -noout -out yunapbx-feed.key
   ```

2. Add the private key as the repository secret `APK_SIGNING_KEY`
   (Settings → Secrets and variables → Actions), e.g.
   `gh secret set APK_SIGNING_KEY < yunapbx-feed.key`.
3. Enable GitHub Pages with "GitHub Actions" as the source
   (Settings → Pages), and tick "Enforce HTTPS".

The `feed` CI job refuses to publish without the key. Changing the key later
means every router has to install the new public key.

To build a feed locally from packages built in the SDK:

```sh
tools/make-feed.sh bin/packages/x86_64/yunapbx /tmp/feed yunapbx-feed.key
```

## Conventions

- Every UCI value is checked again in the generator, whatever LuCI checked.
  Values that could inject Asterisk syntax are rejected, never escaped.
- A change in generated output comes with an updated golden file.
- LuCI strings are wrapped in `_()`; English first.
- Target is OpenWrt 25.12 only.
