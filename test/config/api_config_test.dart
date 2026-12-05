import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/app/config/api_config.dart';
import 'package:smart_constat/app/config/env_config.dart';

void main() {
  setUp(() {
    ApiConfig.clearMockValues();
  });

  tearDown(() {
    ApiConfig.clearMockValues();
    EnvConfig.clearMockValuesForTest();
  });

  group('ApiConfig - OCR Endpoints', () {
    test('ocrBaseUrl strips trailing slash', () async {
      ApiConfig.setMockValues({
        'APP_FLAVOR': 'dev',
        'OCR_API_BASE_URL': 'http://127.0.0.1:5050/',
      });
      expect(await ApiConfig.ocrBaseUrl, 'http://127.0.0.1:5050');
    });

    test('ocrBaseUrl requires http/https schema', () async {
      ApiConfig.setMockValues({
        'APP_FLAVOR': 'dev',
        'OCR_API_BASE_URL': '127.0.0.1:5050',
      });
      expect(
        () async => await ApiConfig.ocrBaseUrl,
        throwsA(isA<ApiConfigException>()),
      );
    });

    test('ocrHealthUrl generates correctly', () async {
      ApiConfig.setMockValues({
        'APP_FLAVOR': 'dev',
        'OCR_API_BASE_URL': 'http://192.168.1.100:5050',
      });
      expect(
          await ApiConfig.ocrHealthUrl, 'http://192.168.1.100:5050/api/documents/health');
    });

    test('ocrExtractUrl generates correctly', () async {
      ApiConfig.setMockValues({
        'APP_FLAVOR': 'dev',
        'OCR_API_BASE_URL': 'http://192.168.1.100:5050/',
      });
      expect(await ApiConfig.ocrExtractUrl,
          'http://192.168.1.100:5050/api/documents/extract');
    });
  });

  group('ApiConfig - Damage Endpoints', () {
    test('uses the env damage URL even when a launch override exists', () async {
      EnvConfig.setMockValuesForTest({
        'DAMAGE_API_BASE_URL': 'https://damage.from-env.example/',
      });

      expect(await ApiConfig.damageBaseUrl, 'https://damage.from-env.example');
      expect(await ApiConfig.damageHealthUrl,
          'https://damage.from-env.example/health');
      expect(await ApiConfig.damagePredictUrl,
          'https://damage.from-env.example/api/predict');
    });

    test('damageBaseUrl strips trailing slash', () async {
      ApiConfig.setMockValues({'DAMAGE_API_BASE_URL': 'https://api.damage.local/'});
      expect(await ApiConfig.damageBaseUrl, 'https://api.damage.local');
    });

    test('damageHealthUrl generates correctly', () async {
      ApiConfig.setMockValues({
        'APP_FLAVOR': 'dev',
        'DAMAGE_API_BASE_URL': 'http://10.0.2.2:5000',
      });
      expect(await ApiConfig.damageHealthUrl, 'http://10.0.2.2:5000/health');
    });

    test('damagePredictUrl generates correctly', () async {
      ApiConfig.setMockValues({
        'APP_FLAVOR': 'dev',
        'DAMAGE_API_BASE_URL': 'http://10.0.2.2:5000/',
      });
      expect(await ApiConfig.damagePredictUrl, 'http://10.0.2.2:5000/api/predict');
    });

    test('damageClassesUrl generates correctly', () async {
      ApiConfig.setMockValues({
        'APP_FLAVOR': 'dev',
        'DAMAGE_API_BASE_URL': 'http://10.0.2.2:5000',
      });
      expect(await ApiConfig.damageClassesUrl, 'http://10.0.2.2:5000/api/classes');
    });
  });

  group('ApiConfig - Empty values', () {
    test('Throws when DAMAGE_API_BASE_URL is empty', () async {
      ApiConfig.setMockValues({'DAMAGE_API_BASE_URL': '   '});
      expect(
        () async => await ApiConfig.damageBaseUrl,
        throwsA(isA<ApiConfigException>()),
      );
    });

    test('Throws when OCR_API_BASE_URL is missing', () async {
      ApiConfig.setMockValues({});
      expect(
        () async => await ApiConfig.ocrBaseUrl,
        throwsA(isA<ApiConfigException>()),
      );
    });
  });

  group('ApiConfig - Transport security (Part 6)', () {
    test('dev flavor allows plain HTTP to LAN addresses', () async {
      ApiConfig.setMockValues({
        'APP_FLAVOR': 'dev',
        'OCR_API_BASE_URL': 'http://192.168.0.71:5050',
      });
      expect(await ApiConfig.ocrBaseUrl, 'http://192.168.0.71:5050');
    });

    test('missing APP_FLAVOR is secure-by-default: HTTP rejected', () async {
      ApiConfig.setMockValues({'OCR_API_BASE_URL': 'http://192.168.0.71:5050'});
      expect(
        () async => await ApiConfig.ocrBaseUrl,
        throwsA(isA<ApiConfigException>()),
      );
    });

    test('non-dev flavor rejects plain HTTP even to localhost', () async {
      ApiConfig.setMockValues({
        'APP_FLAVOR': 'staging',
        'DAMAGE_API_BASE_URL': 'http://127.0.0.1:5000',
      });
      expect(
        () async => await ApiConfig.damageBaseUrl,
        throwsA(isA<ApiConfigException>()),
      );
    });

    test('non-dev flavor accepts HTTPS anywhere', () async {
      ApiConfig.setMockValues({
        'APP_FLAVOR': 'production',
        'DAMAGE_API_BASE_URL': 'https://ai.axiora.example/api-base',
      });
      expect(await ApiConfig.damageBaseUrl, 'https://ai.axiora.example/api-base');
    });
  });

  group('ApiConfig - Transport security decision matrix (final hardening)',
      () {
    bool allow({
      required String scheme,
      required String host,
      required String? appFlavor,
      required AxioraBuildMode buildMode,
    }) {
      return ApiConfig.isPlainHttpAllowed(
        scheme: scheme,
        host: host,
        appFlavor: appFlavor ?? '',
        buildMode: buildMode,
      );
    }

    test('A. DEBUG + dev + RFC1918 LAN HTTP -> ALLOW', () {
      expect(
        allow(
          scheme: 'http',
          host: '192.168.0.71',
          appFlavor: 'dev',
          buildMode: AxioraBuildMode.debug,
        ),
        isTrue,
      );
    });

    test('B. DEBUG + dev + localhost HTTP -> ALLOW', () {
      for (final host in ['localhost', '127.0.0.1', '10.0.2.2']) {
        expect(
          allow(
            scheme: 'http',
            host: host,
            appFlavor: 'dev',
            buildMode: AxioraBuildMode.debug,
          ),
          isTrue,
          reason: host,
        );
      }
    });

    test('C. DEBUG + production flavor + HTTP -> DENY', () {
      expect(
        allow(
          scheme: 'http',
          host: '192.168.0.71',
          appFlavor: 'production',
          buildMode: AxioraBuildMode.debug,
        ),
        isFalse,
      );
    });

    test('D. RELEASE + dev + LAN HTTP -> DENY', () {
      expect(
        allow(
          scheme: 'http',
          host: '192.168.0.71',
          appFlavor: 'dev',
          buildMode: AxioraBuildMode.release,
        ),
        isFalse,
      );
    });

    test('E. PROFILE + dev + LAN HTTP -> DENY', () {
      expect(
        allow(
          scheme: 'http',
          host: '192.168.0.71',
          appFlavor: 'dev',
          buildMode: AxioraBuildMode.profile,
        ),
        isFalse,
      );
    });

    test('F. RELEASE + production + HTTP -> DENY', () {
      expect(
        allow(
          scheme: 'http',
          host: 'damage.example.com',
          appFlavor: 'production',
          buildMode: AxioraBuildMode.release,
        ),
        isFalse,
      );
    });

    test('G. RELEASE + HTTPS -> ALLOW', () {
      expect(
        allow(
          scheme: 'https',
          host: '192.168.0.71',
          appFlavor: 'dev',
          buildMode: AxioraBuildMode.release,
        ),
        isTrue,
      );
    });

    test('H. PROFILE + HTTPS -> ALLOW', () {
      expect(
        allow(
          scheme: 'https',
          host: 'ocr.example.com',
          appFlavor: 'production',
          buildMode: AxioraBuildMode.profile,
        ),
        isTrue,
      );
    });

    test('I. missing APP_FLAVOR + HTTP -> DENY', () {
      for (final mode in AxioraBuildMode.values) {
        expect(
          allow(
            scheme: 'http',
            host: '192.168.0.71',
            appFlavor: '',
            buildMode: mode,
          ),
          isFalse,
          reason: mode.name,
        );
      }
    });

    test('J. DEBUG + dev + public/unrelated HTTP host -> DENY', () {
      for (final host in [
        'example.com',
        'api.cloudinary.com',
        '172.32.0.1',
        '11.0.0.1',
      ]) {
        expect(
          allow(
            scheme: 'http',
            host: host,
            appFlavor: 'dev',
            buildMode: AxioraBuildMode.debug,
          ),
          isFalse,
          reason: host,
        );
      }
    });

    test('K. DEBUG + dev + HTTPS -> ALLOW', () {
      expect(
        allow(
          scheme: 'https',
          host: 'damage.example.com',
          appFlavor: 'dev',
          buildMode: AxioraBuildMode.debug,
        ),
        isTrue,
      );
    });

    test(
        'L. RELEASE + APP_FLAVOR=dev + localhost HTTP -> DENY '
        '(bundled .env cannot weaken release builds)', () {
      for (final host in [
        'localhost',
        '127.0.0.1',
        '::1',
        '10.0.2.2',
        '10.0.0.5',
        '172.16.0.9',
        '192.168.1.50',
      ]) {
        expect(
          allow(
            scheme: 'http',
            host: host,
            appFlavor: 'dev',
            buildMode: AxioraBuildMode.release,
          ),
          isFalse,
          reason: host,
        );
      }
    });
  });
}
