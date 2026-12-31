# Changelog

## 0.4.2: USSD replies in full

The runtime (18.15.1-4) and the driver are unchanged.

- **USSD menus on several lines are shown in full**, on the web page and in the `MESSAGE` sent to
  the SIP server. Up to 0.4.1, only the first line of the reply was read.
- **Accented characters in USSD replies are readable**: a text handed over in the GSM 7-bit
  alphabet, or in Latin-1, is converted to UTF-8. Before, only UCS-2 replies were decoded.

## 0.4.1: RutOS 7.14.6 on the RUT360

The packages are the same as in 0.4.0 apart from their version; the runtime is unchanged
(18.15.1-4).

- **RUT360 on RutOS 7.14.6** (`RUT36X_R_00.07.14.6`, 2026-11-19), recommended: it fixes
  CVE-2026-98432, a use-after-free in the Linux kernel's IPv4 TCP handling. A WebUI archive is
  built for it (`gsmgw_0.4.1-0_rut360_RUT36X_R_00.07.14.6.tar.gz`), next to the one for 7.14.5.
- **Upgrading RutOS** is documented in [docs/INSTALL.md](docs/INSTALL.md): keep the settings,
  then install the `gsmgw` archive of the new firmware. The settings of the gateway and the
  original RutOS values it saved survive the firmware upgrade; the package does not.

## 0.4.0: migration from rut360gw removed, cleaner removal

The runtime is unchanged (18.15.1-4): the WebUI upgrade reinstalls only `gsmgw`, and the settings
are kept.

- **Migration from `rut360gw` removed.** Only `gsmgw` 0.3.x takes over a router still on
  `rut360gw` 0.2.x: install `gsmgw` 0.3.1 first, as described in
  [docs/MIGRATION.md](docs/MIGRATION.md), then this version. Installed over `rut360gw`, this
  version is refused with a message (`rut360gw (former name of gsmgw) is installed`) and writes
  nothing; the `rut360gw` settings stay for 0.3.1 to take over.
- **Removal.** Removing `gsmgw`, then `gsmgw-runtime`, no longer leaves an empty
  `/usr/share/gsmgw` directory.
- **Installation log.** A first installation no longer logs `Command failed: Not found`.
- The file `/etc/gsmgw/origin`, written by 0.3.x, is removed on upgrade.

## 0.3.1: old names removed

The runtime is unchanged (18.15.1-4): the WebUI upgrade reinstalls only `gsmgw`, and the settings
are kept.

- **Failure notices** sent to the SIP server (an SMS that could not be sent) now come from `gsmgw`
  instead of `gsm-rut360`. Update a dialplan rule that matches the old sender.
- **LAN SIP client**: the default username of a new installation is `gsmgw` instead of `rut360`.
  An existing configuration keeps its username.
- The modem driver reports its version as `5552c365-gsmgw.1` (build recipe renamed); the driver
  code is unchanged.
- Internal names and comments: AstDB family `gsmgwsms`, configuration template comments, test
  scenario.

## 0.3.0: gsmgw, two routers

The project is renamed **`gsmgw`** (formerly `rut360gw`) and supports a second router: the
**Teltonika RUT951** (RutOS 7.24.8, Quectel EC25). The RUT360 (RutOS 7.14.5, EG06-E) stays
supported with the same code. Upgrading from `rut360gw` 0.2.x is done in two steps through the
WebUI and keeps the settings: see [docs/MIGRATION.md](docs/MIGRATION.md).

- **New name.** Packages `gsmgw` and `gsmgw-runtime`; `/etc/config/gsmgw` and `/etc/gsmgw`;
  commands and services `gsmgw-*`; web page `http://<router>/gsmgw/`; ubus object `gsmgw`;
  firewall rules `gsmgw_*`; log tag `gsmgw`; SIP `User-Agent: gsmgw`. The Package Manager shows
  *GSM-SIP Gateway (gsmgw)*. The old address `/rut360gw/` goes away with `rut360gw`.
- **Migration from `rut360gw`.** Installing `gsmgw` over `rut360gw` takes over its configuration,
  the original RutOS values it saved and the record of relayed SMS, then stops and disables
  `rut360gw`. `gsmgw-runtime` replaces `rut360gw-runtime` (opkg removes the old one first, which
  also frees its flash space). The RutOS settings stay aligned: no mobile data cut. Removing
  `rut360gw` afterwards restores nothing and leaves `gsmgw` untouched. Checked with the opkg of
  both firmwares, from every version deployed so far, and on a RUT360 in service.
- **RUT951 (RutOS 7.24.8, `mipsel_24kc`, Quectel EC25).** Same driver, voice over the modem's
  serial port as on the RUT360. On RutOS 7.24, *Call Utilities* are applied by `urcd`: aligning
  them restarts `urcd` only, without cutting mobile data or VoLTE. The bridge runs under LuaJIT,
  RutOS 7.24's Lua. Both packages declare `Installed-Size: 0` and check the flash space
  themselves (about 0.5 MB is left once the runtime is installed).
- **Web page on two kinds of RutOS.** The page reaches the gateway through `/ubus` where the router
  serves it (RutOS 7.14) and through the RutOS REST API `/api` otherwise (RutOS 7.24). It chooses by
  itself; both lead to the same API, served by a small root daemon (`gsmgw-ubusd`) instead of an
  rpcd plugin, which validates every value. Installing, upgrading or removing the package never
  restarts the RutOS web server (on RutOS 7.24 it reloads its API routes on `SIGHUP`, as Teltonika's
  own packages do), so the Package Manager's answer is never cut.
- **Modem detected automatically** (`modem.usb_id auto`): EG06-E `2c7c:0306` or EC25 `2c7c:0125`.
- **Version numbers.** A release is `X.Y.Z-0`; development builds are `X.Y.Z-N.g<commit>`.
  WebUI archives are named `gsmgw_<version>_<target>_<firmware>.tar.gz`.
- **Uninstall cleans the RAM.** The runtime extracted to RAM and the generated configuration
  (it holds the SIP passwords) are removed at once, instead of at the next reboot.
- **Dashboard during start-up.** The page shows *starting* until the modem is ready, instead of
  errors.

## 0.2.3: long SMS fix

The runtime is unchanged (18.15.1-4): the WebUI upgrade reinstalls only `rut360gw`, and the settings
are kept.

- **Long SMS and USSD replies relayed with an empty text.** The bridge handed the whole text to
  Asterisk in one console command (`asterisk -rx`). The console reads a command in a 512-byte
  buffer and silently ignores a longer one. Any SMS over about 336 bytes (about 290 Latin
  characters, or 150 Arabic ones) and any long USSD reply reached the SIP server with an empty text. The
  relay still counted as a success, so the SMS was then purged from the SIM, and only the RutOS
  e-mail forwarding kept its text. The text now goes in pieces of 400 base64 characters, and
  every write is checked. Texts up to 3000 bytes are relayed in full; a longer one is truncated
  and marked `[truncated]`. An empty text is never sent: the attempt fails and the SMS stays on
  the SIM. The bench relays a long Arabic SMS and USSD reply through the real Asterisk console.

## 0.2.2: firewall fix

The runtime is unchanged (18.15.1-4): the WebUI upgrade reinstalls only `rut360gw`, and the settings
are kept.

- **Firewall: UDP 5060 no longer opened on a closed LAN.** The `rut360gw_sip_lan` rule *accepts*
  SIP from the LAN up to `features.lan_sip_limit` packets/s. On a `lan` zone that rejects its
  input (a hardened LAN with untrusted hosts), it opened UDP 5060 to the LAN. It is now added only
  when the `lan` zone accepts its input (its own policy, otherwise the firewall default); elsewhere
  SIP from the LAN is left to the zone. A warning is logged at start when the LAN SIP client is
  enabled on such a zone. The RutOS default (`lan` input `ACCEPT`) is unchanged.

## 0.2.1: security fix

**Upgrade if the gateway uses a remote SIP server in `register` mode.** In 0.2.0, any host on the
LAN could pose as the server, without a password, and place GSM calls or send SMS at the SIM's
expense. `ip` mode and the LAN SIP client alone were not affected. The runtime is unchanged
(18.15.1-4): the WebUI upgrade reinstalls only `rut360gw`, and the settings are kept.

- **Remote server in `register` mode: spoofing from the LAN.** The `server` endpoint kept Asterisk's
  default identification (`username,ip`), so a LAN client sending `From: server` was taken for the
  server, without a password, and could call a GSM number or send an SMS. The server is now
  identified only by its address (`ip` mode) or by its registration line (`register` mode, the
  `line` parameter of the registered contact): `identify_by = ip` in both modes. The bench sends a
  spoofed call and SMS (refused) and an SMS from the real server on its line (accepted).
- **Only the filtered number reaches `Dial()`.** Calls from the LAN client or the SIP server passed
  `${EXTEN}` as is: a `&` added a destination and a `,` added options. The call is now refused when
  the number holds anything but digits and `+`. Only an authenticated caller could do this.
- **LAN SIP client named after its username.** The endpoint and AOR were called `linphone`, while
  the documentation has the softphone configured with `local.username` (default `rut360`). Asterisk
  identifies a client by the user of its From header and registers the AOR of its To header, so a
  softphone configured as documented matched no endpoint (endless 401). The gateway's own section
  names (`server*`, `global`, `transport-udp`, `local-auth`) are refused as a username.
- **Driver: out-of-bounds read in `enum2str_def()`.** Asterisk's `S_COR()` evaluates
  `names[value]` before its condition, so an unset value (registration state -1 before the module
  registers) was read about 4 GiB past the array: `quectel show device state` crashed Asterisk on
  64-bit hosts. On the RUT360 (32-bit MIPS) the address wraps to the word before the array, with no
  visible effect. The bound is now checked first, for every enum-to-text conversion.
- **Driver: call state URCs alongside `AT+CLCC` polling.** On a module that also sends
  `+QIND "ccinfo"` URCs (EC25 in URC mode), the "dialing" URC can arrive before the OK of `ATD`;
  the poll logic recorded the outgoing call as unknown and hung it up. A URC may now attach a call
  still being dialled, and only the poll declares a call unknown. No change on the RUT360, whose
  URCs go to `gsmd`. The bench simulates the URC mode.
- **Driver: SMS announced while another one is read.** A `+CMTI` received during an `AT+CMGR` was
  dropped, and the message was only read at the next start of the device (the second part of a long
  SMS, for example). It is now queued (up to 8) and read once the current read is over. No change
  on the RUT360, where `sms = off` and RutOS handles SMS.
- Outgoing SMS and USSD checks compare lengths instead of strings: a `"` in the number broke the
  expression (harmless, the filtered value was already the one used).

The driver changes are also on the public fork
[yasserboutaleb/asterisk-chan-quectel](https://github.com/yasserboutaleb/asterisk-chan-quectel)
(commits `aa4543a`, `6e11254`, `a645433`).

## 0.2.0: first public release

First public release of `rut360gw`, a GSM/VoLTE <-> SIP gateway for the Teltonika RUT360
(RutOS 7.14.5, Quectel EG06-E), built on an embedded Asterisk 18 runtime and a patched
chan_quectel driver that coexists with RutOS `gsmd`.

- **Generic remote SIP server** (UCI section `server`), in two modes:
  - `register`: the gateway registers with a username and password and receives calls on its
    registered line, through the 4G NAT. Incoming GSM calls carry the caller number as the
    display name and in `P-Asserted-Identity`. Received SMS are sent as authenticated SIP
    `MESSAGE`s.
  - `ip`: a trusted peer identified by its address, for use over a VPN configured in RutOS.
- **`features.gsm_in`**: incoming GSM calls ring on the server, on the LAN softphone, or both.
  Without a server, received SMS go to the LAN softphone.
- **Voice**:
  - the GSM call is answered only when the SIP side answers;
  - an unreachable or busy SIP side makes the gateway reject the GSM call as busy, so the
    operator's voicemail applies;
  - 60 s without RTP on an answered call hangs it up;
  - selectable ringback tone (`features.ringback`).
- **SMS <-> SIP bridge**, with SIM purge after a successful relay. **USSD** from a softphone
  and from an interactive session in the web page.
- **Web page** `http://<router>/rut360gw/`: Dashboard with a self-test, SMS, USSD, a single
  Setup form, Settings, and an event log.
- **LAN firewall rules** (`rut360gw-fw`):
  - SIP rate limit from the LAN (`features.lan_sip_limit`, 20 packets/s by default);
  - in `ip` mode, the server's address is dropped when it comes from the LAN (anti-spoofing).

  The LAN SIP client is accepted only from the LAN subnet.
- **RutOS integration** (`main.manage_rutos`):
  - removes the Call Utilities action that makes `mobifd` hang up incoming calls;
  - stops e-mail forwarding from deleting SMS;
  - freezes the RutOS FOTA check and the modem update notification.

  The original values are restored on uninstall.
- **Robustness**:
  - a watchdog restarts Asterisk if the modem device stays missing, uninitialised or stuck;
  - the driver re-initialises the modem after a modem reset;
  - call tracking by `AT+CLCC` polling handles late-listed calls, refused hang-ups and
    reused call indexes.
- **Embedded runtime** (`rut360gw-runtime`): Asterisk 18.15.1 and pjproject 2.12.1 rebuilt
  without OpenSSL, about 1.8 MB in flash, extracted to RAM at start, with no network needed.
  The official OpenWrt 21.02 packages are a verified fallback.
- English throughout: comments, log messages, Asterisk templates, default configuration and
  web page.
- Reproducible builds, and a local Docker CI with a QEMU bench (simulated modem, simulated
  SIP server requiring digest authentication) on generic OpenWrt 21.02 and on the real RutOS
  7.14.5 root filesystem.

Earlier versions (0.1.x) were private builds used in production on RUT360 routers. Their
fixes are included in this release. They were tied to a specific private server setup, which
0.2.0 replaces with the generic `server` section. A private 0.1.x configuration is converted
automatically on upgrade: `rut360gw-config migrate` turns it into the `server` section in
`ip` mode.
