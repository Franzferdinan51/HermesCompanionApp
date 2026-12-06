// Pairing wizard (Hermes flow, stage 2): enter the Hermes gateway
// host/port, connect, show the pairing code the gateway issues big, wait
// for approval on the Hermes host (`hermes gadget pair` / approve the
// code), then show the paired state. No BLE, no Hermes account, no SDK
// token.

import 'dart:async';

import 'package:flutter/material.dart' hide ConnectionState;

import '../src/gadget/service.dart';
import 'hermes_theme.dart';
import 'scope.dart';

/// Wizard step derived from the Hermes connection state.
/// Pure so the mapping is unit-testable: 0 enter gateway, 1 connecting,
/// 2 show code / waiting for approval, 3 paired.
int pairingStepIndex(HermesConnectionState state, {required bool paired}) {
  if (paired || state == HermesConnectionState.connected) return 3;
  return switch (state) {
    HermesConnectionState.pairing => 2,
    HermesConnectionState.connecting => 1,
    HermesConnectionState.handshaking => 1,
    HermesConnectionState.disconnected => 0,
    HermesConnectionState.connected => 3,
  };
}

class PairingScreen extends StatefulWidget {
  const PairingScreen({super.key});

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen> {
  StreamSubscription<ConnectionState>? _stateSub;
  StreamSubscription<HermesPairingMessage?>? _pairingSub;
  late final TextEditingController _hostController;
  late final TextEditingController _portController;
  bool _busy = false;
  bool _armed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    if (!_armed) {
      _armed = true;
      _hostController = TextEditingController(
        text: scope.settings.loadGatewayHost() ?? scope.service.gatewayHost,
      );
      _portController = TextEditingController(
        text: '${scope.settings.loadGatewayPort() ?? scope.service.gatewayPort}',
      );
    }
    _stateSub?.cancel();
    _pairingSub?.cancel();
    _stateSub = scope.service.onStateChanged.listen((_) {
      if (mounted) setState(() {});
    });
    _pairingSub = scope.service.onPairing.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _pairingSub?.cancel();
    if (_armed) {
      _hostController.dispose();
      _portController.dispose();
    }
    super.dispose();
  }

  Future<void> _connect() async {
    final scope = AppScope.of(context);
    final host = _hostController.text.trim();
    final port = int.tryParse(_portController.text.trim()) ?? 0;
    if (host.isEmpty || port <= 0 || port > 65535) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid gateway host and port.')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await scope.settings.saveGateway(host, port);
      await scope.service.setGateway(host, port);
      scope.service.wake();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final service = scope.service;
    final theme = Theme.of(context);
    final pairing = service.currentPairing;
    final paired = service.paired && service.isRegistered;
    final step = pairingStepIndex(service.hermesState, paired: paired);
    return HermesPage(
      appBar: AppBar(title: const Text('Pair with Hermes')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          HermesBubble(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Hermes gateway', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                TextField(
                  controller: _hostController,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Gateway host',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.dns_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _portController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Gateway port',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.numbers_outlined),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _busy ? null : _connect,
                  icon: const Icon(Icons.link),
                  label: Text(_busy ? 'Connecting…' : 'Connect'),
                ),
                const SizedBox(height: 8),
                Text(
                  'Default gateway: 100.68.208.113:8765',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (paired)
            _PairedCard(deviceName: service.deviceName, deviceId: service.deviceId)
          else if (pairing != null) ...[
            HermesBubble(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Text(
                    'Pairing code',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    pairing.code,
                    style: theme.textTheme.displayMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: 4,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Approve this code in Hermes on the gateway host, '
                    'then this screen updates on its own.',
                    textAlign: TextAlign.center,
                  ),
                  if (pairing.command.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    SelectableText(
                      pairing.command,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ] else
            HermesBubble(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  if (step == 1) ...[
                    const CircularProgressIndicator(),
                    const SizedBox(width: 16),
                  ] else
                    Icon(Icons.hourglass_empty,
                        color: theme.colorScheme.outline),
                  if (step != 1) const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      step == 1
                          ? 'Connecting to the gateway…'
                          : service.statusDetail.isNotEmpty
                          ? service.statusDetail
                          : 'Waiting for a pairing code… approve it in Hermes when it appears.',
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          HermesBubble(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('How pairing works', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                const _Step('Enter the gateway host and port, then Connect.'),
                const _Step('This phone enrolls with a device key it generates and keeps.'),
                const _Step('Hermes shows a pairing code here — approve it on the gateway host.'),
                const _Step('Once approved, the companion connects and chats with Hermes.'),
                if (service.deviceId != null) ...[
                  const SizedBox(height: 8),
                  SelectableText(
                    'Device: ${service.deviceName} (${service.deviceId})',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PairedCard extends StatelessWidget {
  const _PairedCard({required this.deviceName, this.deviceId});

  final String deviceName;
  final String? deviceId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return HermesBubble(
      padding: const EdgeInsets.all(20),
      color: theme.colorScheme.primaryContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle, size: 32, color: theme.colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text('Paired!', style: theme.textTheme.headlineSmall),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            deviceId == null
                ? 'This phone is paired with Hermes as $deviceName.'
                : 'This phone is paired with Hermes as $deviceName ($deviceId).',
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Show my companion'),
          ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('•  ', style: Theme.of(context).textTheme.bodyMedium),
          Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
        ],
      ),
    );
  }
}
