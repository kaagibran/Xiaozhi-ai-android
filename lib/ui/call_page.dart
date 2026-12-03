import 'dart:async';

import 'package:flutter/material.dart';

import '../xiaozhi/xiaozhi_client.dart';
import 'widgets.dart';

/// The live-call screen: looks like a phone call.
///
/// * A large animated orb in the center (pulsing while the assistant
///   speaks, breathing while listening).
/// * The assistant name, live status and a call timer.
/// * The latest message under the orb.
/// * Bottom controls: mute, hold-to-talk, and a red end-call button.
class CallPage extends StatefulWidget {
  const CallPage({super.key, required this.client});

  final XiaozhiClient client;

  @override
  State<CallPage> createState() => _CallPageState();
}

class _CallPageState extends State<CallPage> {
  late final DateTime _callStartedAt = DateTime.now();
  Timer? _timer;
  String _elapsed = '00:00';

  XiaozhiClient get _client => widget.client;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final elapsed = DateTime.now().difference(_callStartedAt);
      final minutes = elapsed.inMinutes.toString().padLeft(2, '0');
      final seconds = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
      if (mounted) {
        setState(() => _elapsed = '$minutes:$seconds');
      }
    });
    _client.startCall();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _client.stopCall();
    super.dispose();
  }

  String get _latestText {
    final messages =
        _client.messages.where((m) => !m.isSystem).toList();
    if (messages.isEmpty) return 'Say something…';
    return messages.last.text;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: _client,
      builder: (context, child) {
        return Scaffold(
          body: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  colorScheme.primaryContainer,
                  colorScheme.surface,
                ],
              ),
            ),
            child: SafeArea(
              child: Column(
                children: [
                  const SizedBox(height: 24),
                  Text(
                    'Xiaozhi',
                    style: Theme.of(context).textTheme.headlineMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${_client.statusText} · $_elapsed',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  SpeakingOrb(client: _client, size: 180),
                  const SizedBox(height: 24),
                  LiveWaveform(
                    level:
                        _client.isSpeaking
                            ? _client.speakingLevel
                            : _client.micLevel,
                    active: _client.isListening || _client.isSpeaking,
                    height: 44,
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      _latestText,
                      style: Theme.of(context).textTheme.bodyLarge,
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Spacer(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _CallControlButton(
                        icon:
                            _client.isMuted
                                ? Icons.mic_off
                                : Icons.mic,
                        label: _client.isMuted ? 'Unmute' : 'Mute',
                        onPressed: () {
                          _client.setMuted(!_client.isMuted);
                        },
                      ),
                      GestureDetector(
                        onLongPressStart: (_) {
                          _client.startListeningManual();
                        },
                        onLongPressEnd: (_) {
                          _client.stopListeningManual();
                        },
                        child: _CallControlButton(
                          icon: Icons.mic_none,
                          label: 'Hold to talk',
                          onPressed: () {},
                        ),
                      ),
                      _CallControlButton(
                        icon: Icons.call_end,
                        label: 'End call',
                        background: colorScheme.error,
                        foreground: colorScheme.onError,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 32),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CallControlButton extends StatelessWidget {
  const _CallControlButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.background,
    this.foreground,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bg = background ?? colorScheme.surfaceContainerHigh;
    final fg = foreground ?? colorScheme.onSurface;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: bg,
          shape: const CircleBorder(),
          elevation: 2,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: 64,
              height: 64,
              child: Icon(icon, color: fg, size: 28),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: colorScheme.onSurface),
        ),
      ],
    );
  }
}
