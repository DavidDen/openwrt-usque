'use strict';
'require view';
'require form';
'require uci';
'require ui';
'require usque.shared as shared';

/* ui.changes.apply() 不返回 Promise；等配置真正写入后再动服务 */
function applyChanges(checked) {
	return uci.changes().then(function (changes) {
		if (!Object.keys(changes || {}).length) return;
		return new Promise(function (resolve, reject) {
			var timer = window.setTimeout(function () {
				document.removeEventListener('uci-applied', done);
				reject(new Error('apply_timeout'));
			}, ((L.env.apply_rollback || 90) + 10) * 1000);
			function done() {
				window.clearTimeout(timer);
				resolve();
			}
			document.addEventListener('uci-applied', done, { once: true });
			ui.changes.apply(checked);
		});
	});
}

function hasNoSpace(value) {
	return !/\s/.test(value);
}

function isValidHttpsUrl(value, limit) {
	return value.length <= limit && /^https:\/\/[A-Za-z0-9._~:/?#@!$&()*+,;=%-]+$/.test(value);
}

function isValidAddress(value) {
	if (/^(\d{1,3}\.){3}\d{1,3}$/.test(value))
		return value.split('.').every(function (part) { return +part >= 0 && +part <= 255; });
	if (!/^[0-9A-Fa-f:]+$/.test(value) || value.indexOf(':') === -1 || value === '::' || value.indexOf(':::') !== -1)
		return false;
	if (/^:[^:]|[^:]:$/.test(value)) return false;
	var parts = value.split('::');
	if (parts.length > 2) return false;
	var count = 0;
	for (var i = 0; i < parts.length; i++) {
		if (!parts[i]) continue;
		var groups = parts[i].split(':');
		for (var j = 0; j < groups.length; j++)
			if (!/^[0-9A-Fa-f]{1,4}$/.test(groups[j])) return false;
		count += groups.length;
	}
	return (parts.length === 1 && count === 8) || (parts.length === 2 && count < 8);
}

return view.extend({
	load: function () {
		return Promise.all([uci.load('usque'), shared.readStatus()]);
	},

	render: function (data) {
		var self = this;
		self.state = data[1];
		self.busy = false;

		var m = new form.Map('usque');
		var s = m.section(form.NamedSection, 'main', 'usque');
		s.anonymous = true;
		s.addremove = false;

		s.tab('connection', _('Connection'));
		s.tab('tun', _('TUN & routing'));
		s.tab('advanced', _('Transport'));
		s.tab('account', _('Account'));

		/* ---------- 连接 / 本地代理 ---------- */
		var o = s.taboption('connection', form.Flag, 'enabled', _('Enable and start at boot'));
		o.rmempty = false;
		o.description = _('Applying starts the service now and keeps it on after a reboot.');

		o = s.taboption('connection', form.ListValue, 'mode', _('Operating mode'));
		o.value('socks', _('SOCKS5 · local proxy'));
		o.value('tun', _('TUN · network interface'));
		o.rmempty = false;
		o.description = _('SOCKS5 proxies TCP and UDP for apps that use it on purpose; TUN takes over the traffic of a LAN device.');

		o = s.taboption('connection', form.Flag, 'proxy_udp', _('UDP forwarding'));
		o.default = '1';
		o.rmempty = false;
		o.depends('mode', 'socks');
		o.description = _('Relay UDP through MASQUE CONNECT-UDP while the SOCKS5 proxy runs. Turn it off to switch the proxy to the TCP-only L4 engine: one direct HTTP/3 CONNECT stream per TCP connection, lower CPU usage, HTTP/3 only, and the MTU and SNI settings are ignored.');

		o = s.taboption('connection', form.Value, 'bind', _('Listen address'));
		o.retain = true;
		o.depends('mode', 'socks');
		o.depends('mode', 'l4-socks');
		o.datatype = 'ipaddr';
		o.rmempty = false;
		o.description = _('127.0.0.1 stays on this router. Other addresses expose the proxy to reachable clients; set a username and password first.');

		o = s.taboption('connection', form.Value, 'port', _('Listen port'));
		o.retain = true;
		o.depends('mode', 'socks');
		o.depends('mode', 'l4-socks');
		o.datatype = 'port';
		o.rmempty = false;
		o.description = _('Both SOCKS5 modes use this port; the default is 1080.');

		o = s.taboption('connection', form.Value, 'proxy_user', _('Proxy username'));
		o.retain = true;
		o.depends('mode', 'socks');
		o.depends('mode', 'l4-socks');
		o.placeholder = _('Optional');
		o.validate = function (section, value) {
			if (!value) return true;
			return /^[A-Za-z0-9._~!@#%+=,\/-]{1,64}$/.test(value)
				? true
				: _('Use 1–64 letters, numbers or the symbols . _ ~ ! @ # % + = , / - without spaces.');
		};
		o.description = _('Set both username and password to require authentication on the local SOCKS5 proxy.');

		o = s.taboption('connection', form.Value, 'proxy_pass', _('Proxy password'));
		o.retain = true;
		o.password = true;
		o.depends('mode', 'socks');
		o.depends('mode', 'l4-socks');
		o.placeholder = _('Optional');
		o.validate = function (section, value) {
			if (!value) return true;
			return /^[A-Za-z0-9._~!@#%+=:,\/-]{1,64}$/.test(value)
				? true
				: _('Use 1–64 letters, numbers or the symbols . _ ~ ! @ # % + = : , / - without spaces.');
		};
		o.description = _('Stored in /etc/config/usque and passed only to the local proxy process.');

		/* ---------- TUN / 分流 ---------- */
		o = s.taboption('tun', form.Value, 'ifname', _('TUN device'));
		o.retain = true;
		o.depends('mode', 'tun');
		o.rmempty = false;
		o.validate = self.validateInterface;

		o = s.taboption('tun', form.Flag, 'route_lan', _('Route LAN IPv4'));
		o.retain = true;
		o.depends('mode', 'tun');
		o.rmempty = false;
		o.description = _('Only forwarded IPv4 from this device goes through TUN. IPv6 needs the LAN IPv6 option.');

		o = s.taboption('tun', form.Flag, 'route_lan6', _('Route LAN IPv6'));
		o.retain = true;
		o.depends('mode', 'tun');
		o.rmempty = false;
		o.description = _('Also takes over forwarded IPv6 from the LAN device. Tunnel IPv6 is masqueraded (NAT66), so IPv6 privacy extensions do not survive the tunnel; IPv4 keeps its own option.');

		o = s.taboption('tun', form.Value, 'lan_device', _('LAN device'));
		o.retain = true;
		o.depends({ mode: 'tun', route_lan: '1' });
		o.depends({ mode: 'tun', route_lan6: '1' });
		o.rmempty = false;
		o.validate = self.validateInterface;
		o.description = _('Use a device in the firewall LAN zone, normally br-lan.');

		o = s.taboption('tun', form.Flag, 'route_dns', _('Hijack LAN DNS into the tunnel'));
		o.retain = true;
		o.depends('mode', 'tun');
		o.rmempty = false;
		o.description = _('Intercepts every port-53 query (UDP and TCP, IPv4 and IPv6, any destination, e.g. 8.8.8.8 or the DNS from router advertisements) from this LAN device and resolves it through the tunnel resolver instead. Works on its own, without taking over LAN traffic.');

		o = s.taboption('tun', form.ListValue, 'lan_dns_enc', _('LAN DNS encryption'));
		o.value('off', _('Off · plain DNS through the tunnel'));
		o.value('doh', _('DoH · DNS over HTTPS'));
		o.default = 'off';
		o.rmempty = false;
		o.depends({ mode: 'tun', route_dns: '1' });
		o.description = _('For the LAN tunnel resolver, DoH forwards queries to a local DNS-over-HTTPS helper instead of plain DNS inside the tunnel. It requires the https-dns-proxy package; install it from the software page before enabling.');

		o = s.taboption('tun', form.Value, 'lan_dns_plain', _('LAN DNS upstream (plain)'));
		o.placeholder = '1.1.1.1:53, 8.8.8.8';
		o.depends({ mode: 'tun', route_dns: '1', lan_dns_enc: 'off' });
		o.description = _('Plain-text DNS servers the tunnel resolver forwards to, reached through the WARP tunnel. IPv4 addresses, optionally with :port or #port. Leave empty for Cloudflare 1.1.1.1 / 1.0.0.1.');
		o.validate = function (section, value) {
			if (!value) return true;
			var items = value.split(/[\s,]+/).filter(function (item) {
				return item.length > 0;
			});
			for (var i = 0; i < items.length; i++) {
				var match = /^(\d{1,3}(?:\.\d{1,3}){3})(?:[:#](\d{1,5}))?$/.exec(items[i]);
				if (!match) return _('Enter valid IPv4 DNS servers, optionally with :port.');
				var parts = match[1].split('.');
				for (var j = 0; j < parts.length; j++)
					if (+parts[j] > 255) return _('Enter valid IPv4 DNS servers, optionally with :port.');
				if (match[2] !== undefined && (+match[2] < 1 || +match[2] > 65535))
					return _('Enter valid IPv4 DNS servers, optionally with :port.');
			}
			return true;
		};

		o = s.taboption('tun', form.Value, 'lan_dns_doh_url', _('DoH server URL'));
		o.placeholder = 'https://1.1.1.1/dns-query';
		o.depends({ mode: 'tun', route_dns: '1', lan_dns_enc: 'doh' });
		o.description = _('HTTPS URL of the DoH server, for example https://1.1.1.1/dns-query or https://cloudflare-dns.com/dns-query.');
		o.validate = function (section, value) {
			if (!value) return true;
			return isValidHttpsUrl(value, 512) ? true : _('Enter a valid https:// URL without spaces.');
		};

		o = s.taboption('tun', form.Value, 'bypass_cidrs', _('Direct bypass (IPv4/IPv6 CIDRs)'));
		o.retain = true;
		o.depends({ mode: 'tun', route_lan: '1' });
		o.depends({ mode: 'tun', route_lan6: '1' });
		o.placeholder = '203.0.113.0/24, 198.51.100.7, 2001:db8::/32';
		o.description = _('Destinations listed here skip the tunnel and keep the original route, for both IPv4 and IPv6. Separate addresses or CIDRs with commas or spaces.');
		o.validate = function (section, value) {
			if (!value) return true;
			var items = value.split(/[\s,]+/).filter(function (item) {
				return item.length > 0;
			});
			for (var i = 0; i < items.length; i++) {
				if (items[i].indexOf(':') !== -1) {
					var v6 = items[i].split('/');
					if (v6.length > 2 || !isValidAddress(v6[0])) return _('Each direct bypass entry must be a valid IPv4 or IPv6 address or CIDR.');
					if (v6.length === 2 && (!/^\d{1,3}$/.test(v6[1]) || +v6[1] > 128)) return _('Each direct bypass entry must be a valid IPv4 or IPv6 address or CIDR.');
				} else {
					var match = /^(\d{1,3}(?:\.\d{1,3}){3})(?:\/(\d{1,2}))?$/.exec(items[i]);
					if (!match) return _('Each direct bypass entry must be a valid IPv4 or IPv6 address or CIDR.');
					var parts = match[1].split('.');
					for (var j = 0; j < parts.length; j++)
						if (+parts[j] > 255) return _('Each direct bypass entry must be a valid IPv4 or IPv6 address or CIDR.');
					if (match[2] !== undefined && +match[2] > 32)
						return _('Each direct bypass entry must be a valid IPv4 or IPv6 address or CIDR.');
				}
			}
			return true;
		};

		/* ---------- 传输 ---------- */
		o = s.taboption('advanced', form.ListValue, 'transport', _('Transport'));
		o.value('h3', _('HTTP/3 · QUIC (default)'));
		o.value('h2', _('HTTP/2 · TCP (fallback)'));
		o.default = 'h3';
		o.rmempty = false;
		o.depends({ mode: 'socks', proxy_udp: '1' });
		o.depends('mode', 'tun');
		o.description = _('HTTP/3 runs over UDP. Choose HTTP/2 when UDP is blocked or unstable; it connects over TCP and uses the account HTTP/2 endpoints. With UDP forwarding off, the proxy always uses HTTP/3.');

		o = s.taboption('advanced', form.Value, 'endpoint', _('Endpoint address'));
		o.value('', _('Auto · IPv4 address stored in the account'));
		o.value('auto6', _('Auto · IPv6 address stored in the account'));
		[
			'162.159.198.1', '162.159.198.2', '162.159.198.3',
			'162.159.192.1', '162.159.193.1', '162.159.195.1', '162.159.204.1',
			'2606:4700:103::1', '2606:4700:103::2'
		].forEach(function (ip) { o.value(ip, ip); });
		o.default = '';
		o.description = _('Defaults to the account address. Change it when the default endpoint is unreachable. HTTP/2 uses the endpoint_h2 fields and defaults to 162.159.198.2.');
		o.validate = function (section, value) {
			if (!value || value === 'auto6') return true;
			if (/^(\d{1,3}\.){3}\d{1,3}$/.test(value))
				return value.split('.').every(function (p) { return +p >= 0 && +p <= 255; })
					? true
					: _('The endpoint address is not a valid IPv4 or IPv6 address.');
			if (/^[0-9A-Fa-f:]+$/.test(value) && value.indexOf(':') !== -1 && value !== '::' && value.indexOf(':::') === -1) {
				if (/^:[^:]|[^:]:$/.test(value))
					return _('The endpoint address is not a valid IPv4 or IPv6 address.');
				var parts = value.split('::');
				if (parts.length > 2) return _('The endpoint address is not a valid IPv4 or IPv6 address.');
				var count = 0;
				for (var i = 0; i < parts.length; i++) {
					if (!parts[i]) continue;
					var groups = parts[i].split(':');
					for (var j = 0; j < groups.length; j++)
						if (!/^[0-9A-Fa-f]{1,4}$/.test(groups[j]))
							return _('The endpoint address is not a valid IPv4 or IPv6 address.');
					count += groups.length;
				}
				if ((parts.length === 1 && count === 8) || (parts.length === 2 && count < 8)) return true;
			}
			return _('The endpoint address is not a valid IPv4 or IPv6 address.');
		};

		o = s.taboption('advanced', form.Value, 'connect_port', _('Endpoint port'));
		o.placeholder = '443';
		o.description = _('Leave empty for 443. Set another port only when the server or network requires it.');
		o.validate = function (section, value) {
			if (!value) return true;
			return /^[0-9]{1,5}$/.test(value) && +value >= 1 && +value <= 65535
				? true
				: _('Choose a port between 1 and 65535.');
		};

		o = s.taboption('advanced', form.Value, 'mtu', _('Tunnel MTU'));
		o.placeholder = '1280';
		o.description = _('Leave empty for 1280. Raise it only when the path supports larger packets. Not used when UDP forwarding is off.');
		o.validate = function (section, value) {
			if (!value) return true;
			return /^[0-9]{4}$/.test(value) && +value >= 1280 && +value <= 1500
				? true
				: _('Choose a tunnel MTU between 1280 and 1500.');
		};

		o = s.taboption('advanced', form.Value, 'sni', _('TLS server name (SNI)'));
		o.placeholder = 'consumer-masque.cloudflareclient.com';
		o.description = _('Leave empty for the upstream default. Zero Trust accounts should use zt-masque.cloudflareclient.com. When UDP forwarding is off, the proxy uses its own fixed name and ignores this.');
		o.validate = function (section, value) {
			if (!value) return true;
			if (value.length > 253 || !hasNoSpace(value) || !/^[A-Za-z0-9.-]+$/.test(value))
				return _('The TLS server name is invalid.');
			var labels = value.split('.');
			for (var i = 0; i < labels.length; i++)
				if (!/^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$/.test(labels[i]) || labels[i].length > 63)
					return _('The TLS server name is invalid.');
			return true;
		};

		o = s.taboption('advanced', form.Flag, 'require_pq', _('Require post-quantum key exchange'));
		o.rmempty = false;
		o.default = '0';
		o.description = _('Only offer the hybrid X25519MLKEM768 key exchange and abort if the endpoint negotiates anything else. Endpoint signatures stay classical.');

		o = s.taboption('advanced', form.ListValue, 'dns_mode', _('Proxy DNS resolution'));
		o.value('default', _('Upstream default'));
		o.value('local', _('Resolve on this router'));
		o.value('system', _('Use the router resolver'));
		o.default = 'default';
		o.rmempty = false;
		o.depends('mode', 'socks');
		o.depends('mode', 'l4-socks');
		o.description = _('Only affects SOCKS5 modes; TUN keeps its own routing DNS. Upstream default resolves names inside the tunnel for SOCKS5 and on this router for L4. “Resolve on this router” and “Use the router resolver” resolve proxy target names locally.');

		o = s.taboption('advanced', form.Value, 'dns_servers', _('Proxy DNS servers'));
		o.placeholder = '9.9.9.9, 1.1.1.1';
		o.depends('mode', 'socks');
		o.depends('mode', 'l4-socks');
		o.description = _('Optional DNS servers for proxy name resolution. Leave empty for the upstream defaults (Quad9). Separate IPv4 or IPv6 addresses with commas or spaces.');
		o.validate = function (section, value) {
			if (!value) return true;
			var items = value.split(/[\s,]+/).filter(function (item) {
				return item.length > 0;
			});
			for (var i = 0; i < items.length; i++)
				if (!isValidAddress(items[i])) return _('Enter valid IPv4 or IPv6 DNS servers, separated by commas or spaces.');
			return true;
		};

		o = s.taboption('advanced', form.ListValue, 'tcp_congestion', _('TCP congestion control'));
		o.value('default', _('Do not change'));
		o.value('bbr', _('BBR · TCP'));
		o.value('cubic', _('CUBIC · TCP'));
		o.value('reno', _('Reno · TCP'));
		o.default = 'default';
		o.rmempty = false;
		o.depends({ mode: 'socks', transport: 'h2', proxy_udp: '1' });
		o.depends({ mode: 'tun', transport: 'h2' });
		o.description = _('Sets the router kernel TCP congestion control when the service starts. It only matters for the HTTP/2 (TCP) transport, so it is hidden for HTTP/3 and the kernel default is used there. If the kernel lacks the chosen algorithm, the service keeps the default and logs a warning instead of failing.');

		o = s.taboption('advanced', form.Value, 'endpoint_sub_url', _('Endpoint subscription URL'));
		o.placeholder = 'https://example.com/endpoints.txt';
		o.description = _('HTTPS URL of a plain-text endpoint list (one entry per line: IP, IP:port or [IPv6]:port, with an optional @note). Use the endpoint subscription button on the overview page to refresh and pick an entry.');
		o.validate = function (section, value) {
			if (!value) return true;
			return isValidHttpsUrl(value, 2048) ? true : _('Enter a valid https:// URL without spaces.');
		};

		o = s.taboption('advanced', form.Flag, 'exit_region', _('Use a helper exit region (experimental)'));
		o.default = '0';
		o.rmempty = false;
		o.description = _('First connects the WARP tunnel through a helper so Cloudflare assigns an exit in the target region, then moves the same connection back to the direct path — the same mechanism as the usque app. The helper is only used during setup; if no helper works, the service keeps the default region.');

		o = s.taboption('advanced', form.ListValue, 'exit_helper_source', _('Helper source'));
		o.value('self', _('Own interface'));
		o.value('vpngate', _('Public list · VPN Gate'));
		o.default = 'self';
		o.rmempty = false;
		o.depends('exit_region', '1');
		o.description = _('Use one of your own interfaces, or a public VPN Gate server picked from the refreshed list. Public helpers only relay the encrypted QUIC packets towards Cloudflare during setup — they cannot read the tunnel payload — and the connection migrates back to the direct path afterwards.');

		o = s.taboption('advanced', form.Value, 'exit_helper_iface', _('Helper interface'));
		o.placeholder = 'wg0';
		o.depends({ exit_region: '1', exit_helper_source: 'self' });
		o.validate = self.validateInterface;
		o.description = _('An interface on this router whose egress sits in the target country, such as your own WireGuard client or a second WAN.');

		o = s.taboption('advanced', form.Value, 'exit_country', _('Exit country code'));
		o.placeholder = 'JP';
		o.depends('exit_region', '1');
		o.description = _('Two-letter country code of the target region. For a public helper this is required (refresh the list on the overview page first); for your own interface it is optional and only used to verify the result in the system log. The overview shows the actual exit after Test connection.');
		o.validate = function (section, value) {
			if (!value) return true;
			return /^[A-Za-z]{2}$/.test(value) ? true : _('Use a two-letter country code, for example JP.');
		};

		/* ---------- 账号 ---------- */
		o = s.taboption('account', form.Value, 'device_name', _('Registration device name'));
		o.rmempty = false;
		o.description = _('Apply before registering. Changing it does not rename an existing account.');
		o.validate = function (section, value) {
			return /^[A-Za-z0-9._-]{1,32}$/.test(value || '')
				? true
				: _('Use 1–32 letters, numbers, dots, underscores or hyphens.');
		};

		o = s.taboption('account', form.Value, 'team_token', _('Zero Trust team token'));
		o.password = true;
		o.placeholder = _('Optional');
		o.description = _('Only for Zero Trust registration. Leave empty for free WARP.');
		o.validate = function (section, value) {
			if (!value) return true;
			return /^[A-Za-z0-9._~+=\/-]{1,4096}$/.test(value)
				? true
				: _('The team token contains characters that are not allowed.');
		};

		o = s.taboption('account', form.ListValue, 'key_type', _('Device key type'));
		o.value('secp256r1', _('P-256 · default'));
		o.value('secp384r1', _('P-384 · experimental'));
		o.default = 'secp256r1';
		o.rmempty = false;
		o.description = _('Key type for new registrations. P-384 is only understood by usque; existing keys keep their type.');

		self.map = m;
		return m.render().then(function (formNode) {
			var body = E('div', { class: 'usque-grid' }, [
				E('section', { class: 'usque-card usque-settings' }, [formNode])
			]);
			return shared.page(self.state.ui_version, body);
		});
	},

	validateInterface: function (section, value) {
		return /^[A-Za-z][A-Za-z0-9._-]{0,14}$/.test(value || '')
			? true
			: _('Start with a letter and use at most 15 letters, numbers, dots, underscores or hyphens.');
	},

	handleSaveApply: function (ev, mode) {
		var self = this;
		if (self.busy) return Promise.resolve();
		self.busy = true;
		return self
			.handleSave(ev)
			.then(function () {
				return applyChanges(mode === '0');
			})
			.then(function () {
				var enabled = uci.get('usque', 'main', 'enabled') === '1';
				return shared
					.init(enabled ? 'enable' : 'disable')
					.then(function () {
						return shared.init(enabled ? 'restart' : 'stop');
					})
					.then(function () {
						return shared.waitForService(enabled);
					})
					.then(function () {
						shared.notify(_('Settings applied.'));
					});
			})
			.catch(function (error) {
				shared.notify(
					shared.errors[error && error.message] ||
						_('The operation failed. Your settings are kept. Refresh the status and try again.'),
					true
				);
			})
			.finally(function () {
				self.busy = false;
			});
	}
});
