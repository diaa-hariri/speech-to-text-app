import 'package:flutter/material.dart';

import '../theme/app_radii.dart';
import '../theme/app_spacing.dart';

/// Thin wrapper over Material [Card] that:
/// - applies a consistent default padding (lg = 24)
/// - rounds corners to [AppRadii.md]
/// - turns into a tappable surface when [onTap] is provided
///
/// Use this anywhere you'd reach for a `Card`. Keeps card visuals the same
/// across screens without per-call configuration.
class SoftCard extends StatelessWidget {
  const SoftCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(AppSpacing.lg),
    this.margin = EdgeInsets.zero,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final card = Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? Padding(padding: padding, child: child)
          : InkWell(
              borderRadius: BorderRadius.circular(AppRadii.md),
              onTap: onTap,
              child: Padding(padding: padding, child: child),
            ),
    );
    if (margin == EdgeInsets.zero) return card;
    return Padding(padding: margin, child: card);
  }
}
