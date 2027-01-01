#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
#
# 指定 WARP 出口地区（实验性）。原理与 usque-app 相同：
#   1. 启动时把 usque 核心发往 WARP 端点的流量临时引到辅助出口（如自备的
#      WireGuard/第二 WAN），Cloudflare 按入口位置在目标地区分配出口；
#   2. 隧道建立后撤掉辅助路由，QUIC 连接迁移回本网直连，出口地区保持；
#   3. 迁移后做一次连通检测并记录实际出口 IP/地区/机房。
#
#   on <iface> <endpoint> <port>   建立标记规则与辅助路由表
#   wait <token> <seconds> <country>   等待隧道建立后撤掉辅助规则并验证出口
#   off                            清理本脚本占用的资源
#
# 只复用自备的辅助出口；不内置任何公共 VPN 节点列表。
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
. /usr/share/usque/lib.sh

cmd=${1:-}
case "$cmd" in
on)
	iface=${2:-}
	endpoint=${3:-}
	port=${4:-443}
	;;
wait)
	token=${2:-}
	secs=${3:-45}
	country=${4:-}
	;;
off)
	;;
*)
	echo 'usque: region.sh on <iface> <endpoint> <port> | wait <token> <seconds> [country] | off' >&2
	exit 1
	;;
esac

fail() {
	echo "$1" >&2
	exit 1
}

log() { logger -t usque "$1"; }

# 本脚本独占的资源：表 258、标记 0x7574、优先级 25710、nft 表 inet usque_region
region_cleanup() {
	while ip rule del fwmark "$USQUE_REGION_MARK" table "$USQUE_REGION_TABLE" priority "$USQUE_REGION_PRIO" 2> /dev/null; do :; done
	ip route flush table "$USQUE_REGION_TABLE" 2> /dev/null || true
	if nft list table inet usque_region 2> /dev/null | grep -q 'comment "managed-by-usque"'; then
		nft delete table inet usque_region
	fi
}

region_off() {
	region_cleanup
	log "helper exit routing removed"
}

case "$cmd" in
on)
	valid_ifname "$iface" && [ -d "/sys/class/net/$iface" ] || fail region_helper_missing
	valid_endpoint "$endpoint" || fail region_invalid_endpoint
	valid_port "$port" || fail region_invalid_endpoint
	gwline=$(ip -4 route show default 2> /dev/null | grep "dev $iface" | head -n 1 || true)
	gw=
	case "$gwline" in
	*via\ *)
		gw=${gwline#*via }
		gw=${gw%% *}
		valid_ipv4 "$gw" || gw=
		;;
	esac
	if ip rule show 2> /dev/null | grep -Eq "(^|[[:space:]])$USQUE_REGION_PRIO:|fwmark (${USQUE_REGION_MARK}|0x7574)"; then
		fail region_rule_conflict
	fi
	[ -z "$(ip route show table "$USQUE_REGION_TABLE" 2> /dev/null)" ] || fail region_table_conflict
	if nft list table inet usque_region > /dev/null 2>&1; then
		nft list table inet usque_region 2> /dev/null | grep -q 'comment "managed-by-usque"' || fail region_table_conflict
		nft delete table inet usque_region
	fi
	ip route replace default ${gw:+via "$gw"} dev "$iface" table "$USQUE_REGION_TABLE"
	ip rule add fwmark "$USQUE_REGION_MARK" table "$USQUE_REGION_TABLE" priority "$USQUE_REGION_PRIO"
	if valid_ipv4 "$endpoint"; then
		family=ip
	else
		family=ip6
	fi
	nft -f - << EOF
table inet usque_region {
 comment "managed-by-usque"
 chain out {
  type route hook output priority mangle; policy accept;
  $family daddr "$endpoint" udp dport "$port" meta mark set $USQUE_REGION_MARK
  $family daddr "$endpoint" tcp dport "$port" meta mark set $USQUE_REGION_MARK
 }
}
EOF
	log "helper exit routing via $iface (endpoint $endpoint:$port)"
	;;
wait)
	safe_token "$token" || fail region_invalid_token
	case "$secs" in '' | *[!0-9]*) secs=45 ;; esac
	[ "$secs" -ge 5 ] && [ "$secs" -le 300 ] || secs=45
	sleep "$secs"
	# 隧道已应建立：撤掉辅助路由，QUIC 连接迁移回本网直连（同 usque-app 做法）
	while ip rule del fwmark "$USQUE_REGION_MARK" table "$USQUE_REGION_TABLE" priority "$USQUE_REGION_PRIO" 2> /dev/null; do :; done
	if nft list table inet usque_region 2> /dev/null | grep -q 'comment "managed-by-usque"'; then
		nft delete table inet usque_region
	fi
	ip route flush table "$USQUE_REGION_TABLE" 2> /dev/null || true
	log "helper exit routing removed; WARP connection migrates back to the direct path"
	sleep 10
	# 与 usque app 相同：trace 连查 3 次，查到 warp=on 且带 loc 才算数
	i=0
	exit_ip=
	loc=
	colo=
	while [ "$i" -lt 3 ]; do
		if out=$(/usr/share/usque/diagnostics.sh 2> /dev/null); then
			warp=$(printf '%s' "$out" | jsonfilter -e '@.warp' 2> /dev/null || true)
			if [ "$warp" = on ] || [ "$warp" = plus ]; then
				exit_ip=$(printf '%s' "$out" | jsonfilter -e '@.ip' 2> /dev/null || true)
				loc=$(printf '%s' "$out" | jsonfilter -e '@.loc' 2> /dev/null || true)
				colo=$(printf '%s' "$out" | jsonfilter -e '@.colo' 2> /dev/null || true)
				break
			fi
		fi
		sleep 3
		i=$((i + 1))
	done
	if [ -n "$loc" ]; then
		log "WARP exit region check: ip=$exit_ip loc=$loc colo=$colo"
		if [ -n "$country" ] && [ "$loc" != "$country" ]; then
			log "warning: exit country $loc does not match requested $country; the helper may not exit there"
		fi
	else
		log "warning: exit region check failed; verify with Test connection in LuCI"
	fi
	# 公共辅助连接的使命已完成，无论来源如何都清掉
	if [ -x /usr/share/usque/vpngate.sh ]; then /usr/share/usque/vpngate.sh stop || true; fi
	;;
off)
	region_off
	;;
esac
