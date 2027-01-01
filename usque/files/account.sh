#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
#
# 账号维护：
#   enroll         用现有密钥重新向 Cloudflare 登记，刷新账户配置（新的 IPv4/IPv6 与端点）。
#                  先写临时副本，成功并校验后才替换 /etc/usque/config.json。
#   license-set    绑定 WARP+ 许可密钥。密钥只发给 Cloudflare，不落本地配置。
#   license-reset  解绑当前设备上的 WARP+ 许可。
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
. /usr/share/usque/lib.sh
CONF=/etc/usque/config.json
LOCK=/var/lock/usque-register.lock
cmd=${1:-}
umask 077
mkdir -p /etc/usque /var/lock
chmod 700 /etc/usque
exec 9> "$LOCK"
flock -n 9 || {
	echo busy
	exit 1
}
[ -s "$CONF" ] || {
	echo missing
	exit 1
}

valid_config() {
	local field value endpoint
	for field in id private_key access_token endpoint_v4 endpoint_pub_key; do
		value=$(jsonfilter -i "$1" -e "@.$field" 2> /dev/null || true)
		[ -n "$value" ] && [ "$value" != null ] || return 1
	done
	endpoint=$(jsonfilter -i "$1" -e '@.endpoint_v4' 2> /dev/null || true)
	valid_ipv4 "$endpoint"
}

case "$cmd" in
enroll)
	raw=$(uci -q get usque.main.device_name || true)
	name=$(printf '%s' "$raw" | tr -cd 'A-Za-z0-9._-' | cut -c1-32)
	[ -n "$name" ] || name=OpenWrt
	tmpdir=$(mktemp -d /etc/usque/.enroll.XXXXXX)
	trap 'rm -rf "$tmpdir"' EXIT HUP INT TERM
	tmpconf=$tmpdir/config.json
	cp "$CONF" "$tmpconf"
	chmod 600 "$tmpconf"
	if ! timeout -k 2 25 /usr/bin/usque -c "$tmpconf" enroll -n "$name" < /dev/null > /dev/null 2>&1; then
		echo failed
		exit 1
	fi
	[ -s "$tmpconf" ] || {
		echo failed
		exit 1
	}
	valid_config "$tmpconf" || {
		echo failed
		exit 1
	}
	chmod 600 "$tmpconf"
	mv -f "$tmpconf" "$CONF"
	echo ok
	;;
license-set)
	key=${2:-}
	# WARP+ 许可密钥形如 xxxxxxxx-xxxxxxxx-xxxxxxxx，三段各 6–16 位字母或数字
	case "$key" in '' | *[!A-Za-z0-9-]*) echo invalid; exit 1 ;; esac
	printf '%s\n' "$key" | grep -Eq '^[A-Za-z0-9]{6,16}-[A-Za-z0-9]{6,16}-[A-Za-z0-9]{6,16}$' || {
		echo invalid
		exit 1
	}
	if ! timeout -k 2 20 /usr/bin/usque -c "$CONF" account set "$key" < /dev/null > /dev/null 2>&1; then
		echo failed
		exit 1
	fi
	echo ok
	;;
license-reset)
	if ! timeout -k 2 20 /usr/bin/usque -c "$CONF" account reset < /dev/null > /dev/null 2>&1; then
		echo failed
		exit 1
	fi
	echo ok
	;;
*) exit 1 ;;
esac
