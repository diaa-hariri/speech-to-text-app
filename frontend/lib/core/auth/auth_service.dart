import 'package:supabase_flutter/supabase_flutter.dart';

/// Thin wrapper over Supabase auth so the rest of the app doesn't import
/// `supabase_flutter` directly.
class AuthService {
  AuthService._();
  static final AuthService instance = AuthService._();

  GoTrueClient get _auth => Supabase.instance.client.auth;

  Session? get currentSession => _auth.currentSession;
  User? get currentUser => _auth.currentUser;
  String? get currentUserId => _auth.currentUser?.id;
  String? get currentEmail => _auth.currentUser?.email;
  bool get isAuthenticated => _auth.currentUser != null;

  /// Emits whenever the session changes (sign-in, sign-out, token refresh).
  Stream<AuthState> get onAuthStateChange => _auth.onAuthStateChange;

  Future<void> signIn({required String email, required String password}) async {
    await _auth.signInWithPassword(email: email, password: password);
  }

  /// Returns true if the new account already has a usable session
  /// (i.e. email confirmation is disabled in the Supabase project).
  Future<bool> signUp({required String email, required String password}) async {
    final response = await _auth.signUp(email: email, password: password);
    return response.session != null;
  }

  Future<void> signOut() => _auth.signOut();
}
