import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../xiaozhi/models.dart';
import '../xiaozhi/xiaozhi_client.dart';

/// Shared polished UI pieces for the chat and call screens.
///
/// Everything here is built from standard Flutter widgets plus simple
/// animations (AnimationController, CustomPainter). Colors come from
/// the theme, so the screens work in light and dark mode alike.

/// The assistant's avatar: a gradient circle with a mic icon.
class AssistantAvatar extends StatelessWidget {
  const AssistantAvatar({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colorScheme.primary, colorScheme.tertiary],
        ),
      ),
      child: Icon(
        Icons.mic,
        size: size * 0.55,
        color: colorScheme.onPrimary,
      ),
    );
  }
}

/// Expanding, fading rings — the "listening / speaking" pulse.
///
/// Shown around the mic button while listening and around the call
/// orb while the assistant speaks.
class PulseRings extends StatefulWidget {
  const PulseRings({
    super.key,
    required this.active,
    required this.size,
    this.ringCount = 3,
  });

  final bool active;
  final double size;
  final int ringCount;

  @override
  State<PulseRings> createState() => _PulseRingsState();
}

class _PulseRingsState extends State<PulseRings>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void initState() {
    super.initState();
    if (widget.active) _controller.repeat();
  }

  @override
  void didUpdateWidget(PulseRings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.active && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return const SizedBox.shrink();
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          return CustomPaint(
            painter: _PulseRingsPainter(
              progress: _controller.value,
              ringCount: widget.ringCount,
              color: Theme.of(context).colorScheme.primary,
            ),
          );
        },
      ),
    );
  }
}

class _PulseRingsPainter extends CustomPainter {
  _PulseRingsPainter({
    required this.progress,
    required this.ringCount,
    required this.color,
  });

  final double progress;
  final int ringCount;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = size.width / 2;
    for (var i = 0; i < ringCount; i++) {
      final phase = (progress + i / ringCount) % 1.0;
      final radius = maxRadius * (0.35 + 0.65 * phase);
      final paint =
          Paint()
            ..color = color.withValues(alpha: (1 - phase) * 0.45)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5;
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(_PulseRingsPainter oldDelegate) =>
      progress != oldDelegate.progress;
}

/// The big round mic button at the bottom of the chat screen.
///
/// * idle — primary color, mic icon.
/// * listening — pulsing rings, red tint, mic icon.
/// * speaking — secondary color, equalizer icon; tap to interrupt.
class MicButton extends StatelessWidget {
  const MicButton({
    super.key,
    required this.client,
    required this.onHoldStart,
    required this.onHoldEnd,
    required this.onTap,
  });

  final XiaozhiClient client;
  final VoidCallback onHoldStart;
  final VoidCallback onHoldEnd;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: client,
      builder: (context, child) {
        final listening = client.isListening;
        final speaking = client.isSpeaking;
        final background =
            listening
                ? colorScheme.error
                : speaking
                ? colorScheme.secondaryContainer
                : colorScheme.primary;
        final foreground =
            listening
                ? colorScheme.onError
                : speaking
                ? colorScheme.onSecondaryContainer
                : colorScheme.onPrimary;
        return GestureDetector(
          onLongPressStart: (_) => onHoldStart(),
          onLongPressEnd: (_) => onHoldEnd(),
          onTap: onTap,
          child: SizedBox(
            width: 96,
            height: 96,
            child: Stack(
              alignment: Alignment.center,
              children: [
                PulseRings(active: listening || speaking, size: 96),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: background,
                    boxShadow: [
                      BoxShadow(
                        color: background.withValues(alpha: 0.35),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Icon(
                    speaking ? Icons.graphic_eq : Icons.mic,
                    size: 32,
                    color: foreground,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A lightweight live waveform: a row of bars driven by a level
/// notifier (microphone level while listening, synthetic level while
/// the assistant speaks). The bars decay when the level drops, so the
/// waveform falls naturally in quiet moments.
class LiveWaveform extends StatefulWidget {
  const LiveWaveform({
    super.key,
    required this.level,
    required this.active,
    this.barCount = 28,
    this.height = 48,
  });

  /// 0.0 (quiet) to 1.0 (loud), updated about ten times a second.
  final ValueListenable<double> level;

  /// When false the bars sit flat.
  final bool active;
  final int barCount;
  final double height;

  @override
  State<LiveWaveform> createState() => _LiveWaveformState();
}

class _LiveWaveformState extends State<LiveWaveform>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ticker = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 90),
  );

  List<double> _history = [];

  @override
  void initState() {
    super.initState();
    _history = List<double>.filled(widget.barCount, 0);
    _ticker.addListener(_tick);
    _ticker.repeat();
  }

  void _tick() {
    if (!mounted) return;
    setState(() {
      _history.removeAt(0);
      final level = widget.active ? widget.level.value : 0.0;
      _history.add(level);
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: CustomPaint(
        painter: _WaveformPainter(
          levels: _history,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({required this.levels, required this.color});

  final List<double> levels;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (levels.isEmpty) return;
    final barWidth = size.width / levels.length;
    final paint =
        Paint()
          ..color = color
          ..strokeWidth = max(2.0, barWidth * 0.55)
          ..strokeCap = StrokeCap.round;
    final centerY = size.height / 2;
    for (var i = 0; i < levels.length; i++) {
      final level = levels[i].clamp(0.0, 1.0);
      final barHeight = max(4.0, level * size.height);
      final x = barWidth * i + barWidth / 2;
      canvas.drawLine(
        Offset(x, centerY - barHeight / 2),
        Offset(x, centerY + barHeight / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter oldDelegate) =>
      !listEquals(levels, oldDelegate.levels);
}

/// One message bubble in the chat list.
class ChatBubble extends StatelessWidget {
  const ChatBubble({super.key, required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    if (message.isSystem) {
      final isError = message.text.toLowerCase().contains('error');
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 7,
            ),
            decoration: BoxDecoration(
              color:
                  isError
                      ? colorScheme.errorContainer
                      : colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              message.text,
              style: theme.textTheme.bodySmall?.copyWith(
                color:
                    isError
                        ? colorScheme.onErrorContainer
                        : colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    final isUser = message.sendByMe;
    final bubble = Container(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.78,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: BoxDecoration(
        color:
            isUser
                ? colorScheme.primaryContainer
                : colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(20),
          topRight: const Radius.circular(20),
          bottomLeft: Radius.circular(isUser ? 20 : 4),
          bottomRight: Radius.circular(isUser ? 4 : 20),
        ),
      ),
      child: Text(
        message.text,
        style: theme.textTheme.bodyLarge?.copyWith(
          color:
              isUser
                  ? colorScheme.onPrimaryContainer
                  : colorScheme.onSurface,
        ),
      ),
    );

    if (isUser) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [bubble],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2, right: 8),
            child: AssistantAvatar(size: 28),
          ),
          Flexible(child: bubble),
        ],
      ),
    );
  }
}

/// The large animated orb on the call screen.
///
/// It breathes while listening and pulses with the speaking level
/// while the assistant talks.
class SpeakingOrb extends StatelessWidget {
  const SpeakingOrb({super.key, required this.client, this.size = 180});

  final XiaozhiClient client;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: client,
      builder: (context, child) {
        final speaking = client.isSpeaking;
        final listening = client.isListening;
        return SizedBox(
          width: size + 48,
          height: size + 48,
          child: Stack(
            alignment: Alignment.center,
            children: [
              PulseRings(
                active: speaking || listening,
                size: size + 48,
              ),
              ValueListenableBuilder<double>(
                valueListenable:
                    speaking ? client.speakingLevel : client.micLevel,
                builder: (context, level, child) {
                  final scale = 1.0 + level * 0.08;
                  return Transform.scale(
                    scale: scale,
                    child: Container(
                      width: size,
                      height: size,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            colorScheme.primary,
                            colorScheme.tertiary,
                          ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: colorScheme.primary.withValues(
                              alpha: 0.35,
                            ),
                            blurRadius: 32,
                            spreadRadius: 4,
                          ),
                        ],
                      ),
                      child: Icon(
                        speaking
                            ? Icons.graphic_eq
                            : listening
                            ? Icons.mic
                            : Icons.mic_none,
                        size: size * 0.38,
                        color: colorScheme.onPrimary,
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
}
