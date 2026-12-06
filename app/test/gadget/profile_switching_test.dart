// Profile switching (gadget protocol): roster parse, hello
// advertisement + restored profile, the profile.select flow and its
// confirmation/refusal, roster pushes, thumbnail streams, and
// last-profile persistence through GadgetService.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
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

  void sendBinary(int channel, int stream, int seq, List<int> payload) {
    final frame = Uint8List(4 + payload.length);
    frame[0] = channel;
    frame[1] = stream;
    frame[2] = seq & 0xFF;
    frame[3] = (seq >> 8) & 0xFF;
    frame.setRange(4, frame.length, payload);
    socket.add(frame);
  }
}

const rosterWire = [
  {'id': 'default', 'name': 'Default'},
  {'id': 'greenhouse', 'name': 'Greenhouse'},
  {'id': 'ops', 'name': 'Ops'},
];

void main() {
  group('roster parsing + builders', () {
    test('parseProfileRoster keeps id/name, falls back, drops junk', () {
      final entries = parseProfileRoster([
        {'id': 'default', 'name': 'Default'},
        {'id': 'greenhouse'},
        {'name': 'no id'},
        'junk',
      ]);
      expect(entries, [
        const HermesProfileEntry(id: 'default', name: 'Default'),
        const HermesProfileEntry(id: 'greenhouse', name: 'greenhouse'),
      ]);
      expect(parseProfileRoster(null), isEmpty);
    });

    test('buildHello carries profile + held thumb hashes', () {
      final hello = buildHello(
        deviceId: 'hg-630dcd2966c43366',
        name: 'Test',
        firmware: '0.2.1',
        profile: 'greenhouse',
        thumbs: const {'greenhouse': 'h1'},
      );
      expect(hello['profile'], 'greenhouse');
      expect(hello['thumbs'], {'greenhouse': 'h1'});
      final bare = buildHello(
        deviceId: 'hg-630dcd2966c43366',
        name: 'Test',
        firmware: '0.2.1',
      );
      expect(bare.containsKey('thumbs'), isFalse);
    });

    test('buildProfileSelect is the gateway route shape', () {
      expect(buildProfileSelect('ops'), {
        'type': 'profile.select',
        'profile': 'ops',
      });
    });

    test('service caps advertise profiles + thumbnails', () {
      expect(hermesGadgetCaps['profiles'], isTrue);
      final faces = hermesGadgetCaps['faces'] as Map;
      expect(faces['thumbs'], 64);
    });
  });

  group('client profile flow', () {
    late FakeGateway gateway;
    late HermesGadgetClient client;

    setUp(() async {
      gateway = FakeGateway();
      await gateway.start();
      client = HermesGadgetClient(
        deviceName: 'Profile Test Gadget',
        host: '127.0.0.1',
        port: gateway.port,
        caps: const {'profiles': true},
        profile: 'greenhouse',
        credentialStore: MemoryHermesCredentialStore(),
        initialBackoff: const Duration(milliseconds: 50),
        maxBackoff: const Duration(milliseconds: 100),
      );
    });

    tearDown(() async {
      await client.dispose();
      await gateway.stop();
    });

    Future<FakeConnection> paired() async {
      await client.start();
      final conn = await gateway.connectionAt(0);
      final hello = await conn.waitFor('hello');
      expect((hello['caps'] as Map)['profiles'], isTrue);
      // The restored last-chosen profile is requested in hello.
      expect(hello['profile'], 'greenhouse');
      conn.send({'type': 'challenge', 'nonce': 'n1', 'enrolled': false});
      await conn.waitFor('auth');
      conn.send({
        'type': 'welcome',
        'session': 'sess-1',
        'paired': true,
        'heartbeat_s': 20,
        'profile': 'greenhouse',
        'profiles': rosterWire,
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return conn;
    }

    test('welcome roster + current profile are tracked', () async {
      await paired();
      expect(client.currentProfile, 'greenhouse');
      expect(client.profileRoster.map((e) => e.id), [
        'default',
        'greenhouse',
        'ops',
      ]);
      expect(client.profileRoster[1].name, 'Greenhouse');
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('profiles push replaces the roster', () async {
      final conn = await paired();
      conn.send({
        'type': 'profiles',
        'profiles': [
          {'id': 'default', 'name': 'Default'},
        ],
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(client.profileRoster.map((e) => e.id), ['default']);
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('select flow: confirmation moves current, refusal does not', () async {
      final conn = await paired();
      client.selectProfile('ops');
      final select = await conn.waitFor('profile.select');
      expect(select['profile'], 'ops');
      conn.send({'type': 'profile', 'profile': 'ops'});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(client.currentProfile, 'ops');

      client.selectProfile('nope');
      await conn.waitFor('profile.select');
      conn.send({'type': 'profile', 'profile': 'ops', 'error': 'unknown'});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(client.currentProfile, 'ops');
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('held thumb hashes ride the next hello', () async {
      final conn = await paired();
      client.recordThumbHash('greenhouse', 'thumbhash1');
      await conn.socket.close();
      final conn2 = await gateway.connectionAt(1);
      final hello2 = await conn2.waitFor('hello');
      expect(hello2['profile'], 'greenhouse');
      expect(hello2['thumbs'], {'greenhouse': 'thumbhash1'});
    }, timeout: const Timeout(Duration(seconds: 20)));
  });

  group('service profile flow', () {
    late FakeGateway gateway;
    late GadgetService service;
    String? persisted;

    setUp(() async {
      gateway = FakeGateway();
      await gateway.start();
      persisted = null;
      service = GadgetService(
        commands: const {},
        runCommand: (command, params, _) async => {'ok': true},
        version: '0.2.1',
        initialProfile: 'default',
        onProfilePersist: (p) => persisted = p,
        client: HermesGadgetClient(
          deviceName: 'Profile Service Gadget',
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

    Future<FakeConnection> paired() async {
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
        'profile': 'default',
        'profiles': rosterWire,
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return conn;
    }

    test('roster, current profile, switch + persistence', () async {
      final conn = await paired();
      expect(service.profiles.map((e) => e.id), [
        'default',
        'greenhouse',
        'ops',
      ]);
      expect(service.currentProfile, 'default');
      expect(service.currentProfileName, 'Default');

      service.selectProfile('greenhouse');
      final select = await conn.waitFor('profile.select');
      expect(select['profile'], 'greenhouse');
      conn.send({'type': 'profile', 'profile': 'greenhouse'});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(service.currentProfile, 'greenhouse');
      expect(service.currentProfileName, 'Greenhouse');
      expect(service.agentName, 'Greenhouse');
      expect(persisted, 'greenhouse');

      // Refused switch: current stays, error is surfaced.
      service.selectProfile('ops');
      await conn.waitFor('profile.select');
      conn.send({'type': 'profile', 'profile': 'greenhouse', 'error': 'busy'});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(service.currentProfile, 'greenhouse');
      expect(service.lastProfileError, 'busy');
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('face.thumb stream lands in profileThumbs, clear removes it', () async {
      final conn = await paired();
      conn.send({
        'type': 'face.thumb.start',
        'stream': 9,
        'profile': 'greenhouse',
        'hash': 'th1',
        'width': 2,
        'height': 2,
        'format': 'rgb565',
      });
      conn.sendBinary(hermesChannelFace, 9, 0, [
        0x00, 0xF8, 0xE0, 0x07, 0x1F, 0x00, 0xFF, 0xFF,
      ]);
      conn.send({'type': 'face.thumb.end', 'stream': 9});
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final thumb = service.profileThumbs['greenhouse'];
      expect(thumb, isNotNull);
      expect(thumb!.hash, 'th1');
      expect(thumb.pngBytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);

      conn.send({'type': 'face.thumb', 'profile': 'greenhouse'});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(service.profileThumbs.containsKey('greenhouse'), isFalse);
    }, timeout: const Timeout(Duration(seconds: 20)));
  });
}
