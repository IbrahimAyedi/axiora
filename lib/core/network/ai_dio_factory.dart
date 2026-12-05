import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../app/config/api_config.dart';
import '../services/auth_session_recovery_service.dart';

/// Resolves the current Firebase ID token for AI API calls.
typedef AiIdTokenProvider =
    Future<String?> Function({required bool forceRefresh});
typedef TerminalInvalidTokenHandler = Future<void> Function();
typedef FirebaseSessionInvalidationCheck = Future<bool> Function();

/// An AI server rejection alone cannot invalidate a Firebase session.
/// Only Firebase's own account check can authorize terminal recovery.
Future<bool> firebaseConfirmsInvalidSession({FirebaseAuth? auth}) async {
  final sessionAuth = auth ?? FirebaseAuth.instance;
  final user = sessionAuth.currentUser;
  if (user == null) return false;
  try {
    await user.reload();
    return false;
  } on FirebaseAuthException catch (error) {
    return sessionAuth.currentUser?.uid == user.uid &&
        const {
          'user-disabled',
          'user-not-found',
          'user-token-expired',
          'invalid-user-token',
        }.contains(error.code);
  } on Exception {
    // Network errors and backend configuration failures keep the login intact.
    return false;
  }
}

Future<String?> defaultAiIdTokenProvider({bool forceRefresh = false}) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return null;
  return user.getIdToken(forceRefresh);
}

/// Dio interceptor that attaches `Authorization: Bearer <Firebase ID token>`
/// ONLY to the Axiora AI backends (OCR / damage detection).
///
/// Security properties:
/// - Firebase tokens are attached ONLY to the EXACT configured origins
///   (scheme + host + effective port) of the Axiora AI backends. A request
///   sharing the hostname but using another port or scheme NEVER receives
///   a token.
/// - Firebase tokens are never attached to third-party hosts (Cloudinary, ...).
/// - On a 401 from an exact AI origin the token is force-refreshed and the
///   request is retried AT MOST ONCE (no infinite retry loops).
/// - 4xx/5xx responses other than 401 are never retried here.
class AiAuthInterceptor extends Interceptor {
  AiAuthInterceptor({
    AiIdTokenProvider? idTokenProvider,
    TerminalInvalidTokenHandler? terminalInvalidTokenHandler,
    FirebaseSessionInvalidationCheck? sessionInvalidationCheck,
  }) : idTokenProvider = idTokenProvider ?? defaultAiIdTokenProvider,
       terminalInvalidTokenHandler =
           terminalInvalidTokenHandler ??
           authSessionRecovery.invalidateTerminalSession,
       sessionInvalidationCheck =
           sessionInvalidationCheck ?? firebaseConfirmsInvalidSession;

  static const String retriedExtraKey = 'axiora_auth_retried_once';
  static const String terminalInvalidTokenExtraKey =
      'axiora_terminal_invalid_token';
  static const String _initialInvalidTokenExtraKey =
      'axiora_initial_invalid_token';
  static const String _firebaseSessionCheckedExtraKey =
      'axiora_firebase_session_checked';

  final AiIdTokenProvider idTokenProvider;
  final TerminalInvalidTokenHandler terminalInvalidTokenHandler;
  final FirebaseSessionInvalidationCheck sessionInvalidationCheck;

  Dio _client = Dio();

  Set<String> _aiOrigins = const <String>{};
  Future<void>? _hostsLoading;

  /// Binds this interceptor to the Dio instance it should retry on.
  void attach(Dio client) {
    _client = client;
  }

  Future<void> _ensureAiHosts() {
    return _hostsLoading ??= _loadAiHosts();
  }

  /// Canonical EXACT origin: lowercase scheme + host + effective port.
  /// Default ports are normalized (http:80 / https:443) so
  /// `https://example.com` == `https://example.com:443`.
  static String? canonicalOrigin(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    if (host.isEmpty) return null;
    return '$scheme://$host:${uri.port}';
  }

  Future<void> _loadAiHosts() async {
    final origins = <String>{};
    for (final base in [ApiConfig.ocrBaseUrl, ApiConfig.damageBaseUrl]) {
      try {
        final origin = canonicalOrigin(Uri.parse(await base));
        if (origin != null) origins.add(origin);
      } on Exception {
        // Endpoint misconfiguration is surfaced by ApiConfig at request time.
      }
    }
    _aiOrigins = origins;
  }

  bool _isAiHost(Uri uri) => _aiOrigins.contains(canonicalOrigin(uri));

  static bool _hasInvalidTokenCode(Response<dynamic>? response) {
    final data = response?.data;
    if (data is Map) return data['code'] == 'INVALID_TOKEN';
    if (data is String) {
      try {
        final decoded = jsonDecode(data);
        return decoded is Map && decoded['code'] == 'INVALID_TOKEN';
      } on FormatException {
        return false;
      }
    }
    return false;
  }

  Future<bool> _recoverTerminalInvalidToken(DioException error) async {
    final options = error.requestOptions;
    final isTerminal =
        error.response?.statusCode == 401 &&
        options.extra[retriedExtraKey] == true &&
        options.extra[_initialInvalidTokenExtraKey] == true &&
        options.extra[terminalInvalidTokenExtraKey] != true &&
        options.extra[_firebaseSessionCheckedExtraKey] != true &&
        _isAiHost(options.uri) &&
        _hasInvalidTokenCode(error.response);
    if (!isTerminal) return false;

    try {
      options.extra[_firebaseSessionCheckedExtraKey] = true;
      if (!await sessionInvalidationCheck()) return false;
      await terminalInvalidTokenHandler();
      options.extra[terminalInvalidTokenExtraKey] = true;
      return true;
    } on Exception {
      // Preserve the backend 401 if local sign-out itself fails.
      return false;
    }
  }

  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    await _ensureAiHosts();
    final isAuthRetry = options.extra[retriedExtraKey] == true;
    if (_isAiHost(options.uri) && !isAuthRetry) {
      try {
        final token = await idTokenProvider(forceRefresh: false);
        if (token != null && token.isNotEmpty) {
          options.headers['Authorization'] = 'Bearer $token';
        }
      } on Exception {
        // Proceed without a header; the backend will answer 401 and the
        // single forced-refresh retry below gets a fresh token.
      }
    }
    handler.next(options);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    final options = err.requestOptions;
    final statusCode = err.response?.statusCode;
    final isAuthRetry = options.extra[retriedExtraKey] == true;

    if (await _recoverTerminalInvalidToken(err)) {
      handler.next(err);
      return;
    }

    if (statusCode != 401 || isAuthRetry || !_isAiHost(options.uri)) {
      handler.next(err);
      return;
    }

    try {
      final token = await idTokenProvider(forceRefresh: true);
      if (token == null || token.isEmpty) {
        handler.next(err);
        return;
      }
      options.extra[_initialInvalidTokenExtraKey] = _hasInvalidTokenCode(
        err.response,
      );
      options.extra[retriedExtraKey] = true;
      options.headers['Authorization'] = 'Bearer $token';
      // Multipart streams were consumed by the first upload.
      final data = options.data;
      if (data is FormData) options.data = data.clone();
      final retryResponse = await _client.fetch<dynamic>(options);
      handler.resolve(retryResponse);
    } on DioException catch (retryError) {
      await _recoverTerminalInvalidToken(retryError);
      handler.next(retryError);
    } on Exception {
      handler.next(err);
    }
  }
}

/// Factory for authenticated Dio instances dedicated to the AI backends.
abstract final class AiDio {
  static Dio create() {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 120),
      ),
    );
    final interceptor = AiAuthInterceptor();
    interceptor.attach(dio);
    dio.interceptors.add(interceptor);
    return dio;
  }
}
