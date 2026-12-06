// Hermes-backed connection service (stage 2 of the Hermes Companion port,
// gadget feature set completed in stage 3).
//
// [GadgetService] drives the stage-1 [HermesGadgetClient] (WebSocket
// gadget protocol v1: device-key enrollment, HMAC auth, pairing codes,
// streaming chat, heartbeat + reconnect) and exposes the surface the app
// UI consumes — connection state, chat events translated into the app's
// [ChatEvent] shape, display cards, notices, working status, and the
// link log / command counters for Dashboard and Diagnostics.
//
// Stage 3 wires the full gadget feature set:
//  - hello advertises the phone's action catalogue (commands.dart specs
//    converted by hermes_actions.dart, plus the gateway's special
//    `camera.capture`) and the caps the gateway routes on (mic/speaker
//    for voice, card + choice for on-stage cards, faces v2 for profile
//    faces). Gateway `action` frames dispatch to the app's [RunCommand]
//    (the CompanionExecutor) and are answered with the executor's
//    payload; the Kotlin buddy's buddy.vibrate / buddy.notify /
//    buddy.battery spellings are accepted as aliases.
//  - `prompt` approvals are raised through the app's ApprovalService
//    (allow-once / deny dialog + notification fallback) and answered
//    with `prompt.reply`; `prompt.close` withdraws the dialog.
//  - `choice` questions render on the stage as choice cards (the
//    onChoice stream; main.dart shows them via ChoiceCardStore) and the
//    pick returns with `choice.reply`.
//  - Voice: [sendVoiceNote] uploads a recorded WAV's PCM16 as an audio
//    utterance for Hermes STT; spoken replies arrive as audio streams
//    (audio.start + PCM16 binary frames + audio.end) and are emitted on
//    [onSpokenAudio] as ready-to-play WAV, with the turn flagged
//    `has_audio` so the local TTS stays quiet for it.
//  - Faces: a colour profile face (face.start + RGB565 frames on the
//    face channel + face.end) is converted to PNG and emitted on
//    [onFaceImage]; a `face` message with no bits resets to the mascot.
//  - Profiles: hello advertises `caps.profiles` (+ face thumbnails),
//    so the gateway's welcome carries the switchable roster and its
//    current profile; `profiles` pushes replace the roster, profile
//    thumbnails arrive as face.thumb streams, [selectProfile] sends
//    `profile.select` and the gateway's `profile` confirmation moves
//    [currentProfile] (and persists it through the app layer's
//    callback). Chat history is untouched by a switch.

import 'dart:async';
import 'dart:typed_data';

import '../../app/activity_log.dart';
import '../../app/approval_service.dart';
import 'chat_events.dart';
import 'hermes/hermes_client.dart';
import 'hermes/hermes_messages.dart';
import 'hermes/hermes_protocol.dart';
import 'hermes/hermes_store.dart';
import 'hermes_actions.dart';
import 'hermes_media.dart';

export 'hermes/hermes_client.dart' show HermesConnectionState;
export 'hermes/hermes_messages.dart'
    show HermesChoiceMessage, HermesPairingMessage;
export 'hermes/hermes_store.dart'
    show
        HermesCredentialStore,
        MemoryHermesCredentialStore,
        SecureHermesCredentialStore;

/// Runs one phone command and returns its result map (`ok` plus payload).
typedef RunCommand =
    Future<Map<String, Object?>> Function(
      String command,
      Map<String, Object?> params,
      int? timeoutMs,
    );

typedef ServiceLogger = void Function(String message);

void _nullLogger(String message) {}

/// Asks the user to approve a gateway prompt; true = allow. Injected in
/// tests; production uses [ApprovalService].
typedef GadgetApprovalAsk =
    Future<bool> Function({
      required String promptId,
      required String title,
      required String text,
      required Duration timeout,
    });

/// Withdraws a pending approval prompt (gateway `prompt.close`).
typedef GadgetApprovalClose = void Function(String promptId);

/// UI-facing connection state.
enum ConnectionState { unpaired, connecting, connected, waiting, stopped }

/// A card overlay pushed by the server (`display` message).
class DisplayCard {
  const DisplayCard({
    required this.title,
    required this.body,
    required this.ttl,
    this.cardId,
    this.items = const [],
    this.progress,
    this.qr,
  });

  final String title;
  final String body;
  final Duration ttl;

  /// Server card id, when the structured-card caps were negotiated.
  final String? cardId;

  /// Structured list rows (caps.card items), already plain text.
  final List<String> items;

  /// Progress percentage (0-100), when the card carries one.
  final int? progress;

  /// QR payload text, when the card carries one.
  final String? qr;
}

/// One spoken reply from Hermes: the turn's PCM16 audio stream wrapped
/// as a WAV the app's player can play directly.
class SpokenAudio {
  const SpokenAudio({
    required this.wavBytes,
    required this.rate,
    required this.stream,
    this.turn,
  });

  final Uint8List wavBytes;
  final int rate;
  final int stream;
  final String? turn;
}

/// The answering profile's face for the stage. [pngBytes] null means the
/// profile has no face: show the bundled mascot again.
class GatewayFace {
  const GatewayFace({required this.pngBytes, this.profile, this.hash});

  final Uint8List? pngBytes;
  final String? profile;
  final String? hash;
}

/// One profile's thumbnail for the picker grid: the profile's face /
/// avatar as a small RGB565 image converted to PNG. Arrives on the
/// `face.thumb.start` stream; a bare `face.thumb` message clears it.
class GatewayProfileThumb {
  const GatewayProfileThumb({required this.pngBytes, this.hash});

  final Uint8List pngBytes;
  final String? hash;
}

/// Capabilities advertised in hello. The gateway routes on these:
/// mic/speaker enable the voice flows, card/choice enable structured
/// display cards and on-screen choices, faces v2 asks for colour
/// profile faces at 192px (stills — the stage animates them itself)
/// plus 64px profile thumbnails, and `profiles` turns on profile
/// switching (the roster in welcome / `profiles` pushes).
const Map<String, Object?> hermesGadgetCaps = {
  'mic': {'rate': 16000, 'format': 'pcm16'},
  'speaker': {
    'rate': 24000,
    'format': 'pcm16',
    'formats': ['pcm16'],
    'buffer_ms': 4000,
  },
  'inputs': ['talk', 'cancel'],
  'talk_mode': 'hold',
  'display': {'charset': 'unicode'},
  'card': {'v': 1, 'items': 12, 'qr': 512},
  'choice': {'v': 1, 'options': 4, 'title_cols': 64, 'title_lines': 4},
  'faces': {'v': 2, 'px': 192, 'frames': false, 'thumbs': 64},
  // Profile switching: without this the gateway never offers a roster
  // (adapter.py `_switches` gates on caps.profiles).
  'profiles': true,
};

class GadgetService {
  GadgetService({
    required Map<String, Object?> commands,
    required RunCommand runCommand,
    required String version,
    String deviceName = 'Hermes Companion',
    String host = hermesGadgetDefaultHost,
    int port = hermesGadgetDefaultPort,
    HermesGadgetClient? client,
    HermesCredentialStore? credentialStore,
    HermesSocketConnector? socketConnector,
    ServiceLogger logger = _nullLogger,
    GadgetApprovalAsk? askApproval,
    GadgetApprovalClose? closeApproval,
    String? initialProfile,
    void Function(String profile)? onProfilePersist,
  }) : _commands = commands,
       _runCommand = runCommand,
       _version = version,
       _deviceName = deviceName,
       _host = host,
       _port = port,
       _injectedClient = client,
       _credentialStore = credentialStore,
       _socketConnector = socketConnector,
       _logger = logger,
       _askApproval = askApproval,
       _closeApproval = closeApproval,
       _currentProfile = initialProfile,
       _onProfilePersist = onProfilePersist;

  final Map<String, Object?> _commands;
  final RunCommand _runCommand;
  final String _version;
  final ServiceLogger _logger;
  final GadgetApprovalAsk? _askApproval;
  final GadgetApprovalClose? _closeApproval;
  final void Function(String profile)? _onProfilePersist;

  String _deviceName;
  String _host;
  int _port;
  HermesGadgetClient? _injectedClient;
  final HermesCredentialStore? _credentialStore;
  final HermesSocketConnector? _socketConnector;

  HermesGadgetClient? _client;
  StreamSubscription<HermesConnectionState>? _stateSub;
  StreamSubscription<HermesChatEvent>? _chatSub;
  StreamSubscription<HermesMessage>? _messageSub;
  StreamSubscription<HermesPairingMessage?>? _pairingSub;
  StreamSubscription<HermesBinaryFrame>? _binarySub;
  bool _running = false;
  bool _everPaired = false;
  bool _pairingForgotten = false;

  /// Gateway prompt id -> ApprovalService request id (default approval
  /// path only), so `prompt.close` can withdraw the right dialog.
  final Map<String, String> _approvalIds = {};

  /// Gateway prompt ids withdrawn by `prompt.close`: their approval
  /// futures complete as denied, but no reply goes back for them.
  final Set<String> _withdrawnPrompts = {};

  /// Turns the gateway is speaking (audio.start seen): their text
  /// replies are flagged `has_audio` so local TTS stays quiet.
  final Set<String> _audioTurns = {};

  /// In-flight spoken-reply audio streams, by stream id.
  final Map<int, _AudioSink> _audioSinks = {};

  /// In-flight face image assembly, by stream id.
  final Map<int, _FaceSink> _faceSinks = {};

  /// In-flight profile-thumbnail assembly, by stream id.
  final Map<int, _FaceSink> _thumbSinks = {};

  final StreamController<ConnectionState> _state =
      StreamController<ConnectionState>.broadcast();
  final StreamController<ChatEvent> _chatEvents =
      StreamController<ChatEvent>.broadcast();
  final StreamController<DisplayCard> _displayCards =
      StreamController<DisplayCard>.broadcast();
  final StreamController<String> _notices =
      StreamController<String>.broadcast();
  final StreamController<String> _workingStatus =
      StreamController<String>.broadcast();
  final StreamController<HermesPairingMessage?> _pairingCtrl =
      StreamController<HermesPairingMessage?>.broadcast();
  final StreamController<SpokenAudio> _spokenAudio =
      StreamController<SpokenAudio>.broadcast();
  final StreamController<GatewayFace> _faceImages =
      StreamController<GatewayFace>.broadcast();
  final StreamController<HermesChoiceMessage> _choices =
      StreamController<HermesChoiceMessage>.broadcast();
  final StreamController<String> _choicesClosed =
      StreamController<String>.broadcast();
  final StreamController<void> _profileState =
      StreamController<void>.broadcast();

  String? _currentProfile;
  List<HermesProfileEntry> _profiles = const [];
  final Map<String, GatewayProfileThumb> _profileThumbs = {};
  String? _lastProfileError;

  ConnectionState _connectionState = ConnectionState.unpaired;
  String _statusDetail = '';
  String? _agentName;
  int _invokesSeen = 0;
  int _resultsSent = 0;
  String _lastCommand = '';
  String _lastCommandResult = '';
  final List<String> _linkLog = [];
  final StreamController<void> _linkEvents = StreamController<void>.broadcast();

  Stream<ConnectionState> get onStateChanged => _state.stream;
  Stream<ChatEvent> get onChatEvent => _chatEvents.stream;
  Stream<DisplayCard> get onDisplayCard => _displayCards.stream;
  Stream<String> get onNotice => _notices.stream;
  Stream<String> get onWorkingStatus => _workingStatus.stream;
  Stream<HermesPairingMessage?> get onPairing => _pairingCtrl.stream;

  /// Spoken replies from Hermes, one WAV per audio stream.
  Stream<SpokenAudio> get onSpokenAudio => _spokenAudio.stream;

  /// Profile faces for the stage character (null PNG = mascot).
  Stream<GatewayFace> get onFaceImage => _faceImages.stream;

  /// Choice questions to render on the stage; answer with [replyChoice].
  Stream<HermesChoiceMessage> get onChoice => _choices.stream;

  /// Ids of choices the gateway withdrew unanswered.
  Stream<String> get onChoiceClosed => _choicesClosed.stream;

  /// Fires whenever the roster, current profile or thumbnails change.
  Stream<void> get onProfileState => _profileState.stream;

  /// Profiles this device may switch to (gateway roster). Empty when
  /// switching is off at the gateway.
  List<HermesProfileEntry> get profiles => List.unmodifiable(_profiles);

  /// The profile answering this device now (id), once known.
  String? get currentProfile => _currentProfile;

  /// Display name of the current profile from the roster, else its id.
  String? get currentProfileName {
    final id = _currentProfile;
    if (id == null) return null;
    for (final e in _profiles) {
      if (e.id == id) return e.name;
    }
    return id;
  }

  /// Profile thumbnails for the picker, by profile id.
  Map<String, GatewayProfileThumb> get profileThumbs =>
      Map.unmodifiable(_profileThumbs);

  /// Why the last switch was refused, when it was.
  String? get lastProfileError => _lastProfileError;

  /// Asks the gateway to switch this device to profile [id]. The
  /// gateway confirms with a `profile` message; only then does
  /// [currentProfile] move (a refusal lands in [lastProfileError]).
  /// The chat and the pairing are untouched by a switch.
  void selectProfile(String id) {
    if (id == _currentProfile) return;
    _lastProfileError = null;
    _client?.selectProfile(id);
    _log('profile switch requested: $id');
  }

  ConnectionState get connectionState => _connectionState;
  String get statusDetail => _statusDetail;
  String? get agentName => _agentName;

  bool get isRegistered =>
      _client != null &&
      _client!.state == HermesConnectionState.connected &&
      _client!.paired;

  bool get paired =>
      !_pairingForgotten && (_everPaired || (_client?.paired ?? false));

  String get deviceName => _deviceName;
  String? get deviceId => _client?.deviceId;
  String get gatewayHost => _host;
  int get gatewayPort => _port;
  String get gatewayAddress => '$_host:$_port';
  HermesPairingMessage? get currentPairing => _client?.currentPairing;
  HermesConnectionState get hermesState =>
      _client?.state ?? HermesConnectionState.disconnected;
  String? get sessionId => _client?.sessionId;
  HermesGadgetClient? get client => _client;
  Map<String, Object?> get commands => _commands;

  int get invokesSeen => _invokesSeen;
  int get resultsSent => _resultsSent;
  String get lastCommand => _lastCommand;
  String get lastCommandResult => _lastCommandResult;
  List<String> get linkLog => List.unmodifiable(_linkLog);
  Stream<void> get onLink => _linkEvents.stream;

  void _log(String message) {
    _logger(message);
    final line = message.length > 180 ? message.substring(0, 180) : message;
    _linkLog.add(line);
    if (_linkLog.length > 30) _linkLog.removeAt(0);
    if (!_linkEvents.isClosed) _linkEvents.add(null);
  }

  void _setState(ConnectionState state, [String detail = '']) {
    final changed = _connectionState != state;
    _connectionState = state;
    _statusDetail = detail;
    if (!_state.isClosed) _state.add(state);
    if (changed) {
      final label = switch (state) {
        ConnectionState.connected => 'Connected to Hermes',
        ConnectionState.connecting => 'Connecting to Hermes',
        ConnectionState.waiting => 'Waiting for Hermes',
        ConnectionState.unpaired => 'Unpaired',
        ConnectionState.stopped => 'Service stopped',
      };
      ActivityLog.instance.add(
        ActivityKind.system,
        label,
        detail: detail,
        ok: state != ConnectionState.unpaired,
      );
    }
  }

  HermesGadgetClient _makeClient() {
    return HermesGadgetClient(
      deviceName: _deviceName,
      host: _host,
      port: _port,
      firmware: _version,
      caps: hermesGadgetCaps,
      profile: _currentProfile,
      actions: hermesActionCatalogue(_commands),
      credentialStore: _credentialStore,
      socketConnector: _socketConnector,
    );
  }

  Future<void> start() async {
    if (_running) return;
    _running = true;
    final client = _injectedClient ?? _makeClient();
    _injectedClient = null;
    _client = client;
    // An injected client carries its own endpoint; adopt it so gateway
    // getters (Settings, Diagnostics) report the real address.
    _host = client.host;
    _port = client.port;
    _deviceName = client.deviceName;
    _wireClient(client);
    _setState(
      client.paired ? ConnectionState.connecting : ConnectionState.unpaired,
      client.paired ? 'connecting to $_host:$_port…' : '',
    );
    await client.start();
  }

  Future<void> stop() async {
    _running = false;
    final client = _client;
    await _unwireClient();
    if (client != null) await client.stop();
    _setState(ConnectionState.stopped);
  }

  void wake() {
    _client?.reconnectNow();
  }

  void reconnectNow() => wake();

  Future<void> setGateway(String host, int port) async {
    final trimmed = host.trim();
    if (trimmed.isEmpty || port <= 0 || port > 65535) return;
    if (trimmed == _host && port == _port && _running) return;
    _host = trimmed;
    _port = port;
    if (!_running) return;
    final old = _client;
    await _unwireClient();
    if (old != null) await old.dispose();
    final client = _makeClient();
    _client = client;
    _wireClient(client);
    await client.start();
  }

  set deviceName(String name) {
    if (name.trim().isNotEmpty) _deviceName = name.trim();
  }

  Future<void> unpair() async {
    final store = _credentialStore ?? SecureHermesCredentialStore();
    try {
      await store.deleteDeviceKey();
    } catch (_) {}
    _everPaired = false;
    _pairingForgotten = true;
    _agentName = null;
    _setState(ConnectionState.unpaired);
    _log('pairing forgotten; pair again to set up');
  }

  Future<Map<String, Object?>> sendChat(
    String message, [
    String? sessionId,
    List<ChatAttachment> attachments = const [],
  ]) async {
    final client = _client;
    if (client == null || !isRegistered) {
      return {'ok': false, 'error': 'not connected to Hermes'};
    }
    var text = message;
    if (text.trim().isEmpty && attachments.isNotEmpty) {
      final mime = attachments.first.mimeType;
      text = mime.startsWith('audio/')
          ? 'Voice note'
          : mime.startsWith('image/')
          ? 'Photo'
          : 'Attachment';
    }
    if (text.trim().isEmpty) {
      return {'ok': false, 'error': 'empty message'};
    }
    final id = client.sendText(text);
    return {'ok': true, 'id': id};
  }

  /// Uploads a recorded voice note (WAV bytes from the phone bridge) as
  /// a gadget audio utterance: Hermes transcribes it (STT) and answers
  /// with a normal turn. Returns false when the note can't go out as
  /// audio (not connected, or not a usable WAV) so callers can fall
  /// back to the attachment path.
  bool sendVoiceNote(Uint8List wavBytes) {
    final client = _client;
    if (client == null || !isRegistered) return false;
    final decoded = pcmFromWav(wavBytes);
    if (decoded == null) return false;
    client.sendAudioUtterance(decoded.pcm, rate: decoded.rate);
    _log('voice note sent for transcription');
    return true;
  }

  void cancelTurn() => _client?.cancelTurn();

  void newSession() => _client?.newSession();

  /// Answers a stage choice question ([HermesChoiceMessage] id) with
  /// the picked option [index].
  void replyChoice(String id, int index) => _client?.replyChoice(id, index);

  void _wireClient(HermesGadgetClient client) {
    _stateSub = client.states.listen((s) => _onHermesState(client, s));
    _chatSub = client.chatEvents.listen(_onChatEvent);
    _messageSub = client.messages.listen(_onMessage);
    _binarySub = client.binaryFrames.listen(_onBinaryFrame);
    _pairingSub = client.pairing.listen((p) {
      if (!_pairingCtrl.isClosed) _pairingCtrl.add(p);
      if (p != null) {
        _log('pairing code ${p.code} — approve it in Hermes');
        _setState(ConnectionState.unpaired, 'pairing code ${p.code}');
      }
    });
  }

  Future<void> _unwireClient() async {
    await _stateSub?.cancel();
    await _chatSub?.cancel();
    await _messageSub?.cancel();
    await _pairingSub?.cancel();
    await _binarySub?.cancel();
    _stateSub = null;
    _chatSub = null;
    _messageSub = null;
    _pairingSub = null;
    _binarySub = null;
    _audioSinks.clear();
    _faceSinks.clear();
    _thumbSinks.clear();
  }

  void _onHermesState(HermesGadgetClient client, HermesConnectionState s) {
    if (!identical(_client, client)) return;
    switch (s) {
      case HermesConnectionState.connected:
        _everPaired = true;
        _pairingForgotten = false;
        _setState(ConnectionState.connected, _agentName ?? 'paired');
      case HermesConnectionState.pairing:
        _setState(
          ConnectionState.unpaired,
          client.currentPairing != null
              ? 'pairing code ${client.currentPairing!.code}'
              : 'waiting for pairing approval…',
        );
      case HermesConnectionState.connecting:
      case HermesConnectionState.handshaking:
        _setState(
          _everPaired ? ConnectionState.waiting : ConnectionState.unpaired,
          _everPaired ? 'connecting to $_host:$_port…' : '',
        );
      case HermesConnectionState.disconnected:
        if (_running) {
          _setState(
            _everPaired ? ConnectionState.waiting : ConnectionState.unpaired,
            _everPaired ? 'reconnecting…' : '',
          );
        }
    }
  }

  void _notifyProfileState() {
    if (!_profileState.isClosed) _profileState.add(null);
  }

  void _onChatEvent(HermesChatEvent event) {
    // The gateway's reply stream is snapshot-based, not chunk-based:
    // every `reply.delta` carries the reply text SO FAR (the gateway's
    // draft frames — its stream consumer notes "client animation
    // consumes snapshots"), and the closing `reply` carries the final
    // text, which can be SHORTER than the last draft (drafts include
    // working narration the final answer drops). Both therefore map to
    // `delta.text_replace`. Appending deltas as chunks duplicates the
    // text on every frame, and a length-guarded finish then discards
    // the real answer — the live stage-5 failure, where a tool-heavy
    // turn's reply never reached the chat history.
    final events = switch (event) {
      HermesTurnStarted e => [
        (
          'delta.message_start',
          <String, Object?>{'message_id': e.turn, 'id': e.turn},
        ),
      ],
      HermesTranscript e => [
        ('transcript', <String, Object?>{'text': e.text, 'transcript': e.text}),
      ],
      HermesStatusUpdate e => [
        (
          'agent.status',
          <String, Object?>{'status': e.text, 'activity_code': e.text},
        ),
      ],
      HermesReplyDelta e => [
        (
          'delta.text_replace',
          <String, Object?>{'message_id': e.turn, 'id': e.turn, 'text': e.text},
        ),
      ],
      HermesReply e => [
        (
          'delta.text_replace',
          <String, Object?>{'message_id': e.turn, 'id': e.turn, 'text': e.text},
        ),
        (
          'delta.message_done',
          <String, Object?>{
            'message_id': e.turn,
            'id': e.turn,
            // Hermes is speaking this turn itself: the chat layer routes
            // it to the silent done-callback so local TTS stays quiet.
            if (_audioTurns.contains(e.turn)) 'has_audio': true,
          },
        ),
      ],
      HermesTurnEnded e => [
        (
          'delta.message_done',
          <String, Object?>{'message_id': e.turn, 'id': e.turn},
        ),
      ],
      HermesNotice e => [
        ('notice', <String, Object?>{'text': e.text}),
      ],
    };
    if (event is HermesStatusUpdate && !_workingStatus.isClosed) {
      _workingStatus.add(event.text);
    }
    if (event is HermesNotice && !_notices.isClosed) {
      _notices.add(event.text);
    }
    if (!_chatEvents.isClosed) {
      for (final (name, payload) in events) {
        _chatEvents.add(ChatEvent(event: name, payload: payload, raw: payload));
      }
    }
  }

  void _onMessage(HermesMessage message) {
    switch (message) {
      case HermesWelcomeMessage m:
        if (m.profiles.isNotEmpty) {
          _profiles = parseProfileRoster(m.profiles);
        }
        if (m.profile != null && m.profile!.isNotEmpty) {
          _currentProfile = m.profile;
          _agentName = currentProfileName ?? m.profile;
        }
        _notifyProfileState();
        _log(
          m.paired
              ? 'welcome: paired session ${m.session}'
              : 'welcome: not paired yet',
        );
      case HermesProfilesMessage m:
        _profiles = parseProfileRoster(m.profiles);
        _profileThumbs.removeWhere(
          (id, _) => !_profiles.any((e) => e.id == id),
        );
        _agentName = currentProfileName ?? _agentName;
        _notifyProfileState();
        _log('profiles offered: ${_profiles.map((e) => e.id).join(', ')}');
      case HermesProfileMessage m:
        if (m.error != null) {
          _lastProfileError = m.error;
          _log('profile switch refused: ${m.error}');
        } else if (m.profile != null && m.profile!.isNotEmpty) {
          _currentProfile = m.profile;
          _agentName = currentProfileName ?? m.profile;
          _lastProfileError = null;
          _onProfilePersist?.call(m.profile!);
          _log('profile now: ${m.profile}');
        }
        _notifyProfileState();
      case HermesDisplayMessage m:
        if (!_displayCards.isClosed) {
          _displayCards.add(
            DisplayCard(
              title: m.title ?? '',
              body: m.body ?? '',
              ttl: Duration(milliseconds: ((m.ttlSeconds ?? 0) * 1000).round()),
              cardId: m.cardId,
              items: m.items,
              progress: m.progress,
              qr: m.qr,
            ),
          );
        }
      case HermesActionMessage m:
        _invokesSeen += 1;
        _lastCommand = m.name;
        _log('invoke:${m.name}');
        unawaited(_runAction(m));
      case HermesPromptMessage m:
        _log('approval prompt: ${m.title}');
        unawaited(_runPrompt(m));
      case HermesPromptCloseMessage m:
        _withdrawnPrompts.add(m.id);
        _closeApprovalPrompt(m.id);
      case HermesChoiceMessage m:
        if (!_choices.isClosed) _choices.add(m);
      case HermesChoiceCloseMessage m:
        if (!_choicesClosed.isClosed) _choicesClosed.add(m.id);
      case HermesStreamMessage m:
        _onStreamMarker(m);
      case HermesFaceMessage m:
        // One-colour face frame. We advertise colour faces (v2), so a
        // bits payload should not arrive; a null face always can (the
        // profile lost its face) and resets the stage to the mascot.
        if (m.bits == null && !_faceImages.isClosed) {
          _faceImages.add(
            GatewayFace(pngBytes: null, profile: m.profile, hash: m.hash),
          );
        }
      case HermesTurnEndMessage m:
        _audioTurns.remove(m.turn);
      case HermesErrorMessage m:
        _log('gateway error: ${m.message}');
      default:
        break;
    }
    if (!_linkEvents.isClosed) _linkEvents.add(null);
  }

  // -- approvals ------------------------------------------------------------

  Future<void> _runPrompt(HermesPromptMessage prompt) async {
    final timeout = prompt.ttlSeconds != null
        ? Duration(milliseconds: (prompt.ttlSeconds! * 1000).round())
        : const Duration(seconds: 120);
    final bool approved;
    try {
      approved = await _askApprovalPrompt(
        promptId: prompt.id,
        title: prompt.title,
        text: prompt.text,
        timeout: timeout,
      );
    } catch (e) {
      _log('approval prompt failed: $e');
      return;
    }
    if (_withdrawnPrompts.remove(prompt.id)) {
      _log('approval prompt ${prompt.id} was withdrawn; no reply sent');
      return;
    }
    _client?.replyPrompt(prompt.id, yes: approved);
    _log('approval prompt answered: ${approved ? 'yes' : 'no'}');
  }

  Future<bool> _askApprovalPrompt({
    required String promptId,
    required String title,
    required String text,
    required Duration timeout,
  }) {
    final injected = _askApproval;
    if (injected != null) {
      return injected(
        promptId: promptId,
        title: title,
        text: text,
        timeout: timeout,
      );
    }
    // Default path: the app's approval dialog (allow-once / deny; the
    // gateway only takes yes/no, so session/always choices also answer
    // this prompt yes and are recorded locally by ApprovalService).
    final future = ApprovalService.instance.requestApproval(
      title: title.isEmpty ? 'Hermes asks' : title,
      body: text,
      timeout: timeout,
    );
    final internalId = ApprovalService.instance.lastRequestId;
    if (internalId != null) _approvalIds[promptId] = internalId;
    return future.whenComplete(() => _approvalIds.remove(promptId));
  }

  void _closeApprovalPrompt(String promptId) {
    final injected = _closeApproval;
    if (injected != null) {
      injected(promptId);
      return;
    }
    final internalId = _approvalIds.remove(promptId);
    if (internalId != null) ApprovalService.instance.closeRequest(internalId);
  }

  // -- media streams (spoken replies, profile faces) ------------------------

  void _onStreamMarker(HermesStreamMessage m) {
    switch (m.type) {
      case 'audio.start':
        _audioSinks[m.stream] = _AudioSink(rate: m.rate ?? 24000, turn: m.turn);
        if (m.turn != null) _audioTurns.add(m.turn!);
      case 'audio.end':
        // Grace window: frames queued just ahead of this marker on the
        // client's binary stream may be delivered after it.
        final stream = m.stream;
        Timer(const Duration(milliseconds: 100), () {
          final sink = _audioSinks.remove(stream);
          if (sink != null && sink.bytes.isNotEmpty && !_spokenAudio.isClosed) {
            _spokenAudio.add(
              SpokenAudio(
                wavBytes: wavBytesForPcm(sink.bytes, sink.rate),
                rate: sink.rate,
                stream: stream,
                turn: sink.turn,
              ),
            );
          }
        });
      case 'audio.abort':
        _audioSinks.remove(m.stream);
      case 'face.start':
        final width = m.width ?? 0;
        final height = m.height ?? 0;
        if (width > 0 && height > 0) {
          _faceSinks[m.stream] = _FaceSink(
            width: width,
            height: height,
            profile: m.profile,
            hash: m.hash,
          );
        }
      case 'face.thumb.start':
        final width = m.width ?? 0;
        final height = m.height ?? 0;
        if (width > 0 && height > 0 && m.profile != null) {
          _thumbSinks[m.stream] = _FaceSink(
            width: width,
            height: height,
            profile: m.profile,
            hash: m.hash,
          );
        }
      case 'face.thumb.end':
        final stream = m.stream;
        Timer(const Duration(milliseconds: 100), () {
          final sink = _thumbSinks.remove(stream);
          if (sink == null || sink.profile == null) return;
          final needed = sink.width * sink.height * 2;
          if (sink.bytes.length < needed) return;
          final png = rgb565ToPng(
            Uint8List.sublistView(sink.bytes, 0, needed),
            sink.width,
            sink.height,
          );
          if (png == null) return;
          _profileThumbs[sink.profile!] = GatewayProfileThumb(
            pngBytes: png,
            hash: sink.hash,
          );
          _client?.recordThumbHash(sink.profile!, sink.hash);
          _notifyProfileState();
        });
      case 'face.thumb':
        // Bare face.thumb: the profile has no thumbnail any more.
        if (m.profile != null) {
          _profileThumbs.remove(m.profile);
          _client?.recordThumbHash(m.profile!, null);
          _notifyProfileState();
        }
      case 'face.end':
        // Same grace window as audio.end (see above).
        final stream = m.stream;
        Timer(const Duration(milliseconds: 100), () {
          final sink = _faceSinks.remove(stream);
          if (sink != null && !_faceImages.isClosed) {
            // The stream may carry blink/talk band rows after the still
            // (we advertise frames: false, but tolerate them): the still
            // is the first width*height RGB565 pixels.
            final needed = sink.width * sink.height * 2;
            final still = sink.bytes.length >= needed
                ? Uint8List.sublistView(sink.bytes, 0, needed)
                : sink.bytes;
            final png = rgb565ToPng(still, sink.width, sink.height);
            if (png != null) {
              _faceImages.add(
                GatewayFace(
                  pngBytes: png,
                  profile: sink.profile,
                  hash: sink.hash,
                ),
              );
            } else {
              _log('face frame too short: ${sink.bytes.length} bytes');
            }
          }
        });
      default:
        break;
    }
  }

  void _onBinaryFrame(HermesBinaryFrame frame) {
    switch (frame.channel) {
      case hermesChannelAudio:
        _audioSinks[frame.stream]?.add(frame.payload);
      case hermesChannelFace:
        _faceSinks[frame.stream]?.add(frame.payload);
        _thumbSinks[frame.stream]?.add(frame.payload);
      default:
        break;
    }
  }

  // -- device actions ---------------------------------------------------------

  Future<void> _runAction(HermesActionMessage action) async {
    // The Kotlin buddy's advertised spellings, mapped onto the
    // companion's own command set.
    var name = action.name;
    var args = action.args;
    switch (name) {
      case 'buddy.vibrate':
        name = 'phone.vibrate';
      case 'buddy.notify':
        name = 'phone.notify';
        args = {
          'title': args['title']?.toString() ?? 'Hermes',
          'text': args['body']?.toString() ?? '',
        };
      case 'buddy.battery':
        name = 'device.health';
      default:
        break;
    }
    Map<String, Object?> result;
    try {
      result = await _runCommand(name, args, null);
    } catch (e) {
      result = {'ok': false, 'error': '$e'};
    }
    final ok = result['ok'] == true;
    _resultsSent += 1;
    _lastCommandResult = '${action.name}:${ok ? 'ok' : 'error'}';
    _log('result:$_lastCommandResult');
    // The gateway hands `result` to the agent tool as-is: send the
    // executor's payload, not the {ok, payload} envelope (camera.capture
    // in particular must arrive as {format, width, height, image_b64}).
    final payload = result['payload'];
    var wire = payload is Map<String, Object?> ? payload : result;
    if (action.name == 'buddy.battery' && wire['battery_level'] is num) {
      wire = {...wire, 'battery_pct': (wire['battery_level'] as num).toInt()};
    }
    _client?.sendActionResult(
      action.id,
      ok: ok,
      result: wire,
      error: ok ? null : (result['error']?.toString() ?? 'command failed'),
    );
    if (!_linkEvents.isClosed) _linkEvents.add(null);
  }

  Future<void> dispose() async {
    await stop();
    await _state.close();
    await _chatEvents.close();
    await _displayCards.close();
    await _notices.close();
    await _workingStatus.close();
    await _pairingCtrl.close();
    await _spokenAudio.close();
    await _faceImages.close();
    await _choices.close();
    await _choicesClosed.close();
    await _profileState.close();
    await _linkEvents.close();
  }
}

/// Accumulates one spoken-reply audio stream's PCM16 frames.
class _AudioSink {
  _AudioSink({required this.rate, this.turn});

  final int rate;
  final String? turn;
  final BytesBuilder _builder = BytesBuilder();

  void add(Uint8List payload) => _builder.add(payload);
  Uint8List get bytes => _builder.toBytes();
  bool get isNotEmpty => _builder.isNotEmpty;
}

/// Accumulates one profile-face stream's RGB565 frames.
class _FaceSink {
  _FaceSink({
    required this.width,
    required this.height,
    this.profile,
    this.hash,
  });

  final int width;
  final int height;
  final String? profile;
  final String? hash;
  final BytesBuilder _builder = BytesBuilder();

  void add(Uint8List payload) => _builder.add(payload);
  Uint8List get bytes => _builder.toBytes();
}
