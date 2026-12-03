import 'dart:math';
import 'dart:typed_data';

import 'package:opus_dart/opus_dart.dart';
import 'package:opus_flutter/opus_flutter.dart' as opus_flutter;

import 'constants.dart';

/// Opus encoding/decoding plus the helpers the audio path needs.
///
/// The encoder and the decoder are separate objects on purpose, because
/// they run at different sample rates — this is the detail the fork this
/// app replaces got wrong (it used one rate for both directions):
///
/// * encode (microphone uplink): 16 kHz, mono, 60 ms frames.
/// * decode (server TTS downlink): 24 kHz, mono.
class OpusCodec {
  static SimpleOpusEncoder? _encoder;
  static SimpleOpusDecoder? _decoder;

  /// Loads the Opus native library and creates the encoder and decoder.
  static Future<void> init() async {
    initOpus(await opus_flutter.load());
    _encoder = SimpleOpusEncoder(
      sampleRate: XConst.micSampleRate,
      channels: 1,
      application: Application.voip,
    );
    _decoder = SimpleOpusDecoder(
      sampleRate: XConst.ttsSampleRate,
      channels: 1,
    );
  }

  static void dispose() {
    _encoder?.destroy();
    _decoder?.destroy();
    _encoder = null;
    _decoder = null;
  }

  /// Encodes raw 16-bit PCM (16 kHz, mono) into one Opus frame.
  ///
  /// The input is padded with zeros or truncated to exactly one 60 ms
  /// frame (960 samples), matching how the microphone stream delivers
  /// chunks of varying length. Synchronous: the native call is fast.
  static Uint8List? pcmToOpus(Uint8List pcmBytes) {
    final encoder = _encoder;
    if (encoder == null) return null;
    final frameSize = (XConst.micSampleRate * XConst.frameDurationMs) ~/ 1000;
    final pcmInt16 = Int16List.fromList(
      List.generate(
        pcmBytes.length ~/ 2,
        (i) => pcmBytes[i * 2] | (pcmBytes[i * 2 + 1] << 8),
      ),
    );
    final Int16List frame;
    if (pcmInt16.length < frameSize) {
      frame = Int16List(frameSize);
      frame.setAll(0, pcmInt16);
    } else {
      frame = pcmInt16.sublist(0, frameSize);
    }
    try {
      return encoder.encode(input: frame);
    } catch (_) {
      return null;
    }
  }

  /// Decodes one Opus frame from the server into raw 16-bit PCM
  /// (24 kHz, mono). A 60 ms frame is 1440 samples.
  static Uint8List? opusToPcm(Uint8List opusBytes) {
    final decoder = _decoder;
    if (decoder == null) return null;
    try {
      final pcm = decoder.decode(input: opusBytes);
      final bytes = Uint8List(pcm.length * 2);
      bytes.buffer.asInt16List().setAll(0, pcm);
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// A 44-byte WAV header for a live PCM16 stream of unknown length.
  ///
  /// The RIFF chunk size and the data chunk size are 0xFFFFFFFF ("unknown
  /// length"), which is what makes an endless stream a valid WAV for the
  /// ExoPlayer-based player used by [just_audio] in this app.
  static Uint8List wavHeader({required int sampleRate, int channels = 1}) {
    const bitsPerSample = 16;
    final byteRate = sampleRate * channels * bitsPerSample ~/ 8;
    final blockAlign = channels * bitsPerSample ~/ 8;
    final buffer = Uint8List(44);
    final data = ByteData.view(buffer.buffer);

    void writeString(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        buffer[offset + i] = value.codeUnitAt(i);
      }
    }

    writeString(0, 'RIFF');
    // Build #1 declared both sizes unknown (0xFFFFFFFF). ExoPlayer's
    // WAV extractor cannot handle an unknown-length data chunk from a
    // non-seekable stream and fails the source ("(0) Source error").
    // Declare a large finite length instead: 0x40000000 bytes of PCM
    // is ~6 hours at 24 kHz mono 16-bit, effectively infinite for a
    // chat session, and ExoPlayer reads it sequentially with no seek.
    data.setUint32(4, 0x40000024, Endian.little);
    writeString(8, 'WAVE');
    writeString(12, 'fmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little); // PCM
    data.setUint16(22, channels, Endian.little);
    data.setUint32(24, sampleRate, Endian.little);
    data.setUint32(28, byteRate, Endian.little);
    data.setUint16(32, blockAlign, Endian.little);
    data.setUint16(34, bitsPerSample, Endian.little);
    writeString(36, 'data');
    data.setUint32(40, 0x40000000, Endian.little);
    return buffer;
  }

  /// Generates a stable per-install device MAC address for the Device-Id
  /// header and OTA activation.
  ///
  /// It is a unicast, locally-administered address (first octet's low
  /// bits `10`): safe to use as an identifier and never a real device
  /// MAC. The client stores it in preferences so it stays the same
  /// across restarts — the server binds the device to it.
  static String generateUnicastMacAddress() {
    final random = Random.secure();
    final bytes = List<int>.generate(6, (_) => random.nextInt(256));
    // Clear multicast bit, set locally-administered bit.
    bytes[0] = (bytes[0] & 0xFE) | 0x02;
    return bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join(':')
        .toUpperCase();
  }
}
