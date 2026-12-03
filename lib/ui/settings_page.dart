import 'package:flutter/material.dart';

import '../xiaozhi/prefs.dart';
import '../xiaozhi/xiaozhi_client.dart';

/// Settings: server URLs and the device identity.
///
/// Changing the URLs reconnects the client. The MAC address is the
/// device identity the server binds the pairing to — changing it
/// requires pairing the device again, so it is shown with a warning.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.client});

  final XiaozhiClient client;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _otaController = TextEditingController(
    text: Prefs.otaUrl,
  );
  late final TextEditingController _wsController = TextEditingController(
    text: Prefs.websocketUrl,
  );
  late final TextEditingController _macController = TextEditingController();
  bool _macLoaded = false;
  MicAudioSource _audioSource = Prefs.audioSource;
  CameraLens _cameraLens = Prefs.cameraLens;

  @override
  void initState() {
    super.initState();
    Prefs.macAddress.then((mac) {
      if (!mounted) return;
      setState(() {
        _macController.text = mac;
        _macLoaded = true;
      });
    });
  }

  @override
  void dispose() {
    _otaController.dispose();
    _wsController.dispose();
    _macController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final ota = _otaController.text.trim();
    final ws = _wsController.text.trim();
    final mac = _macController.text.trim();
    if (ota.isNotEmpty) await Prefs.setOtaUrl(ota);
    if (ws.isNotEmpty) await Prefs.setWebsocketUrl(ws);
    if (mac.isNotEmpty) await Prefs.setMacAddress(mac);
    await Prefs.setAudioSource(_audioSource);
    await Prefs.setCameraLens(_cameraLens);
    await widget.client.reconnect();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Settings saved')));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Server',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _otaController,
            decoration: const InputDecoration(
              labelText: 'OTA URL',
              border: OutlineInputBorder(),
            ),
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _wsController,
            decoration: const InputDecoration(
              labelText: 'WebSocket URL',
              border: OutlineInputBorder(),
            ),
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 24),
          Text(
            'Microphone',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          SegmentedButton<MicAudioSource>(
            segments: const [
              ButtonSegment(
                value: MicAudioSource.mic,
                label: Text('MIC'),
                icon: Icon(Icons.mic),
              ),
              ButtonSegment(
                value: MicAudioSource.camcorder,
                label: Text('CAMCORDER'),
                icon: Icon(Icons.videocam),
              ),
            ],
            selected: {_audioSource},
            onSelectionChanged:
                (selection) =>
                    setState(() => _audioSource = selection.first),
          ),
          const SizedBox(height: 8),
          Text(
            'MIC is the normal primary microphone. CAMCORDER routes to '
            'the top microphone — use it if the phone\'s primary mic is '
            'broken.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'Camera',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          SegmentedButton<CameraLens>(
            segments: const [
              ButtonSegment(
                value: CameraLens.rear,
                label: Text('Rear'),
                icon: Icon(Icons.camera_rear),
              ),
              ButtonSegment(
                value: CameraLens.front,
                label: Text('Front'),
                icon: Icon(Icons.camera_front),
              ),
            ],
            selected: {_cameraLens},
            onSelectionChanged:
                (selection) =>
                    setState(() => _cameraLens = selection.first),
          ),
          const SizedBox(height: 8),
          Text(
            'Used by the camera button and by the assistant\'s photo '
            'tool. You can also switch it in the camera preview.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'Device',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _macController,
            enabled: _macLoaded,
            decoration: const InputDecoration(
              labelText: 'MAC address',
              border: OutlineInputBorder(),
              helperText:
                  'This is the device identity. Changing it requires '
                  'pairing the device again.',
            ),
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: _save, child: const Text('Save')),
          const SizedBox(height: 24),
          const Divider(),
          const SizedBox(height: 8),
          Text(
            'Xiaozhi client 1.0.0 — talks to a Xiaozhi server '
            '(xiaozhi.me or self-hosted). The model is chosen in the '
            'server console, not in this app.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
