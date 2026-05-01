import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Wraps a subtree with keyboard shortcuts that fire callbacks directly.
/// Inactive on platforms without a hardware keyboard (the bindings just
/// never fire) — safe to use everywhere.
///
/// Layered with a [Focus] node so the wrapper participates in the
/// focus tree and key events bubble up to it.
class KeyboardShortcuts extends StatelessWidget {
  const KeyboardShortcuts({
    super.key,
    required this.bindings,
    required this.child,
    this.autofocus = true,
  });

  final Map<ShortcutActivator, VoidCallback> bindings;
  final Widget child;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: autofocus,
      // We don't want the wrapper to *visually* indicate focus; it's
      // only here so key events have a destination.
      canRequestFocus: true,
      descendantsAreFocusable: true,
      child: CallbackShortcuts(
        bindings: bindings,
        child: child,
      ),
    );
  }
}

/// Helper: build a list of shortcut activators that bind a key to both
/// Cmd (macOS) and Ctrl (everything else). Map the same callback to each.
Map<ShortcutActivator, VoidCallback> ctrlOrCmd(
  LogicalKeyboardKey key,
  VoidCallback action, {
  bool shift = false,
}) {
  return {
    SingleActivator(key, control: true, shift: shift): action,
    SingleActivator(key, meta: true, shift: shift): action,
  };
}
