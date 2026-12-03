import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import 'constants.dart';
import 'prefs.dart';

/// Microphone capture, built on the `record` package.
///
/// Configuration is the one proven on this phone:
/// * echoCancel: true (keeps the assistant's own speech out of the mic).
/// * noiseSuppress: false — noise suppression fragmented speech into
///   word-by-word pieces in the previous app's tests, breaking
///   recognition.
/// * 16 kHz, mono, PCM16, streamed in chunks; each chunk is encoded to
///   one 60 ms Opus frame by the caller.
///
/// The audio source is a user setting, not hard-coded: MIC (the normal
/// primary microphone) by default, CAMCORDER for phones whose primary
/// microphone is broken — on the original phone the bottom mic is dead
/// and only the top mic works, which is what CAMCORDER routes to.
class VoiceRecorder {
  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _streamSubscription;
  StreamSubscription<Amplitude>? _amplitudeSubscription;

  /// Current microphone level, 0.0 (quiet) to 1.0 (loud), updated about
  /// ten times a second. Drives the listening waveform in the UI.
  final ValueNotifier<double> level = ValueNotifier<double>(0);

  bool get isRecording => _recorder != null;

  /// Starts capturing. [onPcm] receives each raw PCM16 chunk.
  Future<bool> start({
    required void Function(Uint8List pcm) onPcm,
    required MicAudioSource audioSource,
  }) async {
    if (_recorder != null) return true;
    final hasPermission = await AudioRecorder().hasPermission();
    if (!hasPermission) return false;
    final recorder = AudioRecorder();
    _recorder = recorder;
    try {
      final stream = await recorder.startStream(
        RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          androidConfig: AndroidRecordConfig(
            audioSource:
                audioSource == MicAudioSource.camcorder
                    ? AndroidAudioSource.camcorder
                    : AndroidAudioSource.mic,
          ),
          echoCancel: true,
          noiseSuppress: false,
          numChannels: 1,
          sampleRate: XConst.micSampleRate,
        ),
      );
      _streamSubscription = stream.listen(onPcm);
      _amplitudeSubscription = recorder
          .onAmplitudeChanged(const Duration(milliseconds: 100))
          .listen((amplitude) {
            // record reports dB, roughly -50 (quiet) to 0 (loud).
            level.value = ((amplitude.current + 50) / 50).clamp(0.0, 1.0);
          });
      return true;
    } catch (_) {
      await _cleanup();
      return false;
    }
  }

  Future<void> stop() async {
    await _cleanup();
  }

  Future<void> _cleanup() async {
    await _streamSubscription?.cancel();
    await _amplitudeSubscription?.cancel();
    _streamSubscription = null;
    _amplitudeSubscription = null;
    final recorder = _recorder;
    _recorder = null;
    if (recorder != null) {
      if (await recorder.isRecording()) {
        await recorder.stop();
      }
      recorder.dispose();
    }
    level.value = 0;
  }

  Future<void> dispose() async => _cleanup();
}
