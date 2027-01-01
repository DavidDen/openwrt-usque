#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
. /usr/share/usque/lib.sh
CONF=/etc/usque/config.json
LOCK=/var/lock/usque-register.lock
umask 077
mkdir -p /etc/usque /var/lock
chmod 700 /etc/usque
exec 9> "$LOCK"
flock -n 9 || {
	echo busy
	exit 1
}

if [ -f "$CONF" ] && [ "${1:-}" != force ]; then
	echo exists
	exit 2
fi

raw=$(uci -q get usque.main.device_name || true)
name=$(printf '%s' "$raw" | tr -cd 'A-Za-z0-9._-' | cut -c1-32)
[ -n "$name" ] || name=OpenWrt
# Zero Trust 团队令牌（JWT）与设备密钥类型都是可选注册参数
team_token=$(uci -q get usque.main.team_token || true)
if [ -n "$team_token" ] && ! valid_team_token "$team_token"; then
	echo invalid
	exit 1
fi
key_type=$(uci -q get usque.main.key_type || true)
case "$key_type" in '' | secp256r1) key_type=secp256r1 ;; secp384r1) : ;; *)
	echo invalid
	exit 1
	;;
esac
tmpdir=$(mktemp -d /etc/usque/.register.XXXXXX)
trap 'rm -rf "$tmpdir"' EXIT HUP INT TERM
tmpconf=$tmpdir/config.json
set -- -a -n "$name"
if [ -n "$team_token" ]; then set -- "$@" --jwt "$team_token"; fi
if [ "$key_type" != secp256r1 ]; then set -- "$@" --key-type "$key_type"; fi
if ! timeout -k 2 25 /usr/bin/usque -c "$tmpconf" register "$@" < /dev/null > /dev/null 2>&1; then
	echo failed
	exit 1
fi
[ -s "$tmpconf" ] || {
	echo failed
	exit 1
}
for field in id private_key access_token endpoint_v4 endpoint_pub_key; do
	value=$(jsonfilter -i "$tmpconf" -e "@.$field" 2> /dev/null || true)
	[ -n "$value" ] && [ "$value" != null ] || {
		echo failed
		exit 1
	}
done
endpoint=$(jsonfilter -i "$tmpconf" -e '@.endpoint_v4' 2> /dev/null || true)
valid_ipv4 "$endpoint" || {
	echo failed
	exit 1
}
chmod 600 "$tmpconf"
mv -f "$tmpconf" "$CONF"
echo ok
