// Stage 3 gadget features over a scripted fake gateway: hello
// advertisement (actions + caps), approval prompts, choice questions,
// buddy.* action aliases, camera.capture result shape, spoken-reply
// audio assembly, profile face assembly, and the voice-note uplink.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_companion/src/gadget/commands.dart';
import 'package:hermes_companion/src/gadget/hermes/hermes.dart';
import 'package:hermes_companion/src/gadget/hermes_actions.dart';
import 'package:hermes_companion/src/gadget/hermes_media.dart';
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
      } else if (data is List<int>) {
        binary.add(Uint8List.fromList(data));
      }
    });
  }

  final WebSocket socket;
  final received = <Map<String, Object?>>[];
  final binary = <Uint8List>[];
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

void main() {
  group('hermesActionCatalogue', () {
    test('converts command specs to JSON-schema actions', () {
      final actions = hermesActionCatalogue(
        companionCommandSpecs(screenWidth: 1080, screenHeight: 2400),
      );
      final byName = {for (final a in actions) a['name'] as String: a};
      for (final name in [
        'phone.vibrate',
        'phone.notify',
        'device.health',
        'vision.capture',
        'camera.capture',
      ]) {
        expect(byName.keys, contains(name), reason: name);
      }
      final notify = byName['phone.notify']!;
      final params = notify['params'] as Map<String, Object?>;
      expect(params['type'], 'object');
      expect(params['required'], contains('title'));
      // The on-device agent loop is gone from the catalogue.
      expect(byName.keys, isNot(contains('local_ai.run_task')));
    });
  });

  group('hermes media helpers', () {
    test('rgb565 -> png keeps dimensions and expands colours', () {
      // 2x1: pure red, pure green in RGB565.
      final png = rgb565ToPng(
        Uint8List.fromList([0x00, 0xF8, 0xE0, 0x07]),
        2,
        1,
      )!;
      expect(png.sublist(0, 8), [
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
      ]);
      final view = ByteData.sublistView(png);
      expect(view.getUint32(16), 2); // IHDR width
      expect(view.getUint32(20), 1); // IHDR height
      expect(rgb565ToPng(Uint8List(4), 2, 2), isNull);
    });

    test('wav wrap/unwrap round-trips PCM and rate', () {
      final pcm = Uint8List.fromList(List.generate(320, (i) => i % 251));
      final wav = wavBytesForPcm(pcm, 16000);
      final back = pcmFromWav(wav)!;
      expect(back.rate, 16000);
      expect(back.pcm, pcm);
      expect(pcmFromWav(Uint8List.fromList([1, 2, 3])), isNull);
    });
  });

  group('GadgetService stage 3', () {
    late FakeGateway gateway;
    late GadgetService service;
    final ranCommands = <(String, Map<String, Object?>)>[];
    final approvalAsks = <String>[];
    final approvalCloses = <String>[];
    bool approvalAnswer = true;
    Completer<bool>? p3Gate;

    setUp(() async {
      gateway = FakeGateway();
      await gateway.start();
      ranCommands.clear();
      approvalAsks.clear();
      approvalCloses.clear();
      approvalAnswer = true;
      p3Gate = Completer<bool>();
      service = GadgetService(
        commands: companionCommandSpecs(screenWidth: 1080, screenHeight: 2400),
        runCommand: (command, params, _) async {
          ranCommands.add((command, params));
          if (command == 'camera.capture') {
            return {
              'ok': true,
              'payload': {
                'format': 'rgb565le',
                'width': 2,
                'height': 1,
                'image_b64': 'AAAA',
              },
            };
          }
          if (command == 'device.health') {
            return {
              'ok': true,
              'payload': {'battery_level': 87, 'charging': false},
            };
          }
          return {
            'ok': true,
            'payload': {'echo': command},
          };
        },
        version: '0.1.0',
        askApproval:
            ({
              required promptId,
              required title,
              required text,
              required timeout,
            }) async {
              approvalAsks.add(promptId);
              if (promptId == 'p3') return p3Gate!.future;
              return approvalAnswer;
            },
        closeApproval: approvalCloses.add,
        client: HermesGadgetClient(
          deviceName: 'Stage 3 Test Gadget',
          host: '127.0.0.1',
          port: gateway.port,
          caps: hermesGadgetCaps,
          actions: hermesActionCatalogue(
            companionCommandSpecs(screenWidth: 1080, screenHeight: 2400),
          ),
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

    Future<FakeConnection> pairedConnection() async {
      await service.start();
      final conn = await gateway.connectionAt(0);
      final hello = await conn.waitFor('hello');
      expect(hello, isNotNull);
      conn.send({'type': 'challenge', 'nonce': 'n1', 'enrolled': false});
      await conn.waitFor('auth');
      conn.send({
        'type': 'welcome',
        'session': 'sess-1',
        'paired': true,
        'heartbeat_s': 20,
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(service.isRegistered, isTrue);
      return conn;
    }

    test('hello advertises the action catalogue and caps', () async {
      await service.start();
      final conn = await gateway.connectionAt(0);
      final hello = await conn.waitFor('hello');
      final actions = (hello['actions'] as List).cast<Map<String, dynamic>>();
      final names = actions.map((a) => a['name']).toList();
      expect(
        names,
        containsAll([
          'phone.vibrate',
          'phone.notify',
          'device.health',
          'vision.capture',
          'camera.capture',
        ]),
      );
      final caps = hello['caps'] as Map<String, dynamic>;
      expect(caps['mic'], isNotNull);
      expect(caps['speaker'], isNotNull);
      expect((caps['choice'] as Map)['options'], 4);
      expect((caps['faces'] as Map)['v'], 2);
      expect((caps['card'] as Map)['v'], 1);
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('approval prompt answers yes/no; close withdraws silently', () async {
      final conn = await pairedConnection();
      conn.send({
        'type': 'prompt',
        'id': 'p1',
        'title': 'Run command?',
        'text': 'ls /tmp',
        'ttl_s': 30,
      });
      final reply = await conn.waitFor('prompt.reply');
      expect(reply['id'], 'p1');
      expect(reply['answer'], 'yes');
      expect(approvalAsks, ['p1']);

      approvalAnswer = false;
      conn.send({
        'type': 'prompt',
        'id': 'p2',
        'title': 'Delete?',
        'text': 'rm it',
      });
      // p2's reply is the second prompt.reply frame.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final replies = conn.received
          .where((m) => m['type'] == 'prompt.reply')
          .toList();
      expect(replies.length, 2);
      expect(replies[1]['answer'], 'no');

      // A prompt closed by the gateway is withdrawn: the close hook
      // fires and no prompt.reply is sent for it.
      conn.send({'type': 'prompt', 'id': 'p3', 'title': 'T', 'text': 'x'});
      conn.send({'type': 'prompt.close', 'id': 'p3'});
      await Future<void>.delayed(const Duration(milliseconds: 30));
      p3Gate!.complete(true);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(approvalCloses, ['p3']);
      final after = conn.received
          .where((m) => m['type'] == 'prompt.reply')
          .toList();
      expect(after.length, 2, reason: 'withdrawn prompt must not be answered');
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('choice questions surface and answers return', () async {
      final conn = await pairedConnection();
      final choices = <HermesChoiceMessage>[];
      final sub = service.onChoice.listen(choices.add);
      conn.send({
        'type': 'choice',
        'id': 'c1',
        'title': 'Pick one',
        'options': ['red', 'green'],
        'ttl_s': 60,
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(choices.single.id, 'c1');
      expect(choices.single.options, ['red', 'green']);
      service.replyChoice('c1', 1);
      final reply = await conn.waitFor('choice.reply');
      expect(reply['index'], 1);
      await sub.cancel();
    }, timeout: const Timeout(Duration(seconds: 20)));

    test(
      'buddy.* aliases route to phone commands; payload is unwrapped',
      () async {
        final conn = await pairedConnection();
        conn.send({
          'type': 'action',
          'id': 'a1',
          'name': 'buddy.vibrate',
          'args': <String, Object?>{},
        });
        final r1 = await conn.waitFor('action.result');
        expect(ranCommands.map((c) => c.$1), contains('phone.vibrate'));
        expect(r1['ok'], isTrue);
        expect((r1['result'] as Map)['echo'], 'phone.vibrate');

        conn.send({
          'type': 'action',
          'id': 'a2',
          'name': 'buddy.notify',
          'args': {'title': 'Hi', 'body': 'there'},
        });
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final notify = ranCommands.firstWhere((c) => c.$1 == 'phone.notify');
        expect(notify.$2['title'], 'Hi');
        expect(notify.$2['text'], 'there');

        conn.send({
          'type': 'action',
          'id': 'a3',
          'name': 'buddy.battery',
          'args': <String, Object?>{},
        });
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final results = conn.received
            .where((m) => m['type'] == 'action.result')
            .toList();
        final battery = results.firstWhere((m) => m['id'] == 'a3');
        expect((battery['result'] as Map)['battery_pct'], 87);
      },
      timeout: const Timeout(Duration(seconds: 20)),
    );

    test(
      'camera.capture result reaches the gateway in gateway shape',
      () async {
        final conn = await pairedConnection();
        conn.send({
          'type': 'action',
          'id': 'a9',
          'name': 'camera.capture',
          'args': {'facing': 'front'},
        });
        final result = await conn.waitFor('action.result');
        expect(result['ok'], isTrue);
        final payload = result['result'] as Map;
        expect(payload['format'], 'rgb565le');
        expect(payload['width'], 2);
        expect(payload['image_b64'], 'AAAA');
      },
      timeout: const Timeout(Duration(seconds: 20)),
    );

    test('spoken reply audio assembles to WAV and flags the turn', () async {
      final conn = await pairedConnection();
      final spoken = <SpokenAudio>[];
      final sub = service.onSpokenAudio.listen(spoken.add);
      final chatEvents = <Map<String, Object?>>[];
      final chatSub = service.onChatEvent.listen(
        (e) => chatEvents.add(e.payload),
      );
      conn.send({
        'type': 'audio.start',
        'stream': 3,
        'rate': 24000,
        'turn': 'turn-9',
      });
      conn.sendBinary(hermesChannelAudio, 3, 0, [1, 0, 2, 0]);
      conn.sendBinary(hermesChannelAudio, 3, 1, [3, 0, 4, 0]);
      conn.send({'type': 'audio.end', 'stream': 3});
      conn.send({'type': 'reply', 'turn': 'turn-9', 'text': 'spoken words'});
      conn.send({'type': 'turn.end', 'turn': 'turn-9', 'outcome': 'success'});
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(spoken.single.rate, 24000);
      expect(spoken.single.turn, 'turn-9');
      final decoded = pcmFromWav(spoken.single.wavBytes)!;
      expect(decoded.pcm, [1, 0, 2, 0, 3, 0, 4, 0]);
      // The reply text lands as a snapshot replace; the finish event
      // for the same turn carries the has_audio flag.
      final replaced = chatEvents.firstWhere(
        (p) => p['text'] == 'spoken words',
        orElse: () => const {},
      );
      expect(replaced['message_id'], 'turn-9');
      final done = chatEvents.firstWhere(
        (p) => p['has_audio'] == true,
        orElse: () => const {},
      );
      expect(done['message_id'], 'turn-9');
      await sub.cancel();
      await chatSub.cancel();
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('profile face stream becomes a PNG face', () async {
      final conn = await pairedConnection();
      final faces = <GatewayFace>[];
      final sub = service.onFaceImage.listen(faces.add);
      conn.send({
        'type': 'face.start',
        'stream': 5,
        'profile': 'default',
        'hash': 'facehash',
        'width': 2,
        'height': 1,
        'format': 'rgb565',
      });
      conn.sendBinary(hermesChannelFace, 5, 0, [0x00, 0xF8, 0xE0, 0x07]);
      conn.send({'type': 'face.end', 'stream': 5});
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(faces.single.profile, 'default');
      expect(faces.single.hash, 'facehash');
      final png = faces.single.pngBytes!;
      expect(png.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      await sub.cancel();
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('voice note uploads as an audio utterance', () async {
      final conn = await pairedConnection();
      final pcm = Uint8List.fromList(List.generate(640, (i) => i % 253));
      expect(service.sendVoiceNote(wavBytesForPcm(pcm, 16000)), isTrue);
      final start = await conn.waitFor('audio.start');
      expect(start['rate'], 16000);
      expect(start['format'], 'pcm16');
      final end = await conn.waitFor('audio.end');
      expect(end['duration_ms'], 20); // 640 bytes / (16000 * 2) s
      final uploaded = BytesBuilder();
      for (final frame in conn.binary) {
        expect(frame[0], hermesChannelAudio);
        uploaded.add(frame.sublist(4));
      }
      expect(uploaded.toBytes(), pcm);
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('display cards carry structured fields', () async {
      final conn = await pairedConnection();
      final cards = <DisplayCard>[];
      final sub = service.onDisplayCard.listen(cards.add);
      conn.send({
        'type': 'display',
        'title': 'Build',
        'body': 'running',
        'items': ['step 1', 'step 2'],
        'progress': 40,
        'id': 'card-1',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(cards.single.items, ['step 1', 'step 2']);
      expect(cards.single.progress, 40);
      expect(cards.single.cardId, 'card-1');
      await sub.cancel();
    }, timeout: const Timeout(Duration(seconds: 20)));
  });
}
