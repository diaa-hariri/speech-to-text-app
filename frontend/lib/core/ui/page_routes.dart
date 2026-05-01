import 'package:flutter/material.dart';

/// Centralized page route helpers. Routes elsewhere stay on the default
/// Material slide-from-right; only the marquee transitions defined here
/// (currently Home → Recorder) deviate.
class PageRoutes {
  PageRoutes._();

  /// Cross-fade with a tiny scale. Used for transitions where two screens
  /// feel like peers (e.g. Home → Recorder).
  static Route<T> fadeThrough<T>(WidgetBuilder builder) {
    return PageRouteBuilder<T>(
      pageBuilder: (context, anim, _) => builder(context),
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      transitionsBuilder: (context, anim, _, child) {
        final fade = CurvedAnimation(parent: anim, curve: Curves.easeOut);
        final scale = Tween<double>(begin: 0.98, end: 1.0).animate(fade);
        return FadeTransition(
          opacity: fade,
          child: ScaleTransition(scale: scale, child: child),
        );
      },
    );
  }

  /// Slide up from the bottom — sheet-style. Useful for transient UIs.
  static Route<T> slideUp<T>(WidgetBuilder builder) {
    return PageRouteBuilder<T>(
      pageBuilder: (context, anim, _) => builder(context),
      transitionDuration: const Duration(milliseconds: 280),
      transitionsBuilder: (context, anim, _, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOut);
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.06),
            end: Offset.zero,
          ).animate(curved),
          child: FadeTransition(opacity: curved, child: child),
        );
      },
    );
  }
}
