#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
#
# VPN Gate 公共辅助节点（实验性，配合 region.sh 指定出口地区使用）。
# 安全边界：公共节点只转发 usque 核心发往 Cloudflare 的加密 QUIC 外层包，
# 无法读取隧道载荷；openvpn 配置由本脚本白名单生成，不执行列表自带指令。
#
#   refresh [CC]   下载公共列表并缓存（CC 为两位国家代码，缺省存全部）
#   list           输出缓存列表（JSON）
#   start <CC>     从缓存挑该国家延迟最低的节点并启动 openvpn（dev usque-vpn）
#   stop           停止 openvpn 辅助连接
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
. /usr/share/usque/lib.sh

LIST=/etc/usque/vpngate.list
MAX_ENTRIES=64
API_URLS='https://www.vpngate.net/api/iphone/ http://www.vpngate.net/api/iphone/'

fail() {
	echo "$1" >&2
	exit 1
}

log() { logger -t usque "$1"; }

# 刷新缓存：meta 列 ip<TAB>port<TAB>cc<TAB>ping<TAB>base64，按 ping 升序、去重、限量
refresh() {
	cc=${1:-}
	case "$cc" in
	'') : ;;
	??) cc=$(printf '%s' "$cc" | tr 'a-z' 'A-Z') ;;
	*) fail invalid_country ;;
	esac
	tmpdir=$(mktemp -d /tmp/usque-vg.XXXXXX)
	trap 'rm -rf "$tmpdir"' EXIT HUP INT TERM
	body=
	for url in $API_URLS; do
		if curl -fsSL --connect-timeout 10 --max-time 40 --max-filesize 10485760 "$url" -o "$tmpdir/csv" 2> /dev/null; then
			body=$tmpdir/csv
			break
		fi
	done
	[ -n "$body" ] || fail failed
	: > "$tmpdir/raw"
	awk -F, -v want="$cc" '
	NR <= 2 { next }
	NF >= 15 {
		# 前 14 个逗号之后的内容才是 base64（运营者/备注字段可能含逗号）
		idx = 0
		for (i = 1; i <= 14; i++) idx += length($i) + 1
		b64 = substr($0, idx + 1)
		if (b64 == "") next
		cc = $7
		if (want != "" && toupper(cc) != want) next
		ping = $4 + 0
		printf "%s\t%s\t%s\t%s\n", ping, $2, cc, b64
	}' "$body" >> "$tmpdir/raw"
	[ -s "$tmpdir/raw" ] || fail empty
	sort -n -k1,1 -u "$tmpdir/raw" | head -n "$MAX_ENTRIES" > "$tmpdir/sorted"
	: > "$tmpdir/list"
	: > "$tmpdir/seen"
	count=0
	while IFS="$(printf '\t')" read -r ping ip cc b64; do
		[ -n "${ip:-}" ] || continue
		# 从自带配置里解析端口（缺省 443）；只保留 UDP 配置
		port=$(printf '%s' "$b64" | base64 -d 2> /dev/null | sed -n 's/^remote [^ ]\+ \([0-9]\+\)$/\\1/p' | head -n 1)
		[ -n "$port" ] || port=443
		valid_port "$port" || continue
		key=$(printf '%s\t%s' "$ip" "$port")
		grep -Fqx "$key" "$tmpdir/seen" && continue
		printf '%s\n' "$key" >> "$tmpdir/seen"
		printf '%s\t%s\t%s\t%s\t%s\n' "$ip" "$port" "$cc" "$ping" "$b64" >> "$tmpdir/list"
		count=$((count + 1))
		[ "$count" -lt "$MAX_ENTRIES" ] || break
	done < "$tmpdir/sorted"
	[ "$count" -gt 0 ] || fail empty
	umask 077
	chmod 600 "$tmpdir/list"
	mv -f "$tmpdir/list" "$LIST"
	log "VPN Gate helper list refreshed: $count entries${cc:+ for $cc}"
	echo ok
}

# JSON：{"country":"JP","updated":1234,"entries":[{"ip":..,"port":..,"cc":..,"ping":..}]}
list() {
	cc=$(uci -q get usque.main.exit_country 2> /dev/null || true)
	updated=0
	[ -f "$LIST" ] && updated=$(date -r "$LIST" '+%s' 2> /dev/null || true)
	printf '{"country":"%s","updated":%s,"entries":[' "${cc:-}" "${updated:-0}"
	sep=
	if [ -f "$LIST" ]; then
		tab=$(printf '\t')
		while IFS="$tab" read -r ip port cc ping _; do
			[ -n "${ip:-}" ] || continue
			printf '%s{"ip":"%s","port":"%s","cc":"%s","ping":%s}' "$sep" "$ip" "$port" "${cc:-}" "${ping:-0}"
			sep=,
		done < "$LIST"
	fi
	printf ']}\n'
}

vpn_stop() {
	if pid_alive "$USQUE_VPN_PID"; then
		kill "$(cat "$USQUE_VPN_PID" 2> /dev/null)" 2> /dev/null || true
		i=0
		while pid_alive "$USQUE_VPN_PID" && [ "$i" -lt 5 ]; do
			sleep 1
			i=$((i + 1))
		done
	fi
	rm -f "$USQUE_VPN_PID" /var/run/usque/vpn.ovpn /var/run/usque/vpn.auth
	ip link del "$USQUE_VPN_DEV" 2> /dev/null || true
}

# 启动辅助连接：挑选国家内 ping 最低的缓存节点
vpn_start() {
	cc=${1:-}
	case "$cc" in
	??) cc=$(printf '%s' "$cc" | tr 'a-z' 'A-Z') ;;
	*) fail no_country ;;
	esac
	command -v openvpn > /dev/null 2>&1 || fail no_openvpn
	if pid_alive "$USQUE_VPN_PID" && [ -d "/sys/class/net/$USQUE_VPN_DEV" ]; then
		echo ok
		return 0
	fi
	vpn_stop
	[ -f "$LIST" ] || fail no_helper
	tmpdir=$(mktemp -d /tmp/usque-vg.XXXXXX)
	trap 'rm -rf "$tmpdir"' EXIT HUP INT TERM
	tab=$(printf '\t')
	picked=
	while IFS="$tab" read -r ip port entry_cc ping b64; do
		if [ -n "$cc" ] && [ "$(printf '%s' "${entry_cc:-}" | tr 'a-z' 'A-Z')" != "$cc" ]; then continue; fi
		picked=$ip
		picked_port=$port
		picked_b64=$b64
		break
	done < "$LIST"
	[ -n "$picked" ] || fail no_helper
	printf '%s' "$picked_b64" | base64 -d > "$tmpdir/origin.conf" 2> /dev/null || fail failed
	grep -q '^<ca>' "$tmpdir/origin.conf" || fail failed
	{
		echo 'client'
		echo "dev $USQUE_VPN_DEV"
		echo 'proto udp'
		echo "remote $picked $picked_port"
		echo 'resolv-retry infinite'
		echo 'nobind'
		echo 'verb 3'
		echo 'auth-user-pass /var/run/usque/vpn.auth'
		# 白名单：只保留无害指令，绝不执行列表配置里的任何脚本/路由钩子
		grep -E '^(cipher|auth|data-ciphers|data-ciphers-fallback|tls-version-min|tls-version-max|remote-cert-tls|compress|comp-lzo|verify-x509-name) ' "$tmpdir/origin.conf" || true
		sed -n '/^<ca>$/,/^<\/ca>$/p' "$tmpdir/origin.conf"
	} > /var/run/usque/vpn.ovpn
	printf 'vpn\nvpn\n' > /var/run/usque/vpn.auth
	chmod 600 /var/run/usque/vpn.ovpn /var/run/usque/vpn.auth
	rm -f "$USQUE_VPN_PID"
	openvpn --config /var/run/usque/vpn.ovpn --writepid "$USQUE_VPN_PID" \
		--log /var/run/usque/vpn.log --daemon || fail failed
	i=0
	while [ "$i" -lt 20 ]; do
		[ -d "/sys/class/net/$USQUE_VPN_DEV" ] && {
			log "VPN Gate helper up: $picked:$picked_port ($cc)"
			echo ok
			return 0
		}
		pid_alive "$USQUE_VPN_PID" || break
		sleep 1
		i=$((i + 1))
	done
	vpn_stop
	fail failed
}

case "${1:-}" in
refresh) refresh "${2:-}" ;;
list) list ;;
start) vpn_start "${2:-}" ;;
stop) vpn_stop ;;
*) exit 1 ;;
esac
