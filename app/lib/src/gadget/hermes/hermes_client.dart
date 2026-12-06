// HermesGadgetClient — the Dart client core for the Hermes Gadget SDK.
//
// Pure protocol + transport: no UI code. Stage 2's app service consumes
// this API:
//
//   final client = HermesGadgetClient(deviceName: 'Hermes Companion');
//   client.states.listen(...);    // connection lifecycle
//   client.messages.listen(...);  // every parsed gateway message
//   client.chatEvents.listen(...);// turn/reply streaming subset
//   client.pairing.listen(...);   // pairing code to show, when unpaired
//   await client.start();
//   final id = client.sendText('hello hermes');
//
// Lifecycle mirrors the Kotlin GadgetConnection: connect -> hello ->
// challenge -> auth (key at enrollment, HMAC after) -> welcome ->
// (pairing | connected), client ping at heartbeat/2, drop the socket when
// inbound traffic is silent for 3x the heartbeat, and reconnect with
// exponential backoff (1s doubling to a 60s cap, reset after a clean
// session).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'hermes_messages.dart';
import 'hermes_protocol.dart';
import 'hermes_store.dart';

/// Connection lifecycle states (Kotlin `ConnState`, plus [handshaking]
/// split out from connecting for UI clarity).
enum HermesConnectionState {
  disconnected,
  connecting,
  handshaking,
  pairing,
  connected,
}

/// The chat-shaped subset of gateway messages, for consumers that only
/// render the conversation.
sealed class HermesChatEvent {
  const HermesChatEvent();
}

class HermesTurnStarted extends HermesChatEvent {
  const HermesTurnStarted(this.turn);
  final String turn;
}

class HermesTranscript extends HermesChatEvent {
  const HermesTranscript(this.text);
  final String text;
}

class HermesStatusUpdate extends HermesChatEvent {
  const HermesStatusUpdate(this.text);
  final String text;
}

class HermesReplyDelta extends HermesChatEvent {
  const HermesReplyDelta(this.turn, this.text);
  final String turn;
  final String text;
}

class HermesReply extends HermesChatEvent {
  const HermesReply(this.turn, this.text, {required this.interim});
  final String turn;
  final String text;
  final bool interim;
}

class HermesTurnEnded extends HermesChatEvent {
  const HermesTurnEnded(this.turn, this.outcome);
  final String turn;
  final String outcome;
}

class HermesNotice extends HermesChatEvent {
  const HermesNotice(this.text);
  final String text;
}

/// Opens a WebSocket to [uri] negotiating [protocols]. Injectable so tests
/// can substitute their own transport; defaults to dart:io.
typedef HermesSocketConnector =
    Future<WebSocket> Function(Uri uri, List<String> protocols);

class HermesGadgetClient {
  HermesGadgetClient({
    required this.deviceName,
    this.host = hermesGadgetDefaultHost,
    this.port = hermesGadgetDefaultPort,
    this.board = 'android',
    this.firmware = '0.1.0',
    this.caps = const {},
    this.actions = const [],
    this.sensors = const {},
    this.profile,
    Map<String, String> initialThumbs = const {},
    this.accessToken,
    HermesCredentialStore? credentialStore,
    HermesSocketConnector? socketConnector,
    this.initialBackoff = const Duration(seconds: 1),
    this.maxBackoff = const Duration(seconds: 60),
  }) : _store = credentialStore ?? SecureHermesCredentialStore(),
       _connectSocket = socketConnector ?? _defaultConnect,
       _thumbHashes = Map<String, String>.of(initialThumbs);

  final String deviceName;
  final String host;
  final int port;
  final String board;
  final String firmware;

  /// Capabilities advertised in hello (mic/speaker/display/profiles...).
  final Map<String, Object?> caps;

  /// Device action catalogue advertised in hello. Stage 3 wires these to
  /// the phone capability implementations (commands/phone_actions).
  final List<Map<String, Object?>> actions;

  /// Sensor snapshot sent in hello and with `state` reports.
  final Map<String, Object?> sensors;

  /// Profile to request in hello on the first connection (the last
  /// chosen profile, restored by the app layer). Later reconnects
  /// request the session's current profile instead.
  final String? profile;

  /// Optional gateway access token (hello `token`), when configured.
  final String? accessToken;

  final Duration initialBackoff;
  final Duration maxBackoff;

  final HermesCredentialStore _store;
  final HermesSocketConnector _connectSocket;

  static Future<WebSocket> _defaultConnect(Uri uri, List<String> protocols) =>
      WebSocket.connect(uri.toString(), protocols: protocols);

  /// The gateway endpoint this client dials.
  Uri get endpoint => Uri.parse('ws://$host:$port$hermesGadgetPath');

  final _states = StreamController<HermesConnectionState>.broadcast();
  final _messages = StreamController<HermesMessage>.broadcast();
  final _chatEvents = StreamController<HermesChatEvent>.broadcast();
  final _pairing = StreamController<HermesPairingMessage?>.broadcast();
  final _binaryFrames = StreamController<HermesBinaryFrame>.broadcast();
  final _profileRoster = StreamController<List<HermesProfileEntry>>.broadcast();
  final _profileUpdates = StreamController<HermesProfileMessage>.broadcast();

  String? _currentProfile;
  List<HermesProfileEntry> _roster = const [];
  final Map<String, String> _thumbHashes;

  HermesConnectionState _state = HermesConnectionState.disconnected;
  HermesDeviceIdentity? _identity;
  WebSocket? _socket;
  StreamSubscription<dynamic>? _socketSub;
  Timer? _heartbeatTimer;
  bool _wantStop = true;
  bool _loopRunning = false;
  int _msgSeq = 0;
  int _streamSeq = 0;
  final Map<int, int> _audioSeq = {};
  int _heartbeatSeconds = 20;
  DateTime _lastInbound = DateTime.fromMillisecondsSinceEpoch(0);
  String? _sessionId;
  bool _paired = false;
  HermesPairingMessage? _currentPairing;

  /// Connection lifecycle, replaying nothing: read [state] for the
  /// current value.
  Stream<HermesConnectionState> get states => _states.stream;

  /// Every parsed gateway message (chat, session, face/card markers,
  /// actions, approvals, errors...). Unknown types arrive as
  /// [HermesUnknownMessage].
  Stream<HermesMessage> get messages => _messages.stream;

  /// The turn/reply streaming subset of [messages].
  Stream<HermesChatEvent> get chatEvents => _chatEvents.stream;

  /// The pairing code to display while unpaired; null once paired (or
  /// before the gateway issues a code).
  Stream<HermesPairingMessage?> get pairing => _pairing.stream;

  /// Binary media frames (audio/image/face channels), decoded.
  Stream<HermesBinaryFrame> get binaryFrames => _binaryFrames.stream;

  HermesConnectionState get state => _state;

  /// The gateway session id from the latest welcome, if any.
  String? get sessionId => _sessionId;

  /// Whether the gateway currently considers this device paired.
  bool get paired => _paired;

  /// This device's `hg-…` id once the identity has been loaded.
  String? get deviceId => _identity?.deviceId;

  /// The pairing code currently on offer, if any.
  HermesPairingMessage? get currentPairing => _currentPairing;

  /// The profile the gateway says is answering this device now
  /// (welcome `profile` / `profile` confirmation); null until the
  /// gateway names one (switching off, or not welcomed yet).
  String? get currentProfile => _currentProfile;

  /// The roster of profiles this device may switch to, as last sent
  /// by the gateway (welcome or `profiles` push). Empty when profile
  /// switching is off.
  List<HermesProfileEntry> get profileRoster => List.unmodifiable(_roster);

  /// Roster updates (welcome + `profiles` pushes).
  Stream<List<HermesProfileEntry>> get profiles => _profileRoster.stream;

  /// Profile confirmations/refusals (`profile` messages): a null
  /// `error` on the message means the switch took effect.
  Stream<HermesProfileMessage> get profileUpdates => _profileUpdates.stream;

  /// Thumbnail hashes the device holds, sent in hello so the gateway
  /// only re-sends changed thumbnails.
  Map<String, String> get thumbHashes => Map.unmodifiable(_thumbHashes);

  /// Records that the device now holds [profile]'s thumbnail [hash]
  /// (or forgets it when [hash] is null).
  void recordThumbHash(String profile, String? hash) {
    if (hash == null) {
      _thumbHashes.remove(profile);
    } else {
      _thumbHashes[profile] = hash;
    }
  }

  /// Starts the connect/reconnect loop. Idempotent.
  Future<void> start() async {
    if (_loopRunning) return;
    _wantStop = false;
    _loopRunning = true;
    _identity ??= await loadOrCreateIdentity(_store);
    unawaited(_connectLoop());
  }

  /// Stops the loop and closes the socket; no reconnect follows.
  Future<void> stop() async {
    _wantStop = true;
    _heartbeatTimer?.cancel();
    await _closeSocket();
    _setState(HermesConnectionState.disconnected);
  }

  /// Drops the current socket; the loop reconnects immediately.
  void reconnectNow() {
    unawaited(_closeSocket());
  }

  Future<void> _connectLoop() async {
    var backoff = initialBackoff;
    try {
      while (!_wantStop) {
        var cleanSession = false;
        try {
          _setState(HermesConnectionState.connecting);
          cleanSession = await _runSession();
        } catch (_) {
          // Any transport/handshake failure lands here; the loop retries.
          cleanSession = false;
        }
        if (_wantStop) break;
        if (cleanSession) backoff = initialBackoff;
        _setState(HermesConnectionState.disconnected);
        await Future<void>.delayed(backoff);
        if (backoff < maxBackoff) {
          final doubled = backoff * 2;
          backoff = doubled > maxBackoff ? maxBackoff : doubled;
        }
      }
    } finally {
      _loopRunning = false;
    }
  }

  /// One connection: handshake, then read until the socket dies.
  /// Returns true when the session got as far as a welcome (a "clean"
  /// session for backoff purposes).
  Future<bool> _runSession() async {
    final identity = _identity!;
    final socket = await _connectSocket(endpoint, [hermesGadgetSubprotocol]);
    _socket = socket;
    _lastInbound = DateTime.now();
    var welcomed = false;
    final done = Completer<void>();

    _setState(HermesConnectionState.handshaking);
    _sendJson(
      buildHello(
        deviceId: identity.deviceId,
        name: deviceName,
        board: board,
        firmware: firmware,
        caps: caps,
        actions: actions,
        sensors: sensors,
        profile: _currentProfile ?? profile,
        thumbs: _thumbHashes,
        accessToken: accessToken,
      ),
    );

    // Heartbeat (Kotlin heartbeatLoop): ping every heartbeat/2 regardless
    // of inbound traffic; drop the socket when inbound traffic has been
    // silent for 3x the heartbeat so the loop reconnects.
    var lastPing = DateTime.now();
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (_socket == null) return;
      final now = DateTime.now();
      if (now.difference(_lastInbound) >
          Duration(seconds: _heartbeatSeconds * 3)) {
        unawaited(_closeSocket());
        return;
      }
      final intervalMs = (_heartbeatSeconds * 1000 / 2).round();
      if (now.difference(lastPing).inMilliseconds >= intervalMs) {
        lastPing = now;
        _sendJson(buildPing(now.millisecondsSinceEpoch));
      }
    });

    _socketSub = socket.listen(
      (dynamic data) {
        _lastInbound = DateTime.now();
        if (data is String) {
          _handleText(data, identity);
          if (_sessionId != null) welcomed = true;
        } else if (data is List<int>) {
          final frame = HermesBinaryFrame.decode(data);
          if (frame != null && !_binaryFrames.isClosed) {
            _binaryFrames.add(frame);
          }
        }
      },
      onError: (_) {
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );

    await done.future;
    _heartbeatTimer?.cancel();
    await _socketSub?.cancel();
    _socketSub = null;
    if (identical(_socket, socket)) _socket = null;
    _sessionId = null;
    return welcomed;
  }

  Future<void> _closeSocket() async {
    _heartbeatTimer?.cancel();
    final socket = _socket;
    _socket = null;
    try {
      await socket?.close();
    } catch (_) {
      // Closing a dead socket is not an error worth surfacing.
    }
  }

  void _handleText(String frame, HermesDeviceIdentity identity) {
    final message = decodeHermesTextFrame(frame);
    if (message == null) return;
    switch (message) {
      case HermesChallengeMessage m:
        if (m.enrolled) {
          _sendJson(
            buildAuthMac(
              authMacForChallenge(
                key: identity.key,
                deviceId: identity.deviceId,
                nonce: m.nonce,
              ),
            ),
          );
        } else {
          _sendJson(buildAuthKey(identity.keyBase64));
        }
      case HermesWelcomeMessage m:
        if (m.profile != null) _currentProfile = m.profile;
        if (m.profiles.isNotEmpty) _setRoster(m.profiles);
        _sessionId = m.session;
        _heartbeatSeconds = m.heartbeatSeconds < 5 ? 5 : m.heartbeatSeconds;
        _paired = m.paired;
        if (m.paired) {
          _setPairing(null);
          _setState(HermesConnectionState.connected);
        } else {
          _setState(HermesConnectionState.pairing);
        }
        _emit(message);
      case HermesPairingMessage m:
        _setPairing(m);
        _emit(message);
      case HermesPairedMessage m:
        _paired = m.paired;
        if (m.paired) {
          _setPairing(null);
          _setState(HermesConnectionState.connected);
        } else {
          _setState(HermesConnectionState.pairing);
        }
        _emit(message);
      case HermesProfilesMessage m:
        _setRoster(m.profiles);
        _emit(message);
      case HermesProfileMessage m:
        if (m.error == null && m.profile != null) {
          _currentProfile = m.profile;
        }
        if (!_profileUpdates.isClosed) _profileUpdates.add(m);
        _emit(message);
      case HermesPingMessage m:
        _sendJson(buildPong(m.ts));
        _emit(message);
      default:
        _emit(message);
    }
  }

  void _emit(HermesMessage message) {
    if (!_messages.isClosed) _messages.add(message);
    final event = switch (message) {
      HermesTurnStartMessage m => HermesTurnStarted(m.turn),
      HermesTranscriptMessage m => HermesTranscript(m.text),
      HermesStatusMessage m => HermesStatusUpdate(m.text),
      HermesReplyDeltaMessage m => HermesReplyDelta(m.turn, m.text),
      HermesReplyMessage m => HermesReply(m.turn, m.text, interim: m.interim),
      HermesTurnEndMessage m => HermesTurnEnded(m.turn, m.outcome),
      HermesNoticeMessage m => HermesNotice(m.text),
      _ => null,
    };
    if (event != null && !_chatEvents.isClosed) _chatEvents.add(event);
  }

  void _setRoster(List<Map<String, Object?>> raw) {
    _roster = parseProfileRoster(raw);
    // Thumbnails of profiles no longer offered are forgotten, the
    // same rule the gateway applies to its side of the roster.
    _thumbHashes.removeWhere((profile, _) => !_roster.any((e) => e.id == profile));
    if (!_profileRoster.isClosed) {
      _profileRoster.add(List.unmodifiable(_roster));
    }
  }

  void _setPairing(HermesPairingMessage? pairing) {
    _currentPairing = pairing;
    if (!_pairing.isClosed) _pairing.add(pairing);
  }

  void _setState(HermesConnectionState next) {
    if (_state == next) return;
    _state = next;
    if (!_states.isClosed) _states.add(next);
  }

  void _sendJson(Map<String, Object?> message) {
    final socket = _socket;
    if (socket == null) return;
    try {
      socket.add(jsonEncode(message));
    } catch (_) {
      // Dead socket: the read side will notice and the loop reconnects.
    }
  }

  /// Sends binary [payload] on [channel]/[stream] with sequence [seq].
  void sendBinaryFrame(int channel, int stream, int seq, Uint8List payload) {
    final socket = _socket;
    if (socket == null) return;
    final frame = HermesBinaryFrame(
      channel: channel,
      stream: stream,
      seq: seq,
      payload: payload,
    );
    try {
      socket.add(frame.encode());
    } catch (_) {
      // As _sendJson: the loop owns recovery.
    }
  }

  // -- outbound API (stage 2's service consumes these) ----------------------

  /// Sends a user chat message; returns its message id. The reply streams
  /// back on [chatEvents]/[messages] as turn.start -> reply.delta/reply ->
  /// turn.end.
  String sendText(String text, {bool interpret = false}) {
    final id = 't${++_msgSeq}';
    _sendJson(buildText(id, text, interpret: interpret));
    return id;
  }

  /// Cancels the in-flight turn.
  void cancelTurn() => _sendJson(buildCancel());

  /// Starts a fresh agent session.
  void newSession() => _sendJson(buildSessionNew());

  /// Answers an approval prompt ([HermesPromptMessage]): [yes] maps to
  /// the wire's `yes`/`no`.
  void replyPrompt(String id, {required bool yes}) =>
      _sendJson(buildPromptReply(id, yes ? 'yes' : 'no'));

  /// Answers a choice prompt with the picked option [index].
  void replyChoice(String id, int index) =>
      _sendJson(buildChoiceReply(id, index));

  /// Reports the result of a gateway-requested device action.
  void sendActionResult(
    String id, {
    required bool ok,
    Map<String, Object?>? result,
    String? error,
  }) => _sendJson(buildActionResult(id, ok: ok, result: result, error: error));

  /// Reports a sensor/state snapshot (defaults to the hello snapshot).
  void sendState([Map<String, Object?>? snapshot]) =>
      _sendJson(buildState(snapshot ?? sensors));

  /// Asks the gateway to switch this device to profile [profile].
  void selectProfile(String profile) => _sendJson(buildProfileSelect(profile));

  // -- audio uplink (device -> gateway speech) ---------------------------

  /// Opens an utterance: sends `audio.start` and returns its ids. Feed
  /// PCM16 chunks with [sendAudioChunk], then close with
  /// [endAudioUtterance] (transcribe) or [cancelAudioUtterance] (drop).
  ({String id, int stream}) beginAudioUtterance({
    int rate = 16000,
    bool interpret = false,
  }) {
    final id = 'a${++_msgSeq}';
    final stream = ++_streamSeq & 0x3F;
    _audioSeq[stream] = 0;
    _sendJson(buildAudioStart(id, stream, rate, interpret: interpret));
    return (id: id, stream: stream);
  }

  /// Sends one PCM16 chunk of an open utterance, framed into binary
  /// audio-channel frames of at most 8 KiB with per-stream sequencing
  /// (the gateway counts sequence gaps, so order matters).
  void sendAudioChunk(int stream, Uint8List pcm) {
    var seq = _audioSeq[stream] ?? 0;
    var offset = 0;
    while (offset < pcm.length) {
      final end = offset + 8192 <= pcm.length ? offset + 8192 : pcm.length;
      sendBinaryFrame(
        hermesChannelAudio,
        stream,
        seq & 0xFFFF,
        Uint8List.sublistView(pcm, offset, end),
      );
      seq += 1;
      offset = end;
    }
    _audioSeq[stream] = seq;
  }

  /// Closes an utterance for transcription. [durationMs] is the
  /// recording length the gateway cross-checks against the byte count.
  void endAudioUtterance(String id, int stream, int durationMs) {
    _audioSeq.remove(stream);
    _sendJson(buildAudioEnd(id, stream, durationMs));
  }

  /// Drops an utterance without transcription.
  void cancelAudioUtterance(String id, int stream, [String reason = 'cancelled']) {
    _audioSeq.remove(stream);
    _sendJson(buildAudioCancel(id, stream, reason));
  }

  /// One-shot utterance: the whole recorded PCM16 buffer between
  /// `audio.start` and `audio.end` (the phone bridge records first and
  /// hands over the finished buffer, so the frames go out back-to-back;
  /// the gateway accepts that — it reassembles by stream + sequence).
  /// Returns the utterance id.
  String sendAudioUtterance(
    Uint8List pcm, {
    int rate = 16000,
    bool interpret = false,
  }) {
    final u = beginAudioUtterance(rate: rate, interpret: interpret);
    sendAudioChunk(u.stream, pcm);
    final durationMs = (pcm.length * 1000 / (rate * 2)).round();
    endAudioUtterance(u.id, u.stream, durationMs);
    return u.id;
  }

  /// Releases the streams. The client cannot be restarted after this.
  Future<void> dispose() async {
    await stop();
    await _states.close();
    await _messages.close();
    await _chatEvents.close();
    await _pairing.close();
    await _binaryFrames.close();
    await _profileRoster.close();
    await _profileUpdates.close();
  }
}
