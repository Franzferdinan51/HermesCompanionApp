import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_companion/src/gadget/hermes/hermes.dart';

/// A scripted in-process fake of the Hermes gadget gateway: real HTTP
/// upgrade + WebSocket on loopback, speaking just enough of hub.py's
/// handshake to drive the client through enrollment, pairing, chat and a
/// reconnect with HMAC auth.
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
  late MemoryHermesCredentialStore store;
  late HermesGadgetClient client;

  setUp(() async {
    gateway = FakeGateway();
    await gateway.start();
    store = MemoryHermesCredentialStore();
    client = HermesGadgetClient(
      deviceName: 'Stage1 Test Gadget',
      host: '127.0.0.1',
      port: gateway.port,
      credentialStore: store,
      initialBackoff: const Duration(milliseconds: 50),
      maxBackoff: const Duration(milliseconds: 100),
    );
  });

  tearDown(() async {
    await client.dispose();
    await gateway.stop();
  });

  test('enroll, pair, chat round-trip, then reconnect with HMAC auth', () async {
    final states = <HermesConnectionState>[];
    final stateSub = client.states.listen(states.add);
    final pairingCodes = <String?>[];
    final pairingSub = client.pairing.listen((p) => pairingCodes.add(p?.code));
    final chat = <HermesChatEvent>[];
    final chatSub = client.chatEvents.listen(chat.add);

    await client.start();

    // -- connection 1: enrollment -------------------------------------------
    final conn1 = await gateway.connectionAt(0);
    final hello = await conn1.waitFor('hello');
    expect(hello['proto'], 1);
    expect(hello['name'], 'Stage1 Test Gadget');
    final deviceId = hello['device_id'] as String;
    expect(deviceId, startsWith('hg-'));
    expect(client.deviceId, deviceId);

    conn1.send({'type': 'challenge', 'nonce': 'nonce-1', 'enrolled': false});
    final auth1 = await conn1.waitFor('auth');
    final keyB64 = auth1['key'] as String;
    expect(keyB64, isNotNull);
    // The enrolled key must derive the claimed device id, exactly as the
    // gateway checks it, and it must be what the store persisted.
    expect(deviceIdForKey(base64Decode(keyB64)), deviceId);
    expect(await store.readDeviceKey(), keyB64);
    final key = base64Decode(keyB64);

    conn1.send({
      'type': 'welcome',
      'session': 'sess-1',
      'paired': false,
      'heartbeat_s': 20,
      'server': 'hermes',
      'proto': 1,
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(client.state, HermesConnectionState.pairing);
    expect(client.sessionId, 'sess-1');
    expect(client.paired, isFalse);

    // Heartbeat: a server ping is answered with a pong carrying its ts.
    conn1.send({'type': 'ping', 'ts': 42});
    final pong = await conn1.waitFor('pong');
    expect(pong['ts'], 42);

    // -- pairing -------------------------------------------------------------
    conn1.send({
      'type': 'pairing',
      'code': 'ABCD2345',
      'command': 'hermes pairing approve gadget ABCD2345',
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(client.currentPairing?.code, 'ABCD2345');
    expect(pairingCodes, contains('ABCD2345'));

    conn1.send({'type': 'paired'});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(client.state, HermesConnectionState.connected);
    expect(client.paired, isTrue);
    expect(client.currentPairing, isNull);

    // -- chat round-trip -------------------------------------------------------
    final textId = client.sendText('hello hermes');
    final text = await conn1.waitFor('text');
    expect(text['id'], textId);
    expect(text['text'], 'hello hermes');

    conn1.send({'type': 'turn.start', 'turn': 'turn-1'});
    conn1.send({'type': 'reply.delta', 'turn': 'turn-1', 'text': 'hel'});
    conn1.send({'type': 'reply.delta', 'turn': 'turn-1', 'text': 'lo'});
    conn1.send({'type': 'reply', 'turn': 'turn-1', 'text': 'hello'});
    conn1.send({'type': 'turn.end', 'turn': 'turn-1', 'outcome': 'success'});
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final deltas = chat.whereType<HermesReplyDelta>().map((d) => d.text);
    expect(deltas.join(), 'hello');
    expect(chat.whereType<HermesTurnStarted>().single.turn, 'turn-1');
    expect(chat.whereType<HermesReply>().single.text, 'hello');
    expect(chat.whereType<HermesTurnEnded>().single.outcome, 'success');

    // -- drop the socket: the client reconnects and proves the key by HMAC ----
    await conn1.socket.close();
    final conn2 = await gateway.connectionAt(1);
    final hello2 = await conn2.waitFor('hello');
    expect(hello2['device_id'], deviceId);

    conn2.send({'type': 'challenge', 'nonce': 'nonce-2', 'enrolled': true});
    final auth2 = await conn2.waitFor('auth');
    expect(auth2.containsKey('key'), isFalse);
    expect(
      auth2['mac'],
      authMacForChallenge(key: key, deviceId: deviceId, nonce: 'nonce-2'),
    );

    conn2.send({
      'type': 'welcome',
      'session': 'sess-2',
      'paired': true,
      'heartbeat_s': 20,
      'server': 'hermes',
      'proto': 1,
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(client.state, HermesConnectionState.connected);
    expect(client.sessionId, 'sess-2');

    expect(states, contains(HermesConnectionState.pairing));
    expect(
      states.where((s) => s == HermesConnectionState.connected).length,
      greaterThanOrEqualTo(2),
    );

    await stateSub.cancel();
    await pairingSub.cancel();
    await chatSub.cancel();
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('identity persists across client instances via the store', () async {
    await client.start();
    final conn = await gateway.connectionAt(0);
    final hello = await conn.waitFor('hello');
    conn.send({'type': 'challenge', 'nonce': 'n', 'enrolled': false});
    await conn.waitFor('auth');
    await client.stop();

    final second = HermesGadgetClient(
      deviceName: 'Stage1 Test Gadget',
      host: '127.0.0.1',
      port: gateway.port,
      credentialStore: store,
      initialBackoff: const Duration(milliseconds: 50),
      maxBackoff: const Duration(milliseconds: 100),
    );
    addTearDown(second.dispose);
    await second.start();
    expect(second.deviceId, hello['device_id']);
  }, timeout: const Timeout(Duration(seconds: 20)));
}
