import '../../core/services/local_backend.dart';
import 'package:flutter/foundation.dart';
import 'env_config.dart';

class ApiConfigException implements Exception {
  const ApiConfigException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Flutter build mode used by the transport-security decision.
enum AxioraBuildMode { debug, profile, release }

abstract final class ApiConfig {
  static Map<String, String>? _mockValues;

  @visibleForTesting
  static void setMockValues(Map<String, String> values) {
    _mockValues = values;
  }

  @visibleForTesting
  static void clearMockValues() {
    _mockValues = null;
  }

  /// Pure transport-security decision (unit-testable).
  ///
  /// SECURITY: plain HTTP to a local-development host is allowed ONLY when
  /// ALL of the following hold:
  ///   1. build mode is DEBUG,
  ///   2. APP_FLAVOR is exactly 'dev',
  ///   3. the destination host is a recognized local-development host.
  ///
  /// RELEASE and PROFILE builds ALWAYS require HTTPS, even when a bundled
  /// `.env` asset contains APP_FLAVOR=dev. The build mode must come from
  /// Flutter's compile-time constants; it can never be overridden by an
  /// environment string at runtime.
  @visibleForTesting
  static bool isPlainHttpAllowed({
    required String scheme,
    required String host,
    required String appFlavor,
    required AxioraBuildMode buildMode,
  }) {
    final normalizedScheme = scheme.toLowerCase();
    if (normalizedScheme == 'https') return true;
    if (normalizedScheme != 'http') return false;
    if (buildMode != AxioraBuildMode.debug) return false;
    final uri = Uri(scheme: 'http', host: host);
    return appFlavor.trim().toLowerCase() == 'dev' &&
        _isLocalDevelopmentHost(uri);
  }

  static AxioraBuildMode get _currentBuildMode {
    if (kDebugMode) return AxioraBuildMode.debug;
    if (kProfileMode) return AxioraBuildMode.profile;
    return AxioraBuildMode.release;
  }

  static Future<String> _getValue(String key) async {
    if (_mockValues != null) {
      return _mockValues![key] ?? '';
    }

    // Keep launch overrides for flavor and OCR. Damage endpoints always use
    // DAMAGE_API_BASE_URL from the bundled .env as their source of truth.
    final dartDefineValue = switch (key) {
      'APP_FLAVOR' => const String.fromEnvironment('APP_FLAVOR'),
      'OCR_API_BASE_URL' => const String.fromEnvironment('OCR_API_BASE_URL'),
      _ => '',
    };
    if (dartDefineValue.trim().isNotEmpty) {
      return dartDefineValue.trim();
    }

    final values = await EnvConfig.loadValues();
    return values[key]?.trim() ?? '';
  }

  /// APP_FLAVOR: 'dev' explicitly allows insecure LAN HTTP for local
  /// development only, AND only in DEBUG builds. Any other value (or missing
  /// value, secure by default) requires HTTPS for AI backends. RELEASE and
  /// PROFILE builds ALWAYS require HTTPS regardless of APP_FLAVOR.
  static Future<String> get appFlavor async => await _getValue('APP_FLAVOR');

  static const _devInsecureHostsAllowed = <String>{
    'localhost',
    '127.0.0.1',
    '::1',
    '10.0.2.2', // Android emulator host alias
  };

  static bool _isLocalDevelopmentHost(Uri uri) {
    final host = uri.host.toLowerCase();
    if (_devInsecureHostsAllowed.contains(host)) return true;
    // RFC1918 LAN addresses are development-only targets.
    final parts = host.split('.');
    if (parts.length != 4) return false;
    final octets = parts.map((p) => int.tryParse(p)).toList();
    if (octets.any((o) => o == null)) return false;
    final a = octets[0]!, b = octets[1]!;
    if (a == 10) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 192 && b == 168) return true;
    return false;
  }

  static Future<void> _assertTransportAllowed(String url, String envKey) async {
    final uri = Uri.tryParse(url);
    final scheme = uri?.scheme.toLowerCase() ?? '';
    if (scheme != 'http' && scheme != 'https') {
      throw ApiConfigException('$envKey must include http:// or https://');
    }
    final flavor = (await appFlavor).trim();
    final allowed = isPlainHttpAllowed(
      scheme: scheme,
      host: uri!.host,
      appFlavor: flavor,
      buildMode: _currentBuildMode,
    );
    if (!allowed) {
      throw ApiConfigException(
        '$envKey must use HTTPS. Plain HTTP is only permitted in DEBUG '
        'builds with APP_FLAVOR=dev targeting a localhost/LAN development '
        'host. RELEASE and PROFILE builds always require HTTPS.',
      );
    }
  }

  static Future<String> get ocrBaseUrl async {
    if (LocalBackendConfig.enabled) return '${LocalBackendConfig.baseUrl}/ai/documents';
    final url = await _getValue('OCR_API_BASE_URL');
    if (url.isEmpty) {
      throw const ApiConfigException(
        'Missing OCR_API_BASE_URL in environment configuration.',
      );
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      throw const ApiConfigException(
        'OCR_API_BASE_URL must include http:// or https://',
      );
    }
    final normalized = url.endsWith('/')
        ? url.substring(0, url.length - 1)
        : url;
    await _assertTransportAllowed(normalized, 'OCR_API_BASE_URL');
    return normalized;
  }

  static Future<String> get damageBaseUrl async {
    if (LocalBackendConfig.enabled) return '${LocalBackendConfig.baseUrl}/ai/damage';
    final url = await _getValue('DAMAGE_API_BASE_URL');
    if (url.isEmpty) {
      throw const ApiConfigException(
        'Missing DAMAGE_API_BASE_URL in environment configuration.',
      );
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      throw const ApiConfigException(
        'DAMAGE_API_BASE_URL must include http:// or https://',
      );
    }
    final normalized = url.endsWith('/')
        ? url.substring(0, url.length - 1)
        : url;
    await _assertTransportAllowed(normalized, 'DAMAGE_API_BASE_URL');
    return normalized;
  }

  static Future<String> get ocrHealthUrl async =>
      '${await ocrBaseUrl}/api/documents/health';
  static Future<String> get ocrExtractUrl async =>
      '${await ocrBaseUrl}/api/documents/extract';

  static Future<String> get damageHealthUrl async =>
      '${await damageBaseUrl}/health';
  static Future<String> get damageClassesUrl async =>
      '${await damageBaseUrl}/api/classes';
  static Future<String> get damagePredictUrl async =>
      '${await damageBaseUrl}/api/predict';
}
