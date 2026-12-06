// Hermes Gadget Protocol v1 — constants, device identity and auth crypto.
//
// Mirrors the gateway's `protocol.py` (Hermes plugin, READ ONLY reference)
// and the working Kotlin client (HermesDesktopBuddy `Crypto.kt` /
// `GadgetProtocol.kt`). The normative flow:
//
//   device -> hello  {proto:1, device_id, name, board, firmware, caps,
//                     actions, sensors}
//   server -> challenge {nonce, enrolled}
//   device -> auth   {key: <b64 device key>}   (first contact / enrollment)
//          or auth   {mac: <b64 HMAC>}         (known device)
//   server -> welcome {session, paired, heartbeat_s, ...}
//
// The device key is 32 random bytes generated ON the device and persisted
// in secure storage. It crosses the network exactly once, at enrollment;
// `device_id` is derived from it, so the gateway can verify the enrollment
// key matches the claimed id, and later connections prove possession with
// an HMAC instead of sending the key again.
//
// device_id = "hg-" + hex(sha256(key))[0:16]
// mac       = base64(HMAC-SHA256(key, `"hermes-gadget/v1|" + device_id
//                                        + "|" + nonce))

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

/// Wire protocol version the gateway speaks (`protocol.VERSION`).
const int hermesGadgetProtocolVersion = 1;

/// WebSocket subprotocol negotiated on connect.
const String hermesGadgetSubprotocol = 'hermes-gadget.v1';

/// Default gateway endpoint: the Mac Studio on the tailnet. The gateway
/// path is `/gadget` (the hub 404s any other path).
const String hermesGadgetDefaultHost = '100.68.208.113';
const int hermesGadgetDefaultPort = 8765;
const String hermesGadgetPath = '/gadget';

/// Device key length in bytes (`protocol.KEY_BYTES`).
const int hermesDeviceKeyBytes = 32;

/// Binary frame channels (`protocol.CHANNEL_*`).
const int hermesChannelAudio = 0x01;
const int hermesChannelImage = 0x02;
const int hermesChannelFirmware = 0x03;
const int hermesChannelFace = 0x04;

/// Generates a fresh 32-byte device key from a secure random source.
Uint8List generateDeviceKey([Random? random]) {
  final rng = random ?? Random.secure();
  return Uint8List.fromList(
    List<int>.generate(hermesDeviceKeyBytes, (_) => rng.nextInt(256)),
  );
}

/// `device_id` for [key]: `"hg-"` + first 16 hex chars of its SHA-256.
/// Matches `protocol.device_id_for_key` and Kotlin `Crypto.deviceId`.
/// Returns null when [key] is not exactly [hermesDeviceKeyBytes] bytes.
String? deviceIdForKey(List<int> key) {
  if (key.length != hermesDeviceKeyBytes) return null;
  final hex = crypto.sha256.convert(key).toString();
  return 'hg-${hex.substring(0, 16)}';
}

/// The device id regex the gateway enforces on hello (`hg-[0-9a-f]{16}`).
final RegExp hermesDeviceIdPattern = RegExp(r'^hg-[0-9a-f]{16}$');

/// Auth MAC for the challenge handshake: base64 of
/// HMAC-SHA256(key, `"hermes-gadget/v1|<device_id>|<nonce>`).
/// Matches `protocol.auth_mac` and Kotlin `Crypto.authMac`.
String authMacForChallenge({
  required List<int> key,
  required String deviceId,
  required String nonce,
}) {
  final message = utf8.encode('hermes-gadget/v1|$deviceId|$nonce');
  final mac = crypto.Hmac(crypto.sha256, key).convert(message);
  return base64Encode(mac.bytes);
}

/// One decoded binary frame: 4-byte header (u8 channel, u8 stream,
/// u16 little-endian seq) + payload. Mirrors `protocol.BinaryFrame`.
class HermesBinaryFrame {
  const HermesBinaryFrame({
    required this.channel,
    required this.stream,
    required this.seq,
    required this.payload,
  });

  final int channel;
  final int stream;
  final int seq;
  final Uint8List payload;

  /// Encodes header + payload (`protocol.binary`).
  Uint8List encode() {
    final out = Uint8List(4 + payload.length);
    out[0] = channel & 0xFF;
    out[1] = stream & 0xFF;
    out[2] = seq & 0xFF;
    out[3] = (seq >> 8) & 0xFF;
    out.setRange(4, out.length, payload);
    return out;
  }

  /// Decodes a frame, or returns null when [data] is shorter than the
  /// 4-byte header (`protocol.parse_binary` also rejects unknown channels;
  /// the client keeps them so new channels surface instead of vanishing).
  static HermesBinaryFrame? decode(List<int> data) {
    if (data.length < 4) return null;
    return HermesBinaryFrame(
      channel: data[0],
      stream: data[1],
      seq: data[2] | (data[3] << 8),
      payload: Uint8List.fromList(data.sublist(4)),
    );
  }
}
