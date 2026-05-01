import 'dart:async';

import 'package:flutter/material.dart';
import 'package:onnxruntime/onnxruntime.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/audio/local_transcription.dart';
import 'core/audio/whisper_model_manager.dart';
import 'core/storage/session_storage_service.dart';
import 'core/storage/storage_service.dart';
import 'core/storage/translation_cache.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/constants.dart';
import 'features/auth/ui/auth_gate.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (kSupabaseUrl.isEmpty || kSupabaseAnonKey.isEmpty) {
    throw StateError(
      'SUPABASE_URL and SUPABASE_ANON_KEY must be provided via --dart-define. '
      'See supabase/README.md.',
    );
  }

  await Supabase.initialize(url: kSupabaseUrl, anonKey: kSupabaseAnonKey);
  await StorageService.instance.init();
  await SessionStorageService.instance.init();
  await TranslationCache.instance.init();
  // Initialize ONNX Runtime once for the app lifetime so VAD model loads
  // are cheap. Safe to call before the model file is even bundled — the
  // VAD service handles missing model files gracefully (fail-open).
  OrtEnv.instance.init();

  // Probe whether the model file exists so the Settings UI shows the
  // right state on first frame. Doesn't block startup.
  unawaited(WhisperModelManager.instance.init());

  // Boot the on-device Whisper isolate. Fire and forget — it logs and
  // disables itself if the native lib or ggml model isn't present, in
  // which case the router falls back to the cloud API automatically.
  unawaited(LocalTranscription.instance.start());

  runApp(const SpeechToTextApp());
}

class SpeechToTextApp extends StatelessWidget {
  const SpeechToTextApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Speech to Text',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      home: const AuthGate(),
    );
  }
}
