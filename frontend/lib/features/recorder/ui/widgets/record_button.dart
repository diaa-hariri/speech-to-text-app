import 'package:flutter/material.dart';

import '../../../../core/theme/app_semantic.dart';
import '../../../../core/ui/animated_press.dart';
import '../../../../core/ui/pulse_ring.dart';
import '../../logic/recorder_controller.dart';

/// Modernized record button.
///   - 96 px circle, color shifts to the recording accent while live.
///   - Concentric pulse ring while recording (driven by [PulseRing]).
///   - Scale-on-press feedback via [AnimatedPress].
///   - In-button progress indicator while uploading/transcribing/formatting.
class RecordButton extends StatelessWidget {
  const RecordButton({
    super.key,
    required this.state,
    required this.onPressed,
  });

  final ProcessingState state;
  final VoidCallback? onPressed;

  bool get _isProcessing =>
      state == ProcessingState.uploading ||
      state == ProcessingState.transcribing ||
      state == ProcessingState.formatting;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemantic.of(context);
    final isRecording = state == ProcessingState.recording;
    final disabled = _isProcessing || onPressed == null;

    final activeColor =
        isRecording ? semantic.recordingAccent : theme.colorScheme.primary;

    return Semantics(
      button: true,
      enabled: !disabled,
      label: isRecording ? 'Stop recording' : 'Start recording',
      child: PulseRing(
        active: isRecording,
        color: semantic.recordingAccent,
        child: AnimatedPress(
          onPressed: disabled ? null : onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: activeColor,
              boxShadow: disabled
                  ? const []
                  : [
                      BoxShadow(
                        color: activeColor.withValues(alpha: 0.35),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
            ),
            child: Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: _isProcessing
                    ? const SizedBox(
                        key: ValueKey('loading'),
                        width: 30,
                        height: 30,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      )
                    : Icon(
                        isRecording ? Icons.stop_rounded : Icons.mic_rounded,
                        key: ValueKey(isRecording ? 'stop' : 'mic'),
                        color: Colors.white,
                        size: 40,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
