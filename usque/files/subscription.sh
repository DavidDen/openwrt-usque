#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
#
# 端点订阅：从 HTTPS 纯文本列表读取 MASQUE 端点，缓存到本地供 LuCI 选择。
#   refresh   按 UCI 里的订阅地址下载并解析，成功后替换缓存
#   list      输出缓存列表（JSON）及是否已配置订阅地址
#   use <n>   把第 n 个端点（1 起）写入接入点与接入点端口并提交
#
# 列表每行一个端点：addr、addr:port、[ipv6]:port，可带 @备注 或整行 #、// 注释；
# 省略端口时沿用当前接入点端口（默认 443）。只接受公网单播地址。
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
. /usr/share/usque/lib.sh

LIST=/etc/usque/endpoints.list
MAX_ENTRIES=512
MAX_BYTES=524288

# 排除内网、环回、CGNAT、链路本地、组播、文档等非公网 IPv4
valid_public_v4() {
	valid_ipv4 "$1" || return 1
	o1=${1%%.*}
	rest=${1#*.}
	o2=${rest%%.*}
	rest=${rest#*.}
	o3=${rest%%.*}
	case "$o1" in
	0 | 10 | 127 | 224 | 225 | 226 | 227 | 228 | 229 | 230 | 231 | 232 | 233 | 234 | 235 | 236 | 237 | 238 | 239 | 240 | 241 | 242 | 243 | 244 | 245 | 246 | 247 | 248 | 249 | 250 | 251 | 252 | 253 | 254 | 255) return 1 ;;
	esac
	[ "$o1" -eq 100 ] && [ "$o2" -ge 64 ] && [ "$o2" -le 127 ] && return 1
	[ "$o1" -eq 169 ] && [ "$o2" -eq 254 ] && return 1
	[ "$o1" -eq 192 ] && [ "$o2" -eq 168 ] && return 1
	[ "$o1" -eq 172 ] && [ "$o2" -ge 16 ] && [ "$o2" -le 31 ] && return 1
	[ "$o1" -eq 192 ] && [ "$o2" -eq 0 ] && [ "$o3" -eq 0 ] && return 1
	[ "$o1" -eq 192 ] && [ "$o2" -eq 0 ] && [ "$o3" -eq 2 ] && return 1
	[ "$o1" -eq 192 ] && [ "$o2" -eq 88 ] && [ "$o3" -eq 99 ] && return 1
	[ "$o1" -eq 198 ] && [ "$o2" -eq 18 ] && return 1
	[ "$o1" -eq 198 ] && [ "$o2" -eq 19 ] && return 1
	[ "$o1" -eq 198 ] && [ "$o2" -eq 51 ] && [ "$o3" -eq 100 ] && return 1
	[ "$o1" -eq 203 ] && [ "$o2" -eq 0 ] && [ "$o3" -eq 113 ] && return 1
	return 0
}

# 排除未指定、环回、ULA、链路本地、组播、文档/过渡/特殊用途 IPv6
valid_public_v6() {
	valid_ipv6 "$1" || return 1
	case "$1" in :: | ::1) return 1 ;; esac
	lower=$(printf '%s' "$1" | tr 'A-F' 'a-f')
	case "$lower" in
	::ffff:* | fc* | fd* | fe8* | fe9* | fea* | feb* | ff* | 2001:db8:* | 2001:0:* | 3fff:*) return 1 ;;
	esac
	return 0
}

# 把一行原始文本转成 "地址<TAB>端口<TAB>备注"；不合法则返回非 0
canonical_line() {
	raw=$(printf '%s' "$1" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
	[ -n "$raw" ] || return 1
	case "$raw" in \#* | //*) return 1 ;; esac
	note=
	case "$raw" in
	*@*)
		note=${raw#*@}
		raw=${raw%%@*}
		;;
	esac
	addr=
	port=
	case "$raw" in
	\[*\]:*)
		addr=${raw#\[}
		addr=${addr%%\]*}
		port=${raw##*\]:}
		;;
	\[*\])
		addr=${raw#\[}
		addr=${addr%\]}
		;;
	*:*:*)
		addr=$raw
		;;
	*:*)
		addr=${raw%%:*}
		port=${raw#*:}
		;;
	*)
		addr=$raw
		;;
	esac
	[ -n "$addr" ] || return 1
	port=${port:-$default_port}
	valid_port "$port" || return 2
	port=$(normalize_port "$port")
	if ! valid_public_v4 "$addr" && ! valid_public_v6 "$addr"; then
		return 2
	fi
	note=$(printf '%s' "$note" | tr -cd 'A-Za-z0-9 ._~:+/()#' | cut -c1-64 | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
	printf '%s\t%s\t%s\n' "$addr" "$port" "$note"
}

refresh() {
	url=$(uci -q get usque.main.endpoint_sub_url 2> /dev/null || true)
	valid_url "$url" 2048 || {
		echo invalid_url
		exit 1
	}
	tmpdir=$(mktemp -d /tmp/usque-sub.XXXXXX)
	trap 'rm -rf "$tmpdir"' EXIT HUP INT TERM
	if ! curl -fsSL --proto '=https' --proto-redir '=https' --tlsv1.2 \
		--connect-timeout 10 --max-time 25 --max-filesize "$MAX_BYTES" \
		"$url" -o "$tmpdir/body" 2> /dev/null; then
		echo failed
		exit 1
	fi
	[ -f "$tmpdir/body" ] || {
		echo failed
		exit 1
	}
	size=$(wc -c < "$tmpdir/body" | tr -d ' ')
	[ -n "$size" ] && [ "$size" -le "$MAX_BYTES" ] || {
		echo failed
		exit 1
	}
	default_port=$(uci -q get usque.main.connect_port 2> /dev/null || true)
	valid_port "${default_port:-443}" || default_port=443
	default_port=$(normalize_port "${default_port:-443}")
	: > "$tmpdir/list"
	: > "$tmpdir/seen"
	count=0
	while IFS= read -r line || [ -n "$line" ]; do
		entry=$(canonical_line "$line" 2> /dev/null) || continue
		addr=$(printf '%s\n' "$entry" | cut -f1)
		port=$(printf '%s\n' "$entry" | cut -f2)
		key=$(printf '%s\t%s' "$addr" "$port")
		if grep -Fqx "$key" "$tmpdir/seen"; then
			continue
		fi
		printf '%s\n' "$key" >> "$tmpdir/seen"
		printf '%s\n' "$entry" >> "$tmpdir/list"
		count=$((count + 1))
		[ "$count" -lt "$MAX_ENTRIES" ] || break
	done < "$tmpdir/body"
	[ "$count" -gt 0 ] || {
		echo empty
		exit 1
	}
	umask 077
	chmod 600 "$tmpdir/list"
	mv -f "$tmpdir/list" "$LIST"
	echo ok
}

list() {
	configured=false
	[ -n "$(uci -q get usque.main.endpoint_sub_url 2> /dev/null || true)" ] && configured=true
	printf '{"configured":%s,"endpoints":[' "$configured"
	sep=
	if [ -f "$LIST" ]; then
		tab=$(printf '\t')
		while IFS="$tab" read -r addr port note; do
			[ -n "${addr:-}" ] || continue
			printf '%s{"addr":"%s","port":"%s","note":"%s"}' "$sep" "$addr" "$port" "${note:-}"
			sep=,
		done < "$LIST"
	fi
	printf ']}\n'
}

use() {
	index=${1:-}
	case "$index" in '' | *[!0-9]*) echo invalid; exit 1 ;; esac
	[ "$index" -ge 1 ] || {
		echo invalid
		exit 1
	}
	[ -f "$LIST" ] || {
		echo missing
		exit 1
	}
	line=$(sed -n "${index}p" "$LIST")
	[ -n "$line" ] || {
		echo invalid
		exit 1
	}
	addr=$(printf '%s\n' "$line" | cut -f1)
	port=$(printf '%s\n' "$line" | cut -f2)
	if ! valid_public_v4 "$addr" && ! valid_public_v6 "$addr"; then
		echo invalid
		exit 1
	fi
	valid_port "$port" || {
		echo invalid
		exit 1
	}
	uci -q set "usque.main.endpoint=$addr" || {
		echo failed
		exit 1
	}
	uci -q set "usque.main.connect_port=$port" || {
		echo failed
		exit 1
	}
	uci -q commit usque || {
		echo failed
		exit 1
	}
	echo ok
}

case "${1:-}" in
refresh) refresh ;;
list) list ;;
use) use "${2:-}" ;;
*) exit 1 ;;
esac
