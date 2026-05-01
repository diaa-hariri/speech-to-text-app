import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthChangeEvent, AuthState, Session;

import '../../../core/auth/auth_service.dart';
import '../../../core/data/transcription_repository.dart';
import '../../../core/storage/storage_service.dart';
import '../../home/ui/home_screen.dart';
import 'login_screen.dart';

/// Top-level routing widget. Decides login vs main UI based on auth session,
/// and runs the side effects that bracket each session: sync on sign-in,
/// clear local store on sign-out.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late StreamSubscription<AuthState> _sub;
  Session? _session;

  @override
  void initState() {
    super.initState();
    _session = AuthService.instance.currentSession;

    // Existing session at startup → sync once in the background.
    if (_session != null) {
      unawaited(TranscriptionRepository.instance.sync());
    }

    _sub = AuthService.instance.onAuthStateChange.listen(_onAuthEvent);
  }

  Future<void> _onAuthEvent(AuthState data) async {
    final newSession = data.session;
    final event = data.event;
    final wasAuthed = _session != null;
    final nowAuthed = newSession != null;

    // Side effects on transitions.
    if (!wasAuthed && nowAuthed) {
      unawaited(TranscriptionRepository.instance.sync());
    } else if (wasAuthed && !nowAuthed && event == AuthChangeEvent.signedOut) {
      await StorageService.instance.clear();
    }

    if (mounted) setState(() => _session = newSession);
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _session == null ? const LoginScreen() : const HomeScreen();
  }
}
