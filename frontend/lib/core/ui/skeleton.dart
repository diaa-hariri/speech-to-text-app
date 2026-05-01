import 'package:flutter/material.dart';

import '../theme/app_radii.dart';

/// Shimmer-style placeholder block. Animates a soft gradient sweeping
/// left-to-right over a base color. Use freely as a building block —
/// stack multiple [SkeletonLine]s for paragraph placeholders, or use
/// [Skeleton] directly for arbitrary shapes.
class Skeleton extends StatefulWidget {
  const Skeleton({
    super.key,
    this.width = double.infinity,
    this.height = 14,
    this.borderRadius,
  });

  final double width;
  final double height;
  final BorderRadius? borderRadius;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final base = cs.surfaceContainerHighest;
    final highlight = cs.surfaceContainerHigh;

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final t = _ctrl.value;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius:
                widget.borderRadius ?? BorderRadius.circular(AppRadii.sm),
            // Sweep the gradient from off-screen-left to off-screen-right
            // by translating begin/end together.
            gradient: LinearGradient(
              begin: Alignment(-1.0 + 2 * t, 0),
              end: Alignment(1.0 + 2 * t, 0),
              colors: [base, highlight, base],
              stops: const [0.0, 0.5, 1.0],
            ),
          ),
        );
      },
    );
  }
}

/// A single line of shimmer text. Width defaults to full-width; pass a
/// smaller value to taper the last line of a paragraph.
class SkeletonLine extends StatelessWidget {
  const SkeletonLine({super.key, this.width = double.infinity, this.height = 14});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Skeleton(width: width, height: height);
  }
}

/// Three-line shimmer block, mimicking a short paragraph. Use as a
/// placeholder for transcript-style content.
class SkeletonParagraph extends StatelessWidget {
  const SkeletonParagraph({super.key, this.lineSpacing = 10});
  final double lineSpacing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SkeletonLine(),
        SizedBox(height: lineSpacing),
        const SkeletonLine(width: 280),
        SizedBox(height: lineSpacing),
        const SkeletonLine(width: 180),
      ],
    );
  }
}
