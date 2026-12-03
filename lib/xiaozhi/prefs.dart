import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'constants.dart';
import 'opus_utils.dart';

/// Which Android audio source the microphone uses.
///
/// * [mic] — the normal primary microphone. The default on a fresh
///   install: what every phone expects.
/// * [camcorder] — routes to the top microphone on phones where the
///   primary (bottom) microphone is broken.
enum MicAudioSource { mic, camcorder }

/// Which camera the photo tool uses. The last choice is remembered:
/// both the server-triggered photo tool and the manual camera button
/// use it.
enum CameraLens { rear, front }

/// App settings, stored in SharedPreferences.
///
/// The MAC address and the client UUID are generated once and kept stable
/// per install: the server binds the device (and its activation) to them,
/// so changing them would force a new pairing.
class Prefs {
  static const String _keyOtaUrl = 'ota_url';
  static const String _keyWebsocketUrl = 'websocket_url';
  static const String _keyMacAddress = 'mac_address';
  static const String _keyClientId = 'client_id';
  static const String _keyAudioSource = 'audio_source';
  static const String _keyCameraLens = 'camera_lens';

  static SharedPreferences? _prefs;

  static Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();
    // Generate the stable per-install identifiers on first run.
    await macAddress;
    await clientId;
  }

  static String get otaUrl =>
      _prefs?.getString(_keyOtaUrl) ?? XConst.defaultOtaUrl;

  static String get websocketUrl =>
      _prefs?.getString(_keyWebsocketUrl) ?? XConst.defaultWebsocketUrl;

  static Future<String> get macAddress async {
    var mac = _prefs?.getString(_keyMacAddress);
    if (mac == null || mac.isEmpty) {
      mac = OpusCodec.generateUnicastMacAddress();
      await _prefs?.setString(_keyMacAddress, mac);
    }
    return mac;
  }

  static Future<String> get clientId async {
    var id = _prefs?.getString(_keyClientId);
    if (id == null || id.isEmpty) {
      // A random UUID v4, stored so the Client-Id header is stable.
      id = const Uuid().v4();
      await _prefs?.setString(_keyClientId, id);
    }
    return id;
  }

  /// The microphone source. Defaults to MIC on a fresh install.
  static MicAudioSource get audioSource {
    final value = _prefs?.getString(_keyAudioSource);
    return value == MicAudioSource.camcorder.name
        ? MicAudioSource.camcorder
        : MicAudioSource.mic;
  }

  static Future<void> setAudioSource(MicAudioSource value) async =>
      _prefs?.setString(_keyAudioSource, value.name);

  /// The camera lens. Defaults to the rear camera on a fresh install.
  static CameraLens get cameraLens {
    final value = _prefs?.getString(_keyCameraLens);
    return value == CameraLens.front.name
        ? CameraLens.front
        : CameraLens.rear;
  }

  static Future<void> setCameraLens(CameraLens value) async =>
      _prefs?.setString(_keyCameraLens, value.name);

  static Future<void> setOtaUrl(String value) async =>
      _prefs?.setString(_keyOtaUrl, value);

  static Future<void> setWebsocketUrl(String value) async =>
      _prefs?.setString(_keyWebsocketUrl, value);

  static Future<void> setMacAddress(String value) async =>
      _prefs?.setString(_keyMacAddress, value);
}
