#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only

USQUE_MARK=0x7573
USQUE_TABLE=257
USQUE_PRIO=25700
USQUE_PRIO_OIF=25701
# 指定出口地区（实验性）：辅助路由专用，与 LAN 接管的资源互相独立
USQUE_REGION_MARK=0x7574
USQUE_REGION_TABLE=258
USQUE_REGION_PRIO=25710
USQUE_REGION_WAIT=45
USQUE_VPN_DEV=usque-vpn
USQUE_VPN_PID=/var/run/usque/vpn.pid
USQUE_CONF=/etc/usque/config.json
USQUE_RUNTIME_CONF=/var/run/usque/config.json
USQUE_LOCK=/var/lock/usque.lock
USQUE_INSTANCE=/var/run/usque/instance
USQUE_ROUTE_STATE=/var/run/usque/route-state
USQUE_DNS_PID=/var/run/usque/dns.pid
USQUE_DNS_PORT=25753
USQUE_DNS_UPSTREAM=1.1.1.1
USQUE_DNS_UPSTREAM2=1.0.0.1
USQUE_DOH_PORT=25754
USQUE_DOH_PID=/var/run/usque/doh.pid

# busybox 升级会盖掉 /sbin/ip，直接用 ip-full 本体
ip() {
	if [ -x /usr/libexec/ip-full ]; then
		/usr/libexec/ip-full "$@"
	else
		command ip "$@"
	fi
}

valid_ipv4() {
	ip=$1
	o=
	case "$ip" in '' | *[!0-9.]*) return 1 ;; esac
	echo "$ip" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || return 1
	oldifs=$IFS
	IFS=.
	# shellcheck disable=SC2086
	set -- $ip
	IFS=$oldifs
	[ "$#" -eq 4 ] || return 1
	for o in "$@"; do
		# Drop leading zeros so "08" is not read as octal.
		o=$(printf '%s' "$o" | sed 's/^0*\(.\)/\1/')
		[ -n "$o" ] || return 1
		[ "$o" -le 255 ] 2> /dev/null || return 1
	done
}

valid_ipv6() {
	case "$1" in '' | *[!0-9A-Fa-f:]*) return 1 ;; esac
	echo "$1" | grep -q ':' || return 1
	awk -v ip="$1" 'BEGIN {
		if (ip == "::" || ip ~ /:::/ || ip ~ /^:[^:]/ || ip ~ /[^:]:$/) exit 1
		n = split(ip, parts, "::")
		if (n > 2) exit 1
		total = 0
		for (i = 1; i <= n; i++) {
			if (parts[i] == "") continue
			m = split(parts[i], groups, ":")
			for (j = 1; j <= m; j++) {
				if (groups[j] !~ /^[0-9A-Fa-f]{1,4}$/) exit 1
			}
			total += m
		}
		if (n == 1 && total != 8) exit 1
		if (n == 2 && total >= 8) exit 1
		exit 0
	}'
}

valid_endpoint() {
	valid_ipv4 "$1" || valid_ipv6 "$1"
}

valid_ifname() {
	case "$1" in '' | *[!A-Za-z0-9._-]*) return 1 ;; esac
	echo "$1" | grep -Eq '^[A-Za-z][A-Za-z0-9._-]{0,14}$'
}

valid_hostname() {
	case "$1" in '' | *[!A-Za-z0-9.-]*) return 1 ;; esac
	[ "${#1}" -le 253 ] || return 1
	echo "$1" | awk -F. 'NF == 0 { exit 1 }
		{
			for (i = 1; i <= NF; i++)
				if ($i == "" || length($i) > 63 || $i !~ /^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$/) exit 1
		}'
}

valid_mtu() {
	case "$1" in '' | *[!0-9]*) return 1 ;; esac
	[ "${#1}" -le 4 ] || return 1
	[ "$1" -ge 1280 ] && [ "$1" -le 1500 ]
}

valid_proxy_user() {
	[ -n "$1" ] && [ "${#1}" -le 64 ] || return 1
	case "$1" in *[!A-Za-z0-9._~!@#%+=,/-]*) return 1 ;; esac
}

valid_proxy_pass() {
	[ -n "$1" ] && [ "${#1}" -le 64 ] || return 1
	case "$1" in *[!A-Za-z0-9._~!@#%+=:,/-]*) return 1 ;; esac
}

valid_team_token() {
	[ -n "$1" ] && [ "${#1}" -le 4096 ] || return 1
	case "$1" in *[!A-Za-z0-9._~+=/-]*) return 1 ;; esac
}

# https:// 链接，限制长度并排除空白、引号、反斜杠等会破坏 shell/JSON 的字符
valid_url() {
	local value=$1 limit=${2:-2048}
	[ -n "$value" ] && [ "${#value}" -le "$limit" ] || return 1
	case "$value" in https://?*) : ;; *) return 1 ;; esac
	printf '%s\n' "$value" | grep -Eq '^https://[A-Za-z0-9._~:/?#@!$&()*+,;=%-]+$'
}

# 含前缀长度的 IPv4 CIDR，或单个 IPv4 地址（route.sh 按 /32 处理）
valid_cidr() {
	local addr prefix
	addr=${1%/*}
	prefix=
	case "$1" in
	*/*)
		prefix=${1#*/}
		case "$prefix" in '' | *[!0-9]*) return 1 ;; esac
		prefix=$(printf '%s' "$prefix" | sed 's/^0*\([0-9]\)/\1/')
		[ "${#prefix}" -le 2 ] && [ "$prefix" -le 32 ] || return 1
		;;
	esac
	valid_ipv4 "$addr"
}

# 含前缀长度的 IPv6 CIDR，或单个 IPv6 地址（route.sh 按 /128 处理）
valid_cidr6() {
	local addr prefix
	addr=${1%/*}
	prefix=
	case "$1" in
	*/*)
		prefix=${1#*/}
		case "$prefix" in '' | *[!0-9]*) return 1 ;; esac
		prefix=$(printf '%s' "$prefix" | sed 's/^0*\([0-9]\)/\1/')
		[ "${#prefix}" -le 3 ] && [ "$prefix" -le 128 ] || return 1
		;;
	esac
	valid_ipv6 "$addr"
}

valid_bypass_list() {
	local item oldifs
	oldifs=$IFS
	IFS=' ,'
	# shellcheck disable=SC2086
	set -- $1
	IFS=$oldifs
	for item in "$@"; do
		valid_cidr "$item" || valid_cidr6 "$item" || return 1
	done
}

# 代理模式（SOCKS/HTTP/L4）的 DNS 列表，逗号或空格分隔的 IPv4/IPv6
valid_dns_list() {
	local item oldifs
	oldifs=$IFS
	IFS=' ,'
	# shellcheck disable=SC2086
	set -- $1
	IFS=$oldifs
	for item in "$@"; do
		valid_ipv4 "$item" || valid_ipv6 "$item" || return 1
	done
}

# 隧道解析器的明文上游：IPv4 地址，可带 :端口 或 #端口
valid_dns_upstream() {
	local addr=$1 port= sep=0
	case "$addr" in
	*'#'*)
		port=${addr##*#}
		addr=${addr%%#*}
		sep=1
		;;
	*':'*)
		port=${addr##*:}
		addr=${addr%%:*}
		sep=1
		;;
	esac
	valid_ipv4 "$addr" || return 1
	# 带了分隔符就必须给出合法端口，"1.1.1.1:" 不合法
	[ "$sep" = 0 ] && return 0
	[ -n "$port" ] || return 1
	valid_port "$port"
}

valid_dns_upstream_list() {
	local item oldifs
	oldifs=$IFS
	IFS=' ,'
	# shellcheck disable=SC2086
	set -- $1
	IFS=$oldifs
	for item in "$@"; do
		valid_dns_upstream "$item" || return 1
	done
}

lan_in_zone() {
	local zone_index zone_name devices networks network device
	zone_index=0
	while uci -q get "firewall.@zone[$zone_index]" > /dev/null 2>&1; do
		zone_name=$(uci -q get "firewall.@zone[$zone_index].name" || true)
		if [ "$zone_name" = lan ]; then
			devices=$(uci -q get "firewall.@zone[$zone_index].device" || true)
			for device in $devices; do
				[ "$device" != "$1" ] || return 0
			done
			networks=$(uci -q get "firewall.@zone[$zone_index].network" || true)
			for network in $networks; do
				device=$(ubus call "network.interface.$network" status 2> /dev/null | jsonfilter -e '@.l3_device' 2> /dev/null || true)
				[ "$device" != "$1" ] || return 0
			done
		fi
		zone_index=$((zone_index + 1))
	done
	return 1
}

valid_port() {
	case "$1" in '' | *[!0-9]*) return 1 ;; esac
	echo "$1" | grep -Eq '^[0-9]+$' || return 1
	[ "$1" -ge 1 ] && [ "$1" -le 65535 ]
}

normalize_port() {
	printf '%s\n' "$1" | sed 's/^0*//'
}

valid_bind() {
	valid_ipv4 "$1" && return 0
	case "$1" in '' | *[!0-9A-Fa-f:]*) return 1 ;; esac
	echo "$1" | grep -Eq '^[0-9A-Fa-f:]+$' || return 1
	echo "$1" | grep -q ':'
}

# BusyBox flock has no -w; retry -n for about 10 seconds instead.
flock_wait() {
	local n=0
	while ! flock -n "$1"; do
		n=$((n + 1))
		[ "$n" -lt 10 ] || return 1
		sleep 1
	done
}

acquire_lock() {
	mkdir -p /var/lock
	exec 9> "$USQUE_LOCK"
	flock_wait 9 || {
		echo "usque: route lock busy" >&2
		exit 1
	}
}

release_lock() {
	flock -u 9 2> /dev/null || true
	exec 9>&-
}

# BusyBox 的 kill -0 '' 会返回成功，必须先确认 PID 不为空
pid_alive() {
	[ -s "$1" ] && kill -0 "$(cat "$1")" 2> /dev/null
}

dns_alive() { pid_alive "$USQUE_DNS_PID"; }

valid_instance() {
	[ -n "${1:-}" ] && [ -f "$USQUE_INSTANCE" ] && [ "$(cat "$USQUE_INSTANCE" 2> /dev/null)" = "$1" ]
}

read_route_state() {
	[ -f "$USQUE_ROUTE_STATE" ] || return 1
	oldifs=$IFS
	IFS=' ' read -r state_token state_iface state_lan state_route_lan state_endpoint state_route_dns rest < "$USQUE_ROUTE_STATE"
	IFS=$oldifs
	safe_token "$state_token" && valid_ifname "$state_iface" && valid_ifname "$state_lan" || return 1
	case "$state_route_lan" in 0 | 1) : ;; *) return 1 ;; esac
	case "${state_route_dns:-0}" in '' | 0) state_route_dns=0 ;; 1) : ;; *) return 1 ;; esac
	# 第 7 个字段是 LAN IPv6 接管；旧格式（6 个字段）视为 0
	case "${rest:-0}" in '' | 0) rest=0 ;; 1) : ;; *) return 1 ;; esac
	state_route_lan6=$rest
	if [ "$state_route_lan" = 1 ] || [ "$state_route_lan6" = 1 ]; then
		valid_endpoint "$state_endpoint" || return 1
	fi
	# DNS 接管可以独立于流量接管（第 5/7 字段全为 0 且第 6 字段为 1）
	return 0
}

safe_token() {
	case "$1" in '' | *[!A-Za-z0-9_-]*) return 1 ;; esac
}
