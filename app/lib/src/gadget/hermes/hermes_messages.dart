// Typed message models for the Hermes Gadget Protocol v1.
//
// Server -> device frames are parsed into the [HermesMessage] hierarchy by
// [parseHermesMessage]; unknown types are kept as [HermesUnknownMessage],
// never dropped (same rule as the Kotlin client's `InMsg.Unknown`).
// Device -> server frames are built by the `build*` functions, which return
// the exact JSON maps the gateway routes on (`hub.py` `_routes`).
//
// Stage 1 parses every message the gateway can send; acting on the
// session/face/card/action/approval messages lands in stage 3.

import 'dart:convert';

/// Base type for every parsed server -> device message.
sealed class HermesMessage {
  const HermesMessage(this.raw);

  /// The decoded JSON frame this message was parsed from.
  final Map<String, Object?> raw;

  /// The wire `type` field.
  String get type => raw['type'] as String? ?? '';
}

/// Handshake challenge: answer with an `auth` frame (key or MAC).
class HermesChallengeMessage extends HermesMessage {
  const HermesChallengeMessage(
    super.raw, {
    required this.nonce,
    required this.enrolled,
  });

  final String nonce;

  /// True when the gateway already holds this device's key: answer with
  /// the HMAC. False: first contact, answer with the key itself.
  final bool enrolled;
}

/// Handshake complete. [paired] false means the device still needs a
/// pairing approval on the Hermes host before the agent will talk to it.
class HermesWelcomeMessage extends HermesMessage {
  const HermesWelcomeMessage(
    super.raw, {
    required this.session,
    required this.paired,
    required this.heartbeatSeconds,
    this.profile,
    this.profiles = const [],
    this.language,
    this.faceHash,
  });

  final String session;
  final bool paired;
  final int heartbeatSeconds;
  final String? profile;
  final List<Map<String, Object?>> profiles;
  final String? language;

  /// Hash of the profile face the gateway kept, when it kept one.
  final String? faceHash;
}

/// A pairing code to show the user; they approve it on the Hermes host
/// (`hermes gadget pair`, or the [command] carried in this frame).
class HermesPairingMessage extends HermesMessage {
  const HermesPairingMessage(
    super.raw, {
    required this.code,
    required this.command,
  });

  final String code;
  final String command;
}

/// Pairing state flipped server-side (approval or revocation), pushed by
/// the gateway's pairing watch without a reconnect.
class HermesPairedMessage extends HermesMessage {
  const HermesPairedMessage(super.raw, {required this.paired, this.reason});

  final bool paired;

  /// Why no pairing code can admit the device, when the gateway says so
  /// (only present on unpaired).
  final String? reason;
}

/// Server heartbeat; the client answers with a `pong` carrying [ts].
class HermesPingMessage extends HermesMessage {
  const HermesPingMessage(super.raw, {required this.ts});

  final int ts;
}

/// A chat turn started on the gateway.
class HermesTurnStartMessage extends HermesMessage {
  const HermesTurnStartMessage(super.raw, {required this.turn});

  final String turn;
}

/// The gateway heard the user (speech transcript of an audio turn).
class HermesTranscriptMessage extends HermesMessage {
  const HermesTranscriptMessage(super.raw, {required this.text});

  final String text;
}

/// Working-state phrase for the current turn ("thinking", tool names...).
class HermesStatusMessage extends HermesMessage {
  const HermesStatusMessage(super.raw, {required this.text});

  final String text;
}

/// One streaming chunk of the agent's reply for [turn].
class HermesReplyDeltaMessage extends HermesMessage {
  const HermesReplyDeltaMessage(
    super.raw, {
    required this.turn,
    required this.text,
  });

  final String turn;
  final String text;
}

/// A complete (or interim) reply message for [turn].
class HermesReplyMessage extends HermesMessage {
  const HermesReplyMessage(
    super.raw, {
    required this.turn,
    required this.text,
    required this.interim,
  });

  final String turn;
  final String text;
  final bool interim;
}

/// The turn finished; [outcome] is e.g. `success` or `cancelled`.
class HermesTurnEndMessage extends HermesMessage {
  const HermesTurnEndMessage(
    super.raw, {
    required this.turn,
    required this.outcome,
  });

  final String turn;
  final String outcome;
}

/// A transient notice to show the user.
class HermesNoticeMessage extends HermesMessage {
  const HermesNoticeMessage(super.raw, {required this.text, this.ttlSeconds});

  final String text;
  final double? ttlSeconds;
}

/// An approval prompt (yes/no question from the agent). Answer with
/// [buildPromptReply]. This is the "approval" message of the SDK.
class HermesPromptMessage extends HermesMessage {
  const HermesPromptMessage(
    super.raw, {
    required this.id,
    required this.title,
    required this.text,
    this.ttlSeconds,
  });

  final String id;
  final String title;
  final String text;
  final double? ttlSeconds;
}

/// The prompt with [id] was withdrawn.
class HermesPromptCloseMessage extends HermesMessage {
  const HermesPromptCloseMessage(super.raw, {required this.id});

  final String id;
}

/// A multiple-choice question. Answer with [buildChoiceReply].
class HermesChoiceMessage extends HermesMessage {
  const HermesChoiceMessage(
    super.raw, {
    required this.id,
    required this.title,
    required this.options,
    this.ttlSeconds,
  });

  final String id;
  final String title;
  final List<String> options;
  final double? ttlSeconds;
}

/// The choice with [id] was withdrawn unanswered.
class HermesChoiceCloseMessage extends HermesMessage {
  const HermesChoiceCloseMessage(super.raw, {required this.id});

  final String id;
}

/// A display card: title/body plus optional structured card fields
/// (`items`, `progress`, `qr`, `id`) when the device advertises card caps.
class HermesDisplayMessage extends HermesMessage {
  const HermesDisplayMessage(
    super.raw, {
    this.title,
    this.body,
    this.ttlSeconds,
    this.cardId,
    this.items = const [],
    this.progress,
    this.qr,
  });

  final String? title;
  final String? body;
  final double? ttlSeconds;
  final String? cardId;
  final List<String> items;
  final int? progress;
  final String? qr;
}

/// The gateway asks the device to run one of its advertised actions.
/// Answer with [buildActionResult]. Handling lands in stage 3.
class HermesActionMessage extends HermesMessage {
  const HermesActionMessage(
    super.raw, {
    required this.id,
    required this.name,
    required this.args,
  });

  final String id;
  final String name;
  final Map<String, Object?> args;
}

/// One entry of the profile roster the gateway offers this device
/// (welcome `profiles` / `profiles` push): the profile [id] the wire
/// routes on and its display [name]. Mirrors adapter.py's roster
/// dicts (`{"id": p.name, "name": _profile_label(p)}`).
class HermesProfileEntry {
  const HermesProfileEntry({required this.id, required this.name});

  final String id;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is HermesProfileEntry && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);

  @override
  String toString() => 'HermesProfileEntry($id, $name)';
}

/// Parses a wire roster (list of `{id, name}` maps) into entries,
/// dropping malformed rows. A missing name falls back to the id.
List<HermesProfileEntry> parseProfileRoster(Object? value) => [
  for (final e in value as List? ?? const [])
    if (e is Map && (e['id'] as String? ?? '').isNotEmpty)
      HermesProfileEntry(
        id: e['id'] as String,
        name: ((e['name'] as String?)?.isNotEmpty ?? false)
            ? e['name'] as String
            : e['id'] as String,
      ),
];

/// The offered profile roster changed (or arrived after welcome).
class HermesProfilesMessage extends HermesMessage {
  const HermesProfilesMessage(super.raw, {required this.profiles});

  final List<Map<String, Object?>> profiles;
}

/// The active profile changed; [error] is set when a requested switch was
/// refused.
class HermesProfileMessage extends HermesMessage {
  const HermesProfileMessage(super.raw, {this.profile, this.error});

  final String? profile;
  final String? error;
}

/// A media stream marker (audio/image/face thumbnail start or end).
/// Payload bytes ride binary frames on the matching channel.
class HermesStreamMessage extends HermesMessage {
  const HermesStreamMessage(
    super.raw, {
    required this.stream,
    this.rate,
    this.turn,
    this.width,
    this.height,
    this.profile,
    this.hash,
  });

  final int stream;
  final int? rate;
  final String? turn;
  final int? width;
  final int? height;
  final String? profile;
  final String? hash;
}

/// A one-colour profile face (`face` message): [bits] is base64 1-bit
/// pixels, or null when the profile has no face and the device should
/// show its mascot. Colour faces arrive as `face.start` binary streams
/// instead (see [HermesStreamMessage]).
class HermesFaceMessage extends HermesMessage {
  const HermesFaceMessage(
    super.raw, {
    this.profile,
    this.hash,
    this.bits,
  });

  final String? profile;
  final String? hash;
  final String? bits;
}

/// A gateway error frame. During the handshake this is terminal for the
/// attempt (`code` e.g. `auth_failed`, `bad_token`, `busy`, `protocol`).
class HermesErrorMessage extends HermesMessage {
  const HermesErrorMessage(
    super.raw, {
    required this.code,
    required this.message,
  });

  final String code;
  final String message;
}

/// Any frame whose type stage 1 does not model yet. Kept, not dropped.
class HermesUnknownMessage extends HermesMessage {
  const HermesUnknownMessage(super.raw);
}

String _str(Map<String, Object?> m, String key) => m[key] as String? ?? '';
int _int(Map<String, Object?> m, String key, [int fallback = 0]) =>
    (m[key] as num?)?.toInt() ?? fallback;
double? _doubleOrNull(Map<String, Object?> m, String key) =>
    (m[key] as num?)?.toDouble();
String? _strOrNull(Map<String, Object?> m, String key) {
  final v = m[key] as String?;
  return (v == null || v.isEmpty) ? null : v;
}

List<Map<String, Object?>> _mapList(Object? v) => [
  for (final e in v as List? ?? const [])
    if (e is Map) e.cast<String, Object?>(),
];

/// Parses one decoded JSON frame into its typed [HermesMessage].
HermesMessage parseHermesMessage(Map<String, Object?> raw) {
  switch (raw['type']) {
    case 'challenge':
      return HermesChallengeMessage(
        raw,
        nonce: _str(raw, 'nonce'),
        enrolled: raw['enrolled'] == true,
      );
    case 'welcome':
      return HermesWelcomeMessage(
        raw,
        session: _str(raw, 'session'),
        paired: raw['paired'] == true,
        heartbeatSeconds: _int(raw, 'heartbeat_s', 20),
        profile: _strOrNull(raw, 'profile'),
        profiles: _mapList(raw['profiles']),
        language: _strOrNull(raw, 'language'),
        faceHash: _strOrNull(raw, 'face'),
      );
    case 'pairing':
      return HermesPairingMessage(
        raw,
        code: _str(raw, 'code'),
        command: _str(raw, 'command'),
      );
    case 'paired':
      return HermesPairedMessage(raw, paired: true);
    case 'unpaired':
      return HermesPairedMessage(
        raw,
        paired: false,
        reason: _strOrNull(raw, 'reason'),
      );
    case 'ping':
      return HermesPingMessage(raw, ts: _int(raw, 'ts'));
    case 'turn.start':
      return HermesTurnStartMessage(raw, turn: _str(raw, 'turn'));
    case 'transcript':
      return HermesTranscriptMessage(raw, text: _str(raw, 'text'));
    case 'status':
      return HermesStatusMessage(raw, text: _str(raw, 'text'));
    case 'reply.delta':
      return HermesReplyDeltaMessage(
        raw,
        turn: _str(raw, 'turn'),
        text: _str(raw, 'text'),
      );
    case 'reply':
      return HermesReplyMessage(
        raw,
        turn: _str(raw, 'turn'),
        text: _str(raw, 'text'),
        interim: raw['interim'] == true,
      );
    case 'turn.end':
      return HermesTurnEndMessage(
        raw,
        turn: _str(raw, 'turn'),
        outcome: _str(raw, 'outcome'),
      );
    case 'notice':
      return HermesNoticeMessage(
        raw,
        text: _str(raw, 'text'),
        ttlSeconds: _doubleOrNull(raw, 'ttl_s'),
      );
    case 'prompt':
      return HermesPromptMessage(
        raw,
        id: _str(raw, 'id'),
        title: _str(raw, 'title'),
        text: _str(raw, 'text'),
        ttlSeconds: _doubleOrNull(raw, 'ttl_s'),
      );
    case 'prompt.close':
      return HermesPromptCloseMessage(raw, id: _str(raw, 'id'));
    case 'choice':
      return HermesChoiceMessage(
        raw,
        id: _str(raw, 'id'),
        title: _str(raw, 'title'),
        options: [
          for (final e in raw['options'] as List? ?? const [])
            if (e is String) e,
        ],
        ttlSeconds: _doubleOrNull(raw, 'ttl_s'),
      );
    case 'choice.close':
      return HermesChoiceCloseMessage(raw, id: _str(raw, 'id'));
    case 'display':
      return HermesDisplayMessage(
        raw,
        title: _strOrNull(raw, 'title'),
        body: _strOrNull(raw, 'body'),
        ttlSeconds: _doubleOrNull(raw, 'ttl_s'),
        cardId: _strOrNull(raw, 'id'),
        items: [
          for (final e in raw['items'] as List? ?? const [])
            if (e is String) e,
        ],
        progress: (raw['progress'] as num?)?.toInt(),
        qr: _strOrNull(raw, 'qr'),
      );
    case 'action':
      final args = raw['args'];
      return HermesActionMessage(
        raw,
        id: _str(raw, 'id'),
        name: _str(raw, 'name'),
        args: args is Map ? args.cast<String, Object?>() : const {},
      );
    case 'profiles':
      return HermesProfilesMessage(raw, profiles: _mapList(raw['profiles']));
    case 'profile':
      return HermesProfileMessage(
        raw,
        profile: _strOrNull(raw, 'profile'),
        error: _strOrNull(raw, 'error'),
      );
    case 'audio.start':
    case 'audio.end':
    case 'audio.abort':
    case 'image.start':
    case 'image.end':
    case 'face.start':
    case 'face.thumb':
    case 'face.thumb.start':
    case 'face.thumb.end':
    case 'face.end':
      return HermesStreamMessage(
        raw,
        stream: _int(raw, 'stream'),
        rate: (raw['rate'] as num?)?.toInt(),
        turn: _strOrNull(raw, 'turn'),
        width: (raw['width'] as num?)?.toInt(),
        height: (raw['height'] as num?)?.toInt(),
        profile: _strOrNull(raw, 'profile'),
        hash: _strOrNull(raw, 'hash'),
      );
    case 'face':
      return HermesFaceMessage(
        raw,
        profile: _strOrNull(raw, 'profile'),
        hash: _strOrNull(raw, 'hash'),
        bits: raw['bits'] as String?,
      );
    case 'error':
      return HermesErrorMessage(
        raw,
        code: _str(raw, 'code'),
        message: _str(raw, 'message'),
      );
    default:
      return HermesUnknownMessage(raw);
  }
}

/// Decodes a raw text frame and parses it; null when the frame is not a
/// JSON object (the gateway ignores those too).
HermesMessage? decodeHermesTextFrame(String frame) {
  final Object? decoded;
  try {
    decoded = jsonDecode(frame);
  } on FormatException {
    return null;
  }
  if (decoded is! Map) return null;
  return parseHermesMessage(decoded.cast<String, Object?>());
}

// ---------------------------------------------------------------------------
// Device -> server frame builders (gateway routes on `type`).
// ---------------------------------------------------------------------------

/// The first frame on every connection. [caps]/[actions]/[sensors] are the
/// device's advertised capabilities, action catalogue and sensor snapshot.
Map<String, Object?> buildHello({
  required String deviceId,
  required String name,
  String board = 'android',
  required String firmware,
  Map<String, Object?> caps = const {},
  List<Map<String, Object?>> actions = const [],
  Map<String, Object?> sensors = const {},
  String? profile,
  String? accessToken,
  Map<String, String> thumbs = const {},
  String? faceHash,
}) => {
  'type': 'hello',
  'proto': 1,
  'device_id': deviceId,
  'name': name,
  'board': board,
  'firmware': firmware,
  'caps': caps,
  'actions': actions,
  'sensors': sensors,
  'profile': ?profile,
  'token': ?accessToken,
  // The profile-thumbnail hashes the device already holds, so the
  // gateway only sends the ones that changed (hub.py DeviceSession).
  if (thumbs.isNotEmpty) 'thumbs': thumbs,
  'face': ?faceHash,
};

/// Enrollment auth: send the device key itself (first contact only).
Map<String, Object?> buildAuthKey(String keyBase64) => {
  'type': 'auth',
  'key': keyBase64,
};

/// Returning-device auth: HMAC proof of key possession.
Map<String, Object?> buildAuthMac(String macBase64) => {
  'type': 'auth',
  'mac': macBase64,
};

/// A user chat message. The reply streams back as turn/reply events.
Map<String, Object?> buildText(
  String id,
  String text, {
  bool interpret = false,
}) => {
  'type': 'text',
  'id': id,
  'text': text,
  if (interpret) 'interpret': true,
};

Map<String, Object?> buildPong(int ts) => {'type': 'pong', 'ts': ts};

/// Opens an audio uplink (device -> gateway speech). PCM16 chunks ride
/// binary frames on the audio channel between this and [buildAudioEnd];
/// the gateway transcribes the utterance (Hermes STT) and answers with a
/// normal turn whose transcript names what it heard.
Map<String, Object?> buildAudioStart(
  String id,
  int stream,
  int rate, {
  String mode = 'hold',
  bool interpret = false,
}) => {
  'type': 'audio.start',
  'id': id,
  'stream': stream,
  'rate': rate,
  'format': 'pcm16',
  'mode': mode,
  if (interpret) 'interpret': true,
};

/// Closes an audio uplink opened with [buildAudioStart].
Map<String, Object?> buildAudioEnd(String id, int stream, int durationMs) => {
  'type': 'audio.end',
  'id': id,
  'stream': stream,
  'duration_ms': durationMs,
};

/// Abandons an audio uplink without sending it for transcription.
Map<String, Object?> buildAudioCancel(String id, int stream, String reason) => {
  'type': 'audio.cancel',
  'id': id,
  'stream': stream,
  'reason': reason,
};
Map<String, Object?> buildPing(int ts) => {'type': 'ping', 'ts': ts};
Map<String, Object?> buildCancel() => {'type': 'cancel'};
Map<String, Object?> buildSessionNew() => {'type': 'session.new'};

/// Answer to a [HermesPromptMessage]: [answer] is `yes` or `no`.
Map<String, Object?> buildPromptReply(String id, String answer) => {
  'type': 'prompt.reply',
  'id': id,
  'answer': answer,
};

/// Answer to a [HermesChoiceMessage]: [index] of the picked option
/// (gateway route `choice.reply`).
Map<String, Object?> buildChoiceReply(String id, int index) => {
  'type': 'choice.reply',
  'id': id,
  'index': index,
};

/// Result of a gateway-requested device [HermesActionMessage].
Map<String, Object?> buildActionResult(
  String id, {
  required bool ok,
  Map<String, Object?>? result,
  String? error,
}) => {
  'type': 'action.result',
  'id': id,
  'ok': ok,
  'result': ?result,
  'error': ?error,
};

/// Sensor/state snapshot report.
Map<String, Object?> buildState(Map<String, Object?> sensors) => {
  'type': 'state',
  'sensors': sensors,
};

/// Ask the gateway to switch this device to profile [profile]; the answer
/// arrives as a [HermesProfileMessage].
Map<String, Object?> buildProfileSelect(String profile) => {
  'type': 'profile.select',
  'profile': profile,
};
