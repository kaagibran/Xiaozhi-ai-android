/// Constants for the Xiaozhi client.
///
/// Audio rates follow the official xiaozhi-esp32 protocol
/// (docs/websocket.md): the phone sends microphone audio at 16 kHz and the
/// server sends TTS audio at 24 kHz. They are intentionally different —
///
/// the fork this app replaces used one rate for both directions, which
/// would also have made TTS play slow and deep even if its player worked.
class XConst {
  static const String appName = 'xiaozhi';

  static const String defaultOtaUrl =
      'https://api.tenclass.net/xiaozhi/ota/';
  static const String defaultWebsocketUrl =
      'wss://api.tenclass.net/xiaozhi/v1/';

  /// Microphone (uplink) sample rate in Hz.
  static const int micSampleRate = 16000;

  /// Server TTS (downlink) sample rate in Hz.
  static const int ttsSampleRate = 24000;

  /// Opus frame duration in milliseconds, both directions.
  static const int frameDurationMs = 60;

  /// Protocol version sent in the WebSocket headers.
  static const int protocolVersion = 1;

  /// How long without any incoming socket data before the channel is
  /// considered dead (mirrors Protocol::IsTimeout in the ESP32 reference).
  static const Duration channelTimeout = Duration(seconds: 120);

  /// How long to wait for the server hello after connecting.
  ///
  /// Build #1 used 10 s (the ESP32 value) and the app gave up with
  /// "Could not reach the assistant server" while the fork client —
  /// which waits indefinitely — connects fine from the same phone.
  /// The server can be slow from here, so 30 s.
  static const Duration helloTimeout = Duration(seconds: 30);
}
