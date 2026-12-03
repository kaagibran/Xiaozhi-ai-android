import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../xiaozhi/prefs.dart';

/// In-app camera preview: take a photo for the assistant.
///
/// Shows a live preview, a big capture button, a cancel button and a
/// front/rear switch. The switch updates the saved camera choice
/// immediately, so the next photo — from here or from the server's
/// photo tool — uses the same lens.
class CameraPreviewPage extends StatefulWidget {
  const CameraPreviewPage({super.key, required this.lens});

  final CameraLens lens;

  @override
  State<CameraPreviewPage> createState() => _CameraPreviewPageState();
}

class _CameraPreviewPageState extends State<CameraPreviewPage> {
  CameraController? _controller;
  List<CameraDescription> _cameras = [];
  late CameraLens _currentLens = widget.lens;
  bool _initializing = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _initCamera() async {
    setState(() {
      _initializing = true;
      _error = null;
    });
    try {
      _cameras = await availableCameras();
      final direction =
          _currentLens == CameraLens.front
              ? CameraLensDirection.front
              : CameraLensDirection.back;
      var camera = _cameras.firstWhere(
        (c) => c.lensDirection == direction,
        orElse: () => _cameras.first,
      );
      final controller = CameraController(
        camera,
        ResolutionPreset.medium,
        enableAudio: false,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      _controller?.dispose();
      setState(() {
        _controller = controller;
        _initializing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not open the camera: $e';
        _initializing = false;
      });
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2) return;
    _currentLens =
        _currentLens == CameraLens.rear
            ? CameraLens.front
            : CameraLens.rear;
    await Prefs.setCameraLens(_currentLens);
    await _initCamera();
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    try {
      final file = await controller.takePicture();
      if (!mounted) return;
      Navigator.of(context).pop<XFile>(file);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not take photo: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Take a photo'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child:
                  _initializing
                      ? const CircularProgressIndicator(color: Colors.white)
                      : _error != null
                      ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _error!,
                          style: const TextStyle(color: Colors.white),
                          textAlign: TextAlign.center,
                        ),
                      )
                      : controller != null && controller.value.isInitialized
                      ? CameraPreview(controller)
                      : const Text(
                        'No camera available',
                        style: TextStyle(color: Colors.white),
                      ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton(
                  icon: const Icon(Icons.flip_camera_android),
                  color: Colors.white,
                  iconSize: 32,
                  tooltip:
                      _currentLens == CameraLens.rear
                          ? 'Switch to front camera'
                          : 'Switch to rear camera',
                  onPressed: _cameras.length > 1 ? _switchCamera : null,
                ),
                GestureDetector(
                  onTap: _capture,
                  child: Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 4),
                      color: Colors.white.withValues(alpha: 0.25),
                    ),
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
