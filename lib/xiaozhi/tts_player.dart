import 'dart:async';
import 'dart:typed_data';

import 'package:just_audio/just_audio.dart';

import 'constants.dart';
import 'opus_utils.dart';

/// TTS playback, built on just_audio.
///
/// This is the piece the fork this app replaces got wrong: its
/// flutter_sound / taudio player failed with
/// `PlatformException(ERR_UNKNOWN, startPlayer() error)` on this phone
/// and then got stuck "Player is already initialized", so TTS never
/// played. This design makes that class of bug impossible:
///
/// * There is exactly ONE player for the whole life of the app. It is
///   created once, started once, and never recreated or disposed per
///   utterance — there is no per-utterance start/stop to get stuck in.
/// * The player pulls decoded PCM16 from a live stream (a 44-byte WAV
///   header, then PCM chunks as they arrive), so the first frame is fed
///   like any other and there is no "open, feed, close" dance.
/// * Every failure surfaces through [onError] and is shown in the chat
///   as a "Speaker error: ..." message — never silent.
///
/// The downlink sample rate is fixed at 24 kHz, from the server hello
/// (see docs/websocket.md in the ESP32 reference: "If the sample rate
/// differs from the device's output, it is resampled after decoding").
class TtsPlayer {
  TtsPlayer({required this.onError});

  /// Called once, on the first playback failure, with a readable message.
  final void Function(String message) onError;

  AudioPlayer? _player;
  final StreamController<List<int>> _feed = StreamController<List<int>>();
  bool _started = false;
  bool _errorReported = false;

  bool get started => _started;

  /// Creates the single long-lived player and starts it.
  ///
  /// Safe to call repeatedly; the second call is a no-op. The player
  /// waits in a buffering state until the first PCM frame arrives.
  Future<void> start() async {
    if (_started) return;
    final player = AudioPlayer(
      audioLoadConfiguration: const AudioLoadConfiguration(
        androidLoadControl: AndroidLoadControl(
          // The just_audio defaults (2.5 s to start, 5 s after a
          // rebuffer, 50 s of buffer) are tuned for music, not live
          // chat. These values keep the reply starting fast.
          minBufferDuration: Duration(seconds: 2),
          maxBufferDuration: Duration(seconds: 2),
          bufferForPlaybackDuration: Duration(milliseconds: 200),
          bufferForPlaybackAfterRebufferDuration: Duration(
            milliseconds: 300,
          ),
        ),
      ),
    );
    _player = player;
    player.playbackEventStream.listen(
      (_) {},
      onError: (Object e) => _report('Speaker error: $e'),
    );
    try {
      await player.setAudioSource(_WavStreamSource(_feed.stream));
      await player.play();
      _started = true;
    } catch (e) {
      _report('Speaker error: $e');
    }
  }

  /// Feeds one decoded PCM16 frame (24 kHz, mono) to the player.
  ///
  /// Frames fed before the player has pulled the stream are buffered by
  /// the stream controller, so the first frame is never lost.
  void feed(Uint8List pcm) {
    if (!_feed.isClosed) _feed.add(pcm);
  }

  /// True when the player has (nearly) caught up with the fed audio.
  ///
  /// Used by the client after a TTS stop: in auto (call) mode the
  /// microphone only restarts once the reply has finished playing, so
  /// the tail of the reply is not picked up as new user speech. This
  /// mirrors the ESP32's "wait for playback queue to drain" step.
  Future<bool> get isDrained async {
    final player = _player;
    if (player == null || !_started) return true;
    return player.bufferedPosition - player.position <
        const Duration(milliseconds: 300);
  }

  Future<void> dispose() async {
    await _feed.close();
    await _player?.dispose();
    _player = null;
  }

  void _report(String message) {
    if (_errorReported) return;
    _errorReported = true;
    onError(message);
  }
}

/// Serves the live PCM stream as a WAV stream to just_audio.
///
/// The WAV header declares an unknown data length (0xFFFFFFFF), which
/// is the standard way to stream PCM over a WAV container: the player
/// reads until the stream ends, and this stream only ends when the app
/// closes. The source is served exactly once.
class _WavStreamSource extends StreamAudioSource {
  _WavStreamSource(this._pcmStream);

  final Stream<List<int>> _pcmStream;
  bool _requested = false;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    if (_requested) {
      // A second request would mean the player restarted the source,
      // which this design must never do; answer with an empty stream.
      return StreamAudioResponse(
        sourceLength: null,
        contentLength: 0,
        offset: 0,
        stream: const Stream<List<int>>.empty(),
        contentType: 'audio/wav',
        rangeRequestsSupported: false,
      );
    }
    _requested = true;
    return StreamAudioResponse(
      sourceLength: null,
      contentLength: null,
      offset: 0,
      stream: _wavStream(),
      contentType: 'audio/wav',
      rangeRequestsSupported: false,
    );
  }

  Stream<List<int>> _wavStream() async* {
    yield OpusCodec.wavHeader(
      sampleRate: XConst.ttsSampleRate,
      channels: 1,
    );
    yield* _pcmStream;
  }
}
