# Building from source

Everything is built and tested locally in Docker by one script, `ci/run-local.sh`. It needs no
CI service. Every input is downloaded from its official source and checked against a pinned
checksum.

## Target routers

The gateway is built for each router model listed in `targets/`, one directory per model:

| Target | Router | RutOS platform | opkg architecture | Modem |
|---|---|---|---|---|
| `rut360` | Teltonika RUT360 | RUT36X (7.14.5, 7.14.6) | `mips_24kc` | Quectel EG06-E |
| `rut951` | Teltonika RUT951 | RUT9M (7.24.8) | `mipsel_24kc` | Quectel EC25 |

Each directory holds:

| File | Content |
|---|---|
| `target.conf` | Architecture, OpenWrt SDK, RutOS platform (`Router` field of the WebUI archive), model, package dependencies, Docker volumes of the target. |
| `FIRMWARES` | Supported RutOS versions, with the MD5 of each official image as published by Teltonika. One WebUI archive is built per version. |
| `inputs.sha256` | CI inputs of the target (SDK, generic root filesystem), with their SHA-256. |
| `bundle.manifest` | Official OpenWrt 21.02 packages of the fallback runtime, for this architecture. |

The code is the same for every target. RutOS differences are detected on the router at run
time: which service applies the Call Utilities settings (`mobifd` or `urcd`), which modem is
present (`modem.usb_id auto`).

## Requirements

- Linux x86-64, or Windows with Git Bash. The scripts are POSIX `sh`; run them from Git Bash
  on Windows.
- Docker. The test bench needs **privileged** containers, to register `qemu-mips` and
  `qemu-mipsel` through `binfmt_misc`.
- About 6 GB of disk: the CI image, two OpenWrt SDK volumes per target and the download
  cache `dl/`.
- Internet access for the first run: OpenWrt SDKs, package feeds and sources, RutOS firmware
  images.

## Running the CI

```sh
sh ci/install-hooks.sh                     # once per clone: pre-commit hook
sh ci/run-local.sh                         # all stages, all targets
sh ci/run-local.sh -t rut951 lint unit     # selected stages, one target (-t all: every target)
```

The first full run takes a while: about 10 to 15 minutes per target, plus 20 to 30 minutes
for the first `runtime` stage of each target, which builds the SDK feeds. Later runs reuse
the Docker volumes and the `dl/` cache and take a few minutes. The exit code is the number of
failed stages. Results and logs go to `out/<target>/` and `out/<target>/ci/`.

`lint`, `unit`, `sources` and `secrets` run once; the other stages run for each target.

| Stage | What it does |
|---|---|
| `fetch` | Downloads and checks the OpenWrt 21.02.7 SDK of the target and, if any, the generic root filesystem used by the bench (SHA-256, `inputs.sha256`), the official OpenWrt 21.02 packages of the fallback runtime (SHA-256, `bundle.manifest`), and the official RutOS images of the target (MD5, `FIRMWARES`). Each RutOS image is extracted once into `dl/firmware/rootfs-<firmware>/`; nothing from it is executed outside the emulated test bench. |
| `lint` | `sh -n` and `shellcheck -S error` on the shell scripts and the `target.conf` files, `luac -p` on the Lua code, Python syntax, and `ci/check-webui.py`: web page ACL, no CDN, no inline script or style, no `innerHTML`. |
| `unit` | Self-test of the SMS/USSD bridge (`gsmgw-sms selftest`: base64, shell quoting, `gsmctl` parsing, USSD decoding, JSON, SIM purge rules) and of the web API module, with Lua 5.1 and with the interpreter of each target (LuaJIT 2.1 on RutOS 7.24). |
| `sources` | Copies the pinned chan_quectel sources (`third_party/chan_quectel`, never modified) and applies `patches/0001-chan_quectel-rutos-coexistence.patch` into `work/`. |
| `driver` | Builds `chan_quectel.so` with the OpenWrt 21.02.7 SDK of the target (Docker volume `gsmgw-<target>-sdk`) against the official Asterisk 18 package. Also builds the two test shims of the bench. |
| `runtime` | Builds Asterisk 18.15.1 and pjproject 2.12.1 **without OpenSSL** (OpenWrt 21.02 recipes, patches in `build/runtime/patches/`, separate volume `gsmgw-<target>-sdk-runtime`). It then assembles the embedded runtime (`build/runtime/assemble.py`). The stage **fails** if any library or symbol is missing on the root filesystem of any firmware of the target. Output: `out/<target>/runtime/runtime.tar.gz` and the report `runtime.txt`. |
| `package` | Builds `gsmgw`, `gsmgw-runtime` and the WebUI archives **twice**. The SHA-256 sums must be identical. |
| `integration` | QEMU bench on a generic OpenWrt 21.02 root filesystem of the same architecture (or, when none is published, on the first RutOS root filesystem of the target), with the **fallback** runtime (official packages). See [Test bench](#test-bench). |
| `integration-rutos` | The same bench on the root filesystem of each RutOS firmware of the target, with the **embedded** runtime. A damaged archive must be refused. It then runs `tests/opkg-runtime-test.sh`: the firmware's own opkg installs and upgrades `gsmgw-runtime` and `gsmgw` on a simulated flash that is either too small or large enough (free-space checks), then removes `gsmgw` and checks that nothing is left. Run it together with `integration`, whose packages it reuses. |
| `secrets` | Searches tracked files for secrets (private keys, WireGuard and age keys, literal passwords in UCI and Asterisk files, tokens). Patterns come from `ci/secret-patterns.txt`, or from the file named by `GSMGW_SECRET_PATTERNS` (e.g. your own list kept outside the repository). |

The pre-commit hook works without Docker. It refuses settings and key files (`*.uci`, `*.env`,
`*.key`, `*.pub`), lines that match the sensitive patterns, and shell scripts with syntax
errors.

A RutOS image can also be extracted on its own, for example after adding a firmware version:

```sh
sh build/extract-rutos-rootfs.sh rut360 RUT36X_R_00.07.14.5   # MD5 read from targets/rut360/FIRMWARES
```

## Build outputs

| File | Use |
|---|---|
| `out/<target>/gsmgw_<version>_<arch>.ipk` | Scripts, web page, driver. For `opkg install`. |
| `out/<target>/gsmgw-runtime_<runtime version>_<arch>.ipk` | Embedded Asterisk runtime. A dependency of `gsmgw`. |
| `out/<target>/gsmgw_<version>_<target>_<firmware>.tar.gz` | **WebUI archive** for *System > Package Manager*, e.g. `..._rut360_RUT36X_R_00.07.14.5.tar.gz`. It contains both `.ipk` files and a Teltonika `main` manifest. |

The package version comes from `package/gsmgw/version.sh`:

- `<x.y.z>-0` for a commit carrying the release tag `v<x.y.z>`: the published version;
- `<x.y.z>-<n>.g<commit>` for a development build, `<n>` commits after the last release tag
  (`git describe`);
- followed by `.dirty` when the working tree has uncommitted changes, so that such a build is
  never taken for the build of that commit.

opkg orders these versions as expected: every development build of `<x.y.z>` comes after
`<x.y.z>-0` and before the next release, and the Package Manager only accepts a strictly newer
version. A source archive without git reads the version from the `VERSION` file at the top of the
tree. The runtime version is in `build/runtime/VERSION`. Increase it
whenever the runtime content changes: recipes, stubs, `modules.conf` or dependencies.
Otherwise the WebUI considers the runtime up to date and skips it.

The packages can also be built directly, once the driver and the runtime of the target exist:

```sh
TARGET=rut951 CHAN_SO=out/rut951/chan_quectel.so RUNTIME_TGZ=out/rut951/runtime/runtime.tar.gz \
  sh package/gsmgw/build-ipk.sh out/rut951
```

Without `RUNTIME_TGZ`, only `gsmgw` is built. It has no runtime dependency and then uses
the fallback download.

### WebUI archive format

The RutOS Package Manager refuses a bare `.ipk`. It expects a `tar.gz` containing:

- a `main` file with these fields:
  - `Package`, `Version`, `Router`, `Firmware`, `tlt_name`;
  - `ipk_file: <file.ipk>:<sha256>`, required since RutOS 7.14;
  - `ipk_deps: <file.ipk>:<sha256> ...`: packages installed before `ipk_file` in the same
    opkg command, which is how `gsmgw-runtime` is delivered;
- the listed `.ipk` files.

The SHA-256 is computed over `control.tar.gz` followed by `data.tar.gz`. `Router` must match
the platform of the router (`/etc/board.json`) and `Firmware` must be identical to its
`/etc/version`, so an archive is produced for each version listed in
`targets/<target>/FIRMWARES`.

## Reproducibility

The builds are reproducible: the same commit gives the same SHA-256 for every package of a
target.

- Packages: fixed file modes, sorted entries, owner 0, timestamps taken from the last commit,
  `gzip -n`.
- `out/<target>/runtime/runtime.tar.gz`: fixed order, owner 0, date of the last commit
  touching `build/runtime` or `modules.conf`.
- `chan_quectel.so`: pinned SDK and sources, so the build is identical from one run to the
  next.
- Checksums of the delivered files: `/usr/share/gsmgw/SHA256SUMS` in the package.

The `package` stage builds twice and compares the sums. To check a release, build the tagged
commit and compare your sums with the published ones.

### Embedded runtime details

Asterisk imports some functions from libraries it never calls in this configuration. The
runtime replaces those libraries with small stubs (`build/runtime/stubs/`):

| Stub | Replaces | Why it is safe |
|---|---|---|
| `xml2.c` | libxml2 | Used only for XML documentation, which is disabled at build time. |
| `asound.c` | ALSA | Used only by the driver's UAC mode. `uac = off` is fixed in `quectel.conf`. |
| `termcap.c` | ncurses termcap | Used for the line editing of the console (`asterisk -r`). It uses fixed VT100 sequences. |

musl resolves every symbol at load time. An incomplete stub therefore prevents Asterisk from
starting. It cannot break a call in progress, and the `runtime` stage detects it before
packaging. Enabling TLS, SRTP, UAC or an XML module requires revisiting the runtime.

## Test bench

`tests/run-qemu-test.sh` runs the real packages under `qemu-mips` or `qemu-mipsel` (user-mode emulation) in a
privileged container. It needs no router, modem or SIP server.

It uses:

- **`tests/fake_eg06.py`**: a simulated Quectel modem (EG06-E; the EC25 answers the same AT commands) on pseudo-terminals. Like the real interface 3,
  it sends no URCs. It simulates calls in both directions, late listing, refused hang-ups,
  index reuse, `+CME ERROR`, refused `AT+QPCMV?` after a reset, and a call left open at
  startup. It also checks that global modem settings are never changed.
- **`tests/fake_registrar.py`**: a SIP server that requires digest authentication, like a
  PBX. It accepts `REGISTER`, presents incoming GSM calls (with the caller number in
  `P-Asserted-Identity`) and answers busy, receives authenticated `MESSAGE`s, and sends a call
  on the registered line and cancels it.
- **`tests/sip_client.py`**: a LAN SIP client: `REGISTER`, RTP echo on `600`, `MESSAGE` to the
  SMS bridge, SIP -> GSM call.

Scenarios covered include:

- installation and configuration generation in both modes, including refused values;
- firewall rules: order, idempotence, `lan_sip_limit=0`, a `lan` zone that rejects its input (UDP 5060 left closed), removal;
- the LAN client access list;
- the RTP timeout;
- busy rejection of incoming calls;
- dialplan module dependencies.

Two test shims (`tests/qemu-shim/`) work around `qemu-user` limits (`TIOCGEXCL`,
`getifaddrs()`). They are never installed on a router.

The bench does not cover the radio, real 4G/VoLTE behaviour or the modem's real serial audio.
Those can only be tested on hardware.
