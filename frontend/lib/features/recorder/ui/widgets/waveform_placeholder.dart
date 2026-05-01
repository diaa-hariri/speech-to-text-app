import 'dart:math';

import 'package:flutter/material.dart';

import '../../logic/recorder_controller.dart';

class WaveformPlaceholder extends StatefulWidget {
  const WaveformPlaceholder({super.key, required this.state});

  final ProcessingState state;

  @override
  State<WaveformPlaceholder> createState() => _WaveformPlaceholderState();
}

class _WaveformPlaceholderState extends State<WaveformPlaceholder>
    with SingleTickerProviderStateMixin {
  static const _barCount = 24;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  );

  late final List<double> _seeds = List<double>.generate(
    _barCount,
    (i) => 0.3 + Random(i).nextDouble() * 0.7,
  );

  @override
  void initState() {
    super.initState();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant WaveformPlaceholder old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) _syncAnimation();
  }

  // Only animate while recording — saves frames in idle/done/error states.
  void _syncAnimation() {
    if (widget.state == ProcessingState.recording) {
      if (!_controller.isAnimating) _controller.repeat(reverse: true);
    } else {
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
    final isRecording = widget.state == ProcessingState.recording;
    final color = Theme.of(context).colorScheme.primary.withValues(alpha: 0.8);

    return SizedBox(
      height: 64,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = _controller.value;
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: List.generate(_barCount, (i) {
              final base = _seeds[i];
              final pulse = isRecording
                  ? (sin((t * 2 * pi) + i * 0.4) + 1) / 2
                  : 0.0;
              final height = 8 + (base * 40) * (isRecording ? pulse : 0.25);
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Container(
                  width: 4,
                  height: height,
                  decoration: BoxDecoration(
                    color: isRecording ? color : color.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}
