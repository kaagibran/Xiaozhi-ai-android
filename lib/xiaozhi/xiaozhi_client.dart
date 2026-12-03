import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../ui/camera_preview_page.dart';

import 'constants.dart';
import 'mcp_handler.dart';
import 'models.dart';
import 'opus_utils.dart';
import 'prefs.dart';
import 'storage.dart';
import 'tts_player.dart';
import 'voice_recorder.dart';

/// The Xiaozhi client: WebSocket protocol + state machine + audio wiring.
///
/// The state machine and message flow are a port of the official
/// xiaozhi-esp32 implementation (main/application.cc and
/// main/protocols/websocket_protocol.cc):
///
/// * states: unknown / starting / idle / connecting / listening /
///   speaking / activating / error (device_state.h).
/// * hello carries the 16 kHz uplink audio params and `mcp: true`.
/// * `tts` start → speaking (mic off, decoder reset); `tts` stop →
///   listening again in auto mode (after the playback queue drains) or
///   idle in manual mode.
/// * `stt` text → user message; `tts` sentence_start text → assistant
///   message; `mcp` → [McpHandler].
/// * incoming audio is decoded ONLY while speaking.
/// * hold-to-talk is manual mode; the call screen is auto mode.
/// * the channel is considered dead after 120 s without incoming data.
class XiaozhiClient extends ChangeNotifier {
  XiaozhiClient({required this.navigatorKey}) {
    _mcp = McpHandler(capturePhoto: _capturePhoto);
  }

  /// The app's navigator key, used to open the camera preview page
  /// from code that has no BuildContext (the server-triggered photo
  /// tool).
  final GlobalKey<NavigatorState> navigatorKey;

  DeviceState _state = DeviceState.unknown;
  DeviceState get state => _state;

  ListeningMode _listeningMode = ListeningMode.auto;

  bool _onCall = false;
  bool get isOnCall => _onCall;

  bool _muted = false;
  bool get isMuted => _muted;

  bool get isListening => _state == DeviceState.listening;
  bool get isSpeaking => _state == DeviceState.speaking;

  final List<ChatMessage> _messages = [];
  List<ChatMessage> get messages => List.unmodifiable(_messages);

  /// The 6-digit pairing code from the OTA check, or null when the
  /// device is already activated. The UI shows the activation dialog
  /// while this is set.
  String? activationCode;

  /// The message that came with the activation code (usually the URL
  /// to open to pair the device).
  String? activationMessage;

  String? sessionId;

  /// TTS sample rate from the server hello (24 kHz per the protocol).
  int serverSampleRate = XConst.ttsSampleRate;

  /// Live microphone level (0..1) for the listening waveform.
  ValueNotifier<double> get micLevel => _recorder.level;

  /// Synthetic speaking level (0..1) for the speaking waveform.
  final ValueNotifier<double> speakingLevel = ValueNotifier<double>(0);

  WebSocketChannel? _channel;
  StreamSubscription? _socketSubscription;
  Completer<void>? _helloCompleter;
  Timer? _watchdogTimer;
  Timer? _shimmerTimer;
  DateTime _lastIncoming = DateTime.now();
  bool _closing = false;
  bool _initialized = false;
  double _shimmerPhase = 0;

  late final TtsPlayer _tts = TtsPlayer(
    onError: (message) => _addSystemMessage(message),
  );
  final VoiceRecorder _recorder = VoiceRecorder();
  late final McpHandler _mcp;

  String get statusText {
    switch (_state) {
      case DeviceState.unknown:
      case DeviceState.starting:
        return 'Starting…';
      case DeviceState.connecting:
        return 'Connecting…';
      case DeviceState.listening:
        return 'Listening…';
      case DeviceState.speaking:
        return 'Speaking…';
      case DeviceState.activating:
        return 'Waiting for activation…';
      case DeviceState.error:
        return 'Connection failed';
      case DeviceState.idle:
        return 'Tap and hold to talk';
    }
  }

  /// Starts everything: preferences, history, the Opus codec, the
  /// single long-lived TTS player, the OTA activation check and the
  /// WebSocket channel. Safe to call once, from main().
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    _setState(DeviceState.starting);
    await Prefs.init();
    await Storage.init();
    await OpusCodec.init();
    _messages.addAll(await Storage.getMessages(limit: 50));
    notifyListeners();
    // The player is created once and lives for the whole app run.
    await _tts.start();
    // Activation check and channel open run in parallel, like the
    // reference: activation is about pairing, not about connecting.
    unawaited(_checkActivation());
    await _openChannel();
    if (_state == DeviceState.connecting) _setState(DeviceState.idle);
    _watchdogTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _checkWatchdog(),
    );
  }

  /// Reconnects with the current settings (used after editing the
  /// settings page).
  Future<void> reconnect() async {
    _closing = true;
    await _socketSubscription?.cancel();
    await _channel?.sink.close();
    _closing = false;
    _channel = null;
    _socketSubscription = null;
    await _openChannel();
    if (_state == DeviceState.connecting) _setState(DeviceState.idle);
  }

  // ------------------------------------------------------------------
  // User actions
  // ------------------------------------------------------------------

  /// Hold-to-talk pressed. Mirrors the ESP32 StartListening event:
  /// idle → listening (manual); speaking → abort, then listening
  /// (manual).
  Future<void> startListeningManual() async {
    if (_state == DeviceState.listening) return;
    if (_state == DeviceState.speaking) _sendAbort();
    _listeningMode = ListeningMode.manual;
    await _ensureChannel();
    _enterListening(ListeningMode.manual);
  }

  /// Hold-to-talk released. Mirrors the ESP32 StopListening event:
  /// listening → send stop → idle.
  Future<void> stopListeningManual() async {
    if (_state != DeviceState.listening) return;
    _sendListenStop();
    await _recorder.stop();
    _setState(DeviceState.idle);
  }

  /// Enters call mode: continuous auto-listen, like a phone call.
  /// Mirrors the ESP32 ToggleChat event from idle.
  Future<void> startCall() async {
    _onCall = true;
    _listeningMode = ListeningMode.auto;
    if (_state == DeviceState.listening) return;
    if (_state == DeviceState.speaking) {
      // The server's tts stop takes us back to listening (auto).
      _sendAbort();
      return;
    }
    await _ensureChannel();
    _enterListening(ListeningMode.auto);
  }

  /// Leaves call mode. Mirrors ToggleChat from listening/speaking.
  Future<void> stopCall() async {
    _onCall = false;
    if (_state == DeviceState.listening) {
      _sendListenStop();
      await _recorder.stop();
      _setState(DeviceState.idle);
    } else if (_state == DeviceState.speaking) {
      _sendAbort();
      _setState(DeviceState.idle);
    }
    notifyListeners();
  }

  /// Interrupts the assistant mid-reply (tap the mic while speaking).
  void abortSpeaking() {
    if (_state != DeviceState.speaking) return;
    _sendAbort();
    // The server answers with a tts stop, which moves us to idle in
    // manual mode or back to listening in auto mode.
  }

  /// Sends a typed message. Mirrors the ESP32 wake-word-detected
  /// message: a `listen` / `detect` with the text.
  Future<void> sendText(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    _addMessage(ChatMessage.user(trimmed));
    await _ensureChannel();
    _channel?.sink.add(
      jsonEncode({
        'session_id': sessionId,
        'type': XiaozhiMessage.typeListen,
        'state': XiaozhiMessage.stateDetect,
        'text': trimmed,
      }),
    );
  }

  void setMuted(bool value) {
    _muted = value;
    notifyListeners();
  }

  /// Opens the in-app camera preview and returns the photo bytes, or
  /// null when the user cancels or the camera is unavailable.
  ///
  /// Used by the server-triggered photo tool and by the manual camera
  /// button alike, so both respect the saved front/rear choice.
  Future<Uint8List?> _capturePhoto() async {
    final navigator = navigatorKey.currentState;
    if (navigator == null) return null;
    final cameraStatus = await Permission.camera.request();
    if (!cameraStatus.isGranted) return null;
    final file = await navigator.push<XFile>(
      MaterialPageRoute<XFile>(
        builder: (_) => CameraPreviewPage(lens: Prefs.cameraLens),
      ),
    );
    if (file == null) return null;
    return file.readAsBytes();
  }

  /// Manual camera button: take a photo and ask the assistant what
  /// it sees. The vision answer comes back as an assistant message.
  Future<void> takePhotoManually() async {
    final bytes = await _capturePhoto();
    if (bytes == null) return;
    if ((_mcp.visionUrl ?? '').isEmpty) {
      _addSystemMessage(
        'Photo taken, but the server has not shared a vision endpoint '
        'yet. Try again once the assistant is connected.',
      );
      return;
    }
    _addMessage(ChatMessage.user('[Photo] What do you see?'));
    try {
      final answer = await _mcp.explainPhoto(bytes, 'What do you see?');
      _addMessage(ChatMessage.assistant(answer));
    } catch (e) {
      _addSystemMessage('Could not analyze the photo: $e');
    }
  }

  /// Dismisses the activation dialog (the code stays valid until the
  /// device is paired in the console).
  void clearActivationCode() {
    activationCode = null;
    activationMessage = null;
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // State machine
  // ------------------------------------------------------------------

  void _setState(DeviceState next) {
    if (_state == next) return;
    _state = next;
    notifyListeners();
  }

  void _enterListening(ListeningMode mode, {bool waitForDrain = false}) {
    _listeningMode = mode;
    _setState(DeviceState.listening);
    if (waitForDrain) {
      unawaited(_waitForDrainThenListen());
    } else {
      unawaited(_startListeningAudio());
    }
  }

  /// Sends `listen` / `start` and starts the microphone.
  Future<void> _startListeningAudio() async {
    if (_state != DeviceState.listening) return;
    _channel?.sink.add(
      jsonEncode({
        'session_id': sessionId,
        'type': XiaozhiMessage.typeListen,
        'state': XiaozhiMessage.stateStart,
        'mode':
            _listeningMode == ListeningMode.auto
                ? XiaozhiMessage.modeAuto
                : XiaozhiMessage.modeManual,
      }),
    );
    final started = await _recorder.start(
      onPcm: _onMicPcm,
      audioSource: Prefs.audioSource,
    );
    if (!started) {
      _addSystemMessage('Microphone permission denied.');
      _setState(DeviceState.idle);
    }
  }

  /// In auto mode the microphone only restarts once the reply has
  /// finished playing, so the tail of the reply is not picked up as
  /// new user speech. This mirrors the ESP32 waiting for the playback
  /// queue to drain (MAIN_EVENT_PLAYBACK_DRAINED).
  Future<void> _waitForDrainThenListen() async {
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (DateTime.now().isBefore(deadline)) {
      if (_state != DeviceState.listening) return;
      if (await _tts.isDrained) break;
      await Future.delayed(const Duration(milliseconds: 100));
    }
    if (_state != DeviceState.listening) return;
    await _startListeningAudio();
  }

  void _enterSpeaking() {
    unawaited(_recorder.stop());
    _setState(DeviceState.speaking);
    _shimmerTimer?.cancel();
    _shimmerPhase = 0;
    _shimmerTimer = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) {
        _shimmerPhase += 0.35;
        speakingLevel.value = (0.45 +
                0.3 * sin(_shimmerPhase) +
                0.15 * sin(_shimmerPhase * 2.7))
            .clamp(0.1, 1.0);
      },
    );
  }

  void _stopShimmer() {
    _shimmerTimer?.cancel();
    _shimmerTimer = null;
    speakingLevel.value = 0;
  }

  void _onTtsStop() {
    // Only act while speaking: if we already moved to listening (for
    // example after aborting into hold-to-talk), the stop is stale.
    if (_state != DeviceState.speaking) return;
    _stopShimmer();
    if (_listeningMode == ListeningMode.manual) {
      _setState(DeviceState.idle);
    } else {
      _enterListening(ListeningMode.auto, waitForDrain: true);
    }
  }

  void _onMicPcm(Uint8List pcm) {
    if (_muted) return;
    if (_state != DeviceState.listening) return;
    final opus = OpusCodec.pcmToOpus(pcm);
    if (opus != null && _state == DeviceState.listening) {
      _channel?.sink.add(opus);
    }
  }

  // ------------------------------------------------------------------
  // WebSocket
  // ------------------------------------------------------------------

  Future<void> _ensureChannel() async {
    if (_channel != null) return;
    await _openChannel();
    if (_state == DeviceState.connecting) _setState(DeviceState.idle);
  }

  Future<void> _openChannel() async {
    if (_channel != null) return;
    _setState(DeviceState.connecting);
    final wsUrl = Prefs.websocketUrl;
    final mac = await Prefs.macAddress;
    _helloCompleter = Completer<void>();
    try {
      // Headers match the fork client that is proven to connect from
      // this phone: Protocol-Version + Device-Id only. The extra
      // Client-Id header the first build sent is not part of that
      // proven handshake, so it is dropped.
      final channel = IOWebSocketChannel.connect(
        Uri.parse(wsUrl),
        headers: {
          'Protocol-Version': XConst.protocolVersion.toString(),
          'Device-Id': mac,
        },
      );
      _channel = channel;
      _socketSubscription = channel.stream.listen(
        _onSocketData,
        onError: _onSocketError,
        onDone: _onSocketDone,
      );
      _lastIncoming = DateTime.now();
      channel.sink.add(jsonEncode(_helloMessage()));
      // Wait up to 10 s for the server hello, like the ESP32 does.
      await _helloCompleter!.future.timeout(XConst.helloTimeout);
    } catch (_) {
      await _closeChannelSilently();
      _addSystemMessage(
        'Could not reach the assistant server. Check your connection '
        'and try again.',
      );
      _setState(DeviceState.error);
    }
  }

  Map<String, dynamic> _helloMessage() {
    // Hello matches the ESP32 reference shape (version + mcp only).
    // Build #1 also sent the unproven `mcp_20260728` and `aec` feature
    // flags; the fork client that connects fine from this phone sends
    // neither, so they are dropped. `mcp: true` stays: it is what
    // tells the server this client supports the camera tool.
    return {
      'type': XiaozhiMessage.typeHello,
      'version': XConst.protocolVersion,
      'features': {'mcp': true},
      'transport': 'websocket',
      'audio_params': const AudioParams(
        channels: 1,
        format: 'opus',
        frameDuration: XConst.frameDurationMs,
        sampleRate: XConst.micSampleRate,
      ).toJson(),
    };
  }

  Future<void> _onSocketData(dynamic data) async {
    _lastIncoming = DateTime.now();
    if (data is String) {
      final decoded = jsonDecode(data);
      if (decoded is! Map<String, dynamic>) return;
      if (decoded['type'] == 'mcp') {
        final response = await _mcp.handle(
          decoded,
          sessionId: sessionId,
        );
        if (response != null) _channel?.sink.add(jsonEncode(response));
        return;
      }
      final message = XiaozhiMessage.fromJson(decoded);
      if (message.sessionId != null) sessionId = message.sessionId;
      if (message.audioParams != null) {
        // The server hello carries the TTS rate (24 kHz). The player
        // is fixed at 24 kHz, so this is recorded, not applied.
        serverSampleRate = message.audioParams!.sampleRate;
      }
      switch (message.type) {
        case XiaozhiMessage.typeHello:
          _helloCompleter?.complete();
          break;
        case XiaozhiMessage.typeTextToSpeech:
          if (message.state == XiaozhiMessage.stateStart) {
            _enterSpeaking();
          } else if (message.state == XiaozhiMessage.stateStop) {
            _onTtsStop();
          } else if (message.state ==
                  XiaozhiMessage.stateSentenceStart &&
              message.text != null) {
            _addMessage(ChatMessage.assistant(message.text!));
          }
          break;
        case XiaozhiMessage.typeSpeechToText:
          if (message.text != null) {
            _addMessage(ChatMessage.user(message.text!));
          }
          break;
        case XiaozhiMessage.typeLlm:
          // Emotion only — the phone has no emotion UI.
          break;
        case 'alert':
          final alertText =
              decoded['message'] as String? ?? decoded['text'] as String?;
          if (alertText != null) _addSystemMessage(alertText);
          break;
        case 'system':
          // Reboot and similar device commands do not apply to a phone.
          break;
      }
    } else if (data is List<int>) {
      // Binary frames are raw Opus audio. Decoded ONLY while speaking,
      // like the ESP32 reference — frames arriving in any other state
      // are dropped.
      if (_state != DeviceState.speaking) return;
      final opus = data is Uint8List ? data : Uint8List.fromList(data);
      final pcm = OpusCodec.opusToPcm(opus);
      if (pcm != null) _tts.feed(pcm);
    }
  }

  void _onSocketError(Object error) {
    if (_closing) return;
    _addSystemMessage('Connection lost: $error');
    _channel = null;
    _setState(DeviceState.error);
  }

  void _onSocketDone() {
    if (_closing) return;
    _channel = null;
    if (_state == DeviceState.listening ||
        _state == DeviceState.speaking) {
      _addSystemMessage('Connection closed.');
      _setState(DeviceState.idle);
    }
  }

  Future<void> _closeChannelSilently() async {
    _closing = true;
    await _socketSubscription?.cancel();
    await _channel?.sink.close();
    _closing = false;
    _channel = null;
    _socketSubscription = null;
  }

  void _checkWatchdog() {
    final channel = _channel;
    if (channel == null) return;
    if (DateTime.now().difference(_lastIncoming) >
        XConst.channelTimeout) {
      unawaited(_closeChannelSilently());
      _addSystemMessage('Connection timed out.');
      _setState(DeviceState.error);
    }
  }

  void _sendListenStop() {
    _channel?.sink.add(
      jsonEncode({
        'session_id': sessionId,
        'type': XiaozhiMessage.typeListen,
        'state': XiaozhiMessage.stateStop,
      }),
    );
  }

  void _sendAbort() {
    _channel?.sink.add(
      jsonEncode({'session_id': sessionId, 'type': 'abort'}),
    );
  }

  // ------------------------------------------------------------------
  // Activation (OTA)
  // ------------------------------------------------------------------

  /// Checks with the OTA endpoint whether this device is activated.
  /// If it is not, the response carries a 6-digit activation code,
  /// which the UI shows so the user can pair the device in the console.
  Future<void> _checkActivation() async {
    try {
      final mac = await Prefs.macAddress;
      final response = await Dio().post<Map<String, dynamic>>(
        Prefs.otaUrl,
        data: {
          'mac_address': mac,
          'application': {'name': 'xiaozhi'},
        },
        options: Options(
          headers: {'Device-Id': mac},
          contentType: 'application/json',
        ),
      );
      final data = response.data;
      if (data == null) return;
      final activation = data['activation'];
      if (activation is Map<String, dynamic>) {
        final code = activation['code'] as String?;
        if (code != null && code.isNotEmpty) {
          activationCode = code;
          activationMessage = activation['message'] as String?;
          notifyListeners();
        }
      }
    } catch (_) {
      // Silent: a failed OTA check does not block chatting, and the
      // WebSocket hello wait reports a dead server separately.
    }
  }

  // ------------------------------------------------------------------
  // Messages
  // ------------------------------------------------------------------

  void _addMessage(ChatMessage message) {
    _messages.add(message);
    if (_messages.length > 200) {
      _messages.removeRange(0, _messages.length - 200);
    }
    unawaited(Storage.saveMessage(message));
    notifyListeners();
  }

  void _addSystemMessage(String text) {
    _messages.add(ChatMessage.system(text));
    if (_messages.length > 200) {
      _messages.removeRange(0, _messages.length - 200);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _watchdogTimer?.cancel();
    _stopShimmer();
    unawaited(_closeChannelSilently());
    unawaited(_recorder.dispose());
    unawaited(_tts.dispose());
    OpusCodec.dispose();
    speakingLevel.dispose();
    super.dispose();
  }
}
