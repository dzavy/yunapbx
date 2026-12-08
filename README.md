# YunaPBX

A small-office PBX for OpenWrt: configure Asterisk entirely from LuCI.

> **Status: early development (Phase 0).** Settings, SIP ports and the
> generate/apply/rollback pipeline exist. Phones, trunks and routing come in
> Phase 1. See [the specification](docs/REWRITE_SPEC.md).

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
  `manager.conf`) are replaced with `#tryinclude` stubs on install. The originals
  are kept as `*.yunapbx-orig` and restored when the package is removed.

## Repository layout

| Path | Contents |
|---|---|
| `feed/yunapbx/` | backend package: UCI defaults, init script, ucode generator, rpcd plugin |
| `feed/luci-app-yunapbx/` | LuCI web interface (Services → PBX) |
| `tests/` | host tests (unit, golden files, validation, apply/rollback) and an integration test with real Asterisk |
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

CI builds both packages with the OpenWrt SDK on every push.

## Testing

Host tests need ucode with the `uci` and `fs` modules. The bootstrap script
builds them (with libubox and libuci) into `.host/`, pinned to the versions in
OpenWrt 24.10 so the tests catch syntax older routers reject:

```sh
tests/bootstrap-host.sh
tests/run.sh            # add --update to regenerate golden files
```

Integration test against Asterisk on an OpenWrt rootfs container:

```sh
docker build -f tests/integration/Dockerfile -t yunapbx-it .
docker run --rm yunapbx-it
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
