import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Centralized haptic feedback. No-ops on platforms without tactile
/// hardware (web, desktop) so callers don't need to gate every call.
///
/// Usage policy:
///  - [light] — confirmation of a tap that doesn't change app state
///    (chip selected, low-stakes button).
///  - [medium] — state change (start recording, end session).
///  - [heavy] — error (recording failed, network error surface).
///  - [select] — discrete UI selection (radio/checkbox toggle).
class Haptics {
  Haptics._();

  static bool get _enabled {
    if (kIsWeb) return false;
    return Platform.isAndroid || Platform.isIOS;
  }

  static void light() {
    if (!_enabled) return;
    HapticFeedback.lightImpact();
  }

  static void medium() {
    if (!_enabled) return;
    HapticFeedback.mediumImpact();
  }

  static void heavy() {
    if (!_enabled) return;
    HapticFeedback.heavyImpact();
  }

  static void select() {
    if (!_enabled) return;
    HapticFeedback.selectionClick();
  }
}
