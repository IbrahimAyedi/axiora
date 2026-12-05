import 'package:firebase_auth/firebase_auth.dart';

typedef SessionSignOutAction = Future<void> Function();

/// The same Firebase sign-out primitive used by normal and terminal session
/// exits. Existing auth-state listeners remain responsible for clearing
/// user-bound application state and redirecting to login.
Future<void> signOutFirebaseSession() => FirebaseAuth.instance.signOut();

/// Coordinates the one terminal recovery allowed after an AI request has
/// failed with INVALID_TOKEN before and after a forced refresh, and Firebase
/// itself has confirmed the saved session is invalid.
class AuthSessionRecoveryCoordinator {
  AuthSessionRecoveryCoordinator({SessionSignOutAction? signOut})
    : _signOut = signOut ?? signOutFirebaseSession;

  static const sessionExpiredMessage =
      'Session expirée. Veuillez vous reconnecter.';

  final SessionSignOutAction _signOut;

  Future<void>? _inFlight;
  bool _invalidated = false;
  String? _pendingLoginMessage;

  Future<void> invalidateTerminalSession() {
    final inFlight = _inFlight;
    if (inFlight != null) return inFlight;
    if (_invalidated) return Future<void>.value();

    _invalidated = true;
    _pendingLoginMessage = sessionExpiredMessage;
    final recovery = _performInvalidation();
    _inFlight = recovery;
    return recovery;
  }

  Future<void> _performInvalidation() async {
    try {
      await _signOut();
    } catch (_) {
      // A failed sign-out must not permanently suppress a later recovery.
      _invalidated = false;
      _pendingLoginMessage = null;
      rethrow;
    } finally {
      _inFlight = null;
    }
  }

  /// Consumes the terminal reason once, when the login screen is first shown.
  String? consumePendingLoginMessage() {
    final message = _pendingLoginMessage;
    _pendingLoginMessage = null;
    return message;
  }

  /// A completed interactive login starts a new Firebase session and permits
  /// a future terminal recovery if that new session ever becomes invalid.
  void markAuthenticated() {
    _invalidated = false;
  }
}

final authSessionRecovery = AuthSessionRecoveryCoordinator();
