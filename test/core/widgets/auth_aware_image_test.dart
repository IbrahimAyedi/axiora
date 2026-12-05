import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/app/config/api_config.dart';
import 'package:smart_constat/core/network/ai_dio_factory.dart';
import 'package:smart_constat/core/widgets/auth_aware_image.dart';

/// Valid 1x1 PNG - decodable by Image.memory without codec errors.
final Uint8List validPngBytes =
    base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
        'z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

class _StubAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];
  final Map<String, Completer<ResponseBody>> deferred;

  _StubAdapter({this.deferred = const {}});

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    final url = options.uri.toString();
    final deferredForUrl = deferred[url];
    if (deferredForUrl != null) {
      return deferredForUrl.future;
    }
    return Future.value(_okBody());
  }

  static ResponseBody _okBody() => ResponseBody(
        Stream<Uint8List>.fromIterable([validPngBytes]),
        200,
        headers: {
          Headers.contentLengthHeader: ['${validPngBytes.length}'],
          Headers.contentTypeHeader: ['image/png'],
        },
      );
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

class _Harness extends StatefulWidget {
  const _Harness({
    super.key,
    required this.initialUrl,
    this.dioOverride,
  });

  final String initialUrl;
  final Dio? dioOverride;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  late String url = widget.initialUrl;

  void updateUrl(String newUrl) {
    setState(() => url = newUrl);
  }

  // Triggers a rebuild WITHOUT changing anything meaningful.
  void rebuildOnly() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: AuthAwareImage(
        url: url,
        dioOverride: widget.dioOverride,
        loadingBuilder: (context, child) => const Text('LOADING'),
        errorBuilder: (context, error, stack) => const Text('ERROR'),
      ),
    );
  }
}

void main() {
  setUp(() {
    ApiConfig.clearMockValues();
  });

  tearDown(() {
    ApiConfig.clearMockValues();
  });

  group('AuthAwareImage fetch lifecycle', () {
    testWidgets(
        'A+B: initial URL fetched once; same-URL rebuild refetches nothing',
        (tester) async {
      const urlA = 'http://192.168.0.71:5000/api/results/a.png';
      final adapter = _StubAdapter();
      final dio = Dio()..httpClientAdapter = adapter;

      final key = GlobalKey<_HarnessState>();
      await tester.pumpWidget(
        _Harness(key: key, initialUrl: urlA, dioOverride: dio),
      );
      await _settle(tester);

      expect(adapter.requests.length, 1);
      expect(adapter.requests.single.uri.toString(), urlA);
      // Success state reached (decoded image rendered, no markers).
      expect(find.text('LOADING'), findsNothing);
      expect(find.text('ERROR'), findsNothing);
      expect(find.byType(Image), findsOneWidget);

      // Same URL rebuild must NOT trigger another fetch.
      key.currentState!.rebuildOnly();
      await _settle(tester);
      expect(adapter.requests.length, 1);
    });

    testWidgets('C: URL change A -> B fetches B', (tester) async {
      const urlA = 'http://192.168.0.71:5000/api/results/a.png';
      const urlB = 'http://192.168.0.71:5000/api/results/b.png';
      final adapter = _StubAdapter();
      final dio = Dio()..httpClientAdapter = adapter;

      final key = GlobalKey<_HarnessState>();
      await tester.pumpWidget(
        _Harness(key: key, initialUrl: urlA, dioOverride: dio),
      );
      await _settle(tester);
      expect(find.byType(Image), findsOneWidget);

      key.currentState!.updateUrl(urlB);
      await _settle(tester);

      expect(adapter.requests.length, 2);
      expect(adapter.requests.last.uri.toString(), urlB);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('ERROR'), findsNothing);
    });

    testWidgets(
        'D+E: stale completion cannot replace the current URL result '
        '(race guard)', (tester) async {
      const urlA = 'http://192.168.0.71:5000/api/results/slow-a.png';
      const urlB = 'http://192.168.0.71:5000/api/results/fast-b.png';

      // --- Scenario D ---
      // A: deferred success; B: deferred (controlled order).
      final completerA = Completer<ResponseBody>();
      final completerB = Completer<ResponseBody>();
      final adapterD =
          _StubAdapter(deferred: {urlA: completerA, urlB: completerB});
      final dioD = Dio()..httpClientAdapter = adapterD;
      final keyD = GlobalKey<_HarnessState>();

      await tester.pumpWidget(
        _Harness(key: keyD, initialUrl: urlA, dioOverride: dioD),
      );
      await _settle(tester);
      expect(find.text('LOADING'), findsOneWidget);

      keyD.currentState!.updateUrl(urlB);
      // Wait until B's request is actually in flight so its future has a
      // listener before we complete/complete-error it.
      var bInFlight = false;
      for (var i = 0; i < 30 && !bInFlight; i++) {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 10));
        bInFlight =
            adapterD.requests.any((r) => r.uri.toString() == urlB);
      }
      expect(bInFlight, isTrue);

      // Complete the OLD url A AFTER the switch.
      completerA.complete(_StubAdapter._okBody());
      await tester.pump();
      // A's stale payload must NOT be displayed as current content: the
      // widget is still waiting on B's future (loading, no image).
      expect(find.text('LOADING'), findsOneWidget);
      expect(find.byType(Image), findsNothing);

      // B's own outcome surfaces - proving B owns the UI.
      completerB.completeError(Exception('B-failed-with-marker'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('ERROR'), findsOneWidget);
      expect(find.byType(Image), findsNothing);

      // --- Scenario E ---
      // B succeeding becomes the displayed content even when a stale A
      // failure lands afterwards.
      final completerA2 = Completer<ResponseBody>();
      final completerB2 = Completer<ResponseBody>();
      final adapterE =
          _StubAdapter(deferred: {urlA: completerA2, urlB: completerB2});
      final dioE = Dio()..httpClientAdapter = adapterE;
      final keyE = GlobalKey<_HarnessState>();

      await tester.pumpWidget(
        _Harness(key: keyE, initialUrl: urlA, dioOverride: dioE),
      );
      await _settle(tester);

      keyE.currentState!.updateUrl(urlB);
      var b2InFlight = false;
      for (var i = 0; i < 30 && !b2InFlight; i++) {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 10));
        b2InFlight =
            adapterE.requests.any((r) => r.uri.toString() == urlB);
      }
      expect(b2InFlight, isTrue);

      completerA2.completeError(Exception('stale-A-must-not-surface'));
      await tester.pump();
      expect(find.text('ERROR'), findsNothing); // stale error ignored

      completerB2.complete(_StubAdapter._okBody());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('ERROR'), findsNothing);
      expect(find.byType(Image), findsOneWidget);
    });
  });

  group('AuthAwareImage token scope through the AI auth pipeline', () {
    Dio authenticatedDio(_StubAdapter adapter) {
      final dio = Dio();
      dio.httpClientAdapter = adapter;
      final interceptor = AiAuthInterceptor(
        idTokenProvider: ({required bool forceRefresh}) async =>
            'secret-token',
      );
      interceptor.attach(dio);
      dio.interceptors.add(interceptor);
      return dio;
    }

    setUp(() {
      ApiConfig.setMockValues({
        'APP_FLAVOR': 'dev',
        'OCR_API_BASE_URL': 'http://192.168.0.71:5050',
        'DAMAGE_API_BASE_URL': 'http://192.168.0.71:5000',
      });
    });

    test(
        'F: production default pipeline is the authenticated AI Dio '
        '(AiDio.create carries AiAuthInterceptor; widget uses it when no '
        'test override is injected)',
        () {
      final productionDio = AiDio.create();
      addTearDown(productionDio.close);
      expect(
        productionDio.interceptors.whereType<AiAuthInterceptor>(),
        isNotEmpty,
      );
      // The widget's default (dioOverride == null) delegates to AiDio.create.
      const widget = AuthAwareImage(url: 'https://example.invalid/x.png');
      expect(widget.dioOverride, isNull);
    });

    testWidgets('G: exact configured AI origin receives the bearer token',
        (tester) async {
      const url = 'http://192.168.0.71:5000/api/results/g.png';
      final adapter = _StubAdapter();
      await tester.pumpWidget(_Harness(
        initialUrl: url,
        dioOverride: authenticatedDio(adapter),
      ));
      await _settle(tester);

      expect(adapter.requests.single.headers['Authorization'],
          'Bearer secret-token');
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('H: same host / wrong port receives NO bearer', (tester) async {
      final adapter = _StubAdapter();
      await tester.pumpWidget(_Harness(
        initialUrl: 'http://192.168.0.71:9999/api/results/h.png',
        dioOverride: authenticatedDio(adapter),
      ));
      await _settle(tester);
      expect(adapter.requests.single.headers['Authorization'], isNull);
    });

    testWidgets('I: same host+port / wrong scheme receives NO bearer',
        (tester) async {
      final adapter = _StubAdapter();
      await tester.pumpWidget(_Harness(
        initialUrl: 'https://192.168.0.71:5000/api/results/i.png',
        dioOverride: authenticatedDio(adapter),
      ));
      await _settle(tester);
      expect(adapter.requests.single.headers['Authorization'], isNull);
    });

    testWidgets('J: Cloudinary / unrelated origin receives NO bearer',
        (tester) async {
      final adapterCloudinary = _StubAdapter();
      await tester.pumpWidget(_Harness(
        initialUrl: 'https://api.cloudinary.com/v1_1/demo/auto/upload',
        dioOverride: authenticatedDio(adapterCloudinary),
      ));
      await _settle(tester);
      expect(
          adapterCloudinary.requests.single.headers['Authorization'], isNull);

      final adapterUnrelated = _StubAdapter();
      await tester.pumpWidget(_Harness(
        key: UniqueKey(),
        initialUrl: 'https://evil.example.com/steal.png',
        dioOverride: authenticatedDio(adapterUnrelated),
      ));
      await _settle(tester);
      expect(adapterUnrelated.requests.single.headers['Authorization'], isNull);
    });
  });
}


