import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_constat/core/models/document_scan.dart';
import 'package:smart_constat/core/models/user_profile.dart';
import 'package:smart_constat/core/providers/app_session_provider.dart';
import 'package:smart_constat/core/services/constat_evidence_service.dart';
import 'package:smart_constat/core/widgets/constat_evidence_image.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);
final _now = DateTime(2026, 9, 16);
UserProfile _user(String uid) => UserProfile(
  id: uid,
  email: '$uid@example.test',
  isEmailVerified: true,
  createdAt: _now,
  updatedAt: _now,
);
DocumentScan _scan({bool legacy = false}) => DocumentScan.fromJson({
  'id': 'photo',
  'userId': 'owner',
  'scanType': 'vehicle_photo',
  'source': 'gallery',
  'createdAt': _now.toIso8601String(),
  'updatedAt': _now.toIso8601String(),
  if (!legacy)
    'evidence': {
      'version': 1,
      'constatId': 'constat',
      'storageProvider': 'firebase',
      'storageKey': 'constat_evidence/v1/owner/constat/photo/original',
      'contentType': 'image/png',
      'sha256': '0' * 64,
      'byteLength': _png.length,
    },
});

class _Session extends AppSessionNotifier {
  @override
  AppSessionState build() => AppSessionState(currentUser: _user('owner'));
  void account(String uid) {
    state = state.copyWith(currentUser: _user(uid));
  }
}

void main() {
  Future<ProviderContainer> mount(
    WidgetTester tester,
    EvidenceCallable invoke, {
    bool legacy = false,
  }) async {
    final container = ProviderContainer(
      overrides: [
        appSessionProvider.overrideWith(_Session.new),
        constatEvidenceServiceProvider.overrideWithValue(
          ConstatEvidenceService(invoke: invoke),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: SizedBox(
            width: 100,
            height: 100,
            child: ConstatEvidenceImage(scan: _scan(legacy: legacy)),
          ),
        ),
      ),
    );
    return container;
  }

  testWidgets('durable original renders from authorized resolver bytes', (
    tester,
  ) async {
    await mount(
      tester,
      (_, _) async => {
        'base64': base64Encode(_png),
        'contentType': 'image/png',
      },
    );
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('legacy missing image and unavailable backend render safely', (
    tester,
  ) async {
    await mount(tester, (_, _) async => throw StateError('unavailable'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    await mount(
      tester,
      (_, _) async => throw StateError('must not call'),
      legacy: true,
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('account switch discards old pending bytes and reauthorizes', (
    tester,
  ) async {
    final pending = Completer<Map<String, dynamic>>();
    var calls = 0;
    final container = await mount(tester, (_, _) {
      calls++;
      if (calls == 1) return pending.future;
      return Future.error(StateError('not assigned'));
    });
    (container.read(appSessionProvider.notifier) as _Session).account(
      'stranger',
    );
    await tester.pump();
    await tester.pump();
    pending.complete({
      'base64': base64Encode(_png),
      'contentType': 'image/png',
    });
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
