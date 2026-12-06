import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_companion/src/gadget/hermes/hermes.dart';

void main() {
  // Cross-checked against the gateway's own protocol.py (same inputs run
  // through `device_id_for_key` / `auth_mac` on the Mac).
  final key = Uint8List.fromList(List<int>.generate(32, (i) => i));
  const keyB64 = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=';
  const deviceId = 'hg-630dcd2966c43366';
  const nonce = 'AAECAwQFBgcICQoLDA0ODw==';
  const mac = 'yp65chMXmZs+tiPhy0nKk5cfLSC1k/yeVCSFzcPfDOo=';

  test('device key base64 matches the stored form', () {
    expect(base64Encode(key), keyB64);
    expect(base64Decode(keyB64), key);
  });

  test('device id is hg- plus the first 16 sha256 hex chars', () {
    expect(deviceIdForKey(key), deviceId);
    expect(hermesDeviceIdPattern.hasMatch(deviceId), isTrue);
  });

  test('device id rejects keys that are not 32 bytes', () {
    expect(deviceIdForKey([1, 2, 3]), isNull);
    expect(deviceIdForKey(List<int>.filled(33, 0)), isNull);
  });

  test('generated keys are 32 bytes and yield valid ids', () {
    final generated = generateDeviceKey();
    expect(generated.length, hermesDeviceKeyBytes);
    expect(deviceIdForKey(generated), isNotNull);
  });

  test('auth mac matches the gateway vector', () {
    expect(
      authMacForChallenge(key: key, deviceId: deviceId, nonce: nonce),
      mac,
    );
  });

  test('binary frame round-trips channel/stream/seq/payload', () {
    final frame = HermesBinaryFrame(
      channel: hermesChannelAudio,
      stream: 3,
      seq: 0xBEEF,
      payload: Uint8List.fromList([9, 8, 7]),
    );
    final encoded = frame.encode();
    expect(encoded.sublist(0, 4), [0x01, 0x03, 0xEF, 0xBE]);
    final decoded = HermesBinaryFrame.decode(encoded);
    expect(decoded, isNotNull);
    expect(decoded!.channel, hermesChannelAudio);
    expect(decoded.stream, 3);
    expect(decoded.seq, 0xBEEF);
    expect(decoded.payload, [9, 8, 7]);
  });

  test('binary frame decode rejects short frames', () {
    expect(HermesBinaryFrame.decode([1, 2]), isNull);
    expect(HermesBinaryFrame.decode(const []), isNull);
  });
}
