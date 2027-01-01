<p align="center"><img src="https://raw.githubusercontent.com/kenzok8/kenzok8/main/screenshot/usque/usque-logo.png" width="88" height="88" alt="Usque"></p>
<h1 align="center">Usque for OpenWrt</h1>
<p align="center">See your WARP connection clearly, know where your traffic goes.</p>

<p align="center">English · <a href="README.md">中文</a></p>

<p align="center">
<a href="https://github.com/kenzok8/openwrt-usque/releases"><img alt="Release" src="https://img.shields.io/github/v/release/kenzok8/openwrt-usque?include_prereleases&color=a74414"></a>
<a href="https://github.com/kenzok8/openwrt-usque/releases"><img alt="Downloads" src="https://img.shields.io/github/downloads/kenzok8/openwrt-usque/total"></a>
<a href="https://github.com/kenzok8/openwrt-usque/commits/main"><img alt="Last commit" src="https://img.shields.io/github/last-commit/kenzok8/openwrt-usque"></a>
<a href="https://github.com/kenzok8/openwrt-usque/stargazers"><img alt="GitHub stars" src="https://img.shields.io/github/stars/kenzok8/openwrt-usque"></a>
<a href="https://github.com/kenzok8/openwrt-usque/issues?q=is%3Aissue+is%3Aclosed"><img alt="Closed issues" src="https://img.shields.io/github/issues-closed/kenzok8/openwrt-usque"></a>
<a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/license-GPL--3.0--only-536659"></a>
<a href="actions/workflows/build.yml"><img alt="Build" src="https://github.com/kenzok8/openwrt-usque/actions/workflows/build.yml/badge.svg"></a>
</p>

[Usque](https://github.com/Diniboy1123/usque) connects to Cloudflare WARP over MASQUE. This project provides OpenWrt packages, a native LuCI console, account management and TUN routing management. The upstream core stays at `v5.0.0`; no core code is modified.

Stable releases are published: [v2026.11.09](https://github.com/kenzok8/openwrt-usque/releases/tag/v2026.11.09) and [v2026.11.09-r2](https://github.com/kenzok8/openwrt-usque/releases/tag/v2026.11.09-r2). See the [documentation site](https://kenzok8.github.io/openwrt-usque/) for the user guide.

## What is this

A plugin that connects your router to Cloudflare WARP. The path is: device → Usque on the router → encrypted tunnel → Cloudflare edge → target website. To the website, your source becomes Cloudflare's egress IP.

No provider, no subscription, no Cloudflare account, and no hand-written configuration files needed.

| It can | It cannot |
| --- | --- |
| Change your egress IP, with optional egress region (experimental): the connection is set up through a helper and then migrates back to the direct path | Region selection depends on an available helper (your own interface or a VPN Gate public node); the UI only shows the actual exit |
| Encrypt this leg of the connection, with a choice of HTTP/3 or HTTP/2 (HTTP/3 only when UDP forwarding is off) | No domain-based split routing; it cannot decide per-site whether to proxy or go direct. TUN only supports IPv4 CIDR bypass |
| Local SOCKS5 proxy (with optional username and password, IPv6 listen support, switchable UDP forwarding), or route a chosen LAN device's IPv4/IPv6 through the tunnel | No geo-unblocking; streaming services still detect your region; IPv6 takeover is NAT66 masquerade, so privacy-extension addresses do not survive the tunnel |
| Endpoint subscription list, mandatory post-quantum key exchange, DoH for LAN DNS, TCP congestion control, custom endpoint/port/SNI, WARP+ license binding and Zero Trust team-token registration | Not a full-device, full-protocol VPN: ordinary local requests are not captured automatically; no HTTP proxy mode. HTTP/3 QUIC congestion control is fixed to Reno upstream and cannot be switched |

If you need per-site routing, node selection, or provider subscriptions, use something like Clash / mihomo. Usque is just one fixed egress pipe: good enough and hassle-free, but no replacement for a full proxy setup; endpoint subscriptions only switch the entry point from your own HTTPS list, not provider nodes.

### Three steps to get going

1. In Services → Usque, click **Register account** and accept the terms. Credentials are requested automatically; no Cloudflare sign-up is needed.
2. Pick a mode: SOCKS5 uses the default `127.0.0.1:1080` (UDP forwarding is on by default and can be turned off below); to route a whole device, choose TUN and specify the LAN device (pre-filled by default).
3. Tick **Enable and autostart** → Save & Apply → click **Check connection**. It is only really up when you see `warp=on`. The check runs only when you press the button; opening or refreshing the page does not start a test.

<details>
<summary><b>About registration</b></summary>

When you click register, the plugin calls Cloudflare's free device-registration API and gets back a set of device credentials (device ID, private key, token, endpoint), stored in `/etc/usque/config.json`. It is not a device under your Cloudflare account, so it does not show up in the Cloudflare dashboard and cannot be deleted there; to change identity, just register again and the new credentials overwrite the old ones. This tier is free WARP, not WARP+.

Repeated registrations from the same broadband connection in a short time get rate-limited and fail. On failure the plugin keeps the old account; wait a while and try again instead of clicking repeatedly.

</details>

<details>
<summary><b>Account upkeep: refresh, WARP+ and Zero Trust</b></summary>

- **Refresh account**: the **Refresh account** button on the overview re-enrolls the existing key for the current device, refreshing its IPv4/IPv6 and endpoints (the device ID and access token are kept, the device identity and key type do not change). This helps after a Zero Trust address change or when endpoints stop working. It writes a temporary copy and replaces the account only after validation; a failure keeps the old account, and a running service restarts automatically on success.
- **WARP+ license**: the **WARP+ license** button on the overview binds a License Key (formatted `xxxxxxxx-xxxxxxxx-xxxxxxxx`, three groups of 6–16 letters or digits) or removes the license from this device. The key is sent only to Cloudflare and is never stored in the local configuration; once removed it can be used on another device. Re-run the connection test after binding — the WARP row notes whether WARP+ is active.
- **Zero Trust**: enter a team token under the **Account** tab on the settings page, then click **Register account** to register with `--jwt`; for this, set the TLS server name under the **Transport** tab to `zt-masque.cloudflareclient.com`. The team token is used only for the registration request and never appears in status or check output.
- **Device key type**: new registrations default to P-256 (`secp256r1`), with P-384 (`secp384r1`, understood only by usque) as an option. An existing account keeps its key type regardless of the setting.

</details>

### Two common pitfalls

- **A passing check only means that one request got through**, not that the line is stable long-term. Speed on this route fluctuates; re-test first when it feels slow instead of changing the configuration right away.
- **Websites won't open after TUN takes over**: tick `Route LAN DNS into the tunnel` in settings. A common case is traffic entering the tunnel while domain names resolve to a bogus address, leaving pages spinning forever.

## Endpoints and transport

By default it uses the Cloudflare WARP entry recorded in the account over HTTP/3 (QUIC). When that entry IP is blocked by the line (typically all checks red while other websites work fine) or UDP does not get through, adjust the **Transport** tab on the settings page; the account file is not touched:

- **Transport**: `HTTP/3 · QUIC` by default. When UDP 443 is blocked or QUIC is unstable, switch to `HTTP/2 · TCP`. HTTP/2 reads `endpoint_h2_v4` / `endpoint_h2_v6` from the account and falls back to the default entry `162.159.198.2` for older accounts without those fields.
- **Endpoint address**: pick another preset entry from the dropdown, or choose the IPv6 entry recorded in the account (`-6` is added automatically).
- **Endpoint port / tunnel MTU / TLS server name (SNI)**: `443`, `1280` and the upstream default respectively. Change them only when the network or the server requires it; for Zero Trust set the SNI to `zt-masque.cloudflareclient.com`.
- **UDP forwarding switch**: **UDP forwarding** on the Connection tab is on by default (SOCKS5 relays UDP over MASQUE CONNECT-UDP). Turning it off switches the proxy to the TCP-only L4 engine, HTTP/3 only, ignoring MTU and SNI; endpoint and port settings still apply.

Preset entries: `162.159.198.1`, `162.159.198.2`, `162.159.198.3`, `162.159.192.1`, `162.159.193.1`, `162.159.195.1`, `162.159.204.1`.

Field-tested: when `162.159.198.2` was blocked, `162.159.198.1` built the tunnel fine.

## Endpoint subscription

Set an HTTPS plain-text list URL under **Endpoint subscription URL** on the **Transport** tab (only `https://`, at most 2048 bytes, no spaces). One endpoint per line:

```text
162.159.198.1:443@main entry
[2606:4700:103::1]:443@IPv6
203.0.113.10
# lines starting with # or // are ignored
```

- Accepts `IP`, `IP:port` and `[IPv6]:port`, with an optional `@note`; when the port is omitted the current **Endpoint port** (default 443) is used.
- Public unicast addresses only: private, loopback, CGNAT, link-local, multicast and documentation ranges are dropped; duplicates are removed, at most 512 entries, list body at most 512 KiB.
- The **Endpoint subscription** button on the overview opens the list. **Refresh list** downloads it again and caches it at `/etc/usque/endpoints.list`; **Use** on an entry writes its address and port to **Endpoint address** / **Endpoint port** and commits them, restarting a running service; then click **Check connection** again to verify.
- Editing **Endpoint address** by hand does not change the cache; it updates on the next **Use** or **Refresh list**. A subscription only switches the entry point and does not change the WARP egress region.

## Encrypted DNS (DoH)

- **LAN DNS hijack (standalone)**: in TUN mode just tick **Hijack LAN DNS into the tunnel** — no LAN traffic takeover required. Every port-53 query from this device (UDP/TCP, IPv4 and IPv6, any destination, including 8.8.8.8 and IPv6 DNS advertised via RA) is resolved through the in-tunnel resolver and leaves via WARP. **LAN DNS upstream (plain)** picks the plain-text servers the resolver forwards to (IPv4, optional `:port` or `#port`, e.g. `1.1.1.1:53`); leave empty for Cloudflare 1.1.1.1 / 1.0.0.1. With **LAN DNS encryption** set to `DoH`, a local `https-dns-proxy` (install it; listens on `127.0.0.1:25754`) encrypts queries; startup fails with `dns_helper_missing` when missing. The rewrite runs before dnsmasq's own DNSMASQ HIJACK, so the two do not conflict.
- **SOCKS5 / L4 proxy DNS**: the upstream core only supports plain DNS (`-d` servers, default Quad9 9.9.9.9 / 149.112.112.112). Under **Proxy DNS resolution** choose `Upstream default`, `Resolve on this router` or `Use the router resolver`, and optionally set **Proxy DNS servers** to IPv4/IPv6 addresses. There is no DoH here; use the TUN DoH option when you need encrypted DNS end to end.

## Post-quantum, L4 and congestion control

- **Require post-quantum key exchange**: adds `--require-pq` to the core, allowing only the hybrid X25519MLKEM768 key exchange and aborting otherwise; endpoint signatures stay classical.
- **UDP forwarding (SOCKS5)**: turning it off switches the proxy to the TCP-only L4 engine (`l4-socks`): one direct HTTP/3 CONNECT stream per TCP connection, less CPU, HTTP/3 only, and **Tunnel MTU** / **TLS server name (SNI)** are ignored (the core uses its own fixed SNI). Listen address, port, authentication, endpoint/port, the post-quantum switch and proxy DNS settings still apply; there is no `--always-reconnect`.
- **TCP congestion control**: choose `Do not change`, `BBR`, `CUBIC` or `Reno`; the option only appears when the transport is HTTP/2 (hidden for HTTP/3, which keeps the kernel default). On start it checks the algorithms available in the kernel; an unsupported choice logs a warning and keeps the default (install `kmod-tcp-bbr` for BBR), and only an invalid name fails with `invalid_congestion`. HTTP/3 runs over QUIC inside the upstream core, which only implements Reno and cannot be changed here.
- **Egress region (experimental)**: the same mechanism as the usque app — the WARP connection is first established through a helper so Cloudflare assigns an exit in the target region, then the same QUIC connection migrates back to the direct path and no longer touches the helper. Helpers can be one of your own interfaces (WireGuard / second WAN) or a VPN Gate public node (refresh the list with the **Public helpers** button on the overview; requires `openvpn-openssl`; the plugin generates the config from an allowlist, and public helpers only see encrypted QUIC packets towards Cloudflare — they cannot read the tunnel payload). Set the two-letter country code and save & apply; on failure the default region is kept, and Test connection plus the system log show the actual exit.

## Local proxy and authentication

SOCKS5 defaults to listening on `127.0.0.1` with port `1080`, and does not touch routing or DNS; there is no HTTP proxy mode. The listen address accepts IPv6 (e.g. `::`) for LAN IPv6 clients; whether the Cloudflare connection itself uses IPv4 or IPv6 follows the endpoint (a custom IPv6 endpoint or `auto6` adds `-6`), independent of the listen address. Changing the listen address exposes the proxy to every reachable client — set **Proxy username** and **Proxy password** first (both are required; setting only one fails at startup). The credentials live in `/etc/config/usque` and are passed only to the local proxy process. For proxy name resolution under SOCKS5 and L4, use **Proxy DNS resolution** and **Proxy DNS servers**.

## Design points

- **Two ways to use it**: SOCKS5 proxy for apps that use a proxy on purpose; TUN to take over a chosen LAN device's IPv4 and IPv6, with selected ranges kept on the direct route.
- **State shown clearly**: account, process and routing are displayed separately; the connection check runs three paths (WARP itself, an overseas site, a domestic site) with latency and signal bars — one success does not mean long-term stability. The check runs only when you click **Check connection**; opening or refreshing the page does not start it, keeping router load low. The overview also shows the current mode, transport, endpoint, and the egress IP, region and Cloudflare colo from the latest check.
- **Accounts are never deleted before replacement**: registration and account refresh both run serially; the old file is only replaced after the new account verifies, and a failure keeps the old account. WARP+ license binding and removal are serialized as well.
- **Network resources have owners**: it refuses to occupy another program's policy table, mark or firewall configuration, and cleans up from the startup snapshot when stopped.
- **Lightweight UI**: native LuCI, no Node frontend runtime dependency, no online fonts, works on phones and with the host theme.

## Screenshots

<details open>
<summary><b>Desktop screenshots</b></summary>
<br>
<table>
<tr>
<td align="center"><b>Overview</b><br><img width="420" src="https://raw.githubusercontent.com/kenzok8/kenzok8/main/screenshot/usque/usque-overview.png"></td>
<td align="center"><b>Settings</b><br><img width="420" src="https://raw.githubusercontent.com/kenzok8/kenzok8/main/screenshot/usque/usque-settings.png"></td>
</tr>
<tr>
<td align="center"><b>Logs</b><br><img width="420" src="https://raw.githubusercontent.com/kenzok8/kenzok8/main/screenshot/usque/usque-logs.png"></td>
<td align="center"><b>Updates</b><br><img width="420" src="https://raw.githubusercontent.com/kenzok8/kenzok8/main/screenshot/usque/usque-updates.png"></td>
</tr>
</table>
</details>

## Installation and building

| Firmware | Package format | Build matrix |
| --- | --- | --- |
| OpenWrt / ImmortalWrt 24.10 | IPK | x86_64, four AArch64 variants, two ARMv7 variants |
| OpenWrt / ImmortalWrt 25.12 | APK | Same as above |

AArch64 package architectures are `aarch64_generic`, `aarch64_cortex-a53`, `aarch64_cortex-a72`, `aarch64_cortex-a76`; ARMv7 are `arm_cortex-a7_neon-vfpv4` and `arm_cortex-a9`. ARM picks the upstream armv5/v6/v7 binary by CPU. The MIPS mapping stays in the Makefile but is not in the build matrix, and its float ABI and on-device behavior are not yet verified.

Download the `usque` and `luci-app-usque` packages matching your firmware and architecture from [Releases](https://github.com/kenzok8/openwrt-usque/releases) (`luci-app-usque` is architecture-independent), plus the matching checksum file, and verify before installing:

```sh
sha256sum -c SHA256SUMS-24.10  # OpenWrt 24.10
sha256sum -c SHA256SUMS-25.12  # OpenWrt 25.12
```

Then install through the LuCI package page or the firmware package manager. Do not mix IPK, APK, or packages for another architecture. Dependencies should come from a firmware feed matching the current kernel — see below.

Alternatively, add this repository as a feed in the OpenWrt SDK and build `usque` and `luci-app-usque`; or use the repo's `Build OpenWrt packages` workflow, which only keeps build artifacts with a `SHA256SUMS` file — it does not publish or sign a package feed.

## Dependencies

| Package | Purpose |
| :--- | :--- |
| `kmod-tun` | TUN device |
| `ip-full` | Full iproute2, for policy routing and rule management |
| `ca-bundle` | CA certificate bundle, for curl to reach Cloudflare over HTTPS |
| `jsonfilter` | Parses JSON from registration responses and ubus output |
| `firewall4` | nftables firewall rules |
| `curl` | HTTPS requests for registration and connection checks |
| `flock` | Serializes registration |
| `ubus` | Queries service status and network interfaces |
| `coreutils-timeout` | Registration timeout control |
| `luci-base` | LuCI runtime dependency (`luci-app-usque`) |
| `https-dns-proxy` | Optional: required for DoH under TUN LAN DNS; startup fails with `dns_helper_missing` when missing |
| `openvpn-openssl` | Optional: required when the egress region uses a VPN Gate public node |

See `usque/Makefile` and `luci-app-usque/Makefile` for the complete dependencies.

## Usage

The account lives in `/etc/usque/config.json`, directory mode `700`, file mode `600`. Status and check endpoints never return the account private key, token, or full configuration; do not paste that file into a public issue. Whether uninstalling keeps the configuration depends on the package manager — back it up yourself beforehand.

<details>
<summary><b>TUN traffic scope</b></summary>

- Pick a TUN name not used by another network; the LAN device should belong to the firewall `lan` zone, `br-lan` by default.
- With LAN takeover on, only forwarded IPv4 from the chosen device is handled. Private addresses, `100.64.0.0/10`, multicast and the WARP endpoint keep their original paths.
- **Direct bypass**: list IPv4/IPv6 addresses or CIDRs (comma or space separated, e.g. `203.0.113.0/24, 198.51.100.7, 2001:db8::/32`) to keep those destinations on the original route instead of the tunnel, for both families.
- **LAN IPv6 takeover**: with `Route LAN IPv6` ticked, forwarded IPv6 from the device also enters the tunnel (a separate `ip -6` policy rule sharing table 257 and mark `0x7573`). Tunnel IPv6 is NAT66-masqueraded via the firewall `masq6` option, so the egress is the tunnel's IPv6; the side effect is that clients' IPv6 privacy-extension addresses do not survive the tunnel. Link-local, ULA, multicast and the WARP endpoint stay direct by default. Ticking only IPv6 without IPv4 is allowed.
- **IPv6 DNS**: DNS takeover applies to IPv4 and IPv6 queries alike (the port rewrite covers both); router DNS is unchanged unless the DNS option is ticked.
- With **Hijack LAN DNS into the tunnel** ticked, the chosen device's DNS (IPv4 and IPv6 alike) goes through the in-tunnel resolver; other clients and the router's own DNS are unaffected, and LAN traffic takeover is not required — DNS-only is fine. This works by temporarily rewriting the query destination port, without touching the system's existing DNS hijack rules, and it reverts automatically on stop; setting **LAN DNS encryption** to `DoH` additionally sends queries through a local `https-dns-proxy` (install it separately).
- Do not treat it as a full-protocol, full-device VPN.
- The router's main default route is untouched. If the standalone table `257`, mark `0x7573`, or priorities `25700/25701` are taken by another program, takeover is refused.
- While enabled, a disappearing TUN keeps the blocking route and the taken-over IPv4 waits for reconnect; **the original path is restored after Usque stops**.
- Stopping manually does not change the autostart setting. Only unchecking Enable and saving & applying turns autostart off.

</details>

## Verification and troubleshooting

```sh
# Local source check, does not contact Cloudflare
bash scripts/check.sh

# Router status, returns no account credentials
/usr/share/usque/status.sh

# Manual connectivity check, does not register an account
/usr/share/usque/diagnostics.sh

# System log, check for sensitive info before sharing
logread -e usque
```

If the page still looks old after an upgrade or after replacing UI files (e.g. the overview page still carries the settings form), force-refresh once: `Cmd + Shift + R` on Mac, `Ctrl + Shift + R` on Windows.

If the process shows as running but checks fail, first verify the actual proxy address, port, TUN routing, and external network. Changing the listen address may expose an unauthenticated proxy to other reachable clients — only use it on a trusted network and restrict the firewall. If checks time out or all fail while other websites work, switch **Transport** from HTTP/3 to HTTP/2 and test again to rule out blocked UDP; on success the overview shows the egress IP, region and Cloudflare colo, and `-` before a test or after a failure.

At boot the service waits for the default route and the firewall (up to about 2 minutes) before starting, so "could not apply firewall rules" right after a reboot no longer happens; failed `fw4 reload` calls are retried. Stopping is best-effort: cleanup failures are retried once and logged instead of failing the stop, and leftovers are swept on the next start.

Startup errors: `invalid_congestion` means the TCP congestion control value is not a valid name — set it back to `Do not change`; if the kernel lacks the chosen algorithm a warning is logged and the default is kept, without refusing to start; `dns_helper_missing` means `https-dns-proxy` is not installed — install it or set **LAN DNS encryption** back to `Off`; `invalid_dns` means the proxy DNS mode, DNS servers or DoH URL is invalid. If the endpoint subscription fails to download, check that the URL is reachable, uses `https://`, and the list contains valid public addresses.

## Maintenance and documentation

- `.github/workflows/build.yml`: packaging and artifact checks across two SDKs and seven architectures.
- `.github/workflows/release.yml`: on a `v*` tag, runs the full matrix and creates a draft Release; the maintainer fills in the notes before publishing.
- `.github/workflows/upstream.yml`: checks the upstream stable release and prepares a candidate for review; it never changes main or publishes on its own.
- `.github/dependabot.yml`: checks GitHub Actions dependencies weekly.
- `.github/workflows/docs.yml`: generates the user guide from package metadata and deploys it to [GitHub Pages](https://kenzok8.github.io/openwrt-usque/).

Build the docs locally: `python3 scripts/build-docs.py`, output in `artifacts/docs/`. The docs site is a lightweight static guide with search, light/dark mode, mobile navigation and a 404 page.

## Credits and license

The core and prebuilt archives come from [Diniboy1123/usque v5.0.0](https://github.com/Diniboy1123/usque/releases/tag/v5.0.0), with SHA256 pinned from the upstream `checksums.txt`; the core is MIT-licensed. The OpenWrt integration scripts, LuCI interface and documentation are [GPL-3.0-only](LICENSE), and both licenses are installed with the packages.

This is an unofficial integration, with no affiliation with or endorsement by Cloudflare.
