// GadgetService over the Hermes client (stage 2): a scripted fake gateway
// drives enroll -> pairing code -> approval -> chat round-trip, and the
// service's app-facing surface (ConnectionState, ChatEvent translation,
// sendChat, action dispatch) is asserted.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_companion/src/gadget/chat_events.dart';
import 'package:hermes_companion/src/gadget/hermes/hermes.dart';
import 'package:hermes_companion/src/gadget/service.dart';

class FakeGateway {
  HttpServer? _server;
  int get port => _server!.port;
  final connections = <FakeConnection>[];

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((request) async {
      if (request.uri.path != '/gadget') {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: (_) => hermesGadgetSubprotocol,
      );
      connections.add(FakeConnection(socket));
    });
  }

  Future<FakeConnection> connectionAt(int index) async {
    while (connections.length <= index) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return connections[index];
  }

  Future<void> stop() async {
    for (final c in connections) {
      await c.socket.close();
    }
    await _server?.close(force: true);
  }
}

class FakeConnection {
  FakeConnection(this.socket) {
    socket.listen((dynamic data) {
      if (data is String) {
        final decoded = jsonDecode(data) as Map<String, dynamic>;
        final map = decoded.cast<String, Object?>();
        received.add(map);
        for (final w in List.of(_waiters)) {
          if (w.type == map['type'] && !w.completer.isCompleted) {
            w.completer.complete(map);
            _waiters.remove(w);
          }
        }
      }
    });
  }

  final WebSocket socket;
  final received = <Map<String, Object?>>[];
  final _waiters =
      <({String type, Completer<Map<String, Object?>> completer})>[];

  Future<Map<String, Object?>> waitFor(String type) {
    for (final m in received) {
      if (m['type'] == type) return Future.value(m);
    }
    final c = Completer<Map<String, Object?>>();
    _waiters.add((type: type, completer: c));
    return c.future;
  }

  void send(Map<String, Object?> message) => socket.add(jsonEncode(message));
}

void main() {
  late FakeGateway gateway;
  late GadgetService service;
  final ranCommands = <String>[];

  setUp(() async {
    gateway = FakeGateway();
    await gateway.start();
    ranCommands.clear();
    service = GadgetService(
      commands: const {},
      runCommand: (command, params, _) async {
        ranCommands.add(command);
        return {'ok': true, 'echo': command};
      },
      version: '0.1.0',
      client: HermesGadgetClient(
        deviceName: 'Service Test Gadget',
        host: '127.0.0.1',
        port: gateway.port,
        credentialStore: MemoryHermesCredentialStore(),
        initialBackoff: const Duration(milliseconds: 50),
        maxBackoff: const Duration(milliseconds: 100),
      ),
    );
  });

  tearDown(() async {
    await service.dispose();
    await gateway.stop();
  });

  test('enroll, pair, chat round-trip and action dispatch', () async {
    final chatEvents = <ChatEvent>[];
    final chatSub = service.onChatEvent.listen(chatEvents.add);
    final pairingCodes = <String?>[];
    final pairingSub = service.onPairing.listen(
      (p) => pairingCodes.add(p?.code),
    );

    await service.start();
    expect(
      service.sendChat('too early'),
      completion({'ok': false, 'error': 'not connected to Hermes'}),
    );

    final conn = await gateway.connectionAt(0);
    await conn.waitFor('hello');
    conn.send({'type': 'challenge', 'nonce': 'n1', 'enrolled': false});
    await conn.waitFor('auth');
    conn.send({
      'type': 'welcome',
      'session': 'sess-1',
      'paired': false,
      'heartbeat_s': 20,
      'server': 'hermes',
      'proto': 1,
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(service.connectionState, ConnectionState.unpaired);
    expect(service.isRegistered, isFalse);

    conn.send({
      'type': 'pairing',
      'code': 'WXYZ9876',
      'command': 'hermes pairing approve gadget WXYZ9876',
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(service.currentPairing?.code, 'WXYZ9876');
    expect(pairingCodes, contains('WXYZ9876'));
    expect(service.statusDetail, contains('WXYZ9876'));

    conn.send({'type': 'paired'});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(service.connectionState, ConnectionState.connected);
    expect(service.isRegistered, isTrue);
    expect(service.paired, isTrue);
    expect(service.deviceId, startsWith('hg-'));
    expect(service.gatewayAddress, '127.0.0.1:${gateway.port}');

    final sent = await service.sendChat('hello hermes');
    expect(sent['ok'], isTrue);
    final text = await conn.waitFor('text');
    expect(text['text'], 'hello hermes');

    conn.send({'type': 'turn.start', 'turn': 'turn-1'});
    conn.send({'type': 'reply.delta', 'turn': 'turn-1', 'text': 'hel'});
    conn.send({'type': 'reply', 'turn': 'turn-1', 'text': 'hello'});
    conn.send({'type': 'turn.end', 'turn': 'turn-1', 'outcome': 'success'});
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final names = chatEvents.map((e) => e.event).toList();
    expect(
      names,
      containsAllInOrder([
        'delta.message_start',
        'delta.text_replace',
        'delta.text_replace',
        'delta.message_done',
      ]),
    );
    // Deltas and the final reply are snapshots: the last replace before
    // the finish carries the whole final text.
    final replaced = chatEvents.lastWhere(
      (e) => e.event == 'delta.text_replace',
    );
    expect(replaced.payload['text'], 'hello');

    // Gateway-requested device action runs through RunCommand and is
    // answered with an action result.
    conn.send({
      'type': 'action',
      'id': 'a1',
      'name': 'device.health',
      'args': <String, Object?>{},
    });
    final result = await conn.waitFor('action.result');
    expect(ranCommands, ['device.health']);
    expect(result['ok'], isTrue);
    expect(service.invokesSeen, 1);
    expect(service.resultsSent, 1);
    expect(service.lastCommand, 'device.health');

    await chatSub.cancel();
    await pairingSub.cancel();
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('unpair forgets the credential and reports unpaired', () async {
    await service.start();
    final conn = await gateway.connectionAt(0);
    await conn.waitFor('hello');
    conn.send({'type': 'challenge', 'nonce': 'n1', 'enrolled': false});
    await conn.waitFor('auth');
    conn.send({
      'type': 'welcome',
      'session': 'sess-1',
      'paired': true,
      'heartbeat_s': 20,
      'server': 'hermes',
      'proto': 1,
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(service.connectionState, ConnectionState.connected);

    await service.unpair();
    expect(service.connectionState, ConnectionState.unpaired);
    expect(service.paired, isFalse);
  }, timeout: const Timeout(Duration(seconds: 20)));
}
