#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
. /usr/share/usque/lib.sh
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
cmd=${1:-}
token=${2:-}
iface=${3:-}
lan=${4:-}
route_lan=${5:-0}
endpoint=${6:-}
route_dns=${7:-0}
route_lan6=${8:-0}

valid_route() {
	safe_token "$token" && valid_ifname "$iface" && [ "$iface" != lo ] && [ "$iface" != br-lan ] || return 1
	case "$route_lan" in 0 | 1) : ;; *) return 1 ;; esac
	case "$route_lan6" in 0 | 1) : ;; *) return 1 ;; esac
	case "$route_dns" in 0 | 1) : ;; *) return 1 ;; esac
	# DNS 接管可以独立于流量接管：只劫持该 LAN 设备的 53 端口
	if [ "$route_dns" = 1 ]; then valid_ifname "$lan" || return 1; fi
	if [ "$route_lan" = 1 ] || [ "$route_lan6" = 1 ]; then
		valid_ifname "$lan" && [ "$lan" != "$iface" ] && valid_endpoint "$endpoint" || return 1
	fi
}

check_devices() {
	if [ -e "/sys/class/net/$iface" ]; then
		ip -d link show dev "$iface" 2> /dev/null | grep -Eq '(^|[[:space:]])tun([[:space:]]|$)' || return 1
	fi
	if [ "$route_lan" = 1 ] || [ "$route_lan6" = 1 ]; then [ -d "/sys/class/net/$lan" ]; fi
}

owner_cleanup_locked() {
	[ -f "$USQUE_ROUTE_STATE" ] || return 0
	read_route_state || {
		echo owner_state_invalid >&2
		return 1
	}
	[ "$state_token" = "$1" ] || return 0
	cleanup_token=$state_token
	while ip -4 rule del fwmark "$USQUE_MARK" lookup "$USQUE_TABLE" priority "$USQUE_PRIO" 2> /dev/null; do :; done
	while ip -4 rule del oif "$state_iface" lookup "$USQUE_TABLE" priority "$USQUE_PRIO_OIF" 2> /dev/null; do :; done
	ip -4 route del blackhole default metric 42760 table "$USQUE_TABLE" 2> /dev/null || true
	ip -4 route del default dev "$state_iface" metric 10 table "$USQUE_TABLE" 2> /dev/null || true
	while ip -6 rule del fwmark "$USQUE_MARK" lookup "$USQUE_TABLE" priority "$USQUE_PRIO" 2> /dev/null; do :; done
	ip -6 route del blackhole default metric 42760 table "$USQUE_TABLE" 2> /dev/null || true
	ip -6 route del default dev "$state_iface" metric 10 table "$USQUE_TABLE" 2> /dev/null || true
	if nft list table inet usque 2> /dev/null | grep -q 'comment "managed-by-usque"'; then nft delete table inet usque; fi
	if [ "$(cat "$USQUE_INSTANCE" 2> /dev/null || true)" = "$state_token" ]; then rm -f "$USQUE_INSTANCE"; fi
	rm -f "$USQUE_ROUTE_STATE"
	cleanup_fw=$state_route_lan
	cleanup_dns=$state_route_dns
}

# 防火墙和 DNS 都要在持锁期间之外调用，否则会自己等自己的路由锁
own_cleanup_outside_lock() {
	[ "${cleanup_dns:-0}" = 1 ] && /usr/share/usque/dns.sh off "${cleanup_token:-}" || true
	[ "${cleanup_fw:-0}" = 1 ] && /usr/share/usque/fw.sh off "${cleanup_token:-}" || true
}

# 状态文件丢了也要能收拾自己留下的东西：表 257、标记 0x7573 和 25700/25701
# 优先级都是本插件独占的，启动时如果被占会直接报冲突，不会误删。
sweep_orphans() {
	ip -4 rule del priority "$USQUE_PRIO" > /dev/null 2>&1 || true
	ip -4 rule del priority "$USQUE_PRIO_OIF" > /dev/null 2>&1 || true
	ip -4 route del blackhole default metric 42760 table "$USQUE_TABLE" > /dev/null 2>&1 || true
	ip -4 route del default dev "$iface" metric 10 table "$USQUE_TABLE" > /dev/null 2>&1 || true
	ip -6 rule del priority "$USQUE_PRIO" > /dev/null 2>&1 || true
	ip -6 route del blackhole default metric 42760 table "$USQUE_TABLE" > /dev/null 2>&1 || true
	ip -6 route del default dev "$iface" metric 10 table "$USQUE_TABLE" > /dev/null 2>&1 || true
	if nft list table inet usque 2> /dev/null | grep -q 'comment "managed-by-usque"'; then nft delete table inet usque; fi
	rm -f "$USQUE_ROUTE_STATE"
}

# 直连列表：先有私网与 WARP 端点，再并入用户配置的 IPv4/CIDR（单个地址按 /32）、
# IPv6/CIDR（单个地址按 /128），去重后分别写进 nft 集合
append_bypass() {
	local cidr
	cidr=$1
	case ", $bypass_all, " in *", $cidr, "*) return 0 ;; esac
	bypass_all="$bypass_all, $cidr"
	case "$cidr" in
	*:*)
		case "$cidr" in */*) : ;; *) cidr="$cidr/128" ;; esac
		case ", $bypass_v6, " in *", $cidr, "*) return 0 ;; esac
		bypass_v6="$bypass_v6, $cidr"
		;;
	*)
		case "$cidr" in */*) : ;; *) cidr="$cidr/32" ;; esac
		case ", $bypass_v4, " in *", $cidr, "*) return 0 ;; esac
		bypass_v4="$bypass_v4, $cidr"
		;;
	esac
}

case "$cmd" in
prepare)
	valid_route || {
		echo invalid_route_config >&2
		exit 1
	}
	check_devices || {
		echo device_conflict >&2
		exit 1
	}
	bypass_user=$(uci -q get usque.main.bypass_cidrs 2> /dev/null || true)
	valid_bypass_list "$bypass_user" || {
		echo invalid_bypass >&2
		exit 1
	}
	mkdir -p /var/run/usque
	cleanup_fw=0
	cleanup_dns=0
	acquire_lock
	if [ -f "$USQUE_ROUTE_STATE" ]; then
		read_route_state || {
			release_lock
			echo owner_state_invalid >&2
			exit 1
		}
		owner_cleanup_locked "$state_token"
	fi
	rules=$(ip -4 rule show)
	if printf '%s\n' "$rules" | grep -Eq "fwmark (${USQUE_MARK}|0x7573)|(^|[[:space:]])25700:|(^|[[:space:]])25701:"; then
		release_lock
		echo route_rule_conflict >&2
		exit 1
	fi
	if [ -n "$(ip -4 route show table "$USQUE_TABLE")" ]; then
		release_lock
		echo route_table_conflict >&2
		exit 1
	fi
	if [ "$route_lan6" = 1 ]; then
		rules6=$(ip -6 rule show)
		if printf '%s\n' "$rules6" | grep -Eq "fwmark (${USQUE_MARK}|0x7573)|(^|[[:space:]])25700:"; then
			release_lock
			echo route_rule_conflict >&2
			exit 1
		fi
		if [ -n "$(ip -6 route show table "$USQUE_TABLE")" ]; then
			release_lock
			echo route_table_conflict >&2
			exit 1
		fi
	fi
	if nft list table inet usque > /dev/null 2>&1; then
		if nft list table inet usque | grep -q 'comment "managed-by-usque"'; then
			nft delete table inet usque
		elif [ "$route_lan" = 1 ] || [ "$route_lan6" = 1 ] || [ "$route_dns" = 1 ]; then
			release_lock
			echo nft_conflict >&2
			exit 1
		fi
	fi
	tmp="$USQUE_ROUTE_STATE.$$"
	printf '%s %s %s %s %s %s %s\n' "$token" "$iface" "${lan:-br-lan}" "$route_lan" "${endpoint:-0.0.0.0}" "$route_dns" "$route_lan6" > "$tmp"
	chmod 600 "$tmp"
	mv -f "$tmp" "$USQUE_ROUTE_STATE"
	ip -4 route add blackhole default metric 42760 table "$USQUE_TABLE"
	# fwmark 规则在 DNS-only 下也需要：隧道解析器自己的查询靠它进隧道
	if [ "$route_lan" = 1 ] || [ "$route_dns" = 1 ]; then
		ip -4 rule add fwmark "$USQUE_MARK" lookup "$USQUE_TABLE" priority "$USQUE_PRIO"
	fi
	[ "$route_lan6" = 1 ] && ip -6 route add blackhole default metric 42760 table "$USQUE_TABLE"
	[ "$route_lan6" = 1 ] && ip -6 rule add fwmark "$USQUE_MARK" lookup "$USQUE_TABLE" priority "$USQUE_PRIO"

	ip -4 rule add oif "$iface" lookup "$USQUE_TABLE" priority "$USQUE_PRIO_OIF"
	release_lock
	if [ "$route_lan" = 1 ] || [ "$route_lan6" = 1 ]; then
		if ! /usr/share/usque/fw.sh on "$iface" "$token" "$route_lan6"; then
			acquire_lock
			owner_cleanup_locked "$token"
			release_lock
			/usr/share/usque/fw.sh off "$token" || true
			exit 1
		fi
		acquire_lock
		if ! valid_instance "$token" || ! read_route_state || [ "$state_token" != "$token" ]; then
			owner_cleanup_locked "$token"
			release_lock
			/usr/share/usque/fw.sh off "$token" || true
			exit 1
		fi
		bypass_v4="0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/4"
		bypass_v6="fe80::/10, fc00::/7, ff00::/8"
		bypass_all=
		if valid_ipv4 "$endpoint"; then append_bypass "$endpoint"; fi
		if valid_ipv6 "$endpoint"; then append_bypass "$endpoint"; fi
		for cidr in $(printf '%s' "$bypass_user" | tr ',' ' '); do append_bypass "$cidr"; done
		nft -f - << EOF
table inet usque {
 comment "managed-by-usque"
 chain prerouting {
  type filter hook prerouting priority mangle; policy accept;
  iifname "$lan" ip daddr { $bypass_v4 } return
  iifname "$lan" ip6 daddr { $bypass_v6 } return
  meta nfproto ipv4 iifname "$lan" meta mark set $USQUE_MARK
  meta nfproto ipv6 iifname "$lan" meta mark set $USQUE_MARK
 }
}
EOF
		release_lock
	fi
	if [ "$route_dns" = 1 ]; then
		# DNS-only 时 table inet usque 还不存在，先建托管表，DNS 链才挂得进来
		nft list table inet usque > /dev/null 2>&1 || nft -f - << EOF
table inet usque {
 comment "managed-by-usque"
}
EOF
		if ! dns_out=$(/usr/share/usque/dns.sh on "$token" "$lan" "$route_lan6" 2>&1); then
			[ -n "$dns_out" ] && printf '%s\n' "$dns_out" >&2
			acquire_lock
			owner_cleanup_locked "$token"
			release_lock
			/usr/share/usque/dns.sh off "$token" || true
			/usr/share/usque/fw.sh off "$token" || true
			exit 1
		fi
	fi
	;;
run)
	valid_route || exit 1
	while valid_instance "$token"; do
		acquire_lock
		if ! read_route_state || [ "$state_token" != "$token" ]; then
			release_lock
			exit 0
		fi
		if ! valid_instance "$token"; then
			owner_cleanup_locked "$token"
			release_lock
			own_cleanup_outside_lock
			exit 0
		fi
		if [ -d "/sys/class/net/$iface" ]; then
			ip -4 route replace default dev "$iface" metric 10 table "$USQUE_TABLE" 2> /dev/null || true
			[ "$route_lan6" = 1 ] && ip -6 route replace default dev "$iface" metric 10 table "$USQUE_TABLE" 2> /dev/null || true
			delay=2
		else
			ip -4 route del default dev "$iface" metric 10 table "$USQUE_TABLE" 2> /dev/null || true
			[ "$route_lan6" = 1 ] && ip -6 route del default dev "$iface" metric 10 table "$USQUE_TABLE" 2> /dev/null || true
			delay=1
		fi
		release_lock
		[ "$route_dns" != 1 ] || dns_alive || /usr/share/usque/dns.sh on "$token" "$lan" "$route_lan6" || true
		sleep "$delay"
	done
	acquire_lock
	if read_route_state && [ "$state_token" = "$token" ]; then
		owner_cleanup_locked "$token"
		release_lock
		own_cleanup_outside_lock
	else release_lock; fi
	;;
stop)
	stop_token=$token
	cleanup_fw=0
	cleanup_dns=0
	acquire_lock
	if [ -f "$USQUE_ROUTE_STATE" ]; then
		read_route_state
		[ -z "$stop_token" ] && stop_token=$state_token
		owner_cleanup_locked "$stop_token"
	else
		sweep_orphans
	fi
	release_lock
	own_cleanup_outside_lock
	# 状态文件丢失时也要清掉防火墙和 DNS，不能留着
	[ "${cleanup_fw:-0}" = 1 ] || /usr/share/usque/fw.sh off || true
	[ "${cleanup_dns:-0}" = 1 ] || /usr/share/usque/dns.sh off || true
	;;
*) exit 1 ;;
esac
