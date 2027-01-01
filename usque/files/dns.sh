#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
#
# TUN 模式下的 LAN DNS 配套。
#
# 本机 dnsmasq 会把 LAN 的 UDP/TCP 53 抓回自己（nft 表 inet dnsmasq 的
# DNSMASQ HIJACK），再拿运营商解析器出结果。这里给选定 LAN 设备单开一条路：
# 先把目的端口改写掉，那条只认 dport 53 的劫持规则就不再命中，因而不必改别人的
# 表和规则；新端口上是自己起的 dnsmasq，只往隧道解析器转发，不写系统 dhcp 配置。
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
. /usr/share/usque/lib.sh

cmd=${1:-}
token=${2:-}
lan=${3:-}
lan6=${4:-0}
case "$lan6" in 0 | 1) : ;; *) lan6=0 ;; esac

case "$cmd" in on | off) : ;; *)
	echo 'usque: dns.sh on <token> <lan> [lan6] | off <token>' >&2
	exit 1
	;;
esac

fail() {
	echo "$1" >&2
	exit 1
}

# 旧版在 dhcp 配置里加过一段，升级或恢复备份后要清掉
drop_legacy_section() {
	rm -f /etc/usque/dns-owner
	[ "$(uci -q get dhcp.usque_dns.instance)" = usque_dns ] || return 0
	uci -q delete dhcp.usque_dns
	uci commit dhcp
	/etc/init.d/dnsmasq reload > /dev/null 2>&1
}

port_listening() {
	netstat -lnu 2> /dev/null | grep -q ":$1 "
}

doh_alive() { pid_alive "$USQUE_DOH_PID"; }

doh_stop() {
	if doh_alive; then kill "$(cat "$USQUE_DOH_PID" 2> /dev/null)" 2> /dev/null || true; fi
	i=0
	while doh_alive && [ "$i" -lt 5 ]; do
		sleep 1
		i=$((i + 1))
	done
	rm -f "$USQUE_DOH_PID"
}

# DoH 由 OpenWrt 的 https-dns-proxy 程序提供（本包不捆绑 DNS 客户端，按需安装）。
# 只监听本机回环，dnsmasq 把查询转给它，它自己用 HTTPS 访问 DoH 服务器。
doh_start() {
	doh_alive && return 0
	port_listening "$USQUE_DOH_PORT" && return 1
	helper=
	for candidate in /usr/sbin/https-dns-proxy /usr/bin/https-dns-proxy; do
		if [ -x "$candidate" ]; then
			helper=$candidate
			break
		fi
	done
	[ -n "$helper" ] || fail dns_helper_missing
	url=$(uci -q get usque.main.lan_dns_doh_url 2> /dev/null || true)
	[ -n "$url" ] || url=https://1.1.1.1/dns-query
	valid_url "$url" 512 || fail dns_invalid_url
	"$helper" -a 127.0.0.1 -p "$USQUE_DOH_PORT" -r "$url" \
		-b "$USQUE_DNS_UPSTREAM,$USQUE_DNS_UPSTREAM2" -4 9>&- > /dev/null 2>&1 &
	pid=$!
	printf '%s\n' "$pid" > "$USQUE_DOH_PID"
	i=0
	while [ "$i" -lt 5 ]; do
		port_listening "$USQUE_DOH_PORT" && return 0
		kill -0 "$pid" 2> /dev/null || break
		sleep 1
		i=$((i + 1))
	done
	doh_stop
	return 1
}

resolver_start() {
	enc=
	dns_alive && return 0
	port_listening "$USQUE_DNS_PORT" && return 1
	enc=$(uci -q get usque.main.lan_dns_enc 2> /dev/null || true)
	# fd 9 是路由锁，不能让常驻进程继承
	if [ "$enc" = doh ]; then
		doh_start || return 1
		dnsmasq --conf-file=/dev/null --pid-file="$USQUE_DNS_PID" --port="$USQUE_DNS_PORT" \
			--interface="$lan" --except-interface=lo --bind-dynamic \
			--no-resolv --no-hosts --cache-size=0 --all-servers \
			--server="127.0.0.1#$USQUE_DOH_PORT" 9>&- || {
			doh_stop
			return 1
		}
	else
		# 明文上游可指定（LAN DNS 上游），如 1.1.1.1:53；未配置时用 Cloudflare 默认
		set -- --conf-file=/dev/null --pid-file="$USQUE_DNS_PID" --port="$USQUE_DNS_PORT" \
			--interface="$lan" --except-interface=lo --bind-dynamic \
			--no-resolv --no-hosts --cache-size=0 --all-servers
		for entry in $(plain_upstreams); do
			case "$entry" in
			*'#'*) set -- "$@" --server="$entry" ;;
			*:*) set -- "$@" --server="${entry%%:*}#${entry##*:}" ;;
			*) set -- "$@" --server="$entry" ;;
			esac
		done
		dnsmasq "$@" 9>&- || return 1
	fi
	# BusyBox 的 sleep 不吃小数，按秒重试
	i=0
	while [ "$i" -lt 5 ]; do
		port_listening "$USQUE_DNS_PORT" && return 0
		sleep 1
		i=$((i + 1))
	done
	return 1
}

resolver_stop() {
	if dns_alive; then kill "$(cat "$USQUE_DNS_PID" 2> /dev/null)" 2> /dev/null || true; fi
	i=0
	while dns_alive && [ "$i" -lt 5 ]; do
		sleep 1
		i=$((i + 1))
	done
	rm -f "$USQUE_DNS_PID"
	doh_stop
}

nft_dns_off() {
	nft delete chain inet usque dnsnat > /dev/null 2>&1 || true
	nft delete chain inet usque dnsout > /dev/null 2>&1 || true
}

# 明文上游列表：取 usque.main.lan_dns_plain（IPv4，可带 :端口 / #端口），
# 无效或未配置时退回 Cloudflare 默认；每行一个条目
plain_upstreams() {
	list=$(uci -q get usque.main.lan_dns_plain 2> /dev/null || true)
	valid_dns_upstream_list "$list" || list=
	if [ -n "$list" ]; then
		printf '%s\n' "$list" | tr ' ,' '\n\n' | grep -v '^$'
	else
		printf '%s\n%s\n' "$USQUE_DNS_UPSTREAM" "$USQUE_DNS_UPSTREAM2"
	fi
}

# 隧道解析器自己出网也要打标，否则会走原默认路由，等于没做。
# 打标目的地址跟随明文上游列表；IPv6 的 53 端口查询同样改写到本地解析器——
# 设备常会拿 RA 下发的 IPv6 DNS，不劫持就是明文泄漏，与 LAN IPv6 接管无关。
nft_dns_on() {
	nft_dns_off
	dns_ips=
	for entry in $(plain_upstreams); do
		case "$entry" in
		*'#'*) addr=${entry%%#*} ;;
		*:*) addr=${entry%%:*} ;;
		*) addr=$entry ;;
		esac
		case ", $dns_ips," in *", $addr,"*) : ;; *)
			if [ -n "$dns_ips" ]; then dns_ips="$dns_ips, $addr"; else dns_ips=$addr; fi
			;;
		esac
	done
	nft -f - << EOF
table inet usque {
	chain dnsnat {
		type nat hook prerouting priority dstnat - 10; policy accept;
		iifname "$lan" meta nfproto ipv4 udp dport 53 redirect to :$USQUE_DNS_PORT
		iifname "$lan" meta nfproto ipv4 tcp dport 53 redirect to :$USQUE_DNS_PORT
		iifname "$lan" meta nfproto ipv6 udp dport 53 redirect to :$USQUE_DNS_PORT
		iifname "$lan" meta nfproto ipv6 tcp dport 53 redirect to :$USQUE_DNS_PORT
	}
	chain dnsout {
		type route hook output priority mangle; policy accept;
		ip daddr { $dns_ips } udp dport 53 meta mark set $USQUE_MARK
		ip daddr { $dns_ips } tcp dport 53 meta mark set $USQUE_MARK
	}
}
EOF
}

mkdir -p /var/run/usque
acquire_lock

if [ -f "$USQUE_ROUTE_STATE" ]; then
	read_route_state || fail dns_owner_state_invalid
	if [ -n "$token" ] && [ "$state_token" != "$token" ]; then
		[ "$cmd" = off ] && exit 0
		fail dns_instance_changed
	fi
elif [ "$cmd" = on ]; then
	fail dns_route_not_ready
fi

case "$cmd" in
on)
	valid_ifname "$lan" || fail dns_invalid_lan
	resolver_start || {
		resolver_stop
		fail dns_resolver_failed
	}
	nft_dns_on || {
		resolver_stop
		fail dns_firewall_failed
	}
	;;
off)
	nft_dns_off
	resolver_stop
	drop_legacy_section
	;;
esac
