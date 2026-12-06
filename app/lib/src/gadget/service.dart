// Hermes-backed connection service (stage 2 of the Hermes Companion port).
//
// Replaces the Muse link stack: [GadgetService] now drives the stage-1
// [HermesGadgetClient] (WebSocket gadget protocol v1: device-key
// enrollment, HMAC auth, pairing codes, streaming chat, heartbeat +
// reconnect) and exposes the surface the app UI already consumes —
// connection state, chat events translated into the app's [ChatEvent]
// shape, display cards, notices, working status, and the link log /
// command counters for Dashboard and Diagnostics.
//
// Device actions arriving from the gateway ([HermesActionMessage]) are
// dispatched to the app's [RunCommand] (the CompanionExecutor over
// commands.dart / phone_actions.dart) and answered with
// [HermesGadgetClient.sendActionResult]. Advertising the action catalogue
// in hello and the approval/voice flows land in stage 3.

import 'dart:async';

import '../../app/activity_log.dart';
import 'chat_events.dart';
import 'hermes/hermes_client.dart';
import 'hermes/hermes_messages.dart';
import 'hermes/hermes_protocol.dart';
import 'hermes/hermes_store.dart';

export 'hermes/hermes_client.dart' show HermesConnectionState;
export 'hermes/hermes_messages.dart' show HermesPairingMessage;
export 'hermes/hermes_store.dart'
    show HermesCredentialStore, MemoryHermesCredentialStore, SecureHermesCredentialStore;

/// Runs one phone command and returns its result map (`ok` plus payload).
typedef RunCommand =
    Future<Map<String, Object?>> Function(
      String command,
      Map<String, Object?> params,
      int? timeoutMs,
    );

typedef ServiceLogger = void Function(String message);

void _nullLogger(String message) {}

/// UI-facing connection state.
enum ConnectionState {
  unpaired,
  connecting,
  connected,
  waiting,
  stopped,
}

/// A card overlay pushed by the server (`display` message).
class DisplayCard {
  const DisplayCard({required this.title, required this.body, required this.ttl});

  final String title;
  final String body;
  final Duration ttl;
}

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
  }) : _commands = commands,
       _runCommand = runCommand,
       _version = version,
       _deviceName = deviceName,
       _host = host,
       _port = port,
       _injectedClient = client,
       _credentialStore = credentialStore,
       _socketConnector = socketConnector,
       _logger = logger;

  final Map<String, Object?> _commands;
  final RunCommand _runCommand;
  final String _version;
  final ServiceLogger _logger;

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
  bool _running = false;
  bool _everPaired = false;
  bool _pairingForgotten = false;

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

  ConnectionState _connectionState = ConnectionState.unpaired;
  String _statusDetail = '';
  String? _agentName;
  int _invokesSeen = 0;
  int _resultsSent = 0;
  String _lastCommand = '';
  String _lastCommandResult = '';
  final List<String> _linkLog = [];
  final StreamController<void> _linkEvents =
      StreamController<void>.broadcast();

  Stream<ConnectionState> get onStateChanged => _state.stream;
  Stream<ChatEvent> get onChatEvent => _chatEvents.stream;
  Stream<DisplayCard> get onDisplayCard => _displayCards.stream;
  Stream<String> get onNotice => _notices.stream;
  Stream<String> get onWorkingStatus => _workingStatus.stream;
  Stream<HermesPairingMessage?> get onPairing => _pairingCtrl.stream;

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

  void cancelTurn() => _client?.cancelTurn();

  void newSession() => _client?.newSession();

  void _wireClient(HermesGadgetClient client) {
    _stateSub = client.states.listen((s) => _onHermesState(client, s));
    _chatSub = client.chatEvents.listen(_onChatEvent);
    _messageSub = client.messages.listen(_onMessage);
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
    _stateSub = null;
    _chatSub = null;
    _messageSub = null;
    _pairingSub = null;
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

  void _onChatEvent(HermesChatEvent event) {
    final (name, payload) = switch (event) {
      HermesTurnStarted e => (
        'delta.message_start',
        <String, Object?>{'message_id': e.turn, 'id': e.turn},
      ),
      HermesTranscript e => (
        'transcript',
        <String, Object?>{'text': e.text, 'transcript': e.text},
      ),
      HermesStatusUpdate e => (
        'agent.status',
        <String, Object?>{'status': e.text, 'activity_code': e.text},
      ),
      HermesReplyDelta e => (
        'delta.text_append',
        <String, Object?>{'message_id': e.turn, 'id': e.turn, 'text': e.text},
      ),
      HermesReply e => (
        'delta.message_done',
        <String, Object?>{
          'message_id': e.turn,
          'id': e.turn,
          'text': e.text,
          'content': e.text,
        },
      ),
      HermesTurnEnded e => (
        'delta.message_done',
        <String, Object?>{'message_id': e.turn, 'id': e.turn},
      ),
      HermesNotice e => ('notice', <String, Object?>{'text': e.text}),
    };
    if (event is HermesStatusUpdate && !_workingStatus.isClosed) {
      _workingStatus.add(event.text);
    }
    if (event is HermesNotice && !_notices.isClosed) {
      _notices.add(event.text);
    }
    if (!_chatEvents.isClosed) {
      _chatEvents.add(ChatEvent(event: name, payload: payload, raw: payload));
    }
  }

  void _onMessage(HermesMessage message) {
    switch (message) {
      case HermesWelcomeMessage m:
        if (m.profile != null && m.profile!.isNotEmpty) {
          _agentName = m.profile;
        }
        _log(
          m.paired
              ? 'welcome: paired session ${m.session}'
              : 'welcome: not paired yet',
        );
      case HermesDisplayMessage m:
        if (!_displayCards.isClosed) {
          _displayCards.add(
            DisplayCard(
              title: m.title ?? '',
              body: m.body ?? '',
              ttl: Duration(milliseconds: ((m.ttlSeconds ?? 0) * 1000).round()),
            ),
          );
        }
      case HermesActionMessage m:
        _invokesSeen += 1;
        _lastCommand = m.name;
        _log('invoke:${m.name}');
        unawaited(_runAction(m));
      case HermesErrorMessage m:
        _log('gateway error: ${m.message}');
      default:
        break;
    }
    if (!_linkEvents.isClosed) _linkEvents.add(null);
  }

  Future<void> _runAction(HermesActionMessage action) async {
    Map<String, Object?> result;
    try {
      result = await _runCommand(action.name, action.args, null);
    } catch (e) {
      result = {'ok': false, 'error': '$e'};
    }
    final ok = result['ok'] == true;
    _resultsSent += 1;
    _lastCommandResult = '${action.name}:${ok ? 'ok' : 'error'}';
    _log('result:$_lastCommandResult');
    _client?.sendActionResult(
      action.id,
      ok: ok,
      result: result,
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
    await _linkEvents.close();
  }
}
