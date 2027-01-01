#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
. /usr/share/usque/lib.sh
CONF=/etc/usque/config.json
registered=false
running=false
tun_present=false
route_ready=false
enabled=false
version=
mode=unknown
transport=h3
error=
lan_routing=false
lan6_routing=false
dns_routing=false
endpoint_used=
pid=0
ui_version=$(tr -cd '0-9A-Za-z._+-' < /usr/share/luci-app-usque/version 2> /dev/null || true)

if [ -f "$CONF" ]; then
	id=$(jsonfilter -i "$CONF" -e '@.id' 2> /dev/null || true)
	key=$(jsonfilter -i "$CONF" -e '@.private_key' 2> /dev/null || true)
	token=$(jsonfilter -i "$CONF" -e '@.access_token' 2> /dev/null || true)
	endpoint=$(jsonfilter -i "$CONF" -e '@.endpoint_v4' 2> /dev/null || true)
	if [ -n "$id" ] && [ -n "$key" ] && [ -n "$token" ] && [ -n "$endpoint" ] && [ "$id" != null ] && [ "$key" != null ] && [ "$token" != null ] && valid_ipv4 "$endpoint"; then registered=true; else error=account_invalid; fi
else
	error=account_missing
fi

uci -q get usque.main.enabled 2> /dev/null | grep -qx 1 && enabled=true || true
mode=$(uci -q get usque.main.mode 2> /dev/null || echo unknown)
case "$mode" in socks | l4-socks | tun) : ;; *)
	mode=unknown
	if [ -z "$error" ]; then error=invalid_mode; fi
	;;
esac
transport=$(uci -q get usque.main.transport 2> /dev/null || true)
case "$transport" in h2) : ;; *) transport=h3 ;; esac
# SOCKS5 + UDP 关闭就是 L4 引擎，对外按 L4 展示
if [ "$mode" = socks ] && [ "$(uci -q get usque.main.proxy_udp 2> /dev/null || true)" = 0 ]; then
	mode=l4-socks
fi
# L4 模式只支持 HTTP/3
case "$mode" in l4-socks) transport=h3 ;; esac
uci -q get usque.main.route_lan 2> /dev/null | grep -qx 1 && lan_routing=true || true
uci -q get usque.main.route_lan6 2> /dev/null | grep -qx 1 && lan6_routing=true || true
# 版本由包写入文件；页面每 5 秒轮询一次，不能每次都去启动核心
version=$(tr -cd '0-9A-Za-z._+-' < /usr/share/usque/version 2> /dev/null || true)
endpoint_used=$(uci -q get usque.main.endpoint 2> /dev/null || true)
if [ "$transport" = h2 ]; then
	ep_v4_field=endpoint_h2_v4
	ep_v6_field=endpoint_h2_v6
else
	ep_v4_field=endpoint_v4
	ep_v6_field=endpoint_v6
fi
if [ "$endpoint_used" = auto6 ]; then
	endpoint_used=$(jsonfilter -i "$CONF" -e "@.$ep_v6_field" 2> /dev/null || true)
elif ! valid_endpoint "${endpoint_used:-}" 2> /dev/null; then
	endpoint_used=$(jsonfilter -i "$CONF" -e "@.$ep_v4_field" 2> /dev/null || true)
	[ -n "$endpoint_used" ] || [ "$transport" != h2 ] || endpoint_used=162.159.198.2
fi
valid_endpoint "${endpoint_used:-}" 2> /dev/null || endpoint_used=
if [ -z "$version" ]; then
	raw=$(/usr/bin/usque -c '' version 2> /dev/null | sed -n 's/^usque version: //p' | head -n 1 || true)
	version=$(printf '%s' "$raw" | tr -cd '0-9A-Za-z._+-')
fi

service_json=$(ubus call service list '{"name":"usque"}' 2> /dev/null || true)
core_running=$(printf '%s' "$service_json" | jsonfilter -e '@.usque.instances.core.running' 2> /dev/null || true)
core_pid=$(printf '%s' "$service_json" | jsonfilter -e '@.usque.instances.core.pid' 2> /dev/null || true)
[ "$core_running" = true ] && running=true || true
case "$core_pid" in '' | *[!0-9]*) : ;; *) pid=$core_pid ;; esac
if [ "$mode" = tun ]; then
	ifname=$(uci -q get usque.main.ifname 2> /dev/null || echo usque)
	[ -d "/sys/class/net/$ifname" ] && tun_present=true || true
	if [ "$running" = true ] && [ "$tun_present" = true ] && ip -4 route show table 257 | grep -q "default dev $ifname"; then route_ready=true; fi
fi
if [ "$mode" = tun ] && [ "$running" = true ] && [ "$tun_present" != true ]; then error=tun_missing; fi

# DNS 接管只在服务真的跑起来时才算数
if [ "$running" = true ] && [ "$lan_routing" = true ] &&
	uci -q get usque.main.route_dns 2> /dev/null | grep -qx 1 && dns_alive; then
	dns_routing=true
fi
if [ -s /var/run/usque/error ]; then
	last_error=$(cat /var/run/usque/error)
	case "$last_error" in account_missing | account_invalid | invalid_mode | invalid_interface | invalid_bind | invalid_port | route_failed | firewall_failed | lan_zone_mismatch | dns_failed | invalid_endpoint | invalid_transport | invalid_mtu | invalid_sni | invalid_proxy_auth | invalid_bypass | invalid_dns | invalid_congestion | dns_helper_missing) error=$last_error ;; esac
fi
printf '{"registered":%s,"running":%s,"pid":%s,"version":"%s","ui_version":"%s","mode":"%s","transport":"%s","tun_present":%s,"route_ready":%s,"lan_routing":%s,"lan6_routing":%s,"dns_routing":%s,"enabled":%s,"error":"%s","endpoint":"%s"}\n' "$registered" "$running" "$pid" "$version" "$ui_version" "$mode" "$transport" "$tun_present" "$route_ready" "$lan_routing" "$lan6_routing" "$dns_routing" "$enabled" "$error" "$endpoint_used"
