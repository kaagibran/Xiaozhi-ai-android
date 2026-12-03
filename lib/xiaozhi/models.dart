import 'package:uuid/uuid.dart';

/// Device states, mirroring the ESP32 reference (device_state.h).
///
/// Only the states a phone client can be in are kept: the ESP32 also has
/// wifi-configuring, notifying, upgrading and audio-testing states, which
/// do not apply here.
enum DeviceState {
  unknown,
  starting,
  idle,
  connecting,
  listening,
  speaking,
  activating,
  error,
}

/// Listening modes, mirroring the ESP32 reference (protocol.h).
///
/// * [auto] — the server decides when the user stopped talking (VAD).
///   Used by the call screen: after the assistant finishes speaking the
///   client listens again automatically.
/// * [manual] — the user decides: hold-to-talk starts listening, releasing
///   the button stops it.
enum ListeningMode { auto, manual }

/// One chat message, shown in the message list and stored in sqflite.
class ChatMessage {
  final String id;
  final String text;

  /// true = sent by the user (right side), false = assistant (left side).
  final bool sendByMe;

  /// true = a status / error note, shown as a centered pill, not stored.
  final bool isSystem;

  final DateTime createdAt;

  ChatMessage({
    required this.id,
    required this.text,
    required this.sendByMe,
    this.isSystem = false,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  factory ChatMessage.user(String text) =>
      ChatMessage(id: const Uuid().v4(), text: text, sendByMe: true);

  factory ChatMessage.assistant(String text) =>
      ChatMessage(id: const Uuid().v4(), text: text, sendByMe: false);

  factory ChatMessage.system(String text) => ChatMessage(
    id: const Uuid().v4(),
    text: text,
    sendByMe: false,
    isSystem: true,
  );

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    return ChatMessage(
      id: json['id'] as String,
      text: json['data'] as String,
      sendByMe: 1 == json['send_by_me'],
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        json['created_at'] as int,
      ),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'data': text,
      'send_by_me': sendByMe ? 1 : 0,
      'created_at': createdAt.millisecondsSinceEpoch,
    };
  }
}

/// Audio parameters of the hello exchange (websocket protocol, v1).
class AudioParams {
  final int channels;
  final String format;
  final int frameDuration;
  final int sampleRate;

  const AudioParams({
    required this.channels,
    required this.format,
    required this.frameDuration,
    required this.sampleRate,
  });

  Map<String, dynamic> toJson() {
    return {
      'channels': channels,
      'format': format,
      'frame_duration': frameDuration,
      'sample_rate': sampleRate,
    };
  }

  factory AudioParams.fromJson(Map<String, dynamic> json) {
    return AudioParams(
      channels: json['channels'] as int,
      format: json['format'] as String,
      frameDuration: json['frame_duration'] as int,
      sampleRate: json['sample_rate'] as int,
    );
  }
}

/// One text JSON message on the WebSocket (hello / stt / tts / llm / ...).
class XiaozhiMessage {
  static const String typeHello = 'hello';
  static const String typeSpeechToText = 'stt';
  static const String typeTextToSpeech = 'tts';
  static const String typeLlm = 'llm';
  static const String typeListen = 'listen';

  static const String stateStart = 'start';
  static const String stateStop = 'stop';
  static const String stateDetect = 'detect';
  static const String stateSentenceStart = 'sentence_start';
  static const String stateSentenceEnd = 'sentence_end';

  static const String modeAuto = 'auto';
  static const String modeManual = 'manual';
  static const String modeRealtime = 'realtime';

  final String type;
  final String? transport;
  final int? version;
  final AudioParams? audioParams;
  final String? sessionId;
  final String? state;
  final String? emotion;
  final String? text;
  final String? mode;

  const XiaozhiMessage({
    required this.type,
    this.transport,
    this.version,
    this.audioParams,
    this.sessionId,
    this.state,
    this.emotion,
    this.text,
    this.mode,
  });

  Map<String, dynamic> toJson() {
    return {
      'type': type,
      'version': version,
      'transport': transport,
      'audio_params': audioParams?.toJson(),
      'session_id': sessionId,
      'state': state,
      'emotion': emotion,
      'text': text,
      'mode': mode,
    };
  }

  factory XiaozhiMessage.fromJson(Map<String, dynamic> json) {
    return XiaozhiMessage(
      type: json['type'] as String,
      transport: json['transport'] as String?,
      version: json['version'] as int?,
      audioParams:
          json['audio_params'] == null
              ? null
              : AudioParams.fromJson(
                json['audio_params'] as Map<String, dynamic>,
              ),
      sessionId: json['session_id'] as String?,
      state: json['state'] as String?,
      emotion: json['emotion'] as String?,
      text: json['text'] as String?,
      mode: json['mode'] as String?,
    );
  }
}
