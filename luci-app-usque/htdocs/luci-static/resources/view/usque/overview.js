'use strict';
'require view';
'require fs';
'require ui';
'require usque.shared as shared';

return view.extend({
	load: function () {
		return shared.readStatus();
	},

	refresh: function () {
		var self = this;
		return shared.readStatus().then(function (state) {
			if (self.probe && (!state.running || self.probe.pid !== state.pid)) self.invalidateProbe();
			self.state = state;
			self.drawStatus();
		});
	},

	runProbe: function (button) {
		var self = this;
		return self.runAction(button || self.testButton, function () {
			self.resetProbe(_('Testing through Usque…'));
			return fs
				.exec('/usr/share/usque/diagnostics.sh')
				.then(shared.readJSON)
				.then(function (result) {
					if (!result.targets || !result.targets.length)
						throw new Error(result.error || 'probe_failed');
					self.probe = { pid: self.state.pid };
					self.paintProbe(result);
				})
				.catch(function (error) {
					self.resetProbe(shared.message(error && error.message));
					self.probeRows.warp.dataset.state = 'fail';
				});
		});
	},

	invalidateProbe: function () {
		this.probe = null;
		this.resetProbe(_('No connectivity test yet. Process status alone does not confirm WARP access.'));
	},

	// 信号格按延迟分档，阈值按这条线路的实测（1.1–4.4 秒）定
	probeLevel: function (ok, ms) {
		if (!ok) return 0;
		if (!ms || ms <= 1500) return 4;
		if (ms <= 3000) return 3;
		if (ms <= 6000) return 2;
		return 1;
	},

	resetProbe: function (note) {
		var self = this;
		if (self.probeRows) {
			Object.keys(self.probeRows).forEach(function (key) {
				var row = self.probeRows[key],
					bars = row.querySelector('.usque-bars'),
					ms = row.querySelector('.usque-probe-ms');
				row.dataset.state = 'idle';
				row.dataset.level = '0';
				row.title = '';
				bars.title = '';
				bars.setAttribute('aria-label', '');
				if (ms) ms.textContent = '—';
			});
		}
		if (self.statusNode) shared.setText(self.statusNode.querySelector('[data-status="exit"]'), '-');
		if (self.probeNote) self.probeNote.textContent = note || '';
	},

	paintProbe: function (result) {
		var self = this,
			now = new Date(),
			time = String(now.getHours()).padStart(2, '0') + ':' + String(now.getMinutes()).padStart(2, '0');
		(result.targets || []).forEach(function (target) {
			var row = self.probeRows[target.id];
			if (!row) return;
			var ok = !!target.ok,
				bars = row.querySelector('.usque-bars'),
				msNode = row.querySelector('.usque-probe-ms'),
				text = target.ms ? target.ms + ' ms' : ok ? _('OK') : _('Failed'),
				hint = ok ? (target.ms ? target.ms + ' ms' : _('OK')) : _('Failed');
			row.dataset.state = ok ? 'pass' : 'fail';
			row.dataset.level = String(self.probeLevel(ok, target.ms));
			row.title = hint;
			bars.title = hint;
			bars.setAttribute('aria-label', hint);
			if (msNode) msNode.textContent = text;
		});
		var exitParts = [];
		if (result.ip) exitParts.push(result.ip);
		if (result.loc) exitParts.push(result.loc);
		if (result.colo) exitParts.push(result.colo);
		shared.setText(
			self.statusNode.querySelector('[data-status="exit"]'),
			exitParts.length ? exitParts.join(' · ') : '-'
		);
		var passed = result.warp === 'on' || result.warp === 'plus';
		var note = result.error
			? shared.message(result.error)
			: passed
				? result.plus
					? _('WARP+ access verified by this test.')
					: _('WARP access verified by this test.')
				: _('This test did not go through WARP.');
		self.probeNote.textContent = note.replace(/[。.]+$/, '') + ' · ' + time;
	},

	drawStatus: function () {
		if (!this.statusNode) return;
		var st = this.state || {};
		var tone = 'idle',
			title = _('Ready when you are'),
			detail = _('Register a WARP account, then enable the service below.');
		if (st.unavailable) {
			tone = 'error';
			title = _('Status unavailable');
			detail = _('Could not read service status. Refresh to try again.');
		} else if (
			st.error &&
			st.error !== 'none' &&
			st.error !== 'not_registered' &&
			st.error !== 'account_missing' &&
			st.error !== 'service_stopped'
		) {
			tone = 'error';
			title = _('Needs attention');
			detail = shared.message(st.error);
		} else if (st.running) {
			tone = 'running';
			title = _('Usque is running');
			detail = st.enabled
				? st.mode === 'tun'
					? _('The process is running. Test the connection to verify WARP access.')
					: _('Your local SOCKS5 endpoint is ready for a connectivity test.')
				: _('Running now, but not set to start at boot. A reboot stops it.');
		} else if (st.registered) {
			title = _('Account ready');
			detail = st.enabled
				? _('The service is enabled but is not running.')
				: _('Turn on “Enable and start at boot” and apply to start it.');
		}
		this.statusNode.dataset.tone = tone;
		shared.setText(this.statusNode.querySelector('[data-status="title"]'), title);
		shared.setText(this.statusNode.querySelector('[data-status="detail"]'), detail);
		shared.setText(
			this.statusNode.querySelector('[data-status="account"]'),
			st.unavailable ? _('Unknown') : st.registered ? _('Registered') : _('Not registered')
		);
		shared.setText(
			this.statusNode.querySelector('[data-status="scope"]'),
			st.unavailable
				? _('Unknown')
				: st.mode === 'tun'
					? st.lan_routing || st.lan6_routing
						? st.route_ready
							? st.lan_routing && st.lan6_routing
								? st.dns_routing
									? _('LAN IPv4 + IPv6 + DNS')
									: _('LAN IPv4 + IPv6')
								: st.lan6_routing
									? st.dns_routing
										? _('LAN IPv6 + DNS')
										: _('LAN IPv6 protected')
									: st.dns_routing
										? _('LAN IPv4 + DNS')
										: _('LAN IPv4 protected')
							: _('Waiting for TUN')
						: st.dns_routing
							? _('LAN DNS only')
							: _('Manual TUN access')
					: st.mode === 'l4-socks'
						? _('Local SOCKS5 (L4)')
						: _('Local SOCKS5')
		);
		shared.setText(
			this.statusNode.querySelector('[data-status="transport"]'),
			st.transport === 'h2' ? 'HTTP/2 · TCP' : 'HTTP/3 · QUIC'
		);
		shared.setText(this.statusNode.querySelector('[data-status="endpoint"]'), st.endpoint || '-');
		shared.setText(this.statusNode.querySelector('[data-status="version"]'), st.version || '-');
		this.restartButton.disabled = this.busy || !st.running;
		// 手动启停只影响本次运行，和开机自启无关，所以不看 enabled
		this.powerButton.disabled = this.busy || st.unavailable || !st.registered;
		this.powerButton.textContent = st.running ? _('Stop service') : _('Start service');
		this.testButton.disabled = this.busy || !st.running;
		this.registerButton.disabled = this.busy || st.unavailable;
		this.registerButton.textContent = st.registered ? _('Replace account') : _('Register account');
		this.enrollButton.disabled = this.busy || st.unavailable || !st.registered;
		this.licenseButton.disabled = this.busy || st.unavailable || !st.registered;
		this.subscriptionButton.disabled = this.busy || st.unavailable;
		this.helperButton.disabled = this.busy || st.unavailable;
	},

	runAction: function (button, action) {
		var self = this;
		if (self.busy) return Promise.resolve();
		self.busy = true;
		button.classList.add('is-busy');
		self.drawStatus();
		return Promise.resolve()
			.then(action)
			.catch(function (error) {
				shared.notify(
					shared.errors[error && error.message] ||
						_('The operation failed. Your settings are kept. Refresh the status and try again.'),
					true
				);
			})
			.finally(function () {
				self.busy = false;
				button.classList.remove('is-busy');
				return self.refresh();
			});
	},

	register: function () {
		var self = this,
			replacing = !!self.state.registered;
		var consent = E('input', { type: 'checkbox', id: 'usque-consent' });
		var confirm = E(
			'button',
			{ class: 'usque-button usque-button-primary', disabled: true },
			replacing ? _('Replace account') : _('Register account')
		);
		consent.addEventListener('change', function () {
			confirm.disabled = !consent.checked;
		});
		confirm.addEventListener('click', function (ev) {
			ev.preventDefault();
			if (!consent.checked) return;
			ui.hideModal();
			return self.runAction(self.registerButton, function () {
				return fs.exec('/usr/share/usque/register.sh', replacing ? ['force'] : []).then(function (result) {
					if (!result || result.code !== 0) {
						var busy = result && (result.stdout || '').trim() === 'busy';
						shared.notify(
							busy
								? shared.message('register_busy')
								: result && result.code === 2
									? _('An account already exists. Refresh the page before replacing it.')
									: _('Registration failed. Your previous account has been kept.'),
							true
						);
						return;
					}
					self.invalidateProbe();
					shared.notify(_('Account saved.'));
					if (self.state.running)
						return shared.init('restart').then(function () {
							return shared.waitForService(true);
						});
				});
			});
		});
		ui.showModal(replacing ? _('Replace account') : _('Register a WARP account'), [
			E('div', { class: 'usque-app usque-modal', 'data-theme': shared.hostTheme() }, [
				E(
					'p',
					{},
					replacing
						? _(
								'A new account replaces the saved account only after registration succeeds. Failure keeps the current account.'
							)
						: _('This requests a free WARP account from Cloudflare and stores its credentials on this router.')
				),
				E('label', { class: 'usque-consent', for: 'usque-consent' }, [
					consent,
					E('span', {}, [
						_('I accept the Cloudflare terms for this registration.'),
						' ',
						E(
							'a',
							{
								href: 'https://www.cloudflare.com/application/terms/',
								target: '_blank',
								rel: 'noopener noreferrer'
							},
							_('Read terms')
						)
					])
				]),
				E('div', { class: 'usque-modal-actions' }, [
					E('button', { class: 'usque-button', click: ui.hideModal }, _('Cancel')),
					confirm
				])
			])
		]);
	},

	// 账号维护脚本（account.sh）统一返回单个单词：ok / busy / missing / invalid / failed
	runAccount: function (button, args, failText, doneText) {
		var self = this;
		return self.runAction(button, function () {
			return fs.exec('/usr/share/usque/account.sh', args).then(function (result) {
				var out = result && result.stdout ? result.stdout.trim() : '';
				if (!result || result.code !== 0 || out !== 'ok') {
					shared.notify(out === 'busy' ? shared.message('register_busy') : failText, true);
					return;
				}
				self.invalidateProbe();
				shared.notify(doneText);
				if (self.state.running)
					return shared.init('restart').then(function () {
						return shared.waitForService(true);
					});
			});
		});
	},

	enroll: function () {
		var self = this;
		return self.runAccount(
			self.enrollButton,
			['enroll'],
			_('Refreshing the account failed. The saved account has been kept.'),
			_('Account details refreshed.')
		);
	},

	license: function () {
		var self = this;
		var input = E('input', {
			type: 'text',
			id: 'usque-license',
			placeholder: 'xxxxxxxx-xxxxxxxx-xxxxxxxx',
			autocomplete: 'off',
			spellcheck: 'false'
		});
		var bindButton = E('button', { class: 'usque-button usque-button-primary', disabled: true }, _('Bind license'));
		function validKey() {
			return /^[A-Za-z0-9]{6,16}-[A-Za-z0-9]{6,16}-[A-Za-z0-9]{6,16}$/.test(input.value.trim());
		}
		input.addEventListener('input', function () {
			bindButton.disabled = !validKey();
		});
		input.addEventListener('keydown', function (ev) {
			if (ev.key === 'Enter' && validKey()) {
				ev.preventDefault();
				bindButton.click();
			}
		});
		var resetButton = E('button', { class: 'usque-button usque-button-link' }, _('Remove license'));
		bindButton.addEventListener('click', function (ev) {
			ev.preventDefault();
			var key = input.value.trim();
			if (!validKey()) return;
			ui.hideModal();
			return self.runAccount(
				self.licenseButton,
				['license-set', key],
				_('The license key could not be bound. Check the key and try again.'),
				_('WARP+ license bound. Test the connection again to confirm WARP+.')
			);
		});
		resetButton.addEventListener('click', function (ev) {
			ev.preventDefault();
			ui.hideModal();
			return self.runAccount(
				self.licenseButton,
				['license-reset'],
				_('The license key could not be removed. Try again shortly.'),
				_('WARP+ license removed.')
			);
		});
		ui.showModal(_('WARP+ license'), [
			E('div', { class: 'usque-app usque-modal', 'data-theme': shared.hostTheme() }, [
				E(
					'p',
					{},
					_(
						'Bind this device to a WARP+ license key. The key is sent to Cloudflare only and is not written to the router configuration.'
					)
				),
				E('label', { class: 'usque-field', for: 'usque-license' }, [
					E('span', {}, _('License key')),
					input
				]),
				E('div', { class: 'usque-modal-actions' }, [
					resetButton,
					E('button', { class: 'usque-button', click: ui.hideModal }, _('Cancel')),
					bindButton
				])
			])
		]);
	},

	subscription: function () {
		var self = this;
		var listNode = E('div', { class: 'usque-endpoint-list' }, [
			E('p', { class: 'usque-hint' }, _('Loading endpoint list…'))
		]);
		var refreshButton = E('button', { class: 'usque-button' }, _('Refresh list'));

		function renderList(data) {
			listNode.textContent = '';
			if (!data.configured) {
				listNode.appendChild(
					E('p', { class: 'usque-hint' }, _('Set an endpoint subscription URL on the Settings page first.'))
				);
				return;
			}
			var endpoints = data.endpoints || [];
			if (!endpoints.length) {
				listNode.appendChild(
					E(
						'p',
						{ class: 'usque-hint' },
						_('No cached endpoints yet. Refresh the list to download the subscription.')
					)
				);
				return;
			}
			endpoints.forEach(function (ep, index) {
				var label = (ep.addr.indexOf(':') >= 0 ? '[' + ep.addr + ']' : ep.addr) + ':' + ep.port;
				listNode.appendChild(
					E('div', { class: 'usque-endpoint-row' }, [
						E('div', { class: 'usque-endpoint-info' }, [
							E('span', { class: 'usque-endpoint-addr' }, label),
							ep.note ? E('span', { class: 'usque-endpoint-note' }, ep.note) : ''
						]),
						E(
							'button',
							{
								class: 'usque-button usque-button-link',
								click: function () {
									return self.useEndpoint(index + 1);
								}
							},
							_('Use')
						)
					])
				);
			});
		}

		function load() {
			return fs
				.exec('/usr/share/usque/subscription.sh', ['list'])
				.then(shared.readJSON)
				.then(renderList)
				.catch(function () {
					listNode.textContent = '';
					listNode.appendChild(E('p', { class: 'usque-hint' }, _('Could not read the endpoint list.')));
				});
		}

		refreshButton.addEventListener('click', function (ev) {
			ev.preventDefault();
			if (refreshButton.disabled) return;
			refreshButton.disabled = true;
			listNode.textContent = '';
			listNode.appendChild(E('p', { class: 'usque-hint' }, _('Downloading the subscription…')));
			return fs
				.exec('/usr/share/usque/subscription.sh', ['refresh'])
				.then(function (result) {
					var out = result && result.stdout ? result.stdout.trim() : '';
					if (!result || result.code !== 0 || out !== 'ok') {
						shared.notify(
							out === 'invalid_url'
								? _('Set a valid https:// endpoint subscription URL on the Settings page first.')
								: out === 'empty'
									? _('The subscription list contains no usable public endpoints.')
									: _('Downloading the endpoint subscription failed.'),
							true
						);
					} else {
						shared.notify(_('Endpoint list updated.'));
					}
				})
				.catch(function () {
					shared.notify(_('Downloading the endpoint subscription failed.'), true);
				})
				.finally(function () {
					refreshButton.disabled = false;
					return load();
				});
		});

		ui.showModal(_('Endpoint subscription'), [
			E('div', { class: 'usque-app usque-modal', 'data-theme': shared.hostTheme() }, [
				E(
					'p',
					{},
					_(
						'Pick an endpoint from the subscription list. The selected address and port replace the manual endpoint settings and restart the service if it is running.'
					)
				),
				listNode,
				E('div', { class: 'usque-modal-actions' }, [
					refreshButton,
					E('button', { class: 'usque-button', click: ui.hideModal }, _('Close'))
				])
			])
		]);
		return load();
	},

	useEndpoint: function (index) {
		var self = this;
		return fs.exec('/usr/share/usque/subscription.sh', ['use', String(index)]).then(function (result) {
			var out = result && result.stdout ? result.stdout.trim() : '';
			if (!result || result.code !== 0 || out !== 'ok') {
				shared.notify(
					out === 'missing'
						? _('Refresh the endpoint list first.')
						: _('The endpoint could not be applied.'),
					true
				);
				return;
			}
			ui.hideModal();
			return self.runAction(self.subscriptionButton, function () {
				self.invalidateProbe();
				shared.notify(_('Endpoint saved.'));
				if (self.state.running)
					return shared.init('restart').then(function () {
						return shared.waitForService(true);
					});
			});
		});
	},

	publicHelpers: function () {
		var self = this;
		var listNode = E('div', { class: 'usque-endpoint-list' }, [
			E('p', { class: 'usque-hint' }, _('Loading helper list…'))
		]);
		var refreshButton = E('button', { class: 'usque-button' }, _('Refresh list'));

		function renderList(data) {
			listNode.textContent = '';
			var entries = data.entries || [];
			if (!entries.length) {
				listNode.appendChild(
					E(
						'p',
						{ class: 'usque-hint' },
						_('No cached public helpers. Press “Refresh list” to download.')
					)
				);
				return;
			}
			entries.forEach(function (ep) {
				listNode.appendChild(
					E('div', { class: 'usque-endpoint-row' }, [
						E('div', { class: 'usque-endpoint-info' }, [
							E('span', { class: 'usque-endpoint-addr' }, ep.cc + ' · ' + ep.ip + ':' + ep.port),
							E('span', { class: 'usque-endpoint-note' }, _('Ping') + ' ' + ep.ping + ' ms')
						])
					])
				);
			});
		}

		function load() {
			return fs
				.exec('/usr/share/usque/vpngate.sh', ['list'])
				.then(shared.readJSON)
				.then(renderList)
				.catch(function () {
					listNode.textContent = '';
					listNode.appendChild(E('p', { class: 'usque-hint' }, _('Could not read the helper list.')));
				});
		}

		refreshButton.addEventListener('click', function (ev) {
			ev.preventDefault();
			if (refreshButton.disabled) return;
			refreshButton.disabled = true;
			listNode.textContent = '';
			listNode.appendChild(E('p', { class: 'usque-hint' }, _('Refreshing the public helper list…')));
			return fs
				.exec('/usr/share/usque/vpngate.sh', ['refresh'])
				.then(function (result) {
					var out = result && result.stdout ? result.stdout.trim() : '';
					if (!result || result.code !== 0 || out !== 'ok') {
						shared.notify(
							out === 'empty'
								? _('No usable public helpers in the list; try another country code.')
								: _('Refreshing the public helper list failed.'),
							true
						);
					} else {
						shared.notify(_('Public helper list updated.'));
					}
				})
				.catch(function () {
					shared.notify(_('Refreshing the public helper list failed.'), true);
				})
				.finally(function () {
					refreshButton.disabled = false;
					return load();
				});
		});

		ui.showModal(_('Public helpers'), [
			E('div', { class: 'usque-app usque-modal', 'data-theme': shared.hostTheme() }, [
				E(
					'p',
					{},
					_(
						'Set the target country on the settings page (helper exit region) and restart the service to use the fastest cached node for it. This list is only for refreshing and checking.'
					)
				),
				listNode,
				E('div', { class: 'usque-modal-actions' }, [
					refreshButton,
					E('button', { class: 'usque-button', click: ui.hideModal }, _('Close'))
				])
			])
		]);
		return load();
	},

	render: function (state) {
		var self = this;
		self.state = state;
		self.busy = false;

		self.registerButton = E(
			'button',
			{
				class: 'usque-button usque-button-link',
				click: function () {
					self.register();
				}
			},
			_('Register account')
		);
		self.enrollButton = E(
			'button',
			{
				class: 'usque-button usque-button-link',
				click: function () {
					return self.enroll();
				}
			},
			_('Refresh account')
		);
		self.licenseButton = E(
			'button',
			{
				class: 'usque-button usque-button-link',
				click: function () {
					self.license();
				}
			},
			_('WARP+ license')
		);
		self.subscriptionButton = E(
			'button',
			{
				class: 'usque-button usque-button-link',
				click: function () {
					self.subscription();
				}
			},
			_('Endpoint subscription')
		);
		self.helperButton = E(
			'button',
			{
				class: 'usque-button usque-button-link',
				click: function () {
					self.publicHelpers();
				}
			},
			_('Public helpers')
		);
		self.restartButton = E(
			'button',
			{
				class: 'usque-button',
				click: function () {
					return self.runAction(this, function () {
						self.invalidateProbe();
						return shared.init('restart').then(function () {
							return shared.waitForService(true);
						});
					});
				}
			},
			_('Restart')
		);
		self.powerButton = E(
			'button',
			{
				class: 'usque-button',
				click: function () {
					var button = this;
					if (!self.state.running)
						return self.runAction(button, function () {
							return shared.init('start').then(function () {
								return shared.waitForService(true);
							});
						});
					ui.showModal(_('Stop Usque?'), [
						E('div', { class: 'usque-app usque-modal', 'data-theme': shared.hostTheme() }, [
							E(
								'p',
								{},
								_(
									'Stopping removes Usque routing and restores the original IPv4 route. The boot setting is unchanged.'
								)
							),
							E('div', { class: 'usque-modal-actions' }, [
								E('button', { class: 'usque-button', click: ui.hideModal }, _('Cancel')),
								E(
									'button',
									{
										class: 'usque-button usque-button-danger',
										click: function () {
											ui.hideModal();
											return self.runAction(button, function () {
												self.invalidateProbe();
												return shared.init('stop');
											});
										}
									},
									_('Stop service')
								)
							])
						])
					]);
				}
			},
			_('Start service')
		);
		function probeRow(id, label) {
			return E('div', { class: 'usque-probe-row', 'data-id': id, 'data-state': 'idle' }, [
				E('span', { class: 'usque-probe-icon', 'data-id': id, 'aria-hidden': 'true' }),
				E('span', { class: 'usque-probe-name' }, label),
				E('span', { class: 'usque-probe-ms' }, '—'),
				E('span', { class: 'usque-bars', 'title': '', 'aria-label': '' }, [
					E('i', {}),
					E('i', {}),
					E('i', {}),
					E('i', {})
				])
			]);
		}

		self.probeRows = {
			warp: probeRow('warp', _('Cloudflare WARP')),
			youtube: probeRow('youtube', 'YouTube'),
			domestic: probeRow('domestic', _('ByteDance (direct)'))
		};
		self.probeNote = E(
			'p',
			{ class: 'usque-hint usque-probe-note', role: 'status', 'aria-live': 'polite' },
			_('Run the test to check all three paths separately.')
		);
		self.probePanel = E('div', { class: 'usque-probe' }, [
			self.probeRows.warp,
			self.probeRows.youtube,
			self.probeRows.domestic
		]);
		self.testButton = E(
			'button',
			{
				class: 'usque-button usque-button-primary',
				click: function () {
					return self.runProbe(this);
				}
			},
			_('Test connection')
		);
		self.statusNode = E('section', { class: 'usque-status', 'aria-live': 'polite' }, [
			E('div', { class: 'usque-status-main' }, [
				E('span', { class: 'usque-dot', 'aria-hidden': 'true' }),
				E('div', {}, [E('h3', { 'data-status': 'title' }), E('p', { 'data-status': 'detail' })])
			]),
			E('dl', { class: 'usque-facts' }, [
				E('div', {}, [E('dt', {}, _('Account')), E('dd', { 'data-status': 'account' })]),
				E('div', {}, [E('dt', {}, _('Traffic scope')), E('dd', { 'data-status': 'scope' })]),
				E('div', {}, [E('dt', {}, _('Transport')), E('dd', { 'data-status': 'transport' })]),
				E('div', {}, [E('dt', {}, _('Endpoint')), E('dd', { 'data-status': 'endpoint' }, '-')]),
				E('div', {}, [E('dt', {}, _('Exit IP')), E('dd', { 'data-status': 'exit' }, '-')]),
				E('div', {}, [E('dt', {}, _('Core version')), E('dd', { 'data-status': 'version' })])
			]),
			E('div', { class: 'usque-actions' }, [
				self.powerButton,
				self.restartButton,
				self.registerButton,
				self.enrollButton,
				self.licenseButton,
				self.subscriptionButton,
				self.helperButton
			])
		]);

		var body = E('div', { class: 'usque-grid' }, [
			self.statusNode,
			E('section', { class: 'usque-card' }, [
				self.probePanel,
				E('div', { class: 'usque-probe-foot' }, [self.probeNote, self.testButton])
			])
		]);

		var root = shared.page(self.state.ui_version, body);
		self.drawStatus();
		shared.poll.add(function () {
			return self.refresh();
		}, 5);
		// 连通性检测只在用户点击“测试连接”按钮时执行，打开或刷新页面不发起测试
		return root;
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
