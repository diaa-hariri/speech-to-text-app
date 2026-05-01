import 'package:flutter/material.dart';

/// Wraps [child] with one or more concentric expanding rings while [active]
/// is true. Drops to a static child when inactive.
///
/// The animation is fully GPU-accelerated (Transform + Opacity), suitable
/// for use behind the record button without measurable jank.
class PulseRing extends StatefulWidget {
  const PulseRing({
    super.key,
    required this.child,
    required this.active,
    required this.color,
    this.maxScale = 1.55,
    this.duration = const Duration(milliseconds: 1400),
    this.ringCount = 2,
  });

  final Widget child;
  final bool active;
  final Color color;
  final double maxScale;
  final Duration duration;
  final int ringCount;

  @override
  State<PulseRing> createState() => _PulseRingState();
}

class _PulseRingState extends State<PulseRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: widget.duration,
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant PulseRing old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _sync();
  }

  void _sync() {
    if (widget.active) {
      _ctrl.repeat();
    } else {
      _ctrl.stop();
      _ctrl.value = 0;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        return Stack(
          alignment: Alignment.center,
          children: [
            if (widget.active)
              for (int i = 0; i < widget.ringCount; i++) _ring(i),
            child!,
          ],
        );
      },
      child: widget.child,
    );
  }

  Widget _ring(int index) {
    // Stagger each ring so they don't expand in lockstep.
    final phase = (_ctrl.value + (index / widget.ringCount)) % 1.0;
    final scale = 1.0 + (widget.maxScale - 1.0) * phase;
    final opacity = (1.0 - phase) * 0.45;
    return IgnorePointer(
      child: Transform.scale(
        scale: scale,
        child: Opacity(
          opacity: opacity.clamp(0.0, 1.0),
          child: Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: widget.color, width: 2),
            ),
          ),
        ),
      ),
    );
  }
}
