import 'package:flutter/material.dart';

import '../theme/app_radii.dart';
import '../theme/app_spacing.dart';

/// Compact pill displaying a state — icon + short label, tinted by [color].
///
/// Set [pulse] to render a slow-pulsing dot in place of the icon (used by
/// "recording" / live states). Designed to be wrapped in [AnimatedSwitcher]
/// for smooth state transitions; use distinct keys per state.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    this.pulse = false,
  });

  final IconData icon;
  final String label;
  final Color color;
  final bool pulse;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      // Live region: screen readers re-announce when the pill swaps states
      // (e.g. "Recording" → "On-device" → "Cloud · done").
      liveRegion: true,
      label: label,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md - 2,
          vertical: AppSpacing.sm - 2,
        ),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(AppRadii.pill),
          border: Border.all(
            color: color.withValues(alpha: 0.25),
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (pulse)
              _PulsingDot(color: color)
            else
              Icon(icon, size: 14, color: color),
            const SizedBox(width: AppSpacing.sm - 2),
            Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: color,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PulsingDot extends StatefulWidget {
  const _PulsingDot({required this.color});
  final Color color;

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        // 0.6 → 1.0 alpha, 0.85 → 1.0 scale.
        final alpha = 0.6 + (_ctrl.value * 0.4);
        final scale = 0.85 + (_ctrl.value * 0.15);
        return Transform.scale(
          scale: scale,
          child: Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: widget.color.withValues(alpha: alpha),
              shape: BoxShape.circle,
            ),
          ),
        );
      },
    );
  }
}
