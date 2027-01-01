<p align="center"><img src="https://raw.githubusercontent.com/kenzok8/kenzok8/main/screenshot/usque/usque-logo.png" width="88" height="88" alt="Usque"></p>
<h1 align="center">Usque for OpenWrt</h1>
<p align="center">看清 WARP 连接，掌握流量去向。</p>

<p align="center"><a href="README_en.md">English</a> · 中文</p>

<p align="center">
<a href="https://github.com/kenzok8/openwrt-usque/releases"><img alt="Release" src="https://img.shields.io/github/v/release/kenzok8/openwrt-usque?include_prereleases&color=a74414"></a>
<a href="https://github.com/kenzok8/openwrt-usque/releases"><img alt="Downloads" src="https://img.shields.io/github/downloads/kenzok8/openwrt-usque/total"></a>
<a href="https://github.com/kenzok8/openwrt-usque/commits/main"><img alt="Last commit" src="https://img.shields.io/github/last-commit/kenzok8/openwrt-usque"></a>
<a href="https://github.com/kenzok8/openwrt-usque/stargazers"><img alt="GitHub stars" src="https://img.shields.io/github/stars/kenzok8/openwrt-usque"></a>
<a href="https://github.com/kenzok8/openwrt-usque/issues?q=is%3Aissue+is%3Aclosed"><img alt="Closed issues" src="https://img.shields.io/github/issues-closed/kenzok8/openwrt-usque"></a>
<a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/license-GPL--3.0--only-536659"></a>
<a href="actions/workflows/build.yml"><img alt="Build" src="https://github.com/kenzok8/openwrt-usque/actions/workflows/build.yml/badge.svg"></a>
</p>

[Usque](https://github.com/Diniboy1123/usque) 通过 MASQUE 连接 Cloudflare WARP。本项目提供 OpenWrt 软件包、原生 LuCI 控制台、账号管理和 TUN 路由管理，上游核心保持 `v5.0.0`，不修改核心代码。

使用指南见[文档站](https://kenzok8.github.io/openwrt-usque/)。

## 这是什么

把路由器接到 Cloudflare WARP 上的插件。链路是：设备 → 路由器上的 Usque → 加密隧道 → Cloudflare 节点 → 目标网站。对网站来说，你的来源变成了 Cloudflare 那边的出口 IP。

不需要机场、不需要订阅、不需要 Cloudflare 账号，也不需要手写任何配置文件。

| 能做 | 不能做 |
| --- | --- |
| 换出口 IP，可选出口地区（实验性）：经辅助出口建立连接后迁回直连 | 出口地区依赖可用辅助（自备接口或 VPN Gate 公共节点）；页面只显示实际出口 |
| 给这一段链路加密，可在 HTTP/3 与 HTTP/2 之间切换（关闭 UDP 转发时仅 HTTP/3） | 不做域名分流，不能按网站决定走或直连；TUN 只支持按 IPv4 网段直连 |
| 本机 SOCKS5 代理（可加用户名密码、可监听 IPv6，UDP 转发可开关），或让指定 LAN 设备的 IPv4/IPv6 走隧道 | 不解锁地区内容，流媒体照样识别；IPv6 接管为 NAT66 伪装，隐私扩展地址在隧道内不生效 |
| 支持端点订阅列表、强制后量子密钥交换、局域网 DNS 的 DoH、TCP 拥塞控制、自定义端点/端口/SNI，可绑定 WARP+ 许可、用 Zero Trust 团队令牌注册 | 不是全设备、全协议 VPN：本机普通请求不自动接管；不提供 HTTP 代理模式。HTTP/3 的 QUIC 拥塞控制由上游固定为 Reno，无法切换 |

要按网站分流、要选节点、要跑机场订阅，用 Clash / mihomo 那一类。Usque 只负责一根固定的出口管子：够用、省心，但不替代代理全套功能；端点订阅只是从你自己的 HTTPS 列表切换接入入口，不是机场节点订阅。

### 三步用起来

1. 服务 → Usque，点 **注册账号**，勾选同意条款。凭据自动申请，不用去 Cloudflare 注册。
2. 选模式：SOCKS5 用默认 `127.0.0.1:1080`（UDP 转发默认开启，可在下面关闭）；想整台设备走就选 TUN 并指定 LAN 设备（默认已填）。
3. 勾 **启用并开机自启** → 保存并应用 → 点 **检测连接**，看到 `warp=on` 才算真通。页面打开或刷新时不会自动检测，只有按下按钮才会发起请求。

<details>
<summary><b>关于注册</b></summary>

点击注册时，插件会调用 Cloudflare 的免费设备注册接口，拿回一组设备凭据（设备 ID、私钥、令牌、端点），存到 `/etc/usque/config.json`。它不是你 Cloudflare 账号下的一台机器，所以在 Cloudflare 仪表盘里看不到，也删不掉；想换身份就是重新注册，新凭据覆盖旧的。这一档是免费 WARP，不是 WARP+。

同一宽带短时间反复注册会被限速，表现为注册失败。插件失败时会保留旧账号，等一会儿再试，别连点。

</details>

<details>
<summary><b>账号维护：刷新账号、WARP+ 与 Zero Trust</b></summary>

- **刷新账号**：概览页的 **刷新账号** 对现有设备重新登记现有密钥，刷新 IPv4/IPv6 与端点（设备 ID 和访问令牌沿用，不更换设备身份，密钥类型不变）。常用于 Zero Trust 地址变化或端点失效。先写临时副本，校验通过才替换，失败保留旧账号；服务运行中会在成功后自动重启。
- **WARP+ 许可**：概览页的 **WARP+ 许可** 可以绑定一个 License Key（形如 `xxxxxxxx-xxxxxxxx-xxxxxxxx`，三段各 6–16 位字母数字），或移除当前设备上的许可。密钥只发给 Cloudflare，不写入本地配置；移除后该密钥可给其他设备使用。绑定后重新检测连接，WARP 那行会注明 WARP+ 是否生效。
- **Zero Trust**：在设置页 **账号** 页签填入团队令牌后再点 **注册账号**，即用 `--jwt` 方式登记；此时 **传输** 页签的 TLS 服务器名填 `zt-masque.cloudflareclient.com`。团队令牌只用于注册请求，不会出现在状态或检测接口中。
- **设备密钥类型**：新注册默认 P-256（`secp256r1`），可选 P-384（`secp384r1`，仅 usque 自己识别）。已有账号的密钥类型不随设置改变。

</details>

### 两个容易踩的坑

- **检测通过只代表那一次请求通了**，不代表长期稳定。这条线路快慢会波动，卡顿时先重测，别急着改配置。
- **TUN 接管后打不开网站**，去设置里勾上`局域网 DNS 走隧道`。常见情况是流量进了隧道，域名却被解析成一个假地址，页面一直转圈。

## 接入点与传输

默认用账户里记录的 Cloudflare WARP 入口，走 HTTP/3（QUIC）。入口 IP 被线路封掉（常见现象是检测全红、但其他网站正常）或 UDP 不通时，在设置页的 **传输** 页签里调整，账户文件不会被改动：

- **传输**：默认 `HTTP/3 · QUIC`。UDP 443 被限或 QUIC 不稳定时切到 `HTTP/2 · TCP`；HTTP/2 读账户里的 `endpoint_h2_v4` / `endpoint_h2_v6`，老账户没有这两个字段时使用默认入口 `162.159.198.2`。
- **接入点**：在接入点下拉里选另一个预设入口，或按需选择账户中记录的 IPv6 入口（会自动加 `-6`）。
- **端点端口 / 隧道 MTU / TLS 服务器名（SNI）**：默认分别是 `443`、`1280`、上游默认值。只有网络或服务端有要求时才改；Zero Trust 的 SNI 填 `zt-masque.cloudflareclient.com`。
- **UDP 转发开关**：连接页签的 **UDP 转发** 默认开启（SOCKS5 经 MASQUE CONNECT-UDP 转发 UDP）。关闭后代理切到仅 TCP 的 L4 引擎，只支持 HTTP/3 并忽略 MTU 与 SNI，接入点与端口设置仍然生效。

预设入口：`162.159.198.1`、`162.159.198.2`、`162.159.198.3`、`162.159.192.1`、`162.159.193.1`、`162.159.195.1`、`162.159.204.1`。

实测：`162.159.198.2` 被封时，`162.159.198.1` 可以正常建隧道。

## 端点订阅

在设置页 **传输** 页签的 **端点订阅地址** 填入 HTTPS 纯文本列表地址（仅 `https://`，不超过 2048 字节，不能有空格），列表每行一个端点：

```text
162.159.198.1:443@主线入口
[2606:4700:103::1]:443@IPv6
203.0.113.10
# 以 # 或 // 开头的行会被忽略
```

- 支持 `IP`、`IP:端口`、`[IPv6]:端口`，可带 `@备注`；省略端口时沿用当前 **端点端口**（默认 443）。
- 只接受公网单播地址：内网、环回、CGNAT、链路本地、组播、文档地址等会被丢弃；重复项只保留一条，最多 512 条，列表正文最大 512 KiB。
- 概览页的 **端点订阅** 按钮打开列表：**刷新列表** 重新下载并缓存到 `/etc/usque/endpoints.list`；点某一项的 **使用** 会把该地址与端口写入 **接入点** / **端点端口** 并提交，服务运行中会自动重启，之后可再点 **检测连接** 验证。
- 手工改过 **接入点** 后缓存不会自动改变；下一次 **使用** 或 **刷新列表** 才会更新。订阅只是切换接入入口，不改变 WARP 出口地区。

## 加密 DNS（DoH）

- **LAN DNS 劫持（可独立使用）**：TUN 模式下勾选 **劫持 LAN DNS 进隧道** 即可，**不需要**同时接管 LAN 流量——该设备发出的所有 53 端口查询（UDP/TCP、IPv4/IPv6、无论目的地址，包括 8.8.8.8 和 RA 下发的 IPv6 DNS）都会改由隧道内解析器处理，经 WARP 出去。**LAN DNS 上游（明文）** 可指定解析器转发到的明文 DNS（IPv4，可带 `:端口` 或 `#端口`，如 `1.1.1.1:53`），留空用 Cloudflare 1.1.1.1 / 1.0.0.1。**LAN DNS 加密** 选 `DoH` 时由本机 `https-dns-proxy`（需安装，监听 `127.0.0.1:25754`）加密查询；未安装时报 `dns_helper_missing`。改写优先级早于 dnsmasq 自带的 DNSMASQ HIJACK，两者不冲突。
- **SOCKS5 / L4 的代理 DNS**：上游核心只支持明文 DNS（`-d` 指定服务器，默认 Quad9 9.9.9.9 / 149.112.112.112）；**代理 DNS 解析** 可选 `上游默认`、`在本机解析` 或 `使用路由器解析器`，并可在 **代理 DNS 服务器** 中填 IPv4/IPv6 地址。这部分不提供 DoH；需要全链路加密 DNS 时请用 TUN 的 DoH 选项。

## 后量子、L4 与拥塞控制

- **强制后量子密钥交换**：勾选后给核心加 `--require-pq`，只允许混合密钥交换 X25519MLKEM768，协商不到就中止并报错；端点签名仍是传统算法。
- **UDP 转发（SOCKS5）**：关闭后代理切换为仅 TCP 的 L4 引擎（`l4-socks`）：每个 TCP 连接直接打开一条 HTTP/3 CONNECT 流、CPU 占用更低、仅支持 HTTP/3，并忽略 **隧道 MTU** 与 **TLS 服务器名（SNI）**（核心使用固定 SNI）。监听地址、端口、认证、接入点/端口、后量子开关与代理 DNS 设置照常生效，没有 `--always-reconnect`。
- **TCP 拥塞控制**：可选 `不修改`、`BBR`、`CUBIC`、`Reno`，只在传输选 HTTP/2 时出现（HTTP/3 下隐藏并沿用内核默认）。启动时检查内核可用算法，不支持就记录一条警告并保持默认（BBR 需先安装 `kmod-tcp-bbr`），只有非法名称才报 `invalid_congestion`。HTTP/3 的 QUIC 拥塞控制由上游核心固定为 Reno，无法在此选择。
- **出口地区（实验性）**：与 usque app 相同的机制——先经辅助出口建立 WARP 连接，让 Cloudflare 按入口位置在目标地区分配出口，再把同一条 QUIC 连接迁回本网直连，之后不再经过辅助。辅助可选自备接口（WireGuard/第二 WAN）或 VPN Gate 公共节点（概览页“公共节点”按钮刷新列表；需安装 `openvpn-openssl`，配置由插件白名单生成，公共节点只见加密 QUIC 外层包，读取不了隧道载荷）。填好两位国家代码并保存应用即可；建立失败时保持默认地区，检测连接与系统日志会给出实际出口。

## 本地代理与认证

SOCKS5 默认监听 `127.0.0.1`，端口默认 `1080`，不修改路由或 DNS，也不提供 HTTP 代理模式。监听地址可填 IPv6（如 `::`）供局域网 IPv6 客户端接入；连接 Cloudflare 走 IPv4 还是 IPv6 由接入点决定（自定义 IPv6 接入点或 `auto6` 会加 `-6`），与监听地址无关。把监听地址改成其他地址，会把这个代理暴露给所有可达客户端——此时请先设置 **代理用户名** 和 **代理密码**（两项都要填，只填一项会在启动时报错）。凭据保存在 `/etc/config/usque`，只传给本机代理进程。SOCKS5 与 L4 下如需代理目标解析设置，可在 **代理 DNS 解析** 与 **代理 DNS 服务器** 中调整。

## 设计要点

- **两种使用方式**：SOCKS5 代理供主动使用代理的应用接入；TUN 可接管指定 LAN 的 IPv4 与 IPv6，并可把指定的网段留作直连。
- **状态讲清楚**：账号、进程和路由分开显示；连接检测分三条路径（WARP 本身、境外站点、境内站点）给出延迟和信号格，一次成功不代表长期稳定。检测只在点击 **检测连接** 按钮时执行，打开或刷新页面不会自动发起，避免增加路由器负载。概览还显示当前模式、传输方式、接入端点，以及最近一次检测得到的出口 IP、地区与 Cloudflare 机房代码。
- **账号不会先删再换**：注册和刷新账号都串行执行，新账号验证成功才替换旧文件，失败保留旧账号；WARP+ 许可的绑定与移除同样串行执行。
- **网络资源有归属**：拒绝占用其他程序的策略表、标记或防火墙配置，停止时按启动快照回收。
- **轻量界面**：原生 LuCI，无 Node 前端运行依赖，无在线字体，支持手机和宿主主题。

## 界面预览

<details open>
<summary><b>桌面截图</b></summary>
<br>
<table>
<tr>
<td align="center"><b>概览</b><br><img width="420" src="https://raw.githubusercontent.com/kenzok8/kenzok8/main/screenshot/usque/usque-overview.png"></td>
<td align="center"><b>设置</b><br><img width="420" src="https://raw.githubusercontent.com/kenzok8/kenzok8/main/screenshot/usque/usque-settings.png"></td>
</tr>
<tr>
<td align="center"><b>日志</b><br><img width="420" src="https://raw.githubusercontent.com/kenzok8/kenzok8/main/screenshot/usque/usque-logs.png"></td>
<td align="center"><b>更新</b><br><img width="420" src="https://raw.githubusercontent.com/kenzok8/kenzok8/main/screenshot/usque/usque-updates.png"></td>
</tr>
</table>
</details>

## 安装与构建

| 固件 | 包格式 | 构建矩阵 |
| --- | --- | --- |
| OpenWrt / ImmortalWrt 24.10 | IPK | x86_64、AArch64 四类、ARMv7 两类 |
| OpenWrt / ImmortalWrt 25.12 | APK | 同上 |

AArch64 包架构为 `aarch64_generic`、`aarch64_cortex-a53`、`aarch64_cortex-a72`、`aarch64_cortex-a76`；ARMv7 为 `arm_cortex-a7_neon-vfpv4`、`arm_cortex-a9`。ARM 根据 CPU 选择上游 armv5/v6/v7 程序。MIPS 映射保留在 Makefile 里，但不在构建矩阵内，浮点 ABI 和设备运行尚未验收。

从 [Releases](https://github.com/kenzok8/openwrt-usque/releases) 按固件与架构下载 `usque` 与 `luci-app-usque` 两个包（`luci-app-usque` 是通用包，不分架构）及对应校验文件，安装前校验：

```sh
sha256sum -c SHA256SUMS-24.10  # OpenWrt 24.10
sha256sum -c SHA256SUMS-25.12  # OpenWrt 25.12
```

再通过 LuCI 软件包页面或固件包管理器安装。不要混装 IPK、APK 或其他架构的包。依赖应从与当前内核匹配的固件源安装，见下。

也可以在 OpenWrt SDK 中把本仓库作为 feed，安装并编译 `usque` 与 `luci-app-usque`；或用仓库的 `Build OpenWrt packages` 工作流，它只保存带 `SHA256SUMS` 的构建 artifacts，不发布、不签发软件源。

## 依赖

| 包名 | 说明 |
| :--- | :--- |
| `kmod-tun` | TUN 设备 |
| `ip-full` | 完整版 iproute2，策略路由与规则管理 |
| `ca-bundle` | CA 证书包，curl 访问 Cloudflare HTTPS 用 |
| `jsonfilter` | 解析注册返回与 ubus 输出的 JSON |
| `firewall4` | nftables 防火墙规则 |
| `curl` | 注册与连接检测的 HTTPS 请求 |
| `flock` | 注册串行锁 |
| `ubus` | 查服务状态与网络接口 |
| `coreutils-timeout` | 注册超时控制 |
| `luci-base` | LuCI 运行依赖（`luci-app-usque`） |
| `https-dns-proxy` | 可选：TUN 局域网 DNS 启用 DoH 时需要，未安装时启动报 `dns_helper_missing` |
| `openvpn-openssl` | 可选：出口地区选择使用 VPN Gate 公共节点时需要 |

完整依赖见 `usque/Makefile` 与 `luci-app-usque/Makefile`。

## 使用

账号保存在 `/etc/usque/config.json`，目录权限 `700`、文件 `600`。状态与检测接口不返回账号私钥、令牌或完整配置；不要把该文件放进公开 issue。卸载保留配置的具体行为取决于包管理器，操作前自行安全备份。

<details>
<summary><b>TUN 的流量范围</b></summary>

- 选择未被其他网络占用的 TUN 名称，LAN 设备应属于防火墙 `lan` 区域，默认 `br-lan`。
- 开启 LAN 接管后，只处理指定设备转发的 IPv4。私网、`100.64.0.0/10`、组播及 WARP 端点保留原路径。
- **直连网段**：可填若干 IPv4/IPv6 地址或 CIDR（逗号或空格分隔，如 `203.0.113.0/24, 198.51.100.7, 2001:db8::/32`），这些目标绕过隧道走原路由，两个协议族都生效。
- **LAN IPv6 接管**：勾选 `接管 LAN IPv6` 后，该设备转发的 IPv6 也进隧道（独立的 `ip -6` 策略路由，同一张表 257 与标记 `0x7573`）。隧道 IPv6 通过防火墙 `masq6` 做 NAT66 伪装，出口是隧道分配的 IPv6；副作用是客户端的 IPv6 隐私扩展地址在隧道内不生效。链路本地、ULA、组播与 WARP 入口默认直连。仅勾选 IPv6、不勾 IPv4 也允许。`劫持 LAN DNS` 与流量接管互相独立，可单独使用。
- **IPv6 DNS**：DNS 接管对 IPv4/IPv6 查询同时生效（53 端口改写同样覆盖 IPv6）；不勾选 DNS 选项时路由器 DNS 也不变。
- 勾选 **劫持 LAN DNS 进隧道** 后，所选设备的 DNS（IPv4 与 IPv6 查询一样）改由隧道内解析器处理，其他客户端和路由器自身 DNS 不受影响；不需要开启 LAN 流量接管，只接管 DNS 也可以。这是临时改写查询目的端口实现的，不改系统原有的 DNS 劫持规则，停止后自动恢复；**LAN DNS 加密** 选 `DoH` 时会再经本机 `https-dns-proxy`（需单独安装）走加密查询。
- 不应把它当作全协议、全设备 VPN。
- 不修改路由器主默认路由。独立表 `257`、标记 `0x7573`、优先级 `25700/25701` 被其他程序占用时拒绝接管。
- 启用期间，TUN 消失时保留阻断路由，被接管的 IPv4 等待重连；**停止 Usque 后恢复原路径**。
- 手动停止不改变开机设置。取消启用并保存、应用，才会关闭开机启动。

</details>

## 校验与排障

```sh
# 本地源码检查，不访问 Cloudflare
bash scripts/check.sh

# 路由器状态，不返回账号凭据
/usr/share/usque/status.sh

# 手动联网检测，不注册账号
/usr/share/usque/diagnostics.sh

# 系统日志，分享前检查敏感信息
logread -e usque
```

升级或替换界面文件后，如果页面还是旧的（比如概览页仍带着设置表单），强制刷新一次页面即可：Mac 上 `Cmd + Shift + R`，Windows 上 `Ctrl + Shift + R`。

若显示进程运行但检测失败，先检查实际代理地址、端口、TUN 路由与外部网络。更改监听地址可能向其他可达客户端开放无认证代理，仅在可信网络使用并限制防火墙。若超时或全部失败而其他网站正常，可在 **传输** 里把 HTTP/3 换成 HTTP/2 再测，排除 UDP 被限的情况；检测成功后概览会显示出口 IP、地区和 Cloudflare 机房代码，未测或失败时显示 `-`。

开机自启会在默认路由与防火墙就绪后再启动（最多等约 2 分钟），避免刚开机时报“无法应用防火墙规则”；`fw4 reload` 失败会自动重试。停止服务是尽力而为：清理失败会重试一次并记日志，不会卡在“停止失败”，残留规则在下次启动前清扫。

启动报错时可按提示处理：`invalid_congestion` 表示 TCP 拥塞控制填了非法名称，改回 `不修改`；内核不支持所选算法时只会记一条日志警告并保持默认，不会拒绝启动；`dns_helper_missing` 表示未安装 `https-dns-proxy`，安装它或把 **LAN DNS 加密** 改回 `关闭`；`invalid_dns` 表示代理 DNS 模式、DNS 服务器或 DoH 地址不合法。端点订阅下载失败时检查订阅地址是否可达、是否为 `https://` 以及列表里是否有合法公网地址。

## 维护与文档

- `.github/workflows/build.yml`：两类 SDK、七架构打包与产物检查。
- `.github/workflows/release.yml`：打 `v*` tag 后跑完整矩阵，出草稿 Release，维护者补齐说明后发布。
- `.github/workflows/upstream.yml`：检查上游稳定版，生成待审阅候选，不自动改主线或发布。
- `.github/dependabot.yml`：每周检查 GitHub Actions 依赖。
- `.github/workflows/docs.yml`：从包元数据生成使用指南，部署到 [GitHub Pages](https://kenzok8.github.io/openwrt-usque/)。

本地构建文档：`python3 scripts/build-docs.py`，输出到 `artifacts/docs/`。文档站是轻量静态指南，包含搜索、深浅色、手机导航和 404 页面。

## 致谢与许可证

核心及预编译归档来自 [Diniboy1123/usque v5.0.0](https://github.com/Diniboy1123/usque/releases/tag/v5.0.0)，按上游 `checksums.txt` 固定 SHA256，核心遵循 MIT。OpenWrt 集成脚本、LuCI 和文档采用 [GPL-3.0-only](LICENSE)，两部分许可证随软件包安装。

本项目为非官方集成，与 Cloudflare 无隶属或背书关系。
