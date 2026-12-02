# Upgrading from rut360gw

Up to version 0.2.3, the gateway was called `rut360gw`. From 0.3.0 it is called `gsmgw`: new
package names, new file names and a new web page address. The upgrade keeps your settings and is
done in **two steps** in the RutOS WebUI. It does not cut mobile data.

**Only `gsmgw` 0.3.x does this migration.** Use the `gsmgw` **0.3.1** archive of your router and
firmware ([release v0.3.1](https://github.com/yasserboutaleb/rutos-gsm-sip-gateway/releases/tag/v0.3.1))
for the two steps below, then upgrade to the latest version as usual.

From 0.4.0, installing `gsmgw` over `rut360gw` is refused: the log shows `rut360gw (former name of
gsmgw) is installed`, and nothing of `gsmgw` is written. Your `rut360gw` settings stay. The WebUI
may still have replaced `rut360gw-runtime` by `gsmgw-runtime` before the refusal: `rut360gw`
then keeps running until the next reboot only. Install the 0.3.1 archive right away; it takes
over the settings as described below.

## What changes

| Before (`rut360gw` 0.2.x) | After (`gsmgw` 0.3.0) |
|---|---|
| packages `rut360gw`, `rut360gw-runtime` | `gsmgw`, `gsmgw-runtime` |
| `/etc/config/rut360gw`, `/etc/rut360gw/` | `/etc/config/gsmgw`, `/etc/gsmgw/` |
| commands `rut360gw-config`, `rut360gw-check`... | `gsmgw-config`, `gsmgw-check`... |
| service `/etc/init.d/rut360gw` | `/etc/init.d/gsmgw` |
| web page `http://<router>/rut360gw/` | `http://<router>/gsmgw/` |
| firewall rules `rut360gw_*` | `gsmgw_*` |
| log tag `rut360gw` | `gsmgw` (`logread -e gsmgw`) |
| SIP `User-Agent: rut360gw` | `User-Agent: gsmgw` |

The configuration options themselves do not change. If your SIP server identifies the gateway
by its `User-Agent`, update that rule; servers that identify it by its address (`ip` mode) or by
its account (`register` mode) need no change.

## Step 1: install gsmgw 0.3.1

Upload the `gsmgw` 0.3.1 WebUI archive for your router and firmware (**System > Package Manager >
Upload package**), as for a first installation ([INSTALL.md](INSTALL.md)). Leave `rut360gw`
installed for now.

What happens:

- `gsmgw-runtime` replaces `rut360gw-runtime`: opkg removes the old runtime before installing the
  new one, which also frees its flash space.
- On its first installation, `gsmgw` takes over from `rut360gw`:
  - the configuration is copied to `/etc/config/gsmgw`;
  - the original RutOS values saved by `rut360gw`, the record of relayed SMS and the extra
    download mirrors are moved from `/etc/rut360gw/` to `/etc/gsmgw/`;
  - the `rut360gw` services are stopped and disabled, and `rut360gw.main.enabled` is set to `0`;
  - its firewall rules are removed; `gsmgw` adds its own when it starts.
- The RutOS settings the gateway needs stay as they are: mobile data and VoLTE are not
  interrupted. The gateway does not take calls for about 15 seconds while Asterisk restarts.
- The system log shows `gsmgw: taken over from rut360gw <version>`. `/etc/gsmgw/origin`
  records it, so that a later upgrade of 0.3.x never takes over again (0.4.0 removes this file).

Then open **`http://<router>/gsmgw/`**, sign in with the RutOS admin account and run
**Dashboard > Self-test**. The old page `/rut360gw/` no longer answers.

## Step 2: remove rut360gw

**System > Package Manager**: remove `rut360gw` (*RUT360 GSM Gateway (rut360gw)*).

Since `gsmgw` holds the original RutOS values now, the removal of `rut360gw` restores nothing:
incoming calls keep reaching the gateway, mobile data is not cut, and `gsmgw` keeps running. Any
other file in `/etc/rut360gw/` (for example WireGuard keys created by an old version) is kept.

Removed from the command line with `opkg remove`, `rut360gw` may leave its modified
`/etc/config/rut360gw` behind. It holds your SIP passwords: delete it once `gsmgw` works
(`rm -f /etc/config/rut360gw`). The WebUI removes it.

## Other ways

- **Clean install instead**: remove `rut360gw` first (the original RutOS settings are restored,
  and mobile data reconnects), then install `gsmgw` and set it up again in the **Setup** tab.
- **Back to rut360gw**: remove `gsmgw` (it restores the original RutOS settings), then
  `gsmgw-runtime` (it conflicts with `rut360gw-runtime`), then install the `rut360gw` 0.2.3
  archive and set it up again.

## Upgrading later

Once `rut360gw` is removed, upgrade `gsmgw` like any package: upload the newer `gsmgw` archive
(0.4.0 or later). The settings are kept.
